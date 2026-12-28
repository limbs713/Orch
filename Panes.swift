import Foundation

struct PaneError: LocalizedError {
    let message:String
    init(_ message:String) { self.message = message }
    var errorDescription:String? { message }
}

struct AnalysisJob: Codable, Identifiable {
    var id = UUID()
    let agent: Analyst
    var stage = 0
    var started = Date()
    var owner = getpid()
    /// 에이전트 방식(Claude Code): 작업 공간 루트, 파일 수정 허용 여부, 작업 전 작업 공간 스냅샷(Git tree).
    var root:String?, writes:Bool?, snapshot:String?
    /// snapshot을 만든 직후의 시각. 되돌릴 때 작업 전부터 있던 파일을 구분한다. started와의 사이에 준비 과정과 기준선 측정이 있다.
    var recorded:Date?
    /// 1단계에 전달한 상대 태스크의 명세. 설계를 받아들이면 태스크에 기록한다. 앱을 다시 실행해 이어받아도 실제로 전달한 명세가 남도록 작업과 함께 저장한다.
    var apis:[UUID:Spec]?
    /// 소스 폴더 없이 실행하는 Claude Code 작업에 할 일 목록 도구만 허용하는지.
    var todo:Bool?
    /// 셸 명령의 판정에 쓰는 규칙. nil이 아니면 명령 실행을 허용한 작업이다.
    var rules:Command.Rules?
    /// 소스 폴더의 사본이 여러 개일 때 에이전트에게 알려 준 폴더 이름. 첫 항목이 스토리의 폴더이다.
    var folders:[String]?
    /// 태스크를 나눈 결과의 형식이 틀려서 자동으로 다시 실행한 작업인지. 앱을 다시 실행해 이어받아도 한 번만 다시 실행하도록 작업과 함께 저장한다.
    var retried:Bool?
    /// 태스크를 나눈 결과에서 빠진 줄을 배정하는 작업의 내용. 앱을 다시 실행해 이어받아도 앞에서 나눈 결과를 잃지 않도록 작업과 함께 저장한다.
    var supplement:Supplement?
    /// 요구사항은 그대로 두고 디자인 근거만 찾는 작업인지. 앱을 다시 실행해도 이어받지 않는다.
    var designs:Bool?
    /// 질문을 설명하는 작업에 준 파일과 문서의 이름. 에이전트가 적은 근거가 실제로 있는지 확인한다. 이어받아도 확인할 수 있게 작업과 함께 저장한다.
    var known:[String]?
    /// "중단" 버튼의 도움말. 작업을 모두 버리지 않을 때만 있다.
    var stopHelp:String { supplement == nil ? "" : "나눈 결과는 그대로 두고 빠진 내용의 배정만 멈춥니다." }
    /// 작업을 시작할 때의 시간 제한(분). 실행하는 동안 설정을 바꿔도 이 값을 쓴다.
    var limit:Int?
    var tools:String {
        guard agent.cli == "Claude Code" else { return "" }
        guard root != nil else { return todo == true ? "TaskCreate,TaskUpdate" : "" }
        return (writes == true ? "Read,Grep,Glob,Edit,Write" : "Read,Grep,Glob") + ",TaskCreate,TaskUpdate" + (writes == true && rules != nil ? ",Bash" : "")
    }
    /// 명령 실행을 허용한 작업을 두는 곳. 임시 폴더는 3일이 지나면 macOS가 정리하므로 사용자의 답을 오래 기다릴 수 없다.
    static let jobs = Worktree.home.deletingLastPathComponent().appendingPathComponent(Worktree.home.lastPathComponent + "-Jobs")
    /// 번호만으로 작업 폴더를 찾는다. `jobs`에 있으면 그곳이고, 없으면 임시 폴더이다.
    static func folder(_ id:UUID) -> URL {
        let kept = jobs.appendingPathComponent("orch-\(id)")
        return FileManager.default.fileExists(atPath:kept.path) ? kept : FileManager.default.temporaryDirectory.appendingPathComponent("orch-\(id)")
    }
    var directory:URL { rules == nil ? Self.folder(id) : Self.jobs.appendingPathComponent("orch-\(id)") }
    /// 이어받지 않을 작업을 정리한다. 끝났거나 이전에 취소를 남긴 작업의 폴더는 지우고, 나머지에는 취소를 남긴다. 워커와 hook은 폴더가 없어져도 스스로 멈춘다.
    /// wait은 취소를 남긴 뒤 워커가 스스로 에이전트를 끝낼 때까지 기다리는 시간(초)이고, 명령 실행을 허용한 작업의 `stop()`과 같다.
    static func clean(keeping ids:Set<UUID>,wait:Double = 15) {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at:jobs,includingPropertiesForKeys:nil)) ?? [] {
            guard let folder = try? Command.folder(url.path), let id = UUID(uuidString:String(folder.lastPathComponent.dropFirst(5))), !ids.contains(id) else { continue }
            if ["done","cancel"].contains(where:{ fm.fileExists(atPath:folder.appendingPathComponent($0).path) }) {
                if running(in:folder) == nil { try? fm.removeItem(at:folder); continue }
                // 워커가 먼저 죽었으면 에이전트만 남아 있다. 폴더를 지우면 찾을 수 없으므로 끝낸 뒤에 지운다. 앱의 시작이 늦어지지 않도록 기다리지 않는다.
                Task.detached(priority:.utility) { endAgent(in:folder,tries:50); if running(in:folder) == nil { try? FileManager.default.removeItem(at:folder) } }
            } else {
                try? Data().write(to:folder.appendingPathComponent("cancel"))
                // 워커가 이미 죽었으면 취소를 확인할 수 없어 에이전트가 다음 앱 실행까지 남는다. 폴더는 다음에 지운다.
                Task.detached(priority:.utility) { try? await Task.sleep(for:.seconds(wait)); endAgent(in:folder,tries:50) }
            }
        }
    }
    /// 작업 폴더에 기록한 에이전트가 아직 실행 중이면 그 번호. 끝난 에이전트의 번호를 다른 프로세스가 다시 쓸 수 있으므로 시작 시각까지 같아야 한다.
    private static func running(in directory:URL) -> Int32? {
        let saved = ((try? String(contentsOf:directory.appendingPathComponent("agent"),encoding:.utf8)) ?? "").split(separator:" ")
        guard saved.count == 2, let pid = Int32(saved[0]), pid > 1, let started = UInt64(saved[1]), Command.born(pid) == started else { return nil }
        return pid
    }
    /// 워커가 먼저 죽어 남은 에이전트를 끝낸다. 사용자가 실행한 다른 Claude Code를 끝내지 않도록 이름으로 찾지 않고, 신호를 보내기 직전마다 기록과 비교한다.
    /// 워커의 `end()`처럼 SIGTERM을 보내고 0.1초씩 tries번 기다린 뒤에 SIGKILL을 보낸다. 그동안 호출한 스레드를 막는다.
    static func endAgent(in directory:URL,tries:Int) {
        for (signal,tries) in [(SIGTERM,tries),(SIGKILL,10)] {
            guard let pid = running(in:directory) else { return }
            kill(pid,signal)
            for _ in 0..<tries where running(in:directory) != nil { Thread.sleep(forTimeInterval:0.1) }
        }
    }
    /// 차례가 왔을 때 지금 선택한 에이전트로 다시 만든 작업. 기다리는 동안 설정이 바뀌었으면 예전 에이전트로는 실행할 수 없다. 시작 시각도 지금으로 바뀐다.
    func renewed(_ agent:Analyst?) -> AnalysisJob { var job = AnalysisJob(id:id,agent:agent ?? self.agent,stage:stage); job.designs = designs; return job }
    /// 작업 폴더를 만들고 작업을 저장한다. 이 뒤에 앱이 종료되면 restore로 다시 읽는다. 실행하기 전에 미리 저장한 작업이면 폴더가 이미 있다.
    func store() throws {
        let fm = FileManager.default
        if rules != nil { try fm.createDirectory(at:Self.jobs,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]) }
        if Self.restore(id) == nil { try fm.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700]) }
        try JSONEncoder().encode(self).write(to:file("job"),options:.atomic)
    }
    func file(_ name:String) -> URL { directory.appendingPathComponent(name) }
    func cancel() { try? Data().write(to:file("cancel")) }
    static let minutesKey = "orch.env.agentMinutes"
    /// 설정한 값이 5~120분이면 그 값, 아니면 명령 실행을 허용한 작업 60분, 도구를 쓰는 작업 30분, 그 밖의 작업 10분.
    static func minutes(_ saved:Int,tools:Bool,commands:Bool = false) -> Int { (5...120).contains(saved) ? saved : commands ? 60 : tools ? 30 : 10 }
    var minutes: Int { limit ?? Self.minutes(UserDefaults.standard.integer(forKey:Self.minutesKey),tools:!tools.isEmpty,commands:rules != nil) }
    func limited() -> AnalysisJob { var job = self; job.limit = minutes; return job }
    static func object(_ text:String) -> [String:Any]? { (try? JSONSerialization.jsonObject(with:Data(text.utf8))) as? [String:Any] }
    static func final(_ raw:String) -> [String:Any]? {
        if let whole = object(raw), whole["type"] as? String ?? "result" == "result" { return whole }
        return raw.split(separator:"\n").reversed().lazy.compactMap { object(String($0)) }.first { $0["type"] as? String == "result" }
    }
    /// 화면에 쌓는 항목 하나. live는 아직 끝나지 않은 항목, tokens는 추론한 토큰 수. call과 command는 셸 명령의 도구 호출 번호와 전체 글자이다.
    struct Event: Equatable { var kind, title:String; var text = "", detail = ""; var live = false; var tokens = 0; var call:String?, command:String? }
    static func events(cli:String,raw:String) -> [Event] { var reader = EventReader(cli:cli); reader.read(Data((raw + "\n").utf8)); return reader.events }
    static let unsummarized = "추론 요약이 제공되지 않았습니다."
    /// 추론 요약은 항상 영어로 오고 진행 설명은 한국어로 요청하는데 둘을 구분하는 표식이 없어서 한글의 비중으로 구분한다. 한국어 문장에 긴 경로가 섞이거나 영어 문장에 한국어 단어가 섞여도 바뀌지 않는다.
    static func korean(_ text:String) -> Bool {
        var hangul = 0, latin = 0
        for c in text.unicodeScalars {
            switch c { case "가"..."힣": hangul += 1; case "a"..."z","A"..."Z": latin += 1; default: break }
        }
        return hangul > 0 && hangul * 5 > latin
    }
    /// 응답에서 JSON이 시작하는 위치. 설명에 나오는 {id} 같은 경로 변수와 구분하려고 줄의 첫 글자이거나 바로 뒤에 따옴표가 오는 중괄호만 찾는다.
    static let jsonStart = #"(?m)^\s*\{|\{""#
    /// 마지막 메시지에서 요청한 JSON만 꺼낸다. 설명이나 코드 블록이 함께 와도 객체 하나로 해석되면 그것만 쓰고, 아니면 원문을 그대로 둔다.
    static func answer(_ raw:String) -> String {
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard object(text) == nil, let start = text.range(of:jsonStart,options:.regularExpression)?.lowerBound, let end = text.lastIndex(of:"}"), start < end else { return text }
        let part = text[start...end].trimmingCharacters(in:.whitespacesAndNewlines)
        return object(part) == nil ? text : part
    }
    /// 결과 JSON과 함께 온 설명. 기록에 한 줄로 남기므로 코드 블록 표시와 줄바꿈을 빼고 앞의 300자만 쓴다.
    static func remark(_ raw:String) -> String? {
        let rest = raw.replacingOccurrences(of:answer(raw),with:"\n").replacingOccurrences(of:"```(?:json)?",with:"\n",options:.regularExpression)
        let text = rest.split(whereSeparator:\.isNewline).map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }.joined(separator:" ")
        return text.isEmpty ? nil : String(text.prefix(300))
    }
    /// 작성 중인 JSON에서 이미 완성된 문자열 값을 나온 순서대로 찾는다. keys는 정규식이다.
    static func values(_ keys:String,_ partial:String) -> [String] {
        guard let pattern = try? NSRegularExpression(pattern:#""(?:\#(keys))"\s*:\s*("[^"\\]*+(?:\\.[^"\\]*+)*+")"#) else { return [] }
        let text = partial as NSString
        return pattern.matches(in:partial,range:NSRange(location:0,length:text.length)).compactMap { (try? JSONSerialization.jsonObject(with:Data(text.substring(with:$0.range(at:1)).utf8),options:.fragmentsAllowed)) as? String }
    }
    /// 작성 중인 JSON에서 지금 쓰는 항목을 찾는다. work는 이 단계에서 작성할 요구사항이고, 요구사항 분석에서는 비어 있다.
    static func writing(_ partial:String,work:[(id:String,name:String)]) -> String {
        let ids = values("fr",partial)
        if !work.isEmpty, let id = ids.last { return "‘\(work.first { $0.id == id }?.name ?? id)’ 작성 중 · \(Set(ids).count)/\(work.count)" }
        return values("name",partial).last.map { "‘\($0)’ 작성 중" } ?? "결과를 작성하고 있습니다."
    }
    /// Agent 화면의 줄에 보여 줄 지금 하는 일.
    static func now(_ events:[Event],work:[(id:String,name:String)]) -> String? {
        guard let last = events.last else { return nil }
        if last.kind == "응답" { return last.live ? writing(last.text,work:work) : "작성한 결과를 확인하고 있습니다." }
        func line(_ text:String) -> String { text.split(whereSeparator:\.isNewline).joined(separator:" ") }
        let doing = "진행 중 · "
        if let task = events.filter({ $0.kind == "할 일" }).flatMap({ $0.text.components(separatedBy:"\n") }).first(where:{ $0.hasPrefix(doing) }) { return String(task.dropFirst(doing.count)) }
        if let note = events.last(where:{ $0.kind == "진행 설명" }) { return line(note.text) }
        guard last.live else { return nil }
        return last.kind == "생각" ? line(last.text) : last.title.isEmpty ? last.kind : last.kind + " · " + last.title
    }
    /// "34초", "3분 12초", "1시간 2분"
    static func elapsed(_ seconds:Int) -> String {
        let s = max(0,seconds), minutes = s / 60 % 60
        if s >= 3600 { return "\(s / 3600)시간" + (minutes > 0 ? " \(minutes)분" : "") }
        return s < 60 ? "\(s)초" : "\(minutes)분" + (s % 60 > 0 ? " \(s % 60)초" : "")
    }
    /// 성공한 Edit·Write 호출의 경로. 도구가 Read·Grep·Glob·Edit·Write·TaskCreate·TaskUpdate로 제한되어 있고 할 일 도구는 작업 공간의 파일을 바꾸지 않으므로, 명령 실행을 허용하지 않은 작업에서 파일을 바꿀 수 있는 경로는 이것뿐이다. 거부된 호출은 아무것도 바꾸지 않았으므로 뺀다.
    /// 셸 명령이 바꾼 파일은 여기에 나오지 않으므로 `Command.changes`로 찾는다.
    func touched() -> [String] {
        var calls:[(id:String,path:String)] = [], failed = Set<String>()
        for line in String(decoding:(try? Data(contentsOf:file("stdout"))) ?? Data(),as:UTF8.self).split(separator:"\n") {
            guard let o = Self.object(String(line)), let content = (o["message"] as? [String:Any])?["content"] as? [[String:Any]] else { continue }
            for c in content {
                if o["type"] as? String == "assistant", ["Edit","Write"].contains(c["name"] as? String ?? ""), let path = (c["input"] as? [String:Any])?["file_path"] as? String { calls.append((c["id"] as? String ?? "",path)) }
                else if o["type"] as? String == "user", c["is_error"] as? Bool == true { failed.insert(c["tool_use_id"] as? String ?? "") }
            }
        }
        return calls.filter { !failed.contains($0.id) }.map(\.path)
    }
    @MainActor private static var readers:[UUID:(reader:EventReader,offset:UInt64)] = [:]
    /// 화면이 1초마다 부르므로 지난번에 읽은 위치 뒤만 읽는다.
    @MainActor func events() -> [Event] {
        let state = read(Self.readers[id])
        keep(state)
        return state.reader.events
    }
    /// 기록을 한 번이라도 읽었는지. 읽었으면 `events()`가 늘어난 부분만 읽는다.
    @MainActor var isRead:Bool { Self.readers[id] != nil }
    /// 처음 여는 작업의 기록을 메인 스레드 밖에서 해석한다. 그동안 다른 화면이 먼저 읽었으면 그 결과를 그대로 쓴다.
    @MainActor func load() async {
        let state = await Task.detached(priority:.userInitiated) { read(nil) }.value
        if Self.readers[id] == nil { keep(state) }
    }
    private func read(_ last:(reader:EventReader,offset:UInt64)?) -> (reader:EventReader,offset:UInt64) {
        // 순서를 기다리는 동안 에이전트가 바뀌면(`renewed`) 같은 id에 이전 CLI의 해석기가 남아 있다.
        var (reader,offset) = last.flatMap { $0.reader.cli == agent.cli ? $0 : nil } ?? (EventReader(cli:agent.cli),0)
        guard let output = try? FileHandle(forReadingFrom:file("stdout")) else { return (reader,offset) }
        defer { try? output.close() }
        if let size = try? output.seekToEnd(), size < offset { reader = EventReader(cli:agent.cli); offset = 0 }
        if (try? output.seek(toOffset:offset)) != nil, let data = try? output.readToEnd() { reader.read(data); offset += UInt64(data.count) }
        return (reader,offset)
    }
    @MainActor private func keep(_ state:(reader:EventReader,offset:UInt64)) {
        if Self.readers[id] == nil { Self.readers = Self.readers.filter { FileManager.default.fileExists(atPath:Self.folder($0.key).path) } }
        Self.readers[id] = state
    }
}

/// 에이전트의 stdout을 이어서 읽어 화면에 쌓을 항목으로 바꾼다. 마지막 줄이 중간에서 잘려 있으면 보관했다가 다음에 이어 붙인다.
struct EventReader {
    typealias Event = AnalysisJob.Event
    let cli:String
    private var rest = Data(), out:[Event] = [], current:Int?, calls:[String:Int] = [:], cwd = "", pending:(name:String,input:String)?
    private var asks:[String:[String:Any]] = [:], tasks:[(id:String,subject:String,status:String)] = [], board:Int?
    private static let kinds = ["Glob":"파일 찾기","Grep":"검색","Read":"파일 읽기","Edit":"수정","Write":"작성","TaskCreate":"할 일","TaskUpdate":"할 일","Bash":"명령"]
    fileprivate static let refused = " · 실행하지 않음"
    init(cli:String) { self.cli = cli }
    mutating func read(_ data:Data) {
        rest += data
        guard let end = rest.lastIndex(of:10) else { return }
        for line in rest[..<end].split(separator:10) { if let o = (try? JSONSerialization.jsonObject(with:line)) as? [String:Any] { add(o) } }
        rest = Data(rest[(end+1)...])
    }
    private func relative(_ path:String) -> String { !cwd.isEmpty && path.hasPrefix(cwd + "/") ? String(path.dropFirst(cwd.count + 1)) : path }
    private func line(_ command:String) -> String { command.split(whereSeparator:\.isNewline).joined(separator:" ") }
    /// 도구의 결과는 수만 자일 수 있으므로 보여 줄 앞부분만 줄로 나눈다.
    private func clip(_ text:String,lines:Int = .max) -> String {
        let head = text.prefix(1500).split(separator:"\n",omittingEmptySubsequences:false).prefix(lines).joined(separator:"\n")
        return head.utf8.count == text.utf8.count ? head : head + "\n… (\(text.count - head.count)자 생략)"
    }
    private mutating func add(_ o:[String:Any]) {
        if cli == "Claude Code", let e = o["event"] as? [String:Any] {
            if e["type"] as? String == "content_block_start" {
                if let n = current { out[n].live = false }
                current = nil; pending = nil
                let block = e["content_block"] as? [String:Any], type = block?["type"] as? String ?? ""
                if let kind = ["thinking":"생각","text":"응답"][type] { current = out.count; out.append(Event(kind:kind,title:"",live:true)) }
                else if type == "tool_use", let name = block?["name"] as? String, Self.kinds[name] != nil { pending = (name,"") }
            }
            else if e["type"] as? String == "content_block_delta", let d = e["delta"] as? [String:Any] {
                if let n = current { out[n].text += (d["text"] ?? d["thinking"]) as? String ?? ""; out[n].tokens += d["estimated_tokens"] as? Int ?? 0 }
                pending?.input += d["partial_json"] as? String ?? ""
            }
            else if e["type"] as? String == "content_block_stop", let n = current { out[n].live = false; current = nil }
        } else if cli == "Claude Code", let content = (o["message"] as? [String:Any])?["content"] as? [[String:Any]] {
            for c in content {
                if o["type"] as? String == "assistant", c["type"] as? String == "tool_use" {
                    pending = nil
                    let input = c["input"] as? [String:Any] ?? [:], name = c["name"] as? String ?? "", kind = Self.kinds[name] ?? ""
                    func value(_ key:String) -> String { input[key] as? String ?? "" }
                    let scope = value("path").isEmpty ? "" : " · " + relative(value("path"))
                    let item:Event? = switch name {
                    case "Glob","Grep": Event(kind:kind,title:value("pattern") + scope,live:true)
                    case "Read": Event(kind:kind,title:relative(value("file_path")),live:true)
                    case "Edit": Event(kind:kind,title:relative(value("file_path")),text:clip(value("old_string")),detail:clip(value("new_string")),live:true)
                    case "Write": Event(kind:kind,title:relative(value("file_path")),text:clip(value("content")),live:true)
                    case "Bash": Event(kind:kind,title:line(value("command")),live:true,call:c["id"] as? String,command:value("command"))
                    default: nil
                    }
                    if let item { calls[c["id"] as? String ?? ""] = out.count; out.append(item) }
                    else if kind == "할 일" { asks[c["id"] as? String ?? ""] = input }
                } else if o["type"] as? String == "user", c["type"] as? String == "tool_result", let n = calls[c["tool_use_id"] as? String ?? ""] {
                    let text = c["content"] as? String ?? ((c["content"] as? [[String:Any]])?.compactMap { $0["text"] as? String }.joined(separator:"\n") ?? "")
                    out[n].live = false
                    if out[n].kind == "명령" {
                        out[n].text = text
                        // 실행하지 않은 명령은 이유만 남긴다. 앞부분은 Claude Code가 붙이고 뒷부분은 에이전트에게 하는 말이다. 명령의 출력에도 같은 문장이 있을 수 있으므로 끝나는지로 구분한다.
                        if c["is_error"] as? Bool == true, text.hasSuffix(Command.retry), !text.hasPrefix("Exit code ") {
                            let reason = text.dropLast(Command.retry.count), mark = "PreToolUse:Bash hook error: "
                            out[n].title += Self.refused; out[n].text = String(reason.hasPrefix(mark) ? reason.dropFirst(mark.count) : reason)
                        } else if c["is_error"] as? Bool == true { out[n].title += " · 실패" }
                    }
                    else if c["is_error"] as? Bool == true { out[n].title += " · 실패"; out[n].text = clip(text,lines:12); out[n].detail = "" }
                    else if ["파일 찾기","검색","파일 읽기"].contains(out[n].kind) { out[n].text = clip(text,lines:12) }
                } else if o["type"] as? String == "user", let input = asks[c["tool_use_id"] as? String ?? ""], c["is_error"] as? Bool != true, let result = o["tool_use_result"] as? [String:Any] {
                    // 없는 할 일을 고치려 한 호출은 is_error 없이 success만 false로 온다.
                    if let task = result["task"] as? [String:Any], let id = task["id"] as? String {
                        if board == nil { board = out.count; out.append(Event(kind:"할 일",title:"")) }
                        tasks.append((id,input["subject"] as? String ?? "","pending"))
                    } else if result["success"] as? Bool != false, let n = tasks.firstIndex(where:{ $0.id == input["taskId"] as? String }) {
                        tasks[n].subject = input["subject"] as? String ?? tasks[n].subject
                        tasks[n].status = input["status"] as? String ?? tasks[n].status
                    }
                }
            }
        } else if cli == "Claude Code", o["type"] as? String == "result" {
            for n in out.indices { out[n].live = false }; current = nil; pending = nil
            // 관리자 정책이나 Claude Code의 검사가 막은 명령은 결과에만 표시되고, 호출의 결과로는 실패한 명령과 구분할 수 없다. 영어 안내는 이유로 바꾼다.
            for call in o["permission_denials"] as? [[String:Any]] ?? [] {
                if let n = calls[call["tool_use_id"] as? String ?? ""], out[n].kind == "명령", out[n].title.hasSuffix(" · 실패") { out[n].title = String(out[n].title.dropLast(5)) + Self.refused; out[n].text = Command.policy }
            }
        }
        else if cli == "Claude Code", o["type"] as? String == "system", o["subtype"] as? String == "init" { cwd = o["cwd"] as? String ?? "" }
        else if cli == "Codex", o["type"] as? String == "item.completed", let item = o["item"] as? [String:Any], let t = item["text"] as? String, let k = ["reasoning":"생각","agent_message":"응답"][item["type"] as? String ?? ""] { out.append(Event(kind:k,title:"",text:t)) }
    }
    /// 지금까지 읽은 항목. 할 일 목록은 카드 하나로 모으고, 도구 입력을 작성하는 동안에는 그 도구를 맨 끝에 붙인다.
    var events:[Event] {
        var list = out
        let tasks = tasks.filter { $0.status != "deleted" }
        if let board, !tasks.isEmpty {
            list[board].title = "\(tasks.count { $0.status == "completed" }) / \(tasks.count) 완료"
            list[board].text = tasks.map { (["completed":"완료","in_progress":"진행 중"][$0.status] ?? "대기") + " · " + $0.subject }.joined(separator:"\n")
        }
        if let pending, let kind = Self.kinds[pending.name] { list.append(Event(kind:kind,title:kind == "할 일" ? "목록 갱신" : kind == "명령" ? line(AnalysisJob.values("command",pending.input).first ?? "") : relative(AnalysisJob.values("file_path|pattern",pending.input).first ?? ""),live:true)) }
        return list.compactMap { item in
            var e = item
            guard ["생각","응답"].contains(e.kind) else { return e.live || !e.text.isEmpty || !e.title.isEmpty ? e : nil }
            if e.text.isEmpty {
                // 추론 요약은 추론이 끝날 무렵에 오고, 그 전에는 새로 추론한 토큰 수만 온다. 요약이 끝까지 오지 않을 수도 있다.
                guard e.tokens > 0 else { return nil }
                e.text = e.live ? "추론하고 있습니다. 지금까지 약 \(e.tokens)토큰을 추론했습니다." : AnalysisJob.unsummarized
            } else if e.kind == "생각" ? AnalysisJob.korean(e.text) : note(e.text) { e.kind = "진행 설명" }
            return e
        }
    }
    /// 응답 가운데 결과 JSON이 아닌 문장. 작성 중인 JSON은 해석되지 않으므로 JSON이 시작됐는지로 구분한다.
    private func note(_ text:String) -> Bool { !text.drop(while:\.isWhitespace).hasPrefix("```") && text.range(of:AnalysisJob.jsonStart,options:.regularExpression) == nil }
}

extension AnalysisJob.Event {
    /// 셸 명령의 카드에 붙일 표시. 기록이 없으면 nil이다. 관리자 정책이 막은 명령은 기록에 실행한 것으로 남으므로 결과를 함께 본다.
    func mark(_ records:[Command.Record]) -> String? {
        guard let call, let record = records.first(where:{ $0.id == call }) else { return nil }
        switch record.decision {
        case .denied: return "거부함"
        case .blocked: return "차단함"
        case _ where title.hasSuffix(EventReader.refused): return "차단함"
        case .query,.registered: return "묻지 않고 실행"
        case .saved,.always: return "항상 허용"
        case .once: return "이번만 허용"
        case nil: return live ? "승인 대기" : "차단함"   // 답을 받기 전에 hook이 끝나면 명령은 실행되지 않는다.
        }
    }
}

actor AgentPanes {
    static let shared = AgentPanes()
    #if PANE_CHECK
    let socket = "orch-check-\(getpid())"
    #else
    let socket = "orch-vmodel"
    #endif
    let target = "Orch:Agents"
    private let fm = FileManager.default
    @discardableResult func tmux(_ arguments:[String]) throws -> String {
        let dirs = ["/opt/homebrew/bin","/usr/local/bin",fm.homeDirectoryForCurrentUser.path+"/.local/bin"] + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator:":").map(String.init)
        guard let path = dirs.map({ $0+"/tmux" }).first(where:fm.isExecutableFile) else { throw PaneError("tmux를 찾지 못했습니다. 설치 후 다시 시도해 주세요.") }
        let p = Process(), output = Pipe()
        p.executableURL = URL(fileURLWithPath:path)
        p.arguments = ["-L",socket,"-f","/dev/null"] + arguments
        p.environment = ProcessInfo.processInfo.environment.filter { ["HOME","USER","LOGNAME","PATH","TMPDIR","SHELL","LANG"].contains($0.key) }
        p.standardInput = FileHandle.nullDevice; p.standardOutput = output; p.standardError = FileHandle.nullDevice
        try p.run()
        let data = output.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw PaneError("tmux 작업 패널을 열 수 없습니다. 다시 시도해 주세요.") }
        return String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    func prepare() throws {
        if (try? tmux(["list-panes","-t",target])) != nil { return }
        try tmux(["new-session","-d","-s","Orch","-n","Agents","-x","220","-y","100","/bin/cat","-u"])
    }
    func run(_ job:AnalysisJob,prompt:String,originals:[String:String] = [:],resuming:Bool = false,report:@Sendable (String) async -> Void) async throws -> String {
        let job = resuming ? job : job.limited()   // 작업 폴더에 저장하는 값과 아래에서 기다리는 시간이 같아야 한다.
        // 오류로 끝내기 전에 워커를 멈추고 끝날 때까지(최대 10초, 명령 실행을 허용한 작업은 15초) 기다린다. 그래야 되돌리기가 에이전트의 쓰기와 겹치지 않는다.
        // 워커가 먼저 죽었으면 done이 생기지 않으므로 남은 에이전트를 직접 끝낸다.
        func stop() async {
            job.cancel(); for _ in 0..<(job.rules == nil ? 40 : 60) where !fm.fileExists(atPath:job.file("done").path) { try? await Task.detached { try await Task.sleep(for:.milliseconds(250)) }.value }
            if !fm.fileExists(atPath:job.file("done").path) { await Task.detached { AnalysisJob.endAgent(in:job.directory,tries:job.rules == nil ? 10 : 50) }.value }
        }
        do { try prepare() } catch where resuming { await stop(); throw error }
        let pane: String
        if resuming {
            do { pane = try String(contentsOf:job.file("pane"),encoding:.utf8) } catch { await stop(); throw PaneError("작업 패널을 찾지 못했습니다. 다시 시작해 주세요.") }
        } else {
        try job.store()
        try JSONEncoder().encode(originals).write(to:job.file("originals"))
        try Data(prompt.utf8).write(to:job.file("prompt"))
        if let rules = job.rules { try Command.save(rules,in:job.directory) }
        try Task.checkCancellation()
        guard let exe = Bundle.main.executableURL else { throw PaneError("Orch 실행 파일을 찾지 못했습니다.") }
        pane = try tmux(["split-window","-d","-P","-F","#{pane_id}","-t",target,"-c",job.directory.path,exe.path,"--orch-worker",job.id.uuidString])
        do {
            guard pane.hasPrefix("%"), Int(pane.dropFirst()) != nil else { throw PaneError("패널 번호를 확인하지 못했습니다.") }
            try Data(pane.utf8).write(to:job.file("pane"))
        } catch { await stop(); throw error }   // 워커는 이미 시작했다.
        _ = try? tmux(["select-layout","-t",target,"tiled"])
        }
        #if PANE_CHECK
        defer { try? fm.removeItem(at:job.directory) }
        #endif
        var previous = "", ticks = 0, spent = 0, waiting = false
        while !fm.fileExists(atPath:job.file("done").path) {
            if Task.isCancelled { job.cancel() }
            if ticks % 4 == 0 {
                waiting = job.rules != nil && !Command.pending(in:job.directory).isEmpty
                let display = try? tmux(["capture-pane","-p","-t",pane])
                if display == nil {
                    if fm.fileExists(atPath:job.file("done").path) { break }
                    await stop(); throw PaneError("작업 패널이 예기치 않게 닫혔습니다. 다시 시작해 주세요.")
                }
                if let display, !display.isEmpty, display != previous { previous = display; await report(display) }
            }
            if spent > 4 * (job.minutes * 60 + 20) { await stop(); throw PaneError("작업 시간이 초과됐습니다. 다시 시도해 주세요.") }
            ticks += 1
            if !waiting { spent += 1 }   // 사용자의 답을 기다리는 시간은 제한 시간에 넣지 않는다.
            if Task.isCancelled { try? await Task.detached { try await Task.sleep(for:.milliseconds(250)) }.value }
            else { try? await Task.sleep(for:.milliseconds(250)) }
        }
        try Task.checkCancellation()
        let status = try String(contentsOf:job.file("done"),encoding:.utf8)
        guard status.isEmpty else { throw PaneError(status) }
        return try String(contentsOf:job.file("result.txt"),encoding:.utf8)
    }
}

extension AnalysisJob {
    static func worker(_ token:String) {
        // 패널이 닫혀도 살아남아 취소를 확인하고 에이전트를 끝낸다. SIG_IGN은 exec 뒤의 자식 프로세스가 물려받을 수 있으므로 빈 함수를 쓴다.
        signal(SIGHUP) { _ in }
        guard let id = UUID(uuidString:token) else { return }
        let directory = folder(id)
        guard let data = try? Data(contentsOf:directory.appendingPathComponent("job")),
              let job = try? JSONDecoder().decode(AnalysisJob.self,from:data), job.id == id, job.owner > 1 else { return }
        var message = ""
        do { try job.execute() } catch { message = error.localizedDescription }
        job.closeChange()
        try? Data(message.utf8).write(to:job.file("done"),options:.atomic)
    }
    /// 도구를 실행하던 중에 끝났으면 그때의 상태를 기록한다. 앱이 나중에 기록하면 그 사이에 사용자가 고친 파일까지 에이전트의 변경이 된다.
    private func closeChange() { if let id = openChange() { try? Command.finish(id,in:directory) } }
    /// 마지막 기록이 아직 결과가 나오지 않은 호출이면 그 번호.
    /// 거부된 명령처럼 결과가 이미 나온 호출은 그 뒤에 사용자가 파일을 고쳤을 수 있어 채우지 않는다. 그러면 그 구간에 바뀐 파일은 되돌리지 않는다.
    private func openChange() -> String? {
        guard let last = Command.changes(in:directory).last, last.after == nil else { return nil }
        let answered = String(decoding:(try? Data(contentsOf:file("stdout"))) ?? Data(),as:UTF8.self).split(separator:"\n").contains { line in
            guard let o = Self.object(String(line)), o["type"] as? String == "user", let content = (o["message"] as? [String:Any])?["content"] as? [[String:Any]] else { return false }
            return content.contains { $0["tool_use_id"] as? String == last.id }
        }
        return answered ? nil : last.id
    }
    func execute() throws {
        print("Orch  /  \(stages[stage])\n\(agent.label)"); fflush(stdout)
        #if PANE_CHECK
        try execute(tools,limit:minutes * 240) { _ in AgentCommand(executable:"/bin/sh",arguments:["-c",agent.model == "slow" ? "exec /bin/sleep 30" : "exec /bin/cat"],environment:[:]) }
        #else
        try execute(tools,limit:minutes * 240) { try agent.command(in:directory,stage:stage,tools:$0,root:root,baseURL:rules?.baseURL) }
        #endif
    }
    /// 도구를 받아 만든 명령을 실행한다. limit과 tick은 0.25초 단위이다. Bash가 있는데 hook이 동작하지 않으면 명령이 묻지 않고 실행될 수 있으므로 Bash를 빼고 다시 시작한다.
    func execute(_ tools:String,limit:Int,tick:Int = 0,make:(String) throws -> AgentCommand) throws {
        func log(_ text:String) { print(text); fflush(stdout) }
        func exists(_ name:String) -> Bool { FileManager.default.fileExists(atPath:file(name).path) }
        let command = try make(tools), bash = tools.hasSuffix(",Bash")
        var tick = tick, count = 0, started = !bash, waiting = false
        func restart(_ reason:String) throws {
            guard !stopped() else { throw PaneError("작업을 취소했습니다.") }
            // 다시 시작하면 stderr를 비우므로 원인을 찾을 수 있게 끝부분을 이유와 함께 남긴다.
            let left = Worktree.redacted((try? String(contentsOf:file("stderr"),encoding:.utf8)) ?? "").split(whereSeparator:\.isNewline).joined(separator:" ").suffix(300)
            try Data((reason + (left.isEmpty ? "" : " Claude Code의 오류 출력: " + left)).utf8).write(to:file("unavailable"),options:.atomic); log(reason)
            if let rules { try Data(String(contentsOf:file("prompt"),encoding:.utf8).replacingOccurrences(of:Self.commandGuide(rules),with:"",options:.literal).utf8).write(to:file("prompt"),options:.atomic) }
            try execute(String(tools.dropLast(5)),limit:limit,tick:tick,make:make)
        }
        // hook의 onFailure는 2.1.295에 추가되었다. 그보다 낮으면 hook이 실패했을 때 명령이 그대로 실행된다. 부하가 높으면 확인이 5초를 넘길 수 있어 세 번까지 해 본다.
        if bash, !(0..<3).contains(where:{ _ in !stopped() && AgentCommand.supportsRestricted(command.executable,since:"2.1.295") }) { return try restart("Claude Code가 2.1.295보다 낮거나 버전을 확인할 수 없어 명령을 실행하지 않고 진행합니다.") }
        // 막을 파일은 명령을 만들 때 정해지므로 여기에서 알린다. 다시 시작하면 이미 적혀 있을 수 있다.
        if exists("wide") {
            let text = try String(contentsOf:file("prompt"),encoding:.utf8), guide = Self.wideGuide(writes:writes == true)
            if !text.hasSuffix(guide) { try Data((text + guide).utf8).write(to:file("prompt"),options:.atomic) }
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath:command.executable); task.arguments = command.arguments
        task.environment = command.environment; task.currentDirectoryURL = tools.isEmpty ? directory : root.map { URL(fileURLWithPath:$0) } ?? directory
        task.standardInput = try FileHandle(forReadingFrom:file("prompt"))
        #if PANE_CHECK
        let output = file("result.txt")
        #else
        let output = file("stdout")
        #endif
        // 다시 시작했으면 앞의 출력 뒤에 이어 쓴다. 화면은 읽던 위치부터 이어 읽고, 되돌릴 때는 앞에서 고친 파일도 찾아야 한다.
        if !FileManager.default.fileExists(atPath:output.path) { try Data().write(to:output) }
        try Data().write(to:file("stderr"))
        let writer = try FileHandle(forWritingTo:output)
        let start = try writer.seekToEnd()
        if start > 0 { try writer.write(contentsOf:Data("\n".utf8)) }
        /// 이번에 실행한 에이전트의 출력. 앞에서 실행한 에이전트의 결과를 이번 결과로 읽지 않게 한다.
        func printed() throws -> String { String(decoding:try Data(contentsOf:output).dropFirst(Int(start)),as:UTF8.self) }
        task.standardOutput = writer
        task.standardError = try FileHandle(forWritingTo:file("stderr"))
        // 앱을 종료해서 남은 분석 에이전트는 다시 실행한 앱이 이어받지 않고 사본을 지우므로, 읽던 사본이 없어지면 스스로 끝낸다.
        // 디자인 근거를 찾는 작업은 사본이 없으므로 앱이 종료되었는지 확인한다.
        func stopped() -> Bool { designs == true && kill(owner,0) != 0 || FileManager.default.fileExists(atPath:file("cancel").path) || !FileManager.default.fileExists(atPath:directory.path) || writes != true && root.map { !FileManager.default.fileExists(atPath:$0) } == true }
        guard !stopped() else { throw CancellationError() }
        try task.run()
        // 워커가 먼저 죽으면 앱이 이 기록으로 에이전트를 찾아 끝낸다. 쓰지 못해도 워커가 끝낼 수 있으므로 계속한다.
        if let born = Command.born(task.processIdentifier) { try? Data("\(task.processIdentifier) \(born)".utf8).write(to:file("agent"),options:.atomic) }
        log("작업 내용을 전달했습니다. 응답을 기다리고 있습니다.")
        // 명령 실행을 허용한 작업은 Claude Code가 실행 중인 명령의 프로세스까지 정리하도록 더 기다린다.
        func end() {
            // Claude Code는 SIGTERM을 받으면 실행하던 명령의 결과를 쓰고 끝나므로, 끝난 뒤에는 결과가 이미 나온 호출과 구분할 수 없다.
            let open = openChange()
            task.terminate()
            for _ in 0..<(rules == nil ? 10 : 50) where task.isRunning { Thread.sleep(forTimeInterval:0.1) }
            if task.isRunning { kill(task.processIdentifier,SIGKILL) }
            task.waitUntilExit()
            if let open { try? Command.finish(open,in:directory) }
        }
        /// 다시 시작해야 하면 그 이유. SessionStart hook은 init보다 먼저 실행되므로 init이나 대화가 나왔는데 ready가 없으면 hook이 동작하지 않는 것이다.
        func problem() -> String? {
            guard !started else { return nil }
            // 큰 JSON 한 줄이라 중간까지만 쓰였을 수 있으므로 완성된 줄만 본다.
            let data = (try? Data(contentsOf:output)) ?? Data()
            started = data[..<(data.lastIndex(of:10) ?? 0)].split(separator:10).contains { line in
                let o = Self.object(String(decoding:line,as:UTF8.self)), type = o?["type"] as? String ?? ""
                return ["assistant","user","stream_event"].contains(type) || (type == "system" && o?["subtype"] as? String == "init")
            }
            if started { return exists("ready") ? nil : "명령을 확인하는 hook이 동작하지 않아 명령을 실행하지 않고 진행합니다." }
            return task.isRunning ? nil : "명령 실행을 허용한 상태로 에이전트가 시작되지 않아 명령을 실행하지 않고 진행합니다."
        }
        while task.isRunning {
            if stopped() || tick >= limit {
                end()
                throw PaneError(tick >= limit ? "\(limit / 240)분 안에 응답을 받지 못했습니다." : "작업을 취소했습니다.")
            }
            if let reason = problem() { end(); return try restart(reason) }
            if rules != nil && count % 4 == 0 { waiting = !Command.pending(in:directory).isEmpty }
            Thread.sleep(forTimeInterval:0.25); count += 1
            if !waiting { tick += 1 }   // 사용자의 답을 기다리는 시간은 제한 시간에 넣지 않는다.
        }
        task.waitUntilExit()
        // 취소를 남기면 승인을 기다리던 hook이 거부로 끝나고, 에이전트가 위의 확인보다 먼저 정상 종료할 수 있다.
        if stopped() { throw PaneError("작업을 취소했습니다.") }
        if let reason = problem() { return try restart(reason) }
        guard task.terminationStatus == 0 else {
            // Claude Code는 실패 사유를 stderr가 아니라 stdout JSON의 result에 남긴다.
            let detail = Self.final((try? printed()) ?? "")?["result"] as? String ?? ""
            let error = ((try? String(contentsOf:file("stderr"),encoding:.utf8)) ?? "").lowercased() + detail.lowercased()
            if error.contains("401") || error.contains("403") || error.contains("login") { throw PaneError("에이전트의 로그인 상태와 모델 접근 권한을 확인해 주세요.") }
            if error.contains("429") { throw PaneError("요청 한도나 사용 예산을 확인해 주세요.") }
            throw PaneError("\(agent.cli) 실행에 실패했습니다. 모델과 추론 강도, 서버 설정을 확인해 주세요. (종료 코드 \(task.terminationStatus))" + (detail.isEmpty ? "" : " " + detail))
        }
        #if !PANE_CHECK
        try unpack(printed())
        #endif
    }
}

#if AGENT_CHECK
extension AnalysisJob {
    /// 명령 실행을 허용한 작업의 도구, 폴더, 제한 시간, 정리와 hook이 동작하지 않을 때의 처리. 폴더는 임시 위치에 만든다.
    static func check() throws {
        let fm = FileManager.default, agent = Analyst(account:UUID(),cli:"Claude Code",model:"m",effort:"High",server:"",api:false)
        precondition(jobs.path.hasPrefix(fm.temporaryDirectory.path) && jobs.lastPathComponent.hasSuffix("-Jobs"))
        defer { try? fm.removeItem(at:jobs) }
        let hangup = signal(SIGHUP,SIG_DFL); defer { signal(SIGHUP,hangup) }   // worker를 이 프로세스에서 부르므로 끝나면 되돌린다.
        func exists(_ url:URL) -> Bool { fm.fileExists(atPath:url.path) }
        func make(rules:Command.Rules? = .init(root:"/w"),create:Bool = true) throws -> AnalysisJob {
            var job = AnalysisJob(agent:agent,stage:3)
            job.root = fm.temporaryDirectory.path; job.writes = true; job.rules = rules
            guard create else { return job }
            if rules != nil { try fm.createDirectory(at:jobs,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]) }
            try fm.createDirectory(at:job.directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            try JSONEncoder().encode(job).write(to:job.file("job")); try Data().write(to:job.file("prompt"))
            if let rules { try Command.save(rules,in:job.directory) }
            return job
        }

        // 도구와 제한 시간
        var job = try make(create:false)
        precondition(job.tools == "Read,Grep,Glob,Edit,Write,TaskCreate,TaskUpdate,Bash" && job.minutes == 60)
        job.writes = false; precondition(job.tools == "Read,Grep,Glob,TaskCreate,TaskUpdate"); job.root = nil; precondition(job.tools.isEmpty)
        for cli in ["Codex","Gemini"] { var other = AnalysisJob(agent:Analyst(account:UUID(),cli:cli,model:"m",effort:"High",server:"",api:false)); other.root = "/w"; other.writes = true; other.rules = .init(root:"/w"); precondition(other.tools.isEmpty) }
        precondition([0,3,45,120].map { minutes($0,tools:true,commands:true) } == [60,60,45,120])

        // 작업 폴더의 위치. Pipeline은 rules가 없는 사본으로 폴더를 찾고 지운다.
        job = try make(create:false)
        var copy = job; copy.rules = nil
        let kept = jobs.appendingPathComponent("orch-\(job.id)"), temporary = fm.temporaryDirectory.appendingPathComponent("orch-\(job.id)")
        precondition(job.directory == kept && copy.directory == temporary && restore(job.id) == nil)
        job = try make(); copy = job; copy.rules = nil
        precondition(copy.directory == job.directory && copy.directory.deletingLastPathComponent().path == jobs.path && restore(job.id)?.rules?.root == "/w" && restore(job.id)?.tools == job.tools)
        precondition((try? Command.folder(job.directory.path)) != nil)
        copy.cancel(); precondition(exists(job.file("cancel")))
        worker(job.id.uuidString); precondition(exists(job.file("done")))   // 설정에 없는 에이전트라 실행하지 않고 끝난다.
        try MainActor.assumeIsolated {
            let line = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t","name":"Read","input":{"file_path":"/a"}}]}}"# + "\n"
            try Data(line.utf8).write(to:job.file("stdout")); precondition(copy.events().map(\.title) == ["/a"])
            // 다른 작업을 읽을 때 폴더가 없는 작업만 잊는다.
            let other = try make(rules:nil); defer { try? fm.removeItem(at:other.directory) }
            try Data().write(to:other.file("stdout")); _ = other.events()
            precondition(other.directory.deletingLastPathComponent().path == fm.temporaryDirectory.path && readers[job.id] != nil)
        }
        // 도구의 결과는 앞의 1500자 안에서 12줄까지만 남긴다.
        func shown(_ result:String) throws -> [String] {
            let lines:[[String:Any]] = [["type":"assistant","message":["content":[["type":"tool_use","id":"t","name":"Read","input":["file_path":"/a"]]]]],["type":"user","message":["content":[["type":"tool_result","tool_use_id":"t","content":result]]]]]
            let raw = try lines.map { String(decoding:try JSONSerialization.data(withJSONObject:$0),as:UTF8.self) }.joined(separator:"\n")
            return AnalysisJob.events(cli:"Claude Code",raw:raw).map(\.text)
        }
        let rows = (1...20).map { "\($0)번 줄" }, short = rows.prefix(12).joined(separator:"\n"), tall = rows.joined(separator:"\n"), wide = String(repeating:"한",count:2000), full = String(repeating:"한",count:1500), crlf = rows.joined(separator:"\r\n")
        for (result,expected) in [(short,short),(full,full),(crlf,crlf),(tall,short + "\n… (\(tall.count - short.count)자 생략)"),(wide,String(repeating:"한",count:1500) + "\n… (500자 생략)")] {
            let found = try shown(result); precondition(found == [expected],"\(found)")
        }
        // 화면 밖에서 읽어도 결과가 같고, 그 뒤에는 늘어난 부분을 이어 읽는다.
        try MainActor.assumeIsolated {
            let unread = try make(rules:nil); defer { try? fm.removeItem(at:unread.directory) }
            func line(_ path:String) -> String { #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"\#(path)","name":"Read","input":{"file_path":"\#(path)"}}]}}"# + "\n" }
            try Data(line("/a").utf8).write(to:unread.file("stdout")); precondition(!unread.isRead)
            var done = false; Task { @MainActor in await unread.load(); done = true }
            let limit = Date().addingTimeInterval(5); while !done && Date() < limit { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
            precondition(done && unread.isRead && unread.events() == events(cli:agent.cli,raw:line("/a")))
            let handle = try FileHandle(forWritingTo:unread.file("stdout")); try handle.seekToEnd(); try handle.write(contentsOf:Data(line("/b").utf8)); try handle.close()
            precondition(unread.events().map(\.title) == ["/a","/b"])
            // 폴더가 없을 때 읽은 작업의 에이전트가 바뀌면 새 CLI의 출력을 읽는다.
            let queued = try make(rules:nil,create:false); precondition(queued.events().isEmpty)
            let renewed = queued.renewed(Analyst(account:UUID(),cli:"Codex",model:"m",effort:"High",server:"",api:false))
            try fm.createDirectory(at:renewed.directory,withIntermediateDirectories:false); defer { try? fm.removeItem(at:renewed.directory) }
            try Data((#"{"type":"item.completed","item":{"type":"agent_message","text":"확인했습니다."}}"# + "\n").utf8).write(to:renewed.file("stdout"))
            precondition(renewed.id == queued.id && renewed.events().count == 1)
        }
        try fm.removeItem(at:copy.directory); precondition(!exists(kept) && copy.directory == fm.temporaryDirectory.appendingPathComponent("orch-\(job.id)"))

        // 남은 작업 정리
        let running = try make(), ended = try make(), left = try make(), done = try make(), others = ["memo","orch-memo","orch-\(UUID().uuidString.lowercased())"].map(jobs.appendingPathComponent)
        for url in others { try fm.createDirectory(at:url,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700]); try Data().write(to:url.appendingPathComponent("done")) }
        for job in [ended,done] { try Data().write(to:job.file("done")) }
        clean(keeping:[running.id,ended.id])
        precondition(!exists(running.file("cancel")) && !exists(ended.file("cancel")) && exists(ended.file("done")) && exists(left.file("cancel")) && !exists(done.directory) && others.allSatisfy { exists($0.appendingPathComponent("done")) && !exists($0.appendingPathComponent("cancel")) })
        // 워커가 비정상으로 끝나 done이 없어도 다음에 지운다. 이어받을 작업은 취소를 남겼어도 지우지 않는다.
        running.cancel(); clean(keeping:[running.id,ended.id])
        precondition(!exists(left.directory) && exists(running.directory) && exists(ended.directory) && others.allSatisfy(exists))

        // 도구를 실행하던 중에 끝나면 워커가 done을 쓰기 전에 그때의 상태를 기록한다. 결과가 이미 나온 호출은 채우지 않고, 기록하지 못해도 done은 쓴다.
        let source = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString); try fm.createDirectory(at:source,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:source); try? fm.removeItem(at:Worktree.home) }
        try Worktree.git(source,["init","-q"]); try Worktree.git(source,["commit","-q","--allow-empty","-m","initial"],config:["user.name=T","user.email=t@example.com","commit.gpgSign=false"])
        let root = try Worktree.prepare(path:source.path,id:UUID()), before = try Worktree.snapshot(root); try Data("명령\n".utf8).write(to:root.appendingPathComponent("a.txt")); let after = try Worktree.snapshot(root)
        for (answered,path,expected) in [(false,root.path,after),(true,root.path,nil),(false,"/w",nil)] as [(Bool,String,String?)] {
            let job = try make(rules:.init(root:path)), answer = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2","is_error":true,"content":"x"}]}}"#
            for (n,id) in ["t1","t2"].enumerated() { try JSONEncoder().encode(Command.Change(n:n+1,id:id,path:nil,before:before)).write(to:job.file("change-" + id)) }
            let lines = [answer.replacingOccurrences(of:"t2",with:"t1"),#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"x"}}]}}"#,#"{"type":"tool_progress","tool_use_id":"t2"}"#] + (answered ? [answer] : [])
            try Data(lines.joined(separator:"\n").utf8).write(to:job.file("stdout")); worker(job.id.uuidString)
            func date(_ name:String) throws -> Date { try fm.attributesOfItem(atPath:job.file(name).path)[.modificationDate] as! Date }
            let found = Command.changes(in:job.directory), late = try date("change-t2") > date("done"); precondition(found.map(\.after) == [nil,expected] && !late,"\(found)")
        }

        // hook이 동작하지 않으면 Bash 없이 한 번만 다시 시작한다. 가짜 Claude Code는 받은 도구를 calls에, 끝난 순서를 order에 남긴다.
        let start = #"echo '{"type":"system","subtype":"init","cwd":"/w"}'"#, finish = #"echo '{"type":"result","result":"ok"}'"#
        /// wrong은 버전을 다른 형식으로 답할 횟수, second는 Bash 없이 다시 시작했을 때 실행할 내용이다.
        func run(_ body:String,version:String = "2.1.295",wrong:Int = 0,second:String? = nil,limit:Int = 1200,tick:Int = 0,_ prepare:(AnalysisJob) throws -> Void = { _ in }) throws -> (job:AnalysisJob,calls:[String],order:String,reason:String?,error:String?) {
            let job = try make(), script = job.file("claude")
            try Data("#!/bin/sh\ncd '\(job.directory.path)'\nif [ \"$1\" = --version ]; then echo >> versions; [ $(wc -l < versions) -gt \(wrong) ] && echo '\(version) (Claude Code)' || echo x; exit; fi\necho \"$1\" >> calls; echo start >> order\ncase $1 in *Bash) ;; *) \(second ?? start + "; " + finish); exit;; esac\n\(body)\n".utf8).write(to:script)
            try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:script.path)
            try prepare(job)
            var error:String?
            do { try job.execute(job.tools,limit:limit,tick:tick) { AgentCommand(executable:script.path,arguments:[$0],environment:["PATH":"/usr/bin:/bin"]) } } catch let e { error = e.localizedDescription }
            func text(_ name:String) -> String? { try? String(contentsOf:job.file(name),encoding:.utf8) }
            return (job,(text("calls") ?? "").split(separator:"\n").map(String.init),(text("order") ?? "").replacingOccurrences(of:"\n",with:" "),text("unavailable"),error)
        }
        let all = "Read,Grep,Glob,Edit,Write,TaskCreate,TaskUpdate,Bash", fallback = String(all.dropLast(5))
        // 명령 실행은 파일을 고치는 Claude Code 작업(3~6단계)에만 허용한다.
        let config = ProjectConfig(path:"/w",build:"make",baseURL:"http://localhost:1",allowed:["mvn test"])
        let reading = "Read,Grep,Glob,TaskCreate,TaskUpdate"
        for (cli,stages,writes,root,tools) in [("Claude Code",3...6,true,"/w",all),("Claude Code",0...2,false,"/w",reading),("Claude Code",3...6,nil,"/w",reading),("Claude Code",3...6,true,nil,""),("Codex",0...6,true,"/w",""),("Gemini",0...6,true,"/w","")] as [(String,ClosedRange<Int>,Bool?,String?,String)] {
            for stage in stages {
                var job = AnalysisJob(agent:Analyst(account:UUID(),cli:cli,model:"m",effort:"High",server:"",api:false),stage:stage); job.writes = writes; job.root = root; job.rules = job.commandRules(config)
                var found = [String](); if let rules = job.rules { found = [rules.root] + rules.registered + rules.allowed + [rules.baseURL ?? ""] }
                precondition(found == (tools == all ? ["/w","make","mvn test","http://localhost:1"] : []) && job.tools == tools,"\(cli) \(stage) \(found) \(job.tools)")
            }
        }
        // 정상. init 줄이 중간까지만 쓰였을 때는 기다린다.
        for body in ["touch ready; \(start); sleep 0.6; \(finish)",#"printf '{"type":"system","subtype":"init",'; sleep 0.7; touch ready; echo '"cwd":"/w"}'; "# + finish] {
            let r = try run(body); precondition(r.calls == [all] && r.reason == nil && r.error == nil && exists(r.job.file("result.txt")),"\(r)")
        }
        // 버전이 낮으면 Bash가 있는 명령은 한 번도 실행하지 않는다.
        for version in ["2.1.294","2.1.99","x"] { let r = try run(finish,version:version); precondition(r.calls == [fallback] && r.reason?.contains("2.1.295") == true && r.error == nil,"\(r)") }
        // 버전 확인이 실패하면 세 번까지 해 보고, 취소했으면 확인하지 않는다.
        for (wrong,calls) in [(1,[all]),(2,[all]),(3,[fallback])] {
            let r = try run("touch ready; \(start); \(finish)",wrong:wrong), versions = try Data(contentsOf:r.job.file("versions")).count
            precondition(r.calls == calls && (r.reason == nil) == (calls == [all]) && r.error == nil && versions == min(wrong + 1,3),"\(wrong) \(versions) \(r)")
        }
        let halted = try run(finish) { $0.cancel() }; precondition(halted.calls.isEmpty && !exists(halted.job.file("versions")) && halted.reason == nil && halted.error == "작업을 취소했습니다.","\(halted)")
        // 다시 시작해도 앞에서 쓴 시간을 이어서 센다. 0부터 다시 세면 끝까지 실행된다.
        let late = try run(finish,version:"2.1.294",second:"sleep 10; \(start); \(finish)",limit:1200,tick:1200); precondition(late.reason != nil && late.error?.contains("응답을 받지 못했습니다") == true,"\(late)")
        // init 없이 대화가 먼저 나와도 ready를 확인한다.
        for type in ["assistant","user","stream_event"] {
            let line = "echo '{\"type\":\"\(type)\"}'"
            var r = try run(line + "; exec sleep 30"); precondition(r.calls == [all,fallback] && r.reason?.contains("hook") == true && r.error == nil,"\(r)")
            r = try run("touch ready; \(line); \(finish)"); precondition(r.calls == [all] && r.reason == nil && r.error == nil,"\(r)")
        }
        // ready 없이 init이 나옴. 앞의 프로세스가 정리를 마치고(1초 넘게 걸림) 끝난 뒤에 다시 시작하고, 앞에서 고친 파일도 찾는다.
        // init과 수정 기록은 한 번에 쓴다. 정리하는 시간이 부하 때문에 5초를 넘기면 강제 종료되므로 다시 해 본다.
        let edited = #"printf '%s\n%s\n{' '{"type":"system","subtype":"init","cwd":"/w"}' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"/w/a"}}]}}'"#
        func slow() throws -> (job:AnalysisJob,calls:[String],order:String,reason:String?,error:String?) { try run("trap 'sleep 1.5; echo end >> order; exit' TERM; \(edited); sleep 30 & wait") }
        var r = try slow()
        for _ in 0..<2 where !r.order.contains("end") { r = try slow() }
        precondition(r.calls == [all,fallback] && r.order == "start end start " && r.reason?.contains("hook") == true && r.error == nil && r.job.touched() == ["/w/a"],"\(r)")
        // 앞의 출력이 줄 중간에서 끝났어도 다음 실행의 첫 줄은 온전한 한 줄이다.
        let inits = try String(contentsOf:r.job.file("stdout"),encoding:.utf8).split(separator:"\n").count { object(String($0))?["subtype"] as? String == "init" }; precondition(inits == 2,"\(inits)")
        MainActor.assumeIsolated { precondition(r.job.events().map(\.title) == ["a"]) }
        r = try run("\(start); \(finish)"); precondition(r.calls == [all,fallback] && r.reason?.contains("hook") == true && r.error == nil,"\(r)")   // 확인하기 전에 끝남
        // init 전에 종료됨
        for body in ["exit 1","touch ready; exit 1",#"echo '{"type":"result","is_error":true,"result":"x"}'"#] { r = try run(body); precondition(r.calls == [all,fallback] && r.reason?.contains("시작되지 않아") == true && r.error == nil,"\(r)") }
        // 다시 시작하면 앞에서 실행한 에이전트의 오류 출력을 이유와 함께 남긴다. 비밀 값이 있는 줄은 뺀다.
        r = try run("echo '알 수 없는 옵션' >&2; echo token=x >&2; echo '두 번째 줄' >&2; exit 1",second:"echo 다음 >&2; \(start); \(finish)")
        precondition(r.error == nil && r.reason?.hasSuffix("진행합니다. Claude Code의 오류 출력: 알 수 없는 옵션 두 번째 줄") == true,"\(r)")
        // 앞에서 실행한 에이전트의 결과를 다시 시작한 에이전트의 결과나 실패한 이유로 쓰지 않는다.
        let early = #"echo '{"type":"result","result":"앞의 결과"}'"#
        for (code,message) in [(0,"응답을 읽지 못했습니다"),(3,"종료 코드 3")] { r = try run(early,second:"\(start); exit \(code)"); precondition(r.calls == [all,fallback] && r.error?.contains(message) == true && r.error?.contains("앞의") == false && !exists(r.job.file("result.txt")),"\(r)") }
        // 다시 시작한 에이전트에게는 명령을 실행할 수 있다고 알리지 않는다.
        let ask = "요청" + guide(files:true,todo:true)
        for body in ["exit 1","cat > first; touch ready; \(start); \(finish)"] {
            r = try run(body,second:"cat > second; \(start); \(finish)") { try Data(("요청" + guide(files:true,todo:true,rules:$0.rules)).utf8).write(to:$0.file("prompt")) }
            func text(_ name:String) -> String? { try? String(contentsOf:r.job.file(name),encoding:.utf8) }
            precondition(r.error == nil && text("second") == (body == "exit 1" ? ask : nil) && (body == "exit 1" || text("first") == ask + commandGuide(.init(root:"/w"))),"\(r) \(text("second") ?? "")")
        }
        // 소스까지 막은 작업에는 읽을 수 없다는 것을 지시문 끝에 한 번만 알린다. 고치지 않는 작업에는 unverified를 적지 않는다.
        r = try run("exit 1",second:"cat > second; \(start); \(finish)") { try Data("요청".utf8).write(to:$0.file("prompt")); try Data().write(to:$0.file("wide")) }
        let told = wideGuide(writes:r.job.writes == true), read = try String(contentsOf:r.job.file("second"),encoding:.utf8); precondition(r.error == nil && read == "요청" + told,read)
        precondition(wideGuide(writes:true).hasSuffix("unverified에 적으세요.") && wideGuide(writes:false).hasSuffix("읽을 수 없습니다.") && wideGuide(writes:false).contains("token")); try FileManager.default.removeItem(at:r.job.file("wide"))
        // 작업이 끝나면 실행하지 않은 명령과 명령 없이 다시 시작한 이유를 남긴다. 예전에 저장한 스토리도 읽는다.
        var story = Feature.samples[3]; let blank = story.history.count; story.noteCommands(4,in:try make(rules:nil).directory); precondition(story.refused == nil && story.history.count == blank)
        try JSONEncoder().encode(Command.Record(n:1,id:"t1",command:"mvn test",reason:nil,cwd:"/w",decision:.denied)).write(to:r.job.file("command-t1")); try Data("다시 시작한 이유".utf8).write(to:r.job.file("unavailable"))
        story.refused = [3:[.init(command:"x",reason:"y")],4:[.init(command:"예전",reason:"y")]]; story.noteCommands(4,in:r.job.directory)
        let refused = [3:[Command.Refused(command:"x",reason:"y")],4:[Command.Refused(command:"mvn test",reason:"거부함")]], stored = try JSONEncoder().encode(story), restored = try JSONDecoder().decode(Feature.self,from:stored)
        precondition(story.refused == refused && restored.refused == refused && story.history.count == blank + 1 && story.history.last == "\(stages[4]) · 다시 시작한 이유","\(String(describing:story.refused)) \(story.history.suffix(2))")
        var fieldless = object(String(decoding:stored,as:UTF8.self))!; fieldless["refused"] = nil; let older = try JSONDecoder().decode(Feature.self,from:JSONSerialization.data(withJSONObject:fieldless)); precondition(older.refused == nil && older.title == story.title)
        // init 뒤에 실패하면 지금처럼 실패로 끝난다. 취소와 시간 초과도 다시 시작하지 않는다.
        r = try run("touch ready; \(start); exit 3"); precondition(r.calls == [all] && r.reason == nil && r.error?.contains("종료 코드 3") == true,"\(r)")
        r = try run("(sleep 0.4; touch cancel) & exec sleep 30"); precondition(r.calls == [all] && r.reason == nil && r.error == "작업을 취소했습니다.","\(r)")
        r = try run("touch ready; \(start); \(finish); touch cancel; exit 0"); precondition(r.calls == [all] && r.reason == nil && r.error == "작업을 취소했습니다." && !exists(r.job.file("result.txt")),"\(r)")   // 취소한 뒤에 정상 종료함
        r = try run("touch cancel; exit 1"); precondition(r.calls == [all] && r.reason == nil && r.error == "작업을 취소했습니다.","\(r)")
        r = try run("exec sleep 30",limit:2); precondition(!r.calls.contains(fallback) && r.reason == nil && r.error?.contains("응답을 받지 못했습니다") == true,"\(r)")

        // 명령을 실행하는 중에 중단하거나 시간이 초과되면, 신호를 받은 에이전트가 그 명령의 결과를 쓰고 끝나도 끝난 뒤의 상태를 기록한다. 신호를 보내기 전에 결과가 나온 호출은 채우지 않는다.
        for (answered,limit) in [(false,1200),(false,8),(true,1200)] {
            let place = try Worktree.prepare(path:source.path,id:UUID()), before = try Worktree.snapshot(place), answer = #"echo '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":true,"content":"This command was cut off"}]}}'"#
            r = try run("trap 'kill $!; sleep 0.3; echo 끝 >> \"\(place.path)/a.txt\"; cat cut; exit 143' TERM; touch ready; \(start); echo 시작 > '\(place.path)/a.txt'; \(answered ? answer : ":"); \(limit == 8 ? "" : "(sleep 0.6; touch cancel) &") sleep 30 & wait",limit:limit) { job in
                try Command.save(.init(root:place.path),in:job.directory); try JSONEncoder().encode(Command.Change(n:1,id:"t1",path:nil,before:before)).write(to:job.file("change-t1"))
                try Data((answer.dropFirst(6).dropLast() + "\n").utf8).write(to:job.file("cut"))
            }
            let ended = try Worktree.snapshot(place), error = r.error; worker(r.job.id.uuidString)   // 워커가 done을 쓰기 전에 다시 확인해도 결과가 같다.
            let found = Command.changes(in:r.job.directory).map(\.after), last = try String(contentsOf:place.appendingPathComponent("a.txt"),encoding:.utf8)
            precondition(r.calls == [all] && error?.contains(limit == 8 ? "응답을 받지 못했습니다" : "취소") == true && last == "시작\n끝\n" && found == [answered ? nil : ended],"\(answered) \(limit): \(found) \(last) \(r)")
        }

        // 답을 기다리는 동안에는 제한 시간(1초)을 세지 않고, 답한 뒤에 다시 센다.
        let clock = Date()
        r = try run("touch ready; \(start); exec sleep 30",limit:4) { job in
            Thread.detachNewThread { _ = try? Command.respond(["hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"t1","cwd":"/w","tool_input":["command":"mvn test"]],in:job.directory) }
            for _ in 0..<3000 where Command.pending(in:job.directory).isEmpty { Thread.sleep(forTimeInterval:0.01) }
            Thread.detachNewThread { Thread.sleep(forTimeInterval:2); precondition(Command.answer(.once,id:"t1",in:job.directory)) }
        }
        let seconds = Date().timeIntervalSince(clock)
        precondition(r.error?.contains("응답을 받지 못했습니다") == true && seconds > 2.7,"\(seconds) \(r)")

        // 패널이 닫혀 워커가 SIGHUP을 받아도 살아남아 취소를 확인하고 에이전트를 끝낸다.
        r = try run("touch ready; \(start); kill -HUP $PPID; (sleep 0.4; touch cancel) & exec sleep 30"); precondition(r.calls == [all] && r.error == "작업을 취소했습니다.","\(r)")

        // 워커가 먼저 죽으면 앱이 기록한 번호와 시작 시각으로 에이전트를 찾아 끝낸다. 실행할 때 남긴 기록은 실제 자식 프로세스의 것이고, 다시 시작하면 바뀐다.
        func text(_ job:AnalysisJob,_ name:String) -> String { ((try? String(contentsOf:job.file(name),encoding:.utf8)) ?? "").trimmingCharacters(in:.newlines) }
        r = try run("touch ready; \(start); echo $$ > s; mv s self; exec sleep 30") { job in
            Thread.detachNewThread {
                for _ in 0..<3000 where !["self","agent"].allSatisfy({ exists(job.file($0)) }) { Thread.sleep(forTimeInterval:0.01) }
                let pid = text(job,"self"); try! Data("\(pid) \(Command.born(Int32(pid)!) ?? 0)".utf8).write(to:job.file("expected")); endAgent(in:job.directory,tries:50)
            }
        }
        precondition(r.calls == [all] && r.error?.contains("종료 코드 15)") == true && text(r.job,"agent") == text(r.job,"expected"),"\(r) \(text(r.job,"agent")) \(text(r.job,"expected"))")
        r = try run("echo $$ > first; \(start); exec sleep 30",second:"echo $$ > self; sleep 0.3; \(start); \(finish)")
        precondition(r.calls == [all,fallback] && r.error == nil && text(r.job,"agent").hasPrefix(text(r.job,"self") + " ") && text(r.job,"first") != text(r.job,"self"),"\(r) \(text(r.job,"agent"))")
        // 읽기 전용 작업은 실행 중에 읽던 사본이 지워지면 에이전트까지 끝낸다. 파일을 고치는 작업은 폴더가 없어져도 이 이유로 멈추지 않는다.
        for (writes,sleep,expected) in [(nil,5,"작업을 취소했습니다."),(false,5,"작업을 취소했습니다."),(true,1,nil)] as [(Bool?,Int,String?)] {
            var job = try make(rules:nil); defer { try? fm.removeItem(at:job.directory) }
            let place = source.appendingPathComponent(UUID().uuidString), script = job.file("claude"), since = Date(); job.root = place.path; job.writes = writes
            try fm.createDirectory(at:place,withIntermediateDirectories:false); try Data("#!/bin/sh\n\(start); \(finish); (sleep 0.3; rmdir '\(place.path)') & exec sleep \(sleep)\n".utf8).write(to:script); try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:script.path)
            var error:String?; do { try job.execute(job.tools,limit:1200) { _ in AgentCommand(executable:script.path,arguments:[],environment:["PATH":"/usr/bin:/bin"]) } } catch let e { error = e.localizedDescription }
            let spent = Date().timeIntervalSince(since), agent = text(job,"agent").split(separator:" "), alive = Command.born(Int32(agent[0])!).map(String.init) == String(agent[1])
            precondition(error == expected && !alive && !exists(place) && exists(job.file("result.txt")) == (writes == true) && (writes == true || spent < 5),"사본이 지워진 작업 \(String(describing:writes)): \(error ?? "정상 종료") \(alive) \(spent)")
        }
        func sleeper(_ body:String = "") throws -> (process:Process,pid:Int32,born:UInt64) {
            let p = Process(), ready = source.appendingPathComponent(UUID().uuidString); p.executableURL = URL(fileURLWithPath:"/bin/sh"); p.arguments = ["-c",body + "touch '\(ready.path)'; exec sleep 30"]; try p.run()
            for _ in 0..<3000 where !exists(ready) { Thread.sleep(forTimeInterval:0.01) }
            return (p,p.processIdentifier,Command.born(p.processIdentifier)!)
        }
        func recorded(_ text:String?) throws -> AnalysisJob { let job = try make(); if let text { try Data(text.utf8).write(to:job.file("agent")) }; return job }
        for (body,expected) in [("",SIGTERM),("trap '' TERM; ",SIGKILL)] {
            let (p,pid,born) = try sleeper(body); try endAgent(in:recorded("\(pid) \(born)").directory,tries:10); let alive = Command.born(pid) != nil; p.waitUntilExit()
            precondition(!alive && p.terminationReason == .uncaughtSignal && p.terminationStatus == expected,"\(expected): \(alive) \(p.terminationStatus)")
        }
        // 번호를 다시 쓴 프로세스와 읽을 수 없는 기록에는 신호를 보내지 않는다.
        let (other,pid,born) = try sleeper(); defer { other.terminate(); other.waitUntilExit() }
        for text in [nil,"","x","\(pid)","\(pid) ","\(pid) x","\(pid) \(born + 1)","\(pid) \(born - 1)","\(pid) \(born) 1","-\(pid) \(born)","0 \(born)","1 \(born)","-1 \(born)","99999999999 \(born)"] as [String?] {
            try endAgent(in:recorded(text).directory,tries:1); Thread.sleep(forTimeInterval:0.05); precondition(other.isRunning && Command.born(pid) == born,"다른 프로세스를 끝냄: \(text ?? "기록 없음")")
        }
        // 정리할 때도 에이전트를 끝낸 뒤에 폴더를 지우고, 끝날 때까지 기다리지 않는다.
        let (stray,number,time) = try sleeper("trap '' TERM; "), alone = try recorded("\(number) \(time)"), reused = try recorded("\(pid) \(born - 1)"); for job in [alone,reused] { job.cancel() }
        let began = Date(); clean(keeping:[]); let spent = Date().timeIntervalSince(began); precondition(spent < 2 && exists(alone.directory) && !exists(reused.directory),"\(spent)")
        stray.waitUntilExit(); for _ in 0..<500 where exists(alone.directory) { Thread.sleep(forTimeInterval:0.01) }
        precondition(stray.terminationStatus == SIGKILL && !exists(alone.directory) && other.isRunning && Command.born(pid) == born,"\(stray.terminationStatus)")
        // 취소를 남기지 않은 작업은 워커가 스스로 끝낼 시간을 준 뒤에 에이전트를 끝내고, 폴더는 다음에 지운다.
        let (orphan,code,birth) = try sleeper(), fresh = try recorded("\(code) \(birth)"), since = Date(); clean(keeping:[],wait:2)
        let quick = Date().timeIntervalSince(since); Thread.sleep(forTimeInterval:1); let alive = orphan.isRunning, noted = exists(fresh.file("cancel"))
        for _ in 0..<1000 where orphan.isRunning { Thread.sleep(forTimeInterval:0.01) }
        precondition(quick < 1 && alive && noted && !orphan.isRunning && orphan.terminationStatus == SIGTERM && exists(fresh.directory) && other.isRunning,"\(quick) \(alive) \(noted) \(orphan.isRunning)")
    }
}
#endif

#if PANE_CHECK
@main enum PaneCheck {
    static func main() async throws {
        if CommandLine.arguments.count == 3 { AnalysisJob.worker(CommandLine.arguments[2]); return }
        let panes = AgentPanes.shared
        func job(_ model:String) -> AnalysisJob { AnalysisJob(agent:Analyst(account:UUID(),cli:"Claude Code",model:model,effort:"High",server:"",api:false)) }
        try await panes.prepare(); try await panes.prepare()
        do {
            let slow = job("slow"), fast = job("fast")
            async let first = panes.run(slow,prompt:"slow") { _ in }
            try await Task.sleep(for:.seconds(1))
            let count = try await panes.tmux(["list-panes","-t","Orch:Agents","-F","#{pane_id}"])
            precondition(count.split(separator:"\n").count == 2)
            let result = try await panes.run(fast,prompt:"원문 $HOME ' `echo bad`\n분석") { _ in }
            precondition(result == "원문 $HOME ' `echo bad`\n분석")
            precondition(AnalysisJob.restore(slow.id)?.agent == slow.agent)
            for (cli,raw) in [("Claude Code",#"{"result":"ok","usage":{"input_tokens":12,"output_tokens":8},"total_cost_usd":0.04}"#),("Codex",#"{"type":"turn.completed","usage":{"input_tokens":12,"output_tokens":8}}"#),("Gemini",#"{"response":"ok","stats":{"models":{"test":{"tokens":{"prompt":12,"candidates":8}}}}}"#)] {
                let saved = AnalysisJob(agent:Analyst(account:UUID(),cli:cli,model:"test",effort:"High",server:"",api:false),stage:5)
                try FileManager.default.createDirectory(at:saved.directory,withIntermediateDirectories:false)
                defer { try? FileManager.default.removeItem(at:saved.directory) }
                try JSONEncoder().encode(saved).write(to:saved.file("job"))
                try saved.unpack(raw)
                precondition(saved.usage?.input == 12 && saved.usage?.output == 8 && saved.usage?.stage == 5)
                if cli == "Claude Code" { precondition(saved.usage?.cost == 0.04) }
                try Data("%99999".utf8).write(to:saved.file("pane"))
                try Data("ok".utf8).write(to:saved.file("result.txt"))
                try Data().write(to:saved.file("done"))
                let restored = try await panes.run(AnalysisJob.restore(saved.id)!,prompt:"",resuming:true) { _ in }
                precondition(restored == "ok")
            }
            print("Saved pane recovery and three CLI usage formats passed")
            slow.cancel()
            do { _ = try await first; fatalError("cancel") } catch { precondition(error.localizedDescription.contains("취소")) }
            try await Task.sleep(for:.milliseconds(400))
            let windows = try await panes.tmux(["list-windows","-t","Orch","-F","#{window_panes}"])
            precondition(windows == "1" && !FileManager.default.fileExists(atPath:slow.directory.path))
            print("tmux: one window, concurrent jobs, literal input, cancellation and cleanup passed")
        } catch { _ = try? await panes.tmux(["kill-session","-t","Orch"]); throw error }
        try await panes.tmux(["kill-session","-t","Orch"])
    }
}
#endif
