import SwiftUI

private let tools = ["Claude Code", "Codex", "Gemini"]
private let efforts = ["Minimal", "Low", "Medium", "High", "XHigh", "Max"]
private struct Account: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = "", api = true, server = "", allowed = ["Claude Code"]
    var models: [String:[String]] = [:]
    var error = ""
    var origin: String { "agent:\(id)" }
    var method: String { api ? "API 키" : "Claude 구독" }
    var destination: String { server.isEmpty ? allowed.joined(separator: ",") : server }
    var available: [String] { allowed.filter { models[$0]?.isEmpty == false } }
    func checked(_ secret: String = "") async -> Self {
        var result = self
        result.models = [:]; result.error = ""
        do {
            if api {
                try AgentAPI.validate(server: server)
                let saved = secret.isEmpty ? try await Login.loadDetached(origin: origin) : nil
                guard !secret.isEmpty || saved?.username == destination else {
                    result.error = "수정에서 API 키를 다시 입력해 주세요."; return result
                }
                for cli in allowed {
                    do { result.models[cli] = try await AgentAPI.models(cli:cli, server:server, key:saved?.password ?? secret) }
                    catch { result.error += "\(cli): \(error.localizedDescription)\n" }
                }
                result.error = result.error.trimmingCharacters(in:.newlines)
            } else {
                let aliases = try await ClaudeSession.models()
                result.models[tools[0]] = aliases
                let versions = await ClaudeSession.resolve(aliases)
                if !versions.isEmpty { UserDefaults.standard.set(versions, forKey: versionStorage) }
            }
        } catch { result.error = error.localizedDescription }
        return result
    }
}
private struct Assignment: Codable, Equatable {
    var account: UUID?
    var cli = "", model = "", effort = ""
}
private struct Settings: Codable, Equatable {
    static let storage = "orch.agents.v1"
    var accounts: [Account] = []
    var rows = Array(repeating:Assignment(), count:7)
    // 기존 설정 파일에는 프리셋이 없습니다.
    var presets: [String:[Assignment]]?
    mutating func applyPreset(_ name: String) -> [String] {
        guard let saved = presets?[name], saved.count == rows.count else { return Array(stages.prefix(7)) }
        let missing = saved.indices.filter { i in
            let row = saved[i]
            guard let id = row.account else { return false }
            guard let a = accounts.first(where: { $0.id == id }), !a.available.isEmpty, row.cli.isEmpty || a.available.contains(row.cli) else { return true }
            return !row.model.isEmpty && a.models[row.cli]?.contains(row.model) != true
        }
        if missing.isEmpty { rows = saved }
        return missing.map { stages[$0] }
    }
    // 끌어온 계정이 놓은 카드의 자리를 차지합니다.
    mutating func move(_ id: UUID, onto target: UUID) {
        guard let from = accounts.firstIndex(where:{ $0.id == id }), let to = accounts.firstIndex(where:{ $0.id == target }), from != to else { return }
        accounts.move(fromOffsets:[from], toOffset: to > from ? to + 1 : to)
    }
    mutating func update(_ item: Account, delete: Bool = false) {
        if delete { accounts.removeAll { $0.id == item.id } }
        else if let i = accounts.firstIndex(where: { $0.id == item.id }) { accounts[i] = item }
        else { accounts.append(item) }
        for i in rows.indices where rows[i].account == item.id {
            let row = rows[i]
            if delete || item.available.isEmpty { rows[i] = Assignment() }
            else if !item.available.contains(row.cli) { rows[i] = Assignment(account:item.id) }
            else if item.models[row.cli]?.contains(row.model) != true { rows[i] = Assignment(account:item.id,cli:row.cli) }
        }
    }
}
struct AgentSettings: View {
    let close: () -> Void
    let featuresLocked: Bool
    @State var category = "단계별 설정"
    let applyGates: ([Bool]) -> Void
    private let categories = [("단계별 설정","person.2"),("계정 연결","key"),("승인 설정","slider.horizontal.3"),("알림","bell"),("환경 변수","wrench.and.screwdriver"),("저장소 연동","arrow.triangle.branch"),("Obsidian","doc.text")]
    @State private var gates = savedGates(UserDefaults.standard.array(forKey:gatesKey))
    @State private var sourceStart = UserDefaults.standard.string(forKey:sourceStartKey) ?? ""
    @State private var agentMinutes = UserDefaults.standard.integer(forKey:AnalysisJob.minutesKey)
    @State private var goalMinutes = stageGoal(UserDefaults.standard.integer(forKey:stageGoalKey))
    @State private var config = restore(Settings.self,key:Settings.storage).value ?? Settings()
    @State private var locked = restore(Settings.self,key:Settings.storage).failed
    @State private var editing: Account?
    @State private var checking: UUID?
    private var accounts: Bool { category == "계정 연결" }
    @State private var preset = ""
    @State private var draftName = ""
    @State private var savingPreset = false
    @State private var deletingPreset = false
    @State private var missing: [String] = []
    @State private var browsing = false
    @State private var question: (title:String,message:String,button:String,role:OrchButton.Kind,action:() -> Void) = ("","","",.primary,{})
    @State private var asking = false
    private func ask(_ title:String,_ message:String,_ button:String,_ role:OrchButton.Kind,_ action:@escaping () -> Void) { question = (title,message,button,role,action); asking = true }
    private var ready: [Account] { config.accounts.filter { !$0.available.isEmpty } }
    var body: some View {
        VStack(alignment:.leading, spacing:0) {
            HStack {
                VStack(alignment:.leading,spacing:3) { Text("설정").font(.title2.bold()); Text("설정은 자동으로 저장되며 모든 프로젝트에 적용됩니다.").font(.callout) }; Spacer()
                Button("닫기", action:close).keyboardShortcut(.cancelAction).disabled(checking != nil).buttonStyle(OrchButton())
            }.padding(.horizontal,24).padding(.vertical,18)
            Divider()
            HStack(spacing:0) {
                VStack(alignment:.leading,spacing:4) {
                    ForEach(categories,id:\.0) { name,icon in
                        Button { category = name } label: {
                            HStack(spacing:9) { Image(systemName:icon).frame(width:20); Text(name).lineLimit(1).fixedSize(); Spacer(minLength:0) }
                                .frame(height:22).padding(9).background(category == name ? purple.opacity(0.11) : .clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                }.padding(16).frame(width:190).background(mist)
                Divider()
                VStack(alignment:.leading,spacing:18) {
                    if category == "승인 설정" { approval } else if category == "알림" { NoticeSettings() } else if category == "환경 변수" { environment } else if category == "저장소 연동" { IntegrationSettings() } else if category == "Obsidian" { ObsidianSettings(confirm:ask,locked:featuresLocked) } else { agents }
                }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
        }.frame(width:1150,height:660).controlSize(.large)
        .onChange(of:config) { _, value in
            if !locked, let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data,forKey:Settings.storage) }
        }
        .onChange(of:gates) { _, value in applyGates(value) }
        .onChange(of:sourceStart) { _, value in UserDefaults.standard.set(value,forKey:sourceStartKey) }
        .onChange(of:agentMinutes) { _, value in UserDefaults.standard.set(value,forKey:AnalysisJob.minutesKey) }
        .onChange(of:goalMinutes) { _, value in UserDefaults.standard.set(value,forKey:stageGoalKey) }
        .sheet(item:$editing) { item in
            AccountEditor(original:item, config:$config) { editing = nil }
        }
        .orchConfirm("프리셋을 적용할 수 없습니다",isPresented:Binding(get:{ !missing.isEmpty },set:{ if !$0 { missing = [] } }),message:"다음 단계에서 사용할 계정이나 모델을 찾지 못했습니다. 현재 설정은 그대로 유지됩니다.\n\n" + missing.joined(separator:", "),cancel:nil)
        .orchConfirm(question.title,isPresented:$asking,message:question.message,confirm:question.button,role:question.role,action:question.action)
        .orchConfirm("‘\(preset)’ 프리셋을 삭제할까요?",isPresented:$deletingPreset,message:"현재 단계별 설정은 그대로 유지됩니다.",confirm:"삭제",role:.danger) { config.presets?[preset] = nil; preset = "" }
    }
    private var approval: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("승인 설정").font(.title3.bold())
            Text("직접 승인할 단계를 선택하세요. 선택하지 않은 단계는 Orch가 자동으로 승인합니다.")
            VStack(spacing:0) { ForEach(0..<3,id:\.self) { i in
                if i > 0 { Divider() }
                Toggle(stages[i],isOn:$gates[i]).toggleStyle(OrchToggle()).padding(.horizontal,20).frame(height:52)
            } }.panel().frame(maxWidth:520).disabled(featuresLocked)
        }
    }
    private var environment: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("환경 변수").font(.title3.bold())
            if browsing {
                FolderBrowser(path:startFolder(sourceStart,home:""),git:false,cancel:{ browsing = false }) { sourceStart = $0; browsing = false }
            } else { ScrollView { VStack(spacing:12) {
                variable("소스 폴더 기본 시작 위치","프로젝트에 소스 폴더를 연결할 때 폴더 선택 창이 처음 열리는 위치입니다. 비워 두면 홈 폴더에서 시작합니다.") {
                    HStack {
                        OrchInput(hint:"~/경로",text:$sourceStart)
                        Button("폴더 선택") { browsing = true }
                        Button("기본값") { sourceStart = "" }.disabled(sourceStart.isEmpty)
                    }.buttonStyle(OrchButton())
                    if !sourceStart.isEmpty && startFolder(sourceStart,home:"").isEmpty { Text("존재하는 폴더가 아닙니다. 폴더 선택 창은 홈 폴더에서 시작합니다.").foregroundStyle(.red) }
                }
                variable("에이전트 작업 시간 제한","에이전트 작업 한 건이 이 시간을 넘기면 중단하고 에이전트가 바꾼 파일을 되돌립니다. 등록한 명령이 바꾼 파일은 되돌리지 않습니다. 기본값은 명령 실행을 허용한 작업 60분, Claude Code가 파일이나 할 일 목록을 다루는 작업 30분, 그 밖의 작업 10분입니다. 명령의 승인을 기다리는 시간은 빼고 셉니다.") {
                    HStack {
                        OrchSelect("시간 제한",selection:$agentMinutes,options:[(0,"기본값")] + [10,20,30,45,60,90,120].map { ($0,"\($0)분") }).frame(width:140)
                        Spacer()
                    }
                }
                variable("한 단계의 목표 시간","에이전트가 한 단계에서 이 시간을 넘기면 Agent 화면의 경과 시간을 주황색으로 표시하고 알림을 한 번 보냅니다. 작업은 중단하지 않습니다. 순서와 명령의 승인을 기다리는 시간은 빼고 셉니다. 알림은 ‘실패와 확인 필요’를 켜 두었을 때만 보냅니다.") {
                    HStack {
                        OrchSelect("목표 시간",selection:$goalMinutes,options:[(30,"30분"),(60,"1시간"),(120,"2시간"),(-1,"사용 안 함")]).frame(width:140)
                        Spacer()
                    }
                }
            } } }
        }
    }
    private func variable<Field: View>(_ name:String,_ detail:String,@ViewBuilder field:() -> Field) -> some View {
        VStack(alignment:.leading,spacing:8) { Text(name).bold(); Text(detail).font(.callout); field() }
            .frame(maxWidth:.infinity,alignment:.leading).padding(20).panel()
    }
    @ViewBuilder private var agents: some View {
            HStack {
                Text(accounts ? "계정 연결" : "단계별 설정").font(.title3.bold()); Spacer()
                if accounts { Button("＋ 계정 추가") { editing = Account() }.buttonStyle(OrchButton(.primary)).disabled(checking != nil) }
                else { presetBar.disabled(checking != nil) }
            }
            ScrollView {
                if accounts {
                    if config.accounts.isEmpty { Text("계정을 추가한 뒤 연결을 확인해 주세요.").padding(32) }
                    ForEach(config.accounts) { account in
                        card(account)
                            .draggable(account.id.uuidString)
                            .dropDestination(for:String.self) { ids, _ in
                                guard checking == nil, let id = ids.first.flatMap(UUID.init(uuidString:)) else { return false }
                                config.move(id, onto:account.id); return true
                            }
                    }
                } else if ready.isEmpty {
                    HStack(alignment:.center,spacing:16) {
                        Text("먼저 사용할 계정의 연결을 확인해 주세요.")
                        Button("계정 연결로 이동") { category = "계정 연결" }.buttonStyle(OrchButton(.primary))
                    }.frame(maxWidth:.infinity).padding(24).panel()
                } else { table }
            }
            if locked { HStack {
                Text("저장된 에이전트 설정을 읽지 못해 원본을 백업했습니다. 지금 값은 기본값이며 저장되지 않습니다.").foregroundStyle(.red); Spacer()
                Button("기본값으로 새로 시작") { locked = false; if let data = try? JSONEncoder().encode(config) { UserDefaults.standard.set(data,forKey:Settings.storage) } }.buttonStyle(OrchButton())
            } }
    }
    private var presetBar: some View {
        let names = (config.presets ?? [:]).keys.sorted()
        let matches = config.presets?[preset] == config.rows
        return HStack(spacing:8) {
            OrchSelect("프리셋",selection:$preset,options:[("",names.isEmpty ? "저장된 프리셋 없음" : "프리셋 선택")] + names.map { ($0,$0) }).frame(width:190).disabled(names.isEmpty)
            if !names.isEmpty {
                Button(matches ? "적용됨" : "적용") { missing = config.applyPreset(preset) }
                    .disabled(preset.isEmpty || matches)
                Button { deletingPreset = true } label: { Image(systemName:"trash") }
                    .help("프리셋 삭제").accessibilityLabel("프리셋 삭제").disabled(preset.isEmpty)
            }
            Button { draftName = matches ? "" : preset; savingPreset = true } label: { Label("프리셋 저장",systemImage:"bookmark") }
                .disabled(!config.rows.contains { $0.account != nil })
                .sheet(isPresented:$savingPreset) { presetEditor }
        }.buttonStyle(OrchButton())
    }
    private var presetEditor: some View {
        let name = draftName.trimmingCharacters(in:.whitespacesAndNewlines)
        let exists = config.presets?[name] != nil
        return VStack(alignment:.leading,spacing:16) {
            Text("프리셋 저장").font(.title3.bold())
            OrchInput(hint:"프리셋 이름",text:$draftName)
            Text(exists ? "‘\(name)’에 저장된 설정을 현재 설정으로 덮어씁니다." : "계정, CLI, 모델, 추론 강도를 7개 단계 모두 저장합니다.").foregroundStyle(exists ? amber : ink)
            HStack {
                Spacer(); Button("취소") { savingPreset = false }.keyboardShortcut(.cancelAction)
                Button(exists ? "덮어쓰기" : "저장") {
                    if config.presets == nil { config.presets = [:] }
                    config.presets?[name] = config.rows
                    preset = name; savingPreset = false
                }.buttonStyle(OrchButton(.primary)).disabled(name.isEmpty)
            }
        }.padding(24).frame(width:420).buttonStyle(OrchButton()).foregroundStyle(ink)
    }
    private func card(_ item: Account) -> some View {
        let busy = checking == item.id
        let status = busy ? "확인 중" : !item.error.isEmpty ? (item.available.isEmpty ? "연결 실패" : "일부 연결됨") : item.available.isEmpty ? "확인 전" : "연결됨"
        let color = busy ? purple : !item.error.isEmpty ? amber : item.available.isEmpty ? ink : green
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                Image(systemName:"line.3.horizontal").foregroundStyle(ink.opacity(0.4)).help("끌어서 순서 변경")
                Image(systemName:item.api ? "key.fill" : "person.fill")
                    .font(.title3).foregroundStyle(purple).frame(width:40,height:40)
                    .background(purple.opacity(0.09),in:RoundedRectangle(cornerRadius:11))
                VStack(alignment:.leading,spacing:4) {
                    HStack(spacing:10) {
                        Text(item.name).font(.system(size:16,weight:.semibold)).lineLimit(1).help(item.name)
                        HStack(spacing:5) {
                            Circle().fill(color).frame(width:6,height:6)
                            Text(status).font(.callout.weight(.medium))
                        }.foregroundStyle(color).padding(.horizontal,8).padding(.vertical,3)
                            .background(color.opacity(0.09),in:Capsule()).fixedSize()
                    }
                    Text(item.method + (item.server.isEmpty ? "" : "  ·  " + item.server))
                        .font(.callout).lineLimit(1).help(item.server).textSelection(.enabled)
                }
                Spacer()
                HStack(spacing:10) {
                    Button { editing = item } label: { Label("수정",systemImage:"pencil") }
                    Button {
                        checking = item.id
                        Task { let result = await item.checked(); config.update(result); checking = nil }
                    } label: { Label("연결 확인",systemImage:"arrow.clockwise") }
                }.buttonStyle(OrchButton(small:true)).disabled(checking != nil)
            }.padding(.vertical,16)
            Divider()
            if item.api && !busy && editing == nil {
                AccountUsage(item:item)
                Divider()
            }
            Catalog(item:item,compact:true).padding(.vertical,12)
        }.padding(.horizontal,20).foregroundStyle(ink).panel().padding(2).padding(.bottom,8)
    }
    private var table: some View {
        VStack(spacing:0) {
            HStack {
                Text("V-model 단계").frame(width:136,alignment:.leading)
                Text("계정 · 결제 방식").frame(width:204,alignment:.leading)
                Text("CLI").frame(width:142,alignment:.leading)
                Text("모델").frame(maxWidth:.infinity,alignment:.leading)
                Text("추론 강도").frame(width:116,alignment:.leading)
            }.font(.callout.bold()).padding(12).background(mist)
            ForEach(config.rows.indices,id:\.self) { i in
                Divider(); row(i).padding(.horizontal,12).frame(height:49)
            }
        }.panel().disabled(checking != nil)
    }
    private func row(_ i:Int) -> some View {
        let r = config.rows[i], account = ready.first { $0.id == r.account }
        return HStack {
            HStack { Text("0\(i+1)").foregroundStyle(purple); Text(stages[i]).bold() }.frame(width:136,alignment:.leading)
            StageSelect(title:"계정",value:r.account?.uuidString ?? "",options:[""] + ready.map { $0.id.uuidString },label:{ id in
                guard let a = ready.first(where:{ $0.id.uuidString == id }) else { return "계정 선택" }
                return "\(a.name) · \(a.method)"
            }) { id in
                config.rows[i] = Assignment(account:UUID(uuidString:id))
            }.frame(width:204)
            StageSelect(title:"CLI",value:r.cli,options:account?.available ?? []) { cli in
                config.rows[i] = Assignment(account:r.account,cli:cli)
            }.frame(width:142)
            StageSelect(title:"모델",value:r.model,options:account?.models[r.cli] ?? [],label:{ modelLabel($0) },grouped:true) {
                config.rows[i] = Assignment(account:r.account,cli:r.cli,model:$0)
            }
            StageSelect(title:"추론 강도",value:r.effort,options:r.model.isEmpty ? [] : efforts) {
                config.rows[i].effort = $0
            }.frame(width:116)
        }
    }
}

private let versionStorage = "orch.claude.versions"
private func versionedName(_ id:String) -> String? {
    var parts = (id.split(separator:"[").first.map(String.init) ?? id).split(separator:"-").map(String.init)
    if parts.last?.count == 8, parts.last?.allSatisfy(\.isNumber) == true { parts.removeLast() }
    guard parts.count >= 3, parts[0] == "claude", parts[1].count > 0, parts[1].allSatisfy(\.isLetter) else { return nil }
    let numbers = parts[2...]
    guard numbers.allSatisfy({ $0.count <= 2 && $0.allSatisfy(\.isNumber) }) else { return nil }
    return parts[1].capitalized + " " + numbers.joined(separator:".")
}
private func modelLabel(_ id:String, versions:[String:String] = UserDefaults.standard.dictionary(forKey:versionStorage) as? [String:String] ?? [:]) -> String {
    if let full = versions[id], let name = versionedName(full) { return name }
    let name = id.split(separator:"/").last.map(String.init) ?? id
    let parts = name.split(separator:"-").map(String.init)
    return parts.map { word in
        switch word.lowercased() {
        case "gpt": return "GPT"
        case "claude","opus","haiku","sonnet","fable","codex","gemini": return word.capitalized
        default: return word
        }
    }.joined(separator:" ")
}
private func family(_ id:String) -> String {
    let words = modelLabel(id).split(separator:" ")
    for name in ["Opus","Sonnet","Haiku","Fable","GPT","Codex","Gemini"] where words.contains(Substring(name)) { return name }
    return "기타"
}
private func sortedModels(_ ids:[String]) -> [String] {
    let order = ["Opus","Sonnet","Haiku","Fable","GPT","Codex","Gemini","기타"]
    let entries = ids.map { id in
        let label = modelLabel(id)
        let version = label.split(whereSeparator:{ !$0.isNumber }).compactMap { Int($0) }
        return (id:id, rank:order.firstIndex(of:family(id)) ?? order.count, version:version)
    }
    return entries.sorted { a,b in
        if a.rank != b.rank { return a.rank < b.rank }
        if a.version != b.version { return b.version.lexicographicallyPrecedes(a.version) }
        return a.id < b.id
    }.map(\.id)
}
private struct StageSelect: View {
    let title: String
    let value: String
    let options: [String]
    var label: (String) -> String = { $0 }
    var grouped = false
    let select: (String) -> Void
    @State private var open = false
    @State private var query = ""
    @State private var cursor = 0
    @FocusState private var focused: Bool
    @FocusState private var listFocused: Bool
    private var searchable: Bool { grouped || options.count > 8 }
    private func display(_ id:String) -> String {
        let text = label(id)
        return grouped && options.contains(where:{ $0 != id && label($0) == text }) ? id : text
    }
    var body: some View {
        Button {
            query = ""; open = true
        } label: {
            HStack(spacing:6) {
                Text(value.isEmpty ? (title == "계정" ? "계정 선택" : "선택") : display(value)).lineLimit(1)
                Spacer(minLength:0)
                Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))
            }.padding(.horizontal,10).frame(maxWidth:.infinity,minHeight:32)
                .foregroundStyle(options.isEmpty ? ink.opacity(0.48) : ink)
                .background(options.isEmpty ? mist : Color.white,in:RoundedRectangle(cornerRadius:7))
                .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(open ? purple : ink.opacity(0.23)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(options.isEmpty).accessibilityLabel(title).accessibilityValue(display(value))
            .help(grouped && !value.isEmpty ? value : title)
            .popover(isPresented:$open) { menu }
    }
    private var menu: some View {
        let sorted = grouped ? sortedModels(options) : options
        let items = sorted.filter { query.isEmpty || label($0).localizedCaseInsensitiveContains(query) || (grouped && $0.localizedCaseInsensitiveContains(query)) }
        let groups = grouped ? Set(items.map(family)).count : 0
        return VStack(spacing:0) {
            if searchable {
                HStack {
                    Image(systemName:"magnifyingglass")
                    TextField("\(title) 검색",text:$query).textFieldStyle(.plain).focused($focused)
                        .onSubmit { if items.indices.contains(cursor) { choose(items[cursor]) } }
                }.padding(12)
                Divider()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing:0) {
                        if items.isEmpty { Text("검색 결과가 없습니다.").padding(14) }
                        ForEach(items.indices,id:\.self) { i in
                            let id = items[i]
                            if grouped && (i == 0 || family(items[i-1]) != family(id)) {
                                Text(family(id).uppercased()).font(.caption.bold()).foregroundStyle(purple)
                                    .padding(.leading,10).frame(maxWidth:.infinity,minHeight:27,alignment:.leading)
                            }
                            Button { choose(id) } label: {
                                HStack {
                                    Text(display(id)).lineLimit(1); Spacer()
                                    if id == value { Image(systemName:"checkmark").foregroundStyle(purple) }
                                }.padding(.horizontal,10).frame(height:32).contentShape(Rectangle())
                                    .background(id == value ? purple.opacity(0.12) : cursor == i ? mist : .clear,in:RoundedRectangle(cornerRadius:6))
                            }.buttonStyle(.plain).id(i).help(grouped ? id : label(id))
                                .onHover { if $0 { cursor = i } }
                        }
                    }.padding(6)
                }.frame(height:CGFloat(min(360,max(56,items.count*32 + groups*27 + 12))))
                    .onAppear { cursor = items.firstIndex(of:value) ?? 0; if searchable { focused = true } else { listFocused = true }; proxy.scrollTo(cursor) }
                    .onChange(of:query) { _,_ in cursor = 0; proxy.scrollTo(0,anchor:.top) }
                    .onChange(of:cursor) { _,i in proxy.scrollTo(i) }
            }
        }.frame(width:grouped ? 300 : title == "계정" ? 260 : 170).foregroundStyle(ink).background(.white)
            .focusable(!searchable).focused($listFocused)
            .onKeyPress(.downArrow) { cursor = max(0,min(items.count-1,cursor+1)); return .handled }
            .onKeyPress(.upArrow) { cursor = max(0,cursor-1); return .handled }
            .onKeyPress(.return) { if items.indices.contains(cursor) { choose(items[cursor]) }; return .handled }
            .onKeyPress(.escape) { open = false; return .handled }
    }
    private func choose(_ id:String) {
        open = false
        if id != value { select(id) }
    }
}

private struct AccountUsage: View {
    let item: Account
    @State private var usage: [AgentAPI.Usage] = []
    @State private var error = ""
    @State private var refresh = 0
    @State private var loading = false
    var body: some View {
        HStack(spacing:16) {
            if item.server.isEmpty {
                Text("사용량은 해당 서비스의 결제 페이지에서 확인해 주세요.")
            } else {
                if loading { ProgressView().progressViewStyle(OrchSpinner()); Text("사용량 조회 중…") }
                else if !error.isEmpty { Text(error) }
                else {
                    ForEach(usage,id:\.label) { value in
                        Text(value.label).fontWeight(.medium)
                        Text(String(format:"$%.2f",value.spent) + (value.limit.map { String(format:" / $%.2f",$0) } ?? "")).bold()
                        if let limit = value.limit, limit > 0 {
                            let ratio = value.spent / limit
                            Capsule().fill(ink.opacity(0.1)).frame(maxWidth:150).frame(height:6).overlay(alignment:.leading) { GeometryReader { g in Capsule().fill(ratio >= 0.9 ? amber : purple).frame(width:g.size.width * min(1,ratio)) } }.accessibilityLabel("사용률").accessibilityValue(String(format:"%.1f%%",ratio * 100))
                            Text(String(format:"%.1f%%",ratio * 100)).bold().foregroundStyle(ratio >= 0.9 ? amber : purple)
                        }
                    }
                }
                Spacer()
                Button { refresh += 1 } label: { Label("사용량 새로고침",systemImage:"arrow.clockwise") }
                    .buttonStyle(.plain).foregroundStyle(purple).disabled(loading)
            }
        }.font(.callout).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,12)
        .task(id:refresh) {
            guard !item.server.isEmpty else { return }
            loading = true; error = ""
            defer { loading = false }
            do {
                guard let saved = try await Login.loadDetached(origin:item.origin), saved.username == item.destination else {
                    error = "저장한 API 키를 확인해 주세요."; return
                }
                usage = try await AgentAPI.usage(server:item.server,key:saved.password)
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct Catalog: View {
    let item: Account
    var compact = false
    @State private var expanded = false
    @State private var collapsed = Set<String>()
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            if compact && !item.available.isEmpty {
                Button { expanded.toggle() } label: {
                    HStack(spacing:10) {
                        Image(systemName:expanded ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(width:12)
                        Text("모델").bold()
                        Text(item.available.map { "\($0) \(item.models[$0]?.count ?? 0)개" }.joined(separator:"  ·  ")).font(.callout)
                        Spacer()
                        Text(expanded ? "접기" : "펼치기").font(.callout).foregroundStyle(purple)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if !compact || expanded || item.available.isEmpty {
                ForEach(item.allowed,id:\.self) { cli in
                    let names = sortedModels(item.models[cli] ?? [])
                    let hidden = collapsed.contains(cli)
                    HStack(alignment:.top,spacing:12) {
                        Button {
                            if hidden { collapsed.remove(cli) } else { collapsed.insert(cli) }
                        } label: {
                            HStack(spacing:7) {
                                Image(systemName:hidden ? "chevron.right" : "chevron.down")
                                    .font(.system(size:10,weight:.semibold)).frame(width:11)
                                Text(cli).font(.body.weight(.semibold))
                                if !names.isEmpty {
                                    Text("\(names.count)").font(.caption.bold()).foregroundStyle(purple)
                                        .padding(.horizontal,6).padding(.vertical,2).background(purple.opacity(0.09),in:Capsule())
                                }
                            }.frame(width:134,height:26,alignment:.leading)
                        }.buttonStyle(.plain).disabled(names.isEmpty).help(hidden ? "모델 펼치기" : "모델 접기")
                        if !hidden && !names.isEmpty {
                            LazyVGrid(columns:[GridItem(.adaptive(minimum:162),spacing:8)],spacing:7) {
                                ForEach(names,id:\.self) { name in
                                    Text(item.api ? name : modelLabel(name)).font(.system(size:12,weight:.medium)).foregroundStyle(ink)
                                        .lineLimit(1).truncationMode(.middle).help(name).textSelection(.enabled)
                                        .padding(.horizontal,9).frame(maxWidth:.infinity,minHeight:26,alignment:.leading)
                                        .background(mist,in:RoundedRectangle(cornerRadius:6))
                                }
                            }
                        } else { Spacer() }
                    }
                }
            }
            if !item.api && !item.available.isEmpty { Text(ClaudeSession.catalogNote).font(.caption) }
            if !item.error.isEmpty { Text(item.error).foregroundStyle(.red) }
            else if item.available.isEmpty { Text("연결을 확인하면 모델 목록이 여기에 표시됩니다.").font(.callout) }
        }
    }
}
private struct AccountEditor: View {
    let original: Account
    @Binding var config: Settings
    let close: () -> Void
    @State private var draft: Account
    @State private var secret = ""
    @State private var message = ""
    @State private var busy = false
    @State private var confirming = false
    init(original: Account, config: Binding<Settings>, close: @escaping () -> Void) {
        self.original = original; _config = config; self.close = close; _draft = State(initialValue:original)
    }
    private var existing: Bool { config.accounts.contains { $0.id == original.id } }
    private var reuse: Bool { existing && original.api && draft.destination == original.destination }
    private var affected: String {
        config.rows.indices.filter { config.rows[$0].account == original.id }.map { stages[$0] }.joined(separator:", ")
    }
    private var valid: Bool {
        !draft.allowed.isEmpty && (!draft.api || ((!secret.isEmpty || reuse) && (!draft.server.isEmpty || draft.allowed.count == 1)))
    }
    private func invalidate() { draft.models = [:]; draft.error = ""; message = "" }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(existing ? "연결 수정" : "계정 추가").font(.title2.bold())
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Text("계정 이름").bold(); OrchInput(hint:"예: 개발용 계정",text:$draft.name)
                    OrchSegment(selection:$draft.api,options:[(true,"API 키"),(false,"Claude 구독 계정")]).accessibilityLabel("연결 방식").onChange(of:draft.api) { _, _ in
                        draft.allowed = [tools[0]]; draft.server = ""; secret = ""; invalidate()
                    }
                    if draft.api { apiFields } else {
                        Text("이 Mac에서 Claude Code에 로그인한 구독 계정을 사용합니다.")
                        Button("Claude 로그인") {
                            busy = true; invalidate()
                            Task {
                                do { try await ClaudeSession.login(); message = "터미널에서 로그인을 마친 뒤 연결을 확인해 주세요." }
                                catch { message = error.localizedDescription }
                                busy = false
                            }
                        }
                    }
                    Divider()
                    HStack {
                        Button(busy ? "확인 중…" : "연결 확인") {
                            busy = true; message = ""
                            Task { draft = await draft.checked(secret); busy = false }
                        }.disabled(!valid)
                        if !draft.available.isEmpty { Text(draft.error.isEmpty ? "연결 확인 완료" : "일부 CLI만 연결됨").foregroundStyle(green) }
                    }
                    Catalog(item:draft)
                }.padding(4).frame(maxWidth:.infinity,alignment:.leading)
            }
            if !message.isEmpty { Text(message).foregroundStyle(ink) }
            Divider()
            HStack {
                if existing { Button("계정 삭제") { confirming = true }.buttonStyle(OrchButton(.danger)) }
                Spacer(); Button("취소",action:close).keyboardShortcut(.cancelAction)
                Button("저장") { save() }.buttonStyle(OrchButton(.primary)).disabled(!valid || draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width:610,height:570).buttonStyle(OrchButton()).foregroundStyle(ink).disabled(busy).interactiveDismissDisabled(busy)
        .orchConfirm("‘\(original.name)’ 계정 연결을 삭제할까요?",isPresented:$confirming,
            message:(original.api ? "키체인에 저장한 API 키도 삭제합니다." : "Claude Code의 로그인 상태는 유지됩니다.") + (affected.isEmpty ? "" : "\n다음 단계에서 계정 배정이 해제됩니다: \(affected)"),confirm:"삭제",role:.danger) {
            do {
                if original.api { try Login.remove(origin:original.origin) }
                config.update(original,delete:true); close()
            } catch { message = error.localizedDescription }
        }
    }
    private var apiFields: some View {
        Group {
            Text("API 키").bold()
            OrchInput(hint:reuse ? "비워 두면 기존 키를 사용합니다." : "API 키를 입력해 주세요.",text:$secret,secure:true).onChange(of:secret) { _,_ in invalidate() }
            Text("서버 주소 (선택)").bold()
            OrchInput(hint:"비워 두면 선택한 CLI의 공식 서버를 사용합니다.",text:$draft.server).onChange(of:draft.server) { _,_ in invalidate() }
            Text("사용할 CLI").bold()
            if draft.server.isEmpty {
                OrchSegment(selection:Binding(get:{ draft.allowed.count == 1 ? draft.allowed[0] : "" },set:{ draft.allowed = [$0]; invalidate() }),options:tools.map { ($0,$0) }).accessibilityLabel("사용할 CLI")
            } else {
                HStack(spacing:28) { ForEach(tools,id:\.self) { cli in
                    Toggle(cli,isOn:Binding(get:{ draft.allowed.contains(cli) },set:{ on in
                        if on { draft.allowed.append(cli) } else { draft.allowed.removeAll { $0 == cli } }; invalidate()
                    })).toggleStyle(OrchToggle()).fixedSize()
                } }
            }
        }
    }
    private func save() {
        draft.name = draft.name.trimmingCharacters(in:.whitespacesAndNewlines)
        if config.accounts.contains(where:{ $0.id != draft.id && ($0.name == draft.name || (!$0.api && !draft.api)) }) {
            message = "이미 등록한 계정 이름이거나 Claude 구독 계정이 연결되어 있습니다."; return
        }
        do {
            if draft.api {
                try AgentAPI.validate(server:draft.server)
                if !secret.isEmpty { try Login(username:draft.destination,password:secret).save(origin:draft.origin) }
            } else if existing && original.api { try Login.remove(origin:original.origin) }
            config.update(draft); close()
        } catch { message = error.localizedDescription }
    }
}
#if AGENT_CHECK
@main enum AgentCheck {
    static func main() throws {
        let models = ["gw/opus-5.9","gw/opus-5.10","gw/opus-5","gw/sonnet-6","gw/gpt-1.1-sample-model-small","gw/gpt-1.3-sample-model-large"]
        precondition(sortedModels(models) == [models[1],models[0],models[2],models[3],models[5],models[4]])
        precondition(modelLabel(models[0]) == "Opus 5.9")
        precondition(versionedName("claude-fable-5-2") == "Fable 5.2" && versionedName("claude-opus-5-6") == "Opus 5.6")
        precondition(versionedName("claude-haiku-4-5-20251001") == "Haiku 4.5" && versionedName("claude-sonnet-5-6[1m]") == "Sonnet 5.6")
        precondition(versionedName("gpt-5") == nil && versionedName("claude-fable") == nil && versionedName("claude-x-5-abc") == nil)
        precondition(modelLabel("fable", versions:[:]) == "Fable" && modelLabel("fable", versions:["opus":"claude-opus-5-6"]) == "Fable")
        precondition(modelLabel("fable", versions:["fable":"claude-fable-5-2"]) == "Fable 5.2" && modelLabel("fable", versions:["fable":"bad"]) == "Fable")
        var s = Settings(), a = Account(), b = Account()
        a.models = [tools[0]:["test"]]; b.models = a.models
        s.update(a); s.update(b)
        s.rows[0] = Assignment(account:a.id)
        s.presets = ["partial":s.rows]
        s.update(a)
        precondition(s.rows[0].account == a.id && s.applyPreset("partial").isEmpty)
        s.presets = nil
        s.move(b.id, onto:a.id); precondition(s.accounts.map(\.id) == [b.id,a.id])
        s.move(b.id, onto:a.id); precondition(s.accounts.map(\.id) == [a.id,b.id])
        s.move(a.id, onto:a.id); precondition(s.accounts.map(\.id) == [a.id,b.id])
        s.rows[0] = Assignment(account:a.id,cli:tools[0],model:"test",effort:"High")
        s.rows[1] = s.rows[0]; s.rows[1].account = b.id
        let restored = try JSONDecoder().decode(Settings.self,from:JSONEncoder().encode(s))
        precondition(restored == s)
        s.presets = ["개발":s.rows]
        s.rows[0] = Assignment()
        var loaded = try JSONDecoder().decode(Settings.self,from:JSONEncoder().encode(s))
        precondition(loaded.applyPreset("개발").isEmpty && loaded.rows == restored.rows)
        loaded.accounts[0].models = [tools[0]:["other"]]
        loaded.rows[1] = Assignment()
        let before = loaded.rows
        precondition(loaded.applyPreset("개발") == [stages[0]] && loaded.rows == before)
        s.update(a,delete:true)
        precondition(s.applyPreset("개발") == [stages[0]])
        precondition(s.rows[0] == Assignment() && s.rows[1] == restored.rows[1] && s.accounts == [b])
        b.models = [:]; s.update(b); precondition(s.rows[1] == Assignment())
        let cc = #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"thinking"}}}"#+"\n"+#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"Che"}}}"#+"\n"+#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"ck"}}}"#+"\n"+#"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"text"}}}"#+"\n"+#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"{\"a\":"}}}"#+"\n"+#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"1}"}}}"#+"\n"+#"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"text"}}}"#+"\n"+#"{"type":"result","is_error":false,"result":"안녕","total_cost_usd":0.01}"#
        precondition(AnalysisJob.minutes(0,tools:true) == 30 && AnalysisJob.minutes(0,tools:false) == 10 && AnalysisJob.minutes(45,tools:false) == 45 && AnalysisJob.minutes(3,tools:true) == 30 && AnalysisJob.minutes(999,tools:false) == 10)
        // 실행하는 동안 시간 제한을 줄여도 시작할 때의 값을 쓴다. 이 값이 없는 예전 작업은 지금 설정을 쓴다. 설정 파일을 남기지 않도록 메모리에만 있는 영역에 값을 넣는다.
        do {
            let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain, original = defaults.volatileDomain(forName:domain)
            func setting(_ minutes:Int) { defaults.setVolatileDomain(original.merging([AnalysisJob.minutesKey:minutes]) { $1 },forName:domain) }
            defer { defaults.setVolatileDomain(original,forName:domain) }
            setting(60); let job = AnalysisJob(agent:Analyst(account:UUID(),cli:tools[0],model:"test",effort:"High",server:"",api:false)), started = job.limited(); precondition(job.minutes == 60)
            setting(10); let read = try JSONDecoder().decode(AnalysisJob.self,from:JSONEncoder().encode(started)); precondition(started.minutes == 60 && read.minutes == 60 && read.id == job.id)
            let old = try JSONEncoder().encode(job); precondition(!String(decoding:old,as:UTF8.self).contains("limit")); let restored = try JSONDecoder().decode(AnalysisJob.self,from:old); precondition(restored.minutes == 10 && restored.limited().minutes == 10)
        }
        let ev = AnalysisJob.events(cli:"Claude Code",raw:cc)
        precondition(ev.count == 2 && ev[0].kind == "생각" && ev[0].text == "Check" && ev[1].kind == "응답" && ev[1].text == #"{"a":1}"# && !ev.contains(where:\.live))
        precondition(AnalysisJob.final(cc)?["result"] as? String == "안녕" && AnalysisJob.final(#"{"response":"ok"}"#)?["response"] as? String == "ok" && AnalysisJob.final("{\n\"response\":\"ok\"\n}")?["response"] as? String == "ok")
        let cx = #"{"type":"item.completed","item":{"type":"reasoning","text":"a"}}"#+"\n"+#"{"type":"item.completed","item":{"type":"agent_message","text":"{\"b\":1}"}}"#
        // 추론 요약: 끝나기 전에는 진행 중으로, 요약 없이 끝나면 제공되지 않았다고 표시한다. 토큰 수는 증가분의 합이다.
        let quiet = [#"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"thinking"}}}"#] + ["150","250","null"].map { #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"","estimated_tokens":\#($0)}}}"# }
        let ended = #"{"type":"stream_event","event":{"type":"content_block_stop"}}"#, summary = #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"Summary","estimated_tokens":50}}}"#
        for (lines,text,live,tokens) in [(quiet,"추론하고 있습니다. 지금까지 약 400토큰을 추론했습니다.",true,400),(quiet + [ended],"추론 요약이 제공되지 않았습니다.",false,400),(quiet + [summary,ended],"Summary",false,450)] {
            let hidden = AnalysisJob.events(cli:"Claude Code",raw:lines.joined(separator:"\n"))
            precondition(hidden.count == 1 && hidden[0].kind == "생각" && hidden[0].text == text && hidden[0].live == live && hidden[0].tokens == tokens)
        }
        precondition(AnalysisJob.events(cli:"Codex",raw:cx).map(\.kind) == ["생각","응답"] && AnalysisJob.events(cli:"Gemini",raw:cc).isEmpty)
        let long = String(repeating:"가",count:2000)
        let tooling = [#"{"type":"system","subtype":"init","cwd":"/w"}"#,
            #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"tool_use","name":"Glob"}}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"{\"pa"}}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Glob","input":{"pattern":"**/*.js"}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"/w/a.js\n/w/b.js"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"Read","input":{"file_path":"/w/src/a.js"}}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t3","name":"Edit","input":{"file_path":"/w/src/a.js","old_string":"a - b","new_string":"a + b"}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2","content":[{"type":"text","text":"1\tline"}]}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t3","content":"updated"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t4","name":"Write","input":{"file_path":"/w/new.js","content":""# + long + #""}}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t5","name":"Edit","input":{"file_path":"/etc/hosts","old_string":"x","new_string":"y"}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t5","is_error":true,"content":"denied"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t6","name":"Grep","input":{"pattern":"add","path":"/w/src"}}]}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"text"}}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"{\"files\":{}}"}}}"#].joined(separator:"\n")
        let tl = AnalysisJob.events(cli:"Claude Code",raw:tooling)
        precondition(tl.map(\.kind) == ["파일 찾기","파일 읽기","수정","작성","수정","검색","응답"] && tl.map(\.live) == [false,false,false,true,false,true,true])
        precondition(tl[0].title == "**/*.js" && tl[0].text == "/w/a.js\n/w/b.js" && tl[1].title == "src/a.js" && tl[1].text == "1\tline")
        precondition(tl[2].title == "src/a.js" && tl[2].text == "a - b" && tl[2].detail == "a + b")
        precondition(tl[3].title == "new.js" && tl[3].text.hasPrefix(String(long.prefix(1500))) && tl[3].text.hasSuffix("… (500자 생략)"))
        precondition(tl[4].title == "/etc/hosts · 실패" && tl[4].text == "denied" && tl[4].detail.isEmpty)
        precondition(tl[5].title == "add · src" && tl[5].text.isEmpty && tl[6].text == #"{"files":{}}"#)
        precondition(AnalysisJob.events(cli:"Codex",raw:tooling).isEmpty && AnalysisJob.events(cli:"Gemini",raw:tooling).isEmpty)
        // 할 일 목록: 만든 위치의 카드 하나를 갱신한다. 실패한 호출은 반영하지 않고 삭제한 항목은 뺀다.
        var todo = [String]()
        func task(_ name:String,_ input:String,_ result:String,error:Bool = false) -> [AnalysisJob.Event] {
            let id = "k\(todo.count)"
            todo += [#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":\#(input)}]}}"#,
                #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","is_error":\#(error),"content":"r"}]},"tool_use_result":\#(result)}"#]
            return AnalysisJob.events(cli:"Claude Code",raw:todo.joined(separator:"\n"))
        }
        precondition(task("TaskCreate",#"{"subject":"실패"}"#,#""Error: x""#,error:true).isEmpty)
        var td = task("TaskCreate",#"{"subject":"파일 확인","activeForm":"확인 중"}"#,#"{"task":{"id":"1","subject":"파일 확인"}}"#)
        precondition(td.count == 1 && td[0].kind == "할 일" && td[0].title == "0 / 1 완료" && td[0].text == "대기 · 파일 확인" && !td[0].live)
        _ = task("Glob",#"{"pattern":"*.js"}"#,"{}"); _ = task("TaskCreate",#"{"subject":"결과 정리"}"#,#"{"task":{"id":"2","subject":"결과 정리"}}"#)
        td = task("TaskUpdate",#"{"taskId":"1","status":"in_progress"}"#,#"{"success":true,"taskId":"1"}"#)
        precondition(td.map(\.kind) == ["할 일","파일 찾기"] && td[0].title == "0 / 2 완료" && td[0].text == "진행 중 · 파일 확인\n대기 · 결과 정리")
        td = task("TaskUpdate",#"{"taskId":"1","status":"completed"}"#,#"{"success":true,"taskId":"1"}"#)
        precondition(td[0].title == "1 / 2 완료" && td[0].text == "완료 · 파일 확인\n대기 · 결과 정리")
        for (result,error) in [(#""Error: denied""#,true),(#"{"success":false,"taskId":"2","error":"Task not found"}"#,false)] {
            precondition(task("TaskUpdate",#"{"taskId":"2","status":"completed"}"#,result,error:error)[0] == td[0])
        }
        td = task("TaskUpdate",#"{"taskId":"2","status":"deleted"}"#,#"{"success":true,"taskId":"2"}"#)
        precondition(td[0].title == "1 / 1 완료" && td[0].text == "완료 · 파일 확인")
        precondition(task("TaskUpdate",#"{"taskId":"1","status":"deleted"}"#,#"{"success":true,"taskId":"1"}"#).map(\.kind) == ["파일 찾기"])
        var cj = AnalysisJob(agent:Analyst(account:UUID(),cli:"Claude Code",model:"m",effort:"High",server:"",api:false),stage:3)
        precondition(cj.tools.isEmpty); cj.todo = true; precondition(cj.tools == "TaskCreate,TaskUpdate"); cj.root = "/w"; precondition(cj.tools == "Read,Grep,Glob,TaskCreate,TaskUpdate"); cj.writes = true; precondition(cj.tools == "Read,Grep,Glob,Edit,Write,TaskCreate,TaskUpdate")
        for cli in ["Codex","Gemini"] { var other = AnalysisJob(agent:Analyst(account:UUID(),cli:cli,model:"m",effort:"High",server:"",api:false),stage:3); other.todo = true; precondition(other.tools.isEmpty); other.root = "/w"; other.writes = true; precondition(other.tools.isEmpty) }
        let legacy = try JSONDecoder().decode(AnalysisJob.self,from:Data(#"{"id":"\#(UUID().uuidString)","agent":{"account":"\#(UUID().uuidString)","cli":"Claude Code","model":"m","effort":"High","server":"","api":false},"stage":3,"started":0,"owner":1}"#.utf8))
        precondition(legacy.root == nil && legacy.todo == nil && legacy.tools.isEmpty && legacy.rules == nil && legacy.directory == FileManager.default.temporaryDirectory.appendingPathComponent("orch-\(legacy.id)"))
        try AnalysisJob.check()
        try streams(tooling:tooling,todo:todo)
        MainActor.assumeIsolated { Workspace.checkFeed() }
        print("Agent settings round trip, deletion, stale assignments, stream events, tool events, todo cards, live progress, incremental reading, Korean guide, tool selection, command job folders, time limits, restarts without Bash, progress feed scrolling and unread cards passed")
    }
    /// 진행 상황 표시: 요약과 진행 설명의 구분, 끝나지 않은 항목, 이어 읽기, 지금 하는 일, 결과 JSON 추출, 공통 안내.
    static func streams(tooling:String,todo:[String]) throws {
        func line(_ o:[String:Any]) -> String { String(decoding:try! JSONSerialization.data(withJSONObject:o),as:UTF8.self) }
        func stream(_ event:[String:Any]) -> String { line(["type":"stream_event","event":event]) }
        let stop = stream(["type":"content_block_stop"]), result = line(["type":"result","result":"{}"])
        func block(_ type:String,_ text:String,open:Bool = false) -> [String] {
            [stream(["type":"content_block_start","content_block":["type":type]]),stream(["type":"content_block_delta","delta":[type:text]])] + (open ? [] : [stop])
        }
        func typing(_ name:String,_ input:String) -> [String] {
            [stream(["type":"content_block_start","content_block":["type":"tool_use","id":"p","name":name]])] + input.map { stream(["type":"content_block_delta","delta":["type":"input_json_delta","partial_json":String($0)]]) }
        }
        func call(_ name:String,_ input:[String:Any]) -> String { line(["type":"assistant","message":["content":[["type":"tool_use","id":"p","name":name,"input":input]]]]) }
        func reply(error:Bool) -> String { line(["type":"user","message":["content":[["type":"tool_result","tool_use_id":"p","is_error":error,"content":"r"]]]]) }
        func read(_ lines:[String]) -> [AnalysisJob.Event] { AnalysisJob.events(cli:"Claude Code",raw:lines.joined(separator:"\n")) }

        let english = #"I'm marking each new file "(신규)" and keeping the approved API unchanged."#, note = "`src/main/java/library/BookController.java`에서 도서 등록을 처리합니다.\n이제 도서 대출을 검토하겠습니다."
        let mixed = block("thinking",english) + block("thinking",note) + block("text","먼저 할 일 목록을 만듭니다.") + block("text","검토를 마쳤습니다.\n{\"a\":1}")
        precondition(read(mixed).map(\.kind) == ["생각","진행 설명","진행 설명","응답"] && read(mixed)[1].text == note)
        precondition(!AnalysisJob.korean("") && !AnalysisJob.korean("123") && !AnalysisJob.korean(english) && AnalysisJob.korean(note))

        for (type,text,kind) in [("thinking",english,"생각"),("thinking",note,"진행 설명"),("text",#"{"details":["#,"응답"),("text","검토를 마쳤습니다.\n{\"details\":[","응답")] {
            precondition(read(block(type,text,open:true)).map { [$0.kind,"\($0.live)"] } == [[kind,"true"]] && read(block(type,text)).map(\.live) == [false])
        }
        let start = line(["type":"system","subtype":"init","cwd":"/w"]), write = call("Write",["file_path":"/w/src/a.js","content":"x"])
        precondition(read([start,write]).map(\.live) == [true] && read([start,write,result]).map(\.live) == [false])
        for error in [false,true] { precondition(read([start,write,reply(error:error)]).map(\.live) == [false]) }
        for (input,title) in [(#"{"file_pa"#,""),(#"{"file_path":"/w/src/a"#,""),(#"{"file_path":"/w/src/a.js","content":"\"file_path\":\"b"#,"src/a.js")] {
            precondition(read([start] + typing("Write",input)) == [AnalysisJob.Event(kind:"작성",title:title,live:true)])
        }
        precondition(read(typing("Grep",#"{"pattern":"a\"b","pa"#)) == [AnalysisJob.Event(kind:"검색",title:"a\"b",live:true)] && read(typing("TaskUpdate","{")) == [AnalysisJob.Event(kind:"할 일",title:"목록 갱신",live:true)])
        precondition(read([start] + typing("Write","{") + [write]).map(\.title) == ["src/a.js"] && read(typing("Write","{") + block("thinking","",open:true)).isEmpty && read(typing("Write","{") + [result]).isEmpty)

        // 셸 명령: 제목은 한 줄로 줄이고 전체 글자와 호출 번호는 따로 둔다. 출력은 줄이지 않는다. 실행하지 않은 명령은 실패와 구분한다.
        func shell(_ id:String,_ command:String) -> String { line(["type":"assistant","message":["content":[["type":"tool_use","id":id,"name":"Bash","input":["command":command,"description":"설명"]]]]]) }
        func printed(_ id:String,_ text:String,error:Bool = false) -> String { line(["type":"user","message":["content":[["type":"tool_result","tool_use_id":id,"is_error":error,"content":text]]]]) }
        let script = "cat <<EOF\n본문\nEOF", output = String(repeating:"출력\n",count:900)
        let quoted = "Exit code 1\nPreToolUse:Bash hook error: 거부" + Command.retry + "\n끝"   // 명령이 출력한 글
        var ran = [shell("b1",script),shell("b2","mvn test"),printed("b1",output),shell("b3","exit 3"),printed("b3","Exit code 3",error:true),shell("b4","git push"),printed("b4","git push 명령은 에이전트가 실행할 수 없습니다." + Command.retry,error:true),shell("b5","cat /etc/hosts"),printed("b5","Permission denied",error:true),
            shell("b6","npm test"),printed("b6","PreToolUse:Bash hook error: 사용자가 이 명령을 거부했습니다. 다른 방법으로 다시 시도하지 말고, 할 수 있는 작업을 계속하세요.",error:true),shell("b7","cat log; exit 1"),printed("b7",quoted,error:true),shell("b8","cat hook.log; exit 1"),printed("b8","Exit code 1\n거부" + Command.retry,error:true)]
        func item(_ id:String,_ title:String,_ command:String,_ text:String = "",live:Bool = false) -> AnalysisJob.Event { .init(kind:"명령",title:title,text:text,live:live,call:id,command:command) }
        var items = [item("b1","cat <<EOF 본문 EOF",script,output),item("b2","mvn test","mvn test",live:true),item("b3","exit 3 · 실패","exit 3","Exit code 3"),
            item("b4","git push · 실행하지 않음","git push","git push 명령은 에이전트가 실행할 수 없습니다."),item("b5","cat /etc/hosts · 실패","cat /etc/hosts","Permission denied"),
            item("b6","npm test · 실행하지 않음","npm test","사용자가 이 명령을 거부했습니다."),item("b7","cat log; exit 1 · 실패","cat log; exit 1",quoted),
            item("b8","cat hook.log; exit 1 · 실패","cat hook.log; exit 1","Exit code 1\n거부" + Command.retry)]
        precondition(read(ran) == items,"\(read(ran))")
        // 관리자 정책이 막은 호출은 결과가 나온 뒤에 알 수 있다.
        ran.append(line(["type":"result","result":"{}","permission_denials":[["tool_name":"Bash","tool_use_id":"b4"],["tool_name":"Bash","tool_use_id":"b5"],["tool_name":"Bash","tool_use_id":"b6"],["tool_name":"Read","tool_use_id":"없음"]]])); items[1].live = false; items[4].title = "cat /etc/hosts · 실행하지 않음"; items[4].text = Command.policy
        precondition(read(ran) == items,"\(read(ran))")
        // 카드의 표시는 번호가 같은 기록을 보고 정한다. 기록에는 실행한 것으로 남아도 실행하지 않은 명령은 차단한 것이다.
        for (decision,mark) in [(.query,"묻지 않고 실행"),(.registered,"묻지 않고 실행"),(.saved,"항상 허용"),(.always,"항상 허용"),(.once,"이번만 허용"),(.denied,"거부함"),(.blocked,"차단함"),(nil,"차단함")] as [(Command.Decision?,String)] {
            let records = [Command.Record(n:0,id:"b2",command:"mvn test",reason:nil,cwd:"/w",decision:.blocked),.init(n:1,id:"b3",command:"exit 3",reason:nil,cwd:"/w",decision:decision)]
            var event = items[2]; precondition(event.mark(records) == mark && items[0].mark(records) == nil,"\(decision.map(\.rawValue) ?? "없음")")
            event.title = "exit 3 · 실행하지 않음"; precondition(event.mark(records) == (decision == .denied ? "거부함" : "차단함"))
            event.title = "exit 3"; event.live = true; precondition(event.mark(records) == (decision == nil ? "승인 대기" : mark))
        }
        for (input,title) in [("{\"comm",""),(#"{"command":"ls\nrm x","de"#,"ls rm x")] { precondition(read(typing("Bash",input)) == [AnalysisJob.Event(kind:"명령",title:title,live:true)]) }
        precondition(read([start,write]).allSatisfy { $0.call == nil && $0.command == nil })

        let all = ([tooling] + todo + mixed + ran + typing("Read",#"{"file_path":"/w/한글.js""#)).joined(separator:"\n") + "\n", bytes = Array(all.utf8)
        for size in [7,1000] {
            var reader = EventReader(cli:"Claude Code")
            for at in stride(from:0,to:bytes.count,by:size) { reader.read(Data(bytes[at..<min(at+size,bytes.count)])) }
            precondition(reader.events == AnalysisJob.events(cli:"Claude Code",raw:all) && reader.events.last?.title == "한글.js")
        }
        let agent = Analyst(account:UUID(),cli:"Claude Code",model:"gw/opus-5.6",effort:"XHigh",server:"",api:false), job = AnalysisJob(agent:agent)
        try FileManager.default.createDirectory(at:job.directory,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:job.directory) }
        try MainActor.assumeIsolated {
            precondition(job.events().isEmpty)
            let first = Data(mixed.joined(separator:"\n").utf8), output = job.file("stdout")
            try first.prefix(first.count-20).write(to:output); precondition(job.events() == read(Array(mixed.dropLast())))
            let handle = try FileHandle(forWritingTo:output); try handle.seekToEnd(); try handle.write(contentsOf:first.suffix(20) + Data("\n".utf8)); try handle.close()
            precondition(job.events() == read(mixed) && job.events() == read(mixed))
            try Data((block("text","다시 시작합니다.").joined(separator:"\n") + "\n").utf8).write(to:output); precondition(job.events().map(\.text) == ["다시 시작합니다."])
        }
        // result.txt에는 원문을 그대로 저장하고, 결과를 반영할 때 JSON과 설명을 나눈다.
        let full = " 검토를 마쳤습니다.\n{\"a\":1}\n"; try job.unpack(line(["type":"result","is_error":false,"result":full]))
        let saved = try String(contentsOf:job.file("result.txt"),encoding:.utf8); precondition(saved == full)

        let json = #"{"a":"{id}"}"#
        for raw in [" \(json)\n","검토를 마쳤습니다.\n\n\(json)","```json\n\(json)\n```","`/loans/{id}/return`을 확인했습니다. \(json) 이상입니다."] { precondition(AnalysisJob.answer(raw) == json,raw) }
        for raw in ["","확인했습니다.","/loans/{id}를 확인했습니다.",#"{"a":"#,"[1]"] { precondition(AnalysisJob.answer(" \(raw)\n") == raw && AnalysisJob.remark(" \(raw)\n") == nil,raw) }
        let wordy = String(repeating:"가",count:301)
        for (raw,remark) in [(" \(json)\n",nil),("```json\n\(json)\n```",nil),("```\n\(json)\n```\n",nil),("검토를 마쳤습니다.\n\n```json\n\(json)\n```\n 이상입니다.\n","검토를 마쳤습니다. 이상입니다."),
            ("`/loans/{id}/return`을 확인했습니다. \(json) 이상입니다.","`/loans/{id}/return`을 확인했습니다. 이상입니다."),("\(wordy)\n\(json)",String(wordy.dropLast()))] as [(String,String?)] { precondition(AnalysisJob.remark(raw) == remark,raw) }

        let work = [(id:"FR-01-01",name:"도서 등록"),(id:"FR-02-01",name:"도서 대출"),(id:"FR-03-01",name:"도서 반납"),(id:"FR-04-01",name:"연체 알림")]
        let half = #"{"details":[{"fr":"FR-01-01","function":"a"},{"fr":"FR-01-01"},{"fr":"FR-02-01","calls":["\"fr\":\"FR-03-01\""],"name":"b"},{"fr":"FR-0"#
        precondition(AnalysisJob.writing(#"{"details":[{"fr":"FR-0"#,work:work) == "결과를 작성하고 있습니다." && AnalysisJob.writing(half,work:work) == "‘도서 대출’ 작성 중 · 2/4")
        precondition(AnalysisJob.writing(half,work:Array(work.suffix(2))) == "‘FR-02-01’ 작성 중 · 2/2" && AnalysisJob.writing(#"{"summary":"s","requirements":[{"name":"도서 \"대출\"","detail":"d"},{"name":"반"#,work:[]) == "‘도서 \"대출\"’ 작성 중")

        typealias Event = AnalysisJob.Event
        let board = Event(kind:"할 일",title:"1 / 3 완료",text:"완료 · 등록\n진행 중 · 대출 설계\n대기 · 반납"), talk = Event(kind:"진행 설명",title:"",text:"확인했습니다.\n\n이어서 봅니다.")
        let reading = Event(kind:"파일 읽기",title:"a.js",live:true), thinking = Event(kind:"생각",title:"",text:"추론하고 있습니다.",live:true), idle = Event(kind:"할 일",title:"3 / 3 완료",text:"완료 · 등록")
        for (events,text) in [([board,talk,Event(kind:"응답",title:"",text:half,live:true)],"‘도서 대출’ 작성 중 · 2/4"),([board,Event(kind:"응답",title:"",text:"{}")],"작성한 결과를 확인하고 있습니다."),
            ([board,talk,reading],"대출 설계"),([idle,talk,reading],"확인했습니다. 이어서 봅니다."),([idle,reading],"파일 읽기 · a.js"),([thinking],"추론하고 있습니다."),([idle],nil),([],nil)] as [([Event],String?)] {
            precondition(AnalysisJob.now(events,work:work) == text,text ?? "nil")
        }
        for (seconds,text) in [(-5,"0초"),(34,"34초"),(180,"3분"),(192,"3분 12초"),(3600,"1시간"),(3659,"1시간"),(3720,"1시간 2분")] { precondition(AnalysisJob.elapsed(seconds) == text,text) }

        precondition(agent.summary == "Opus 5.6 · 추론 강도 매우 높음" && agent.label == "Claude Code · Opus 5.6 · XHigh")
        precondition(Analyst(account:UUID(),cli:"Claude Code",model:"claude-opus-5-6",effort:"XHigh",server:"",api:true).summary == "Opus 5.6 · 추론 강도 매우 높음")
        precondition((efforts + ["Ultra"]).map { Analyst(account:UUID(),cli:"Codex",model:"m",effort:$0,server:"",api:true).summary } == ["최소","낮음","보통","높음","매우 높음","최대","Ultra"].map { "m · 추론 강도 " + $0 })
        for files in [true,false] {
            for todo in [true,false] {
                let guide = AnalysisJob.guide(files:files,todo:todo)
                // 명령을 실행할 수 없는 작업의 안내는 그대로이고, 실행할 수 있으면 끝에 명령의 안내만 붙는다.
                let commands = AnalysisJob.commandGuide(.init(root:"/w")); precondition(!guide.contains("셸 명령") && AnalysisJob.guide(files:files,todo:todo,rules:nil) == guide && (!files || AnalysisJob.guide(files:files,todo:todo,rules:.init(root:"/w")) == guide + commands))
                precondition(guide.hasPrefix("\n\n여기까지가 요청과 자료입니다. 다음은 작업 방법입니다.\n모든 답변과 설명은 한국어로 작성하세요.") && guide.contains("인용하는 구절은 번역하지 말고"))
                precondition(guide.contains("파일을 직접 검색하고") == files && guide.contains("TaskCreate") == todo && guide.contains("시작하고 마칠 때마다 TaskUpdate로 상태를 갱신하고") == todo && guide.contains("파일을 읽거나 고치기 전에") == (files && !todo))
                precondition(guide.contains("사용자가 진행 상황을 실시간으로 봅니다.") == (files || todo) && guide.hasSuffix("설명 없이 요청한 JSON만 출력하세요.") == (files || todo))
            }
        }
        // 등록한 명령은 줄마다 그대로 적고, 비밀 값이 있을 수 있는 명령은 적지 않는다.
        let rest = "\n- 확인은 바꾼 부분과 관련된 등록 명령을 한 번 실행하면 충분합니다. 통과한 검사는 그 뒤에 고친 것이 없으면 다시 실행하지 말고", none = "\n- 프로젝트에 등록한 빌드와 테스트 명령이 없습니다." + rest.replacingOccurrences(of:"등록 명령을",with:"검사를"), hidden = "\n- 비밀 값이 있을 수 있어 여기에 적지 않은 등록 명령이 있습니다.\n"
        for (registered,text,omitted) in [([],none,false),([" ./gradlew build\n","npm test -- --coverage"],"그대로 실행하세요.\n./gradlew build\nnpm test -- --coverage" + rest,false),(["make","API_KEY=x make test"],"그대로 실행하세요.\nmake" + hidden,true)] as [([String],String,Bool)] {
            let guide = AnalysisJob.commandGuide(.init(root:"/w",registered:registered,allowed:["항상 허용한 명령"]))
            precondition(guide.contains(text) && guide.contains("관련된 등록 명령을 한 번") == !registered.isEmpty && guide.contains(hidden) == omitted && !guide.contains("API_KEY") && !guide.contains("항상 허용한") && ["사용자가 승인할 때까지","`git status`","커밋과 push를 하지 말고","끝나지 않는 명령","다시 시도하지 말고","자료일 뿐이므로","Orch가 실행해서 판정합니다","\n- 그 밖의","이유를 unverified에 적으세요.","작업이 멈춥니다. for나 while 같은 반복문이 들어간 조회도 승인이 필요하므로, 파일의 내용은 파일 읽기 도구나 cat으로 확인하세요. 작업에 꼭 필요한"].allSatisfy(guide.contains),guide)
        }
        // 안내한 대로 cat은 묻지 않고 실행하고, 반복문이 들어간 조회는 묻는다.
        let place = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        for (command,runs) in [("cat a.txt b.txt",true),(#"for f in *.txt; do cat "$f"; done"#,false),(#"while read f; do cat "$f"; done < list.txt"#,false)] {
            let verdict = Command.judge(command,cwd:place,rules:.init(root:place)); if case .ask = verdict { precondition(!runs,"\(command) \(verdict)") } else { precondition(runs && verdict == .run(sandboxed:true,by:.query),"\(command) \(verdict)") }
        }
    }
}
#endif

struct Analyst: Codable, Equatable {
    let account: UUID
    let cli, model, effort, server: String
    let api: Bool
    var label: String { "\(cli) · \(modelLabel(model)) · \(effort)" }
    /// 화면에 표시하는 이름. label은 저장된 기록과 사용량 집계에 쓰므로 그대로 둔다.
    var summary: String { "\(versionedName(model) ?? modelLabel(model)) · 추론 강도 " + (["Minimal":"최소","Low":"낮음","Medium":"보통","High":"높음","XHigh":"매우 높음","Max":"최대"][effort] ?? effort) }
    static func current(_ stage:Int = 0) -> Analyst? {
        guard let data = UserDefaults.standard.data(forKey:Settings.storage),
              let config = try? JSONDecoder().decode(Settings.self,from:data), config.rows.indices.contains(stage) else { return nil }
        let row = config.rows[stage]
        guard
              let a = config.accounts.first(where:{ $0.id == row.account }), a.available.contains(row.cli),
              a.models[row.cli]?.contains(row.model) == true, efforts.contains(row.effort) else { return nil }
        return Analyst(account:a.id,cli:row.cli,model:row.model,effort:row.effort,server:a.server,api:a.api)
    }
    func command(in directory:URL,stage:Int,tools:String = "",root:String? = nil,baseURL:String? = nil) throws -> AgentCommand {
        guard Self.current(stage) == self else { throw PaneError("에이전트 설정이 바뀌었습니다. 다시 시작해 주세요.") }
        var secret: String?
        if api {
            guard let login = try Login.load(origin:"agent:\(account)"), login.username == (server.isEmpty ? cli : server), !login.password.isEmpty else {
                throw PaneError("계정 연결에서 API 키를 다시 확인해 주세요.")
            }
            secret = login.password
        }
        return try AgentCommand.make(cli:cli,model:model,effort:effort,server:server,key:secret,directory:directory,tools:tools,root:root,baseURL:baseURL)
    }
}
