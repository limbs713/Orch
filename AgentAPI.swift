import Foundation

enum AgentAPI {
    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func validate(server: String) throws {
        if server.isEmpty { return }
        guard let parts = URLComponents(string: server), let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.url != nil, (1...65535).contains(parts.port ?? 443),
              parts.scheme?.lowercased() == "https" || (parts.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host))
        else { throw Failure("HTTPS 서버 주소를 입력해 주세요. HTTP는 이 Mac에서만 사용할 수 있습니다.") }
    }

    fileprivate static func request(cli: String, server: String, key: String) throws -> URLRequest {
        try validate(server: server)
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw Failure("API 키를 확인해 주세요.") }
        let defaults = ["Claude Code":"https://api.anthropic.com/v1/models?limit=1000",
                        "Codex":"https://api.openai.com/v1/models",
                        "Gemini":"https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000"]
        guard let endpoint = defaults[cli], var url = URL(string: endpoint) else { throw Failure("지원하지 않는 CLI입니다.") }
        if !server.isEmpty {
            guard let base = URLComponents(string: server)?.url else { throw Failure("서버 주소를 확인해 주세요.") }
            url = base
            if !["v1", "v1beta", "models"].contains(url.lastPathComponent) { url.appendPathComponent("v1") }
            if url.lastPathComponent != "models" { url.appendPathComponent("models") }
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if cli == "Claude Code" {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            request.setValue(key, forHTTPHeaderField: "x-api-key")
        } else if cli == "Gemini" {
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        }
        if cli == "Codex" || !server.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return request
    }

    fileprivate static func parse(_ data: Data, cli: String) throws -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
              let rows = (object["data"] ?? object["models"]) as? [[String:Any]] else { throw Failure("모델 목록을 읽을 수 없습니다.") }
        // ponytail: 혼합 게이트웨이에는 공통 CLI 필드가 없어 모델 ID로 분류합니다. 별칭은 공급자 메타데이터가 필요합니다.
        var names = Set<String>()
        for row in rows {
            if let methods = row["supportedGenerationMethods"] as? [String], !methods.contains("generateContent") { continue }
            guard var id = (row["id"] ?? row["name"]) as? String, id.count <= 256,
                  id.utf8.allSatisfy({ (33...126).contains($0) }) else { continue }
            if id.hasPrefix("models/") { id.removeFirst(7) }
            let name = id.lowercased().split(separator: "/").last.map(String.init) ?? ""
            if ["embedding", "-image", "-audio", "-tts", "-realtime", "-transcribe", "-live-"].contains(where: name.contains) { continue }
            switch cli {
            case "Claude Code" where name.contains("claude") ||
                ["opus", "sonnet", "haiku", "fable"].contains(where: { name == $0 || name.hasPrefix($0 + "-") }):
                names.insert(id)
            case "Gemini" where name.hasPrefix("gemini"): names.insert(id)
            case "Codex" where ["gpt-", "codex", "o1", "o3", "o4", "chatgpt-"].contains(where: name.hasPrefix): names.insert(id)
            default: break
            }
        }
        guard !names.isEmpty else { throw Failure("이 CLI에 사용할 수 있는 모델을 찾지 못했습니다.") }
        return names.sorted()
    }

    struct Usage: Equatable {
        let label: String
        let spent: Double
        let limit: Double?
    }

    fileprivate static func amount(_ object: Any?) -> Double? {
        guard let object, let n = Double(String(describing:object)), n.isFinite, n >= 0 else { return nil }
        return n
    }

    fileprivate static func parseUsage(_ data: Data, status: Int, team: Bool) -> Usage? {
        typealias Row = [String:Any]
        if status == 429, let text = String(data:data,encoding:.utf8),
           let start = text.range(of:"Current cost: "), let split = text[start.upperBound...].range(of:", Max budget: "),
           let spent = amount(String(text[start.upperBound..<split.lowerBound])),
           let limit = amount(String(text[split.upperBound...].prefix { $0.isNumber || $0 == "." })) {
            return Usage(label:"예산 초과",spent:spent,limit:limit)
        }
        guard status == 200, let root = try? JSONSerialization.jsonObject(with:data) as? Row else { return nil }
        if !team {
            guard let info = root["info"] as? Row, let spent = amount(info["spend"]) else { return nil }
            return Usage(label:"API 키 사용액",spent:spent,limit:amount(info["max_budget"]))
        }
        let user = root["user_id"] as? String ?? (root["user_info"] as? Row)?["user_id"] as? String
        let members = (root["teams"] as? [Row] ?? []).flatMap { $0["team_memberships"] as? [Row] ?? [] }
            .filter { user == nil || $0["user_id"] == nil || $0["user_id"] as? String == user }
        guard members.count == 1, let member = members.first, let spent = amount(member["spend"]),
              let budget = member["litellm_budget_table"] as? Row, let limit = amount(budget["max_budget"]) else { return nil }
        return Usage(label:"팀 내 개인 예산",spent:spent,limit:limit)
    }

    static func usage(server:String, key:String) async throws -> [Usage] {
        guard !server.isEmpty else { throw Failure("공식 서버의 사용량은 해당 서비스의 결제 페이지에서 확인해 주세요.") }
        var request = try request(cli:"Codex",server:server,key:key)
        guard var base = request.url?.deletingLastPathComponent() else { return [] }
        if ["v1","v1beta"].contains(base.lastPathComponent) { base.deleteLastPathComponent() }
        request.timeoutInterval = 5
        let session = URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        var results: [Usage] = []
        for team in [false,true] {
            request.url = base.appendingPathComponent(team ? "user/info" : "key/info")
            guard let (data,response) = try? await session.data(for:request), let http = response as? HTTPURLResponse,
                  let value = parseUsage(data,status:http.statusCode,team:team) else { continue }
            results.append(value)
            if http.statusCode == 429 || value.limit != nil { break }
        }
        guard !results.isEmpty else { throw Failure("사용량을 조회하지 못했습니다. 서버의 사용량 조회 기능과 키 권한을 확인해 주세요.") }
        return results
    }

    static func models(cli: String, server: String, key: String) async throws -> [String] {
        let request = try request(cli: cli, server: server, key: key)
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else {
            throw Failure("서버에 연결할 수 없습니다. 주소와 네트워크를 확인해 주세요.")
        }
        switch http.statusCode {
        case 200...299: return try parse(data, cli: cli)
        case 300...399: throw Failure("서버가 다른 주소로 연결을 요청했습니다. 최종 서버 주소를 입력해 주세요.")
        case 401, 403: throw Failure("API 키와 모델 조회 권한을 확인해 주세요.")
        default: throw Failure("모델 목록을 불러오지 못했습니다. (HTTP \(http.statusCode))")
        }
    }
}

#if AGENT_API_CHECK
@main struct AgentAPICheck {
    static func main() throws {
        let mixed = Data(#"{"data":[{"id":"gpt-5"},{"id":"claude-sonnet"},{"id":"gpt-5"},{"id":"gemini-pro"},{"id":"gpt-image-1"}]}"#.utf8)
        for (cli, expected) in [("Codex", "gpt-5"), ("Claude Code", "claude-sonnet"), ("Gemini", "gemini-pro")] {
            let models = try AgentAPI.parse(mixed, cli: cli)
            precondition(models == [expected])
        }
        let gateway = Data(#"{"data":[{"id":"gw/opus-5.5"},{"id":"gw/sonnet-5.5"},{"id":"gw/haiku-5.5"},{"id":"gw/fable-5.1"},{"id":"gw/gpt-5"},{"id":"opuscodec"}]}"#.utf8)
        let claude = try AgentAPI.parse(gateway, cli: "Claude Code")
        precondition(claude == ["gw/fable-5.1", "gw/haiku-5.5", "gw/opus-5.5", "gw/sonnet-5.5"])
        let google = Data(#"{"models":[{"name":"models/gemini-pro","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-other","supportedGenerationMethods":["embedContent"]}]}"#.utf8)
        let models = try AgentAPI.parse(google, cli: "Gemini")
        precondition(models == ["gemini-pro"])
        for path in ["/proxy", "/proxy/v1/", "/proxy/v1/models"] {
            let request = try AgentAPI.request(cli: "Codex", server: "http://127.0.0.1:1234" + path, key: "demo")
            precondition(request.url?.path == "/proxy/v1/models")
        }
        for server in ["http://example.com", "https://user@example.com", "http://localhost.test", "https://example.com?key=a"] {
            precondition((try? AgentAPI.validate(server: server)) == nil)
        }
        let usage = Data(#"{"info":{"spend":12.5},"user_id":"me","teams":[{"team_memberships":[{"user_id":"me","spend":"31.25","litellm_budget_table":{"max_budget":50}},{"user_id":"other","spend":100}]}]}"#.utf8)
        precondition(AgentAPI.parseUsage(usage,status:200,team:false)?.spent == 12.5)
        precondition(AgentAPI.parseUsage(usage,status:200,team:true) == AgentAPI.Usage(label:"팀 내 개인 예산",spent:31.25,limit:50))
        precondition(AgentAPI.parseUsage(usage,status:403,team:true) == nil)
        precondition(AgentAPI.parseUsage(Data("Current cost: 105.3, Max budget: 100.0".utf8),status:429,team:true)?.limit == 100)
        print("AgentAPI checks passed")
    }
}
#endif
