import Foundation

struct AgentCommand {
    let executable: String
    let arguments: [String]
    let environment: [String:String]

    /// CLI 실행 파일을 찾는 경로. 앞에 있는 것이 우선한다.
    static func searchPaths() -> [String] {
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser.path
        let nvm = home + "/.nvm/versions/node"
        let versions = (try? fm.contentsOfDirectory(atPath:nvm)) ?? []
        var paths = [home + "/.local/bin"]
        paths += versions.filter { $0.hasPrefix("v") }.sorted { $0.localizedStandardCompare($1) == .orderedDescending }.map { nvm + "/" + $0 + "/bin" }
        paths += ["/opt/homebrew/bin", "/usr/local/bin"]
        paths += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator:":").filter { $0.hasPrefix("/") }.map(String.init)
        return paths
    }

    /// --restricted는 2.1.248에 추가되었고 그보다 낮은 버전은 알 수 없는 옵션 오류로 끝나므로 --bare를 유지한다(공식 문서 errors, env-vars).
    /// 앱이 켜져 있는 동안 Claude Code가 업데이트될 수 있으므로 결과를 저장하지 않는다. 최대 5초 동안 호출한 스레드를 막는다.
        let fm = FileManager.default, paths = searchPaths()
        guard let path = executable ?? paths.map({ $0 + "/claude" }).first(where:{ fm.isExecutableFile(atPath:$0) }) else { return false }
        // 파이프는 자식 프로세스가 남아 있으면 읽기가 끝나지 않을 수 있어 파일로 받는다.
        let output = fm.temporaryDirectory.appendingPathComponent("orch-version-\(UUID().uuidString)")
        defer { try? fm.removeItem(at:output) }
        guard fm.createFile(atPath:output.path,contents:nil), let handle = try? FileHandle(forWritingTo:output) else { return false }
        let process = Process(), done = DispatchSemaphore(value:0)
        process.executableURL = URL(fileURLWithPath:path); process.arguments = ["--version"]
        // npm으로 설치한 claude는 PATH에서 node를 찾는다.
        process.environment = ["PATH":([URL(fileURLWithPath:path).deletingLastPathComponent().path] + paths + ["/usr/bin","/bin"]).joined(separator:":"),
                               "HOME":fm.homeDirectoryForCurrentUser.path]
        process.standardInput = FileHandle.nullDevice; process.standardOutput = handle; process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in done.signal() }
        guard (try? process.run()) != nil else { return false }
        guard done.wait(timeout:.now() + 5) == .success else { kill(process.processIdentifier,SIGKILL); return false }
        guard process.terminationStatus == 0, let text = try? String(contentsOf:output,encoding:.utf8),
              text.range(of:#"^\d+\.\d+\.\d+ \(Claude Code\)\s*$"#,options:.regularExpression) != nil else { return false }
    }

        func failure(_ text: String) -> NSError {
            NSError(domain: "Orch.AgentCommand", code: 1, userInfo: [NSLocalizedDescriptionKey:text])
        }
        try AgentAPI.validate(server: server)
        let level = effort.lowercased()
        guard !model.isEmpty, !model.hasPrefix("-"), model.utf8.allSatisfy({ (33...126).contains($0) }),
              ["minimal","low","medium","high","xhigh","max"].contains(level) else {
            throw failure("단계별 설정에서 모델과 추론 강도를 선택해 주세요.")
        }
        if let key {
            guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw failure("API 키를 확인해 주세요.") }
        } else if cli != "Claude Code" || !server.isEmpty { throw failure("API 키가 필요합니다.") }

        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser.path, paths = searchPaths()
        let name = ["Claude Code":"claude", "Codex":"codex", "Gemini":"gemini"][cli]
        guard let name, let bin = paths.first(where: { fm.isExecutableFile(atPath:$0 + "/" + name) }) else {
            throw failure("\(cli)를 찾지 못했습니다. 설치 상태를 확인해 주세요.")
        }
        var env = ["PATH":([bin] + paths + ["/usr/bin","/bin"]).joined(separator:":"),
                   "HOME":directory.path, "USER":NSUserName(), "TMPDIR":directory.path, "LANG":"en_US.UTF-8", "NO_COLOR":"1"]
        var base = URL(string:server)
        if base?.lastPathComponent == "models" { base?.deleteLastPathComponent() }
        if let part = base?.lastPathComponent, ["v1","v1beta"].contains(part) { base?.deleteLastPathComponent() }
        let endpoint = base?.absoluteString.trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        let args: [String]
        switch cli {
        case "Claude Code":
            guard level != "minimal" else { throw failure("Claude Code에서는 추론 강도를 Low 이상으로 선택해 주세요.") }
            if let key {
                env["ANTHROPIC_API_KEY"] = key
                env["ANTHROPIC_BASE_URL"] = endpoint
            } else { env["HOME"] = home }
            env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
            // 추론 요약은 구독 계정에만 요청한다. API 키 계정의 서버가 이 요청을 거부하면 모든 단계가 실패할 수 있다.
            // --bare는 --tools 중 Bash·Edit·Read만 남기므로, 지원하는 버전에서는 --restricted를 쓴다.
            // --restricted는 --bare에 없던 beta 헤더와 defer_loading 필드를 요청에 추가하는데, API 키 계정의 호환 서버가 모르는 값을 거부하면 모든 단계가 실패할 수 있다.
            // 끄는 변수는 추론 과정 요청도 빼므로 공식 서버에는 넣지 않고, 호환 서버는 안정성을 우선해 넣는다.
            // Claude Code가 모르는 모델 이름에서는 role:"system" 메시지도 추가되는데 이 변수로 끌 수 없고, 서버가 400으로 거부하면 Claude Code가 빼고 다시 보낸다.
            let official = server.isEmpty || base?.host?.lowercased() == "api.anthropic.com"
            if restricted && !official { env["CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS"] = "1" }
            let start:[String] = account + ["--setting-sources", "", "--tools", tools]
                + ["--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence",
                   "--model", model, "--effort", level, "--output-format", "stream-json", "--verbose", "--include-partial-messages"]
        case "Codex":
            guard level != "max" else { throw failure("Codex에서는 추론 강도를 XHigh 이하로 선택해 주세요.") }
            env["CODEX_HOME"] = directory.path
            env["ORCH_API_KEY"] = key
            let url = (endpoint ?? "https://api.openai.com") + "/v1"
            let disabled = ["goals", "shell_tool", "unified_exec", "view_image", "image_generation", "multi_agent", "apps", "plugins", "hooks", "browser_use", "code_mode_host"]
            var options = ["exec", "--json", "--ephemeral", "--ignore-user-config", "--skip-git-repo-check", "-s", "read-only",
                           "-c", "approval_policy=\"never\"", "-c", "web_search=\"disabled\"", "-c", "project_doc_max_bytes=0",
                           "-c", "model_provider=\"orch\"", "-c", "model_providers.orch.name=\"Orch\"",
                           "-c", "model_providers.orch.base_url=\"\(url)\"", "-c", "model_providers.orch.env_key=\"ORCH_API_KEY\"",
                           "-c", "model_providers.orch.wire_api=\"responses\"", "-c", "model_reasoning_effort=\"\(level)\""]
            for feature in disabled { options += ["-c", "features.\(feature)=false"] }
            args = options + ["-m", model, "-o", directory.appendingPathComponent("result.txt").path, "-"]
        default:
            guard !["xhigh","max"].contains(level) else { throw failure("Gemini에서는 추론 강도를 High 이하로 선택해 주세요.") }
            env["GEMINI_CLI_HOME"] = directory.path
            env["GEMINI_API_KEY"] = key
            env["GOOGLE_GEMINI_BASE_URL"] = endpoint
            if endpoint != nil { env["GEMINI_API_KEY_AUTH_MECHANISM"] = "bearer" }
            let config = directory.appendingPathComponent(".gemini")
            try fm.createDirectory(at:config, withIntermediateDirectories:true)
            let thinking = ["thinkingLevel":level.uppercased()]
            let override: [String:Any] = ["match":["model":model], "modelConfig":["generateContentConfig":["thinkingConfig":thinking]]]
            let settings: [String:Any] = ["tools":["core":[String]()], "modelConfigs":["customOverrides":[override]],
                                          "privacy":["usageStatisticsEnabled":false], "general":["enableAutoUpdate":false]]
            try JSONSerialization.data(withJSONObject:settings).write(to:config.appendingPathComponent("settings.json"))
            let policy = config.appendingPathComponent("no-tools.toml")
            try "[[rule]]\ntoolName = \"*\"\ndecision = \"deny\"\npriority = 999\n".write(to:policy, atomically:true, encoding:.utf8)
            args = ["-p", "표준 입력에서 요청한 JSON 결과만 출력하세요.", "--policy", policy.path, "-m", model, "--output-format", "json"]
        }
        return Self(executable:bin + "/" + name, arguments:args, environment:env)
    }
}

#if AGENT_COMMAND_CHECK
@main enum CommandCheck {
    static func main() throws {
        let args = CommandLine.arguments
        if args.count == 3 && args[1] == "--orch-hook" { exit(Command.hook(args[2])) }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir, withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:dir) }
        let key = "orch-test-key"
        func supports(_ body:String) throws -> Bool {
            let fake = dir.appendingPathComponent("claude-" + UUID().uuidString)
            try Data(("#!/bin/sh\n" + body + "\n").utf8).write(to:fake)
            try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:fake.path)
            return AgentCommand.supportsRestricted(fake.path)
        }
        for (version,expected) in [("2.1.247",false),("2.1.248",true),("2.1.99",false),("2.10.0",true)] {
            let result = try supports("echo '\(version) (Claude Code)'")
            precondition(result == expected,version)
        }
        let other = try supports("echo 'claude version 2.1.356'"), failed = try supports("echo '2.1.356 (Claude Code)'; exit 1"), slow = try supports("exec /bin/sleep 30")
        precondition(!other && !failed && !slow && !AgentCommand.supportsRestricted(dir.appendingPathComponent("missing").path))
        // 키가 있는 명령의 옵션은 이 Mac에 설치된 Claude Code 버전을 따른다.
        let restricted = AgentCommand.supportsRestricted(), option = restricted ? "--restricted" : "--bare", betas = "CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS"
        print("installed claude: \(option)")
        for (cli,model) in [("Claude Code","gw/opus-5.5"),("Codex","gw/sample-model-large"),("Gemini","gemini-3-flash-preview")] {
            let server = "http://127.0.0.1:8888/v1/models"
            let command = try AgentCommand.make(cli:cli,model:model,effort:"High",server:server,key:key,directory:dir)
            precondition(!command.arguments.joined().contains(key) && command.environment.values.contains(key))
            precondition(command.arguments.contains(model) && command.environment["HOME"] == dir.path)
            precondition((try? AgentCommand.make(cli:cli,model:model,effort:"High",server:server,key:nil,directory:dir)) == nil)
            switch cli {
            case "Claude Code": precondition(command.environment["ANTHROPIC_BASE_URL"] == "http://127.0.0.1:8888" && command.arguments.contains(option),"keyed option")
            case "Codex": precondition(command.arguments.contains("model_providers.orch.base_url=\"http://127.0.0.1:8888/v1\""))
            default: precondition(command.environment["GOOGLE_GEMINI_BASE_URL"] == "http://127.0.0.1:8888" && command.arguments.contains("--policy"))
            }
        }
        let subscription = try AgentCommand.make(cli:"Claude Code",model:"opus",effort:"High",server:"",key:nil,directory:dir)
        precondition(subscription.arguments.contains("--safe-mode") && subscription.environment["ANTHROPIC_API_KEY"] == nil)
        func tools(_ c:AgentCommand) -> String? { c.arguments.firstIndex(of:"--tools").map { c.arguments[$0+1] } }
        let keyed = try AgentCommand.make(cli:"Claude Code",model:"opus",effort:"High",server:"",key:key,directory:dir)
        guard let at = subscription.arguments.firstIndex(of:"--settings"), let settings = AnalysisJob.object(subscription.arguments[at+1]) else { preconditionFailure("settings") }
        precondition(settings.count == 1 && settings["showThinkingSummaries"] as? Bool == true)
        precondition(keyed.arguments.contains(option) && !keyed.arguments.contains(where:{ $0 == "--settings" || $0.contains("showThinkingSummaries") }))
        precondition(tools(subscription) == "" && !subscription.arguments.contains("--permission-mode"))
        let reading = try AgentCommand.make(cli:"Claude Code",model:"opus",effort:"High",server:"",key:nil,directory:dir,tools:"Read,Grep,Glob,TaskCreate,TaskUpdate")
        precondition(tools(reading) == "Read,Grep,Glob,TaskCreate,TaskUpdate" && !reading.arguments.contains("--permission-mode"))
        let writing = try AgentCommand.make(cli:"Claude Code",model:"opus",effort:"High",server:"",key:nil,directory:dir,tools:"Read,Grep,Glob,Edit,Write,TaskCreate,TaskUpdate")
        precondition(tools(writing) == "Read,Grep,Glob,Edit,Write,TaskCreate,TaskUpdate" && writing.arguments.joined(separator:" ").contains("--permission-mode acceptEdits"))
        precondition(!writing.arguments.contains(where:{ ["--add-dir","--dangerously-skip-permissions","bypassPermissions"].contains($0) || $0.contains("Bash") }))
        for command in [reading,writing] {
            guard let at = command.arguments.firstIndex(of:"--disallowedTools") else { preconditionFailure("deny rules") }
            let rules = Array(command.arguments[(at+1)...].prefix { !$0.hasPrefix("--") })
        }
        precondition(!subscription.arguments.contains("--disallowedTools"))
        precondition([subscription,reading,writing].allSatisfy { $0.environment[betas] == nil })
        for names in ["Read,Grep,Glob,TaskCreate,TaskUpdate","Read,Grep,Glob,Edit,Write,TaskCreate,TaskUpdate"] {
            let command = try AgentCommand.make(cli:"Claude Code",model:"opus",effort:"High",server:"",key:key,directory:dir,tools:names)
            precondition(command.arguments.contains(option) && command.arguments.contains("--bare") != restricted)
            precondition(command.environment[betas] == nil)
            precondition(tools(command) == names && command.arguments.contains("--disallowedTools") && !command.arguments.contains(where:{ $0.contains("Bash") }))
            precondition(command.arguments.contains("--permission-mode") == names.contains("Edit") && command.arguments.joined(separator:" ").contains("--permission-mode acceptEdits") == names.contains("Edit"))
            precondition(!command.arguments.joined().contains(key) && command.environment["HOME"] == dir.path)
        }
        for (server,official) in [("",true),("https://api.anthropic.com",true),("https://API.anthropic.com/v1/models",true),
                                  ("http://127.0.0.1:8888/v1/models",false),("https://api.anthropic.com.example.com",false),("https://my-api.anthropic.com",false)] {
            let command = try AgentCommand.make(cli:"Claude Code",model:"opus",effort:"High",server:server,key:key,directory:dir)
            precondition(command.environment[betas] == (restricted && !official ? "1" : nil),server)
        }
        for (cli,model) in [("Codex","gpt"),("Gemini","gemini")] {
            let plain = try AgentCommand.make(cli:cli,model:model,effort:"High",server:"",key:key,directory:dir)
            let asked = try AgentCommand.make(cli:cli,model:model,effort:"High",server:"",key:key,directory:dir,tools:"Read,Grep,Glob,Edit,Write,TaskCreate,TaskUpdate")
            precondition(plain.arguments == asked.arguments && !asked.arguments.contains(where:{ $0.contains("Edit") || $0 == "--permission-mode" }))
        }
        try Command.check()
        print("Agent command checks passed")
    }
}
#endif
