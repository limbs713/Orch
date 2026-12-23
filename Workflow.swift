import Foundation

struct WorkCheck {
    let id, title, setup, action, expected: String
    let fr: Int
    let priority: String
}

// 프로젝트마다 고정으로 두는 폴더. 펼침 상태를 case 이름으로 저장하므로 case 이름을 바꾸지 않습니다.
enum StoryFolder: String, CaseIterable {
    case documents, active, done
    var title: String { switch self { case .documents: "관련 문서"; case .active: "진행 중"; case .done: "완료" } }
    var icon: String { switch self { case .documents: "doc.text"; case .active: "clock"; case .done: "checkmark.circle" } }
}

extension Feature {
    mutating func restoreProgress() {
        let saved = step
        for stage in 0..<saved where managed || stage == 0 || stage >= 3 {
            var prior = self
            prior.step = stage
            prior.failed = false
            if let reason = prior.blocker {
                history.append("\(historyTitle) → \(stages[stage]) · \(reason)")
                step = stage
                failed = false
                return
            }
        }
    }
    func checks(_ stage:Int) -> [WorkCheck] {
        guard (4...6).contains(stage) else { return [] }
        if managed && stage == 4 && (designLevel ?? 0) < 2 { return [] }
        let kind = ["UNIT","ITC","STC"][stage-4]
        var list = [WorkCheck]()
        for (i,r) in requirements.enumerated() {
            // IDs use the original requirement number; fr stays the position in plans.
            func add(_ title:String,_ setup:String,_ action:String,_ expected:String,_ number:Int) {
            }
            if stage == 6 {
                for (j,s) in r.cases.enumerated() { add(s.action,s.setup,s.action,s.check,j+1) }
            } else if contracts.indices.contains(i) {
                let p = contracts[i]
                if stage == 4 {
                    let p = p.tidy
                    add("예외 처리",p.risk,p.function,p.mitigation,2)
                } else {
                    for (j,response) in p.responses.enumerated() {
                        let title = APIResponse.label(response.status) + " · " + (response.success ? "성공 응답" : "오류 응답")
                        add(title,response.condition.isEmpty ? p.auth : response.condition,p.endpoint+"\n"+p.input,response.summary,j+1)
                    }
                }
            }
        }
        return list
    }
    func result(_ id:String) -> String {
        if let value = results?[id] { return value }
        return "미실행"
    }
    func progress(_ level:Int) -> String {
        let list = checks(level)
        let passed = list.filter { result($0.id) == "통과" }.count
        let failures = list.filter { result($0.id) == "실패" }.count
        if failures > 0 { return "실패 \(failures)건 · 전체 \(list.count)건" }
        return passed == 0 ? "\(list.count)건 미실행" : "\(passed)/\(list.count)건 통과"
    }
    var blocker: String? {
        if failed { return "실패 원인을 확인해 주세요." }
        if held { return "다른 태스크의 API 설계가 승인되면 시작합니다." }
        if requirements.isEmpty { return "요구사항을 먼저 작성해 주세요." }
        if !ready { return "해당 단계의 설계를 먼저 완료해 주세요." }
        if step > 0 && plans.count != requirements.count { return "연결되지 않은 API가 있습니다." }
        if step == 3 {
            if !requirements.indices.allSatisfy({ completedTasks?.contains($0) == true }) { return "구현한 항목을 모두 체크해 주세요." }
            if implementationNote?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty != false { return "변경한 파일이나 커밋을 기록해 주세요." }
        }
        if (4...6).contains(step) {
            let list = checks(step)
            if list.isEmpty || list.contains(where:{ result($0.id) != "통과" }) { return "모든 항목의 통과 여부를 확인해 주세요." }
            if step == 4 && unitEvidence?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty != false { return "품질 검사 결과와 커버리지를 기록해 주세요." }
            if step == 4 && qualityConfirmed != true { return "품질 검사와 커버리지 기준을 확인해 주세요." }
        }
        return nil
    }
    mutating func record(_ id:String, passed:Bool, note:String) {
        guard (4...6).contains(step), checks(step).contains(where:{$0.id == id}), !failed else { return }
        let text = note.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if results == nil { results = [:] }
        if observations == nil { observations = [:] }
        observations?[id] = text
        results?[id] = passed ? "통과" : "실패"
        if !passed {
            failed = true
            if retries == nil { retries = [:] }
            retries?[id,default:0] += 1
        }
        history.append("\(id) · \(passed ? "통과" : "실패") · \(text)")
    }
    /// Keeps every result; the gate is closed so the returned stage waits for the user instead of auto approving.
    mutating func goBack() {
        guard (1...3).contains(step) else { return }
        // A failed implementation must not pass on approval alone.
        if step == 3 && (failed || analysisError != nil) { completedTasks = nil; implementationNote = nil }
        history.append("\(stages[step]) → \(stages[step-1]) · 이전 단계로 돌아가기")
        step -= 1; gates[step] = true; failed = false; analysisError = nil; repairCount = 0
    }
    var hasNextResult: Bool {
        guard managed && step < 3 else { return false }
        var next = self; next.step += 1
        return next.blocker == nil
    }
    var folder: StoryFolder { completedAt == nil ? .active : .done }
    mutating func complete(_ reason:String? = nil) {
        guard step == 7, completedAt == nil else { return }
        completedAt = Date(); history.append("테스트 완료 → 완료" + (reason.map { " · " + $0 } ?? ""))
    }
    mutating func reactivate(_ reason:String? = nil) {
        guard completedAt != nil else { return }
        completedAt = nil; mergedTip = nil; history.append("완료 → 진행 중" + (reason.map { " · " + $0 } ?? ""))
    }
    mutating func reopen(_ target:Int, reason:String) {
        guard target >= 0, target <= min(step,6), !reason.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        history.append("\(historyTitle) → \(stages[target]) · \(reason)")
        if target <= 3 { completedTasks = []; implementationNote = nil }
        if target <= 4 { unitEvidence = nil; qualityConfirmed = nil }
        if target < 3 { gates[target] = true }
        for level in max(4,target)...6 {
        }
        testError = nil; failed = false; step = target
    }
}
