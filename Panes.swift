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
    /// 1단계에 전달한 상대 태스크의 명세. 설계를 받아들이면 태스크에 기록한다. 앱을 다시 실행해 이어받아도 실제로 전달한 명세가 남도록 작업과 함께 저장한다.
    var apis:[UUID:Spec]?
    /// 소스 폴더 없이 실행하는 Claude Code 작업에 할 일 목록 도구만 허용하는지.
    var todo:Bool?
    /// 소스 폴더의 사본이 여러 개일 때 에이전트에게 알려 준 폴더 이름. 첫 항목이 스토리의 폴더이다.
    var folders:[String]?
    /// 태스크를 나눈 결과의 형식이 틀려서 자동으로 다시 실행한 작업인지. 앱을 다시 실행해 이어받아도 한 번만 다시 실행하도록 작업과 함께 저장한다.
    var retried:Bool?
    var tools:String {
        guard agent.cli == "Claude Code" else { return "" }
        guard root != nil else { return todo == true ? "TaskCreate,TaskUpdate" : "" }
    }
    /// 차례가 왔을 때 지금 선택한 에이전트로 다시 만든 작업. 기다리는 동안 설정이 바뀌었으면 예전 에이전트로는 실행할 수 없다. 시작 시각도 지금으로 바뀐다.
    func file(_ name:String) -> URL { directory.appendingPathComponent(name) }
    func cancel() { try? Data().write(to:file("cancel")) }
    static let minutesKey = "orch.env.agentMinutes"
    static func object(_ text:String) -> [String:Any]? { (try? JSONSerialization.jsonObject(with:Data(text.utf8))) as? [String:Any] }
    static func final(_ raw:String) -> [String:Any]? {
        if let whole = object(raw), whole["type"] as? String ?? "result" == "result" { return whole }
        return raw.split(separator:"\n").reversed().lazy.compactMap { object(String($0)) }.first { $0["type"] as? String == "result" }
    }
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
        defer { try? output.close() }
        if let size = try? output.seekToEnd(), size < offset { reader = EventReader(cli:agent.cli); offset = 0 }
        if (try? output.seek(toOffset:offset)) != nil, let data = try? output.readToEnd() { reader.read(data); offset += UInt64(data.count) }
    }
}

/// 에이전트의 stdout을 이어서 읽어 화면에 쌓을 항목으로 바꾼다. 마지막 줄이 중간에서 잘려 있으면 보관했다가 다음에 이어 붙인다.
struct EventReader {
    typealias Event = AnalysisJob.Event
    let cli:String
    private var rest = Data(), out:[Event] = [], current:Int?, calls:[String:Int] = [:], cwd = "", pending:(name:String,input:String)?
    private var asks:[String:[String:Any]] = [:], tasks:[(id:String,subject:String,status:String)] = [], board:Int?
    init(cli:String) { self.cli = cli }
    mutating func read(_ data:Data) {
        rest += data
        guard let end = rest.lastIndex(of:10) else { return }
        for line in rest[..<end].split(separator:10) { if let o = (try? JSONSerialization.jsonObject(with:line)) as? [String:Any] { add(o) } }
        rest = Data(rest[(end+1)...])
    }
    private func relative(_ path:String) -> String { !cwd.isEmpty && path.hasPrefix(cwd + "/") ? String(path.dropFirst(cwd.count + 1)) : path }
    private func clip(_ text:String,lines:Int = .max) -> String {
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
                    default: nil
                    }
                    if let item { calls[c["id"] as? String ?? ""] = out.count; out.append(item) }
                    else if kind == "할 일" { asks[c["id"] as? String ?? ""] = input }
                } else if o["type"] as? String == "user", c["type"] as? String == "tool_result", let n = calls[c["tool_use_id"] as? String ?? ""] {
                    let text = c["content"] as? String ?? ((c["content"] as? [[String:Any]])?.compactMap { $0["text"] as? String }.joined(separator:"\n") ?? "")
                    out[n].live = false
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
        let pane: String
        if resuming {
        } else {
        try JSONEncoder().encode(originals).write(to:job.file("originals"))
        try Data(prompt.utf8).write(to:job.file("prompt"))
        try Task.checkCancellation()
        guard let exe = Bundle.main.executableURL else { throw PaneError("Orch 실행 파일을 찾지 못했습니다.") }
        pane = try tmux(["split-window","-d","-P","-F","#{pane_id}","-t",target,"-c",job.directory.path,exe.path,"--orch-worker",job.id.uuidString])
        _ = try? tmux(["select-layout","-t",target,"tiled"])
        }
        #if PANE_CHECK
        defer { try? fm.removeItem(at:job.directory) }
        #endif
        while !fm.fileExists(atPath:job.file("done").path) {
            if Task.isCancelled { job.cancel() }
            if ticks % 4 == 0 {
                let display = try? tmux(["capture-pane","-p","-t",pane])
                if display == nil {
                    if fm.fileExists(atPath:job.file("done").path) { break }
                    await stop(); throw PaneError("작업 패널이 예기치 않게 닫혔습니다. 다시 시작해 주세요.")
                }
                if let display, !display.isEmpty, display != previous { previous = display; await report(display) }
            }
            ticks += 1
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
        guard let id = UUID(uuidString:token) else { return }
        guard let data = try? Data(contentsOf:directory.appendingPathComponent("job")),
              let job = try? JSONDecoder().decode(AnalysisJob.self,from:data), job.id == id, job.owner > 1 else { return }
        var message = ""
        do { try job.execute() } catch { message = error.localizedDescription }
        try? Data(message.utf8).write(to:job.file("done"),options:.atomic)
    }
    func execute() throws {
        #if PANE_CHECK
        #else
        #endif
        let task = Process()
        task.executableURL = URL(fileURLWithPath:command.executable); task.arguments = command.arguments
        task.environment = command.environment; task.currentDirectoryURL = tools.isEmpty ? directory : root.map { URL(fileURLWithPath:$0) } ?? directory
        task.standardInput = try FileHandle(forReadingFrom:file("prompt"))
        #if PANE_CHECK
        let output = file("result.txt")
        #else
        let output = file("stdout")
        #endif
        task.standardError = try FileHandle(forWritingTo:file("stderr"))
        guard !stopped() else { throw CancellationError() }
        try task.run()
        log("작업 내용을 전달했습니다. 응답을 기다리고 있습니다.")
        while task.isRunning {
            if stopped() || tick >= limit {
                throw PaneError(tick >= limit ? "\(limit / 240)분 안에 응답을 받지 못했습니다." : "작업을 취소했습니다.")
            }
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            // Claude Code는 실패 사유를 stderr가 아니라 stdout JSON의 result에 남긴다.
            let error = ((try? String(contentsOf:file("stderr"),encoding:.utf8)) ?? "").lowercased() + detail.lowercased()
            if error.contains("401") || error.contains("403") || error.contains("login") { throw PaneError("에이전트의 로그인 상태와 모델 접근 권한을 확인해 주세요.") }
            if error.contains("429") { throw PaneError("요청 한도나 사용 예산을 확인해 주세요.") }
            throw PaneError("\(agent.cli) 실행에 실패했습니다. 모델과 추론 강도, 서버 설정을 확인해 주세요. (종료 코드 \(task.terminationStatus))" + (detail.isEmpty ? "" : " " + detail))
        }
        #if !PANE_CHECK
        #endif
    }
}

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
