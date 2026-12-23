import SwiftUI

#if !SOURCE_CHECK
struct FolderBrowser: View {
    @State private var location:String
    @State private var folders:[URL] = []
    @State private var error = ""
    @State private var ready = false
    @State private var found:[(path:String,linked:Bool)] = []
        _location = State(initialValue:path.isEmpty ? startFolder(UserDefaults.standard.string(forKey:sourceStartKey),home:FileManager.default.homeDirectoryForCurrentUser.path) : path)
    }
    private func load(_ input:String) {
        let path = (input as NSString).expandingTildeInPath
        found = []
        guard path.hasPrefix("/") else { error = "전체 경로를 입력해 주세요."; ready = false; return }
        let root = URL(fileURLWithPath:path,isDirectory:true).standardizedFileURL.resolvingSymlinksInPath()
        do {
            folders = try Worktree.subfolders(root)
            location = root.path; error = ""
            ready = !git || Worktree.linked(root.path) != nil
        } catch { folders = []; ready = false; self.error = "폴더를 열 수 없습니다. 경로와 읽기 권한을 확인해 주세요." }
    }
    private var status:(text:String,ok:Bool) {
        if !git { return ("지금 열린 폴더를 선택합니다.",false) }
        if ready { return ("Git 저장소를 찾았습니다.",true) }
    }
        VStack(alignment:.leading,spacing:16) {
            Text(git ? "소스 폴더 선택" : "폴더 선택").font(.title2.bold())
            HStack {
                Button { load("~") } label: { Image(systemName:"house") }.accessibilityLabel("홈 폴더")
                Button { load((location as NSString).deletingLastPathComponent) } label: { Image(systemName:"arrow.up") }.accessibilityLabel("상위 폴더").disabled(location == "/")
                OrchInput(hint:"폴더 경로",text:Binding(get:{ location },set:{ location = $0; ready = false; folders = []; found = []; error = "" })).onSubmit { load(location) }
                Button("이동") { load(location) }
            }
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(folders,id:\.path) { folder in
                        Button { load(folder.path) } label: {
                            HStack(spacing:12) {
                                Image(systemName:"folder.fill").foregroundStyle(purple)
                                Image(systemName:"chevron.right").font(.caption)
                            }.padding(.horizontal,14).frame(height:37).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if folders.isEmpty { Text(error.isEmpty ? "하위 폴더가 없습니다." : error).padding(24) }
                }
            }.id(location).background(mist,in:RoundedRectangle(cornerRadius:12))
            HStack {
                Spacer(); Button("취소",action:cancel).keyboardShortcut(.cancelAction)
            }
    }
}

/// 화면에 표시할 폴더 이름. 이름이 같은 폴더는 번호로 구분하고, 설계에 적히는 사본의 이름이 원래 이름과 다르면 함께 적는다.
private func folderLabels(_ paths:[String]) -> [String] {
    zip(paths,Worktree.folderNames(paths)).map { path,name in
        let last = (path as NSString).lastPathComponent
        return name.hasPrefix(last) ? name : "\(last) (\(name))"
    }
}
struct FolderCards: View {
    var body:some View {
            ForEach(Array(zip(paths,names)),id:\.0) { path,name in
                HStack(spacing:8) {
                    if paths.count > 1 {
                    .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(chosen ? purple : .clear,lineWidth:1.5))
            }
        }
    }
        HStack(spacing:12) {
            VStack(alignment:.leading,spacing:3) {
            }
            Spacer(minLength:0)
        }.contentShape(Rectangle()).help(path)
    }
}

struct ProjectSource: View {
    /// 아래에 소스 검색 결과를 보여 줄 폴더. 연결된 폴더가 없으면 비어 있다.
    let path: String
    @State private var problems = [String:String]()
    @State private var expanded = Set<SourceScan.Kind>()
    @State private var refresh = 0
    @State private var scan: SourceScan?
    @State private var filter = ""
    @State private var openError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
                VStack(spacing:12) {
                    Image(systemName:"folder.badge.plus").font(.system(size:28,weight:.medium)).foregroundStyle(purple)
                    Text("프로젝트 소스 연결").font(.system(size:17,weight:.bold))
                    Button("폴더 선택",action:browse).buttonStyle(OrchButton(.primary)).padding(.top,6)
                }.frame(maxWidth:.infinity).frame(height:214).background(mist,in:RoundedRectangle(cornerRadius:14))
                HStack(spacing:8) {
                    Image(systemName:"arrow.triangle.branch").foregroundStyle(purple)
                    Text("Orch는 마지막 커밋에서 스토리별 브랜치를 만들어 작업합니다.")
                }.padding(.leading,4)
            } else {
            }
            }
            // 연결이 끊긴 디스크는 응답이 늦을 수 있으므로 화면을 그릴 때 확인하지 않는다.
        }.task(id: [path, String(refresh)], priority: .utility) {
            scan = nil
            filter = ""
            openError = false
            guard !path.isEmpty else { return }
            let result = await SourceScan.read(path)
            if !Task.isCancelled { scan = result }
        }
    }
}

#endif

private struct SourceScan: Sendable {
    enum Kind: String, CaseIterable { case route = "API", module = "모듈", model = "데이터 모델" }
    struct Hit: Sendable {
        let kind: Kind
        let name, relative: String
        let url: URL
    }
    var hits: [Hit] = []
    var files = 0
    var message: String?

    static func read(_ path: String) async -> Self {
        let root = URL(fileURLWithPath: path, isDirectory: true)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        let manager = FileManager.default
        var partial = false
        guard let info = try? root.resourceValues(forKeys: keys), info.isDirectory == true, info.isSymbolicLink != true,
              manager.isReadableFile(atPath: path),
              let entries = manager.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in partial = true; return true }) else {
            return Self(message: "폴더를 읽을 수 없습니다. 접근할 수 있는 소스 폴더를 선택해 주세요.")
        }
        let ignore: Set<String> = ["node_modules", "vendor", "build", "out", "dist", "target", "coverage", "deriveddata", "pods", "venv", "__pycache__", "bin", "obj", "generated"]
        let extensions: Set<String> = ["go", "java", "kt", "py", "ts", "js", "swift", "sql", "cs", "rb", "php", "prisma"]
        let route = try! NSRegularExpression(pattern: #"(?im)^\s*(?:@|@?[\w.]+\.|\[Http)(get|post|patch|put|delete)(?:Mapping)?\s*\(\s*(?:(?:path|value)\s*=\s*)?["'`]([\w/:.{}*-]{1,180})["'`]"#)
        let model = try! NSRegularExpression(pattern: #"(?im)^\s*(?:create\s+table\s+(?:if\s+not\s+exists\s+)?[`"]?|model\s+)([\w.]+)"#)
        var result = Self()
        var bytes = 0
        var visited = 0
        for case let url as URL in entries {
            if Task.isCancelled { return Self() }
            visited += 1
            if visited > 20000 || result.files >= 2500 || bytes >= 32_000_000 || result.hits.count >= 500 {
                partial = true
                break
            }
            guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { entries.skipDescendants(); continue }
            let file = url.lastPathComponent.lowercased()
            if ignore.contains(file) || ["secret", "credential", "password", "privatekey", "private_key", "apikey", "api_key", "token", ".min."].contains(where: file.contains) {
                if values.isDirectory == true { entries.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true, extensions.contains(url.pathExtension.lowercased()),
                  let size = values.fileSize, size <= 512_000 else { continue }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { partial = true; continue }
            bytes += size
            result.files += 1
            let relative = String(url.path.dropFirst(root.path.count + 1))
            let name = url.deletingPathExtension().lastPathComponent
            let isSchema = ["sql", "prisma"].contains(url.pathExtension.lowercased())
            let parts = Set(relative.lowercased().split(separator: "/").dropLast())
            if !isSchema && (["entity", "model", "schema"].contains(where: name.lowercased().hasSuffix) || !parts.isDisjoint(with: ["models", "model", "entity", "entities", "schema"])) {
                result.hits.append(Hit(kind: .model, name: name, relative: relative, url: url))
            } else if !isSchema && (["controller", "service", "repository", "handler", "router", "routes", "module", "usecase"].contains(where: name.lowercased().hasSuffix) || !parts.isDisjoint(with: ["controllers", "handlers", "services", "repositories"])) {
                result.hits.append(Hit(kind: .module, name: name, relative: relative, url: url))
            }
            let regex = isSchema ? model : route
            let source = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                if result.hits.count >= 500 { partial = true; break }
                let first = source.substring(with: match.range(at: 1))
                let title = isSchema ? first : first.uppercased() + " " + source.substring(with: match.range(at: 2))
                result.hits.append(Hit(kind: isSchema ? .model : .route, name: title, relative: relative, url: url))
            }
        }
        if partial { result.message = "일부 파일만 확인했습니다. 더 좁은 범위의 폴더를 선택해 보세요." }
        else if result.files == 0 { result.message = "검색할 수 있는 소스 파일이 없습니다." }
        return result
    }
}

#if SOURCE_CHECK
@main private struct SourceCheck {
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("build"), withIntermediateDirectories: true)
        for file in ["MemberController.java", "secret.ts", ".hidden.py", "build/out.js"] {
            try "@GetMapping(\"/members\")".write(to: root.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
        try fm.createSymbolicLink(at: root.appendingPathComponent("link.java"), withDestinationURL: root.appendingPathComponent("MemberController.java"))
        try "CREATE TABLE members (id INT);".write(to: root.appendingPathComponent("schema.sql"), atomically: true, encoding: .utf8)
        let result = await SourceScan.read(root.path)
        precondition(result.files == 2 && result.hits.map(\.name).sorted() == ["GET /members", "MemberController", "members"])
        print("Source scan passed: 2 files, 3 matches, 4 exclusions")
    }
}
#endif

#if !SOURCE_CHECK
extension Workspace {
    var projectManager: some View {
        let old = settingsProject
                let remaining = items.filter { $0.project != old }
                let next = f.project == old ? 0 : items[..<index].filter { $0.project != old }.count
    }
}

extension ProjectDefaults {
        try Task.checkCancellation()
        저장소 루트에서 실행할 기존 빌드 명령과 단위 테스트 명령을 찾으세요. 프로젝트가 정한 스크립트, 래퍼, 패키지 관리자와 커버리지 옵션을 우선하세요.
        각각 단일 명령만 사용하세요. 설치, 배포, 서버 실행, 셸 연산자, 환경 변수, 비밀값은 제외하세요.
        baseURL은 설정에서 확인한 로컬 HTTP(S) 테스트 서버 주소입니다. 근거가 없는 값은 빈 문자열로 두세요.
        summary에는 확인한 언어, 프레임워크, 빌드 도구, 테스트 도구, 커버리지 도구 이름만 가운데점으로 구분해 70자 이내로 적으세요.
        """
    }

    static func parse(_ raw:String, unitFallback:String = "") throws -> Self {
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let json = text.hasPrefix("```") && text.hasSuffix("```") ? text.split(separator:"\n").dropFirst().dropLast().joined(separator:"\n") : text
        guard var result = try? JSONDecoder().decode(Self.self,from:Data(json.utf8)) else {
            throw PaneError("분석 결과를 읽지 못했습니다. 다시 분석하거나 직접 입력해 주세요.")
        }
        // Only accept a single build/test invocation, never a shell expression.
        func command(_ value:String) -> String {
            let value = value.trimmingCharacters(in:.whitespacesAndNewlines)
            let invocation = #"(?:\./(?:build|test)\.sh|(?:\./gradlew|gradle|\./mvnw|mvn|make|mix) (?:[a-zA-Z0-9_:-]+ +)*(?:[a-zA-Z0-9_:-]*(?:build|assemble|compile|package|check|test|verify|coverage|jacoco)[a-zA-Z0-9_:-]*)|(?:npm|pnpm|yarn|bun|composer) (?:run )?(?:build|compile|test|unit|coverage|check)(?:[:_-][a-zA-Z0-9_:-]+)?|cmake --build|(?:go|cargo|swift|dotnet) (?:build|test)|pytest|python3? -m (?:pytest|unittest|build|compileall)|uv run pytest|poetry run pytest|bundle exec rspec)"#
            guard value.count <= 240, !value.contains("../"),
                  value.range(of:#"(?i)\A"# + invocation + #"(?: +[a-zA-Z0-9_:.@=-][a-zA-Z0-9_:.@/=-]*)*\z"#,options:.regularExpression) != nil,
                  value.range(of:#"(?i)(?:^|[ :])(?:publish|deploy|install|exec|upload|release|push|delete|cleanAll|uninstall|remove)(?:$|[ :])|password|token|secret|api.key|--(?:exec|config|init-script|build-file|eval)|://"#,options:.regularExpression) == nil else { return "" }
            return value
        }
        result.build = command(result.build)
        result.unit = command(result.unit)
        if result.unit.isEmpty { result.unit = unitFallback }
        if let url = RequirementDraft.ticketURL(result.baseURL), ["localhost","127.0.0.1","[::1]"].contains(url.host?.lowercased() ?? ""), url.query == nil, url.fragment == nil {
            result.baseURL = url.absoluteString
        } else { result.baseURL = "" }
        result.summary = String(result.summary.prefix(70).filter { !$0.isNewline })
        return result
    }
}

#if PROJECT_CHECK
@main private enum ProjectCheck {
    static func main() throws {
        let project = UUID().uuidString
        defer { ProjectConfig.remove(project) }
        let first = try ProjectDefaults.parse(#"{"build":"./gradlew assemble","unit":"./gradlew test jacocoTestReport","baseURL":"http://localhost:8080","summary":"Gradle"}"#)
        var config = ProjectConfig()
        config.applyDefaults(first)
        precondition(config.build == "./gradlew assemble" && config.unit == "./gradlew test jacocoTestReport" && config.baseURL == "http://localhost:8080")
        config.unit = "custom test"
        config.save(project)
        config = ProjectConfig.load(project)
        config.applyDefaults(try ProjectDefaults.parse(#"{"build":"npm run build","unit":"npm test","baseURL":"http://127.0.0.1:3000","summary":"npm"}"#))
        precondition(config.build == "npm run build" && config.unit == "custom test" && config.baseURL == "http://127.0.0.1:3000")
        precondition(config.integration.isEmpty && config.system.isEmpty)
        let invalid = try ProjectDefaults.parse(#"{"build":"npm run build; echo no","unit":"npm test $(echo hi)","baseURL":"https://example.org","summary":""}"#)
        precondition(invalid.build.isEmpty && invalid.unit.isEmpty && invalid.baseURL.isEmpty)
        let fallback = try ProjectDefaults.parse(#"{"build":"make build","unit":"sh scripts/test-cover.sh","baseURL":"","summary":"Go"}"#,unitFallback:"make test")
        precondition(fallback.unit == "make test")
        print("Project defaults, overrides and validation passed")
    }
}
#endif

private extension String { var nonEmptyDefault:String? { isEmpty ? nil : self } }

    let original:String, names:[String], count:Int, canDelete:Bool, busy:Bool
    @State var page = 0
    @State private var name = ""
    @State private var config = ProjectConfig()
    @State private var confirm = false
    @State private var browse = false
    @State private var browseVault = false
    @State private var selected = ""
    private var paths:[String] { config.folders.map(\.path) }
    /// 세 탭에서 함께 보고 있는 폴더. 연결된 폴더가 없으면 비어 있다.
    private var current:String { paths.contains(selected) ? selected : config.path }
    private var folder:Binding<ProjectConfig> {
        let path = current   // 폴더를 바꾸는 동안 입력란이 이전 폴더의 값을 새 폴더에 쓰지 않게 한다.
        return Binding(get:{ config.folder(path) },set:{ if $0.path == path { config.set($0) } })
    }
    }
    }
    private func makePrimary(_ path:String) {
        selected = current   // 기본 폴더가 바뀌어도 보고 있던 폴더를 유지한다.
        config.folders = [config.folder(path)] + config.folders.filter { $0.path != path }
    }
    var body:some View {
        Group {
            if browse {
            } else if browseVault {
            } else if confirm {
                VStack(alignment:.leading,spacing:20) {
                    Text("‘\(original)’ 프로젝트를 삭제할까요?").font(.title2.bold())
                    HStack { Spacer(); Button("취소") { confirm = false }.keyboardShortcut(.cancelAction)
                        Button("프로젝트 삭제",action:remove).buttonStyle(OrchButton(.danger)).disabled(!canDelete) }
                }
            } else { editor }
        }.frame(width:680,height:confirm ? 160 : 512).padding(28).buttonStyle(OrchButton()).foregroundStyle(ink)
            .background { RoundedRectangle(cornerRadius:20).fill(.white).shadow(color:ink.opacity(0.16),radius:28,y:12) }
    }
    private var editor:some View {
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
        let duplicate = title != original && names.contains(title)
        let names = folderLabels(paths), problem = problem(names)
        return VStack(alignment:.leading,spacing:18) {
            HStack(spacing:10) {
                Text(original.isEmpty ? "새 프로젝트" : "프로젝트 설정").font(.system(size:22,weight:.bold))
                if !original.isEmpty { Text("스토리 \(count)개").font(.callout.bold()).foregroundStyle(purple).padding(.horizontal,10).padding(.vertical,5).background(mist,in:Capsule()) }
                Spacer()
                Button(action:close) { Image(systemName:"xmark").font(.system(size:14,weight:.semibold)).frame(width:30,height:30).background(mist,in:Circle()) }.buttonStyle(.plain).accessibilityLabel("닫기")
            }
            HStack(spacing:26) {
            }.background(alignment:.bottom) { Rectangle().fill(ink.opacity(0.12)).frame(height:1) }
            ScrollView {
                else if page == 2 {
                }
                else {
                    VStack(alignment:.leading,spacing:10) {
                    }
                }
            if duplicate { Text("이미 같은 이름의 프로젝트가 있습니다.").foregroundStyle(.red) }
            if let problem { Text(verbatim:problem).foregroundStyle(.red) }
            HStack(spacing:10) {
                if !original.isEmpty {
                    Button("프로젝트 삭제") { confirm = true }.buttonStyle(OrchButton(.danger)).disabled(!canDelete)
                }
                Spacer(); Button("취소",action:close).keyboardShortcut(.cancelAction)
            }.padding(.top,16).background(alignment:.top) { Rectangle().fill(ink.opacity(0.12)).frame(height:1) }
        }
    }
    /// 저장할 수 없는 설정. 다른 탭이나 다른 폴더를 보고 있어도 표시한다.
    private func problem(_ names:[String]) -> String? {
        for (i,item) in (paths.isEmpty ? [config] : config.folders).enumerated() {
            let owner = names.count > 1 ? "‘\(names[i])’ 폴더: " : ""
            if !item.baseURL.isEmpty && RequirementDraft.ticketURL(item.baseURL) == nil { return owner + "로그인 정보가 없는 HTTP 또는 HTTPS 서버 주소를 입력해 주세요." }
            if item.repository?.valid == false { return owner + "저장소 탭에서 원격과 브랜치의 이름을 확인해 주세요." }
        }
        return nil
    }
    @ViewBuilder private func picker(_ names:[String]) -> some View {
        if names.count > 1 {
            HStack(spacing:12) {
                Text("폴더").bold().frame(width:100,alignment:.leading)
                OrchSelect("폴더",selection:Binding(get:{ current },set:{ selected = $0 }),options:Array(zip(paths,names)))
            }
        }
    }
        Button { page = i } label: {
                .padding(.horizontal,4).frame(height:39).contentShape(Rectangle())
                .overlay(alignment:.bottom) { Capsule().fill(page == i ? purple : .clear).frame(height:3) }
        }.buttonStyle(.plain).accessibilityValue(page == i ? "선택됨" : "")
    }
    private var environmentBar:some View {
        return HStack(spacing:12) {
            Image(systemName:"cpu").foregroundStyle(purple)
            VStack(alignment:.leading,spacing:4) {
                else if config.path.isEmpty { Text("소스 폴더를 연결하면 프로젝트 설정을 자동으로 불러옵니다.") }
                else if let defaults = config.detected {
                    Text(verbatim:defaults.summary.isEmpty ? "프로젝트 분석 완료" : defaults.summary).bold()
                    Text(config.build.isEmpty || config.unit.isEmpty || config.baseURL.isEmpty ? "확인하지 못한 항목은 비워 두었습니다. 필요한 값을 직접 입력해 주세요." : "직접 수정한 값은 다시 분석해도 유지됩니다.").font(.callout)
                } else { Text("프로젝트에서 빌드와 테스트 설정을 불러올 수 있습니다.") }
            }
            Spacer()
            else if !config.path.isEmpty {
            }
        }.padding(12).background(mist,in:RoundedRectangle(cornerRadius:12))
    }
    private func field(_ label:String,_ hint:String,_ value:Binding<String>,_ fallback:String? = nil) -> some View {
        HStack(spacing:12) {
            Text(label).bold().frame(width:100,alignment:.leading)
            OrchInput(hint:hint,text:value).accessibilityLabel(label)
            if let fallback, value.wrappedValue != fallback {
                Button("기본값") { value.wrappedValue = fallback }.accessibilityLabel("\(label) 기본값으로 복원")
            }
        }
    }
}

private struct ChangeSheet: View {
    @State private var text:String?
    @State private var refresh = 0
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("변경 파일").font(.title2.bold()); Spacer()
                if let path {
                    Button("작업 폴더 열기") { NSWorkspace.shared.open(URL(fileURLWithPath:path)) }
                    Button("새로 고침") { refresh += 1 }
                }
                Button("닫기",action:close).keyboardShortcut(.cancelAction)
            }
            if let path { Text(verbatim:path).font(.caption).textSelection(.enabled) }
            Divider()
            ScrollView([.vertical,.horizontal]) {
                if let text { Text(verbatim:text).font(.callout).textSelection(.enabled).fixedSize() }
                else { ProgressView("변경 내역을 확인하고 있습니다.").progressViewStyle(OrchSpinner()) }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }.padding(24).frame(width:850,height:560).buttonStyle(OrchButton()).task(id:refresh) {
            guard let path else { text = "아직 작업 폴더를 만들지 않았습니다."; return }
            text = nil
            do {
                let diff = try await Task.detached(priority:.utility) { try Worktree.diff(URL(fileURLWithPath:path),base:base) }.value
                if !Task.isCancelled { text = diff.isEmpty ? "변경한 파일이 없습니다." : diff }
            } catch { if !Task.isCancelled { text = error.localizedDescription } }
        }
    }
}
#endif
