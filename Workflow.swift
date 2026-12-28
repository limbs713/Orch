import Foundation

struct WorkCheck {
    let id, title, setup, action, expected: String
    let fr: Int
    let priority: String
    let manual: Bool   // 자동으로 실행하지 않고 사용자가 직접 실행한 결과를 기록하는 항목
}

// 프로젝트마다 고정으로 두는 폴더. 펼침 상태를 case 이름으로 저장하므로 case 이름을 바꾸지 않습니다.
enum StoryFolder: String, CaseIterable {
    case documents, active, done
    var title: String { switch self { case .documents: "관련 문서"; case .active: "진행 중"; case .done: "완료" } }
    var icon: String { switch self { case .documents: "doc.text"; case .active: "clock"; case .done: "checkmark.circle" } }
}

extension Feature {
    /// 모든 요구사항에 API가 없는 설계. 통합 테스트로 확인할 것이 없다.
    var withoutAPI: Bool { let list = plans; return !list.isEmpty && list.allSatisfy(\.withoutAPI) }
    /// 상대 태스크의 API가 정해지기를 기다리는 요구사항. 설계를 다시 해야 통합 테스트를 할 수 있다.
    var awaitedAPIs: [(id:String,api:String)] { zip(requirementIndices,plans).compactMap { i,p in p.noAPI?.waiting.map { (requirementID(at:i),$0) } } }
    /// 화면도 없이 배치와 내부 처리만 고치는 설계. 시스템 테스트에 자동으로 실행할 항목이 없다.
    var headless: Bool { let list = plans; return !list.isEmpty && list.allSatisfy(\.manual) }
    /// 시스템 테스트에서 자동 항목은 모두 통과했거나 없고, 직접 확인할 항목의 결과만 남은 상태.
    var awaitingRecord: Bool {
        guard step == 6, !failed else { return false }
        let left = checks(6).filter { result($0.id) != "통과" }
        return !left.isEmpty && left.allSatisfy(\.manual)
    }
    /// 직접 확인한 결과를 실패로 기록한 상태. 자동 테스트를 다시 실행하거나 생성해도 원인을 분류할 때까지 실패로 둔다.
    var recordedFailure: Bool { checks(step).contains { $0.manual && result($0.id) == "실패" } }
    /// 직접 확인만 실패하고 실패로 나온 자동 항목은 없는 상태. 자동 테스트를 중단하거나 실행하지 못해 결과가 비어 있어도 고칠 테스트는 없는 것으로 본다.
    var failedOnlyByRecord: Bool { recordedFailure && !automated(step).contains { result($0.id) == "실패" } }
    var nextStep: Int { step == 4 && withoutAPI ? 6 : step + 1 }
    /// API가 하나도 없으면 "0개"를 적지 않는다.
    private func countAPIs(_ api:String,_ none:String,_ waiting:String) -> [String] {
        let list = plans, a = list.filter { $0.noAPI == nil }.count, n = list.filter(\.withoutAPI).count, w = list.count-a-n
        return [a > 0 || list.isEmpty ? "\(a)개" + api : nil,n > 0 ? none + " \(n)개" : nil,w > 0 ? waiting + " \(w)개" : nil].compactMap { $0 }
    }
    var apiCount: String { countAPIs("","API 없음","API 미정").joined(separator:" · ") }
    var apiSummary: String {
        if withoutAPI { return "고칠 대상과 구성 요소를 검토해 주세요." }
        let list = countAPIs("의 명세와 구성 요소","API가 없는 요구사항","API가 정해지지 않은 요구사항")
        return (list[0].hasPrefix("API") ? "구성 요소, " : "API ") + list.joined(separator:", ") + "를 검토해 주세요."
    }
    mutating func restoreProgress() {
        if grouped { restoreGroups(); return }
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
        let contracts = plans, indices = requirementIndices
        for (i,r) in requirements.enumerated() {
            // IDs use the original requirement number; fr stays the position in plans.
            func add(_ title:String,_ setup:String,_ action:String,_ expected:String,_ number:Int) {
                let manual = stage == 6 && contracts.indices.contains(i) && contracts[i].manual
                list.append(WorkCheck(id:String(format:"FR.%02d.",indices[i]+1)+kind+String(format:".%03d",number),title:title,setup:setup,action:action,expected:expected,fr:i,priority:manual ? "P2" : number == 1 ? "P0" : "P1",manual:manual))
            }
            if stage == 6 {
                for (j,s) in r.cases.enumerated() { add(s.action,s.setup,s.action,s.check,j+1) }
            } else if contracts.indices.contains(i) {
                let p = contracts[i]
                if stage == 4 {
                    let p = p.tidy
                    add("정상 처리",p.noAPI == nil ? p.auth : r.cases.first?.setup ?? "",p.function+"\n"+p.detail.calls,p.detail.result,1)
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
    /// 자동 테스트로 만들고 실행할 항목.
    func automated(_ stage:Int) -> [WorkCheck] { checks(stage).filter { !$0.manual } }
    func result(_ id:String) -> String {
        if let value = results?[id] { return value }
        return "미실행"
    }
    /// 실패한 테스트의 번호로 찾은 기능. 찾지 못하면 비어 있다.
    func failedGroups(_ stage:Int) -> [UUID] {
        let failed = Set(checks(stage).filter { result($0.id) == "실패" }.map { activeRequirementID(at:$0.fr) })
        return (groups ?? []).filter { !failed.isDisjoint(with:$0.ids) }.map(\.id)
    }
    func progress(_ level:Int) -> String {
        let list = checks(level)
        if list.isEmpty { return level == 5 && withoutAPI ? "해당 없음" : level == 5 && !awaitedAPIs.isEmpty ? "API 미정" : "미작성" }
        let passed = list.filter { result($0.id) == "통과" }.count
        let failures = list.filter { result($0.id) == "실패" }.count
        if failures > 0 { return "실패 \(failures)건 · 전체 \(list.count)건" }
        return passed == 0 ? "\(list.count)건 미실행" : "\(passed)/\(list.count)건 통과"
    }
    var blocker: String? {
        if step == 5 && !awaitedAPIs.isEmpty { return "상대 API가 정해진 뒤 설계를 다시 해 주세요." }
        if failed { return "실패 원인을 확인해 주세요." }
        if held { return "다른 태스크의 API 설계가 승인되면 시작합니다." }
        if requirements.isEmpty { return "요구사항을 먼저 작성해 주세요." }
        if unreviewed { return "검토할 요구사항 변경이 있습니다." }
        if unansweredCount > 0 && openGroups.isEmpty { return "아직 선택하지 않은 항목이 \(unansweredCount)개 있습니다." }
        if step == 0 && activeRequirements.isEmpty && openGroups.isEmpty { return "진행할 요구사항이 없습니다. 결정할 사항에서 답을 정하거나 보류를 해제해 주세요." }
        if !ready { return "해당 단계의 설계를 먼저 완료해 주세요." }
        if step > 0 && plans.count != requirements.count { return "연결되지 않은 API가 있습니다." }
        if step == 3 {
            if !requirements.indices.allSatisfy({ completedTasks?.contains($0) == true }) { return "구현한 항목을 모두 체크해 주세요." }
            if implementationNote?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty != false { return "변경한 파일이나 커밋을 기록해 주세요." }
        }
        if step == 5 && withoutAPI { return nil }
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
            // 직접 확인을 통과한 결과까지 지우면 실제 배치를 다시 실행해야 하므로, 시스템 테스트만 다시 할 때는 남긴다.
            for test in checks(level) where !(target == 6 && test.manual && result(test.id) == "통과") { results?[test.id] = nil; observations?[test.id] = nil }
        }
        // 등록한 테스트는 지우지 않고 다시 실행하므로 그 테스트의 메모는 남긴다. 설계로 돌아가면 invalidate가 나머지도 지운다.
        stageNotes = stageNotes?.filter { $0.key <= target || testFiles?[$0.key]?.isEmpty == false }
        testError = nil; failed = false; step = target
    }
    /// 실패 원인을 분류해서 돌아간다. 직접 확인만 실패했으면 고칠 테스트가 없으므로, 테스트를 등록한 상태로 두고 수정도 요구하지 않는다.
    mutating func classify(_ target:Int, cause:String, note:String) {
        let keep = target == 6 && failedOnlyByRecord
        reopen(target,reason:cause+" · "+note)
        guard managed else { return }
        if target < 3 { invalidate(after:target) }
        repairCount = 0; repairReason = keep ? nil : note; if !keep { revisions[target] = note; jobInstructions?[target] = nil }   // 예전 지시가 새 조치 내용과 함께 전달되지 않게 한다.
        if target >= 4 { if !keep { testFiles?[target] = [] }; analysisError = nil }
    }
    var reviewing: Bool { step == 7 && completedAt == nil }
    /// 리뷰에서 받은 의견을 반영하러 소스 의견이 있으면 구현으로, 테스트 의견만 있으면 단위 테스트로 돌아간다. 실패한 것이 아니므로 실패 기록은 비우고 수정 요청으로만 전달한다.
    mutating func rework(source:String,tests:String) {
        let source = source.trimmingCharacters(in:.whitespacesAndNewlines), tests = tests.trimmingCharacters(in:.whitespacesAndNewlines)
        guard reviewing, !source.isEmpty || !tests.isEmpty else { return }
        classify(source.isEmpty ? 4 : 3,cause:"리뷰 의견 반영",note:[source.isEmpty ? nil : "소스: " + source,tests.isEmpty ? nil : "테스트: " + tests].compactMap { $0 }.joined(separator:" · "))
        repairReason = nil
        guard managed else { return }
        // 처음 구현할 때의 추가 지시가 남아 있으면 새 의견과 함께 전달되고, 둘이 서로 다르면 에이전트가 예전 지시를 따를 수 있다.
        for stage in 3...6 { jobInstructions?[stage] = nil }
        // classify가 이력용 문구를 넣은 단계까지 덮어쓰고, 지난 리뷰의 의견은 지운다.
        revisions[3] = source.isEmpty ? nil : source
        for stage in 4...6 {
            let note = tests.isEmpty || automated(stage).isEmpty ? nil : tests
            revisions[stage] = note
            if note != nil { if testFiles == nil { testFiles = [:] }; testFiles?[stage] = [] }
        }
        // 리뷰하는 동안 테스트를 옮겨서 커밋했으면 예전 경로가 남아 있어 oldTests가 옮긴 파일을 찾지 않고, 에이전트가 테스트를 중복해서 만든다.
        guard let root = workPath.map({ URL(fileURLWithPath:$0) }) else { return }
        for (stage,paths) in testFiles ?? [:] where !Worktree.present(paths,root:root) { testFiles?[stage] = [] }
    }
}
