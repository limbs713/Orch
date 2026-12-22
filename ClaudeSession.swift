import Foundation

enum ClaudeSession {
    static let catalogNote = "Claude Code의 모델 별칭입니다. 표시된 버전은 마지막으로 연결을 확인한 시점의 값이며, 실제 사용 권한은 Claude Code에서 /model로 확인해 주세요."
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let excluded = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY", "CLAUDE_CONFIG_DIR"]

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "Orch.ClaudeSession", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func executable() throws -> String {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let dirs = [home.path + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"] + path.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        guard let cli = dirs.map({ $0 + "/claude" }).first(where: FileManager.default.isExecutableFile) else {
            throw failure("Claude Code를 찾지 못했습니다. 설치 상태를 확인해 주세요.")
        }
        return cli
    }

    static func models() async throws -> [String] {
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: try executable())
        task.currentDirectoryURL = home
        task.arguments = ["auth", "status"]
        task.environment = ProcessInfo.processInfo.environment.filter { !excluded.contains($0.key) }
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardOutput = output
        try task.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
            if task.isRunning { task.terminate() }
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let status = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw failure("Claude Code에서 로그인 상태를 확인하지 못했습니다. 잠시 후 다시 시도해 주세요.")
        }
        guard task.terminationStatus == 0, status["loggedIn"] as? Bool == true, status["authMethod"] as? String == "claude.ai" else {
            throw failure("Claude Code에서 구독 계정으로 로그인한 뒤 다시 확인해 주세요.")
        }
        return ["fable", "opus", "sonnet", "haiku"]
    }

    static func resolve(_ aliases: [String]) async -> [String: String] {
        guard let cli = try? executable() else { return [:] }
        let env = ProcessInfo.processInfo.environment.filter { !excluded.contains($0.key) }.merging(["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"]) { $1 }
        return await withTaskGroup(of: (String, String?).self) { group in
            for alias in aliases {
                group.addTask { (alias, await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: firstModel(cli, alias, env)) } }) }
            }
            var result: [String: String] = [:]
            for await (alias, model) in group { if let model { result[alias] = model } }
            return result
        }
    }

    private static func firstModel(_ cli: String, _ alias: String, _ env: [String: String]) -> String? {
        let task = Process(), input = Pipe(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: cli)
        task.currentDirectoryURL = home
        task.arguments = ["-p", "--safe-mode", "--setting-sources", "", "--tools", "", "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence", "--model", alias, "--output-format", "stream-json", "--verbose"]
        task.environment = env
        task.standardInput = input
        task.standardError = FileHandle.nullDevice
        task.standardOutput = output
        guard (try? task.run()) != nil else { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
            if task.isRunning { task.terminate() }
        }
        try? input.fileHandleForWriting.write(contentsOf: Data("ok".utf8))
        try? input.fileHandleForWriting.close()
        var data = Data()
        while !data.contains(10), case let chunk = output.fileHandleForReading.availableData, !chunk.isEmpty { data.append(chunk) }
        if task.isRunning { task.terminate() }
        task.waitUntilExit()
        guard let line = data.split(separator: 10, maxSplits: 1).first, let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              json["type"] as? String == "system", json["subtype"] as? String == "init", let model = json["model"] as? String, !model.isEmpty else { return nil }
        return model
    }

    static func login() async throws {
        let cli = try executable().replacingOccurrences(of: "'", with: "'\\''")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Orch-\(UUID().uuidString).command")
        let script = """
        #!/bin/sh
        /bin/rm -f -- "$0"
        unset \(excluded.joined(separator: " "))
        cd "$HOME" || exit 1
        exec '\(cli)' auth login --claudeai
        """
        try Data(script.utf8).write(to: file, options: .withoutOverwriting)
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            let open = try Process.run(URL(fileURLWithPath: "/usr/bin/open"), arguments: ["-b", "com.apple.Terminal", file.path])
            open.waitUntilExit()
            guard open.terminationStatus == 0 else { throw failure("로그인할 터미널 창을 열지 못했습니다.") }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }
}

#if CLAUDE_SESSION_CHECK
@main enum ClaudeSessionCheck {
    static func main() async throws {
        let aliases = try await ClaudeSession.models()
        precondition(!aliases.isEmpty && !ClaudeSession.catalogNote.isEmpty)
        print("Claude 구독 로그인 상태 확인 완료")
    }
}
#endif
