import SwiftUI

struct FMEA: Codable { var symptom, cause, severity: String? }
struct APIParam: Codable {
    struct Value: Codable { var value: String; var meaning: String? }
    var name: String; var location, type, description: String?; var required: Bool?
    var constraint, requiredWhen: String?; var values: [Value]?
    enum CodingKeys: String, CodingKey { case name, location = "in", type, description, required, constraint, requiredWhen, values }
}
struct APIObject: Codable { var name: String; var description: String?; var fields: [APIParam] }
/// 서버와 주고받는 내용이 달라지지 않거나, 상대 태스크의 API가 아직 정해지지 않은(waiting) 요구사항. 이유와 고칠 대상만 있고 endpoint는 빈 문자열, 응답은 빈 배열이다.
struct NoAPI: Codable {
    struct Target: Codable { var kind, name, change: String; var screen: Bool { kind == "화면" || kind == "컴포넌트" } }
    var reason: String; var targets: [Target]
    var waiting: String?   // 어느 태스크의 어떤 API를 기다리는지. 있으면 API가 있는 요구사항처럼 통합 테스트가 필요하다.
    var label: String { waiting == nil ? "API 없음" : "API 미정" }
    static let kinds = ["화면","컴포넌트","배치","내부 처리"]
    var lines: [String] { targets.map { "\($0.kind) · \($0.name): \($0.change)" } }
}
struct Plan: Codable {
    var name, endpoint, input, output, auth, model, function, risk, mitigation: String
    var errors: [String]
    var customDetail: FunctionDetail?
    var customResponses: [APIResponse]?
    var fmea: FMEA?
    var params: [APIParam]?
    var summary, caution: String?
    var noAPI: NoAPI?
    /// 화면이 없는 배치와 내부 처리. 실행하면 실제 데이터를 바꿀 수 있으므로 시스템 테스트를 자동으로 실행하지 않고 사용자가 직접 확인한다.
    var manual: Bool { withoutAPI && noAPI?.targets.contains(where:\.screen) == false }
    var withoutAPI: Bool { noAPI != nil && noAPI?.waiting == nil }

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
    func edited(from old:Plan) -> Plan {
        var p = self; if risk != old.risk || mitigation != old.mitigation { p.fmea = nil }; if input != old.input { p.params = nil }
        p.summary = summary?.trimmingCharacters(in:.whitespacesAndNewlines).nonEmpty; p.caution = caution?.trimmingCharacters(in:.whitespacesAndNewlines).nonEmpty
        p.customResponses = customResponses?.map { r in var r = r; if old.responses.contains(where:{ $0.id == r.id && $0.body != r.body }) { r.object = nil; r.fields = nil }; return r }
        return p
    }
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
    var object: String?
    var fields: [APIParam]?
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
            let titles = [("path","경로 매개변수"),("query","쿼리 매개변수"),("headers","요청 헤더"),("header","요청 헤더"),("body","요청 본문")]
            guard let object = (try? JSONSerialization.jsonObject(with:Data(input.utf8))) as? [String:Any], !object.isEmpty,
                  object.allSatisfy({ k,v in k == "body" ? object.count > 1 : titles.contains { $0.0 == k } && v is [String:Any] }), object["header"] == nil || headed(object) else { return [("요청 본문",json)] }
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
    /// 예시의 header가 요청 헤더인지 확인한다. 본문에 header라는 필드가 있을 수 있으므로 다른 위치가 함께 있거나, 본문이 없는 메서드이거나, 파라미터 설명의 위치가 예시와 맞을 때만 헤더로 본다.
    private func headed(_ object:[String:Any]) -> Bool {
        func root(_ item:APIParam) -> String { item.key.components(separatedBy:".")[0].lowercased() }
        let described = params ?? []
        if described.contains(where:{ root($0) == "header" && $0.place == "body" }) { return false }
        if ["path","query","headers"].contains(where:{ object[$0] != nil }) || ["GET ","HEAD "].contains(where:{ endpoint.uppercased().hasPrefix($0) }) { return true }
        return described.contains { item in (object[item.place] as? [String:Any])?.keys.contains { $0.lowercased() == root(item) } == true }
    }
    /// 본문만 있는 예시를 {"body":{…}}로 감싼 경우 안쪽이 실제 본문입니다. body라는 필드를 설명한 API는 그대로 둡니다.
    var unwrapped: Plan {
        guard params?.contains(where:{ $0.key.components(separatedBy:".")[0] == "body" }) != true, let object = (try? JSONSerialization.jsonObject(with:Data(input.utf8))) as? [String:Any], object.count == 1,
              let body = object["body"] as? [String:Any], let data = try? JSONSerialization.data(withJSONObject:body) else { return self }
        var p = self; p.input = String(decoding:data,as:UTF8.self); return p
    }
    /// 설명한 파라미터 뒤에 요청 예시에만 있는 키를 이름과 타입만으로 덧붙입니다.
    var parameters: [APIParam] {
        let blocks = unwrapped.requestBlocks, described = params ?? []
        // 위치별로 묶지 않은 예시는 위치를 알 수 없으므로 이름만 비교한다.
        let located = blocks.count > 1 || blocks.first?.0 != "요청 본문"
        var headers = Set<String>()   // headers와 header에 같은 이름이 있어도 한 번만 넣는다.
        return described + blocks.flatMap { title,text -> [APIParam] in
            guard let location = ["경로 매개변수":"path","쿼리 매개변수":"query","요청 헤더":"header","요청 본문":"body"][title] else { return [] }
            // 위치를 알 수 없으면 비워 둔다. {"body":{…}}로 감싼 예시는 본문이 확실하다.
            return exampleParams(try? JSONSerialization.jsonObject(with:Data(text.utf8)),location:located || unwrapped.input != input ? location : nil)
        }.filter { item in (item.place != "header" || headers.insert(item.key).inserted) && !described.contains { $0.key == item.key && (!located || $0.place == item.place) } }
    }
    /// 설명 템플릿의 값이 하나라도 있는 설계인지 확인합니다. 없으면 버전 비교와 내보낸 문서가 예전과 같아야 합니다.
    var templated: Bool {
        summary != nil || caution != nil || params?.contains { $0.constraint != nil || $0.requiredWhen != nil || $0.values != nil } == true || customResponses?.contains { $0.object != nil || $0.fields != nil } == true
    }
}

extension APIParam {
    /// 덧붙인 설명의 형식이 틀려도 이름과 의미는 남깁니다.
    init(from decoder:Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        self.init(name:try c.decode(String.self,forKey:.name),location:try c.decodeIfPresent(String.self,forKey:.location),type:try c.decodeIfPresent(String.self,forKey:.type),
                  description:try c.decodeIfPresent(String.self,forKey:.description),required:try c.decodeIfPresent(Bool.self,forKey:.required),
                  constraint:try? c.decode(String.self,forKey:.constraint),requiredWhen:try? c.decode(String.self,forKey:.requiredWhen),values:try? c.decode([Value].self,forKey:.values))
    }
    var key: String { name.replacingOccurrences(of:"[]",with:"") }
    var place: String { let l = (location ?? "").lowercased(); return l.hasPrefix("header") ? "header" : ["path","query"].contains(l) ? l : "body" }
    var line: String {
        let mark = [type,required == true && requiredWhen == nil ? "필수" : nil].compactMap { $0 }.joined(separator:", ").nonEmpty.map { "(\($0))" } ?? ""
        return name + mark + ([description,choices,requiredWhen,constraint].compactMap { $0?.nonEmpty }.joined(separator:" ").nonEmpty.map { ": " + $0 } ?? "")
    }
    var choices: String? {
        guard let values, !values.isEmpty else { return nil }
        return values.map { "`\($0.value)`" + ($0.meaning.map { "(\($0))" } ?? "") }.joined(separator:", ") + (values.count == 1 ? "만 가능합니다." : " 중 하나입니다.")
    }
}

/// JSON 예시의 키로 이름과 타입만 유도합니다. 객체와 객체 배열은 안쪽 필드까지 내려갑니다.
func exampleParams(_ value:Any?,location:String? = nil,prefix:String = "") -> [APIParam] {
    func kind(_ v:Any) -> String? {
        if v is String { return "string" }; if v is [String:Any] { return "object" }; if v is [Any] { return "array" }
        return (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() ? "boolean" : "number" }
    }
    guard let object = value as? [String:Any] ?? (value as? [Any])?.first as? [String:Any] else { return [] }
    return object.keys.sorted().flatMap { [APIParam(name:prefix + $0,location:location,type:kind(object[$0]!))] + exampleParams(object[$0],location:location,prefix:prefix + $0 + ".") }
}

extension APIResponse {
    /// 응답 본문을 설명하는 문장과 필드입니다. 공통 객체가 설명하는 필드는 목록에서 빼고, 객체가 들어 있는 위치를 예시에서 찾아 문장으로 알려 줍니다.
    func explained(_ objects:[APIObject]) -> (intro:String?,object:APIObject?,fields:[APIParam]) {
        let root = try? JSONSerialization.jsonObject(with:Data(body.utf8)), example = exampleParams(root), described = fields ?? []
        let all = described + example.filter { item in !described.contains { $0.key == item.key } }
        guard let found = objects.first(where:{ $0.name == object }) else { return (root is [Any] && !all.isEmpty ? "성공하면 아래 필드를 가진 항목의 배열이 돌아옵니다." : nil,nil,all) }
        let own = Set(found.fields.map(\.key))
        func covered(_ item:APIParam,_ prefix:String) -> Bool { item.key.hasPrefix(prefix) && own.contains(String(item.key.dropFirst(prefix.count))) }
        func hits(_ prefix:String) -> Int { example.filter { covered($0,prefix) }.count }
        let prefix = ([""] + example.filter { $0.type == "object" || $0.type == "array" }.map { $0.key + "." }).max { hits($0) < hits($1) } ?? ""
        let holder = example.first { $0.key + "." == prefix }, name = "`\(found.name)` 객체"
        let intro = holder.map { $0.type == "array" ? "`\($0.key)` 배열에 \(name)가 담겨 돌아옵니다." : "`\($0.key)`에 \(name)가 담겨 돌아옵니다." } ?? (root is [Any] ? "\(name)가 담긴 배열이 돌아옵니다." : "\(name)가 돌아옵니다.")
        return ("성공하면 " + intro,found,all.filter { !covered($0,prefix) })
    }
}

extension Feature {
    /// 응답 본문을 고쳐서 아무 데서도 쓰지 않게 된 객체는 뺍니다. 다른 필드의 타입으로만 쓰는 객체는 남깁니다.
    var commonObjects: [APIObject] {
        guard let apiObjects else { return [] }
        let used = plans.flatMap { $0.responses.compactMap(\.object) }
        let fields = plans.flatMap { p in (p.params ?? []) + p.responses.flatMap { $0.fields ?? [] } } + apiObjects.flatMap(\.fields), types = fields.compactMap(\.type)
        return apiObjects.filter { o in used.contains(o.name) || types.contains { $0.contains(o.name) } }
    }
}

/// 하위 필드를 소속된 객체 바로 뒤로 모으고 깊이를 매깁니다. 목록에 부모가 없으면 전체 이름으로 최상위에 둡니다.
func paramTree(_ items:[APIParam]) -> [(item:APIParam,depth:Int,label:String)] {
    let keys = items.map(\.key)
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

/// 마침표 뒤 공백과 줄바꿈에서만 문장을 나눕니다. 1.5나 America/New_York처럼 공백이 없는 마침표와 "1. 항목", "2026. 1. 5."의 번호는 유지합니다.
func sentences(_ text:String) -> [String] {
    text.replacingOccurrences(of:#"(?m)(?<!(?:^|[.] )\d{1,2})(?<!(?<!\d)\d{4}(?=[.] \d{1,2}[.]))[.] "#,with:".\n",options:.regularExpression)
        .components(separatedBy:"\n").map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }
}
/// 함수 이름과 호출 경로에 붙은 "[신규 제안]", "(신규)" 같은 표시를 뗍니다.
func unmarked(_ name:String) -> String {
    name.replacingOccurrences(of:#"[ \t]*[\[(]\s*신규(?:\s*(?:제안|생성|추가|작성|파일|함수|메서드|클래스))?\s*[\])]"#,with:"",options:.regularExpression).trimmingCharacters(in:.whitespaces)
}
extension Plan {
    /// 저장된 값은 그대로 두고, 화면·문서·다음 단계의 프롬프트에 쓸 때 표시와 중복 번호, 작성 과정의 설명을 정리한 값을 돌려줍니다.
    var tidy: Plan {
        var p = self; p.function = unmarked(function)
        guard let detail = customDetail else { return p }
        func cut(_ s:String,_ pattern:String) -> String { s.replacingOccurrences(of:pattern,with:"",options:.regularExpression).trimmingCharacters(in:.whitespaces) }
        // 배지와 같은 번호만 뗀다. 다음 번호가 이어지면 본문 안의 열거이므로 그대로 둔다.
        func number(_ s:String,_ n:Int) -> String { cut(s,#"^\s*\(?\#(n)[.)](?:\s+|(?=[가-힣]))(?!.*\s\(?\#(n+1)[.)]\s)"#) }
        // "NEW(신규)로 저장", "[신규] 버튼", "상태가 [신규 제안]이면"은 설계 내용이므로 코드 이름 옆과 본문의 처음과 끝에 붙은 표시만 뗀다.
        let mark = #"[\[(]신규 제안[\])]"#, short = #"[\[(]신규[\])]"#, code = #"\s*(?=`?[A-Za-z_][\w/.]*[:(/.])"#
        func tags(_ s:String) -> String { cut(s,"^\(mark)\\s*|(?<=[A-Za-z0-9_`)])\\s*\(mark)|\(mark)\(code)|\\s+\(mark)$|^\(short)\(code)|(?<=[.])\\s*\(short)$") }
        let steps = detail.steps.enumerated().map { i, step -> String in
            let parts = step.components(separatedBy:" · "), n = i + 1
            func body(_ s:String) -> String { number(tags(number(s,n)),n) }
            let cleaned = parts.count > 1 ? [number(unmarked(number(parts[0],n)),n),body(parts.dropFirst().joined(separator:" · "))] : [body(step)]
            return cleaned.filter { !$0.isEmpty }.joined(separator:" · ").nonEmpty ?? step
        }
        let stored = tags(detail.storage), lines = sentences(stored)
        let kept = lines.filter { line in !(["신규 제안","확인하지 못"].allSatisfy { line.contains($0) } && ["함수명","파일 경로"].contains { line.contains($0) } && !line.contains("트랜잭션")) }
        p.customDetail = FunctionDetail(steps.joined(separator:"\n"),kept.count < lines.count && !kept.isEmpty ? kept.joined(separator:"\n") : stored,detail.result)
        return p
    }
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
    /// API(endpoint)별 요구사항 번호.
    let requirements:[String:[String]]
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
                    HStack(spacing:6) { Text(lanes[i].title).font(.system(size:13,weight:.bold)); Text("\(lanes[i].items.count)").font(.system(size:13)).foregroundStyle(.secondary) }.frame(maxWidth:.infinity)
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
                    if let source = c.source?.nonEmpty, source != "신규" { Text("참조 · " + source).font(.system(size:12)).lineSpacing(4).fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary) }
                    let related = Set(graph.links.filter { $0.from == c.name || $0.to == c.name }.flatMap { $0.endpoints ?? [] }.flatMap { requirements[$0] ?? [] }).sorted()
                    if !related.isEmpty { Text("관련 요구사항").font(.system(size:12,weight:.semibold)).padding(.top,4); pills(related,purple) }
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
                let list = VStack(alignment:.leading,spacing:12) {
                    ForEach(apis,id:\.self) { api in VStack(alignment:.leading,spacing:5) { if let ids = requirements[api] { pills(ids,purple) }; endpointLabel(api,ink) } }
                }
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

private func endpointParts(_ endpoint:String) -> (method:String?,path:String,color:Color) {
    let parts = endpoint.split(separator:" ",maxSplits:1).map(String.init)
    let color = ["GET":green,"POST":purple,"PUT":amber,"PATCH":amber,"DELETE":Color.red][parts.first?.uppercased() ?? ""] ?? ink
    return parts.count == 2 ? (parts[0],parts[1],color) : (nil,endpoint,color)
}
private func endpointLabel(_ endpoint:String,_ color:Color = purple) -> some View {
    let parts = endpointParts(endpoint)
    return HStack(alignment:.firstTextBaseline,spacing:8) {
        if let method = parts.method { pill(method,parts.color) }
        Text(parts.path).foregroundStyle(color).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
    }
}

extension Workspace {
    func design(_ stage:Int, _ page:Int, lazy:Bool = true) -> some View {
        let plans = (f.designLevel ?? 0) < stage ? [] : f.plans
        return VStack(alignment:.leading,spacing:16) {
            if f.step > stage { badge("승인 완료",purple) }
            if plans.isEmpty {
                Label(jobs[f.workID].map({ $0.designs != true }) == true && f.step == stage ? "에이전트가 설계를 작성하고 있습니다." : f.step < stage ? "앞 단계를 승인하면 설계를 시작할 수 있습니다." : "아직 작성된 설계가 없습니다.",systemImage:"doc.text")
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
                    Text(f.withoutAPI ? "API가 없는 요구사항 · \(plans.count)개" : "요구사항별 API · \(f.apiCount)").font(.headline)
                } else {
                    Text(plans.contains { $0.noAPI != nil } ? "함수와 컴포넌트별 처리 순서" : "서비스 함수별 호출 순서").font(.headline)
                }
            }
            let rows = ForEach(plans.indices,id:\.self) { i in
                let p = plans[i]
                VStack(alignment:.leading,spacing:16) {
                    if i > 0 || page == 0 { Divider() }
                    VStack(alignment:.leading,spacing:12) {
                        let tag = badge(f.activeRequirementID(at:i),purple)
                        let title = HStack(spacing:10) {
                            Text(p.name).font(.system(size:stage == 1 && page == 1 ? 20 : 16,weight:.bold)).fixedSize(horizontal:false,vertical:true)
                            Spacer()
                            if f.step == stage && jobs[f.workID] == nil && modal.isEmpty && page == 1 {
                                Button(stage == 1 ? "명세 편집" : "설계 편집") { editIndex = i; show("설계 편집") }.buttonStyle(OrchButton()).fixedSize()
                            }
                        }
                        if stage == 2 { HStack(spacing:10) { tag; title }; functionDesign(p,page) }
                        else {
                            let endpoint = endpointParts(p.endpoint), spec = page == 1
                            // 태그와 메서드를 같은 열에 두어야 가운데가 맞고, 제목과 경로의 시작 위치도 같아진다.
                            Grid(alignment:.leading,horizontalSpacing:10,verticalSpacing:12) {
                                GridRow { tag.fixedSize().gridColumnAlignment(.center); title }
                                if let none = p.noAPI { GridRow(alignment:.firstTextBaseline) { pill(none.label,none.waiting == nil ? .gray : amber).fixedSize(); VStack(alignment:.leading,spacing:5) { if let api = none.waiting { Text("기다리는 API · " + api).bold().fixedSize(horizontal:false,vertical:true) }; specText(none.reason) } } } else {
                                GridRow(alignment:.firstTextBaseline) {
                                    if let method = endpoint.method {
                                        if spec { Text(method).font(.system(size:15,weight:.bold)).foregroundStyle(endpoint.color).fixedSize() } else { pill(method,endpoint.color).fixedSize() }
                                    } else { Color.clear.frame(width:0,height:0) }
                                    Text(endpoint.path).font(spec ? .system(size:15,weight:.semibold) : .body).foregroundStyle(spec ? ink : purple).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                                }
                                }
                            }.fixedSize(horizontal:false,vertical:true)
                            if let none = p.noAPI { targetList(none.targets).padding(.bottom,spec ? 24 : 0) } else if spec { apiOverview(p) }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                if stage == 1 && page == 1 && p.noAPI == nil { apiSpec(p,narrow:!lazy) }
            }
            // API 명세의 글자는 천 개가 넘어 한 번에 만들면 1초 넘게 걸린다. 보이는 행만 만들고, 스크롤 높이 추정이 크게 어긋나지 않도록 행의 크기를 고르게 나눈다.
            // 폭이 좁은 비교 시트는 행 높이의 차이가 커서 추정이 맞지 않으므로 lazy를 끈다.
            let objects = objectList(stage == 1 && page == 1 && !plans.isEmpty ? f.commonObjects : [])
            if lazy && stage == 1 && !plans.isEmpty { LazyVStack(alignment:.leading,spacing:16) { rows; objects } } else { rows; objects }
        }
    }

    private var architecture: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack { Text("컴포넌트 다이어그램").font(.headline); Spacer(); badge("C4 · Level 3",purple) }
            if let graph = f.architectureData { ArchitectureMap(graph:graph,requirements:Dictionary(zip(f.requirementIndices,f.plans).filter { $1.noAPI == nil }.map { ($1.endpoint,[f.requirementID(at:$0)]) },uniquingKeysWith:+)) }
        }
    }
    private func functionDesign(_ p:Plan,_ page:Int) -> some View {
        let p = p.tidy, detail = p.detail
        let steps = detail.steps
        return VStack(alignment:.leading,spacing:12) {
            Text(p.function).font(.body.bold()).foregroundStyle(purple)
            if page == 0 {
                Text("호출 순서").font(.caption.bold())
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
                            bulletList(sentences(parts.count > 1 ? parts.dropFirst().joined(separator:" · ") : steps[i]))
                        }
                    }
                }
                VStack(alignment:.leading,spacing:10) {
                    designField(p.noAPI == nil ? "DB 처리와 트랜잭션" : "데이터 저장과 트랜잭션",detail.storage,list:true)
                    HStack(alignment:.top) { badge("정상",green); Text(detail.result) }
                    HStack(alignment:.top) { badge("예외",amber); Text(p.risk + " " + p.mitigation) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(12).background(mist,in:RoundedRectangle(cornerRadius:9))
            } else {
                designField("예외 조건",p.risk)
                designField("대응 방법",p.mitigation)
            }
        }
    }

    private func targetList(_ targets:[NoAPI.Target]) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Text("고칠 대상").font(.callout.bold()).foregroundStyle(purple)
            Grid(alignment:.leading,horizontalSpacing:10,verticalSpacing:14) {
                ForEach(targets.indices,id:\.self) { i in
                    GridRow(alignment:.firstTextBaseline) {
                        pill(targets[i].kind,purple).fixedSize()
                        VStack(alignment:.leading,spacing:5) { Text(codeText(targets[i].name)).bold().fixedSize(horizontal:false,vertical:true); specText(targets[i].change) }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
        }.padding(.top,12)
    }
    private func apiOverview(_ p:Plan) -> some View {
        let notes = p.unwrapped.requestBlocks.filter { $0.0 == "참고" }
        return VStack(alignment:.leading,spacing:32) {
            if p.summary != nil || p.caution != nil {
                VStack(alignment:.leading,spacing:16) {
                    if let summary = p.summary { specText(summary) }
                    if let caution = p.caution { cautionBox(caution) }
                }
            }
            VStack(alignment:.leading,spacing:20) {
                designField("인증·권한",p.auth)
                designField("데이터와 제약 조건",p.model)
                ForEach(notes.indices,id:\.self) { designField(notes[$0].0,notes[$0].1) }
            }
        }.padding(.top,12)
    }
    /// LazyVStack의 행이 되도록 묶지 않고 나열한다.
    @ViewBuilder private func apiSpec(_ p:Plan,narrow:Bool) -> some View {
        let params = p.parameters, codes = p.unwrapped.requestBlocks.filter { $0.0 != "참고" && $0.1.filter { !$0.isWhitespace } != "{}" }
        specColumns(narrow:narrow || codes.isEmpty) {
            if !p.templated && !params.isEmpty && params.allSatisfy({ $0.description?.nonEmpty == nil }) { Text("파라미터 설명이 없는 예전 설계입니다. 설계를 다시 실행하면 채워집니다.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
            paramList(params)
        } code: {
            ForEach(codes.indices,id:\.self) { j in jsonBlock(codes[j].1,title:codes.count == 1 ? "요청" : "요청 · " + (["경로 매개변수":"Path","쿼리 매개변수":"Query","요청 헤더":"Header"][codes[j].0] ?? "Body")) }
        }.padding(.top,16)
        VStack(alignment:.leading,spacing:18) { specTitle("Response"); responseList(p.responses,narrow:narrow) }.padding(.top,16).padding(.bottom,24)
    }
    private func specTitle(_ text:String) -> some View { Text(text).font(.system(size:15,weight:.bold)) }
    private func specText(_ text:String) -> some View { Text(codeText(text)).lineSpacing(5).fixedSize(horizontal:false,vertical:true) }
    private func cautionBox(_ text:String) -> some View {
        HStack(spacing:0) {
            Image(systemName:"exclamationmark.circle").font(.system(size:16)).foregroundStyle(amber).frame(width:46).frame(maxHeight:.infinity).background(amber.opacity(0.1)).accessibilityLabel("주의")
            specText(text).padding(.horizontal,16).padding(.vertical,14).frame(maxWidth:.infinity,alignment:.leading)
        }.fixedSize(horizontal:false,vertical:true).clipShape(RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).strokeBorder(amber.opacity(0.6)))
    }

    private func paramList(_ params:[APIParam]) -> some View {
        VStack(alignment:.leading,spacing:28) {
            if params.isEmpty { Text("요청 파라미터 없음").foregroundStyle(.secondary) }
            ForEach([("path","Path 파라미터"),("query","Query 파라미터"),("header","Header 파라미터"),("body","Request Body 파라미터")],id:\.0) { location, title in
                let items = params.filter { $0.place == location }
                if !items.isEmpty { VStack(alignment:.leading,spacing:14) { specTitle(title); fieldList(items,required:true) } }
            }
        }
    }
    /// 요청 파라미터, 응답 필드, 공통 객체가 모두 이 목록을 씁니다. 순서는 의미, 가능한 값, 조건부 필수, 제약입니다.
    private func fieldList(_ fields:[APIParam],required:Bool = false) -> some View {
        let items = paramTree(fields)
        return VStack(alignment:.leading,spacing:0) {
            ForEach(items.indices,id:\.self) { k in
                let item = items[k].item, depth = items[k].depth, childNext = k + 1 < items.count && items[k+1].depth > 0 // 하위 필드는 부모와 한 묶음으로 보이게 간격을 줄인다.
                if depth == 0 { Divider() }
                HStack(alignment:.top,spacing:8) {
                if depth > 0 { Path { $0.move(to:CGPoint(x:1,y:0)); $0.addLine(to:CGPoint(x:1,y:9)); $0.addLine(to:CGPoint(x:10,y:9)) }.stroke(ink.opacity(0.35),lineWidth:1.5).frame(width:11,height:12).accessibilityHidden(true) }
                VStack(alignment:.leading,spacing:10) {
                    HStack(spacing:7) {
                        Text(verbatim:items[k].label).bold()
                        if required && item.required == true && item.requiredWhen == nil { Text("필수").foregroundStyle(.red); Text("·").foregroundStyle(.secondary) }
                        if let type = item.type { Text(verbatim:type).foregroundStyle(green) }
                    }
                    ForEach([item.description,item.choices,required ? item.requiredWhen : nil,item.constraint].enumerated().filter { $0.element?.isEmpty == false },id:\.offset) { row, note in
                        Text(codeText(note!)).fontWeight(row == 2 ? .bold : .regular).foregroundStyle(ink.opacity(row == 2 ? 1 : 0.72)).lineSpacing(10).fixedSize(horizontal:false,vertical:true)
                    }
                }
                }.padding(.top,depth == 0 ? 24 : 2).padding(.bottom,childNext ? 20 : 34).padding(.leading,depth == 0 ? 0 : CGFloat(depth)*20 - 12)
            }
        }
    }
    @ViewBuilder private func objectList(_ objects:[APIObject]) -> some View {
        if !objects.isEmpty {
            VStack(alignment:.leading,spacing:24) { Divider(); Text("공통 객체").font(.system(size:20,weight:.bold)) }
            ForEach(objects,id:\.name) { o in
                VStack(alignment:.leading,spacing:14) {
                    specTitle(o.name + " 객체")
                    if let description = o.description { specText(description) }
                    VStack(alignment:.leading,spacing:16) { Text("객체 상세").font(.callout.bold()).foregroundStyle(purple); fieldList(o.fields) }
                }.padding(.top,16).padding(.bottom,o.name == objects.last?.name ? 24 : 0)
            }
        }
    }

    private func responseList(_ entries:[APIResponse],narrow:Bool) -> some View {
        VStack(alignment:.leading,spacing:24) {
            ForEach([true,false],id:\.self) { success in
                let indices = entries.indices.filter { entries[$0].success == success }
                let color: Color = success ? green : .red
                if !indices.isEmpty {
                    VStack(alignment:.leading,spacing:14) {
                        Text((success ? "성공" : "실패") + " \(indices.count)").font(.callout.bold()).foregroundStyle(color)
                        if !success { FailureList(entries:indices.map { entries[$0] },narrow:narrow) }
                        else { ForEach(indices,id:\.self) { j in
                            let response = entries[j]
                            let heading = HStack(spacing:10) { badge(APIResponse.label(response.status),color); Text(response.condition); Spacer() }
                            if response.noBody { VStack(alignment:.leading,spacing:8) { heading; Text("응답 본문 없음").foregroundStyle(.secondary) }.padding(.leading,20) }
                            else {
                                DisclosureGroup {
                                    specColumns(narrow:narrow,indent:20) { responseFields(response) } code: { jsonBlock(response.body,title:"응답") }.padding(.vertical,4)
                                } label: { heading }.disclosureGroupStyle(OrchDisclosure())
                            }
                        } }
                    }
                }
            }
        }
    }

    @ViewBuilder private func responseFields(_ response:APIResponse) -> some View {
        let detail = response.explained(f.apiObjects ?? [])
        if detail.intro != nil || !detail.fields.isEmpty {
            VStack(alignment:.leading,spacing:18) {
                if let intro = detail.intro { specText(intro) }
                if !detail.fields.isEmpty { VStack(alignment:.leading,spacing:16) { Text("응답 필드").font(.callout.bold()).foregroundStyle(purple); fieldList(detail.fields) } }
                if let object = detail.object {
                    DisclosureGroup {
                        VStack(alignment:.leading,spacing:16) { if let description = object.description { specText(description) }; fieldList(object.fields) }.padding(.top,4)
                    } label: { Text(object.name + " 객체 상세").bold() }.disclosureGroupStyle(OrchDisclosure())
                }
            }.padding(.bottom,10)
        }
    }

    private func bulletList(_ lines:[String]) -> some View {
        VStack(alignment:.leading,spacing:8) {
            ForEach(lines.indices,id:\.self) { i in
                HStack(alignment:.firstTextBaseline,spacing:8) { Text("•").foregroundStyle(.secondary); Text(codeText(lines[i])).lineSpacing(5).fixedSize(horizontal:false,vertical:true) }
            }
        }
    }
    private func designField(_ label:String, _ value:String, list:Bool = false) -> some View {
        let lines = sentences(value)
        return VStack(alignment:.leading,spacing:8) {
            Text(label).font(.callout.bold()).foregroundStyle(purple)
            if list || lines.count > 1 { bulletList(lines) }
            else { Text(codeText(value)).lineSpacing(5) }
        }
    }
}

/// 왼쪽에 필드 설명, 오른쪽에 JSON을 둔다. 토글 안쪽은 들여쓴 만큼(indent) 왼쪽 열만 줄여서 요청과 응답의 JSON 상자를 세로로 맞춘다. 폭이 좁으면 위아래로 놓는다.
@ViewBuilder private func specColumns(narrow:Bool,indent:CGFloat = 0,@ViewBuilder fields:() -> some View,@ViewBuilder code:() -> some View) -> some View {
    if narrow { VStack(alignment:.leading,spacing:20) { fields(); code() }.frame(maxWidth:.infinity,alignment:.leading) }
    else {
        HStack(alignment:.top,spacing:36 - indent) {
            VStack(alignment:.leading,spacing:20) { fields() }.padding(.trailing,indent).frame(maxWidth:.infinity,alignment:.leading)
            VStack(alignment:.leading,spacing:14) { code() }.frame(minWidth:280,maxWidth:.infinity,alignment:.leading)
        }
    }
}
/// 실패 응답은 왼쪽 목록에서 고른 하나의 본문만 오른쪽에 보여 준다. 예전 데이터의 응답은 읽을 때마다 id가 바뀌므로 순서 번호로 기억한다.
private struct FailureList: View {
    let entries:[APIResponse], narrow:Bool
    @State var selected = 0
    var body: some View {
        let current = entries.indices.contains(selected) ? selected : 0
        specColumns(narrow:narrow) {
            VStack(alignment:.leading,spacing:4) {
                ForEach(entries.indices,id:\.self) { i in
                    Button { selected = i } label: {
                        let badge = pill(APIResponse.label(entries[i].status),.red).fixedSize()
                        let condition = Text(entries[i].condition).multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                        // 한 줄에 다 들어가지 않으면 긴 조건이 좁은 열에 몰리므로 배지 아래에 놓는다.
                        ViewThatFits(in:.horizontal) {
                            HStack(spacing:10) { badge; condition }
                            VStack(alignment:.leading,spacing:6) { badge; condition }
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(10).background(i == current ? purple.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
                    }.buttonStyle(.plain).textSelection(.disabled).accessibilityAddTraits(i == current ? .isSelected : [])
                }
            }
        } code: {
            let response = entries[current]
            if response.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { Text("응답 본문 없음").foregroundStyle(.secondary).padding(.vertical,10) }
            else { jsonBlock(response.body,title:"응답 · \(response.status)") }
        }
    }
}

/// 짝이 맞는 백틱 안의 글자를 옅은 회색 배경의 파란색 코드 값으로 바꿉니다. 짝이 없는 백틱은 글자 그대로 둡니다.
/// 배경의 좌우 여백은 줄바꿈 없는 공백(U+00A0)입니다. U+202F는 더블 클릭에 함께 선택될 수 있고 U+2009는 그 자리에서 줄이 바뀔 수 있습니다.
/// 주의: 글꼴을 직접 지정한 Text에서는 한국어 환경의 줄바꿈이 달라져 왼쪽 여백만 줄 끝에 남을 수 있습니다.
func codeText(_ text:String) -> AttributedString {
    let parts = text.components(separatedBy:"`")
    return parts.indices.reduce(into:AttributedString()) { out, i in
        let inside = i % 2 == 1, open = inside && i == parts.count - 1
        var piece = AttributedString(open ? "`" + parts[i] : inside && parts[i].isEmpty ? "``" : parts[i])
        if inside && !open && !parts[i].isEmpty { piece = codeSpan(parts[i]) }
        out += piece
    }
}
func codeSpan(_ text:String) -> AttributedString {
    var pad = AttributedString("\u{a0}"); pad.kern = 1
    var piece = pad + AttributedString(text) + pad
    piece.backgroundColor = ink.opacity(0.08); piece.foregroundColor = Color(red:49/255,green:130/255,blue:246/255)
    return piece
}

/// 기본 글꼴은 공백이 좁아 들여쓰기가 보이지 않으므로 표시할 때만 줄 앞 공백을 세 배로 늘립니다. 복사할 때는 원문을 씁니다.
func jsonDisplay(_ text:String) -> String {
    text.components(separatedBy:"\n").map { line in
        let body = line.drop { $0 == " " }
        return String(repeating:" ",count:(line.count - body.count)*3) + body.replacingOccurrences(of:#"^("(?:[^"\\]|\\.)*") : "#,with:"$1: ",options:.regularExpression)
    }.joined(separator:"\n")
}
func jsonBlock(_ raw:String, title:String? = nil) -> some View {
    let text = raw.replacingOccurrences(of:#"(?<!\\)\\/"#,with:"/",options:.regularExpression) // JSONSerialization이 붙인 \/ 이스케이프를 뗀다.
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
