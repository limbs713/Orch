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
    func file(_ name:String) -> URL { directory.appendingPathComponent(name) }
    func cancel() { try? Data().write(to:file("cancel")) }
    static let minutesKey = "orch.env.agentMinutes"
    static func object(_ text:String) -> [String:Any]? { (try? JSONSerialization.jsonObject(with:Data(text.utf8))) as? [String:Any] }
    static func final(_ raw:String) -> [String:Any]? {
        if let whole = object(raw), whole["type"] as? String ?? "result" == "result" { return whole }
        return raw.split(separator:"\n").reversed().lazy.compactMap { object(String($0)) }.first { $0["type"] as? String == "result" }
    }
        }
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
