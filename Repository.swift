import SwiftUI

/// 저장소 서비스의 연결 정보. 토큰은 여기에 저장하지 않고 키체인에만 저장한다.
struct Integration: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case gerrit = "Gerrit", gitlab = "GitLab", github = "GitHub"
        /// 화면과 오류 문구에서 부르는 인증 값의 이름
        var secret: String { self == .gerrit ? "HTTP 비밀번호" : "토큰" }
        /// 토큰을 만들 때 선택할 권한. 서비스 화면에서 찾아야 하므로 이름을 그대로 적는다. Gerrit의 HTTP 비밀번호에는 권한 선택이 없다.
        var permissions: [(use:String,scopes:[String])] {
            switch self {
            case .gerrit: []
            case .gitlab: [("리뷰 보기",["read_api","read_repository"]),("답글과 승인까지",["api","read_repository"])]
            case .github: [("리뷰 보기",["Contents · Read-only","Pull requests · Read-only"]),("답글과 승인까지",["Contents · Read-only","Pull requests · Read and write"])]
            }
        }
    }
    static let storage = "orch.repositories.v1"
    var id = UUID()
    var name = "", kind = Kind.gitlab, address = "", username = ""
    /// 토큰 없이 SSH로 fetch만 한다. 이때 MR·PR의 상태는 조회하지 않는다.
    var ssh = false
    var account = "", error = ""
    /// 키체인의 항목 이름
    var origin: String { "repository:\(id)" }
    var base: String { var text = address; while text.hasSuffix("/") { text.removeLast() }; return text }
    var host: String { URLComponents(string:address)?.host?.lowercased() ?? "" }
    private var api: String {
        switch kind {
        case .gerrit: return base + "/a"
        case .gitlab: return base + "/api/v4"
        case .github: return host == "github.com" ? "https://api.github.com" : base + "/api/v3"
        }
    }
    func validate() throws {
        guard !address.isEmpty else { throw PaneError("저장소 서비스의 주소를 입력해 주세요.") }
        try AgentAPI.validate(server:address)
        guard !username.utf8.contains(where:{ $0 <= 32 || $0 == 127 || $0 == UInt8(ascii:":") }) else { throw PaneError("사용자 이름을 확인해 주세요.") }
        guard kind != .gerrit || ssh || !username.isEmpty else { throw PaneError("Gerrit의 사용자 이름을 입력해 주세요.") }
    }
    private func check(_ token:String) throws {
        guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw PaneError("연동의 \(kind.secret) 값을 확인해 주세요.") }
    }
    private func basic(_ token:String) -> String {
        let user = username.isEmpty ? (kind == .github ? "x-access-token" : "oauth2") : username
        return "Basic " + Data("\(user):\(token)".utf8).base64EncodedString()
    }
    /// 원격 주소의 scheme, 호스트, 포트가 이 연동의 서버와 모두 같은지. 적지 않은 포트는 기본 포트로 본다.
    func serves(_ url:String) -> Bool {
        func server(_ text:String) -> [String]? {
            guard let parts = URLComponents(string:text), let scheme = parts.scheme?.lowercased(), let port = parts.port ?? ["https":443,"http":80][scheme], let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
            return [scheme,host,String(port)]
        }
        return server(url).map { $0 == server(address) } ?? false
    }
    /// 이 연동의 주소로 보내는 HTTPS fetch에만 적용되는 Git 설정. 프로세스 인자에 토큰이 보이지 않도록 환경 변수로 전달한다.
    func gitConfig(_ token:String) throws -> [(String,String)] {
        try validate(); try check(token)
        guard let parts = URLComponents(string:address), let scheme = parts.scheme, let host = parts.host else { return [] }
        let server = "\(scheme)://\(host)" + (parts.port.map { ":\($0)" } ?? "") + "/"
        // redirect를 따라가면 Git이 새 주소에도 같은 헤더를 보내므로 막는다.
        // http는 이 Mac의 주소에만 쓸 수 있으므로 프록시를 거치지 않게 한다.
        return [("http.\(server).extraHeader","Authorization: " + basic(token)),("http.followRedirects","false"),("credential.helper","")] + (scheme.lowercased() == "http" ? [("http.\(server).proxy","")] : [])
    }
    /// 요청 하나를 보낸다. 조회와 쓰기에 같은 인증 헤더, 제한 시간, redirect 차단, 응답 크기 제한을 적용하고 다시 시도하지 않는다.
    func call(_ method:String,_ path:String,query:[URLQueryItem] = [],body:Data? = nil,token:String,timeout:Double = 12) async throws -> (status:Int,data:Data) {
        try validate(); try check(token)
        // GraphQL의 주소는 REST의 버전 경로 아래에 있지 않다.
        let root = path == "/graphql" && host != "github.com" ? base + "/api" : api
        guard var parts = URLComponents(string:root + path) else { throw PaneError("저장소 서비스의 주소를 확인해 주세요.") }
        // 서버는 주소의 +를 빈칸으로 읽는다.
        if !query.isEmpty { parts.queryItems = query; parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B") }
        guard let url = parts.url else { throw PaneError("저장소 서비스의 주소를 확인해 주세요.") }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:timeout)
        request.httpMethod = method
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        if let body { request.httpBody = body; request.setValue("application/json; charset=UTF-8",forHTTPHeaderField:"Content-Type") }
        switch kind {
        case .gerrit: request.setValue(basic(token),forHTTPHeaderField:"Authorization")
        case .gitlab: request.setValue(token,forHTTPHeaderField:"PRIVATE-TOKEN")
        case .github:
            request.setValue("Bearer " + token,forHTTPHeaderField:"Authorization")
            request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept"); request.setValue("2022-11-28",forHTTPHeaderField:"X-GitHub-Api-Version")
        }
        let config = URLSessionConfiguration.ephemeral; config.timeoutIntervalForResource = timeout * 3
        if url.scheme?.lowercased() == "http" { config.connectionProxyDictionary = [:] }   // 이 Mac으로 보내는 토큰이 프록시를 거치지 않게 한다.
        // redirect는 따라가지 않으므로 인증 헤더가 다른 호스트로 나가지 않는다.
        let session = URLSession(configuration:config,delegate:AgentAPI.NoRedirect(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes,response) = try await session.bytes(for:request)
            guard let status = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > Self.limit { throw ServiceError(status:status,message:"\(kind.rawValue)의 응답이 너무 커서 읽지 못했습니다.") }
            }
            return (status,data)
        } catch let error as URLError {
            // 서버에 연결하기 전에 실패한 요청만 전송되지 않았다고 볼 수 있다.
            let unsent: [URLError.Code] = [.cannotConnectToHost,.cannotFindHost,.dnsLookupFailed,.serverCertificateUntrusted,.serverCertificateHasBadDate,.serverCertificateHasUnknownRoot,.serverCertificateNotYetValid]
            throw ServiceError(status:unsent.contains(error.code) ? -1 : 0,message:"\(kind.rawValue) 서버에 연결하지 못했습니다. 주소와 네트워크를 확인해 주세요.")
        }
    }
    static let limit = 10_000_000
    static func json(_ data:Data) -> Any? {
        // Gerrit은 JSON 앞에 )]}' 한 줄을 붙인다.
        try? JSONSerialization.jsonObject(with:Data(data.starts(with:Data(")]}'".utf8)) ? data.dropFirst(4) : data))
    }
    static func encoded(_ text:String) -> String {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn:"-._~")
        return text.addingPercentEncoding(withAllowedCharacters:allowed) ?? ""
    }
    /// 조회만 한다. 본문은 GraphQL 조회에만 쓴다. 서버에 없는 커밋이면 nil을 반환한다.
    func read(_ path:String,query:[URLQueryItem] = [],body:Data? = nil,token:String) async throws -> Any? {
        let (status,data) = try await call(body == nil ? "GET" : "POST",path,query:query,body:body,token:token)
        func failure(_ message:String) -> ServiceError { ServiceError(status:status,message:message) }
        switch status {
        case 200...299:
            guard let json = Self.json(data) else { throw failure("\(kind.rawValue)의 응답을 읽지 못했습니다. 연동의 종류와 주소를 확인해 주세요.") }
            return json
        case 300...399: throw failure("\(kind.rawValue) 서버가 다른 주소로 연결을 요청했습니다. 연동의 주소와 저장소의 프로젝트 이름을 확인해 주세요.")
        case 401,403: throw failure("\(kind.rawValue)의 \(kind.secret) 및 읽기 권한을 확인해 주세요.")
        case 404 where kind == .gitlab && String(decoding:data,as:UTF8.self).contains("Commit"): return nil
        case 422 where kind == .github: return nil
        case 404: throw failure("\(kind.rawValue)에서 프로젝트를 찾지 못했습니다. 프로젝트 이름과 권한을 확인해 주세요.")
        default: throw failure("\(kind.rawValue)에서 정보를 가져오지 못했습니다. (HTTP \(status))")
        }
    }
    /// 연결 확인. 로그인한 사용자의 이름을 읽는다.
    func verify(_ token:String) async throws -> String {
        guard let user = try await read(kind == .gerrit ? "/accounts/self" : "/user",token:token) as? [String:Any],
              let name = ["username","login","name"].compactMap({ user[$0] as? String }).first ?? (user["_account_id"] as? Int).map(String.init) else {
            throw PaneError("\(kind.rawValue)의 사용자 정보를 읽지 못했습니다. 연동의 종류와 주소를 확인해 주세요.")
        }
        return name
    }
    /// 대상 브랜치로 merge된 MR·PR·Change에 연결된 커밋
    fileprivate func merged(_ commits:[Repository.Commit],project:String,target:String,token:String,root:URL) async throws -> Set<String> {
        var found = Set<String>()
        for commit in commits {
            try Task.checkCancellation()
            if kind == .gerrit {
                guard let change = commit.change, let rows = try await read("/changes/",query:[URLQueryItem(name:"q",value:"change:" + change),URLQueryItem(name:"o",value:"ALL_REVISIONS")],token:token) as? [[String:Any]] else { continue }
                // 올리지 않은 amend도 Change-Id가 같으므로, 이 커밋이 그 변경의 패치 세트로 올라간 적이 있어야 한다.
                if rows.contains(where:{ $0["status"] as? String == "MERGED" && $0["project"] as? String == project && $0["branch"] as? String == target && commit.precedes(Self.date($0["submitted"])) && ($0["revisions"] as? [String:Any])?[commit.sha] != nil }) { found.insert(commit.sha) }
                continue
            }
            let path = kind == .gitlab ? "/projects/\(Self.encoded(project))/repository/commits/\(commit.sha)/merge_requests"
                : "/repos/\(project.split(separator:"/").map { Self.encoded(String($0)) }.joined(separator:"/"))/commits/\(commit.sha)/pulls"
            guard let rows = try await read(path,query:[URLQueryItem(name:"per_page",value:"100")],token:token) as? [[String:Any]] else { continue }
            let matched = rows.contains { row in
                let base = row["base"] as? [String:Any], head = row["head"] as? [String:Any]
                let done = kind == .gitlab ? row["state"] as? String == "merged" && row["target_branch"] as? String == target : row["merged_at"] is String && base?["ref"] as? String == target
                // merge한 뒤 같은 브랜치에 추가한 커밋은 MR·PR의 마지막 커밋보다 뒤에 있으므로 제외한다.
                guard done, let tip = (kind == .gitlab ? row["sha"] : head?["sha"]) as? String, let last = Repository.commit(root,tip) else { return done }
                return (try? Worktree.git(root,["rev-list","--max-count=1",commit.sha,"--not",last,"--"])) == ""
            }
            if matched { found.insert(commit.sha) }
        }
        return found
    }
    static func date(_ value:Any?) -> Int? {
        let format = DateFormatter(); format.locale = Locale(identifier:"en_US_POSIX"); format.timeZone = TimeZone(identifier:"UTC"); format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return (value as? String).flatMap { format.date(from:String($0.prefix(19))) }.map { Int($0.timeIntervalSince1970) }
    }
    static func load() -> [Integration] { restore([Integration].self,key:storage).value ?? [] }
}

/// 저장소 서비스가 요청을 거절했거나 응답하지 않은 이유. `status`는 HTTP 상태이고, 연결하지 못했으면 -1, 요청을 보낸 뒤 응답을 받지 못했으면 0이다.
struct ServiceError: LocalizedError { let status: Int, message: String; var errorDescription: String? { message } }

/// 프로젝트가 사용할 저장소. 값이 없는 항목은 소스 폴더의 Git 설정에서 읽은 값을 사용한다.
struct RepositoryLink: Codable, Equatable, Sendable {
    var integration: UUID?
    var remote: String?
    var project: String?
    var target: String?
    var valid: Bool { [remote,target].allSatisfy { $0.map(Repository.safe) ?? true } }
}

/// 스토리의 커밋이 대상 브랜치에 들어갔는지 확인한 결과
struct MergeCheck: Codable, Equatable, Sendable {
    /// 순서대로: 모두 merge됨, 일부만 merge됨, merge되지 않음, 커밋하지 않은 변경 있음, 스토리의 커밋 없음, 확인 실패
    enum State: String, Codable, Sendable { case merged, partial, unmerged, dirty, empty, failed }
    var state: State
    var date = Date()
    var target = ""
    var merged = 0, total = 0
    var note: String?
    var tip: String?
    /// 비교한 대상 브랜치의 커밋. 서버의 MR·PR 상태로 판정한 결과에는 없다.
    var seen: String?
    /// 커밋의 내용까지 비교한 결과인지. 내용이 다른데 Change-Id만 보고 인정한 커밋이 있으면 false이고, 이 값이 없던 버전의 결과는 nil이다.
    var exact: Bool?
    /// 완료한 뒤 대상 브랜치가 바뀌었으면 지금의 대상 브랜치. `target`은 완료할 때의 대상으로 남는다.
    var changed: String?
    var changeNote: String? { changed.map { "완료한 뒤에 바뀐 지금의 대상 브랜치: \($0). 진행 중으로 되돌리면 이 브랜치를 기준으로 다시 확인합니다." } }
    var summary: String {
        switch state {
        case .merged: return "\(target)에 merge됨"
        case .partial: return "커밋 \(total)개 중 \(merged)개만 \(target)에 merge됨"
        case .unmerged: return "\(target)에 아직 merge되지 않음 · 커밋 \(total)개"
        case .dirty: return "커밋하지 않은 변경 있음" + (note.map { " · " + $0 } ?? "")
        case .empty: return note ?? "스토리에서 만든 커밋 없음"
        case .failed: return "merge 확인 실패 · " + (note ?? "")
        }
    }
    var checkedAt: String { "마지막 확인 " + date.formatted(date:Calendar.current.isDateInToday(date) ? .omitted : .numeric,time:.shortened) }
}

extension Feature {
    /// 진행 중일 때는 코드 변경이 없거나 저장소가 연결되지 않아 확인 창 없이 완료로 옮길 수 있는지, 완료한 뒤에는 되돌릴 수 있는지
    func movable(connected:Bool) -> Bool {
        // merge가 확인되어 자동으로 완료된 스토리는 저장소 연결을 지워도 되돌리지 않는다. 완료한 뒤 대상 브랜치가 바뀌었을 때만 사용자가 되돌릴 수 있다.
        completedAt != nil ? mergedTip == nil || mergeCheck?.changed != nil : !connected || workPath == nil || mergeCheck?.state == .empty
    }
    /// merge가 확인되어 완료된 스토리의 완료할 때 대상 브랜치. 진행 중이거나 사용자가 직접 완료로 옮겼으면 nil이다.
    var mergedTarget: String? { completedAt == nil || mergedTip == nil ? nil : mergeCheck?.target.nonEmpty }
    /// 완료로 옮기기 전에 확인 창에서 알리는 내용
    var completeNotice:String {
        if completedAt != nil { return "그동안 merge가 확인되어 완료로 옮겼습니다." }
        let result = mergeCheck.map { "\($0.summary) (\($0.checkedAt))" } ?? "아직 확인하지 않음"
        return "커밋이 모두 merge되었는지 Orch가 확인하지 못했습니다.\n확인 결과: \(result)\n\n완료로 옮기면 merge가 확인되기 전에는 확인 결과가 바뀌어도 진행 중으로 되돌아오지 않습니다. 필요하면 ‘진행 중으로 되돌리기’를 눌러 주세요."
    }
    /// 확인 결과를 반영한다. 확인에 실패하면 완료 여부를 바꾸지 않는다. 사용자가 직접 완료한 스토리(`mergedTip`이 없음)는 되돌리지 않는다.
    mutating func accept(_ outcome:Repository.Outcome) {
        mergeCheck = outcome.check
        if baseCommit == nil { baseCommit = outcome.base }
        switch outcome.check.state {
        case .merged where step == 7:
            if completedAt != nil && mergedTip == nil { history.append("merge 확인 · " + outcome.check.summary) }
            complete(outcome.check.summary); mergedTip = outcome.check.tip
        case .dirty, .unmerged, .partial: if mergedTip != nil { reactivate(outcome.check.summary) }
        default: break
        }
    }
}

enum Repository {
    typealias Secret = @Sendable (Integration) async throws -> String?
    struct Outcome: Sendable { let check: MergeCheck, base: String? }
    struct Commit: Equatable, Sendable {
        let sha: String, date: Int, change: String?
        /// merge한 뒤에 다시 만든 커밋이면 Change-Id가 같아도 내용이 들어갔다고 볼 수 없다. 서버와의 시각 차이는 1분까지 허용한다.
        func precedes(_ merged:Int?) -> Bool { merged.map { $0 + 60 >= date } ?? false }
    }
    struct Info: Equatable, Sendable { var remotes = [String](), remote: String?, host = "", project = "", target = "" }

    /// 원격과 브랜치의 이름으로 쓸 수 있는지. Git의 옵션이나 특수한 표현으로 해석될 수 있는 값은 거부한다.
    static func safe(_ name:String) -> Bool {
        !name.isEmpty && name.utf8.count <= 200 && name != "@" && !["-","/"].contains(where:name.hasPrefix) && !["/","."].contains(where:name.hasSuffix) &&
            !["..","//","@{"].contains(where:name.contains) && !name.unicodeScalars.contains { $0.value <= 32 || $0.value == 127 || " ~^:?*[\\".unicodeScalars.contains($0) } &&
            name.split(separator:"/").allSatisfy { !$0.hasPrefix(".") && !$0.hasSuffix(".lock") }
    }
    static func commit(_ root:URL,_ name:String) -> String? {
        guard !name.hasPrefix("-") else { return nil }
        let text = try? Worktree.git(root,["rev-parse","--verify","--quiet",name + "^{commit}"]).trimmingCharacters(in:.newlines)
        return text?.isEmpty == false ? text : nil
    }
    private static func lines(_ root:URL,_ args:[String]) throws -> [String] { try Worktree.git(root,args,limit:50_000_000).split(separator:"\n").map(String.init) }
    /// 원격 주소에서 호스트와 프로젝트 이름을 읽는다. 주소에 들어 있는 로그인 정보는 버린다.
    static func parse(_ url:String) -> (host:String,project:String)? {
        var host = "", path = ""
        if url.contains("://") {
            guard let parts = URLComponents(string:url), let name = parts.host, !name.isEmpty else { return nil }
            host = name; path = parts.path
        } else {
            guard let colon = url.firstIndex(of:":"), !url[..<colon].contains("/") else { return nil }
            host = String(url[..<colon].split(separator:"@").last ?? ""); path = String(url[url.index(after:colon)...])
        }
        path = path.trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        return (host.lowercased(),path.hasSuffix(".git") ? String(path.dropLast(4)) : path)
    }
    private static func line(_ source:URL,_ args:[String]) -> String { ((try? Worktree.git(source,args)) ?? "").trimmingCharacters(in:.whitespacesAndNewlines) }
    /// 소스 폴더의 현재 브랜치. 원격 브랜치를 따라가면 그 이름을 쓴다. 스토리를 시작할 때 한 번만 읽어서 저장한다.
    static func branch(_ source:URL) -> String? {
        let current = line(source,["branch","--show-current"])
        guard !current.isEmpty else { return nil }
        let remote = line(source,["config","--get","branch.\(current).remote"]), merge = line(source,["config","--get","branch.\(current).merge"])
        return !["","."].contains(remote) && merge.hasPrefix("refs/heads/") ? String(merge.dropFirst(11)) : current
    }
    /// 소스 폴더에서 다른 브랜치를 checkout해도 결과가 바뀌지 않아야 하므로 현재 브랜치는 사용하지 않는다. `branch`는 스토리를 시작할 때의 브랜치이다.
    static func detect(_ source:URL,_ link:RepositoryLink?,branch:String? = nil) throws -> Info {
        func line(_ args:[String]) -> String { Self.line(source,args) }
        var info = Info(remotes:try lines(source,["remote"]).filter(safe))
        if let name = link?.remote {
            guard info.remotes.contains(name) else { throw PaneError("원격 저장소 ‘\(name)’을 찾지 못했습니다. 프로젝트 설정의 저장소 탭을 확인해 주세요.") }
            info.remote = name
        } else { info.remote = info.remotes.contains("origin") ? "origin" : info.remotes.first }
        if let remote = info.remote {
            let head = line(["symbolic-ref","--quiet","refs/remotes/\(remote)/HEAD"]), prefix = "refs/remotes/\(remote)/"
            if head.hasPrefix(prefix) { info.target = String(head.dropFirst(prefix.count)) }
            if let parts = parse(line(["remote","get-url","--",remote])) { info.host = parts.host; info.project = parts.project }
        }
        if info.target.isEmpty { info.target = branch ?? "" }
        if let target = link?.target { info.target = target }
        return info
    }
    /// 직접 고른 연동이 없으면 원격 주소와 호스트가 같은 연동을 사용한다.
    static func matched(_ all:[Integration],_ link:RepositoryLink?,_ info:Info) -> Integration? {
        all.first { $0.id == link?.integration } ?? all.first { !info.host.isEmpty && $0.host == info.host }
    }
    static func project(_ info:Info,_ integration:Integration?) -> String {
        guard let integration else { return info.project }
        var name = info.project
        if let path = URLComponents(string:integration.base)?.path.trimmingCharacters(in:CharacterSet(charactersIn:"/")), !path.isEmpty, name.hasPrefix(path + "/") { name = String(name.dropFirst(path.count + 1)) }
        return integration.kind == .gerrit && name.hasPrefix("a/") ? String(name.dropFirst(2)) : name
    }

    // MARK: 원격 저장소

    /// 네트워크를 사용하는 Git 명령. 시간 제한을 넘기면 Git이 실행한 ssh와 원격 도우미까지 종료한다.
    private static func network(_ root:URL,_ args:[String],config:[(String,String)],timeout:Double) async throws -> String {
        let user = ProcessInfo.processInfo.environment
        var env = ["PATH":"/usr/bin:/bin","LC_ALL":"C","GIT_TERMINAL_PROMPT":"0","GIT_ASKPASS":"","HOME":FileManager.default.homeDirectoryForCurrentUser.path]
        env["SSH_AUTH_SOCK"] = user["SSH_AUTH_SOCK"]
        let ssh = try await launch(root,["config","--get","core.sshCommand"],env:env,timeout:10).output.trimmingCharacters(in:.whitespacesAndNewlines)
        env["GIT_SSH_COMMAND"] = (ssh.isEmpty ? "ssh" : ssh) + " -o BatchMode=yes -o ConnectTimeout=10 -o ControlMaster=no"
        env["GIT_CONFIG_COUNT"] = String(config.count)
        for (i,item) in config.enumerated() { env["GIT_CONFIG_KEY_\(i)"] = item.0; env["GIT_CONFIG_VALUE_\(i)"] = item.1 }
        let (status,output) = try await launch(root,args,env:env,timeout:timeout)
        guard status == 0 else { throw PaneError(reason(output)) }
        return output
    }
    private static func launch(_ root:URL,_ args:[String],env:[String:String],timeout:Double) async throws -> (status:Int32,output:String) {
        let fm = FileManager.default, p = Process(), file = fm.temporaryDirectory.appendingPathComponent("orch-git-\(UUID().uuidString)")
        guard fm.createFile(atPath:file.path,contents:nil,attributes:[.posixPermissions:0o600]) else { throw PaneError("임시 파일을 만들지 못했습니다.") }
        defer { try? fm.removeItem(at:file) }
        let writer = try FileHandle(forWritingTo:file)
        defer { try? writer.close() }
        p.executableURL = URL(fileURLWithPath:"/usr/bin/git")
        p.arguments = ["-c","core.hooksPath=/dev/null","-c","core.fsmonitor=false","-c","gc.auto=0","-c","maintenance.auto=false","-c","credential.interactive=false","-C",root.path] + args
        p.environment = env; p.standardInput = FileHandle.nullDevice; p.standardOutput = writer; p.standardError = writer
        try p.run()
        let pid = p.processIdentifier, group = getpgid(pid) == pid ? -pid : pid, start = Date()
        while p.isRunning {
            if Task.isCancelled || Date().timeIntervalSince(start) > timeout {
                kill(group,SIGTERM)
                await Task.detached { try? await Task.sleep(nanoseconds:300_000_000) }.value
                kill(group,SIGKILL)
                throw Task.isCancelled ? CancellationError() : PaneError("원격 저장소가 \(Int(timeout))초 안에 응답하지 않아 중단했습니다. 네트워크를 확인해 주세요.")
            }
            try? await Task.sleep(nanoseconds:30_000_000)
        }
        return (p.terminationStatus,String(decoding:try Data(contentsOf:file).prefix(1_000_000),as:UTF8.self))
    }
    /// Git의 출력에는 로그인 정보가 든 주소가 있을 수 있으므로 그대로 보여 주지 않고 원인만 분류한다.
    static func reason(_ output:String) -> String {
        func has(_ words:String...) -> Bool { words.contains { output.localizedCaseInsensitiveContains($0) } }
        if has("couldn't find remote ref") { return "원격 저장소에서 대상 브랜치를 찾지 못했습니다. 프로젝트 설정의 저장소 탭을 확인해 주세요." }
        if has("Host key verification failed") { return "SSH 서버의 호스트 키를 확인하지 못했습니다. 터미널에서 한 번 연결해 호스트 키를 등록해 주세요." }
        if output.range(of:#"returned error: 30\d"#,options:.regularExpression) != nil { return "원격 저장소의 주소가 바뀌었습니다. 소스 폴더의 원격 주소를 최종 주소로 바꿔 주세요. (예: 끝에 .git 추가)" }
        if has("Permission denied","Authentication failed","could not read Username","could not read Password","returned error: 401","returned error: 403") { return "원격 저장소에 로그인하지 못했습니다. SSH 키나 연동의 인증 정보를 확인해 주세요." }
        if has("Could not resolve host","Connection refused","timed out","Couldn't connect","Failed to connect","No route to host","Network is unreachable","Connection closed","Connection reset") { return "원격 저장소에 연결하지 못했습니다. 네트워크와 원격 주소를 확인해 주세요." }
        if has("not found","does not appear to be a git repository","does not exist") { return "원격 저장소를 찾지 못했습니다. 소스 폴더의 원격 주소와 권한을 확인해 주세요." }
        return "원격 저장소의 내용을 가져오지 못했습니다. 터미널에서 git fetch가 되는지 확인해 주세요."
    }
    /// 원격이 연동과 다른 서버이면 비워 두어 사용자의 Git 인증을 그대로 사용한다.
    fileprivate static func config(_ source:URL,_ remote:String,_ integration:Integration?,_ secret:Secret) async throws -> [(String,String)] {
        guard let integration, !integration.ssh, let url = try lines(source,["remote","get-url","--",remote]).first, integration.serves(url),
              let token = try await secret(integration) else { return [] }
        return try integration.gitConfig(token)
    }
    /// 대상 브랜치만 refs/orch/ 아래의 전용 ref로 가져온다. 사용자의 브랜치, 원격 추적 브랜치, 태그, FETCH_HEAD는 바꾸지 않는다.
    static func fetch(_ source:URL,remote:String,target:String,integration:Integration?,timeout:Double = 60,secret:Secret) async throws -> String {
        guard safe(remote), safe(target) else { throw PaneError("원격 저장소와 대상 브랜치의 이름을 확인해 주세요.") }
        let ref = tracking(remote,target)
        _ = try await network(source,["fetch","--quiet","--refmap=","--no-tags","--no-write-fetch-head","--no-recurse-submodules","--no-auto-maintenance","--no-prune","--",remote,"+refs/heads/\(target):\(ref)"],
            config:config(source,remote,integration,secret),timeout:timeout)
        return ref
    }
    /// 대상 브랜치가 원격 저장소에 있는지만 조회한다.
    static func probe(_ source:URL,remote:String,target:String,integration:Integration?,timeout:Double = 60,secret:Secret) async throws {
        guard safe(remote), safe(target) else { throw PaneError("원격 저장소와 대상 브랜치의 이름을 확인해 주세요.") }
        let list = try await network(source,["ls-remote","--","\(remote)","refs/heads/\(target)"],config:config(source,remote,integration,secret),timeout:timeout)
        guard list.contains("\trefs/heads/\(target)") else { throw PaneError(reason("couldn't find remote ref")) }
    }
    static func tracking(_ remote:String,_ target:String) -> String {
        // 이름에 /가 있으면 a와 a/b처럼 서로 만들 수 없는 ref가 생길 수 있어 한 단계로 바꾼다.
        "refs/orch/target/" + (remote + "/" + target).replacingOccurrences(of:"%",with:"%25").replacingOccurrences(of:"/",with:"%2F")
    }

    // MARK: merge 판정

    // 저장소의 log.*, diff.* 설정이 출력을 바꾸지 않도록 직접 지정한다.
    private static let log = ["log","--no-show-signature","--no-follow","--root"]
    private static let patch = ["-p","-U3","--inter-hunk-context=0","--diff-algorithm=myers","--src-prefix=a/","--dst-prefix=b/","--binary","--full-index","--no-renames","--no-ext-diff","--no-textconv","--no-color","--no-relative","--submodule=short","--ignore-submodules=none"]
    /// 들여쓰기만 다른 변경도 구분한다. 이 옵션이 없는 Git에서는 공백을 무시하고 비교한다.
    private static let compare: String = {
        let p = Process(); p.executableURL = URL(fileURLWithPath:"/usr/bin/git"); p.arguments = ["patch-id","--verbatim"]; p.environment = ["PATH":"/usr/bin:/bin"]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "--stable" }
        p.waitUntilExit(); return p.terminationStatus == 0 ? "--verbatim" : "--stable"
    }()
    /// Git 명령이 출력한 patch를 `git patch-id`로 바로 넘긴다. 결과는 [커밋: patch-id]이고 커밋이 없는 diff의 키는 0이다.
    private static func patches(_ root:URL,_ args:[String]) throws -> [String:String] {
        func process(_ args:[String]) -> Process {
            let p = Process(); p.executableURL = URL(fileURLWithPath:"/usr/bin/git"); p.arguments = ["-C",root.path] + args
            p.environment = ["PATH":"/usr/bin:/bin","GIT_TERMINAL_PROMPT":"0","LC_ALL":"C"]; p.standardError = FileHandle.nullDevice; return p
        }
        let first = process(args), second = process(["patch-id",compare]), middle = Pipe(), result = Pipe()
        first.standardInput = FileHandle.nullDevice; first.standardOutput = middle; second.standardInput = middle; second.standardOutput = result
        try first.run()
        do { try second.run() } catch { first.terminate(); throw error }
        try? middle.fileHandleForWriting.close(); try? middle.fileHandleForReading.close()
        let data = result.fileHandleForReading.readDataToEndOfFile()
        first.waitUntilExit(); second.waitUntilExit()
        guard first.terminationStatus == 0, second.terminationStatus == 0 else { throw PaneError("커밋의 변경 내용을 비교하지 못했습니다.") }
        return Dictionary(String(decoding:data,as:UTF8.self).split(separator:"\n").compactMap { line in
            let parts = line.split(separator:" ").map(String.init); return parts.count == 2 ? (parts[1],parts[0]) : nil
        }) { $1 }
    }
    /// `tip`의 커밋 중 아직 대상 브랜치에서 찾지 못한 커밋(오래된 순서)과 스토리의 전체 커밋 수.
    /// 대상 브랜치에서 가져온 커밋은 조상이므로 남지 않고, 스토리에서 만든 커밋이 없으면 전체 커밋 수가 0이다.
    /// 커밋이 모두 대상 브랜치에 있지만 스토리에서 만들었다는 기록이 없으면 `unrecorded`가 true이다.
    /// 대상 브랜치에 Change-Id만 같고 내용이 다른 커밋이 있을 때, `asks`이면 서버에 물어볼 수 있도록 남겨 두고 아니면 이 Mac의 기록으로 판정한다. 남겨 둔 커밋은 `unsure`이고, 그렇게 인정한 커밋이 있으면 `exact`가 false이다.
    static func judge(_ root:URL,tip:String,base:String?,settled:String? = nil,own:Set<String>,targets:[String],asks:Bool) throws -> (pending:[Commit],total:Int,unrecorded:Bool,exact:Bool,unsure:Set<String>) {
        let from = try base ?? lines(root,["merge-base",tip,targets[0]]).first
        let known = [from,settled].compactMap { $0 }
        // 변경이 없는 커밋은 merge할 내용이 없으므로 제외한다.
        func list(_ flags:[String],_ except:[String]) throws -> [String] {
            var args: [String] = ["rev-list","--topo-order","--reverse","--full-history"]
            args += flags; args += [tip,"--not"]; args += known; args += except; args += ["--","."]
            return try lines(root,args)
        }
        let merges = Set(try list(["--merges"],targets))
        var pending = try list([],targets).filter { sha in
            // 자동으로 합쳐진 merge 커밋에는 고유한 내용이 없다. 충돌을 직접 고친 merge 커밋만 남긴다.
            try !merges.contains(sha) || !Worktree.git(root,["diff-tree","--cc","-p","--no-commit-id",sha],limit:1_000_000).isEmpty
        }
        let all = Set(try list(["--no-merges"],[]))
        var mine = all.intersection(own).union(pending)
        let unrecorded = mine.isEmpty && (base == nil || !all.isEmpty)
        // ponytail: 커밋 200개, 대상 브랜치의 관련 커밋 500개까지만 내용을 비교한다. 넘으면 조상 여부와 연동 API로만 판정한다.
        guard !pending.isEmpty, pending.count <= 200 else { return (pending.map { Commit(sha:$0,date:0,change:nil) },mine.count,unrecorded,true,[]) }
        var range: [String] = targets; range.append("--not"); if let from { range.append(from) }
        func commits(_ args:[String]) throws -> [Commit] {
            try lines(root,log + ["--no-patch","--format=%H %ct %(trailers:key=Change-Id,valueonly,unfold,separator=%x2C)"] + args).compactMap { line -> Commit? in
                let parts: [String] = line.split(separator:" ",maxSplits:2).map(String.init)
                guard let sha = parts.first, sha.range(of:"^[0-9a-f]{40,64}$",options:.regularExpression) != nil else { return nil }
                let last: String = parts.count > 2 ? String(parts[2].split(separator:",").last ?? "") : ""
                let valid = last.range(of:"^I[0-9a-f]{40}$",options:.regularExpression) != nil
                return Commit(sha:sha,date:parts.count > 1 ? Int(parts[1]) ?? 0 : 0,change:valid ? last : nil)
            }
        }
        let details = Dictionary(try commits(["--no-walk=unsorted"] + pending + ["--"]).map { ($0.sha,$0) }) { $1 }
        // 대상 브랜치에서 되돌린 변경을 다시 커밋했을 수 있으므로, 스토리 커밋보다 먼저 있던 대상 커밋은 그 커밋이 merge된 것으로 보지 않는다.
        func landed(_ sha:String,_ found:[String]?) throws -> Bool { try (found ?? []).contains { try !lines(root,["rev-list","--max-count=1",$0,"--not",sha,"--"]).isEmpty } }
        var unsure = Set<String>(), exact = true
        if details.values.contains(where:{ $0.change != nil }) {
            var rows = [String:[Commit]](), same = [String:[String]]()
            for row in try commits(["--max-count=5000"] + range + ["--"]) { if let change = row.change { rows[change,default:[]].append(row) } }
            for sha in pending {
                guard let row = details[sha], let change = row.change else { continue }
                let found = try (rows[change] ?? []).filter { try row.precedes($0.date) && landed(sha,[$0.sha]) }
                if !found.isEmpty { same[sha] = found.map(\.sha) }
            }
            if !same.isEmpty {
                // amend하기 전의 커밋이 그대로 들어갔으면 지금 커밋의 수정은 올라가지 않은 것이다.
                let changes = Set(same.keys.compactMap { details[$0]?.change })
                let older = asks || own.isEmpty ? [] : try commits(["--no-walk=unsorted","--ignore-missing"] + own + ["--"]).filter { $0.change.map(changes.contains) == true }
                let ids = try patches(root,log + ["--format=commit %H"] + patch + ["--no-walk=unsorted"] + Set(same.keys).union(same.values.joined()).union(older.map(\.sha)) + ["--"])
                for (sha,found) in same {
                    let contents = Set(found.compactMap { ids[$0] })
                    func matches(_ sha:String) -> Bool { ids[sha].map(contents.contains) == true }
                    if matches(sha) { continue }
                    // ponytail: 물어볼 서버가 없으면, merge할 때 서버에서 내용까지 바뀐 커밋과 올리지 않은 amend를 구분할 수 없어 merge된 것으로 본다. HTTP 연동이 있으면 패치 세트로 구분한다.
                    if asks || older.contains(where:{ $0.sha != sha && $0.change == details[sha]?.change && matches($0.sha) }) { unsure.insert(sha) } else { exact = false }
                }
                pending.removeAll { same[$0] != nil && !unsure.contains($0) }
            }
        }
        if !pending.isEmpty {
            // 비교할 구간의 전체 변경. 변경된 파일이 없으면 nil이다.
            func file(_ args:[String]) throws -> String? {
                try Worktree.git(root,["diff-tree","-r","-z","--name-only","--no-renames","--ignore-submodules=none"] + args,limit:50_000_000).split(separator:"\u{0}").first.map { ":(literal)" + $0 }
            }
            func whole(_ start:String,_ end:String) throws -> String? { try patches(root,["diff-tree"] + patch + [start,end]).values.first }
            // 여러 커밋을 squash한 경우: 대상 브랜치에서 갈라진 뒤 어느 커밋까지의 전체 변경이 커밋 하나로 들어갔으면 그 커밋까지 merge된 것이다.
            let spans = try pending.suffix(20).reversed().compactMap { sha in try lines(root,["merge-base",sha,targets[0]]).first.map { (start:$0,end:sha) } }
            // 같은 변경이면 같은 파일을 고쳤으므로, 커밋이나 구간마다 파일 하나씩만 골라 비교할 대상을 줄인다.
            var paths = Set<String>(), theirs = [String:[String]]()
            func search(_ files:[String?]) throws {
                let new = Set(files.compactMap { $0 }).subtracting(paths)
                guard !new.isEmpty else { return }
                paths.formUnion(new)
                var args = log + ["--format=commit %H"] + patch + ["--no-merges","--full-history","--full-diff","--max-count=500"]; args += range; args.append("--"); args += new
                for (sha,id) in try patches(root,args) { theirs[id,default:[]].append(sha) }
            }
            try search(pending.map { try file(["-m","--root","--no-commit-id",$0]) } + spans.map { try file([$0.start,$0.end]) })
            let ours = try patches(root,log + ["--format=commit %H"] + patch + ["--no-walk=unsorted"] + pending + ["--"])
            pending = try pending.filter { sha in try !landed(sha,ours[sha].flatMap { theirs[$0] }) }
            for span in theirs.isEmpty ? [] : spans where pending.contains(span.end) {
                guard let id = try whole(span.start,span.end), try landed(span.end,theirs[id]) else { continue }
                let rest = Set(try lines(root,["rev-list"] + pending + ["--not",span.end,"--"])); pending.removeAll { !rest.contains($0) }
                break
            }
            if let first = pending.first, let last = pending.last, let parent = commit(root,first + "^") {
                if let name = try file([parent,last]) {
                    // 앞의 커밋이 먼저 merge되고 남은 커밋만 squash한 경우
                    try search([name])
                    if let id = try whole(parent,last), try landed(last,theirs[id]) { pending = [] }
                } else if unsure.isEmpty && mine.isSubset(of:pending) {
                    // 서로 되돌려서 남은 변경이 없는 커밋에는 merge할 내용이 없다. 일부나 그 이전 버전이 이미 merge됐으면 그 변경을 되돌린 커밋일 수 있으므로 제외하지 않는다.
                    mine = []; pending = []
                }
            }
        }
        return (pending.map { details[$0] ?? Commit(sha:$0,date:0,change:nil) },mine.count,unrecorded,exact,unsure.intersection(pending))
    }

    private struct Local {
        let root: URL, tip: String, base: String?, files: [String]
        /// 스토리에서 만든 커밋과, 브랜치를 만든 때부터의 기록이 모두 있는지. Git을 여러 번 실행하므로 판정할 때만 읽는다.
        let history: () -> (own:Set<String>,complete:Bool)
    }
    /// 작업 폴더와 브랜치만 보고 알 수 있는 상태. 작업 폴더와 브랜치가 모두 없으면 nil이다.
    private static func inspect(_ story:Feature,_ id:UUID,source:URL) throws -> Local? {
        let branch = "orch/\(id)", folder = story.workPath.map { URL(fileURLWithPath:$0) }.flatMap { FileManager.default.fileExists(atPath:$0.path) ? $0 : nil }
        let root = folder ?? source
        var files = [String]()
        if let folder {
            try Worktree.validate(folder)
            guard try shared(folder) == shared(source) else { throw PaneError("이 \(story.unit)에서 사용하던 Git 저장소와 현재 소스 폴더가 다릅니다.") }
            // Orch가 만든 문서는 제외한다.
            let status = try Worktree.git(folder,["--no-optional-locks","status","--porcelain","-z","--no-renames","--untracked-files=all","--",".",":(exclude,literal)docs/orch-" + id.uuidString.lowercased()],limit:50_000_000)
            files = status.split(separator:"\u{0}").map { String($0.dropFirst(3)) }
        } else { _ = try shared(source) }
        guard let tip = commit(root,"refs/heads/" + branch) else {
            if folder != nil { throw PaneError("\(story.unit)의 브랜치를 읽지 못했습니다.") }
            return nil
        }
        let base = (story.baseCommit ?? Worktree.created(root,branch:branch)).flatMap { commit(root,$0) }
        return Local(root:root,tip:tip,base:base,files:files) { (Worktree.authored(root,branch:branch,worktree:folder != nil) ?? [],folder != nil && Worktree.created(root,branch:branch) != nil) }
    }
    /// 리뷰를 조회할 때 필요한 이 Mac의 정보. 작업 폴더와 브랜치가 모두 없으면 nil이다. 대상 브랜치는 merge를 확인할 때 가져온 것을 쓰고 fetch하지 않는다.
    static func reviewSource(_ story:Feature,config:ProjectConfig,integrations:[Integration]) throws -> ReviewSource? {
        guard let id = story.workID, story.workPath != nil, !config.path.isEmpty, let local = try inspect(story,id,source:URL(fileURLWithPath:config.path)) else { return nil }
        let source = URL(fileURLWithPath:config.path), root = local.root, branch = "orch/\(id)"
        var info = try detect(source,config.repository,branch:story.sourceBranch); let integration = matched(integrations,config.repository,info)
        // 완료된 스토리는 대상 브랜치가 바뀌어도 완료할 때의 대상에 올린 리뷰를 보여 준다.
        if let target = story.mergedTarget { info.target = target }
        let targets = refs(info.remote,info.target).filter { commit(root,$0) != nil }
        let own = local.history().own, base = try local.base ?? targets.first.flatMap { try lines(root,["merge-base",local.tip,$0]).first }
        let done = story.mergeCheck?.state == .merged && story.mergeCheck?.tip == local.tip
        let pending = done || targets.isEmpty ? [] : try judge(root,tip:local.tip,base:local.base,settled:story.completedAt != nil ? story.mergedTip : nil,own:own,targets:targets,asks:integration.map { !$0.ssh } == true).pending.map(\.sha)
        // 내용을 비교하지 않고 완료된 Gerrit 스토리는 다시 비교해서 올리지 않은 수정을 알려 준다. 이 Mac의 대상 브랜치에 같은 Change-Id의 커밋이 없으면 비교할 수 없으므로 알리지 않는다.
        let unsure = done && story.mergeCheck?.exact != true && integration.map { $0.kind == .gerrit && !$0.ssh } == true && !targets.isEmpty ? try judge(root,tip:local.tip,base:local.base,own:own,targets:targets,asks:true).unsure : []
        // 스토리에서 만들지 않은 커밋은 다른 사람이 merge한 커밋이므로 제외한다.
        let all = try base.map { try lines(root,["rev-list","--no-merges","--topo-order",local.tip,"--not",$0,"--"]) } ?? []
        let mine = all.filter { own.contains($0) || pending.contains($0) }, shas = Array(mine.prefix(100).reversed()), format = "--format=%H%x00%ct%x00%s%x00%(trailers:key=Change-Id,valueonly,unfold,separator=%x2C)"
        let commits = shas.isEmpty ? [] : try lines(root,["log","--no-show-signature","--no-patch","--no-walk=unsorted",format] + shas + ["--"]).compactMap { line -> ReviewSource.Entry? in
            let parts = line.split(separator:"\u{0}",omittingEmptySubsequences:false).map(String.init)
            guard parts.count == 4 else { return nil }
            let change = parts[3].split(separator:",").last.map(String.init), valid = change?.range(of:"^I[0-9a-f]{40}$",options:.regularExpression) != nil
            return ReviewSource.Entry(commit:Commit(sha:parts[0],date:Int(parts[1]) ?? 0,change:valid ? change : nil),title:parts[2],merged:!targets.isEmpty && !pending.contains(parts[0]),differs:unsure.contains(parts[0]))
        }
        // amend나 rebase로 바뀌기 전의 커밋. 서버의 MR·PR이 아직 이 커밋을 가리킬 수 있다.
        let old = own.subtracting(all), earlier = old.isEmpty ? [] : try lines(root,["log","--no-show-signature","--no-patch","--no-walk","--ignore-missing","--max-count=10","--format=%H"] + old + ["--"])
        let merge = line(root,["config","--get","branch.\(branch).merge"]), pushed = merge.hasPrefix("refs/heads/") ? String(merge.dropFirst(11)) : branch
        return ReviewSource(root:root,tip:local.tip,commits:commits,cut:mine.count > shas.count,earlier:earlier,branches:Array(Set([branch,pushed])).filter { $0 != info.target }.sorted(),remote:info.remote != nil,
            integration:integration,project:config.repository?.project ?? project(info,integration),target:info.target)
    }
    private static func shared(_ root:URL) throws -> String { try Worktree.git(root,["rev-parse","--path-format=absolute","--git-common-dir"]) }

    /// 이 Mac에 있는 대상 브랜치의 ref. 원격이 있으면 merge를 확인할 때 가져온 것이 먼저이다.
    private static func refs(_ remote:String?,_ target:String) -> [String] { remote.map { [tracking($0,target),"refs/remotes/\($0)/\(target)"] } ?? ["refs/heads/" + target] }

    /// 스토리마다 merge 상태를 확인한다. 같은 저장소의 같은 브랜치는 한 번만 fetch하고, 완료된 스토리는 fetch하지 않는다.
    /// `manual`은 사용자가 요청한 확인이다. 이때는 직접 완료한 스토리를 진행 중일 때처럼 서버까지 확인한다.
    static func check(_ stories:[Feature],configs:[UUID:ProjectConfig],integrations:[Integration],timeout:Double = 60,manual:Bool = false,secret:Secret) async -> [UUID:Outcome] {
        var results = [UUID:Outcome](), fetched = [String:Result<String,Error>]()
        for story in stories {
            guard let id = story.workID, story.workPath != nil, let config = configs[id], !config.path.isEmpty else { continue }
            let source = URL(fileURLWithPath:config.path)
            var base = story.baseCommit
            do {
                let done = story.completedAt != nil && (!manual || story.mergedTip != nil)
                // 완료한 뒤 작업 폴더를 지운 스토리는 완료 상태를 유지한다.
                if done, !FileManager.default.fileExists(atPath:story.workPath!) { continue }
                guard let local = try inspect(story,id,source:source) else {
                    results[id] = Outcome(check:MergeCheck(state:.empty,note:"작업 폴더와 브랜치가 없음"),base:base); continue
                }
                base = local.base
                // 완료한 뒤 대상 브랜치가 바뀌어도 완료를 유지하고 바뀐 대상만 기록한다. 지금 대상을 알 수 없으면 이전 기록을 그대로 둔다.
                let landed = story.mergedTarget, now = landed == nil ? nil : (try? detect(source,config.repository,branch:story.sourceBranch).target)?.nonEmpty
                let changed = now == nil ? story.mergeCheck?.changed : now == landed ? nil : now
                func finish(_ state:MergeCheck.State,_ target:String = "",merged:Int = 0,total:Int = 0,note:String? = nil,seen:String? = nil,tip:String? = nil,exact:Bool? = true) { results[id] = Outcome(check:MergeCheck(state:state,target:target,merged:merged,total:total,note:note ?? (state == .empty && story.part != nil ? "태스크에서 만든 커밋 없음" : nil),tip:tip ?? local.tip,seen:seen,exact:exact,changed:landed != nil && state == .merged ? changed : nil),base:local.base) }
                // 이전에 확인한 커밋 수. 모두 merge됐거나 브랜치가 그대로일 때만 지금도 유효하다.
                let prior = story.mergeCheck.flatMap { $0.total > 0 && ($0.merged == $0.total || $0.tip == local.tip) ? $0 : nil }, merged = prior?.merged ?? 0, total = prior?.total ?? 0
                // 이전 커밋 수를 유지할 때는 그 수를 확인한 때의 브랜치와 대상 브랜치도 유지한다.
                if let first = local.files.first { finish(.dirty,story.mergeCheck?.target ?? "",merged:merged,total:total,note:first + (local.files.count > 1 ? " 외 \(local.files.count-1)개" : ""),seen:story.mergeCheck?.seen,tip:prior?.tip); continue }
                if done, let tip = story.mergedTip, tip == local.tip { finish(.merged,story.mergeCheck?.target ?? "",merged:merged,total:total,seen:story.mergeCheck?.seen,exact:story.mergeCheck?.exact); continue }
                if let base = local.base, try lines(local.root,["rev-list","--max-count=1",local.tip,"--not",base,"--"]).isEmpty { finish(.empty); continue }
                let info = try detect(source,config.repository,branch:story.sourceBranch), integration = matched(integrations,config.repository,info), linked = integration.map { !$0.ssh } == true
                guard safe(info.target), info.target != "orch/\(id)" else { throw PaneError("대상 브랜치를 정하지 못했습니다. 프로젝트 설정의 저장소 탭에서 지정해 주세요.") }
                var targets = refs(info.remote,info.target)
                if done {
                    // 완료할 때의 대상과 지금 대상 중 한 곳에라도 있는 커밋은 가져온 커밋이므로 완료를 되돌리지 않는다.
                    if let landed, landed != info.target { targets = refs(info.remote,landed) + targets }
                    targets = targets.filter { commit(local.root,$0) != nil }
                } else if let remote = info.remote {
                    let key = try shared(source) + tracking(remote,info.target)
                    if fetched[key] == nil {
                        do { fetched[key] = .success(try await fetch(source,remote:remote,target:info.target,integration:integration,timeout:timeout,secret:secret)) }
                        catch { fetched[key] = .failure(error) }
                    }
                    targets = [try fetched[key]!.get()]
                }
                guard let first = targets.first, commit(local.root,first) != nil else { throw PaneError("대상 브랜치 ‘\(info.target)’을 찾지 못했습니다. 프로젝트 설정의 저장소 탭을 확인해 주세요.") }
                // 브랜치와 대상 브랜치가 그대로면 결과도 같다. 아직 merge되지 않았거나 Change-Id만 보고 인정한 커밋을 서버에 물어볼 수 있으면 생략하지 않는다.
                let seen = targets.compactMap { commit(local.root,$0) }.joined(separator:","), asks = !done && linked
                if let last = story.mergeCheck, last.tip == local.tip, last.seen == seen, let exact = last.exact, (exact && [.merged,.empty].contains(last.state)) || (!asks && [.merged,.empty,.partial,.unmerged].contains(last.state)) {
                    finish(last.state,info.target,merged:last.merged,total:last.total,note:last.note,seen:seen,exact:exact); continue
                }
                let history = local.history()
                var (pending,count,unrecorded,exact,_) = try judge(local.root,tip:local.tip,base:local.base,settled:done ? story.mergedTip : nil,own:history.own,targets:targets,asks:linked)
                // 새로 가져온 커밋만 비교했으므로, 완료할 때 내용을 비교하지 않았으면 그 표시를 그대로 둔다.
                if done, pending.isEmpty, story.mergedTip != nil { finish(.merged,landed ?? info.target,merged:merged,total:total,seen:seen,exact:story.mergeCheck?.exact == true ? exact : story.mergeCheck?.exact); continue }
                if unrecorded {
                    // reflog가 만료됐거나 서버의 브랜치에 맞춘 스토리. 이전에 확인한 커밋이 있으면 그 커밋이 merge된 것이다.
                    // 브랜치가 바뀌었으면 대상 브랜치가 같고, 그때 비교한 커밋이 지금도 대상 브랜치에 있어야 한다.
                    let last = story.mergeCheck
                    let valid = try last?.tip == local.tip || last?.target == info.target && (last?.seen ?? "").split(separator:",").map(String.init).allSatisfy { sha in
                        try commit(local.root,sha) != nil && lines(local.root,["rev-list","--max-count=1",sha,"--not"] + targets + ["--"]).isEmpty
                    }
                    if total > 0, valid { finish(.merged,info.target,merged:total,total:total,seen:seen) }
                    else { finish(.empty,info.target,note:history.complete && history.own.isEmpty ? nil : "\(story.unit)에서 만든 커밋의 기록이 없음",seen:seen) }
                    continue
                }
                let asked = asks && !pending.isEmpty
                if asked, let integration {
                    guard let token = try await secret(integration) else { throw PaneError("‘\(integration.name)’ 연동의 \(integration.kind.secret) 값을 다시 입력해 주세요.") }
                    let found = try await integration.merged(Array(pending.suffix(50)),project:config.repository?.project ?? project(info,integration),target:info.target,token:token,root:local.root)
                    pending.removeAll { found.contains($0.sha) }
                }
                finish(count == 0 ? .empty : pending.isEmpty ? .merged : pending.count < count ? .partial : .unmerged,info.target,merged:count-pending.count,total:count,seen:asked ? nil : seen,exact:exact)
            } catch {
                var check = story.mergeCheck ?? MergeCheck(state:.failed)
                check.state = .failed; check.date = Date(); check.note = error.localizedDescription; results[id] = Outcome(check:check,base:base)
            }
        }
        return results
    }
}

// MARK: 앱에서 확인하는 시점

/// `waiting`은 다른 확인이 진행 중일 때 요청된 스토리이다. 진행 중인 확인이 끝나면 이어서 확인한다.
struct MergeRun { var active = false, last = Date.distantPast, waiting = Set<UUID>() }

/// 앱을 시작할 때, 5분마다, 앱을 활성화할 때 확인한다.
struct MergeWatch: ViewModifier {
    let check: () -> Void
    func body(content:Content) -> some View {
        content.task { while !Task.isCancelled { check(); do { try await Task.sleep(for:.seconds(300)) } catch { return } } }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in check() }
    }
}

@MainActor enum RepositorySecrets {
    // 키체인 확인 창이 5분마다 반복해서 뜨지 않도록 앱을 실행하는 동안 결과를 보관한다. "지금 확인"이나 연동 수정으로 다시 읽는다.
    private static var saved = [String:Task<String?,Error>](), loading = [String:Task<String?,Error>](), round = 0
    static func reset() { saved = [:]; round += 1 }
    /// 키체인 확인 창에 답하지 않으면 `limit`초 뒤에 실패한다.
    static func read(_ item:Integration,limit:Double = 60,load:@escaping @Sendable (String) async throws -> Login? = { try await Login.loadDetached(origin:$0) }) async throws -> String? {
        // 연결 확인의 결과나 이름이 바뀌어도 같은 값이므로 값이 달라지는 항목만으로 구분한다.
        let key = item.origin + " " + item.address, started = round
        // merge 확인과 리뷰 확인이 동시에 읽어도 확인 창은 한 번만 뜬다.
        if let task = saved[key] { return try await task.value }
        // 제한 시간이 지난 뒤에도 확인 창은 남아 있으므로, 다시 읽을 때는 새로 띄우지 않고 그 답을 기다린다.
        let reading = loading[key] ?? Task { () throws -> String? in
            defer { loading[key] = nil }
            // 토큰을 저장한 뒤 주소가 바뀌었으면 다른 서버로 보내지 않는다.
            let login = try await load(item.origin), secret = login?.username == item.address ? login?.password : nil
            // 읽는 동안 토큰을 바꿨을 수 있으면 보관하지 않고 다음에 다시 읽는다.
            saved[key] = started == round ? Task { secret } : nil
            return secret
        }
        loading[key] = reading
        let task = Task { () throws -> String? in
            do { return try await within(limit) { try await reading.value } }
            catch { throw PaneError("키체인에서 ‘\(item.name)’ 연동의 \(item.kind.secret) 값을 읽지 못했습니다. 접근을 허용한 뒤 다시 확인해 주세요.") }
        }
        saved[key] = task
        return try await task.value
    }
}

extension Workspace {
    /// 자동 확인은 앱을 자주 오갈 때 요청이 몰리지 않도록 30초에 한 번까지만 한다.
    func checkMerges(only ids:Set<UUID>? = nil) {
        if mergeRun.active { mergeRun.waiting.formUnion(ids ?? []); return }
        guard !locked, ids != nil || Date().timeIntervalSince(mergeRun.last) > 30 else { return }
        let stories = items.indices.filter { !busy(items[$0]) && items[$0].workPath != nil && (ids == nil || items[$0].workID.map { ids!.contains($0) } == true) }.map { items[$0] }
        guard !stories.isEmpty else { return }
        let configs = Dictionary(stories.compactMap { story in story.workID.map { ($0,story.config) } }) { $1 }, integrations = Integration.load()
        mergeRun.active = true
        if ids == nil { mergeRun.last = Date() }
        Task { @MainActor in
            defer {
                let waiting = mergeRun.waiting; mergeRun.active = false; mergeRun.waiting = []
                if !waiting.isEmpty { checkMerges(only:waiting) }
            }
            let results = await Repository.check(stories,configs:configs,integrations:integrations,manual:ids != nil) { try await RepositorySecrets.read($0) }
            guard !locked, !results.isEmpty else { return }
            for story in stories {
                // 확인하는 동안 삭제되거나, 순서가 바뀌거나, 작업이 시작되고 끝나거나, 프로젝트의 저장소 설정이 바뀌었을 수 있다.
                guard let id = story.workID, let outcome = results[id], let i = items.firstIndex(where:{ $0.workID == id }), tasks[id] == nil, jobs[id] == nil else { continue }
                let used = configs[id], now = items[i].config
                guard now.path == used?.path, now.repository == used?.repository,
                      items[i].project == story.project, items[i].step == story.step, items[i].history.count == story.history.count else { continue }
                items[i].accept(outcome)
            }
            save()
        }
    }
    var connected: Bool { !f.config.path.isEmpty }
    /// 7단계의 merge 확인 결과
    @ViewBuilder var mergeStatus: some View {
        if f.workPath != nil && connected && f.mergeCheck?.state != .failed {
            let check = f.mergeCheck, text = check?.summary ?? "merge 상태를 아직 확인하지 않았습니다."
            VStack(alignment:.leading,spacing:3) {
                Text(text).lineLimit(2).foregroundStyle([.dirty,.partial].contains(check?.state) ? amber : ink)
                if let check { Text(check.checkedAt).font(.caption).foregroundStyle(.secondary) }
            }.help([text,check?.changeNote].compactMap { $0 }.joined(separator:"\n"))
        }
    }
    /// 확인에 실패한 이유와 해결 방법은 길어서 줄 수 제한 없이 표시한다.
    @ViewBuilder var mergeFailure: some View {
        if f.workPath != nil && connected, let check = f.mergeCheck, check.state == .failed {
            VStack(alignment:.leading,spacing:3) {
                Text(check.summary).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
                Text(check.checkedAt).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder var mergeActions: some View {
        if f.workPath != nil && connected {
            Button(mergeRun.active ? "확인 중…" : "지금 확인") { RepositorySecrets.reset(); checkMerges(only:f.workID.map { [$0] } ?? []); if f.step == 7 { checkReviews(f.workID,force:true) } }.buttonStyle(OrchButton()).disabled(locked || mergeRun.active || tasks[f.workID] != nil || jobs[f.workID] != nil).fixedSize()
        }
    }
    /// 사용자가 직접 완료로 옮기거나 진행 중으로 되돌리는 버튼
    @ViewBuilder var moveActions: some View {
        if f.reviewing {
            if f.movable(connected:connected) { Button("완료로 이동") { items[index].complete(); save() }.buttonStyle(OrchButton(.primary)).disabled(locked).fixedSize() }
            // merge를 기다리는 것이 보통의 절차이므로 강조하지 않고, 확인을 받은 뒤 옮긴다.
            else { Button("완료로 이동") { asking = .complete(index) }.buttonStyle(OrchButton()).disabled(locked).fixedSize() }
        } else if f.completedAt != nil && f.movable(connected:connected) {
            let note = f.mergeCheck?.changeNote
            Button("진행 중으로 되돌리기") { items[index].reactivate(); save(); if note != nil { checkMerges(only:f.workID.map { [$0] } ?? []) } }.buttonStyle(OrchButton()).disabled(locked).help(note ?? "").fixedSize()
        }
    }
}

// MARK: 앱 설정의 저장소 연동

struct IntegrationSettings: View {
    @State private var items = Integration.load()
    @State private var locked = restore([Integration].self,key:Integration.storage).failed
    @State private var editing: Integration?
    @State private var checking: UUID?
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack { Text("저장소 연동").font(.title3.bold()); Spacer(); Button("＋ 연동 추가") { editing = Integration() }.buttonStyle(OrchButton(.primary)).disabled(locked || checking != nil) }
            if items.isEmpty {
                VStack(spacing:12) {
                    Image(systemName:"arrow.triangle.branch").font(.system(size:28,weight:.medium)).foregroundStyle(purple)
                    Text("연결한 저장소 서비스가 없습니다.").font(.system(size:17,weight:.bold))
                    Text("Gerrit, GitLab, GitHub를 연결하면 리뷰를 앱에서 보고 답글을 보낼 수 있습니다.\nsquash로 merge한 스토리도 merge된 것으로 확인합니다.\n연결하지 않으면 이 Mac의 SSH 키와 Git 인증으로 merge 여부만 확인합니다.").multilineTextAlignment(.center).lineSpacing(4)
                }.frame(maxWidth:.infinity).frame(height:240).background(mist,in:RoundedRectangle(cornerRadius:14))
            } else { ScrollView { VStack(spacing:12) { ForEach(items) { card($0) } }.padding(2) } }
            if locked { HStack {
                Text("저장된 연동 설정을 읽지 못해 원본을 백업했습니다. 지금 값은 저장되지 않습니다.").foregroundStyle(.red); Spacer()
                Button("새로 시작") { locked = false; save() }.buttonStyle(OrchButton())
            } }
        }.sheet(item:$editing) { item in
            IntegrationEditor(original:item,existing:items.contains { $0.id == item.id },names:items.filter { $0.id != item.id }.map(\.name),close:{ editing = nil }) { value in
                if let value { if let i = items.firstIndex(where:{ $0.id == value.id }) { items[i] = value } else { items.append(value) } }
                else { items.removeAll { $0.id == item.id } }
                save(); editing = nil
            }
        }
    }
    private func save() {
        RepositorySecrets.reset()
        if !locked, let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data,forKey:Integration.storage) }
    }
    private func card(_ item:Integration) -> some View {
        let busy = checking == item.id
        let status = item.ssh ? "SSH만 사용" : busy ? "확인 중" : !item.error.isEmpty ? "연결 실패" : item.account.isEmpty ? "확인 전" : "연결됨"
        let color = busy || item.ssh ? purple : !item.error.isEmpty ? amber : item.account.isEmpty ? ink : green
        return HStack(spacing:12) {
            Image(systemName:item.ssh ? "terminal" : "key.fill").font(.title3).foregroundStyle(purple).frame(width:40,height:40).background(purple.opacity(0.09),in:RoundedRectangle(cornerRadius:11))
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:10) { Text(item.name).font(.system(size:16,weight:.semibold)).lineLimit(1).help(item.name); pill(status,color).fixedSize() }
                Text(verbatim:[item.kind.rawValue,item.address,item.account].filter { !$0.isEmpty }.joined(separator:"  ·  ")).font(.callout).lineLimit(1).help(item.address)
                if !item.error.isEmpty { Text(item.error).font(.callout).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
            }
            Spacer()
            HStack(spacing:10) {
                Button { editing = item } label: { Label("수정",systemImage:"pencil") }
                if !item.ssh { Button { verify(item) } label: { Label("연결 확인",systemImage:"arrow.clockwise") } }
            }.buttonStyle(OrchButton(small:true)).disabled(checking != nil || locked)
        }.padding(.horizontal,20).padding(.vertical,16).foregroundStyle(ink).panel()
    }
    private func verify(_ item:Integration) {
        checking = item.id
        Task { @MainActor in
            var account = "", failure = ""
            RepositorySecrets.reset()
            do {
                guard let token = try await RepositorySecrets.read(item) else { throw PaneError("수정에서 \(item.kind.secret) 값을 다시 입력해 주세요.") }
                account = try await item.verify(token)
            } catch { failure = error.localizedDescription }
            // 확인하는 동안 설정을 닫았다가 다시 열어 목록을 바꿨을 수 있으므로, 지금 저장된 목록에서 이 연결의 결과만 바꾼다.
            var all = Integration.load()
            if let i = all.firstIndex(where:{ $0.id == item.id && $0.kind == item.kind && $0.address == item.address && $0.username == item.username && $0.ssh == item.ssh }) { all[i].account = account; all[i].error = failure; items = all; save() }
            checking = nil
        }
    }
}

struct PermissionGuide: View {
    let kind:Integration.Kind
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Text(kind == .gerrit ? "HTTP 비밀번호에는 선택할 권한이 없습니다.\nGerrit에서 이 계정에 허용한 변경과 점수만 사용할 수 있습니다." : kind == .github ? "Fine-grained 토큰을 만들 때 사용할 기능에 맞는 권한을 선택해 주세요." : "토큰을 만들 때 사용할 기능에 맞는 권한을 선택해 주세요.").fixedSize(horizontal:false,vertical:true)
            ForEach(kind.permissions,id:\.use) { item in
                HStack(spacing:6) {
                    Text(item.use).fontWeight(.semibold).frame(width:104,alignment:.leading)
                    ForEach(item.scopes,id:\.self) { pill($0,purple).fixedSize() }
                }
            }
            if kind == .github { Text("파이프라인 상태도 보려면 Commit statuses를 Read-only로 선택해 주세요.\n코멘트를 해결 처리하려면 Contents도 Read and write로 선택해 주세요.").fixedSize(horizontal:false,vertical:true) }
            Text("리뷰 화면에서 버튼을 누르기 전에는 \(kind.rawValue)의 내용을 바꾸지 않습니다.\n\(kind == .gerrit ? "비밀번호는" : "토큰은") 이 Mac의 키체인에만 저장합니다.").fixedSize(horizontal:false,vertical:true)
        }.font(.callout)
    }
}

private struct IntegrationEditor: View {
    let original: Integration, existing: Bool, names: [String], close: () -> Void
    /// nil이면 삭제한다.
    let commit: (Integration?) -> Void
    @State private var draft: Integration
    @State private var secret = ""
    @State private var message = ""
    @State private var busy = false
    @State private var confirming = false
    init(original:Integration,existing:Bool,names:[String],close:@escaping () -> Void,commit:@escaping (Integration?) -> Void) {
        self.original = original; self.existing = existing; self.names = names; self.close = close; self.commit = commit; _draft = State(initialValue:original)
    }
    private var reuse: Bool { existing && !original.ssh && draft.address == original.address }
    private var valid: Bool { !draft.address.isEmpty && (draft.ssh || ((!secret.isEmpty || reuse) && (draft.kind != .gerrit || !draft.username.isEmpty))) }
    private func changed() { draft.account = ""; draft.error = ""; message = "" }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(existing ? "연동 수정" : "연동 추가").font(.title2.bold())
            ScrollView {
                VStack(alignment:.leading,spacing:8) {
                    Text("종류").bold()
                    OrchSegment(selection:$draft.kind,options:Integration.Kind.allCases.map { ($0,$0.rawValue) }).accessibilityLabel("종류").onChange(of:draft.kind) { _,kind in
                        changed(); if kind == .github && draft.address.isEmpty { draft.address = "https://github.com" }
                    }
                    Text("이름").bold(); OrchInput(hint:"예: 팀 \(draft.kind.rawValue)",text:$draft.name)
                    Text("주소").bold(); OrchInput(hint:draft.kind == .github ? "https://github.com" : "https://\(draft.kind.rawValue.lowercased()).example.com",text:$draft.address).onChange(of:draft.address) { _,_ in changed() }
                    Text("인증").bold()
                    OrchSegment(selection:$draft.ssh,options:[(false,draft.kind == .gerrit ? "HTTP 비밀번호" : "액세스 토큰"),(true,"SSH만 사용")]).accessibilityLabel("인증").onChange(of:draft.ssh) { _,_ in changed() }
                    if draft.ssh {
                        Text("이 Mac의 SSH 키로 merge 여부만 확인합니다. 리뷰를 보거나 답글과 \(draft.kind == .gerrit ? "점수를 보내려면 HTTP 비밀번호를" : "승인을 보내려면 액세스 토큰을") 사용해 주세요. 연결 상태는 프로젝트 설정의 저장소 탭에서 확인할 수 있습니다.").font(.callout).fixedSize(horizontal:false,vertical:true)
                    } else {
                        if draft.kind == .gerrit { OrchInput(hint:"사용자 이름",text:$draft.username).onChange(of:draft.username) { _,_ in changed() } }
                        OrchInput(hint:reuse ? "비워 두면 저장된 값을 사용합니다." : draft.kind == .gerrit ? "Gerrit 설정에서 만든 HTTP 비밀번호" : "액세스 토큰",text:$secret,secure:true).onChange(of:secret) { _,_ in changed() }
                        PermissionGuide(kind:draft.kind)
                        HStack(spacing:12) {
                            Button(busy ? "확인 중…" : "연결 확인") { verify() }.disabled(!valid)
                            if !draft.account.isEmpty { Text("연결됨 · \(draft.account)").foregroundStyle(green) }
                            else if !draft.error.isEmpty { Text(draft.error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
                        }
                    }
                }.padding(4).frame(maxWidth:.infinity,alignment:.leading)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
            Divider()
            HStack {
                if existing { Button("연동 삭제") { confirming = true }.buttonStyle(OrchButton(.danger)) }
                Spacer(); Button("취소",action:close).keyboardShortcut(.cancelAction)
                Button("저장") { save() }.buttonStyle(OrchButton(.primary)).disabled(!valid || draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width:610,height:636).buttonStyle(OrchButton()).foregroundStyle(ink).disabled(busy).interactiveDismissDisabled(busy)
        .orchConfirm("‘\(original.name)’ 연동을 삭제할까요?",isPresented:$confirming,message:(original.ssh ? "" : "키체인에 저장한 \(original.kind.secret) 값도 삭제합니다. ") + "프로젝트의 merge 확인은 이 Mac의 Git 인증으로 계속합니다.",confirm:"삭제",role:.danger) {
            do { try Login.remove(origin:original.origin); commit(nil) } catch { message = error.localizedDescription }
        }
    }
    private func verify() {
        busy = true; changed()
        Task { @MainActor in
            do {
                try draft.validate()
                guard let token = secret.isEmpty ? try await RepositorySecrets.read(original) : secret else { throw PaneError("\(draft.kind.secret) 값을 다시 입력해 주세요.") }
                draft.account = try await draft.verify(token)
            } catch { draft.error = error.localizedDescription }
            busy = false
        }
    }
    private func save() {
        draft.name = draft.name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !names.contains(draft.name) else { message = "이미 등록한 연동 이름입니다."; return }
        do {
            try draft.validate()
            if draft.ssh { if existing && !original.ssh { try Login.remove(origin:original.origin) } }
            else if !secret.isEmpty { try Login(username:draft.address,password:secret).save(origin:draft.origin) }
            commit(draft)
        } catch { message = error.localizedDescription }
    }
}

// MARK: 프로젝트 설정의 저장소 탭

struct RepositoryTab: View {
    let path: String
    @Binding var link: RepositoryLink?
    @State private var info: Repository.Info?
    @State private var error = ""
    @State private var result: (text:String,ok:Bool)?
    @State private var checking = false
    private let integrations = Integration.load()
    private var matched: Integration? { info.flatMap { Repository.matched(integrations,link,$0) } }
    /// 자동으로 찾은 값과 같으면 저장하지 않아서 나중에 원격의 설정이 바뀌면 따라간다.
    private func value(_ key:WritableKeyPath<RepositoryLink,String?>,_ found:String) -> Binding<String> {
        Binding(get:{ link?[keyPath:key] ?? found },set:{ text in
            var next = link ?? RepositoryLink(); next[keyPath:key] = text == found ? nil : text.trimmingCharacters(in:.whitespaces)
            link = next == RepositoryLink() ? nil : next; result = nil
        })
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            if path.isEmpty { Text("소스 폴더를 먼저 연결해 주세요.") }
            else if !error.isEmpty { Text(error).foregroundStyle(.red) }
            else if let info { fields(info) }
            else { Text("소스 폴더의 Git 설정을 확인하고 있습니다.") }
            Text("스토리의 커밋이 모두 대상 브랜치에 들어가고 커밋하지 않은 변경이 없으면 완료로 옮깁니다. Orch는 대상 브랜치를 읽기만 하며 커밋이나 푸시는 하지 않습니다.").font(.callout).lineSpacing(3).fixedSize(horizontal:false,vertical:true).padding(.top,4)
        }.frame(maxWidth:.infinity,alignment:.leading).task(id:[path,link?.remote ?? ""]) {
            guard !path.isEmpty else { return }
            let source = URL(fileURLWithPath:path), chosen = link
            do {
                // 자동으로 찾은 기본값을 표시해야 하므로 직접 입력한 대상 브랜치와 관계없이 다시 읽는다.
                let found = try await Task.detached { try Repository.detect(source,RepositoryLink(remote:chosen?.remote)) }.value
                if !Task.isCancelled { info = found; error = "" }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
    private var chosen: Binding<UUID?> {
        Binding(get:{ link?.integration },set:{ id in
            var next = link ?? RepositoryLink(); next.integration = id
            link = next == RepositoryLink() ? nil : next; result = nil
        })
    }
    private func choices(_ info:Repository.Info) -> [(UUID?,String)] {
        let auto = Repository.matched(integrations,nil,info)?.name ?? "일치하는 연동 없음"
        var list: [(UUID?,String)] = [(nil,"자동 선택 · " + auto)]
        for item in integrations { list.append((item.id,item.name + " · " + item.kind.rawValue)) }
        return list
    }
    @ViewBuilder private func fields(_ info:Repository.Info) -> some View {
        if let remote = info.remote {
            row("원격") {
                OrchSelect("원격",selection:value(\.remote,remote),options:info.remotes.map { ($0,$0) }).frame(width:170)
                Text(info.host.isEmpty ? "이 Mac의 폴더" : info.host).lineLimit(1).truncationMode(.middle).help(info.host)
                Spacer(minLength:0)
            }
            row("연동") { OrchSelect("연동",selection:chosen,options:choices(info)) }
            let name = Repository.project(info,matched)
            row("프로젝트 이름") { OrchInput(hint:"그룹/프로젝트",text:value(\.project,name)); reset(\.project,name) }
        } else { Text("원격 저장소가 없습니다. 이 Mac에 있는 대상 브랜치와 비교합니다.") }
        row("대상 브랜치") { OrchInput(hint:"예: main",text:value(\.target,info.target)); reset(\.target,info.target) }
        let invalid = link?.valid == false, target = link?.target ?? info.target
        if target.isEmpty { Text("지정하지 않으면 스토리를 시작할 때 소스 폴더에 있던 브랜치와 비교합니다.").font(.callout).padding(.leading,112) }
        HStack(spacing:12) {
            if let remote = info.remote { Button(checking ? "확인 중…" : "연결 확인") { probe(remote,target) }.disabled(checking || invalid || target.isEmpty) }
            if invalid { Text("원격과 브랜치의 이름을 확인해 주세요.").foregroundStyle(.red) }
            else if let result { Text(result.text).foregroundStyle(result.ok ? green : .red).fixedSize(horizontal:false,vertical:true) }
        }.padding(.leading,112)
    }
    @ViewBuilder private func reset(_ key:WritableKeyPath<RepositoryLink,String?>,_ found:String) -> some View {
        if link?[keyPath:key] != nil { Button("기본값") { value(key,found).wrappedValue = found } }
    }
    private func row<Content:View>(_ label:String,@ViewBuilder content:() -> Content) -> some View {
        HStack(spacing:12) { Text(label).bold().frame(width:100,alignment:.leading); content() }
    }
    private func probe(_ remote:String,_ target:String) {
        checking = true; result = nil
        let source = URL(fileURLWithPath:path), integration = matched
        Task { @MainActor in
            RepositorySecrets.reset()
            do { try await Repository.probe(source,remote:remote,target:target,integration:integration,timeout:30) { try await RepositorySecrets.read($0) }; result = ("원격 저장소에서 \(target) 브랜치를 확인했습니다.",true) }
            catch { result = (error.localizedDescription,false) }
            checking = false
        }
    }
}

#if REPOSITORY_CHECK || REVIEW_CHECK || TICKET_CHECK
import Network

/// 검사가 실패하면 비정상 종료 보고서를 남기지 않고 임시 폴더를 지운 뒤 끝낸다.
private func precondition(_ ok:@autoclosure () -> Bool,_ note:@autoclosure () -> String = "",line:UInt = #line) {
    guard !ok() else { return }
    print("실패 \(line)행 \(note())"); try? FileManager.default.removeItem(at:Lab.root); try? FileManager.default.removeItem(at:Worktree.home); exit(1)
}
private func preconditionFailure(line:UInt = #line) -> Never { precondition(false,line:line); exit(1) }

/// 요청을 기록하고 정해진 응답을 돌려주는 로컬 서버. 응답이 nil이면 연결을 붙잡아 둔다.
final class MockServer: @unchecked Sendable {
    struct Reply { var status = 200, headers = [String](), body = Data() }
    private let listener: NWListener, queue = DispatchQueue(label:"mock"), lock = NSLock(), reply: (String,String) -> Reply?
    private var log = [String](), held = [NWConnection]()
    var requests: [String] { lock.withLock { log } }
    var port: UInt16 { listener.port!.rawValue }
    init(_ reply:@escaping (_ path:String,_ head:String) -> Reply?) throws {
        self.reply = reply
        let settings = NWParameters.tcp; settings.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any)
        listener = try NWListener(using:settings)
        let ready = DispatchSemaphore(value:0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] in $0.start(queue:self!.queue); self!.receive($0,Data()) }
        listener.start(queue:queue)
        precondition(ready.wait(timeout:.now() + 5) == .success)
    }
    private func receive(_ connection:NWConnection,_ before:Data) {
        connection.receive(minimumIncompleteLength:1,maximumLength:65536) { [self] data,_,_,_ in
            let all = before + (data ?? Data())
            guard let end = all.range(of:Data("\r\n\r\n".utf8)) else { if data != nil { receive(connection,all) }; return }
            let top = String(decoding:all[..<end.lowerBound],as:UTF8.self), size = top.range(of:#"(?i)content-length: *\d+"#,options:.regularExpression).flatMap { Int(top[$0].filter(\.isNumber)) } ?? 0
            if all.count - end.upperBound < size, data != nil { receive(connection,all); return }
            // 본문이 있는 요청은 헤더 뒤에 빈 줄과 본문을 붙여서 기록한다.
            let head = top + (size == 0 ? "" : "\r\n\r\n" + String(decoding:all[end.upperBound...],as:UTF8.self)), path = head.split(separator:" ").dropFirst().first.map(String.init) ?? ""
            lock.withLock { log.append(head) }
            guard let answer = reply(path,head) else { held.append(connection); return }
            if answer.status == 0 { connection.cancel(); return }   // 응답 없이 연결을 끊는다.
            var lines = ["HTTP/1.1 \(answer.status) X","Content-Length: \(answer.body.count)","Connection: close"]; lines += answer.headers
            connection.send(content:Data((lines.joined(separator:"\r\n") + "\r\n\r\n").utf8) + answer.body,isComplete:true,completion:.contentProcessed { _ in connection.cancel() })
        }
    }
    static func json(_ value:Any,prefix:String = "",status:Int = 200) -> Reply { Reply(status:status,headers:["Content-Type: application/json"],body:Data(prefix.utf8) + (try! JSONSerialization.data(withJSONObject:value))) }
}

/// 원격 저장소, 소스 폴더, 스토리의 worktree 한 벌
struct Lab {
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent("orch-repository-check-\(UUID().uuidString)")
    let remote: URL, source: URL, folder: URL
    var story: Feature, config: ProjectConfig
    var docs: String { "docs/orch-\(story.workID!.uuidString.lowercased())/LLD.md" }
    @discardableResult static func git(_ root:URL,_ args:[String],date:Int? = nil) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/git")
        p.arguments = ["-C",root.path,"-c","user.name=T","-c","user.email=t@example.com","-c","core.hooksPath=/dev/null"] + args
        p.environment = ["PATH":"/usr/bin:/bin","GIT_CONFIG_GLOBAL":"/dev/null","GIT_CONFIG_NOSYSTEM":"1","GIT_EDITOR":"true","LC_ALL":"C"]
        if let date { p.environment!["GIT_COMMITTER_DATE"] = "\(date) +0000" }
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice; try! p.run()
        let text = String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self); p.waitUntilExit()
        precondition(p.terminationStatus == 0,"git \(args) -> \(p.terminationStatus)")
        return text.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    init(remote connected:Bool = true) throws {
        let fm = FileManager.default, place = Self.root.appendingPathComponent(UUID().uuidString)
        remote = place.appendingPathComponent("server"); source = place.appendingPathComponent("source")
        try fm.createDirectory(at:remote,withIntermediateDirectories:true)
        Self.git(remote,["init","-q","-b","main"])
        try "one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\n".write(to:remote.appendingPathComponent("base.txt"),atomically:true,encoding:.utf8)
        Self.git(remote,["add","."]); Self.git(remote,["commit","-qm","initial"])
        if connected { Self.git(place,["clone","-q",remote.path,source.path]) } else { try fm.moveItem(at:remote,to:source) }
        let id = UUID()
        folder = try Worktree.prepare(path:source.path,id:id)
        story = Feature.samples[3]; story.project = "검사"; story.workID = id; story.workPath = folder.path; story.baseCommit = Worktree.created(folder,branch:"orch/\(id)")
        story.sourceBranch = Self.git(source,["branch","--show-current"])
        precondition(story.baseCommit == Self.git(source,["rev-parse","HEAD"]))
        config = ProjectConfig(path:source.path)
    }
    func write(_ root:URL,_ name:String,_ text:String) {
        let url = root.appendingPathComponent(name)
        try! FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true); try! text.write(to:url,atomically:true,encoding:.utf8)
    }
    @discardableResult func commit(_ root:URL,_ name:String,_ text:String,_ message:String? = nil,date:Int? = nil) -> String {
        write(root,name,text); Self.git(root,["add","."]); Self.git(root,["commit","-qm",message ?? name],date:date); return Self.git(root,["rev-parse","HEAD"])
    }
    func binary(_ root:URL,_ values:[UInt8]) { try! Data(values).write(to:root.appendingPathComponent("logo.bin")); Self.git(root,["add","."]); Self.git(root,["commit","-qm","logo"]) }
    /// 스토리의 커밋을 서버로 보낸다(사용자의 push에 해당).
    func push() { Self.git(remote,["fetch","-q",source.path,"+refs/heads/orch/\(story.workID!):refs/heads/story"]) }
    func squash() { Self.git(remote,["merge","-q","--squash","story"]); Self.git(remote,["commit","-qm","squash"]) }
    func pull(_ mode:String = "--no-rebase") { Self.git(folder,["pull","-q",mode,"--no-edit","origin","main"].filter { mode != "--rebase" || $0 != "--no-edit" }) }
    func run(_ integrations:[Integration],_ timeout:Double,_ secret:Repository.Secret,manual:Bool = false) async -> Repository.Outcome? {
        await Repository.check([story],configs:[story.workID!:config],integrations:integrations,timeout:timeout,manual:manual,secret:secret)[story.workID!]
    }
    func check(_ integrations:[Integration] = [],timeout:Double = 20,secret:Repository.Secret = { _ in nil }) async -> MergeCheck? { await run(integrations,timeout,secret)?.check }
    mutating func apply(manual:Bool = false) async { if let outcome = await run([],20,{ _ in nil },manual:manual) { story.accept(outcome) } }
}

#if REPOSITORY_CHECK
@main private enum RepositoryCheck {
    static func expect(_ check:MergeCheck?,_ state:MergeCheck.State,_ merged:Int? = nil,_ total:Int? = nil,line:UInt = #line) {
        precondition(check?.state == state && (merged == nil || check?.merged == merged) && (total == nil || check?.total == total),"\(line)행: \(String(describing:check))",line:line)
    }
    static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        let home = Lab.root.appendingPathComponent("home")
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:true); setenv("HOME",home.path,1); unsetenv("XDG_CONFIG_HOME")
        defer { try? FileManager.default.removeItem(at:Lab.root); try? FileManager.default.removeItem(at:Worktree.home) }
        // 이름을 인자로 주면 그 회귀 검사만 실행한다.
        if let name = CommandLine.arguments.dropFirst().first { for item in regressions where item.0.hasPrefix(name) { try await item.1(); print(item.0,"통과") }; return }
        names(); try decoding()
        try await withThrowingTaskGroup(of:Void.self) { group in
            group.addTask { try changes() }; group.addTask { try await merges() }; group.addTask { try await falsePositives() }; group.addTask { try await completion() }
            group.addTask { for item in regressions { try await item.1() }; print("검토에서 찾은 문제 \(regressions.count)건의 회귀 검사 통과") }
            group.addTask { try await fetching() }; group.addTask { try await network() }; group.addTask { try await services() }
            try await group.waitForAll()
        }
        print("Repository checks passed")
    }

    static func names() {
        precondition(["main","release/1.0","feature/한글","@a","v1.0-rc"].allSatisfy(Repository.safe))
        let bad = ["","-x","--upload-pack=touch /tmp/x","a b","a..b","a:b","a^","a~1","@","@{-1}","/a","a/","a//b",".a","a/.b","a.lock","a.lock/b","a\nb","a*","a\\b","a."]
        precondition(!bad.contains(where:Repository.safe))
        let urls = ["https://gitlab.example.com/group/sub/app.git":"group/sub/app","git@gitlab.example.com:group/app.git":"group/app","ssh://me@gitlab.example.com:29418/lib/app":"lib/app","https://user:secret@gitlab.example.com/a/lib/app/":"a/lib/app"]
        for (url,project) in urls { let parts = Repository.parse(url); precondition(parts?.host == "gitlab.example.com" && parts?.project == project,url) }
        precondition(Repository.parse("/Users/me/repo.git") == nil && Repository.parse("file:///Users/me/repo.git") == nil && Repository.parse("../repo") == nil)
        let gerrit = Integration(name:"G",kind:.gerrit,address:"https://gitlab.example.com/",username:"me"), other = Integration(name:"L",address:"https://other.example.com")
        let info = Repository.Info(remotes:["origin"],remote:"origin",host:"gitlab.example.com",project:"a/lib/app",target:"main")
        precondition(Repository.project(info,gerrit) == "lib/app" && Repository.project(info,nil) == "a/lib/app")
        precondition(Repository.matched([other,gerrit],nil,info) == gerrit && Repository.matched([other],nil,info) == nil)
        precondition(Repository.matched([other,gerrit],RepositoryLink(integration:other.id),info) == other)
        precondition(!RepositoryLink(target:"--force").valid && RepositoryLink(remote:"origin",target:"main").valid)
        for address in ["","http://example.com","https://user:pw@example.com","https://example.com?token=a","ftp://example.com"] { precondition((try? Integration(address:address).validate()) == nil,address) }
        for token in ["","a b","a\r\nX-Evil: 1","한글"] { precondition((try? other.gitConfig(token)) == nil) }
        print("이름, 주소, 토큰 입력 검증 통과")
    }
    static func decoding() throws {
        var story = Feature.samples[3]; story.workID = UUID(); story.complete()
        let fields = try JSONSerialization.jsonObject(with:JSONEncoder().encode(story)) as! [String:Any]
        precondition(["baseCommit","mergeCheck","mergedTip"].allSatisfy { fields[$0] == nil })
        let old = try JSONDecoder().decode(Feature.self,from:JSONSerialization.data(withJSONObject:fields))
        precondition(old.completedAt == story.completedAt && old.mergeCheck == nil && old.baseCommit == nil && old.mergedTip == nil)
        story.mergeCheck = MergeCheck(state:.partial,target:"main",merged:1,total:2); story.baseCommit = "abc"; story.mergedTip = "def"
        let back = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(story))
        precondition(back.mergeCheck == story.mergeCheck && back.baseCommit == "abc" && back.mergedTip == "def" && back.mergeCheck?.summary == "커밋 2개 중 1개만 main에 merge됨")
        var config = try JSONDecoder().decode(ProjectConfig.self,from:Data(#"{"path":"/a","build":"make","unit":"make test","integration":"","system":"","baseURL":""}"#.utf8))
        precondition(config.build == "make" && config.repository == nil)
        config.repository = RepositoryLink(target:"develop")
        let saved = try JSONDecoder().decode(ProjectConfig.self,from:JSONEncoder().encode(config)); precondition(saved.repository == config.repository)
        print("새 값이 없는 기존 JSON 읽기 통과")
    }

    static func changes() throws {
        func names(_ lab:Lab) -> Set<String> { Set(Worktree.changedFiles(lab.folder,base:lab.story.baseCommit)) }
        func verify(_ lab:Lab,line:UInt = #line) throws {
            let base = lab.story.baseCommit, text = try Worktree.diff(lab.folder,base:base), missing = try Worktree.verifyFunctions(["alpha()","beta()","gamma()"],root:lab.folder,base:base)
            precondition(text.contains("+func alpha") && text.contains("+func beta") && !text.contains("theirs"),"\(line)행: \(text)"); precondition(missing == ["gamma"] && names(lab) == ["a.swift","b.swift"],"\(line)행: \(missing) \(names(lab))")
        }
        var lab = try Lab(); lab.commit(lab.folder,"a.swift","func alpha() {}\n"); lab.write(lab.folder,"b.swift","func beta() {}\n"); try verify(lab)
        lab.story.baseCommit = nil; try verify(lab); lab.story.baseCommit = Worktree.created(lab.folder,branch:"orch/\(lab.story.workID!)")
        Lab.git(lab.folder,["add","."]); Lab.git(lab.folder,["commit","-qm","b"]); try verify(lab)
        // 대상 브랜치를 rebase나 merge로 가져와도 다른 사람의 변경은 섞이지 않는다
        lab.commit(lab.remote,"theirs.swift","func gamma() {} // theirs\n"); lab.pull("--rebase"); try verify(lab)
        lab.commit(lab.remote,"theirs2.swift","func gamma() {} // theirs\n"); lab.pull(); try verify(lab)
        // 자기 커밋 없이 가져오기만 한 경우와 기준 커밋을 읽을 수 없는 경우
        lab = try Lab(); lab.commit(lab.remote,"theirs.swift","theirs\n"); lab.pull(); let empty = try Worktree.diff(lab.folder,base:lab.story.baseCommit); precondition(names(lab).isEmpty && empty.isEmpty)
        lab.write(lab.folder,"base.txt","edited\n"); precondition(names(lab) == ["base.txt"])
        for base in ["--output=/tmp/x",String(repeating:"0",count:40)] { precondition(Set(Worktree.changedFiles(lab.folder,base:base)) == ["base.txt"]) }
        print("중간에 커밋하거나 대상 브랜치를 가져온 뒤의 diff, verifyFunctions, changedFiles 통과")
    }

    static func merges() async throws {
        var lab = try Lab()
        expect(await lab.check(),.empty)
        lab.write(lab.folder,lab.docs,"Orch 문서"); expect(await lab.check(),.empty)
        lab.write(lab.folder,"new file.txt","x"); let dirty = await lab.check(); expect(dirty,.dirty); precondition(dirty?.note == "new file.txt")
        try FileManager.default.removeItem(at:lab.folder.appendingPathComponent("new file.txt"))
        lab.commit(lab.folder,"a.txt","a\n"); lab.write(lab.folder,lab.docs,"다시 만든 Orch 문서"); expect(await lab.check(),.unmerged,0,1)
        lab.push(); Lab.git(lab.remote,["merge","-q","--no-ff","--no-edit","story"]); expect(await lab.check(),.merged,1,1)
        // 기준 커밋을 저장하지 않은 기존 스토리는 reflog로 복원한다
        lab.story.baseCommit = nil; await lab.apply(); precondition(lab.story.mergeCheck?.state == .merged && lab.story.baseCommit?.count == 40 && lab.story.folder == .done)

        lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); expect(await lab.check(),.merged,1,1)
        lab.commit(lab.folder,"b.txt","b\n"); expect(await lab.check(),.partial,1,2)

        // 서버의 rebase: SHA가 바뀐다
        lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.commit(lab.folder,"b.txt","b\n"); lab.push()
        lab.commit(lab.remote,"other.txt","o\n"); Lab.git(lab.remote,["cherry-pick","main..story"]); expect(await lab.check(),.merged,2,2)
        lab.commit(lab.folder,"c.txt","c\n"); expect(await lab.check(),.partial,2,3)

        // 커밋 하나의 squash
        lab = try Lab(); lab.binary(lab.folder,(0..<200).map { UInt8($0) }); lab.push(); lab.commit(lab.remote,"other.txt","o\n"); lab.squash(); expect(await lab.check(),.merged,1,1)

        // 여러 커밋의 squash, 그 뒤 사용자가 대상 브랜치를 가져온 경우
        lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.commit(lab.folder,"a.txt","a\nb\n"); lab.commit(lab.folder,"base.txt","ONE\ntwo\nthree\nfour\nfive\nsix\nseven\neight\n"); lab.push()
        expect(await lab.check(),.unmerged,0,3)
        lab.commit(lab.remote,"other.txt","o\n"); lab.squash(); expect(await lab.check(),.merged,3,3)
        lab.pull(); expect(await lab.check(),.merged,3,3)
        lab.commit(lab.folder,"d.txt","d\n"); lab.commit(lab.folder,"d.txt","d\ne\n"); expect(await lab.check(),.partial,3,5)
        lab.push(); lab.squash(); expect(await lab.check(),.merged,5,5)

        // 중간에 대상 브랜치를 merge한 스토리의 squash
        lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.commit(lab.remote,"other.txt","o\n"); lab.pull(); lab.commit(lab.folder,"b.txt","b\n")
        expect(await lab.check(),.unmerged,0,2); lab.push(); lab.commit(lab.remote,"more.txt","m\n"); lab.squash(); expect(await lab.check(),.merged,2,2)

        // Change-Id만 같은 커밋(Gerrit에서 내용이 수정된 경우), merge한 뒤 amend한 커밋
        let change = "I" + String(repeating:"a1b2",count:10), message = "story\n\nChange-Id: " + change, now = Int(Date().timeIntervalSince1970)
        lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n",message,date:now-3600); expect(await lab.check(),.unmerged,0,1)
        lab.commit(lab.remote,"a.txt","a, 리뷰에서 수정\n",message,date:now-1800); expect(await lab.check(),.merged,1,1)
        lab.write(lab.folder,"a.txt","a, merge한 뒤 다시 수정\n"); Lab.git(lab.folder,["commit","-qa","--amend","--no-edit"],date:now); expect(await lab.check(),.unmerged,0,1)
        // 본문 가운데에 적힌 Change-Id는 인정하지 않는다
        lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n",message,date:now-3600); lab.commit(lab.remote,"z.txt","z\n","z\n\nChange-Id: \(change)\n\n다른 변경에 대한 설명",date:now); expect(await lab.check(),.unmerged)

        // 원격이 없는 저장소
        lab = try Lab(remote:false); lab.commit(lab.folder,"a.txt","a\n"); expect(await lab.check(),.unmerged,0,1)
        Lab.git(lab.source,["merge","-q","--no-ff","--no-edit","orch/\(lab.story.workID!)"]); let local = await lab.check(); expect(local,.merged,1,1); precondition(local?.target == "main")
        for target in ["none","orch/\(lab.story.workID!)"] { lab.config.repository = RepositoryLink(target:target); expect(await lab.check(),.failed) }
        print("merge, fast-forward, rebase, squash, Change-Id, 일부 merge, 미커밋 변경, 원격 없음 판정 통과")
    }

    static func falsePositives() async throws {
        // 자기 커밋 없이 대상 브랜치만 가져온 경우
        for args in [["pull","-q","--no-rebase","origin","main"],["pull","-q","--rebase","origin","main"],["rebase","-q","origin/main"],["reset","-q","--hard","origin/main"]] {
            var lab = try Lab(); lab.commit(lab.remote,"t1.txt","1\n"); lab.commit(lab.remote,"t2.txt","2\n"); Lab.git(lab.source,["fetch","-q"])
            Lab.git(lab.folder,args); precondition(Lab.git(lab.folder,["rev-parse","HEAD"]) == Lab.git(lab.remote,["rev-parse","main"]))
            expect(await lab.check(),.empty); await lab.apply(); precondition(lab.story.folder == .active && lab.story.movable(connected:true))
            lab.commit(lab.folder,"own.txt","own\n"); expect(await lab.check(),.unmerged,0,1)
            lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); expect(await lab.check(),.merged,1,1)
        }
        // rebase로 다시 만든 자기 커밋은 인정한다
        var lab = try Lab(); lab.commit(lab.folder,"own.txt","own\n"); lab.commit(lab.remote,"t.txt","t\n"); lab.pull("--rebase")
        expect(await lab.check(),.unmerged,0,1); lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); expect(await lab.check(),.merged,1,1)
        // 빈 커밋이나 서로 되돌린 커밋만 있으면 스토리의 커밋으로 보지 않는다
        lab = try Lab(); Lab.git(lab.folder,["commit","-q","--allow-empty","-m","CI"]); expect(await lab.check(),.empty)
        lab.commit(lab.folder,"a.txt","a\n"); Lab.git(lab.folder,["revert","--no-edit","HEAD"]); expect(await lab.check(),.empty)
        // 이미 merge된 커밋을 되돌린 커밋은 아직 merge되지 않은 변경이다
        lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.push(); lab.commit(lab.remote,"t.txt","t\n"); Lab.git(lab.remote,["cherry-pick","story"]); expect(await lab.check(),.merged,1,1)
        Lab.git(lab.folder,["revert","--no-edit","HEAD"]); expect(await lab.check(),.partial,1,2)
        // 같은 파일을 다르게 바꾼 바이너리 커밋
        lab = try Lab(); lab.binary(lab.folder,(0..<200).map { UInt8($0) }); lab.binary(lab.remote,(0..<200).map { UInt8(255-$0) }); expect(await lab.check(),.unmerged)
        // 다른 브랜치를 가져왔고 그 커밋은 merge되지 않은 경우
        lab = try Lab(); lab.commit(lab.folder,"own.txt","own\n"); lab.push(); lab.commit(lab.remote,"t.txt","t\n"); Lab.git(lab.remote,["cherry-pick","story"])
        Lab.git(lab.source,["checkout","-q","-b","side"]); lab.commit(lab.source,"side.txt","side\n"); Lab.git(lab.folder,["merge","-q","--no-edit","side"]); expect(await lab.check(),.partial,1,2)
        print("대상 브랜치만 가져온 스토리, 빈 커밋, 되돌린 커밋, 다른 브랜치의 커밋을 완료로 판정하지 않음")
    }

    static func completion() async throws {
        var lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); let before = lab.story.history
        await lab.apply(); precondition(lab.story.folder == .active && lab.story.history == before && !lab.story.movable(connected:true))
        lab.push(); Lab.git(lab.remote,["merge","-q","--no-ff","--no-edit","story"])
        // 7단계 전에는 merge된 사실만 남기고, 7단계에 도달하면 완료한다
        lab.story.step = 6; await lab.apply(); precondition(lab.story.folder == .active && lab.story.mergeCheck?.state == .merged && lab.story.step == 6)
        lab.story.step = 7; await lab.apply()
        precondition(lab.story.folder == .done && lab.story.history.last == "테스트 완료 → 완료 · main에 merge됨" && !lab.story.movable(connected:true))
        precondition(lab.story.mergedTip == Lab.git(lab.folder,["rev-parse","HEAD"]))
        let finished = lab.story.completedAt; await lab.apply(); precondition(lab.story.completedAt == finished && lab.story.mergeCheck?.state == .merged && lab.story.mergeCheck?.target == "main")
        // 완료된 스토리는 fetch하지 않고, 대상 브랜치를 가져오기만 하면 완료를 유지한다
        let ref = Repository.tracking("origin","main"), seen = Lab.git(lab.source,["rev-parse",ref]); lab.commit(lab.remote,"later.txt","l\n"); lab.pull(); await lab.apply()
        precondition(Lab.git(lab.source,["rev-parse",ref]) == seen && lab.story.folder == .done)
        let done = lab.story
        // 미커밋 변경, 새 커밋
        lab.write(lab.folder,"a.txt","changed\n"); await lab.apply(); precondition(lab.story.folder == .active && lab.story.mergedTip == nil && lab.story.history.last == "완료 → 진행 중 · 커밋하지 않은 변경 있음 · a.txt")
        Lab.git(lab.folder,["checkout","-q","--","a.txt"]); await lab.apply(); precondition(lab.story.folder == .done)
        lab.commit(lab.folder,"next.txt","n\n"); await lab.apply(); precondition(lab.story.folder == .active && lab.story.history.last?.hasPrefix("완료 → 진행 중 · ") == true)
        await lab.apply(); precondition(lab.story.mergeCheck?.state == .partial)
        Lab.git(lab.folder,["reset","-q","--hard","HEAD~1"]); lab.story = done; await lab.apply(); precondition(lab.story.folder == .done)
        // 작업 폴더를 지우면 완료를 유지하고, 완료 전이면 브랜치로 판정한다
        Lab.git(lab.source,["worktree","remove","--force",lab.folder.path]); let kept = lab.story.mergeCheck; await lab.apply(); precondition(lab.story.folder == .done && lab.story.mergeCheck == kept)
        lab.story.reactivate(); await lab.apply(); precondition(lab.story.folder == .done)
        lab.story.reactivate(); Lab.git(lab.source,["branch","-D","orch/\(lab.story.workID!)"]); await lab.apply()
        precondition(lab.story.folder == .active && lab.story.mergeCheck?.state == .empty && lab.story.movable(connected:true))

        // 직접 완료로 옮긴 스토리
        lab = try Lab(); await lab.apply(); precondition(lab.story.movable(connected:true)); lab.story.complete(); await lab.apply()
        precondition(lab.story.folder == .done && lab.story.movable(connected:true) && lab.story.mergedTip == nil)
        lab.commit(lab.folder,"a.txt","a\n"); await lab.apply(); precondition(lab.story.folder == .done && lab.story.mergeCheck?.state == .unmerged)
        lab.push(); Lab.git(lab.remote,["merge","-q","story"]); await lab.apply(manual:true); precondition(lab.story.folder == .done && lab.story.mergeCheck?.state == .merged && lab.story.mergedTip != nil)
        lab.story.reopen(3,reason:"수정"); precondition(lab.story.folder == .active && lab.story.mergedTip == nil)
        // 확인에 실패하면 완료 여부를 바꾸지 않는다
        let failure = Repository.Outcome(check:MergeCheck(state:.failed,note:"이유"),base:nil)
        var story = done; story.accept(failure); precondition(story.folder == .done && story.mergeCheck?.state == .failed && story.history == done.history && story.mergedTip == done.mergedTip)
        story.reactivate(); let log = story.history; story.accept(failure); precondition(story.folder == .active && story.history == log)
        precondition(!done.movable(connected:false) && story.movable(connected:false) && !story.movable(connected:true)); story.workPath = nil; precondition(story.movable(connected:true))
        print("완료 이동, 7단계 전 merge, 새 변경의 되돌림, 직접 완료의 유지, 작업 폴더 삭제, 확인 실패 통과")
    }

    static func fetching() async throws {
        var lab = try Lab(); Lab.git(lab.folder,["fetch","-q","origin"]); Lab.git(lab.source,["fetch","-q","origin"])
        for (key,value) in ["fetch.prune":"true","remote.origin.tagOpt":"--tags","remote.origin.pruneTags":"true"] { Lab.git(lab.source,["config",key,value]) }
        Lab.git(lab.source,["tag","mine"]); Lab.git(lab.source,["update-ref","refs/remotes/origin/gone","HEAD"])
        lab.commit(lab.folder,"a.txt","a\n"); lab.commit(lab.remote,"t.txt","t\n"); Lab.git(lab.remote,["tag","theirs"]); Lab.git(lab.remote,["branch","dev"]); Lab.git(lab.remote,["branch","release/1"])
        let source = lab.source
        func refs() -> Set<String> { Set(Lab.git(source,["for-each-ref","--format=%(refname) %(objectname)"]).split(separator:"\n").map(String.init)) }
        let heads = ["FETCH_HEAD","worktrees/\(lab.folder.lastPathComponent)/FETCH_HEAD","config"].map { source.appendingPathComponent(".git/" + $0) }
        let before = refs(), marks = try heads.map { try Data(contentsOf:$0) }
        expect(await lab.check(),.unmerged)
        let added = refs().subtracting(before), after = try heads.map { try Data(contentsOf:$0) }
        precondition(before.isSubset(of:refs()) && added == ["refs/orch/target/origin%2Fmain " + Lab.git(lab.remote,["rev-parse","main"])] && after == marks,"\(added)")
        // 강제로 되돌린 대상 브랜치도 전용 ref에만 반영한다
        Lab.git(lab.remote,["reset","-q","--hard","HEAD~1"]); expect(await lab.check(),.unmerged); precondition(before.isSubset(of:refs()) && refs().contains("refs/orch/target/origin%2Fmain " + Lab.git(lab.remote,["rev-parse","main"])))
        // 대상 브랜치의 기본값: 원격의 HEAD, 스토리를 시작할 때의 브랜치. 지금 checkout한 브랜치는 영향을 주지 않는다.
        func target(_ expected:String,_ branch:String? = nil,line:UInt = #line) throws { let found = try Repository.detect(source,nil,branch:branch).target; precondition(found == expected,"\(line)행: \(found)") }
        try target("main"); Lab.git(source,["symbolic-ref","refs/remotes/origin/HEAD","refs/remotes/origin/release/1"]); try target("release/1"); expect(await lab.check(),.unmerged)
        Lab.git(source,["checkout","-q","-b","work"]); Lab.git(source,["config","branch.work.remote","origin"]); Lab.git(source,["config","branch.work.merge","refs/heads/dev"])
        try target("release/1","dev"); precondition(Repository.branch(source) == "dev")
        Lab.git(source,["symbolic-ref","-d","refs/remotes/origin/HEAD"]); try target(""); try target("dev","dev"); Lab.git(source,["config","--unset","branch.work.merge"]); precondition(Repository.branch(source) == "work"); try target("")
        Lab.git(source,["checkout","-q","--detach"]); precondition(Repository.branch(source) == nil)
        // 직접 지정한 대상 브랜치
        lab.config.repository = RepositoryLink(target:"dev"); let chosen = await lab.check(); expect(chosen,.unmerged); precondition(chosen?.target == "dev")
        // 잘못된 이름, 없는 브랜치와 원격
        for name in ["none","--upload-pack=touch x","-f"] { lab.config.repository = RepositoryLink(target:name); expect(await lab.check(),.failed) }
        lab.config.repository = RepositoryLink(remote:"--all",target:"main"); expect(await lab.check(),.failed)
        lab.config.repository = RepositoryLink(target:"main"); try FileManager.default.moveItem(at:lab.remote,to:lab.remote.appendingPathExtension("moved")); expect(await lab.check(),.failed)
        // 같은 저장소의 스토리 두 개는 한 번만 fetch한다
        lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); let id = UUID(), folder = try Worktree.prepare(path:lab.source.path,id:id)
        var second = lab.story; second.workID = id; second.workPath = folder.path; second.baseCommit = nil; lab.commit(folder,"b.txt","b\n")
        let counter = Lab.root.appendingPathComponent("count"), wrapper = Lab.root.appendingPathComponent("upload")
        try "#!/bin/sh\necho x >> '\(counter.path)'\nexec git-upload-pack \"$@\"\n".write(to:wrapper,atomically:true,encoding:.utf8); try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:wrapper.path)
        Lab.git(lab.source,["config","remote.origin.uploadpack",wrapper.path])
        let both = await Repository.check([lab.story,second],configs:[lab.story.workID!:lab.config,id:lab.config],integrations:[],secret:{ _ in nil }), count = try String(contentsOf:counter,encoding:.utf8)
        precondition(both.count == 2 && both.values.allSatisfy { $0.check.state == .unmerged } && count == "x\n","\(both) \(count)")
        print("fetch 전후의 브랜치, 원격 추적 브랜치, 태그, FETCH_HEAD, 설정 유지와 대상 브랜치 기본값 통과")
    }

    static func network() async throws {
        let lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n")
        func remote(_ url:String) { Lab.git(lab.source,["remote","set-url","origin",url]) }
        func failure(_ work:() async throws -> Void) async -> String { do { try await work(); return "성공" } catch { return error.localizedDescription } }
        let record = Lab.root.appendingPathComponent("ssh"), script = Lab.root.appendingPathComponent("fake-ssh")
        try "#!/bin/sh\nsleep 60 &\necho \"$$ $! $@\" > '\(record.path)'\nenv >> '\(record.path)'\nwait\n".write(to:script,atomically:true,encoding:.utf8); try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:script.path)
        Lab.git(lab.source,["config","core.sshCommand",script.path]); remote("ssh://me@localhost:1/app.git")
        setenv("ORCH_CHECK_MARKER","1",1); let start = Date(), slow = await lab.check(timeout:2); expect(slow,.failed); precondition(slow!.note!.contains("2초") && Date().timeIntervalSince(start) < 6)
        let text = try String(contentsOf:record,encoding:.utf8), pids = text.split(separator:" ").prefix(2).compactMap { Int32($0) }
        precondition(pids.count == 2 && text.contains("BatchMode=yes") && text.contains("ConnectTimeout=")); try await Task.sleep(nanoseconds:200_000_000)
        precondition(pids.allSatisfy { kill($0,0) != 0 },"자식 프로세스가 남아 있습니다: \(pids)")
        // 앱의 다른 환경 변수는 전달하지 않는다
        precondition(text.contains("\nHOME=") && !text.contains("ORCH_CHECK_MARKER"))

        // HTTPS: 정적 파일로 제공하는 저장소를 토큰으로 가져온다
        let token = "tok-\(UUID().uuidString)", encoded = Data("oauth2:\(token)".utf8).base64EncodedString()
        let bare = Lab.root.appendingPathComponent("web.git"); Lab.git(Lab.root,["clone","-q","--bare",lab.remote.path,bare.path]); Lab.git(bare,["update-server-info"])
        final class Args: @unchecked Sendable { var text = "" }
        let args = Args()
        let web = try MockServer { path,head in
            guard head.contains("Authorization: Basic " + encoded) else { return .init(status:401,headers:["WWW-Authenticate: Basic realm=\"x\""]) }
            if args.text.isEmpty {
                let p = Process(), pipe = Pipe(); p.executableURL = URL(fileURLWithPath:"/bin/ps"); p.arguments = ["-axww","-o","args"]; p.standardOutput = pipe
                try! p.run(); args.text = String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
            }
            let name = String(path.split(separator:"?")[0].dropFirst("/app.git/".count))
            return (try? Data(contentsOf:bare.appendingPathComponent(name))).map { .init(body:$0) } ?? .init(status:404)
        }
        let item = Integration(name:"로컬",address:"http://127.0.0.1:\(web.port)"); remote("http://127.0.0.1:\(web.port)/app.git")
        let info = try Repository.detect(lab.source,nil); precondition(info.project == "app" && Repository.matched([item],nil,info) == item)
        // Git 설정에 프록시가 있어도 이 Mac의 서버에는 바로 연결한다
        Lab.git(lab.source,["config","http.proxy","http://127.0.0.1:1"]); let ref = try await Repository.fetch(lab.source,remote:"origin",target:"main",integration:item,timeout:20) { _ in token }; Lab.git(lab.source,["config","--unset","http.proxy"])
        precondition(Lab.git(lab.source,["rev-parse",ref]) == Lab.git(lab.remote,["rev-parse","main"]))
        precondition(args.text.contains("remote-http") && !args.text.contains(token) && !args.text.contains(encoded),"프로세스 인자에 토큰이 있습니다")
        let denied = await failure { try await Repository.probe(lab.source,remote:"origin",target:"main",integration:item,timeout:20) { _ in "wrong-" + token } }
        precondition(denied.contains("로그인하지 못했습니다") && !denied.contains(token),denied)
        // 원격 주소에 든 비밀번호도 오류 문구에 나타나지 않는다
        remote("http://me:\(token)@127.0.0.1:1/app.git"); let refused = await lab.check(); expect(refused,.failed); precondition(!refused!.note!.contains(token) && refused!.note!.contains("연결하지 못했습니다"),refused!.note!)
        // redirect를 따라가지 않으므로 다른 호스트에는 헤더도 요청도 가지 않는다
        let trap = try MockServer { _,_ in .init(status:404) }, moved = try MockServer { path,_ in .init(status:302,headers:["Location: http://127.0.0.1:\(trap.port)\(path)"]) }
        let away = Integration(name:"이동",address:"http://127.0.0.1:\(moved.port)"); remote("http://127.0.0.1:\(moved.port)/app.git")
        let first = await failure { _ = try await Repository.fetch(lab.source,remote:"origin",target:"main",integration:away,timeout:20) { _ in token } }, second = await failure { _ = try await away.verify(token) }
        precondition(first.contains("주소가 바뀌었습니다") && second.contains("다른 주소") && !(first + second).contains(token),first + second)
        precondition(moved.requests.count == 2 && moved.requests[0].contains(encoded) && moved.requests[1].contains(token) && trap.requests.isEmpty)
        // 연동과 주소가 다른 원격에는 토큰을 보내지 않는다
        let plain = try MockServer { _,_ in .init(status:404) }; remote("http://127.0.0.1:\(plain.port)/app.git")
        _ = await failure { _ = try await Repository.fetch(lab.source,remote:"origin",target:"main",integration:item,timeout:20) { _ in token } }
        precondition(!plain.requests.isEmpty && !plain.requests.contains { $0.localizedCaseInsensitiveContains("authorization") })
        // 응답하지 않는 서버
        let silent = try MockServer { _,_ in nil }; remote("http://127.0.0.1:\(silent.port)/app.git"); let quiet = await lab.check(timeout:1); expect(quiet,.failed); precondition(quiet!.note!.contains("1초"))
        print("시간 초과와 자식 프로세스 종료, SSH 옵션, 토큰 비노출, redirect 통과")
    }

    /// 독립 검토에서 찾은 문제. 앞의 숫자는 검토 보고의 항목 번호이다.
    static let regressions: [(String,@Sendable () async throws -> Void)] = [
        ("1a 되돌린 변경을 다시 커밋(fast-forward)",{
            let lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); expect(await lab.check(),.merged,1,1)
            Lab.git(lab.remote,["revert","--no-edit","HEAD"]); lab.pull(); lab.commit(lab.folder,"a.txt","a\n"); expect(await lab.check(),.partial,1,2)
            lab.push(); lab.commit(lab.remote,"o.txt","o\n"); Lab.git(lab.remote,["cherry-pick","story"]); expect(await lab.check(),.merged,2,2)
        }),
        ("1b 되돌린 변경을 다시 커밋(rebase merge)",{
            let lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.push(); lab.commit(lab.remote,"o.txt","o\n"); Lab.git(lab.remote,["cherry-pick","story"]); expect(await lab.check(),.merged,1,1)
            Lab.git(lab.remote,["revert","--no-edit","HEAD"]); lab.pull("--rebase"); lab.commit(lab.folder,"a.txt","a\n"); expect(await lab.check(),.unmerged,0,1)
        }),
        ("1c 되돌린 변경을 다시 커밋(Change-Id)",{
            let lab = try Lab(), message = "story\n\nChange-Id: I" + String(repeating:"e5f6",count:10), now = Int(Date().timeIntervalSince1970)
            lab.commit(lab.folder,"a.txt","a\n",message,date:now); lab.push(); lab.commit(lab.remote,"o.txt","o\n"); Lab.git(lab.remote,["cherry-pick","story"],date:now); expect(await lab.check(),.merged,1,1)
            Lab.git(lab.remote,["revert","--no-edit","HEAD"]); lab.pull(); lab.commit(lab.folder,"a.txt","a, 다시\n",message,date:now+30); expect(await lab.check(),.partial,1,2)
        }),
        ("1d 되돌린 변경을 다시 커밋(squash)",{
            let lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.commit(lab.folder,"a.txt","a\nb\n"); lab.push(); lab.commit(lab.remote,"o.txt","o\n"); lab.squash(); expect(await lab.check(),.merged,2,2)
            Lab.git(lab.remote,["revert","--no-edit","HEAD"]); lab.pull(); lab.commit(lab.folder,"a.txt","a\n"); lab.commit(lab.folder,"a.txt","a\nb\n"); expect(await lab.check(),.partial,2,4)
            lab.push(); lab.squash(); expect(await lab.check(),.merged,4,4)
        }),
        ("2a 소스 폴더의 checkout(원격 없음)",{
            let lab = try Lab(remote:false); lab.commit(lab.folder,"a.txt","a\n")
            Lab.git(lab.source,["checkout","-q","-b","other"]); Lab.git(lab.source,["merge","-q","--no-ff","--no-edit","orch/\(lab.story.workID!)"]); let check = await lab.check(); expect(check,.unmerged,0,1); precondition(check?.target == "main")
        }),
        ("2b 소스 폴더의 checkout(origin/HEAD 없음)",{
            let lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.push(); Lab.git(lab.source,["symbolic-ref","-d","refs/remotes/origin/HEAD"])
            Lab.git(lab.remote,["branch","dev","story"]); Lab.git(lab.source,["fetch","-q"]); Lab.git(lab.source,["checkout","-q","-b","dev","origin/dev"]); let check = await lab.check(); expect(check,.unmerged,0,1); precondition(check?.target == "main")
        }),
        ("2c 대상 브랜치를 알 수 없는 기존 스토리",{
            var lab = try Lab(remote:false); lab.commit(lab.folder,"a.txt","a\n"); lab.story.sourceBranch = nil; Lab.git(lab.source,["merge","-q","--no-edit","orch/\(lab.story.workID!)"])
            await lab.apply(); expect(lab.story.mergeCheck,.failed); precondition(lab.story.folder == .active && lab.story.mergeCheck!.note!.contains("저장소 탭"))
            lab.config.repository = RepositoryLink(target:"main"); await lab.apply(); precondition(lab.story.folder == .done)
        }),
        ("3a 전역 ignore의 기본 경로",{
            let home = Lab.root.appendingPathComponent("home"), lab = try Lab(); lab.write(home,".config/git/ignore","**/.claude/settings.local.json\n"); lab.commit(lab.folder,"a.txt","a\n")
            lab.write(lab.folder,".claude/settings.local.json","{}"); expect(await lab.check(),.unmerged,0,1)
            lab.write(lab.folder,".claude/other.json","{}"); expect(await lab.check(),.dirty)
        }),
        ("3b 전역 설정의 core.excludesFile",{
            // 경로는 저장소마다 한 번만 찾으므로 작업 폴더를 만들기 전에 설정한다
            let home = Lab.root.appendingPathComponent("home"); try "*.global\n".write(to:home.appendingPathComponent("my-ignore"),atomically:true,encoding:.utf8)
            try "[core]\n\texcludesFile = ~/my-ignore\n[diff]\n\tnoprefix = true\n".write(to:home.appendingPathComponent(".gitconfig"),atomically:true,encoding:.utf8)
            let lab = try Lab(), own = try Lab(), rules = own.source.deletingLastPathComponent().appendingPathComponent("repo-ignore")
            lab.write(lab.folder,"x.global","x"); lab.write(lab.folder,"base.txt","changed\n")
            precondition(Worktree.changedFiles(lab.folder) == ["base.txt"],"\(Worktree.changedFiles(lab.folder))"); let text = try Worktree.diff(lab.folder); precondition(text.contains("--- a/base.txt"),text)
            // 저장소에서 따로 지정한 값이 우선한다
            try "*.local\n".write(to:rules,atomically:true,encoding:.utf8); Lab.git(own.source,["config","core.excludesFile",rules.path])
            let folder = try Worktree.prepare(path:own.source.path,id:UUID()); own.write(folder,"x.local","x"); own.write(folder,"x.global","x")
            try FileManager.default.removeItem(at:home.appendingPathComponent(".gitconfig")); precondition(Worktree.changedFiles(folder) == ["x.global"],"\(Worktree.changedFiles(folder))")
        }),
        ("4a 여러 줄로 접힌 trailer",{
            let lab = try Lab(), message = "story\n\nChange-Id: I" + String(repeating:"e5f6",count:10) + "\n more\n"
            lab.commit(lab.folder,"a.txt","a\n",message); lab.commit(lab.folder,"b.txt","b\n",message); expect(await lab.check(),.unmerged,0,2)
        }),
        ("4b 서명된 커밋과 log.showSignature",{
            let lab = try Lab(), gpg = Lab.root.appendingPathComponent("gpg-\(UUID().uuidString)")
            try "#!/bin/sh\ncase \"$*\" in *--verify*) echo '[GNUPG:] GOODSIG 1 T'; echo 'gpg: checked' >&2; exit 0;; esac\ncat > /dev/null; echo '[GNUPG:] SIG_CREATED D 1 8 00 1 X' >&2; printf -- '-----BEGIN PGP SIGNATURE-----\\n\\nx\\n-----END PGP SIGNATURE-----\\n'\n".write(to:gpg,atomically:true,encoding:.utf8)
            try FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:gpg.path)
            for (key,value) in ["gpg.program":gpg.path,"commit.gpgSign":"true","log.showSignature":"true"] { Lab.git(lab.source,["config",key,value]) }
            lab.commit(lab.folder,"a.txt","a\n"); lab.commit(lab.folder,"b.txt","b\n"); precondition(Lab.git(lab.folder,["cat-file","-p","HEAD"]).contains("gpgsig")); expect(await lab.check(),.unmerged,0,2)
        }),
        ("4c 출력을 바꾸는 저장소 설정",{
            let lab = try Lab(), settings = ["log.follow":"true","log.showRoot":"false","log.mailmap":"true","log.decorate":"full","log.abbrevCommit":"true","log.date":"relative","format.pretty":"fuller","color.ui":"always","color.diff":"always","column.ui":"always",
                "diff.noprefix":"true","diff.mnemonicPrefix":"true","diff.renames":"copies","diff.submodule":"log","diff.ignoreSubmodules":"all","diff.context":"0","diff.wsErrorHighlight":"all","diff.relative":"true","diff.external":"/usr/bin/false",
                "status.short":"true","status.branch":"true","status.showStash":"true","status.showUntrackedFiles":"no","status.relativePaths":"false","core.quotePath":"true","core.abbrev":"5"]
            for (key,value) in settings { Lab.git(lab.source,["config",key,value]) }
            lab.write(lab.folder,"새 파일.txt","x"); let dirty = await lab.check(); expect(dirty,.dirty); precondition(dirty?.note == "새 파일.txt"); try FileManager.default.removeItem(at:lab.folder.appendingPathComponent("새 파일.txt"))
            lab.commit(lab.folder,"a.txt","a\n"); lab.commit(lab.folder,"a.txt","a\nb\n"); expect(await lab.check(),.unmerged,0,2)
            precondition(Worktree.changedFiles(lab.folder,base:lab.story.baseCommit) == ["a.txt"]); let text = try Worktree.diff(lab.folder,base:lab.story.baseCommit); precondition(text.contains("+a\n+b") && !text.contains("\u{1b}"),text)
            lab.push(); lab.commit(lab.remote,"o.txt","o\n"); lab.squash(); expect(await lab.check(),.merged,2,2)
        }),
        ("6 merge된 파일을 삭제",{
            let lab = try Lab(); lab.commit(lab.folder,"x.txt","x\n"); lab.commit(lab.folder,"y.txt","y\n"); lab.push(); Lab.git(lab.remote,["cherry-pick","story"]); expect(await lab.check(),.partial,1,2)
            Lab.git(lab.folder,["rm","-q","x.txt","y.txt"]); Lab.git(lab.folder,["commit","-qm","delete"]); expect(await lab.check(),.partial,1,3)
        }),
        ("7a merge된 뒤 서버의 브랜치에 맞춤",{
            var lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.commit(lab.folder,"a.txt","a\nb\n"); lab.push(); lab.commit(lab.remote,"o.txt","o\n"); lab.squash()
            lab.story.step = 6; await lab.apply(); expect(lab.story.mergeCheck,.merged,2,2); Lab.git(lab.folder,["fetch","-q","origin"]); Lab.git(lab.folder,["reset","-q","--hard","origin/main"])
            await lab.apply(); expect(lab.story.mergeCheck,.merged,2,2); lab.story.step = 7; await lab.apply(); precondition(lab.story.folder == .done)
        }),
        ("7b reflog가 만료된 뒤 merge",{
            var lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); await lab.apply(); expect(lab.story.mergeCheck,.unmerged,0,1)
            Lab.git(lab.folder,["reflog","expire","--expire=all","--all"]); lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); await lab.apply(); expect(lab.story.mergeCheck,.merged,1,1); precondition(lab.story.folder == .done)
        }),
        ("7c 기록과 이전 결과가 없는 스토리",{
            for saved in [true,false] {
                var lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); Lab.git(lab.folder,["reflog","expire","--expire=all","--all"]); if !saved { lab.story.baseCommit = nil }
                await lab.apply(); expect(lab.story.mergeCheck,.empty); precondition(lab.story.mergeCheck!.summary.contains("기록이 없음") && lab.story.folder == .active && lab.story.movable(connected:true),"\(lab.story.mergeCheck!)")
            }
            // 대상 브랜치만 가져온 스토리는 지금처럼 커밋이 없다고 표시한다
            var lab = try Lab(); lab.commit(lab.remote,"t.txt","t\n"); lab.pull(); await lab.apply(); expect(lab.story.mergeCheck,.empty); precondition(lab.story.mergeCheck?.summary == "스토리에서 만든 커밋 없음")
        }),
        ("7d 확인 실패와 미커밋 변경을 거친 뒤",{
            var lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); lab.story.step = 6; await lab.apply(); expect(lab.story.mergeCheck,.merged,1,1)
            Lab.git(lab.folder,["reflog","expire","--expire=all","--all"]); let moved = lab.remote.appendingPathExtension("moved"); try FileManager.default.moveItem(at:lab.remote,to:moved); await lab.apply(); expect(lab.story.mergeCheck,.failed); try FileManager.default.moveItem(at:moved,to:lab.remote)
            lab.write(lab.folder,"n.txt","n"); await lab.apply(); expect(lab.story.mergeCheck,.dirty); try FileManager.default.removeItem(at:lab.folder.appendingPathComponent("n.txt")); await lab.apply(); expect(lab.story.mergeCheck,.merged,1,1)
        }),
        ("7e 대상 브랜치를 바꾸고 맞춤",{ try await gone(renamed:true) }),
        ("7f 강제로 되돌린 대상 브랜치에 맞춤",{ try await gone(renamed:false) }),
        ("7g 대상을 바꾸고 맞춘 뒤 미커밋 변경을 거침",{ try await gone(renamed:true,dirty:true) }),
        ("7h 되돌린 대상에 맞춘 뒤 미커밋 변경을 거침",{ try await gone(renamed:false,dirty:true) }),
        ("7i 서버의 상태로 merge를 확인한 뒤 맞춤",{
            var lab = try Lab(); let server = try MockServer { _,_ in MockServer.json([["state":"merged","target_branch":"main"]]) }, item = Integration(name:"L",address:"http://127.0.0.1:\(server.port)"); lab.config.repository = RepositoryLink(integration:item.id,project:"g/p")
            lab.commit(lab.folder,"a.txt","a\n"); lab.commit(lab.remote,"a.txt","edited\n"); lab.story.step = 6; lab.story.accept(await lab.run([item],20,{ _ in "tok" })!); expect(lab.story.mergeCheck,.merged,1,1); precondition(lab.story.mergeCheck?.seen == nil)
            Lab.git(lab.folder,["fetch","-q","origin"]); Lab.git(lab.folder,["reset","-q","--hard","origin/main"]); lab.story.step = 7; lab.story.accept(await lab.run([item],20,{ _ in "tok" })!); expect(lab.story.mergeCheck,.merged,1,1)
        }),
        ("8a 파일 이름을 바꾼 스토리의 squash",{
            let lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); Lab.git(lab.folder,["mv","a.txt","b.txt"]); Lab.git(lab.folder,["commit","-qm","rename"]); expect(await lab.check(),.unmerged,0,2)
            lab.push(); lab.commit(lab.remote,"o.txt","o\n"); lab.squash(); expect(await lab.check(),.merged,2,2)
        }),
        ("8b 임시 파일을 지운 스토리의 squash",{
            let lab = try Lab(); lab.commit(lab.folder,"0.tmp","t\n"); lab.write(lab.folder,"z.txt","z\n"); Lab.git(lab.folder,["rm","-q","0.tmp"]); lab.commit(lab.folder,"z.txt","z\n"); expect(await lab.check(),.unmerged,0,2)
            lab.push(); lab.commit(lab.remote,"o.txt","o\n"); lab.squash(); expect(await lab.check(),.merged,2,2)
        }),
        ("9a merge 커밋으로 들어간 뒤 pull",{
            let lab = try Lab(); lab.commit(lab.folder,"mine.swift","func alpha() {}\n"); lab.push(); Lab.git(lab.remote,["merge","-q","--no-ff","--no-edit","story"]); lab.commit(lab.remote,"theirs.swift","func gamma() {}\n"); lab.pull()
            lab.commit(lab.folder,"mine2.swift","func beta() {}\n"); try same(lab,["mine.swift","mine2.swift"],missing:["gamma"])
            lab.write(lab.folder,"mine3.swift","func delta() {}\n"); lab.write(lab.folder,"base.txt","edited\n"); try same(lab,["base.txt","mine.swift","mine2.swift","mine3.swift"],missing:["gamma"])
        }),
        ("9b cherry-pick으로 들어간 뒤 pull --rebase",{
            let lab = try Lab(); lab.commit(lab.folder,"mine.swift","func alpha() {}\nfunc beta() {}\n"); lab.push(); lab.commit(lab.remote,"theirs.swift","func gamma() {}\n"); Lab.git(lab.remote,["cherry-pick","story"]); lab.pull("--rebase"); try same(lab,["mine.swift"],missing:["gamma"])
        }),
        ("9c squash로 들어간 뒤 pull",{
            let lab = try Lab(); lab.commit(lab.folder,"mine.swift","func alpha() {}\n"); lab.commit(lab.folder,"old.swift","func beta() {}\n"); Lab.git(lab.folder,["mv","old.swift","new.swift"]); Lab.git(lab.folder,["commit","-qm","rename"])
            lab.push(); lab.commit(lab.remote,"theirs.swift","func gamma() {}\n"); lab.squash(); lab.pull(); try same(lab,["mine.swift","new.swift"],missing:["gamma"])
        }),
        ("9d 버린 커밋, 충돌을 고친 merge, 기록 없음",{
            var lab = try Lab(); lab.commit(lab.folder,"drop.swift","func gamma() {}\n"); Lab.git(lab.folder,["reset","-q","--hard","HEAD~1"]); lab.commit(lab.folder,"mine.swift","func alpha() {}\nfunc beta() {}\n"); try same(lab,["mine.swift"],missing:["gamma"])
            Lab.git(lab.folder,["reflog","expire","--expire=all","--all"]); try same(lab,["mine.swift"],missing:["gamma"])
            lab = try Lab(); lab.commit(lab.folder,"mine.swift","func alpha() {}\n"); lab.commit(lab.remote,"mine.swift","// theirs\n"); Lab.git(lab.folder,["fetch","-q","origin"]); Lab.git(lab.folder,["merge","-q","-s","ours","--no-commit","origin/main"])
            lab.write(lab.folder,"mine.swift","// theirs\nfunc alpha() {}\nfunc beta() {}\n"); Lab.git(lab.folder,["add","."]); Lab.git(lab.folder,["commit","-qm","merge"]); try same(lab,["mine.swift"],missing:["gamma"])
        }),
        ("10a merge한 뒤 들여쓰기만 amend",{
            var lab = try Lab(); lab.commit(lab.folder,"a.py","def f():\n  return 1\n"); lab.push(); lab.commit(lab.remote,"o.txt","o\n"); Lab.git(lab.remote,["cherry-pick","story"]); await lab.apply(); precondition(lab.story.folder == .done)
            lab.write(lab.folder,"a.py","def f():\n        return 1\n"); Lab.git(lab.folder,["commit","-qa","--amend","--no-edit"]); await lab.apply(); precondition(lab.story.folder == .active,"\(lab.story.mergeCheck!)")
        }),
        ("10b Gerrit의 오류 문구",{
            let server = try MockServer { _,_ in .init(status:401) }, item = Integration(name:"G",kind:.gerrit,address:"http://127.0.0.1:\(server.port)",username:"me")
            for secret in ["pw","a b"] { do { _ = try await item.verify(secret); preconditionFailure() } catch { precondition(error.localizedDescription.contains("HTTP 비밀번호") && !error.localizedDescription.contains("토큰"),error.localizedDescription) } }
        }),
        ("10c 바뀐 것이 없을 때의 판정 생략",{
            // 이전 결과를 그대로 썼는지는 일부러 다르게 저장한 커밋 수로 구분한다
            var lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); await lab.apply(); lab.story.mergeCheck!.total = 99; await lab.apply(); expect(lab.story.mergeCheck,.unmerged,0,99)
            lab.commit(lab.remote,"o.txt","o\n"); await lab.apply(); expect(lab.story.mergeCheck,.unmerged,0,1)
            lab.story.mergeCheck!.total = 99; lab.commit(lab.folder,"b.txt","b\n"); await lab.apply(); expect(lab.story.mergeCheck,.unmerged,0,2)
            // 연동을 추가하면 서버에 물어보고, 서버의 상태로 판정한 결과는 연동을 지운 뒤에 그대로 쓰지 않는다
            let server = try MockServer { _,_ in MockServer.json([["state":"merged","target_branch":"main"]]) }, item = Integration(name:"L",address:"http://127.0.0.1:\(server.port)"); lab.config.repository = RepositoryLink(integration:item.id,project:"g/p"); lab.story.step = 6
            lab.story.accept(await lab.run([item],20,{ _ in "tok" })!); expect(lab.story.mergeCheck,.merged,2,2); await lab.apply(); expect(lab.story.mergeCheck,.unmerged,0,2)
            // Git으로 merge를 확인한 결과는 서버에 다시 물어보지 않는다
            lab.push(); Lab.git(lab.remote,["merge","-q","--no-ff","--no-edit","story"]); await lab.apply(); lab.story.mergeCheck!.total = 99; let count = server.requests.count
            lab.story.accept(await lab.run([item],20,{ _ in "tok" })!); expect(lab.story.mergeCheck,.merged,2,99); precondition(server.requests.count == count)
            // 내용까지 비교했다는 표시가 없는 이전 버전의 결과는 한 번 다시 판정한다
            lab.story.mergeCheck!.exact = nil; await lab.apply(); expect(lab.story.mergeCheck,.merged,2,2)
        }),
        ("11a 올리지 않은 amend(연동 없음)",{
            let (lab,now) = (try Lab(),Int(Date().timeIntervalSince1970)); amended(lab,now); expect(await lab.check(),.unmerged,0,1)
            // 뒤에 올린 커밋이 더 있으면 일부만 merge된 것이다
            lab.commit(lab.folder,"b.txt","b\n"); lab.push(); Lab.git(lab.remote,["cherry-pick","story"]); expect(await lab.check(),.partial,1,2)
            // amend한 변경을 되돌려 남은 변경이 없어도, 예전 버전은 대상 브랜치에 있으므로 커밋이 없는 스토리로 보지 않는다
            let undone = try Lab(); amended(undone,now); Lab.git(undone.folder,["revert","--no-edit","HEAD"]); expect(await undone.check(),.unmerged,0,2)
        }),
        ("11b amend해서 올린 뒤 서버에서 내용을 고침(연동 없음)",{
            let (lab,now) = (try Lab(),Int(Date().timeIntervalSince1970)); lab.commit(lab.folder,"a.txt","a\n",story,date:now-3600); amend(lab,"a, 다시 올린 내용\n",now-1800)
            lab.commit(lab.remote,"a.txt","a, 리뷰에서 수정\n",story,date:now-600); let check = await lab.check(); expect(check,.merged,1,1); precondition(check?.exact == false)
        }),
        ("11c 올리지 않은 amend(Gerrit)",{
            var lab = try Lab(); let now = Int(Date().timeIntervalSince1970), gerrit = try Gerrit(); lab.config.repository = gerrit.link
            let (old,new) = amended(lab,now)
            for revisions in [[old],nil] { gerrit.revisions = revisions; expect(await lab.check([gerrit.item],secret:gerrit.secret),.unmerged,0,1) }
            precondition(gerrit.server.requests.count == 2 && gerrit.server.requests.allSatisfy { $0.contains("&o=ALL_REVISIONS ") })
            gerrit.revisions = [old,new]; expect(await lab.check([gerrit.item],secret:gerrit.secret),.merged,1,1)
            // 내용이 같은 커밋은 서버에 물어보지 않고 판정한다
            lab.commit(lab.folder,"b.txt","b\n"); lab.push(); Lab.git(lab.remote,["cherry-pick","story"]); gerrit.revisions = [old]; expect(await lab.check([gerrit.item],secret:gerrit.secret),.partial,1,2)
        }),
        ("11d 서버에서 내용을 고침(Gerrit)",{
            var lab = try Lab(); let now = Int(Date().timeIntervalSince1970), gerrit = try Gerrit(); lab.config.repository = gerrit.link
            let sha = lab.commit(lab.folder,"a.txt","a\n",story,date:now-3600), edited = lab.commit(lab.remote,"a.txt","a, 리뷰에서 수정\n",story,date:now-600)
            gerrit.revisions = [sha,edited]; expect(await lab.check([gerrit.item],secret:gerrit.secret),.merged,1,1)
            // 그 변경을 되돌린 커밋은 아직 merge되지 않았다
            Lab.git(lab.folder,["revert","--no-edit","HEAD"]); expect(await lab.check([gerrit.item],secret:gerrit.secret),.partial,1,2)
        }),
        ("11e Change-Id만 보고 인정한 뒤 연동을 추가",{
            var lab = try Lab(); let now = Int(Date().timeIntervalSince1970), gerrit = try Gerrit(); lab.config.repository = gerrit.link; lab.story.step = 6
            let sha = lab.commit(lab.folder,"a.txt","a\n",story,date:now-3600), edited = lab.commit(lab.remote,"a.txt","a, 리뷰에서 수정\n",story,date:now-600)
            await lab.apply(); expect(lab.story.mergeCheck,.merged,1,1)
            // 연동이 없는 동안에는 다시 판정하지 않는다
            lab.story.mergeCheck!.total = 99; await lab.apply(); expect(lab.story.mergeCheck,.merged,1,99)
            for (revisions,state) in [([edited],MergeCheck.State.unmerged),([sha,edited],.merged)] { gerrit.revisions = revisions; expect(await lab.check([gerrit.item],secret:gerrit.secret),state,nil,1) }
        }),
        ("12a 완료한 뒤 대상 브랜치를 바꿈",{
            var lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.push(); Lab.git(lab.remote,["checkout","-q","-b","dev"]); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); Lab.git(lab.remote,["checkout","-q","main"])
            let dev = RepositoryLink(target:"dev"), main = RepositoryLink(target:"main")
            lab.config.repository = dev; await lab.apply(); let done = lab.story; precondition(done.folder == .done && done.mergeCheck?.target == "dev" && !done.movable(connected:true))
            // 완료할 때의 상태를 유지하는지. `changed`는 달라진 지금 대상이고, 그때만 사용자가 되돌릴 수 있다
            func kept(_ changed:String?,line:UInt = #line) {
                precondition(lab.story.folder == .done && lab.story.completedAt == done.completedAt && lab.story.history == done.history && lab.story.mergeCheck?.target == "dev" && lab.story.mergeCheck?.state == .merged,"\(line)행 \(lab.story.mergeCheck!)")
                precondition(lab.story.mergeCheck?.changed == changed && lab.story.movable(connected:true) == (changed != nil) && (lab.story.mergeCheck?.changeNote?.contains(changed!) ?? (changed == nil)),"\(line)행 \(lab.story.mergeCheck!)")
            }
            func target() throws -> String? { try Repository.reviewSource(lab.story,config:lab.config,integrations:[])?.target }
            await lab.apply(); kept(nil)
            // 대상을 바꿔도 새 대상을 가져오지 않고 완료를 유지하며, 원래대로 돌리면 되돌리는 버튼도 없어진다
            lab.config.repository = main; for _ in 0..<2 { await lab.apply(); kept("main") }; var shown = try target(); precondition(shown == "dev")
            precondition(Lab.git(lab.source,["for-each-ref",Repository.tracking("origin","main")]).isEmpty)
            lab.config.repository = RepositoryLink(remote:"none"); await lab.apply(); kept("main"); lab.config.repository = dev; await lab.apply(); kept(nil)
            // 예전 버전의 결과도 다시 판정하지 않고 완료를 유지한다
            for link in [dev,main] { lab.story = done; lab.story.mergeCheck!.exact = nil; lab.config.repository = link; await lab.apply(); kept(link == main ? "main" : nil); precondition(lab.story.mergeCheck?.exact == nil) }
            lab.story.mergeCheck!.target = ""; lab.story.mergeCheck!.changed = nil; await lab.apply(); precondition(lab.story.folder == .done && !lab.story.movable(connected:true))
            // 직접 완료로 옮긴 스토리는 그대로 되돌릴 수 있다
            var other = try Lab(); await other.apply(); other.story.complete(); other.config.repository = dev; await other.apply(); precondition(other.story.folder == .done && other.story.movable(connected:true) && other.story.mergeCheck?.changed == nil)
            // 되돌리면 새 대상으로 판정하고, 예전 대상의 결과로 다시 완료하지 않는다
            lab.story = done; await lab.apply(); kept("main"); lab.story.reactivate()
            for _ in 0..<2 { await lab.apply(); expect(lab.story.mergeCheck,.unmerged,0,1); shown = try target(); precondition(lab.story.folder == .active && lab.story.mergeCheck?.target == "main" && lab.story.mergeCheck?.changed == nil && !lab.story.movable(connected:true) && shown == "main") }
            // 완료한 뒤 두 대상 중 한 곳의 커밋을 가져오기만 하면 완료를 유지하고, 새로 커밋하면 지금 대상으로 판정한다
            lab.story = done; lab.commit(lab.remote,"m.txt","m\n"); lab.pull(); await lab.apply(); kept("main"); precondition(lab.story.mergedTip == Lab.git(lab.folder,["rev-parse","HEAD"]) && lab.story.mergedTip != done.mergedTip)
            Lab.git(lab.remote,["checkout","-q","dev"]); lab.commit(lab.remote,"d.txt","d\n"); Lab.git(lab.remote,["checkout","-q","main"]); Lab.git(lab.folder,["pull","-q","--no-rebase","--no-edit","origin","dev"]); await lab.apply(); kept("main")
            lab.commit(lab.folder,"b.txt","b\n"); await lab.apply(); precondition(lab.story.folder == .active && lab.story.mergedTip == nil && lab.story.mergeCheck?.target == "main"); await lab.apply(); precondition(lab.story.folder == .active && lab.story.mergeCheck?.merged == 0,"\(lab.story.mergeCheck!)")
            Lab.git(lab.folder,["reset","-q","--hard",done.mergedTip!]); lab.story = done; lab.write(lab.folder,"a.txt","고치는 중\n"); await lab.apply(); expect(lab.story.mergeCheck,.dirty); precondition(lab.story.folder == .active); Lab.git(lab.folder,["checkout","-q","--","a.txt"])
            // 되돌린 뒤 새 대상에도 들어가면 새 대상으로 완료한다
            lab.story = done; await lab.apply(); lab.story.reactivate(); Lab.git(lab.remote,["merge","-q","--no-ff","--no-edit","story"]); await lab.apply(); precondition(lab.story.folder == .done && lab.story.mergeCheck?.target == "main" && !lab.story.movable(connected:true))
            lab.story = done; Lab.git(lab.source,["worktree","remove","--force",lab.folder.path]); await lab.apply(); precondition(lab.story.folder == .done && lab.story.mergeCheck == done.mergeCheck)
        }),
        ("13a 원격과 연동의 주소",{
            let lab = try Lab(), secret: Repository.Secret = { _ in "tok" }
            func keys(_ url:String,_ address:String) async throws -> [String] {
                Lab.git(lab.source,["remote","set-url","origin",url]); return try await Repository.config(lab.source,"origin",Integration(name:"L",address:address),secret).map(\.0)
            }
            for (url,address) in [("https://git.example.com/lib/app.git","https://git.example.com"),("https://me@Git.Example.com:443/lib/app.git","https://git.example.com/"),("https://git.example.com/lib/app.git","https://git.example.com:443"),("http://127.0.0.1/app.git","http://127.0.0.1:80"),("https://git.example.com:8443/app.git","https://git.example.com:8443")] {
                let found = try await keys(url,address); precondition(found.count == (url.hasPrefix("http:") ? 4 : 3) && found[0].hasSuffix("/.extraHeader") && found.contains(found[0].replacingOccurrences(of:".extraHeader",with:".proxy")) == url.hasPrefix("http:"),"\(url) \(address) \(found)")
                // Git도 같은 주소로 보고 헤더를 보내는지 확인한다
                precondition(Lab.git(lab.source,["-c",found[0] + "=X","config","--get-urlmatch","http.extraHeader",url]) == "X",url)
            }
            for (url,address) in [("http://127.0.0.1/app.git","https://127.0.0.1"),("https://git.example.com/app.git","https://git.example.com:8443"),("https://git.example.com:8443/app.git","https://git.example.com"),("https://git.example.com.evil.com/app.git","https://git.example.com"),("https://other.example.com/app.git","https://git.example.com"),("ssh://git@git.example.com/app.git","https://git.example.com"),("git@git.example.com:app.git","https://git.example.com"),("/tmp/app.git","https://git.example.com")] {
                let found = try await keys(url,address); precondition(found.isEmpty,"\(url) \(address) \(found)")
            }
            // 다른 서버이면 키체인도 읽지 않는다
            Lab.git(lab.source,["remote","set-url","origin","https://git.example.com:8443/app.git"]); _ = try await Repository.config(lab.source,"origin",Integration(name:"L",address:"https://git.example.com")) { _ in preconditionFailure() }
        }),
        ("14a 키체인 확인 창에 답하지 않음",{ try await unanswered() }),
        ("15a 일부만 merge된 리뷰에서 구현으로 돌아감",{
            var lab = try Lab(); lab.commit(lab.folder,"mine.swift","func alpha() {}\n"); lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); lab.commit(lab.folder,"mine2.swift","func beta() {}\n"); await lab.apply(); expect(lab.story.mergeCheck,.partial,1,2)
            let note = "빈 목록의 안내 문구를 고쳐 주세요."; lab.story.rework(source:note,tests:"")
            precondition(lab.story.step == 3 && lab.story.revisions[3] == note && lab.story.repairReason == nil && lab.story.history.last == "테스트 완료 → 구현 · 리뷰 의견 반영 · 소스: " + note && !lab.story.history.contains { $0.contains("실패") || $0.contains("결함") },"\(lab.story.history)")
            try same(lab,["mine.swift","mine2.swift"],missing:["gamma"])
            lab.write(lab.folder,"mine2.swift","func beta() {} // 수정\n"); lab.story.step = 7; await lab.apply(); expect(lab.story.mergeCheck,.dirty); precondition(lab.story.folder == .active)
            Lab.git(lab.folder,["commit","-qam","review"]); await lab.apply(); expect(lab.story.mergeCheck,.partial,1,3); precondition(lab.story.folder == .active)
            lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); await lab.apply(); expect(lab.story.mergeCheck,.merged,3,3); precondition(lab.story.folder == .done)
            // 커밋한 테스트의 등록은 돌아간 뒤에도 남아 테스트 단계에서 그대로 실행한다.
            var tested = try Lab(); let file = "tests/mine_test.swift"; tested.commit(tested.folder,file,"assert(true)\n"); tested.story.testFiles = [4:[file]]; tested.story.rework(source:note,tests:"")
            var next = tested.story; next.step = 4; next.recoverTestFiles(); precondition(next.testFiles == [4:[file]] && next.testRoot != nil,"\(next.history)")
        }),
        ("15b merge를 확인하기 전에 구현으로 돌아감",{
            var lab = try Lab(); lab.commit(lab.folder,"mine.swift","func alpha() {}\n"); lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"])
            lab.story.rework(source:"이름을 바꿔 주세요.",tests:""); await lab.apply(); expect(lab.story.mergeCheck,.merged,1,1); precondition(lab.story.step == 3 && lab.story.folder == .active)
            lab.commit(lab.remote,"theirs.swift","func gamma() {}\n"); lab.pull(); try same(lab,["mine.swift"],missing:["beta","gamma"])
            lab.write(lab.folder,"mine.swift","func alpha() {}\nfunc beta() {}\n"); lab.story.step = 7; await lab.apply(); expect(lab.story.mergeCheck,.dirty); precondition(lab.story.folder == .active)
            Lab.git(lab.folder,["commit","-qam","review"]); await lab.apply(); expect(lab.story.mergeCheck,.partial,1,2); precondition(lab.story.folder == .active)
        }),
        ("15c 리뷰가 아니거나 내용이 없으면 바꾸지 않음",{
            var review = Feature.samples[3]; review.workID = UUID()
            var done = review; done.complete(); var testing = review; testing.step = 6
            let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
            for (story,source,tests) in [(review,"",""),(review," \n "," \t"),(done,"고쳐 주세요.","고쳐 주세요."),(testing,"고쳐 주세요.","고쳐 주세요.")] {
                var next = story; next.rework(source:source,tests:tests); let before = try encoder.encode(story), after = try encoder.encode(next); precondition(before == after,"\(next.history)")
            }
        }),
        ("15d 리뷰의 테스트 의견을 커밋한 기존 테스트에 전달",{
            for merged in [false,true] {
                var lab = try Lab(); let sample = Feature.samples[3]   // 스토리를 만들기 전의 예시에서 설계를 가져온다.
                lab.story.designLevel = 2; lab.story.edits = Dictionary(uniqueKeysWithValues:zip(sample.requirementIndices,sample.plans))
                lab.story.completedTasks = Set(sample.requirements.indices); lab.story.implementationNote = "mine.swift"
                let ids = (4...6).map { lab.story.automated($0).map(\.id) }; precondition(ids.allSatisfy { !$0.isEmpty },"\(ids)")
                let requests = lab.story.checks(5).map { check -> [String:Any] in
                    let contract = lab.story.plans[check.fr].endpoint.split(separator:" ")
                    return ["request":["method":String(contract[0]),"url":"{{baseURL}}" + contract[1]],"event":[["listen":"test","script":["exec":["pm.test('\(check.id)', function () { pm.response.to.have.status(\(check.expected.prefix(3))); });"]]]]]
                }
                let names = [4:"tests/mine_test.py",5:"orch.postman_collection.json",6:"orch.spec.ts"]
                let texts = [4:ids[0].map { "# \($0)\nassert True\n" }.joined(),
                             5:String(decoding:try JSONSerialization.data(withJSONObject:["info":["name":"orch"],"item":requests]),as:UTF8.self),
                             6:"import { test, expect } from '@playwright/test'\n" + ids[2].map { "test('\($0)', async ({ page }) => { await page.goto(process.env.ORCH_BASE_URL); await expect(page).toHaveTitle('a') })\n" }.joined()]
                for stage in 4...6 { lab.commit(lab.folder,names[stage]!,texts[stage]!) }
                if merged { lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); lab.pull() }
                lab.story.testFiles = names.mapValues { [$0] }
                let review = lab.story, note = "TEST-NOTE"
                lab.story.rework(source:"",tests:note)
                precondition(lab.story.step == 4 && lab.story.completedTasks == review.completedTasks && lab.story.implementationNote == "mine.swift" && lab.story.history.last == "테스트 완료 → 단위 테스트 · 리뷰 의견 반영 · 테스트: " + note,"\(lab.story.history)")
                var story = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(lab.story)); story.recoverTestFiles(); story.restoreProgress()
                precondition(story.step == 4 && story.revisions[3] == nil && (4...6).allSatisfy { story.revisions[$0] == note && story.testFiles?[$0] == [] },"\(story.history)")
                for stage in 4...6 {
                    story.step = stage
                    let old = story.oldTests(stage,root:lab.folder,base:story.baseCommit); precondition(old == [names[stage]!:texts[stage]!],"\(merged) \(stage) \(old.keys)")
                    let agent = try story.generatedFiles(#"{"files":{}}"#,stage:stage,written:[:],existing:old), answered = try story.generatedFiles(#"{"files":{}}"#,stage:stage,existing:old)
                    precondition(agent == old && answered == old)
                    let prompt = story.codePrompt(stage,failure:nil,old:old.keys.sorted())
                    precondition(prompt.contains("수정 요청 가운데 이 단계의 테스트에 해당하는 내용도 반영하세요.") && prompt.contains("files에는 고친 파일만 담고") && prompt.contains("수정 요청: " + note + "\n"),prompt)
                    story.registerTests(old.keys.sorted(),stage:stage)
                    precondition(story.revisions[stage] == nil && story.reviewNote(stage) == nil && (stage+1..<7).allSatisfy { story.reviewNote($0) == note })
                }
                // 소스와 테스트를 모두 적으면 각 단계의 에이전트는 자기 의견만 받는다.
                var both = review; both.rework(source:"SOURCE-NOTE",tests:note)
                func prompts(_ x:Feature) -> [String] { (3...6).map { x.codePrompt($0,failure:x.repairReason) } }
                func carried(_ x:Feature) -> Bool { prompts(x).dropFirst().contains { $0.contains(note) } }
                let first = prompts(both)
                let ask = "수정 요청에 적힌 내용을 반영하세요."
                precondition(both.step == 3 && first[0].contains("수정 요청: SOURCE-NOTE\n") && first[0].contains(ask) && !first[0].contains(note) && first.dropFirst().allSatisfy { $0.contains("수정 요청: " + note + "\n") && !$0.contains("SOURCE-NOTE") })
                // 구현을 통과하면 소스 의견은 지우고, 다시 구현할 때 전달하지 않는다.
                var done = both; done.completedTasks = Set(done.requirements.indices); done.implementationNote = "mine.swift"; done.advance()
                precondition(done.step == 4 && done.revisions[3] == nil && (4...6).allSatisfy { done.revisions[$0] == note },"\(done.step) \(done.revisions)")
                done.reopen(3,reason:"구현 결함"); done.repairReason = "빌드 오류"; let again = done.codePrompt(3,failure:done.repairReason)
                precondition(!again.contains("SOURCE-NOTE") && !again.contains(ask),again)
                // 구현이 실패하거나 설계를 바꿔도 아직 반영하지 않은 의견은 남는다.
                both.failed = true; both.repairReason = "빌드 오류"; let retry = prompts(both)[0]
                precondition(both.revisions[3] == "SOURCE-NOTE" && (4...6).allSatisfy { both.revisions[$0] == note } && retry.contains("수정 요청: SOURCE-NOTE\n") && retry.contains(ask),retry)
                both.invalidate(after:2); precondition((4...6).allSatisfy { both.revisions[$0] == note })
                both = review; both.rework(source:"SOURCE-NOTE",tests:note); both.step = 4
                for stage in 4...6 { both.registerTests([names[stage]!],stage:stage) }
                precondition(!carried(both))
                var defect = both; defect.classify(4,cause:"테스트 결함",note:"검증 오류"); precondition(!carried(defect))
                // 다음 리뷰에서는 지난 의견을 다시 전달하지 않는다.
                var next = review; next.rework(source:"SOURCE-NOTE",tests:note); next.step = 7; next.rework(source:"SECOND",tests:""); precondition(!carried(next) && next.revisions[3] == "SECOND")
                next.step = 7; next.rework(source:"",tests:"THIRD"); precondition(next.revisions[3] == nil)
                // 리뷰하는 동안 테스트를 옮겨서 커밋했으면, 소스 의견만 반영해도 옮긴 파일을 찾아서 중복해서 만들지 않는다.
                let moved = "tests/moved_test.py"; Lab.git(lab.folder,["mv",names[4]!,moved]); Lab.git(lab.folder,["commit","-qm","move"])
                var shifted = review; shifted.rework(source:"SOURCE-NOTE",tests:""); precondition(shifted.testFiles == [4:[],5:[names[5]!],6:[names[6]!]] && shifted.reviewNote(4) == nil,"\(shifted.testFiles ?? [:])")
                shifted.step = 4; let kept = shifted.oldTests(4,root:lab.folder,base:shifted.baseCommit); precondition(kept == [moved:texts[4]!],"\(merged) \(kept.keys)")
            }
        }),
        ("16a 직접 완료한 뒤 확인 결과가 와도 유지하고, 지금 확인으로 merge를 찾음",{
            for state in [MergeCheck.State.dirty,.unmerged,.partial,.failed] {
                var lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n")
                if state == .dirty { lab.write(lab.folder,"n.txt","n\n") }
                if state == .partial { lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); lab.commit(lab.folder,"b.txt","b\n") }
                if state == .failed { lab.config.repository = RepositoryLink(target:"none-such") }
                await lab.apply(); expect(lab.story.mergeCheck,state)
                lab.story.complete("직접 완료로 옮김"); let done = lab.story; precondition(done.completedAt != nil)
                for manual in [false,false,true] {
                    await lab.apply(manual:manual); expect(lab.story.mergeCheck,state)
                    precondition(lab.story.completedAt == done.completedAt && lab.story.mergedTip == nil && lab.story.movable(connected:true) && lab.story.history == done.history,"\(state) \(lab.story.history)")
                }
                if state == .dirty { Lab.git(lab.folder,["add","."]); Lab.git(lab.folder,["commit","-qm","n"]) }
                lab.config.repository = nil; lab.push(); Lab.git(lab.remote,["merge","-q","--ff-only","story"])
                let ref = Repository.tracking("origin","main"), seen = Lab.git(lab.source,["for-each-ref",ref])
                await lab.apply(); precondition(Lab.git(lab.source,["for-each-ref",ref]) == seen && lab.story.mergeCheck?.state != .merged && lab.story.folder == .done && lab.story.history == done.history,"\(state) \(lab.story.mergeCheck!)")
                await lab.apply(manual:true); expect(lab.story.mergeCheck,.merged)
                precondition(lab.story.completedAt == done.completedAt && lab.story.mergedTip == Lab.git(lab.folder,["rev-parse","HEAD"]) && !lab.story.movable(connected:true) && lab.story.history == done.history + ["merge 확인 · main에 merge됨"],"\(state) \(lab.story.history)")
                precondition(completions([lab.story]) == completions([done]))
                // merge가 확인된 뒤에는 자동으로 완료된 스토리와 같이, 새 변경이 생기면 진행 중으로 돌아간다.
                lab.write(lab.folder,"later.txt","l\n"); await lab.apply(); expect(lab.story.mergeCheck,.dirty)
                precondition(lab.story.folder == .active && lab.story.mergedTip == nil && lab.story.history.last == "완료 → 진행 중 · 커밋하지 않은 변경 있음 · later.txt","\(state) \(lab.story.history)")
            }
        }),
        ("16b 저장소 없이 직접 완료",{
            var story = Feature.samples[3]; story.workID = UUID(); story.workPath = nil; story.complete(); let done = story
            for state in [MergeCheck.State.dirty,.unmerged,.partial] { story.accept(Repository.Outcome(check:MergeCheck(state:state),base:nil)); precondition(story.completedAt == done.completedAt && story.history == done.history,"\(state)") }
        }),
    ]
    @MainActor static func unanswered() async throws {
        actor Count { var value = 0; func add() -> Int { value += 1; return value } }
        let count = Count(), (answer,allow) = AsyncStream<Void>.makeStream()
        func read(_ item:Integration) async -> String { do { return try await RepositorySecrets.read(item,limit:0.2) { _ in let n = await count.add(); for await _ in answer { break }; return Login(username:item.address,password:"tok\(n)") } ?? "없음" } catch { return error.localizedDescription } }
        func fails(_ item:Integration) async { let start = Date(), text = await read(item); precondition(text.contains("‘K’ 연동의 토큰 값을 읽지 못했습니다") && Date().timeIntervalSince(start) < 5,text) }
        func expect(_ item:Integration,_ token:String,_ windows:Int) async throws {
            var text = ""; for _ in 0..<100 where text != token { try await Task.sleep(nanoseconds:20_000_000); text = await read(item) }
            let total = await count.value; precondition(text == token && total == windows,"\(text) \(total)")
        }
        // 연결 확인에 실패한 이유가 저장돼도 확인 창은 하나만 뜨고, 늦게 허용하면 그 값을 쓴다
        var item = Integration(name:"K",address:"https://git.example.com"); RepositorySecrets.reset(); await fails(item); item.error = "연결하지 못했습니다."; await fails(item); allow.yield(); try await expect(item,"tok1",1)
        // 다시 확인하거나 연동을 고친 뒤에도 남아 있는 확인 창을 기다린다. 그 전에 읽기 시작한 값은 예전 토큰일 수 있으므로 보관하지 않고 다시 읽는다
        item.id = UUID(); await fails(item); RepositorySecrets.reset(); item.error = ""; await fails(item); let total = await count.value; precondition(total == 2,"\(total)")
        allow.yield(); allow.yield(); try await expect(item,"tok3",3)
    }
    static let story = "story\n\nChange-Id: I" + String(repeating:"a1b2",count:10)
    static func amend(_ lab:Lab,_ text:String,_ date:Int) { lab.write(lab.folder,"a.txt",text); Lab.git(lab.folder,["commit","-qa","--amend","--no-edit"],date:date) }
    /// 올린 뒤에 amend만 하고 다시 올리지 않은 상태에서, 올린 버전이 merge된 경우. 올린 커밋과 지금 커밋을 반환한다.
    @discardableResult static func amended(_ lab:Lab,_ now:Int) -> (old:String,new:String) {
        let old = lab.commit(lab.folder,"a.txt","a\n",story,date:now-3600); lab.push(); amend(lab,"a, 올리지 않은 수정\n",now-1800)
        lab.commit(lab.remote,"o.txt","o\n"); Lab.git(lab.remote,["cherry-pick","story"],date:now-600); return (old,Lab.git(lab.folder,["rev-parse","HEAD"]))
    }
    /// merge된 변경 하나를 돌려주는 모의 Gerrit. `revisions`는 그 변경의 패치 세트이고, nil이면 응답에 넣지 않는다.
    final class Gerrit: @unchecked Sendable {
        var revisions: [String]?; private(set) var server: MockServer!, item: Integration!
        let secret: Repository.Secret = { _ in "tok" }
        var link: RepositoryLink { RepositoryLink(integration:item.id,project:"lib/app") }
        init() throws {
            server = try MockServer { [unowned self] _,_ in
                var row: [String:Any] = ["status":"MERGED","project":"lib/app","branch":"main","submitted":"2099-01-01 00:00:00.000000000"]; row["revisions"] = revisions.map { Dictionary(uniqueKeysWithValues:$0.map { ($0,["_number":1]) }) }
                return MockServer.json([row],prefix:")]}'\n")
            }
            item = Integration(name:"Gerrit",kind:.gerrit,address:"http://127.0.0.1:\(server.port)",username:"me")
        }
    }
    /// merge를 확인한 뒤, 스토리의 변경이 없는 대상 브랜치에 맞춘 경우
    static func gone(renamed:Bool,dirty:Bool = false,line:UInt = #line) async throws {
        var lab = try Lab(); lab.commit(lab.folder,"a.txt","a\n"); lab.push(); if renamed { Lab.git(lab.remote,["checkout","-q","-b","dev"]); lab.config.repository = RepositoryLink(target:"dev") }
        Lab.git(lab.remote,["merge","-q","--ff-only","story"]); lab.story.step = 6; await lab.apply(); expect(lab.story.mergeCheck,.merged,1,1)
        if renamed { Lab.git(lab.remote,["checkout","-q","main"]); lab.config.repository = nil } else { Lab.git(lab.remote,["reset","-q","--hard","HEAD~1"]) }
        lab.commit(lab.remote,"o.txt","o\n"); Lab.git(lab.folder,["fetch","-q","origin"]); Lab.git(lab.folder,["reset","-q","--hard","origin/main"]); precondition(!FileManager.default.fileExists(atPath:lab.folder.appendingPathComponent("a.txt").path))
        if dirty { lab.write(lab.folder,"n.txt","n"); await lab.apply(); expect(lab.story.mergeCheck,.dirty); try FileManager.default.removeItem(at:lab.folder.appendingPathComponent("n.txt")) }
        lab.story.step = 7; await lab.apply(); expect(lab.story.mergeCheck,.empty,0,0,line:line); precondition(lab.story.folder == .active)
    }
    /// 변경 내역, 파일 목록, 함수 확인, 에이전트에게 주는 자료가 모두 같은 파일을 가리키는지
    static func same(_ lab:Lab,_ files:[String],missing:[String],line:UInt = #line) throws {
        let base = lab.story.baseCommit, found = Set(Worktree.changedFiles(lab.folder,base:base)).filter { FileManager.default.fileExists(atPath:lab.folder.appendingPathComponent($0).path) }, text = try Worktree.diff(lab.folder,base:base)
        let absent = try Worktree.verifyFunctions(["alpha()","beta()","gamma()"],root:lab.folder,base:base), context = try Worktree.context(lab.folder,base:base).text
        precondition(found == Set(files),"\(line)행 파일: \(found.sorted())"); precondition(absent == missing,"\(line)행 없는 함수: \(absent)")
        for name in ["mine.swift","mine2.swift","mine3.swift","new.swift","theirs.swift","drop.swift"] { precondition(text.contains("b/" + name) == files.contains(name),"\(line)행 변경 내역의 \(name): \(text)") }
        // 고친 파일은 다른 소스보다 먼저 전달한다
        let order = context.components(separatedBy:"--- 전체: ").dropFirst().map { String($0.prefix { $0 != " " }) }, own = order.lastIndex(where:files.contains) ?? -1, other = order.firstIndex { !files.contains($0) } ?? order.count
        precondition(own < other,"\(line)행 자료의 순서: \(order)")
    }

    static func services() async throws {
        let token = "tok-\(UUID().uuidString)"
        final class State: @unchecked Sendable { var reply = MockServer.Reply(status:500) }
        let state = State(), server = try MockServer { _,_ in state.reply }, address = "http://127.0.0.1:\(server.port)"
        let secret: Repository.Secret = { _ in token }
        func rows(_ list:[[String:Any]],_ prefix:String = "") { state.reply = MockServer.json(list,prefix:prefix) }
        // 리뷰에서 내용이 바뀌어 patch-id로 찾을 수 없는 squash
        var lab = try Lab(); let one = lab.commit(lab.folder,"a.txt","a\n"), two = lab.commit(lab.folder,"b.txt","b\n"); lab.commit(lab.remote,"a.txt","a, 리뷰에서 수정\n","squash"); expect(await lab.check(),.unmerged,0,2)
        let gitlab = Integration(name:"GitLab",address:address + "/"); lab.config.repository = RepositoryLink(integration:gitlab.id,project:"lib/app")
        func request(_ values:[String:Any]) -> [String:Any] { let row: [String:Any] = ["state":"merged","target_branch":"main","sha":two]; return row.merging(values) { $1 } }
        rows([request([:])]); expect(await lab.check([gitlab],secret:secret),.merged,2,2)
        precondition(server.requests.allSatisfy { $0.hasPrefix("GET /api/v4/projects/lib%2Fapp/repository/commits/") && $0.localizedCaseInsensitiveContains("private-token: " + token) } && server.requests.contains { $0.contains(one) })
        rows([request(["state":"opened"]),request(["target_branch":"develop"])]); expect(await lab.check([gitlab],secret:secret),.unmerged,0,2)
        // MR이 merge된 뒤 같은 브랜치에 추가한 커밋
        rows([request(["sha":one])]); expect(await lab.check([gitlab],secret:secret),.partial,1,2)
        // 아직 올리지 않은 커밋은 merge되지 않은 상태이고, 프로젝트나 권한이 잘못됐으면 확인 실패이다
        state.reply = MockServer.json(["message":"404 Commit Not Found"],status:404); expect(await lab.check([gitlab],secret:secret),.unmerged)
        for (status,message) in [(404,"404 Project Not Found"),(401,"401 Unauthorized"),(500,token),(302,"")] {
            state.reply = MockServer.json(["message":message],status:status); let failed = await lab.check([gitlab],secret:secret); expect(failed,.failed); precondition(!failed!.note!.contains(token))
        }
        expect(await lab.check([gitlab]),.failed)
        var ssh = gitlab; ssh.ssh = true; let count = server.requests.count; expect(await lab.check([ssh],secret:secret),.unmerged); precondition(server.requests.count == count)
        state.reply = MockServer.json(["username":"me"]); var name = try await gitlab.verify(token); precondition(name == "me")

        let github = Integration(name:"GitHub",kind:.github,address:address); lab.config.repository = RepositoryLink(integration:github.id,project:"lib/app")
        func pull(_ merged:Any,_ base:String) -> [String:Any] { ["state":"closed","merged_at":merged,"base":["ref":base],"head":["sha":two]] }
        rows([pull("2026-12-01T00:00:00Z","main")]); expect(await lab.check([github],secret:secret),.merged,2,2)
        precondition(server.requests.last!.hasPrefix("GET /api/v3/repos/lib/app/commits/") && server.requests.last!.localizedCaseInsensitiveContains("authorization: bearer " + token))
        rows([pull(NSNull(),"main"),pull("2026-12-01T00:00:00Z","dev")]); expect(await lab.check([github],secret:secret),.unmerged)
        state.reply = MockServer.json(["message":"No commit found for SHA"],status:422); expect(await lab.check([github],secret:secret),.unmerged)
        state.reply = MockServer.json(["login":"me"]); name = try await github.verify(token); precondition(name == "me")

        // Gerrit: 대상 브랜치에서 찾지 못한 Change-Id를 서버에서 확인한다
        let change = "I" + String(repeating:"c3d4",count:10), magic = ")]}'\n", gerrit = Integration(name:"Gerrit",kind:.gerrit,address:address,username:"me")
        lab = try Lab(); let sha = lab.commit(lab.folder,"a.txt","a\n","story\n\nChange-Id: \(change)",date:1_700_000_000); lab.config.repository = RepositoryLink(integration:gerrit.id,project:"lib/app")
        func row(_ values:[String:Any]) -> [String:Any] { let row: [String:Any] = ["status":"MERGED","project":"lib/app","branch":"main","submitted":"2023-11-20 00:00:00.000000000","revisions":[sha:["_number":1]]]; return row.merging(values) { $1 } }
        rows([row([:])],magic); expect(await lab.check([gerrit],secret:secret),.merged,1,1)
        precondition(server.requests.last!.hasPrefix("GET /a/changes/?q=change:\(change)&o=ALL_REVISIONS ") && server.requests.last!.contains("Basic " + Data("me:\(token)".utf8).base64EncodedString()))
        for values in [["status":"NEW"],["branch":"dev"],["project":"other"],["submitted":"2023-11-01 00:00:00.000000000"]] { rows([row(values)],magic); expect(await lab.check([gerrit],secret:secret),.unmerged) }
        state.reply = MockServer.json(["_account_id":7],prefix:magic); name = try await gerrit.verify(token); precondition(name == "7")
        precondition(server.requests.allSatisfy { $0.hasPrefix("GET ") })
        print("GitLab, GitHub, Gerrit의 merge 상태, 실패 이유, 읽기 요청만 전송 통과")
    }
}
#endif
#endif
