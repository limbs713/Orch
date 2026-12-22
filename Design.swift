import SwiftUI

struct FMEA: Codable { var symptom, cause, severity: String? }
struct APIParam: Codable {
    var name: String; var location, type, description: String?; var required: Bool?
}
struct Plan: Codable {
    var name, endpoint, input, output, auth, model, function, risk, mitigation: String
    var errors: [String]
    var customDetail: FunctionDetail?
    var customResponses: [APIResponse]?
    var fmea: FMEA?
    var params: [APIParam]?

    init(_ name:String, _ endpoint:String, _ input:String, _ output:String, _ auth:String,
         _ model:String, _ function:String, invalid:String, missing:String, risk:String, mitigation:String) {
        self.name = name; self.endpoint = endpoint; self.input = input; self.output = output
        self.auth = auth; self.model = model; self.function = function
        self.risk = risk; self.mitigation = mitigation
        errors = ["400 INVALID_INPUT · \(invalid)", "403 FORBIDDEN · 요청자에게 필요한 권한이 없습니다.",
                  "404 NOT_FOUND · \(missing)", "409 CONFLICT · \(risk)"]
    }
}

struct FunctionDetail: Codable {
    var calls, storage, result: String
    init(_ calls:String, _ storage:String, _ result:String) {
        self.calls = calls; self.storage = storage; self.result = result
    }
    var steps: [String] { calls.split(separator:"\n").map(String.init) }
}

extension Plan {
    var detail: FunctionDetail {
        if let customDetail { return customDetail }
        switch function.prefix(while: { $0 != "(" }) {
        #if CHECK
        case "freeSeats":
            return FunctionDetail("SeatSensor.latest · 층의 센서 값을 읽습니다.\nSeatMap.free · 10분 동안 비어 있던 좌석만 고릅니다.","센서 값은 읽기만 하고 저장하지 않습니다.","빈 좌석의 번호와 측정 시각을 반환합니다.")
        case "changePickup":
            return FunctionDetail("Hold.find · 예약한 사람의 예약을 찾습니다.\nShipment.status · 책이 이미 도착했는지 봅니다.\nHold.moveTo · 받을 도서관을 바꿉니다.\nCourier.reroute · 배송 담당에게 새 목적지를 알립니다.","예약 한 행의 받을 도서관만 바꿉니다.","바뀐 예약과 새 도착 예정일을 반환합니다.")
        case "rateMeal":
            return FunctionDetail("MealCalendar.today · 오늘 식단인지 확인합니다.\nRating.put · 한 사람의 별점을 하나만 남깁니다.","사람과 날짜마다 별점을 한 행에 저장합니다. 다시 남기면 덮어씁니다.","식단의 평균 별점과 참여한 사람 수를 반환합니다.")
        case "weeklyForecast":
            return FunctionDetail("Town.resolve · 동네 이름을 좌표로 바꿉니다.\nForecastClient.fetch · 예보를 가져옵니다.\nForecast.groupByDay · 시간별 값을 하루씩 묶습니다.","한 시간 동안 메모리에 보관하고 그동안은 다시 가져오지 않습니다.","월요일부터 일요일까지 일곱 줄을 반환합니다.")
        #endif
        default: return FunctionDetail("입력값을 검증합니다.\n권한과 대상 상태를 확인합니다.\n처리 결과를 반환합니다.",model,"처리한 결과를 호출한 쪽에 반환합니다.")
        }
    }
}

struct APIResponse: Codable, Identifiable {
    var id = UUID()
    var status: Int
    var condition: String
    var body: String
    var success: Bool { status / 100 == 2 }
    var noBody: Bool { status == 204 || status == 205 }
    var code: String {
        (try? JSONDecoder().decode([String:String].self,from:Data(body.utf8)))?["code"] ?? ""
    }
    var summary: String { [String(status),condition,noBody ? "본문 없음" : body].filter { !$0.isEmpty }.joined(separator:" · ") }
    static let successes = [200,201,202,203,204,205,206,207,208,226]
    static let failures = Array(400...418) + [421,422,423,424,425,426,428,429,431,451] + Array(500...508) + [510,511]
    static let labels = [200:"OK",201:"Created",202:"Accepted",204:"No Content",205:"Reset Content",206:"Partial Content",400:"Bad Request",401:"Unauthorized",403:"Forbidden",404:"Not Found",405:"Method Not Allowed",408:"Request Timeout",409:"Conflict",410:"Gone",413:"Content Too Large",415:"Unsupported Media Type",422:"Unprocessable Content",429:"Too Many Requests",500:"Internal Server Error",501:"Not Implemented",502:"Bad Gateway",503:"Service Unavailable",504:"Gateway Timeout"]
    static func label(_ status:Int) -> String { String(status) + (labels[status].map { "  " + $0 } ?? "") }
    static func pretty(_ text:String) -> String? {
        guard let value = try? JSONSerialization.jsonObject(with:Data(text.utf8),options:.fragmentsAllowed),
              let data = try? JSONSerialization.data(withJSONObject:value,options:[.prettyPrinted,.sortedKeys,.fragmentsAllowed]) else { return nil }
        return String(decoding:data,as:UTF8.self)
    }
    static func legacy(_ text:String, success:Bool) -> Self {
        let parts = text.components(separatedBy:" · ")
        let header = parts[0].split(separator:" ")
        let number = header.first.flatMap { Int($0) }
        let status = number ?? (success ? 200 : 400)
        let payload = number != nil && parts.count > 1 ? parts.dropFirst().joined(separator:" · ") : text
        if let json = pretty(payload) { return Self(status:status,condition:"",body:json) }
        var fields = ["message":payload]
        if !success && header.count > 1 { fields["code"] = String(header[1]) }
        let data = try? JSONEncoder().encode(fields)
        return Self(status:status,condition:payload,body:pretty(String(decoding:data ?? Data(),as:UTF8.self)) ?? "{}")
    }
}

extension Plan {
    var responses: [APIResponse] { customResponses ?? ([.legacy(output,success:true)] + errors.map { .legacy($0,success:false) }) }
    var requestBlocks: [(String,String)] {
        if let json = APIResponse.pretty(input) {
            // {"path":{…},"query":{…},"body":…}처럼 위치별로 묶은 예시는 위치마다 나눈다.
            guard let object = (try? JSONSerialization.jsonObject(with:Data(input.utf8))) as? [String:Any], !object.isEmpty,
            return titles.compactMap { k,title in
                guard let v = object[k], let data = try? JSONSerialization.data(withJSONObject:v,options:[.prettyPrinted,.sortedKeys,.fragmentsAllowed]) else { return nil }
                return (title,String(decoding:data,as:UTF8.self))
            }
        }
        var params = [String:Any]()
        var blocks = [(String,String)]()
        for part in input.components(separatedBy:" · ") {
            if let json = APIResponse.pretty(part) { blocks.append(("요청 본문",json)); continue }
            if part.hasPrefix("?") {
                for item in URLComponents(string:part)?.queryItems ?? [] { params[item.name] = item.value ?? "" }
            } else if let range = part.range(of:" = ") {
                let value = String(part[range.upperBound...])
                params[String(part[..<range.lowerBound])] = Int(value).map { $0 as Any } ?? value
            } else { blocks.append(("참고",part)) }
        }
        if !params.isEmpty, let data = try? JSONSerialization.data(withJSONObject:params,options:[.prettyPrinted,.sortedKeys]) {
            blocks.insert((input.hasPrefix("?") ? "쿼리 매개변수" : "경로 매개변수",String(decoding:data,as:UTF8.self)),at:0)
        }
        return blocks
    }
    var parameters: [APIParam] {
    }
}

/// 하위 필드를 소속된 객체 바로 뒤로 모으고 깊이를 매깁니다. 목록에 부모가 없으면 전체 이름으로 최상위에 둡니다.
func paramTree(_ items:[APIParam]) -> [(item:APIParam,depth:Int,label:String)] {
    func parent(_ key:String) -> String? {
        var parts = key.components(separatedBy:".")
        while parts.count > 1 { parts.removeLast(); let name = parts.joined(separator:"."); if keys.contains(name) { return name } }
        return nil
    }
    func walk(_ owner:String?,_ depth:Int) -> [(item:APIParam,depth:Int,label:String)] {
        items.indices.filter { parent(keys[$0]) == owner }.flatMap { i in
            [(items[i],depth,owner.map { String(keys[i].dropFirst($0.count + 1)) } ?? items[i].name)] + (keys.firstIndex(of:keys[i]) == i ? walk(keys[i],depth + 1) : [])
        }
    }
    return walk(nil,0)
}

func sentences(_ text:String) -> [String] {
}

/// JSON 구문 색을 입힙니다. JSON이 아닌 글도 글자를 잃지 않고 그대로 돌려줍니다.
func jsonHighlight(_ text:String) -> AttributedString {
    let chars = Array(text), plain = Color(white:0.82)
    var out = AttributedString(), i = 0
    func add(_ end:Int, _ color:Color) { var a = AttributedString(String(chars[i..<end])); a.foregroundColor = color; out += a; i = end }
    while i < chars.count {
        let c = chars[i]; var j = i + 1
        if c == "\"" {
            while j < chars.count && chars[j] != "\"" { j += chars[j] == "\\" ? 2 : 1 }
            j = min(j+1,chars.count)
            var k = j; while k < chars.count && chars[k].isWhitespace { k += 1 }
            add(j,k < chars.count && chars[k] == ":" ? Color(red:0.56,green:0.8,blue:1) : Color(red:1,green:0.66,blue:0.38))
        } else if c.isLetter || c.isNumber || c == "-" {
            while j < chars.count && (chars[j].isLetter || chars[j].isNumber || ".+-".contains(chars[j])) { j += 1 }
            let word = String(chars[i..<j])
            add(j,["true","false","null"].contains(word) || (!c.isLetter && Double(word) != nil) ? Color(red:0.4,green:0.86,blue:0.76) : plain)
        } else { add(j,plain) }
    }
    return out
}

extension Feature {
    var plans: [Plan] {
        if managed {
            let rows = requirementIndices.compactMap { edits?[$0] }
            return rows.count == requirements.count && (designLevel ?? 0) >= 1 ? rows : []
        }
        #if CHECK
        let all = allRequirements
        return requirementIndices.map { i in
            let requirement = all[i]
            if let saved = edits?[i] { return saved }
            let name = requirement.name
            switch endpoint {
            #if CHECK
            case "GET /floors/{floor}/seats":
                return Plan(name,endpoint,"floor = 2","200 · {\"free\":[\"A-12\",\"B-03\",\"B-04\"],\"measuredAt\":\"09:40\"}","누구나",
                            "SeatReading · 좌석 번호와 마지막으로 앉아 있던 시각을 둡니다.","freeSeats(floor) → SeatMap",
                            invalid:"층이 숫자가 아닙니다.",missing:"열람실이 없는 층입니다.",risk:"센서가 꺼져 오래된 값이 남아 있습니다.",mitigation:"30분이 지난 값은 빈자리로 세지 않고, 측정 시각을 함께 보여 줍니다.")
            case "PUT /holds/{holdId}/pickup":
                return Plan(name,endpoint,"holdId = 501 · {\"library\":\"강변\"}","202 · {\"library\":\"강변\",\"arrivesOn\":\"2027-03-09\"}","책을 예약한 사람",
                            "Hold → Library · 예약마다 받을 도서관을 하나만 둡니다.","changePickup(holdId, library, actor) → Hold",
                            invalid:"도서관을 고르지 않았습니다.",missing:"예약이 없습니다.",risk:"바꾸는 사이에 책이 도착했습니다.",mitigation:"배송 상태를 확인한 뒤 바꾸고, 도착했으면 처음 고른 도서관에 그대로 둡니다.")
            case "POST /meals/{date}/ratings":
                return Plan(name,endpoint,"date = 2027-03-02 · {\"stars\":4}","200 · {\"average\":3.8,\"people\":126}","그날 식사한 직원",
                            "MealRating · 날짜와 사람마다 별점 하나를 둡니다.","rateMeal(date, stars, actor) → RatingSummary",
                            invalid:"별점이 1~5가 아닙니다.",missing:"식단이 없는 날입니다.",risk:"점심시간에 별점이 한꺼번에 몰립니다.",mitigation:"평균은 저장하지 않고 조회할 때 계산합니다.")
            case "GET /forecasts/weekly":
                return Plan(name,endpoint,"?town=강변동","200 · {\"days\":[{\"day\":\"월\",\"high\":14,\"rain\":30}]}","로그인하지 않은 사용자도 가능",
                            "Forecast · 동네와 날짜마다 최고 기온과 비 올 확률을 둡니다.","weeklyForecast(town) → [DayForecast]",
                            invalid:"동네 이름이 비어 있습니다.",missing:"예보를 제공하지 않는 동네입니다.",risk:"예보 제공처가 응답하지 않습니다.",mitigation:"마지막으로 받은 예보와 받은 시각을 보여 줍니다.")
            #endif
            default:
                return Plan(name,endpoint+"/requirements/\(i+1)","{\"requestId\":\"request-01\"}","200 · {\"requestId\":\"request-01\"}","미정 · 접근할 수 있는 역할을 정해야 합니다.","미정 · \(requirement.detail)","execute(request, actor) → Result",invalid:"요청 ID가 빠졌습니다.",missing:"대상이 없습니다.",risk:"동일한 요청 ID가 사용 중입니다.",mitigation:"요청 ID별로 한 번만 처리합니다.")
            }
        }
        #else
        return []
        #endif
    }
}

#if !FLOW_CHECK
struct ArchitectureMap: View {
    let graph:ArchitectureData
    @State private var selected:String?
    @State private var hovered:String?
    // 순서 계산은 설계가 바뀔 때만 한다. 마우스를 올릴 때마다 다시 계산하지 않는다.
    @State private var lanes:[(title:String,items:[ArchitectureData.Component])] = []
    private struct CardFrames: PreferenceKey {
        static var defaultValue: [String:Anchor<CGRect>] = [:]
        static func reduce(value: inout [String:Anchor<CGRect>], nextValue: () -> [String:Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
    }
    private var current:ArchitectureData.Component? { graph.components.first { $0.name == selected } }
    private var focus:String? { current?.name ?? hovered }
    private func tint(_ c:ArchitectureData.Component) -> Color { c.group == "외부 시스템" ? green : purple }

    var body: some View {
        ViewThatFits(in:.horizontal) {
            HStack(alignment:.top,spacing:28) {
                map(gap:64)
                // 다이어그램이 화면보다 길어도 누른 구성 요소의 설명이 보이도록 스크롤을 따라간다.
                panel(beside:true).frame(width:340).visualEffect { content, geo in
                    let room = (geo.bounds(of:.named("map"))?.maxY ?? 0) - geo.size.height
                    return content.offset(y:max(0,min(room,(geo.bounds(of:.scrollView)?.minY ?? 0) + 16)))
                }
            }.coordinateSpace(.named("map")).frame(minWidth:1150,idealWidth:1150,maxWidth:.infinity)
            VStack(alignment:.leading,spacing:24) { map(gap:48); panel(beside:false) }
        }.padding(.bottom,14).animation(.easeOut(duration:0.15),value:focus).onChange(of:graph,initial:true) { lanes = graph.lanes; hovered = nil }
    }

    private func map(gap:CGFloat) -> some View {
        let lane = Dictionary(lanes.indices.flatMap { i in lanes[i].items.map { ($0.name,i) } }) { a, _ in a }
        let gutter:CGFloat = graph.links.contains { lane[$0.from] == 0 && lane[$0.to] == 0 } ? 40 : 0
        return VStack(alignment:.leading,spacing:14) {
            HStack(spacing:gap) {
                ForEach(lanes.indices,id:\.self) { i in
                }
            }
            HStack(spacing:gap) {
                ForEach(lanes.indices,id:\.self) { i in
                    VStack(spacing:16) { ForEach(lanes[i].items,id:\.name) { card($0) } }.frame(maxWidth:.infinity)
                }
            }
        }.padding(.leading,gutter).backgroundPreferenceValue(CardFrames.self) { anchors in
            GeometryReader { geo in
                let frames = anchors.mapValues { geo[$0] }, columns = lanes.map { $0.items.compactMap { frames[$0.name] } }
                // 겹친 선이 진해지지 않도록 평소의 선은 한 겹으로 합쳐서 흐리게 하고, 강조한 선은 그 위에 그린다.
                ForEach([false,true],id:\.self) { on in
                    ZStack {
                        ForEach(graph.links.indices,id:\.self) { i in
                            let l = graph.links[i]
                            if (focus == l.from || focus == l.to) == on, let a = frames[l.from], let b = frames[l.to], let from = lane[l.from], let to = lane[l.to] {
                                let route = route(a,b,from,to,columns,gap)
                                route.line.stroke(on ? purple : ink,style:StrokeStyle(lineWidth:on ? 2 : 1.3,lineCap:.round,dash:from == to ? [4,5] : []))
                                route.head.fill(on ? purple : ink)
                            }
                        }
                    }.compositingGroup().opacity(on ? 1 : focus == nil ? 0.38 : 0.12)
                }
            }.accessibilityHidden(true)
        }
    }

    private func card(_ c:ArchitectureData.Component) -> some View {
        let near = focus == nil || focus == c.name || graph.links.contains { ($0.from == focus && $0.to == c.name) || ($0.to == focus && $0.from == c.name) }
        let outside = c.group == "외부 시스템", source = (c.source ?? "").split(separator:"\n")
        return Button { selected = selected == c.name ? nil : c.name } label: {
            VStack(alignment:.leading,spacing:6) {
                if outside { pill(c.group,green).padding(.bottom,2) }
                Text(c.name).font(.system(size:14,weight:.bold)).fixedSize(horizontal:false,vertical:true)
                Text(c.role).font(.system(size:12.5)).lineSpacing(4).foregroundStyle(ink.opacity(0.78)).fixedSize(horizontal:false,vertical:true)
                if let first = source.first, first != "신규" {
                    Text(source.count > 1 ? "\(first) 외 \(source.count-1)" : String(first)).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head).padding(.top,2)
                }
            }.multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading).padding(14).opacity(near ? 1 : 0.35)
                // 뒤에 있는 연결선이 비치지 않도록 바탕은 항상 불투명하게 둔다.
                .background { RoundedRectangle(cornerRadius:9).fill(.white).overlay(RoundedRectangle(cornerRadius:9).fill(green.opacity(outside ? 0.06 : 0))) }
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(focus == c.name ? purple : (outside ? green : ink).opacity(near ? 0.24 : 0.12),lineWidth:focus == c.name ? 2 : 1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).textSelection(.disabled).onHover { hovered = $0 ? c.name : hovered == c.name ? nil : hovered }
            .accessibilityLabel("\(c.group), \(c.name)").accessibilityHint(c.role).accessibilityAddTraits(selected == c.name ? .isSelected : [])
            .anchorPreference(key:CardFrames.self,value:.bounds) { [c.name:$0] }
    }

    private func route(_ a:CGRect,_ b:CGRect,_ from:Int,_ to:Int,_ columns:[[CGRect]],_ gap:CGFloat) -> (line:Path,head:Path) {
        // 같은 열의 연결과 되돌아가는 연결은 정방향 화살표와 겹치지 않게 카드 가운데에서 조금 비켜 붙인다.
        let same = from == to, back = to < from, shift:CGFloat = same ? (b.midY > a.midY ? 12 : -12) : back ? 12 : 0, face:CGFloat = back ? -1 : 1
        let start = CGPoint(x:to > from ? a.maxX : a.minX,y:a.midY+shift), tip = CGPoint(x:back ? b.maxX+1 : b.minX-1,y:b.midY+(same ? -shift : shift)), end = CGPoint(x:tip.x-7*face,y:tip.y)
        var line = Path(), head = Path(), p = start
        func bend(_ q:CGPoint) { let x = (p.x+q.x)/2; line.addCurve(to:q,control1:CGPoint(x:x,y:p.y),control2:CGPoint(x:x,y:q.y)); p = q }
        line.move(to:start)
        if same {
            let x = a.minX-min(gap-10,28+abs(end.y-start.y)*0.04)
            line.addCurve(to:end,control1:CGPoint(x:x,y:start.y),control2:CGPoint(x:x,y:end.y))
        } else {
            // 열을 건너뛰는 연결은 사이에 있는 열의 카드 틈으로 지나간다.
            for k in stride(from:back ? from-1 : from+1,to:to,by:back ? -1 : 1) {
                guard let first = columns[k].first, let last = columns[k].last else { continue }
                let want:CGFloat = start.y+(end.y-start.y)*(first.midX-start.x)/(end.x-start.x)
                let gaps:[CGFloat] = zip(columns[k],columns[k].dropFirst()).map { ($0.maxY+$1.minY)/2 } + [first.minY-8,last.maxY+8]
                let y = gaps.min { abs($0-want) < abs($1-want) } ?? want
                bend(CGPoint(x:back ? first.maxX : first.minX,y:y)); p.x = back ? first.minX : first.maxX; line.addLine(to:p)
            }
            bend(end)
        }
        head.move(to:tip); head.addLine(to:CGPoint(x:tip.x-9*face,y:tip.y-5)); head.addLine(to:CGPoint(x:tip.x-9*face,y:tip.y+5)); head.closeSubpath()
        return (line,head)
    }

    private func panel(beside:Bool) -> some View {
        VStack(alignment:.leading,spacing:20) {
            if let c = current {
                VStack(alignment:.leading,spacing:8) {
                    pill(c.group,tint(c))
                    Text(c.name).font(.system(size:17,weight:.bold)).fixedSize(horizontal:false,vertical:true).padding(.top,2)
                    Text(c.role).font(.system(size:13)).lineSpacing(5).fixedSize(horizontal:false,vertical:true)
                }
                Divider()
                let layout = beside ? AnyLayout(VStackLayout(alignment:.leading,spacing:28)) : AnyLayout(HStackLayout(alignment:.top,spacing:32))
                layout {
                    calls("호출하는 대상",graph.links.filter { $0.from == c.name },\.to)
                    calls("호출받는 곳",graph.links.filter { $0.to == c.name },\.from)
                }
            } else {
                VStack(alignment:.leading,spacing:10) {
                    ForEach(["계층 사이의 호출","같은 계층 안의 연결"],id:\.self) { title in
                        HStack(spacing:10) {
                            Path { $0.move(to:CGPoint(x:0,y:1)); $0.addLine(to:CGPoint(x:30,y:1)) }.stroke(ink.opacity(0.6),style:StrokeStyle(lineWidth:1.5,lineCap:.round,dash:title.hasPrefix("같은") ? [4,5] : [])).frame(width:30,height:2)
                            Text(title)
                        }
                    }
                }.font(.system(size:12.5))
                Text("구성 요소를 누르면 연결 관계와 API를 볼 수 있습니다.").font(.system(size:12.5)).lineSpacing(4).fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading).padding(18).background(mist,in:RoundedRectangle(cornerRadius:9)).id(current?.name)
    }

    private func calls(_ title:String,_ links:[ArchitectureData.Link],_ other:KeyPath<ArchitectureData.Link,String>) -> some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:6) { Text(title).bold(); Text("\(links.count)").foregroundStyle(.secondary) }.font(.system(size:13))
            ForEach(links.indices,id:\.self) { i in
                let apis = links[i].endpoints ?? [], name = links[i][keyPath:other]
                VStack(alignment:.leading,spacing:6) {
                    Button { selected = name } label: { Text(name).font(.system(size:14,weight:.semibold)).fixedSize(horizontal:false,vertical:true).foregroundStyle(purple).multilineTextAlignment(.leading).contentShape(Rectangle()) }
                        .buttonStyle(.plain).textSelection(.disabled).accessibilityHint("이 구성 요소를 선택합니다.")
                    Text(links[i].action).font(.system(size:13)).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                    if apis.count > 4 { DisclosureGroup("API \(apis.count)개") { list }.disclosureGroupStyle(OrchDisclosure()).font(.system(size:13)).padding(.top,4) }
                    else if !apis.isEmpty { list.padding(.top,4) }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

    let parts = endpoint.split(separator:" ",maxSplits:1).map(String.init)
    return HStack(alignment:.firstTextBaseline,spacing:8) {
    }
}

extension Workspace {
        let plans = (f.designLevel ?? 0) < stage ? [] : f.plans
        return VStack(alignment:.leading,spacing:16) {
            if f.step > stage { badge("승인 완료",purple) }
            if plans.isEmpty {
            }
            else if page == 0 {
                if stage == 1 {
                    architecture
                    let decisions = f.questions.filter { f.deferred?.contains($0.0) != true }
                    if !decisions.isEmpty {
                        Text("설계에 반영할 결정").font(.headline)
                        ForEach(decisions.indices,id:\.self) { i in
                            let q = decisions[i].0
                            let answer = f.answers?[q]
                            HStack(alignment:.top) {
                                badge(answer == nil ? "미정" : "결정",answer == nil ? amber : green)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(q)
                                    if let answer { Text(answer).bold().foregroundStyle(purple) }
                                }
                            }
                        }
                    }
                } else {
                }
            }
                let p = plans[i]
                        }
            }
        }
    }

    private var architecture: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack { Text("컴포넌트 다이어그램").font(.headline); Spacer(); badge("C4 · Level 3",purple) }
        }
    }
    private func functionDesign(_ p:Plan,_ page:Int) -> some View {
        let steps = detail.steps
        return VStack(alignment:.leading,spacing:12) {
            Text(p.function).font(.body.bold()).foregroundStyle(purple)
            if page == 0 {
                ForEach(steps.indices,id:\.self) { i in
                    HStack { Image(systemName:"arrow.turn.down.right").foregroundStyle(purple); Text(steps[i].components(separatedBy:" · ")[0]).font(.body) }
                }
            } else if page == 1 {
                Text("처리 순서와 분기 조건").font(.headline)
                ForEach(steps.indices,id:\.self) { i in
                    let parts = steps[i].components(separatedBy:" · ")
                    HStack(alignment:.top,spacing:10) {
                        badge(String(i+1),purple)
                        VStack(alignment:.leading,spacing:4) {
                            if parts.count > 1 { Text(parts[0]).font(.callout.bold()).foregroundStyle(purple) }
                        }
                    }
                }
                VStack(alignment:.leading,spacing:10) {
                    HStack(alignment:.top) { badge("정상",green); Text(detail.result) }
                    HStack(alignment:.top) { badge("예외",amber); Text(p.risk + " " + p.mitigation) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(12).background(mist,in:RoundedRectangle(cornerRadius:9))
            } else {
                designField("예외 조건",p.risk)
                designField("대응 방법",p.mitigation)
            }
        }
    }

        return VStack(alignment:.leading,spacing:32) {
            VStack(alignment:.leading,spacing:20) {
                designField("인증·권한",p.auth)
                ForEach(notes.indices,id:\.self) { designField(notes[$0].0,notes[$0].1) }
            }
    private func specTitle(_ text:String) -> some View { Text(text).font(.system(size:15,weight:.bold)) }

    private func paramList(_ params:[APIParam]) -> some View {
        VStack(alignment:.leading,spacing:28) {
            if params.isEmpty { Text("요청 파라미터 없음").foregroundStyle(.secondary) }
            ForEach([("path","Path 파라미터"),("query","Query 파라미터"),("header","Header 파라미터"),("body","Request Body 파라미터")],id:\.0) { location, title in
                    }
                }
            }
        }
    }

        VStack(alignment:.leading,spacing:24) {
            ForEach([true,false],id:\.self) { success in
                let indices = entries.indices.filter { entries[$0].success == success }
                let color: Color = success ? green : .red
                if !indices.isEmpty {
                    VStack(alignment:.leading,spacing:14) {
                        Text((success ? "성공" : "실패") + " \(indices.count)").font(.callout.bold()).foregroundStyle(color)
                            let response = entries[j]
                            let heading = HStack(spacing:10) { badge(APIResponse.label(response.status),color); Text(response.condition); Spacer() }
                    }
                }
            }
        }
    }

        let lines = sentences(value)
        return VStack(alignment:.leading,spacing:8) {
            Text(label).font(.callout.bold()).foregroundStyle(purple)
        }
    }
}

/// 기본 글꼴은 공백이 좁아 들여쓰기가 보이지 않으므로 표시할 때만 줄 앞 공백을 세 배로 늘립니다. 복사할 때는 원문을 씁니다.
func jsonDisplay(_ text:String) -> String {
    text.components(separatedBy:"\n").map { line in
        let body = line.drop { $0 == " " }
        return String(repeating:" ",count:(line.count - body.count)*3) + body.replacingOccurrences(of:#"^("(?:[^"\\]|\\.)*") : "#,with:"$1: ",options:.regularExpression)
    }.joined(separator:"\n")
}
    let copy = Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text,forType:.string) } label: {
        Image(systemName:"doc.on.doc").foregroundStyle(Color(white:0.7))
    }.buttonStyle(.plain)
    let code = Text(jsonHighlight(jsonDisplay(text))).font(.system(size:13)).lineSpacing(6).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        .frame(maxWidth:.infinity,alignment:.leading).padding(16)
    return VStack(alignment:.leading,spacing:0) {
        if let title {
            HStack { Text(title).font(.callout.bold()).foregroundStyle(Color(white:0.82)); Spacer(); copy }.padding(.horizontal,16).padding(.vertical,11)
            Rectangle().fill(Color.white.opacity(0.12)).frame(height:1)
            code
        } else { code.padding(.trailing,18).overlay(alignment:.topTrailing) { copy.padding(10) } }
    }.background(Color(red:0.07,green:0.12,blue:0.22),in:RoundedRectangle(cornerRadius:10))
}

/// 값이 JSON이거나 "200 · {…}"처럼 글자 뒤에 JSON이 끝까지 이어지면 JSON만 블록으로, 아니면 글자 그대로 표시합니다.
func jsonText(_ value:String) -> some View {
    let start = value.firstIndex { $0 == "{" || $0 == "[" }
    let json = start.flatMap { APIResponse.pretty(String(value[$0...])) }
    let head = start.map { value[..<$0].trimmingCharacters(in:CharacterSet(charactersIn:" ·\n")) } ?? ""
    return VStack(alignment:.leading,spacing:6) {
        if let json { if !head.isEmpty { Text(verbatim:head) }; jsonBlock(json) } else { Text(verbatim:value) }
    }
}
#endif
