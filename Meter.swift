import Foundation

extension AnalysisJob {
    func unpack(_ raw: String) throws {
        typealias Object = [String:Any]
        func decode(_ text:String) -> Object? { (try? JSONSerialization.jsonObject(with:Data(text.utf8))) as? Object }
        var input = 0, output = 0, cost:Double?
        if agent.cli == "Codex" {
            for line in raw.split(separator:"\n") {
                guard let event = decode(String(line)), event["type"] as? String == "turn.completed", let usage = event["usage"] as? Object else { continue }
                input += usage["input_tokens"] as? Int ?? 0
                output += usage["output_tokens"] as? Int ?? 0
            }
        } else {
            guard let json = Self.final(raw), json["is_error"] as? Bool != true, let text = (json["result"] ?? json["response"]) as? String else { throw PaneError("응답을 읽지 못했습니다. 계정과 모델을 확인해 주세요.") }
            try Data(text.utf8).write(to:file("result.txt"))
            if let usage = json["usage"] as? Object {
                input = ["input_tokens","cache_read_input_tokens","cache_creation_input_tokens"].reduce(0) { $0 + (usage[$1] as? Int ?? 0) }
                output = usage["output_tokens"] as? Int ?? 0
                cost = json["total_cost_usd"] as? Double
            } else if let models = (json["stats"] as? Object)?["models"] as? Object {
                for case let model as Object in models.values {
                    guard let tokens = model["tokens"] as? Object else { continue }
                    input += (tokens["input"] ?? tokens["prompt"]) as? Int ?? 0
                    output += (tokens["candidates"] as? Int ?? 0) + (tokens["thoughts"] as? Int ?? 0)
                }
            }
        }
        guard input + output > 0 || cost != nil else { return }
        let usage = AgentUsage(id:id,stage:stage,agent:agent.label,input:input,output:output,cost:cost)
        try JSONEncoder().encode(usage).write(to:file("usage"))
    }
    var usage: AgentUsage? {
        guard let data = try? Data(contentsOf:file("usage")) else { return nil }
        return try? JSONDecoder().decode(AgentUsage.self,from:data)
    }
    static func restore(_ id:UUID) -> AnalysisJob? {
        let url = folder(id).appendingPathComponent("job")
        guard let data = try? Data(contentsOf:url), let job = try? JSONDecoder().decode(AnalysisJob.self,from:data), job.id == id else { return nil }
        return job
    }
}
