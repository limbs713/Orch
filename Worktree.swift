import CryptoKit
import Foundation

struct ProjectDefaults: Codable {
    var build = "", unit = "", baseURL = "", summary = ""
}

struct ProjectConfig: Codable {
    var path = "", build = "", unit = "", integration = "", system = "", baseURL = ""
    var detected: ProjectDefaults?
    var repository: RepositoryLink?
    var vaultFolder: String?   // 관련 문서로 사용할 Obsidian 폴더. 프로젝트 단위이므로 첫 폴더에만 둔다.
    /// 두 번째부터의 소스 폴더. 이전 버전에서도 첫 폴더를 읽을 수 있도록 첫 폴더는 위의 값에 그대로 둔다.
    var more: [ProjectConfig]?

    /// 연결된 소스 폴더와 폴더별 설정. 첫 폴더가 기본이다.
    var folders: [Self] {
        get { var first = self; first.more = nil; return path.isEmpty ? [] : [first] + (more ?? []) }
        set {
            self = first
        }
    }
    /// 폴더 하나의 설정. nil이면 첫 폴더이고, 연결이 해제된 폴더이면 path가 비어 있다.
    func folder(_ path:String?) -> Self {
        var found = path == nil || path == self.path ? self : more?.first { $0.path == path } ?? Self()
        return found
    }
    mutating func applyDefaults(_ next:ProjectDefaults?) {
        if build.isEmpty || build == detected?.build { build = next?.build ?? "" }
        if unit.isEmpty || unit == detected?.unit { unit = next?.unit ?? "" }
        if baseURL.isEmpty || baseURL == detected?.baseURL { baseURL = next?.baseURL ?? "" }
        detected = next
    }
    private static let namesKey = "orch.project.names"
    static var names: [String] { defaults.stringArray(forKey:namesKey) ?? [] }
    static func load(_ project:String) -> Self {
        var value = defaults.data(forKey:"orch.config.\(project)").flatMap { try? JSONDecoder().decode(Self.self,from:$0) } ?? Self()
        value.path = defaults.string(forKey:"orch.source.\(project)") ?? ""
        return value
    }
    func save(_ project:String) {
        if !Self.names.contains(project) { Self.defaults.set(Self.names + [project],forKey:Self.namesKey) }
        Self.defaults.set(path,forKey:"orch.source.\(project)")
        Self.defaults.set(try? JSONEncoder().encode(self),forKey:"orch.config.\(project)")
    }
    static func remove(_ project:String) {
        defaults.removeObject(forKey:"orch.source.\(project)")
        defaults.removeObject(forKey:"orch.config.\(project)")
        defaults.set(names.filter { $0 != project },forKey:namesKey)
    }
}

extension Feature {
    /// 스토리의 설정. 스토리가 쓰는 폴더의 설정은 모두 여기에서 읽는다.
    var config: ProjectConfig { ProjectConfig.load(project).folder(sourceFolder) }
    /// 스토리에서 사용하던 폴더의 연결이 해제되었을 때의 안내
    /// 기존 코드를 읽을 수 없는 이유
        guard let folder, config.folder(folder).path.isEmpty else { return nil }
    }
    }
}
extension [Feature] {
        for i in indices where self[i].project == old {
            self[i].project = name
        }
        }
    }
}

enum Worktree {
    private static let fm = FileManager.default
    #else
    static let home = fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Orch/Worktrees")
    #endif
        var errorDescription: String?
        init(_ text:String) { errorDescription = text }
    }
    private static let lock = NSLock()
    private static var ignoreFiles = [String:String]()
    /// 사용자의 전역 ignore 파일. 다른 전역 설정은 적용하지 않으므로 경로만 찾는다. 저장소의 설정이 우선할 수 있어 저장소마다 한 번씩 찾는다.
    private static func excludes(_ root:URL) -> String {
        lock.lock(); defer { lock.unlock() }
        if let path = ignoreFiles[root.path] { return path }
        let user = ProcessInfo.processInfo.environment, home = user["HOME"] ?? NSHomeDirectory(), p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/git"); p.arguments = ["-C",root.path,"config","--type=path","--get","core.excludesFile"]
        p.environment = ["PATH":"/usr/bin:/bin","LC_ALL":"C","HOME":home]; p.environment!["XDG_CONFIG_HOME"] = user["XDG_CONFIG_HOME"]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        var path = (user["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.config") + "/git/ignore"
        if (try? p.run()) != nil {
            let text = String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self); p.waitUntilExit()
            if p.terminationStatus == 0 { path = text.trimmingCharacters(in:.newlines) }
        }
        ignoreFiles[root.path] = path
        return path
    }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/git")
        p.environment = ["PATH":"/usr/bin:/bin","GIT_TERMINAL_PROMPT":"0","LC_ALL":"C"].merging(index.map { ["GIT_INDEX_FILE":$0.path] } ?? [:]) { $1 }
        try p.run()
        var data = Data()
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            if data.count <= limit { data.append(chunk.prefix(limit + 1 - data.count)) }
        }
        guard p.terminationStatus == 0 || (args.contains("--no-index") && p.terminationStatus == 1) else {
            throw Problem("Git \(args.first ?? "") 작업에 실패했습니다. 저장소 경로와 커밋 이력을 확인해 주세요.")
        }
        if data.count > limit && args.first != "diff" { throw Problem("파일 목록이 너무 커서 읽을 수 없습니다.") }
        return String(decoding:data.prefix(limit),as:UTF8.self) + (data.count > limit ? "\n… 일부 변경 내용만 표시합니다." : "")
    }
        guard !path.isEmpty else { throw Problem("프로젝트 설정에서 Git 저장소의 최상위 폴더를 선택해 주세요.") }
        let source = URL(fileURLWithPath:path).resolvingSymlinksInPath(), root = home.appendingPathComponent(id.uuidString)
        guard try git(source,["rev-parse","--show-prefix"]) == "\n" else { throw Problem("Git 저장소의 최상위 폴더를 선택해 주세요.") }
        try fm.createDirectory(at:home,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        if !fm.fileExists(atPath:root.path) {
            try git(source,["worktree","add","-b","orch/\(id)",root.path,"HEAD"])
        try validate(root)
        return root
    }
    static func validate(_ root:URL) throws {
        guard let id = UUID(uuidString:root.lastPathComponent), root.standardizedFileURL.path == home.appendingPathComponent(id.uuidString).path,
              root.resolvingSymlinksInPath().path == home.resolvingSymlinksInPath().appendingPathComponent(id.uuidString).path,
              try git(root,["rev-parse","--show-prefix"]) == "\n",
              try git(root,["branch","--show-current"]) == "orch/\(id)\n" else { throw Problem("Orch에서 만든 작업 폴더와 브랜치를 확인해 주세요.") }
    }
    private static func reflog(_ root:URL,_ ref:String) -> [(commit:String,action:String)] {
        ((try? git(root,["log","-g","--no-show-signature","--format=%H%x00%gs",ref,"--"],limit:20_000_000)) ?? "").split(separator:"\n").compactMap { line in
            let parts = line.split(separator:"\u{0}",maxSplits:1,omittingEmptySubsequences:false).map(String.init)
            return parts.count == 2 ? (parts[0],parts[1]) : nil
        }
    }
    /// 스토리 브랜치를 만들 때의 커밋. 브랜치 reflog가 만료되어 생성 기록이 없으면 nil이다.
    static func created(_ root:URL,branch:String) -> String? {
        guard let first = reflog(root,"refs/heads/" + branch).last, first.action.hasPrefix("branch: Created from") else { return nil }
        return first.commit
    }
    /// 이 브랜치에서 만든 커밋(commit, amend, cherry-pick, revert, rebase로 다시 만든 커밋). 기록이 없으면 nil이다.
    /// pull, merge, rebase의 시작과 끝은 다른 브랜치의 커밋으로 옮겨 간 기록이므로 제외한다.
    static func authored(_ root:URL,branch:String,worktree:Bool = true) -> Set<String>? {
        let log = (worktree ? reflog(root,"HEAD") : []) + reflog(root,"refs/heads/" + branch)
        guard !log.isEmpty else { return nil }
        return Set(log.filter { entry in
            let picked = entry.action.range(of:#"^(cherry-pick|revert|am|rebase): |\((pick|reword|edit|squash|fixup|continue)\): "#,options:.regularExpression) != nil
            return entry.action.range(of:#"^commit( \([a-z -]+\))?: "#,options:.regularExpression) != nil || (picked && !entry.action.hasSuffix(": fast-forward"))
        }.map(\.commit))
    }
    /// 스토리를 시작한 커밋. 알 수 없으면 nil이다.
    private static func fork(_ root:URL,_ base:String?) -> String? {
        guard let base = base ?? created(root,branch:"orch/" + root.lastPathComponent), base.range(of:"^[0-9a-f]{40,64}$",options:.regularExpression) != nil,
              let fork = (try? git(root,["merge-base",base,"HEAD"]))?.trimmingCharacters(in:.newlines), !fork.isEmpty else { return nil }
        return fork
    }
    private static func names(_ root:URL,_ args:[String]) throws -> [String] { try git(root,args,limit:50_000_000).split(separator:"\u{0}").map(String.init) }
    private static func compared(_ root:URL,_ commit:String) throws -> [String] { try names(root,["diff","--name-only","--no-renames","-z",commit,"--"]) }
    /// 스토리에서 고친 파일. 스토리에서 만든 커밋이 고쳤고 지금도 시작할 때와 다른 파일에 커밋하지 않은 변경을 더한다.
    /// 커밋 하나와 비교하면 merge된 뒤 가져온 다른 사람의 변경이 섞이거나 스토리의 변경이 빠지므로, 만든 커밋의 기록이 없을 때만 그렇게 한다.
    private static func touched(_ root:URL,_ base:String?) throws -> [String] {
        let branch = "orch/" + root.lastPathComponent
        guard let fork = fork(root,base) else { return try compared(root,"HEAD") }
        guard created(root,branch:branch) != nil, let own = authored(root,branch:branch) else { return try compared(root,reference(root,base)) }
        let made = own.isEmpty ? [] : own.intersection(try git(root,["rev-list","--ignore-missing"] + own + ["--not",fork,"--"],limit:50_000_000).split(separator:"\n").map(String.init))
        let edited = made.isEmpty ? [] : try names(root,["log","--no-show-signature","--no-follow","--no-walk=unsorted","-c","--name-only","--no-renames","-z","--format="] + made + ["--"])
        return Set(edited).intersection(edited.isEmpty ? [] : try compared(root,fork)).union(try compared(root,"HEAD")).sorted()
    }
    /// 변경 내역을 비교할 커밋. 중간에 커밋해도 스토리의 변경이 모두 보이고, 대상 브랜치에서 가져온 다른 사람의 변경은 빠지도록
    /// 기준 커밋 이후의 커밋 중 스토리의 커밋을 아직 포함하지 않은 마지막 커밋을 고른다. 기준 커밋을 모르면 HEAD이다.
    private static func reference(_ root:URL,_ base:String?) -> String {
        guard let fork = fork(root,base) else { return "HEAD" }
        // ponytail: 다른 브랜치를 merge로 가져온 커밋도 가져온 변경으로 본다. 구분하려면 대상 브랜치 설정을 함께 받아야 한다.
        guard let own = authored(root,branch:"orch/" + root.lastPathComponent),
              let list = try? git(root,["rev-list","--topo-order","--reverse","--parents","HEAD","^" + fork],limit:50_000_000) else { return fork }
        var result = fork, story = Set<String>()
        for line in list.split(separator:"\n") {
            let ids = line.split(separator:" ").map(String.init)
            if own.contains(ids[0]) || ids.dropFirst().contains(where:story.contains) { story.insert(ids[0]) } else { result = ids[0] }
        }
        return result
    }
        let parts = path.lowercased().components(separatedBy:"/")
        return path.utf8.count < 1024 && !path.contains("\\") && !path.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) &&
    }
    private static func target(_ path:String,_ root:URL) throws -> URL {
        guard allowed(path) else { throw Problem("허용하지 않는 경로이거나 민감한 파일입니다: \(path.prefix(150))") }
        var url = root
        for part in path.components(separatedBy:"/") {
            url.appendPathComponent(part)
            if (try? fm.destinationOfSymbolicLink(atPath:url.path)) != nil { throw Problem("심볼릭 링크는 읽거나 수정할 수 없습니다.") }
        }
        return url
    }
    static func present(_ paths:[String],root:URL) -> Bool {
        !paths.isEmpty && paths.allSatisfy { path in
            guard let url = try? target(path,root), let info = try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]) else { return false }
            return info.isRegularFile == true && (info.fileSize ?? 0) > 0
        }
    }
    /// 내용을 저장하지 않고 바뀌었는지만 확인할 때 apply의 originals에 내용 대신 넣는 값.
    static func digest(_ data:Data) -> String { "sha256:" + SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
    static func apply(_ files:[String:String],root:URL, originals:[String:String] = [:]) throws {
        try validate(root)
        guard !files.isEmpty, files.count <= 100, files.values.reduce(0, { $0 + $1.utf8.count }) <= 4_000_000 else { throw Problem("적용할 파일이 없거나 변경 범위가 너무 큽니다.") }
        let paths = Set(files.keys.map { $0.lowercased() })
        guard paths.count == files.count else { throw Problem("중복된 경로가 있습니다.") }
        for path in files.keys {
            let url = try target(path,root)
            var parent = url.deletingLastPathComponent()
            while parent.path != root.path {
                guard parent.path.hasPrefix(root.path + "/"), !paths.contains(String(parent.path.dropFirst(root.path.count+1)).lowercased()),
                      !fm.fileExists(atPath:parent.path) || (try? parent.resourceValues(forKeys:[.isDirectoryKey]))?.isDirectory == true else { throw Problem("파일과 폴더 경로가 충돌합니다.") }
                parent.deleteLastPathComponent()
            }
            if fm.fileExists(atPath:url.path) {
                guard try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true,
                      let before = originals[path], case let now = try Data(contentsOf:url), now == Data(before.utf8) || digest(now) == before else {
                    throw Problem("전체 내용을 전달하지 않았거나 작업 중 변경된 파일입니다: \(path). 덮어쓰지 않았습니다.")
                }
            } else if originals[path] != nil { throw Problem("작업 중 삭제된 파일입니다: \(path)") }
        }
        for (path,text) in files {
            let url = try target(path,root)
            try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(text.utf8).write(to:url,options:.atomic)
        }
    }
    /// 작업 공간의 현재 상태(무시 목록에 없는 모든 파일)를 실제 인덱스를 건드리지 않고 Git tree로 기록한다.
        try validate(root)
        let index = fm.temporaryDirectory.appendingPathComponent("orch-index-\(UUID().uuidString)")
        defer { try? fm.removeItem(at:index) }
        try fm.copyItem(at:URL(fileURLWithPath:git(root,["rev-parse","--path-format=absolute","--git-path","index"]).trimmingCharacters(in:.newlines)),to:index)
        return try git(root,["write-tree"],index:index).trimmingCharacters(in:.whitespacesAndNewlines)
    }
        let full = path.hasPrefix("/") ? path : root.path + "/" + path
        guard let base = [root.path,root.resolvingSymlinksInPath().path].first(where:{ full.hasPrefix($0 + "/") }) else { return nil }
        let relative = String(full.dropFirst(base.count + 1))
        return relative.components(separatedBy:"/").allSatisfy { !["",".",".."].contains($0) } ? relative : nil
    }
    }
    private static func linked(_ relative:String,_ root:URL) -> Bool {
        var url = root
        return relative.split(separator:"/").contains { url.appendPathComponent(String($0)); return (try? fm.destinationOfSymbolicLink(atPath:url.path)) != nil }
    }
    /// 같은 디스크 파일이면 같은 값: 심볼릭 링크를 풀고 유니코드 정규화와 대소문자 무시(APFS 기본값)를 적용한다.
        URL(fileURLWithPath:path.hasPrefix("/") ? path : root.path + "/" + path).resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping.lowercased()
    }
        guard !listing.hasSuffix("일부 변경 내용만 표시합니다.") else { throw Problem("변경된 파일이 너무 많아 확인할 수 없습니다.") }
        let fields = listing.split(separator:"\u{0}").map(String.init)
    }
        for path in Set(touched) {
            guard let relative = inside(path,root) else { throw Problem("작업 공간 밖의 경로입니다: \(path.prefix(150))") }
            guard !linked(relative,root) else { throw Problem("심볼릭 링크를 거쳐 파일을 수정할 수 없습니다: \(relative.prefix(150))") }
        }
        var files = [String:String]()
            guard let text = try? String(contentsOf:target(change.path,root),encoding:.utf8) else { throw Problem("허용하지 않는 경로이거나 텍스트가 아닌 파일입니다: \(change.path.prefix(150))") }
            files[change.path] = text
        }
        guard files.count <= 100, files.values.reduce(0, { $0 + $1.utf8.count }) <= 4_000_000 else { throw Problem("적용할 파일이 없거나 변경 범위가 너무 큽니다.") }
        return files
    }
        try validate(root)
        }
    }
    private static let secret = try! NSRegularExpression(pattern:#"(?i)password|passwd|secret|api[_.-]?key|token|authorization|bearer |sk-[a-z0-9]|://[^/\s]+@|AKIA[A-Z0-9]{16}|credential|private[_.-]?key"#)
    static func redacted(_ text:String) -> String {
        text.split(separator:"\n",omittingEmptySubsequences:false).filter { secret.first(String($0)) == nil }.joined(separator:"\n")
    }
    static func environmentContext(_ root:URL) throws -> (text:String, unit:String) {
        guard try git(root,["rev-parse","--show-prefix"]) == "\n" else { throw Problem("Git 저장소의 최상위 폴더를 선택해 주세요.") }
        let markers: Set<String> = ["gradlew","mvnw","yarn.lock","pnpm-lock.yaml","package-lock.json","bun.lock","bun.lockb","uv.lock","poetry.lock","cargo.lock","gemfile.lock","composer.lock"]
        let manifests: Set<String> = ["build.gradle","build.gradle.kts","settings.gradle","settings.gradle.kts","pom.xml","package.json","pnpm-workspace.yaml","pyproject.toml","requirements.txt","pytest.ini","tox.ini","go.mod","cargo.toml","package.swift","gemfile","composer.json","makefile","rakefile","readme.md","readme","build.sh","test.sh","start.sh","run.sh","jest.config.js","jest.config.ts","vitest.config.ts","vite.config.ts","vite.config.js"]
        let configs: Set<String> = ["application.yml","application.yaml","application.properties","application-local.yml","application-local.yaml","application-local.properties"]
        let files = try git(root,["ls-files","-z","--cached","--others","--exclude-standard"]).split(separator:"\u{0}").map(String.init)
        var result = "프로젝트 설정 파일\n", snippets = "", unit = ""
        var wrapper = false, gradleTests = false
        let makeTargets = ["test-unit","unit-test","test_unit","unit_test","unittest","unit","test"]
        for path in files.sorted(by:{ $0.utf8.count < $1.utf8.count }) {
            let name = (path as NSString).lastPathComponent.lowercased()
            guard markers.contains(name) || manifests.contains(name) || configs.contains(name) || name.hasSuffix(".csproj") || name.hasSuffix(".sln"),
                  let url = try? target(path,root), let info = try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]), info.isRegularFile == true else { continue }
            if result.utf8.count + path.utf8.count > 6000 { break }
            result += path + "\n"
            if path == "gradlew" { wrapper = true }
            guard !markers.contains(name), !name.hasSuffix(".sln"), snippets.utf8.count < 36000,
                  (info.fileSize ?? Int.max) < 300_000, let text = try? String(contentsOf:url,encoding:.utf8), !text.contains("PRIVATE KEY-----") else { continue }
            var clean = redacted(text)
            if path == "Makefile" || path == "makefile" {
                let targets = clean.split(separator:"\n").compactMap { line -> String? in
                    guard let colon = line.firstIndex(of:":"), !line[colon...].hasPrefix(":=") else { return nil }
                    return String(line[..<colon]).trimmingCharacters(in:.whitespaces)
                }
                if let target = makeTargets.first(where:targets.contains) { unit = "make " + target }
            } else if path == "build.gradle" || path == "build.gradle.kts" {
                gradleTests = clean.range(of:#"testImplementation|useJUnitPlatform|tasks\.test|jacocoTestReport"#,options:.regularExpression) != nil
            }
            if configs.contains(name) {
                guard let match = clean.range(of:#"(?im)^server(?:\.port|:\s*\n[ \t]+port)\s*[:=]\s*['"]?(?:\$\{[A-Z_]+:)?[0-9]{1,5}\b"#,options:.regularExpression) else { continue }
                clean = String(clean[match])
            } else if name.hasPrefix("readme") || name.hasSuffix(".sh") {
                clean = clean.split(separator:"\n").filter {
                    $0.range(of:#"(?i)build|test|coverage|localhost|127\.0\.0\.1|gradle|mvn|npm|yarn|bun |make |cargo |swift |go run|python |uv |poetry |dotnet "#,options:.regularExpression) != nil
                }.joined(separator:"\n")
            }
            if !clean.isEmpty { snippets += "\n--- \(path) ---\n" + String(decoding:clean.utf8.prefix(4000),as:UTF8.self) }
        }
        if unit.isEmpty && gradleTests { unit = wrapper ? "./gradlew test" : "gradle test" }
        return (result + snippets, unit)
    }
    static func changedFiles(_ root:URL,base:String? = nil) -> [String] {
        (((try? names(root,["ls-files","-z","--others","--exclude-standard"])) ?? []) + ((try? touched(root,base)) ?? [])).filter(allowed)
    }
    static func context(_ root:URL, hints:String = "", base:String? = nil) throws -> (text:String, originals:[String:String]) {
        let new = try git(root,["ls-files","-z","--others","--exclude-standard"]).split(separator:"\u{0}").map(String.init)
        let tracked = try git(root,["ls-files","-z","--cached"]).split(separator:"\u{0}").map(String.init)
        let extensions = Set("swift go java kt py js jsx ts tsx sql cs rb php prisma cpp h rs vue html css".split(separator:" ").map(String.init))
        func priority(_ path:String) -> Int {
            let name = (path as NSString).lastPathComponent.lowercased()
            if ["orch.postman_collection.json", "orch.spec.ts"].contains(name) { return 0 }
            if changed.contains(path) { return 1 }
            if hints.localizedCaseInsensitiveContains(name) { return 1 }
            if guides.contains(name) { return 2 }
            if ["router","controller","service","handler","routes","main","app"].contains(where:name.contains) { return 3 }
            return path.lowercased().contains("test") ? 5 : 4
        }
        for path in snippets.prefix(60) {
            guard let url = try? target(path,root), let info = try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]), info.isRegularFile == true, (info.fileSize ?? Int.max) < 300_000,
                  let text = try? String(contentsOf:url,encoding:.utf8), !text.contains("PRIVATE KEY-----") else { continue }
            let clean = redacted(text)
                originals[path] = text
            }
        }
        return (result,originals)
    }
        try validate(root)
        var missing = Set(signatures.compactMap { signature in
        })
        guard !missing.isEmpty else { throw Problem("상세 설계에서 구현할 함수 이름을 확인해 주세요.") }
        for path in try names(root,["ls-files","--others","--exclude-standard","-z"]) + touched(root,base) where !missing.isEmpty {
                  let url = try? target(path,root), let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size <= 4_000_000,
                  let source = try? String(contentsOf:url,encoding:.utf8) else { continue }
        }
        return missing.sorted()
    }
    static func diff(_ root:URL,base:String? = nil) throws -> String {
        try validate(root)
        let args = ["diff","--no-ext-diff","--no-textconv","--no-color"]
        // 가져온 변경을 뺀 커밋과 비교하고, 이미 merge된 뒤 가져와서 그 비교에 나오지 않는 스토리의 파일은 시작한 커밋과 비교한다.
        let edited = try touched(root,base), from = reference(root,base), shown = Set(try compared(root,from)), hidden = edited.filter { !shown.contains($0) }
        let paths = shown.isSubset(of:edited) ? [] : shown.intersection(edited).sorted()
        var text = shown.isDisjoint(with:edited) ? "" : try git(root,args + [from,"--"] + paths.map { ":(literal)" + $0 },limit:300_000)
        if !hidden.isEmpty, let fork = fork(root,base), text.utf8.count <= 300_000 { text += try git(root,args + [fork,"--"] + hidden.map { ":(literal)" + $0 },limit:300_000-text.utf8.count) }
        let files = try git(root,["ls-files","--others","--exclude-standard","-z"]).split(separator:"\u{0}")
        for path in files.prefix(100) {
            if text.utf8.count > 300_000 { break }
            if (try? target(String(path),root)) == nil { text += "\n새 파일 · \(path) (내용 생략)\n"; continue }
            text += try git(root,args + ["--no-index","--","/dev/null",String(path)],limit:300_000-text.utf8.count)
        }
        if files.count > 100 || text.utf8.count > 300_000 { text += "\n일부 변경 내용만 표시합니다. 전체 내용은 작업 폴더에서 확인하세요." }
        return text
    }
}

#if WORKTREE_CHECK
@main private enum WorktreeCheck {
        let fm = FileManager.default, project = UUID().uuidString, id = UUID()
        let source = Worktree.home.appendingPathComponent("test source")
        try fm.createDirectory(at:source,withIntermediateDirectories:true)
        func git(_ args:String...) throws {
            let p = Process(); p.executableURL = URL(fileURLWithPath:"/usr/bin/git"); p.arguments = ["-C",source.path,"-c","core.hooksPath=/dev/null","-c","user.name=Test","-c","user.email=test@example.com"] + args
            try p.run(); p.waitUntilExit(); precondition(p.terminationStatus == 0)
        }
        try git("init","-q")
        try "sample\npassword = abc".write(to:source.appendingPathComponent("main.swift"),atomically:true,encoding:.utf8)
        try git("add","main.swift"); try git("commit","-qm","initial")
        try fm.createDirectory(at:source.appendingPathComponent("api"),withIntermediateDirectories:true)
        for (path,text) in ["api/build.gradle.kts":"jacocoTestReport\npassword=hidden","api/application.yml":"server:\n  port: 8081\nother: hidden","gradlew":"hidden","README.md":"./gradlew test\nhidden"] {
            try text.write(to:source.appendingPathComponent(path),atomically:true,encoding:.utf8)
        }
        try fm.createSymbolicLink(at:source.appendingPathComponent("test.sh"),withDestinationURL:source.appendingPathComponent("main.swift"))
        try (String(repeating:"# comment\n",count:500) + "test: hooks\n\t@go test ./...\n").write(to:source.appendingPathComponent("Makefile"),atomically:true,encoding:.utf8)
        let (environment,unit) = try Worktree.environmentContext(source)
        precondition(unit == "make test")
        precondition(["api/build.gradle.kts","jacocoTestReport","port: 8081","./gradlew test"].allSatisfy(environment.contains))
        precondition(!["main.swift","test.sh","hidden","sample"].contains(where:environment.contains))
        ProjectConfig(path:source.path,build:"build").save(project)
        precondition(ProjectConfig.names.contains(project) && ProjectConfig.load(project).build == "build")
        let root = try Worktree.prepare(path:source.path,id:id), again = try Worktree.prepare(path:source.path,id:id)
        precondition(root.path == again.path)
        let snapshot = try Worktree.context(root), context = snapshot.text
        precondition(context.contains("sample") && !context.contains("abc"))
        precondition(snapshot.originals["main.swift"] == nil)
        do { try Worktree.apply(["main.swift":"truncated"],root:root,originals:snapshot.originals); fatalError("redacted file") } catch {}
        try Worktree.apply(["main.swift":"changed\n","foo/bar.ts":"added\n","orch.postman_collection.json":"collection-test-marker", "orch.spec.ts":"playwright-test-marker"],root:root,originals:["main.swift":"sample\npassword = abc"])
        let repair = try Worktree.context(root).text
        precondition(repair.contains("changed") && repair.contains("added") && repair.contains("collection-test-marker") && repair.contains("playwright-test-marker"))
        let missing = try Worktree.verifyFunctions(["changed()", "absent(arg)"],root:root)
        precondition(missing == ["absent"])
        let marked = try Worktree.verifyFunctions(["(신규) changed()","absent [신규 제안](arg)"],root:root)
        precondition(marked == ["absent"],"신규 표시가 붙은 함수 이름을 잘못 찾았습니다: \(marked)")
        let changes = try Worktree.diff(root), original = try String(contentsOf:source.appendingPathComponent("main.swift"),encoding:.utf8)
        precondition(changes.contains("+changed") && changes.contains("+added") && original.hasPrefix("sample"))
        // 사용자가 중간에 커밋해도 기준 커밋부터의 변경을 본다
        func commit(_ message:String) throws {
            let p = Process(); p.executableURL = URL(fileURLWithPath:"/usr/bin/git"); p.arguments = ["-C",root.path,"-c","user.name=Test","-c","user.email=test@example.com","commit","-qam",message]
            try p.run(); p.waitUntilExit(); precondition(p.terminationStatus == 0)
        }
        try commit("story")
        let kept = try Worktree.diff(root), still = try Worktree.verifyFunctions(["changed()","absent(arg)"],root:root)
        precondition(kept.contains("+changed"),"커밋한 뒤 변경 내역이 비었습니다")
        precondition(still == ["absent"] && Worktree.changedFiles(root).contains("main.swift"),"커밋한 함수를 찾지 못했습니다")
        try fm.createSymbolicLink(at:root.appendingPathComponent("link"),withDestinationURL:source)
            do { try Worktree.apply([path:"invalid","safe.txt":"invalid"],root:root); fatalError(path) } catch {}
        }
        precondition(!fm.fileExists(atPath:root.appendingPathComponent("safe.txt").path))
        do { try Worktree.apply(["other":"invalid"],root:source); fatalError("wrong root") } catch {}
        print("Project settings, isolated branch, reuse, source filters, tracked/untracked diff and path guards passed")
    }
    /// 소스 폴더 여러 개의 저장 형식과, worktree를 만든 스토리가 그 폴더를 계속 쓰는지 확인한다.
    static func folders() throws {
        // 폴더를 하나만 저장하던 이전 버전의 형식
        struct Old: Codable { var path, build, unit, integration, system, baseURL: String; var detected: ProjectDefaults?, repository: RepositoryLink?, vaultFolder: String? }
        func json(_ value:some Encodable) throws -> NSDictionary { try JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) as! NSDictionary }
        let project = UUID().uuidString, renamed = UUID().uuidString
        defer { ProjectConfig.remove(project); ProjectConfig.remove(renamed) }
        let text = #"{"path":"/w/app","build":"make","unit":"custom test","integration":"postman","system":"playwright","baseURL":"http://localhost:1","detected":{"build":"make","unit":"make test","baseURL":"","summary":"Go"},"repository":{"target":"dev"},"vaultFolder":"docs"}"#
        let old = try JSONDecoder().decode(ProjectConfig.self,from:Data(text.utf8)), original = try JSONSerialization.jsonObject(with:Data(text.utf8)) as! NSDictionary, same = try json(old)
        precondition(old.folders.count == 1 && same == original,"예전 설정이 바뀌었습니다: \(same)")
        var config = old
        config.save(project)
        let back = ProjectConfig.load(project), saved = try json(config), loaded = try json(back)
        let previous = try json(JSONDecoder().decode(Old.self,from:JSONEncoder().encode(back)))
        precondition(previous == original,"이전 버전에서 첫 폴더의 설정을 읽지 못했습니다: \(previous)")

        var made = Feature.samples[0]; made.project = project; let new = made; made.workPath = "/worktree"
        let fields = try json(made); precondition(fields["sourceFolder"] == nil)
        made = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(made))
        precondition(made.sourceFolder == nil && made.config.path == "/w/app" && made.config.build == "make" && made.config.more == nil && made.sourceNotice == nil)
        var items = [made,new]
        items.moveProject(project,to:project,folder:"/w/app",next:"/w/app"); precondition(items.allSatisfy { $0.sourceFolder == nil })
        var lone = items; lone.moveProject(project,to:project,folder:"/w/app",next:""); precondition(lone.map(\.sourceFolder) == ["/w/app",nil])
        // 기본 폴더와 프로젝트 이름을 함께 바꾼다
        var next = back; next.folders.swapAt(0,1)
        items.moveProject(project,to:renamed,folder:back.path,next:next.path); next.save(renamed); ProjectConfig.remove(project)
        precondition(next.folders.map(\.path) == ["/w/web","/w/app"] && next.vaultFolder == "docs" && items.allSatisfy { $0.project == renamed && $0.sourceNotice == nil })
        precondition(items.map(\.config.path) == ["/w/app","/w/web"] && items.map(\.config.build) == ["make","npm run build"] && items.map { $0.config.repository?.target } == ["dev","main"] && items.map(\.config.vaultFolder) == ["docs","docs"],"스토리의 폴더가 바뀌었습니다: \(items.map(\.config.path))")
        let notice = "이 스토리에서 사용하던 소스 폴더 ‘app’의 연결이 해제되었습니다. 프로젝트 설정에서 다시 연결해 주세요."
        precondition(items[0].config.path.isEmpty && items[0].config.build.isEmpty && items[0].config.vaultFolder == "docs" && items[0].detachedNotice == notice && items[0].sourceNotice == notice && items[1].sourceNotice == nil)
        next.folders = []; next.save(renamed)
        precondition(items[0].sourceNotice == notice && items[1].detachedNotice == nil && items[1].sourceNotice?.hasPrefix("연결된 소스 폴더가 없어 기존 코드를 확인하지 않고 분석합니다.") == true)
        print("Source folders, older formats and story folders passed")
    }
}
#endif
