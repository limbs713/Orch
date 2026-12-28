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
    static func supportsRestricted(_ executable:String? = nil,since version:String = "2.1.248") -> Bool {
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
        return String(text.prefix { $0 != " " }).compare(version,options:.numeric) != .orderedAscending
    }

    /// 명령 실행을 허용한 작업의 환경 변수를 넣고, 명령마다 Claude Code가 먼저 실행하는 파일을 작업 폴더에 만든 뒤 --settings의 값을 돌려준다.
    private static func commands(in directory:URL,root:String?,denied:[String],baseURL:String,subscription:Bool,env:inout [String:String]) throws -> String {
        guard let root, let git = Worktree.repository(root), let exe = Bundle.main.executableURL else { throw PaneError("명령을 실행할 작업 공간을 확인할 수 없습니다.") }
        let fm = FileManager.default, attributes = directory.appendingPathComponent("attributes"), shell = directory.appendingPathComponent("shell")
        env["HOME"] = fm.homeDirectoryForCurrentUser.path
        if !subscription {
            let config = directory.appendingPathComponent("config")
            try fm.createDirectory(at:config,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            env["CLAUDE_CONFIG_DIR"] = config.path; env["CLAUDE_CODE_SUBPROCESS_ENV_SCRUB"] = "1"   // API 키가 명령에 전달되지 않게 한다.
        }
        env.merge(["TMPDIR":fm.temporaryDirectory.path,   // 작업 폴더로 두면 임시 폴더를 비우는 빌드가 요청과 답 파일을 지울 수 있다.
                   "SHELL":"/bin/zsh","CLAUDE_ENV_FILE":shell.path,"CLAUDE_BASH_MAINTAIN_PROJECT_WORKING_DIR":"1","CLAUDE_CODE_DISABLE_CLAUDE_MDS":"1","CLAUDE_CODE_DISABLE_AUTO_MEMORY":"1",
                   "CLAUDE_CODE_MAX_TOOL_USE_CONCURRENCY":"1","CLAUDE_CODE_DISABLE_BACKGROUND_TASKS":"1","BASH_DEFAULT_TIMEOUT_MS":"900000","BASH_MAX_TIMEOUT_MS":"900000"]) { $1 }

        // CLAUDE_CODE_SUBPROCESS_ENV_SCRUB이 GIT_CONFIG_*를 지우므로 명령에 필요한 값은 프로세스의 환경이 아니라 이 파일에 넣는다.
        // `gp`가 `git push`의 별칭이면 판정할 수 없으므로 사용자의 별칭과 함수를 지운다. push는 주소를 잘못된 값으로 바꿔 막는다.
        let values = [("PATH",Automation.path(URL(fileURLWithPath:root))),("CI","1"),("NO_COLOR","1"),("GIT_CONFIG_GLOBAL","/dev/null"),("GIT_OPTIONAL_LOCKS","0"),("GIT_CONFIG_COUNT","3"),
                      ("GIT_CONFIG_KEY_0","core.excludesFile"),("GIT_CONFIG_VALUE_0","/dev/null"),("GIT_CONFIG_KEY_1","core.attributesFile"),("GIT_CONFIG_VALUE_1",attributes.path),
                      ("GIT_CONFIG_KEY_2","url.orch-blocked://.pushInsteadOf"),("GIT_CONFIG_VALUE_2",""),("ORCH_BASE_URL",baseURL)]
        func quoted(_ text:String) -> String { "'" + text.replacingOccurrences(of:"'",with:#"'\''"#,options:.literal) + "'" }
        try Data((#"""
            unalias -a 2>/dev/null
            if [ -n "$ZSH_VERSION" ]; then unfunction -m '*' 2>/dev/null; else for f in $(compgen -A function); do unset -f "$f"; done; fi

            """# + values.map { "export \($0)=\(quoted($1))\n" }.joined()
            // git은 attributes를 읽지 못해도 경고만 하고 내용을 출력하므로, 읽을 수 없으면 명령을 실행하지 않는다.
            + "[ -r \(quoted(attributes.path)) ] || { echo '민감한 파일의 내용을 숨기는 설정을 읽을 수 없어 명령을 실행하지 않았습니다.' >&2; exit 1; }\n").utf8).write(to:shell)
        // 커밋된 민감한 파일의 내용이 `git log -p`와 `git show`로 출력되지 않게 한다.
        // 뒤의 줄이 우선하므로, 단어가 있는 이름을 모두 숨긴 뒤 소스만 풀고, 항상 막는 이름을 다시 숨긴다. 지금은 없는 파일의 기록에도 적용된다.
        func hide(_ names:[String]) -> String { names.map { "\($0) -diff\n**/\($0)/** -diff\n" }.joined() }
        try Data((hide(Worktree.words.map { "*\($0)*" }) + Worktree.sources.map { "*.\($0) !diff\n" }.joined() + hide(Worktree.guarded.map { "*\($0)*" } + Worktree.endings.flatMap { ["*\($0)","*\($0).*"] })).utf8).write(to:attributes)

        func hook(_ matcher:String? = nil) -> [[String:Any]] {
            let run:[String:Any] = ["type":"command","command":exe.path,"args":["--orch-hook",directory.path],"timeout":604_800,"onFailure":"block"]
            return [["hooks":[run]].merging(matcher.map { ["matcher":$0] } ?? [:]) { $1 }]
        }
        var settings:[String:Any] = [
            "hooks":["SessionStart":hook(),"PreToolUse":hook("Bash|Edit|Write|Read|Grep"),"PermissionRequest":hook(),"PostToolUse":hook("Bash|Edit|Write"),"PostToolUseFailure":hook("Bash|Edit|Write")],
            "permissions":["blockReadsOutsideWorkingDirectories":true,"deny":foreign(denied,root)] as [String:Any],
            // 등록한 명령까지 샌드박스 안에서 실행하는 동안에는 빌드가 작업 공간에 써야 하므로, 밖에서 실행할 때만 작업 공간의 쓰기를 막는다.
            "sandbox":["enabled":true,"failIfUnavailable":true,"autoAllowBashIfSandboxed":false,"allowUnsandboxedCommands":Command.trustedOutside,
                       // blockReadsOutsideWorkingDirectories는 샌드박스 안에서 홈 폴더 전체의 읽기를 막는다. git이 attributes를 읽어야 하므로 그 파일만 연다. 작업 폴더를 열면 rules와 답 파일까지 읽을 수 있다.
                       "filesystem":["allowRead":[attributes.path],"denyRead":denied.map { "\(root)/\($0)" },"denyWrite":[directory.path,git] + (Command.trustedOutside ? [root] : [])]] as [String:Any]]
        if subscription { settings["showThinkingSummaries"] = true }
        return try json(settings)
    }

    /// Process는 인자의 한글을 분해해서 전달하므로 경로가 달라지지 않게 ASCII로만 적는다.
    private static func json(_ value:[String:Any]) throws -> String {
        String(decoding:try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys,.withoutEscapingSlashes]),as:UTF8.self).utf16.map { $0 < 128 ? String(UnicodeScalar(UInt8($0))) : String(format:"\\u%04x",$0) }.joined()
    }
    static func rule(_ pattern:String) -> String { "Read(\(pattern.hasPrefix("**/") ? "" : "/")\(pattern))" }   // `/`로 시작하지 않으면 최상위의 이름이 모든 폴더에 적용된다.

    /// 인자로 전달할 수 없는 한글 경로의 규칙. --settings에서는 `/`의 기준이 작업 폴더가 아니므로 `//`로 시작하는 전체 경로를 적는다.
    private static func foreign(_ patterns:[String],_ root:String) -> [String] { patterns.filter { !$0.allSatisfy(\.isASCII) }.map { "Read(/\(root)/\($0))" } }

    static func make(cli: String, model: String, effort: String, server: String, key: String?, directory: URL, tools: String = "", root: String? = nil, baseURL: String? = nil) throws -> Self {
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
            let bash = tools.split(separator:",").contains("Bash")   // 사용자가 명령 실행을 허용한 작업. hook이 명령마다 판정한다.
            // 추론 요약은 구독 계정에만 요청한다. API 키 계정의 서버가 이 요청을 거부하면 모든 단계가 실패할 수 있다.
            // --bare는 --tools 중 Bash·Edit·Read만 남기므로, 지원하는 버전에서는 --restricted를 쓴다.
            // --restricted는 --bare에 없던 beta 헤더와 defer_loading 필드를 요청에 추가하는데, API 키 계정의 호환 서버가 모르는 값을 거부하면 모든 단계가 실패할 수 있다.
            // 끄는 변수는 추론 과정 요청도 빼므로 공식 서버에는 넣지 않고, 호환 서버는 안정성을 우선해 넣는다.
            // Claude Code가 모르는 모델 이름에서는 role:"system" 메시지도 추가되는데 이 변수로 끌 수 없고, 서버가 400으로 거부하면 Claude Code가 빼고 다시 보낸다.
            let restricted = key != nil && (bash || supportsRestricted(bin + "/" + name))
            let official = server.isEmpty || base?.host?.lowercased() == "api.anthropic.com"
            if restricted && !official { env["CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS"] = "1" }
            let hidden = Worktree.denials(tools.isEmpty ? nil : root,growing:tools.contains("Edit"))
            // 소스까지 모두 막았으면 이력에 남긴다(noteCommands).
            if hidden.wide { try Data().write(to:directory.appendingPathComponent("wide")) } else { try? fm.removeItem(at:directory.appendingPathComponent("wide")) }
            let foreign = foreign(hidden.patterns,root ?? ""), settings = (key == nil ? ["showThinkingSummaries":true] : [:] as [String:Any]).merging(foreign.isEmpty ? [:] : ["permissions":["deny":foreign]]) { $1 }
            let account:[String] = bash ? ["-p", "--restricted", "--settings", try commands(in:directory,root:root,denied:hidden.patterns,baseURL:baseURL ?? "",subscription:key == nil,env:&env)] : key == nil ? ["-p", "--safe-mode", "--settings", try json(settings)] : ["-p", restricted ? "--restricted" : "--bare"] + (foreign.isEmpty ? [] : ["--settings", try json(settings)])
            let start:[String] = account + ["--setting-sources", "", "--tools", tools]
            let mode:[String] = bash ? ["--permission-mode", "manual", "--allowedTools", "Edit(./**)"] : tools.contains("Edit") ? ["--permission-mode", "acceptEdits"] : []
            let denied:[String] = tools.isEmpty ? [] : ["--disallowedTools"] + hidden.patterns.filter { $0.allSatisfy(\.isASCII) }.map(rule)
            // 저장소의 .gitattributes가 core.attributesFile보다 우선하므로, 에이전트가 고치면 민감한 파일의 내용을 숨기는 설정이 풀린다.
            args = start + mode + denied + (bash ? ["Edit(**/.gitattributes)", "Bash(git push *)", "Bash(sudo *)"] : [])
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
            precondition(rules == reads && rules.contains("Read(**/*apikey*)") && rules.contains("Read(**/*.env*)") && rules.contains("Read(**/*id_rsa*)"))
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
        try same(dir,key:key,restricted:restricted)
        try commands(dir,key:key)
        try Command.check()
        print("Agent command checks passed")
    }
    static let editing = "Read,Grep,Glob,Edit,Write,TaskCreate,TaskUpdate", reads = Worktree.sensitive.flatMap { ["Read(**/*\($0)*)","Read(**/*\($0)*/**)"] }   // 작업 폴더를 넘기지 않으면 넓은 패턴을 쓴다.
    static let common = ["--strict-mcp-config","--disable-slash-commands","--no-session-persistence","--model","opus","--effort","high","--output-format","stream-json","--verbose","--include-partial-messages"]
    /// Bash가 없는 작업의 옵션과 환경은 명령 실행을 추가하기 전과 완전히 같다.
    static func same(_ dir:URL,key:String,restricted:Bool) throws {
        let fm = FileManager.default, before = try fm.contentsOfDirectory(atPath:dir.path).sorted()
        for secret in [nil,key] {
            for (tools,mode) in [("",[]),("TaskCreate,TaskUpdate",[]),("Read,Grep,Glob,TaskCreate,TaskUpdate",[]),(editing,["--permission-mode","acceptEdits"])] {
                func make() throws -> AgentCommand { try AgentCommand.make(cli:"Claude Code",model:"opus",effort:"High",server:"",key:secret,directory:dir,tools:tools) }
                var command = try make()
                for _ in 0..<3 where secret != nil && restricted && !command.arguments.contains("--restricted") { command = try make() }   // 부하가 높으면 버전 확인이 5초를 넘길 수 있다.
                let account = secret == nil ? ["-p","--safe-mode","--settings",#"{"showThinkingSummaries":true}"#] : ["-p",restricted ? "--restricted" : "--bare"]
                let expected:[String] = account + ["--setting-sources","","--tools",tools] + mode + (tools.isEmpty ? [] : ["--disallowedTools"] + reads)
                precondition(command.arguments == expected + common,"\(command.arguments)")
                var environment = ["HOME":secret == nil ? fm.homeDirectoryForCurrentUser.path : dir.path,"USER":NSUserName(),"TMPDIR":dir.path,"LANG":"en_US.UTF-8","NO_COLOR":"1","CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1",
                                   "PATH":([URL(fileURLWithPath:command.executable).deletingLastPathComponent().path] + AgentCommand.searchPaths() + ["/usr/bin","/bin"]).joined(separator:":")]
                environment["ANTHROPIC_API_KEY"] = secret
                precondition(command.environment == environment,"\(command.environment.keys.sorted())")
            }
        }
        let after = try fm.contentsOfDirectory(atPath:dir.path).sorted(); precondition(after == before)
    }
    /// 명령 실행을 허용한 작업의 옵션, 환경, 명령마다 먼저 실행하는 파일.
    static func commands(_ base:URL,key:String) throws {
        let fm = FileManager.default, dir = base.appendingPathComponent("job's 작업/orch-\(UUID())"), root = base.appendingPathComponent("it's a 작업 공간").path, tools = editing + ",Bash", address = "http://localhost:8080/it's $HOME `ls`"
        for url in [dir,URL(fileURLWithPath:root)] { try fm.createDirectory(at:url,withIntermediateDirectories:true) }
        func run(_ path:String,_ arguments:[String]) throws -> (code:Int32,text:String) {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath:path); p.arguments = arguments; p.currentDirectoryURL = URL(fileURLWithPath:root)
            p.environment = ["HOME":base.path,"PATH":"/usr/bin:/bin","GIT_CONFIG_NOSYSTEM":"1"]; p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = out
            try p.run()
            let text = String(decoding:out.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self); p.waitUntilExit()
            return (p.terminationStatus,text)
        }
        func git(_ arguments:String...) throws { let r = try run("/usr/bin/git",["-c","user.name=T","-c","user.email=t@example.com"] + arguments); precondition(r.code == 0,r.text) }
        func make(_ key:String?,_ root:String?,server:String = "",cli:String = "Claude Code") throws -> AgentCommand { try AgentCommand.make(cli:cli,model:"opus",effort:"High",server:server,key:key,directory:dir,tools:tools,root:root,baseURL:address) }
        precondition((try? make(nil,root)) == nil)   // 아직 Git 저장소가 아니다.
        try git("init","-q","-b","main")
        precondition((try? make(nil,nil)) == nil)
        for cli in ["Codex","Gemini"] {
            let command = try make(key,root,cli:cli), plain = try AgentCommand.make(cli:cli,model:"opus",effort:"High",server:"",key:key,directory:dir)
            precondition(command.arguments == plain.arguments && command.environment == plain.environment && !fm.fileExists(atPath:dir.appendingPathComponent("shell").path))
        }

        // 두 계정의 옵션과 환경
        let hook = ["type":"command","command":Bundle.main.executableURL!.path,"args":["--orch-hook",dir.path],"timeout":604800,"onFailure":"block"] as [String:Any]
        let repository = realpath(root + "/.git",nil).map { value in defer { free(value) }; return String(cString:value) }!
        // 이름이 막히는 파일이 상한을 넘으면 넓은 패턴으로 돌아가고, 앱이 이력에 남길 표시를 만든다.
        let odd = URL(fileURLWithPath:root).appendingPathComponent("token.odd"), many = URL(fileURLWithPath:root).appendingPathComponent("many"), mark = dir.appendingPathComponent("wide"); try Data("x".utf8).write(to:odd); try fm.createDirectory(at:many,withIntermediateDirectories:false)
        for n in 0...Worktree.denialLimit { try Data().write(to:many.appendingPathComponent("token\(n)")) }
        let broad = try make(nil,root); precondition(reads.allSatisfy(broad.arguments.contains) && fm.fileExists(atPath:mark.path)); var story = Feature.samples[0]; story.noteCommands(3,in:dir); precondition(story.history.last == "구현 · " + Worktree.wideNotice)
        try fm.removeItem(at:many)
        let denied = Worktree.denials(root).patterns; precondition(denied.contains("token.odd"))
        for (secret,server) in [(nil,""),(key,""),(key,"http://127.0.0.1:8888/v1/models")] {
            let command = try make(secret,root,server:server)
            precondition(!fm.fileExists(atPath:mark.path)); guard let settings = AnalysisJob.object(command.arguments[3]) else { preconditionFailure("settings") }
            let options:[String] = ["-p","--restricted","--settings",command.arguments[3],"--setting-sources","","--tools",tools,"--permission-mode","manual","--allowedTools","Edit(./**)","--disallowedTools"] + denied.map(AgentCommand.rule)
            precondition(command.arguments == options + ["Edit(**/.gitattributes)","Bash(git push *)","Bash(sudo *)"] + common,"\(command.arguments)")
            func entry(_ matcher:String?) -> [[String:Any]] { [matcher.map { ["matcher":$0,"hooks":[hook]] } ?? ["hooks":[hook]]] }
            var expected:[String:Any] = ["hooks":["SessionStart":entry(nil),"PreToolUse":entry("Bash|Edit|Write|Read|Grep"),"PermissionRequest":entry(nil),"PostToolUse":entry("Bash|Edit|Write"),"PostToolUseFailure":entry("Bash|Edit|Write")],
                "permissions":["blockReadsOutsideWorkingDirectories":true,"deny":[String]()] as [String:Any]]
            let files:[String:[String]] = ["allowRead":[dir.path + "/attributes"],"denyRead":denied.map { root + "/" + $0 },"denyWrite":[dir.path,repository,root]]
            expected["sandbox"] = ["enabled":true,"failIfUnavailable":true,"autoAllowBashIfSandboxed":false,"allowUnsandboxedCommands":true,
                "filesystem":files] as [String:Any]
            if secret == nil { expected["showThinkingSummaries"] = true }
            precondition(settings as NSDictionary == expected as NSDictionary,command.arguments[3])
            var environment = ["PATH":try AgentCommand.make(cli:"Claude Code",model:"opus",effort:"High",server:"",key:nil,directory:dir).environment["PATH"]!,"HOME":fm.homeDirectoryForCurrentUser.path,"USER":NSUserName(),
                "TMPDIR":fm.temporaryDirectory.path,"LANG":"en_US.UTF-8","NO_COLOR":"1","CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1","SHELL":"/bin/zsh","CLAUDE_ENV_FILE":dir.path + "/shell",
                "CLAUDE_BASH_MAINTAIN_PROJECT_WORKING_DIR":"1","CLAUDE_CODE_DISABLE_CLAUDE_MDS":"1","CLAUDE_CODE_DISABLE_AUTO_MEMORY":"1","CLAUDE_CODE_MAX_TOOL_USE_CONCURRENCY":"1","CLAUDE_CODE_DISABLE_BACKGROUND_TASKS":"1",
                "BASH_DEFAULT_TIMEOUT_MS":"900000","BASH_MAX_TIMEOUT_MS":"900000"]
            let config = dir.appendingPathComponent("config")
            if let secret {
                environment.merge(["ANTHROPIC_API_KEY":secret,"CLAUDE_CONFIG_DIR":config.path,"CLAUDE_CODE_SUBPROCESS_ENV_SCRUB":"1"]) { $1 }
                if !server.isEmpty { environment.merge(["ANTHROPIC_BASE_URL":"http://127.0.0.1:8888","CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS":"1"]) { $1 } }
                let mode = try fm.attributesOfItem(atPath:config.path)[.posixPermissions] as? Int; precondition(mode == 0o700)
            } else { precondition(!fm.fileExists(atPath:config.path)) }
            precondition(command.environment == environment,"\(command.environment)")
        }

        // shell: 별칭과 함수를 지우고 값을 넣는다. 다시 만들어도 결과가 같다.
        let shell = dir.appendingPathComponent("shell").path, attributes = dir.appendingPathComponent("attributes").path
        let path = Automation.path(URL(fileURLWithPath:root))
        precondition(path.hasPrefix(root + "/node_modules/.bin:") && path.hasSuffix(":/usr/bin:/bin:/usr/sbin:/sbin"))
        for (name,options) in [("/bin/zsh",["-f"]),("/bin/bash",["--norc","--noprofile","-O","expand_aliases"])] {
            let define = "alias gp='echo ALIAS'\ngs() { echo FUNCTION; }\n"
            let control = try run(name,options + ["-c",define + "gs\ntype gp"]); precondition(control.code == 0 && control.text.contains("FUNCTION"),control.text)
            let r = try run(name,options + ["-c",define + ". \"$0\"; echo \"code=$?\"; alias; type gp gs >/dev/null 2>&1 && echo LEFT; type gp >/dev/null 2>&1 && echo LEFT; type gs >/dev/null 2>&1 && echo LEFT; /usr/bin/env",shell])
            let lines = r.text.split(separator:"\n").map(String.init)
            precondition(lines.first == "code=0" && !r.text.contains("ALIAS") && !lines.contains("LEFT"),name + "\n" + r.text)
            for value in ["PATH=" + path,"CI=1","NO_COLOR=1","GIT_CONFIG_GLOBAL=/dev/null","GIT_OPTIONAL_LOCKS=0","GIT_CONFIG_COUNT=3","GIT_CONFIG_KEY_0=core.excludesFile","GIT_CONFIG_VALUE_0=/dev/null",
                          "GIT_CONFIG_KEY_1=core.attributesFile","GIT_CONFIG_VALUE_1=" + attributes,"GIT_CONFIG_KEY_2=url.orch-blocked://.pushInsteadOf","GIT_CONFIG_VALUE_2=","ORCH_BASE_URL=" + address] { precondition(lines.contains(value),"\(name) \(value)\n\(r.text)") }
        }

        // attributes를 읽을 수 없으면 뒤의 명령을 실행하지 않는다.
        for (mode,code) in [(0o000,1),(0o644,0)] as [(Int,Int32)] {
            try fm.setAttributes([.posixPermissions:mode],ofItemAtPath:attributes)
            for (name,options) in [("/bin/zsh",["-f"]),("/bin/bash",["--norc","--noprofile"])] {
                let r = try run(name,options + ["-c",". \"$0\"\necho RAN",shell])
                precondition(r.code == code && r.text.contains("RAN") == (code == 0) && r.text.contains("명령을 실행하지 않았습니다.") == (code == 1),"\(name) \(mode) \(r)")
            }
        }

        // attributes: 커밋된 민감한 파일의 내용은 나오지 않고 다른 파일의 내용은 나온다. 대조군에서는 모두 나온다.
        let remote = base.appendingPathComponent("remote.git").path
        for (file,text) in ["secret.txt":"MARK-A","Secret2.txt":"MARK-B","conf/.env.local":"MARK-C","secrets/x.txt":"MARK-D","server.key.go":"MARK-E","plain.txt":"MARK-PLAIN","TokenService.java":"MARK-SOURCE","secrets/loader.go":"MARK-LOADER","conf/secrets/db.yml":"MARK-F","conf/token/deep/a.dat":"MARK-G","conf/.env.d/a.go":"MARK-H","conf/a.p8":"MARK-I","conf/prod.secrets.exs":"MARK-J","conf/prod.decrypt.private.php":"MARK-K","conf/token/deep/ok.go":"MARK-OK","a.p8n":"MARK-P8N"] {
            let url = URL(fileURLWithPath:root).appendingPathComponent(file)
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true); try Data((text + "\n").utf8).write(to:url)
        }
        try git("add","-A"); try git("commit","-qm","x"); try git("init","-q","--bare",remote); try git("remote","add","origin",remote)
        for command in ["git log -p","git show"] {
            let open = try run("/bin/zsh",["-f","-c",command]).text, closed = try run("/bin/zsh",["-f","-c",". \"$0\"; " + command,shell]).text
            precondition(["MARK-A","MARK-B","MARK-C","MARK-D","MARK-E","MARK-F","MARK-G","MARK-H","MARK-I","MARK-J","MARK-K","MARK-OK","MARK-P8N","MARK-PLAIN","MARK-SOURCE","MARK-LOADER"].allSatisfy(open.contains),open)
            precondition(["MARK-PLAIN","MARK-SOURCE","MARK-LOADER","MARK-OK","MARK-P8N"].allSatisfy(closed.contains) && closed.contains("secret.txt") && !["MARK-A","MARK-B","MARK-C","MARK-D","MARK-E","MARK-F","MARK-G","MARK-H","MARK-I","MARK-J","MARK-K"].contains(where:closed.contains),closed)
        }
        for option in ["--text","--binary","-a","-pa"] {   // 그래서 조회로 인정하지 않는다.
            let text = try run("/bin/zsh",["-f","-c",". \"$0\"; git log -p " + option,shell]).text; precondition(text.contains(option.hasPrefix("--b") ? "GIT binary patch" : "MARK-A"),option)
        }
        let push = "git push -q origin main; git ls-remote '\(remote.replacingOccurrences(of:"'",with:#"'\''"#))'"
        let blocked = try run("/bin/zsh",["-f","-c",". \"$0\"; " + push,shell]).text; precondition(blocked.contains("orch-blocked") && !blocked.contains("refs/heads/main"),blocked)
        let pushed = try run("/bin/zsh",["-f","-c",push]).text; precondition(pushed.contains("refs/heads/main"),pushed)
    }
}
#endif
