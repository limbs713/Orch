import Foundation

/// 태스크 안에서 함께 설계하고 구현하는 요구사항의 모음. 화면에서는 "기능"이라고 부른다. 나중에 추가하는 값은 옵셔널이어야 한다.
struct WorkGroup: Codable, Identifiable {
    var id = UUID()
    var name: String
    var ids: [String]             // 요구사항 번호(FR-01-01)
    var reason: String?           // 묶은 이유
    var needs: [UUID]?            // 먼저 구현해야 하는 기능
    var provides, uses: [String]? // 만드는 API와 다른 태스크에서 받아 쓰는 API
    var state: GroupState?        // 요구사항을 승인하기 전에는 없다.
    // 아래의 값은 absorb가 GroupState를 새로 만들어도 남아야 하므로 여기에 둔다.
    var work: GroupWork?
    var touched: [String]?        // 잠금을 푼 뒤에도 남기는, 이 기능이 고친 파일
    var designed: Date?           // 상세 설계를 승인한 시각
    var starts: Bool?             // 구현을 저절로 시작해도 되는지. 상세 설계를 승인하거나 구현을 직접 시작하면 true이다. 기능마다 구현하기 전에 승인한 기능에는 없다.
    var shelf: String?            // 보관한 커밋. 아직 쓰지 않는다.
    var step: Int? { state?.step }
}
/// 기능마다 따로 진행하는 값. Feature의 같은 이름의 값과 뜻이 같다. 값을 추가하면 Feature.groupLinks에도 넣는다.
struct GroupState: Codable {
    var step: Int?, gates: [Bool]?, revisions: [Int:String]?, failed: Bool?
    var analysisState, analysisError, analysisAgent: String?, analysisDate: Date?
    var runStarted: Date?, runSeconds: Double?, runTokens: Int?, stageTimes: [Int:StageTime]?
    var architectureData: ArchitectureData?, versions: [DesignVersion]?, designLevel: Int?
    var lastStage: Int?, pendingJob: UUID?, jobInstructions: [Int:String]?, vaultReferences: [Int:VaultReferences]?
    var executionLogs: [Int:String]?, testFiles: [Int:[String]]?, commandChanges: [Int:[String]]?, refused: [Int:[Command.Refused]]?
    var stageNotes: [Int:StageNote]?, testError: String?, repairCount: Int?, repairReason: String?, designFolders: [String]?
    var apiCommon: APICommon?, apiObjects: [APIObject]?
    var implementationNote: String?, completedTasks: Set<Int>?, unitEvidence: String?, qualityConfirmed: Bool?
    var held: Bool?, apis: [UUID:Spec]?, seen: [UUID:[String]]?, loose: [UUID]?   // StoryPart의 값
}
/// Feature의 값 하나와 GroupState의 값 하나를 잇는다. 읽을 때와 쓸 때 같은 목록을 써서 한쪽만 빠지지 않게 한다.
struct GroupLink {
    let name: String
    let load: (GroupState,inout Feature) -> Void, save: (Feature,inout GroupState) -> Void, restore: (Feature,inout Feature) -> Void
    init<T>(_ name:String,_ own:WritableKeyPath<Feature,T>,_ kept:WritableKeyPath<GroupState,T?>,_ initial:T) {
        self.name = name
        load = { $1[keyPath:own] = $0[keyPath:kept] ?? initial }; save = { $1[keyPath:kept] = $0[keyPath:own] }; restore = { $1[keyPath:own] = $0[keyPath:own] }
    }
    init<T>(_ name:String,_ own:WritableKeyPath<Feature,T?>,_ kept:WritableKeyPath<GroupState,T?>) {
        self.name = name
        load = { $1[keyPath:own] = $0[keyPath:kept] }; save = { $1[keyPath:kept] = $0[keyPath:own] }; restore = { $1[keyPath:own] = $0[keyPath:own] }
    }
}
extension Feature {
    /// 태스크의 step을 바꾸면 다른 값이 함께 지워지므로 step이 맨 앞이어야 한다.
    static let groupLinks: [GroupLink] = [
        GroupLink("step",\.step,\.step,0), GroupLink("gates",\.gates,\.gates,[true,true,true]), GroupLink("revisions",\.revisions,\.revisions,[:]), GroupLink("failed",\.failed,\.failed,false),
        GroupLink("analysisState",\.analysisState,\.analysisState), GroupLink("analysisError",\.analysisError,\.analysisError), GroupLink("analysisAgent",\.analysisAgent,\.analysisAgent), GroupLink("analysisDate",\.analysisDate,\.analysisDate),
        GroupLink("runStarted",\.runStarted,\.runStarted), GroupLink("runSeconds",\.runSeconds,\.runSeconds), GroupLink("runTokens",\.runTokens,\.runTokens), GroupLink("stageTimes",\.stageTimes,\.stageTimes),
        GroupLink("architectureData",\.architectureData,\.architectureData), GroupLink("versions",\.versions,\.versions), GroupLink("designLevel",\.designLevel,\.designLevel),
        GroupLink("lastStage",\.lastStage,\.lastStage), GroupLink("pendingJob",\.pendingJob,\.pendingJob), GroupLink("jobInstructions",\.jobInstructions,\.jobInstructions), GroupLink("vaultReferences",\.vaultReferences,\.vaultReferences),
        GroupLink("executionLogs",\.executionLogs,\.executionLogs), GroupLink("testFiles",\.testFiles,\.testFiles), GroupLink("commandChanges",\.commandChanges,\.commandChanges), GroupLink("refused",\.refused,\.refused),
        GroupLink("stageNotes",\.stageNotes,\.stageNotes), GroupLink("testError",\.testError,\.testError), GroupLink("repairCount",\.repairCount,\.repairCount), GroupLink("repairReason",\.repairReason,\.repairReason), GroupLink("designFolders",\.designFolders,\.designFolders),
        GroupLink("apiCommon",\.apiCommon,\.apiCommon), GroupLink("apiObjects",\.apiObjects,\.apiObjects),
        GroupLink("implementationNote",\.implementationNote,\.implementationNote), GroupLink("completedTasks",\.completedTasks,\.completedTasks), GroupLink("unitEvidence",\.unitEvidence,\.unitEvidence), GroupLink("qualityConfirmed",\.qualityConfirmed,\.qualityConfirmed),
        GroupLink("part.held",\.partHeld,\.held), GroupLink("part.apis",\.partAPIs,\.apis), GroupLink("part.seen",\.partSeen,\.seen), GroupLink("part.loose",\.partLoose,\.loose)]
    private var partHeld: Bool? { get { part?.held } set { part?.held = newValue } }
    private var partAPIs: [UUID:Spec]? { get { part?.apis } set { part?.apis = newValue } }
    private var partLoose: [UUID]? { get { part?.loose } set { part?.loose = newValue } }
    private var partSeen: [UUID:[String]]? { get { part?.seen } set { part?.seen = newValue } }

    /// 모든 기능이 이 단계에 이르면 태스크로 합친다. 단위 테스트까지 기능마다 하고 통합 테스트부터 함께 한다. 예전에는 3이어서 구현부터 함께 했고, 그때 합친 태스크는 그대로 진행한다.
    #if CHECK
    static var mergeStep = 5   // 검사에서만 바꿀 수 있다.
    #else
    static let mergeStep = 5
    #endif
    /// 합친 태스크를 다시 기능으로 나눌 수 있는지. 구현 전에 합친 태스크도 5단계부터는 나눌 수 있다. 구현부터 함께 하는 동안(mergeStep 3)에는 나눠도 바로 다시 합쳐지므로 나누지 않는다.
    var splittable: Bool { Self.mergeStep >= 5 && merged == true && groups?.isEmpty == false && (5...6).contains(step) }
    /// 합친 태스크를 다시 기능으로 나눈다. 모든 기능을 단위 테스트까지 통과한 것으로 두므로, 돌려보낸 기능이 없으면 다음에 settleGroups가 다시 합친다. 실패하면 false이고 아무것도 바꾸지 않는다.
    mutating func resplit() -> Bool {
        guard splittable, let list = groups, list.allSatisfy({ $0.state != nil }) else { return false }
        // 합친 뒤에 요구사항이 바뀌어 기능을 정할 수 없으면 나누지 않는다.
        let ids = list.flatMap(\.ids), rows = requirementIndices, active = Set(rows.map { requirementID(at:$0) })
        guard Set(ids).count == ids.count, active.isSubset(of:ids), list.allSatisfy({ !active.isDisjoint(with:$0.ids) }) else { return false }
        var next = self, cut = self; next.merged = nil; next.failed = false; next.analysisError = nil; next.testError = nil
        // 코드가 바뀔 것이므로 통합 테스트와 시스템 테스트의 결과를 지운다. 직접 확인한 통과는 reopen처럼 남긴다.
        for test in checks(5) + checks(6) where !(test.manual && result(test.id) == "통과") { next.results?[test.id] = nil; next.observations?[test.id] = nil }
        // 1~4단계의 값은 기능에, 나머지는 태스크에 둔다. 양쪽에 두면 다시 합칠 때 겹친다.
        func divide<T>(_ key:WritableKeyPath<Feature,[Int:T]?>) {
            let all = self[keyPath:key] ?? [:], own = all.filter { (1...4).contains($0.key) }, rest = all.filter { !(1...4).contains($0.key) }
            cut[keyPath:key] = own.isEmpty ? nil : own; next[keyPath:key] = rest.isEmpty ? nil : rest
        }
        divide(\.testFiles); divide(\.executionLogs); divide(\.commandChanges); divide(\.refused); divide(\.vaultReferences)
        next.step = 4
        func owns(_ g:WorkGroup,_ object:APIObject) -> Bool { g.state?.apiObjects?.contains { object.name == "\($0.name)(\(g.name))" || object.name == $0.name && object.fields.map(\.line) == $0.fields.map(\.line) } == true }
        for (i,g) in list.enumerated() {
            var state = g.state!
            state.step = 4; state.gates = gates; state.revisions = [:]; state.failed = false; state.designLevel = 2; state.held = nil; state.loose = part?.loose
            state.analysisError = nil; state.testError = nil; state.pendingJob = nil; state.runStarted = nil; state.repairCount = nil; state.repairReason = nil
            state.stageTimes = nil   // 태스크의 합계에 이미 들어 있다.
            let notes = (jobInstructions ?? [:]).filter { (1...4).contains($0.key) }; if !notes.isEmpty { state.jobInstructions = (state.jobInstructions ?? [:]).merging(notes) { $1 } }
            // 합칠 때 이름을 바꾼 객체는 바꾼 이름으로 돌려준다. 설계(edits)도 바꾼 이름을 쓴다.
            let objects = (apiObjects ?? []).filter { o in owns(g,o) || !list.contains { owns($0,o) } }; state.apiObjects = objects.isEmpty ? nil : objects
            // 버전과 메모는 기능 이름을 붙이기 전의 값을 돌려주고 태스크에서 뺀다. 그러지 않으면 다시 합칠 때 두 번 들어간다.
            for v in state.versions ?? [] { next.versions?.removeAll { $0.label == "\(g.name) · \(v.label)" && $0.date == v.date } }
            for (stage,note) in state.stageNotes ?? [:] {
                func take(_ key:WritableKeyPath<StageNote,[String]?>) -> [String]? {
                    let kept = (note[keyPath:key] ?? []).filter { next.stageNotes?[stage]?[keyPath:key]?.contains("\(g.name): \($0)") == true }
                    next.stageNotes?[stage]?[keyPath:key]?.removeAll { line in kept.contains { line == "\(g.name): \($0)" } }
                    return kept.isEmpty ? nil : kept
                }
                let own = StageNote(unverified:take(\.unverified),suggestions:take(\.suggestions)); state.stageNotes?[stage] = own.sections.isEmpty ? nil : own
            }
            next.groups?[i].state = state
        }
        if next.versions?.isEmpty == true { next.versions = nil }
        next.stageNotes = next.stageNotes?.filter { !$0.value.sections.isEmpty }; if next.stageNotes?.isEmpty == true { next.stageNotes = nil }
        for (i,g) in list.enumerated() { let step = next.slice(g.id)?.nextStep; next.groups?[i].state?.step = step }
        // 기능의 예전 값을 합쳤을 때 태스크의 지금 값이 되면 예전 값을 쓰고, 합친 뒤에 바뀌었으면 모든 기능이 지금 값을 가진다.
        var again = next; again.mergeGroups()
        let same: [String:Bool] = ["architectureData":again.architectureData == architectureData,"apiCommon":again.apiCommon?.headers == apiCommon?.headers && again.apiCommon?.version == apiCommon?.version,"designFolders":again.designFolders == designFolders,"vaultReferences":again.vaultReferences == vaultReferences,
            "testFiles":again.testFiles == testFiles,"executionLogs":again.executionLogs == executionLogs,"commandChanges":again.commandChanges == commandChanges,"refused":again.refused == refused,"implementationNote":again.implementationNote == implementationNote,
            "unitEvidence":again.unitEvidence == unitEvidence,"qualityConfirmed":again.qualityConfirmed == qualityConfirmed,"part.apis":again.part?.apis == part?.apis,"part.seen":again.part?.seen == part?.seen]
        let done = Set(rows.enumerated().filter { completedTasks?.contains($0.offset) == true }.map(\.element)), date = Date()
        for (i,g) in list.enumerated() {
            for link in Self.groupLinks where same[link.name] == false { link.save(cut,&next.groups![i].state!) }
            guard let f = next.slice(g.id) else { return false }
            next.groups?[i].state?.completedTasks = Set(f.requirementIndices.enumerated().filter { done.contains($0.element) }.map(\.offset))
            // 구현 전에 합친 태스크에는 아래의 값이 없다. 구현 순서를 정하고, 다시 구현할 때 예전에 고친 파일도 확인하는 데 쓴다.
            if g.designed == nil { next.groups?[i].designed = date }; next.groups?[i].starts = true   // 이미 구현했으므로 돌려보내면 이어서 시작한다.
            if g.touched == nil, let root = workPath.map({ URL(fileURLWithPath:$0) }) { let paths = (implementationNote ?? "").components(separatedBy:"\n").filter { Worktree.present([$0],root:root) }; next.groups?[i].touched = paths.isEmpty ? nil : paths }
            // 앱을 다시 실행할 때의 확인에서 앞 단계로 돌아갈 기능이 있으면 나누지 않는다.
            guard var check = next.slice(g.id) else { return false }; let step = check.step; check.restoreProgress(); guard check.step == step else { return false }
        }
        next.history.append("기능 \(list.count)개로 다시 나누었습니다."); self = next
        return true
    }
    /// 다시 나눈 뒤 고른 기능만 이전 단계(1~4)로 돌려보낸다. 실패하면 false이고 아무것도 바꾸지 않는다.
    mutating func returnGroups(_ ids:[UUID],to target:Int,cause:String,note:String) -> Bool {
        var next = self
        guard (1...4).contains(target), !ids.isEmpty, next.resplit() else { return false }
        for id in ids.unique {
            guard var f = next.slice(id) else { return false }
            f.classify(target,cause:cause,note:note); guard f.step == target else { return false }
            next.absorb(f,id)
        }
        self = next; return true
    }
    /// 다시 나눈 뒤 설계하는 기능이 있으면 통합 테스트와 시스템 테스트를 다시 만들게 한다. 빈 목록은 invalidate처럼 다시 만들어야 한다는 뜻이다.
    private mutating func outdateTests() { for stage in 5...6 { if testFiles?[stage] != nil { testFiles?[stage] = [] }; stageNotes?[stage] = nil } }
    /// 기능마다 따로 진행하는 중인지. 예전 태스크와 이미 합친 태스크는 아니다.
    var grouped: Bool { groups?.isEmpty == false && merged != true }
    /// 번호로 나누는 값의 키(요구사항의 위치, 테스트 ID의 앞부분)가 ids에 속하는지
    private func owns(_ ids:Set<String>,index:Int) -> Bool { ids.contains(requirementID(at:index)) }
    private func owns(_ ids:Set<String>,test:String) -> Bool { test.split(separator:".").dropFirst().first.map { ids.contains("FR-\($0)-01") } == true }

    /// 기능 하나를 태스크 모양으로 잘라 낸 것. 다른 기능의 요구사항은 분리한 것(spunOff)으로 보므로 요구사항 번호와 테스트 ID가 그대로이다.
    /// 요구사항을 승인한 기능만 잘라 낼 수 있다. 0단계에서는 분리한 요구사항도 목록에 나오기 때문이다.
    func slice(_ id:UUID) -> Feature? {
        guard grouped, let group = groups?.first(where:{ $0.id == id }), let state = group.state else { return nil }
        let own = Set(group.ids)
        var f = self; f.groups = nil; f.taskID = workID; f.workID = id; f.title = "\(title) · \(group.name)"
        for link in Self.groupLinks { link.load(state,&f) }
        f.spunOff = (spunOff ?? []).union((groups ?? []).flatMap(\.ids)).subtracting(own)
        // 답이 없는 질문은 남긴다. 빼면 restoreProgress가 다른 기능의 질문을 이 기능의 미답으로 센다.
        f.deferred = deferred?.filter { answers?[$0] == nil }
        f.edits = edits?.filter { owns(own,index:$0.key) }; if f.edits?.isEmpty == true { f.edits = nil }
        f.results = results?.filter { owns(own,test:$0.key) }; f.observations = observations?.filter { owns(own,test:$0.key) }; f.retries = retries?.filter { owns(own,test:$0.key) }
        return f
    }
    /// 잘라 낸 기능에서 바뀐 값을 태스크에 합친다. 자른 뒤에 태스크가 바뀌지 않았어야 하므로 slice와 absorb 사이에 await를 두지 않는다.
    mutating func absorb(_ slice:Feature,_ id:UUID) {
        guard grouped, let i = groups?.firstIndex(where:{ $0.id == id }), let group = groups?[i] else { return }
        let own = Set(group.ids), base = self
        var state = GroupState(); for link in Self.groupLinks { link.save(slice,&state) }
        var f = slice; f.workID = workID; f.taskID = nil; f.title = title
        f.groups = groups; f.groups?[i].state = state
        for link in Self.groupLinks { link.restore(base,&f) }
        f.spunOff = spunOff; f.deferred = deferred
        func joined<K,V>(_ all:[K:V]?,_ mine:[K:V]?,_ owned:(K) -> Bool) -> [K:V]? {
            let rest = (all ?? [:]).filter { !owned($0.key) }.merging((mine ?? [:]).filter { owned($0.key) }) { $1 }; return rest.isEmpty ? nil : rest
        }
        f.edits = joined(edits,slice.edits) { base.owns(own,index:$0) }
        f.results = joined(results,slice.results) { base.owns(own,test:$0) }; f.observations = joined(observations,slice.observations) { base.owns(own,test:$0) }; f.retries = joined(retries,slice.retries) { base.owns(own,test:$0) }
        let known = history.count; f.history = history + slice.history.dropFirst(known).map { "‘\(group.name)’ · " + $0 }
        self = f; if slice.step < 3 { outdateTests() }; settleGroups()
    }
    /// 작업 폴더와 브랜치, 문서를 가진 태스크의 id
    var home: UUID? { taskID ?? workID }
    /// 이 태스크에서 실행하는 작업의 키. 태스크와 기능이 모두 들어 있다.
    var workIDs: [UUID] { [workID].compactMap { $0 } + (groups ?? []).map(\.id) }
    /// 이어서 할 작업의 번호. 앱을 다시 실행할 때 지우지 않을 것을 고르는 데 쓴다.
    var pendingJobs: [UUID] { [pendingJob].compactMap { $0 } + (groups ?? []).compactMap { $0.state?.pendingJob } }
    /// 기능에 연결된 질문 가운데 답하지 않은 것
    func openQuestions(_ group:WorkGroup) -> [String] { let own = Set(group.ids); return questions.map(\.0).filter { answers?[$0] == nil && !own.isDisjoint(with:relatedIDs(for:$0)) } }
    /// 요구사항을 승인할 수 있는 기능. 답하지 않은 질문이 있는 기능만 빠진다.
    var openGroups: [UUID] { grouped ? (groups ?? []).filter { $0.state == nil && openQuestions($0).isEmpty }.map(\.id) : [] }
    /// 승인할 수 있는 기능을 모두 승인하고 그 id를 돌려준다. 답하지 않은 질문은 보류한 것으로 두어, 승인한 뒤에도 답을 받는다.
    mutating func approveGroups() -> [UUID] {
        let ready = openGroups; guard !ready.isEmpty else { return [] }
        if step == 0 { let left = questions.map(\.0).filter { answers?[$0] == nil }; if !left.isEmpty { deferred = (deferred ?? []).union(left) } }
        for id in ready { approveGroup(id) }
        return ready
    }
    /// 기능의 요구사항을 승인해서 설계를 시작할 수 있게 한다.
    mutating func approveGroup(_ id:UUID) {
        guard grouped, let i = groups?.firstIndex(where:{ $0.id == id }), groups?[i].state == nil else { return }   // 분리한 요구사항은 기능에서 뺀 뒤에 부른다.
        groups?[i].state = GroupState(step:1,gates:gates,designLevel:0,loose:part?.loose)
        history.append("‘\(groups![i].name)’ · \(roles[0]) · \(stages[0]) 직접 승인"); settleGroups()
    }
    /// 결정을 기다리는 기능을 별도 태스크로 떼어 낸다. 요구사항을 승인한 기능은 설계가 섞여 있으므로 떼어 내지 않는다.
    mutating func detachGroup(_ id:UUID,number:Int) -> Feature? {
        guard grouped, step > 0, proposal == nil, let rows = drafted, (groups?.count ?? 0) > 1, let own = groups?.first(where:{ $0.id == id }), own.state == nil else { return nil }
        let picked = rows.indices.filter { own.ids.contains(requirementID(at:$0)) }; guard !picked.isEmpty else { return nil }
        let linked = (decisions ?? []).compactMap { d -> AnalysisDecision? in
            let links = picked.enumerated().filter { relatedIDs(for:d.question).contains(requirementID(at:$0.element)) }.map { requirementID(at:$0.offset) }
            return links.isEmpty ? nil : AnalysisDecision(question:d.question,choices:d.choices,requirementIDs:links)
        }
        var item = branch(picked.map { rows[$0] },decisions:linked,answers:answers?.filter { a in linked.contains { $0.question == a.key } } ?? [:],number:number,history:"‘\(own.name)’ 기능을 떼어 냄")
        // 만들어 둔 설명과 문답도 옮긴다. 만드는 중인 설명은 원래 태스크에 저장되므로 진행 상태는 비운다.
        let helps = (questionHelp ?? [:]).filter { help in linked.contains { $0.question == help.key } }.mapValues { var h = $0; h.pending = nil; h.asking = nil; return h }
        item.questionHelp = helps.isEmpty ? nil : helps
        // 떼어 낸 요구사항에만 연결된 질문은 새 태스크에서 답한다. 여기에 남기면 답해도 새 태스크에 전달되지 않는다.
        let every = rows.indices.map { requirementID(at:$0) }
        decisions = decisions?.compactMap { d in let left = (d.requirementIDs ?? every).filter { !own.ids.contains($0) }; return left.isEmpty ? nil : AnalysisDecision(question:d.question,choices:d.choices,requirementIDs:left) }
        let kept = Set((decisions ?? []).map(\.question)); deferred = deferred?.intersection(kept); answers = answers?.filter { kept.contains($0.key) }; questionHelp = questionHelp?.filter { kept.contains($0.key) }
        spunOff = (spunOff ?? []).union(own.ids); groups?.removeAll { $0.id == id }
        groups = groups?.map { g in var g = g; g.needs?.removeAll { $0 == id }; return g }
        history.append("‘\(own.name)’ 기능을 별도 \(unit)로 떼어 냈습니다."); settleGroups()
        return item
    }
    /// 요구사항이 바뀐 기능만 API 설계부터 다시 하게 한다. rows는 바뀐 요구사항의 위치이다.
    mutating func reopenGroups(_ rows:[Int]) {
        for group in groups ?? [] where group.state != nil {
            let own = rows.filter { group.ids.contains(requirementID(at:$0)) }; guard !own.isEmpty, var f = slice(group.id) else { continue }
            let ids = own.map { requirementID(at:$0) }.joined(separator:", ")
            f.reopenDesign("요구사항 변경 · \(ids)",note:"\(ids)의 요구사항이 변경되었습니다. 해당 항목만 다시 설계하고 나머지 항목의 API는 그대로 유지하세요.")
            f.analysisError = nil; for i in own { f.edits?[i] = nil }   // 실패한 기능도 다시 시작한다.
            absorb(f,group.id)
        }
    }
    /// 다시 설계해야 하는 기능. 요구사항이 바뀌어 돌아온 기능의 설계를 시작할 때 쓴다.
    var undesigned: [UUID] { grouped ? (groups ?? []).filter { g in slice(g.id).map { $0.step == 1 && !$0.ready && !$0.held && $0.analysisError == nil } == true }.map(\.id) : [] }
    /// 요구사항을 승인하기 전에 더한 요구사항을 새 기능 하나에 넣는다. first는 더한 첫 요구사항의 위치이다.
    mutating func groupAdded(from first:Int) {
        guard grouped, let rows = drafted, rows.count > first else { return }
        let names = Set((groups ?? []).map(\.name)); var name = rows[first].name, n = 2
        while names.contains(name) { name = "\(rows[first].name) \(n)"; n += 1 }
        let ids = (first..<rows.count).map { requirementID(at:$0) }
        groups?.append(WorkGroup(name:name,ids:ids,reason:"빠져 있던 원문에서 더한 요구사항입니다."))
    }
    /// 요구사항을 직접 고쳐서 번호가 바뀌었으면 이름으로 찾아 맞춘다. 이름이 겹치거나 새 요구사항이 있어 정할 수 없으면 나누지 않고 함께 진행한다.
    mutating func regroup(from old:[Requirement]) {
        // 합친 태스크의 요구사항을 직접 고치면 번호가 기능과 맞지 않을 수 있으므로 다시 나누지 않게 한다.
        if merged == true, drafted?.map(\.name) != old.map(\.name) { groups = nil }
        guard grouped, let rows = drafted else { return }
        let names = rows.map(\.name), before = old.map(\.name)
        guard Set(names).count == names.count, Set(before).count == before.count, Set(names).isSubset(of:before) else { groups = nil; return }
        let moved = Dictionary(uniqueKeysWithValues:names.enumerated().map { (requirementID(at:before.firstIndex(of:$0.element)!),requirementID(at:$0.offset)) })
        groups = groups?.compactMap { g in var g = g; g.ids = g.ids.compactMap { moved[$0] }; g.state = nil; return g.ids.isEmpty ? nil : g }
        let kept = groups ?? [], left = Set(kept.map(\.id))
        groups = kept.count < 2 ? nil : kept.map { g in var g = g; let needs = (g.needs ?? []).filter(left.contains); g.needs = needs.isEmpty ? nil : needs; return g }
    }
    /// 기능들의 단계에서 태스크의 단계를 정하고, 모두 마쳤으면 합친다.
    mutating func settleGroups() {
        guard grouped, let groups else { return }
        let steps = groups.compactMap(\.step), next = steps.isEmpty ? 0 : min(steps.min()!,Self.mergeStep-1)
        if step != next { step = next }
        designLevel = groups.map { $0.state?.designLevel ?? 0 }.min()
        // 단위 테스트를 통과하지 않은 기능이 수정 잠금을 가지고 있으면 고친 파일이 남아 있을 수 있으므로 합치지 않는다.
        if steps.count == groups.count && groups.allSatisfy({ ($0.step ?? 0) >= Self.mergeStep && ($0.work == nil || ($0.step ?? 0) >= 5) }) { mergeGroups() }
    }
    /// 기능마다 따로 있던 값을 태스크로 합친다. 합친 뒤에는 예전 태스크처럼 진행한다.
    private mutating func mergeGroups() {
        let slices = (groups ?? []).compactMap { g in slice(g.id).map { (g.name,$0) } }
        func gather<T>(_ values:[[Int:T]?],_ join:(T,T) -> T) -> [Int:T]? { let all = values.reduce(into:[Int:T]()) { $0.merge($1 ?? [:],uniquingKeysWith:join) }; return all.isEmpty ? nil : all }
        let folders = slices.map(\.1.designFolders), same = folders.allSatisfy { $0 == folders[0] }
        var plans = edits ?? [:], objects = [APIObject](), specs = [UUID:Spec]()
        for (name,f) in slices {
            var renamed = [String:String]()
            for var object in f.apiObjects ?? [] {
                if let known = objects.first(where:{ $0.name == object.name }) {
                    if known.fields.map(\.line) == object.fields.map(\.line) { continue }
                    // 이름이 같고 내용이 다르면 둘 다 남긴다.
                    renamed[object.name] = "\(object.name)(\(name))"; object.name = renamed[object.name]!
                }
                objects.append(object)
            }
            for (key,own) in f.edits ?? [:] {
                var plan = own
                if !renamed.isEmpty { plan.customResponses = own.customResponses?.map { var r = $0; r.object = r.object.map { renamed[$0] ?? $0 }; return r } }
                // 설계할 때의 폴더 이름이 기능마다 다르면 경로의 뜻이 하나로 정해지지 않으므로, 이 태스크의 폴더 이름을 미리 뺀다.
                if !same, let folder = f.designFolders?.first, let calls = own.customDetail?.calls { plan.customDetail?.calls = Worktree.local(calls,folder:folder) }
                plans[key] = plan
            }
            // 같은 상대의 다른 명세로 설계했으면 지금 명세와 언제나 다르게 보여서 "API 변경"으로 알리게 한다.
            for (peer,spec) in f.part?.apis ?? [:] { specs[peer] = specs[peer]?.joined(spec) ?? spec }
        }
        let all = slices.map(\.1)
        edits = plans.isEmpty ? nil : plans; apiObjects = objects.isEmpty ? nil : objects; designFolders = same ? folders.first ?? nil : nil
        func text(_ values:[String?]) -> String? { values.compactMap { $0 }.unique.joined(separator:"\n").nonEmpty }
        let headers = text(all.map(\.apiCommon?.headers)), version = text(all.map(\.apiCommon?.version)); apiCommon = headers == nil && version == nil ? nil : APICommon(headers:headers,version:version)
        let parts = all.flatMap { $0.architectureData?.components ?? [] }.reduce(into:[ArchitectureData.Component]()) { list,c in if !list.contains(where:{ $0.name == c.name }) { list.append(c) } }
        let links = all.flatMap { $0.architectureData?.links ?? [] }.reduce(into:[ArchitectureData.Link]()) { list,link in
            if let i = list.firstIndex(where:{ $0.from == link.from && $0.to == link.to && $0.action == link.action }) { let ends = ((list[i].endpoints ?? []) + (link.endpoints ?? [])).unique; list[i].endpoints = ends.isEmpty ? nil : ends } else { list.append(link) }
        }
        architectureData = parts.isEmpty ? nil : ArchitectureData(components:parts,links:links)
        // 요구사항 단계의 버전과 참조 문서는 태스크에 있으므로 함께 남긴다.
        versions = ((versions ?? []) + slices.flatMap { name,f in (f.versions ?? []).map { DesignVersion(label:"\(name) · \($0.label)",date:$0.date,fields:$0.fields) } }).sorted { $0.date < $1.date }; if versions?.isEmpty == true { versions = nil }
        stageNotes = gather([stageNotes] + slices.map { name,f in f.stageNotes?.mapValues { note in StageNote(unverified:note.unverified?.map { "\(name): \($0)" },suggestions:note.suggestions?.map { "\(name): \($0)" }) } }) { a,b in
            func add(_ x:[String]?,_ y:[String]?) -> [String]? { let all = (x ?? []) + (y ?? []); return all.isEmpty ? nil : all }
            return StageNote(unverified:add(a.unverified,b.unverified),suggestions:add(a.suggestions,b.suggestions))
        }
        vaultReferences = gather([vaultReferences] + all.map(\.vaultReferences)) { a,b in VaultReferences(documents:a.documents + b.documents.filter { !a.documents.contains($0) },error:text([a.error,b.error]),partial:text([a.partial,b.partial])) }
        part?.apis = specs.isEmpty ? nil : specs
        let seen = all.reduce(into:[UUID:[String]]()) { $0.merge($1.part?.seen ?? [:]) { $1 } }; part?.seen = seen.isEmpty ? nil : seen
        deferred = deferred?.filter { answers?[$0] == nil }   // 답을 정해서 같은 태스크에서 진행한 요구사항이 빠지지 않게 한다.
        stageTimes = totalTimes   // merged를 바꾸기 전에 더한다.
        let built = all.allSatisfy { $0.step >= 5 }
        if built {
            // 태스크에 있던 5·6단계의 값은 남기고 기능의 1~4단계 값을 더한다.
            func builds<T>(_ key:KeyPath<Feature,[Int:T]?>,_ join:(T,T) -> T) -> [Int:T]? { gather([self[keyPath:key]] + all.map { $0[keyPath:key]?.filter { (1...4).contains($0.key) } },join) }
            testFiles = builds(\.testFiles) { ($0 + $1).unique }; commandChanges = builds(\.commandChanges) { Set($0 + $1).sorted() }; refused = builds(\.refused) { a,b in a + b.filter { !a.contains($0) } }
            for stage in 1...4 {
                let logs = slices.reduce(into:[(String,String)]()) { list,s in if let log = s.1.executionLogs?[stage], !list.contains(where:{ $0.1 == log }) { list.append((s.0,log)) } }
                if !logs.isEmpty { executionLogs = (executionLogs ?? [:]).merging([stage:logs.count == 1 ? logs[0].1 : logs.map { "‘\($0)’\n\($1)" }.joined(separator:"\n\n")]) { $1 } }
            }
            let notes = all.compactMap(\.implementationNote).unique; implementationNote = notes.count < 2 ? notes.first : notes.flatMap { $0.components(separatedBy:"\n") }.unique.joined(separator:"\n")
            let done = Set(all.flatMap { f in f.requirementIndices.enumerated().filter { f.completedTasks?.contains($0.offset) == true }.map(\.element) })
            completedTasks = Set(requirementIndices.enumerated().filter { done.contains($0.element) }.map(\.offset))
            // 단위 테스트는 저장소 전체에서 실행하므로 마지막에 통과한 기능의 결과가 지금 코드의 결과이다. 통과한 순서는 이력에 있다.
            let last = slices.map { name,f in (history.lastIndex { $0.hasPrefix("‘\(name)’ · ") && $0.hasSuffix("\(stages[4]) 완료") } ?? -1,f) }.max { $0.0 < $1.0 }?.1
            unitEvidence = last?.unitEvidence; qualityConfirmed = last?.qualityConfirmed
            // 모두 단위 테스트를 통과했으므로 남은 잠금을 푼다. 고친 파일은 다시 나눌 때 쓰도록 남긴다.
            groups = groups?.map { g in var g = g; let paths = ((g.touched ?? []) + (g.work?.touched ?? [])).unique; g.touched = paths.isEmpty ? nil : paths; g.work = nil; return g }
        }
        merged = true; designLevel = 2; failed = false; revisions = built ? revisions.filter { $0.key >= 5 } : [:]
        if built { step = 4; step = nextStep } else { step = Self.mergeStep }
        history.append(built ? "기능 \(all.count)개가 모두 단위 테스트를 통과해서 함께 \(stages[step])를 진행합니다." : "기능 \(all.count)개의 설계를 모두 승인해서 함께 구현합니다.")
    }
    /// 기능마다 앞 단계의 조건을 다시 확인한다.
    mutating func restoreGroups() {
        for id in (groups ?? []).filter({ $0.state != nil }).map(\.id) { if var f = slice(id) { f.restoreProgress(); absorb(f,id) } }
    }
}
extension WorkGroup {
    /// 이보다 적은 요구사항은 나누지 않는다.
    static let minimum = 4
    /// 요구사항 분석의 지시문에 붙이는, 기능으로 나누는 기준. 에이전트는 걸리는 시간을 정확히 예측할 수 없으므로 크기로 적는다.
    static let rule = """
        \n요구사항이 \(minimum)개 이상이면 최상위에 groups를 추가해, 함께 설계하고 구현할 요구사항끼리 묶으세요. 묶음 하나를 "기능"이라고 부릅니다. 요구사항이 \(minimum - 1)개 이하이거나 모두 함께 고쳐야 하면 groups를 생략하세요.
        "groups":[{"name":"대여 연장","ids":["FR-01-01","FR-02-01"],"reason":"같은 대여 API와 테이블을 고칩니다.","needs":["먼저 구현해야 하는 다른 기능의 name"]}]
        기능 하나는 요구사항 1~3개를 기준으로 작게 나누고, 서로 다른 화면이나 API를 한 기능에 모으지 마세요. 같은 API, 테이블, 화면, 함수를 고쳐서 코드가 겹치는 요구사항은 3개를 넘더라도 나누지 마세요. 따로 실행해서 확인할 수 있는 동작이 없는 기능은 만들지 말고, 그 결과를 쓰는 기능에 넣으세요. 겹치는지 확실하지 않으면 함께 묶으세요.
        먼저 쓸 수 있는 핵심 동작이 앞에 오도록 기능을 배열하세요. 다른 기능이 만드는 API나 함수를 써야 하면 needs에 그 기능의 name을 적으세요. 모든 요구사항 ID를 정확히 한 기능에만 넣고, 별도 태스크로 분리한 항목은 빼세요. reason은 "~합니다"로 끝나는 한 문장으로 적으세요.
        """
    /// 요구사항 분석의 답에서 기능을 읽는다. 모든 요구사항이 한 기능에만 있어야 하고, 형식이 틀리거나 하나로 묶었으면 nil이다. 분석 결과는 버리지 않고 지금처럼 함께 진행한다.
    static func read(_ answer:String,requirements:[String]) -> [WorkGroup]? {
        struct Row: Decodable { let name:String, ids:[String]; let reason:Lossy<String>?, needs, provides, uses:Lossy<[String]>? }
        struct Output: Decodable { let groups:[Row] }
        guard let rows = (try? JSONDecoder().decode(Output.self,from:Data(answer.utf8)))?.groups, rows.count > 1, requirements.count >= minimum else { return nil }
        let names = rows.map { $0.name.trimmingCharacters(in:.whitespacesAndNewlines) }, all = rows.flatMap(\.ids)
        guard names.allSatisfy({ !$0.isEmpty }), Set(names).count == names.count, rows.allSatisfy({ !$0.ids.isEmpty }), all.count == requirements.count, Set(all) == Set(requirements) else { return nil }
        func texts(_ value:Lossy<[String]>?) -> [String]? { let list = (value?.value ?? []).compactMap { $0.trimmingCharacters(in:.whitespacesAndNewlines).nonEmpty }.unique; return list.isEmpty ? nil : list }
        var made = rows.indices.map { WorkGroup(name:names[$0],ids:rows[$0].ids,reason:rows[$0].reason?.value?.trimmingCharacters(in:.whitespacesAndNewlines).nonEmpty,provides:texts(rows[$0].provides),uses:rows[$0].uses?.value == nil ? nil : texts(rows[$0].uses) ?? []) }
        for i in rows.indices { let needs = (texts(rows[i].needs) ?? []).compactMap { need in names.firstIndex(of:need).flatMap { $0 == i ? nil : made[$0].id } }; made[i].needs = needs.isEmpty ? nil : needs }
        made = untangled(made)
        return made.count > 1 ? made : nil
    }
    /// 서로 먼저 구현해야 하는 기능은 순서를 정할 수 없으므로 하나로 합친다.
    static func untangled(_ groups:[WorkGroup]) -> [WorkGroup] {
        var list = groups
        func reach(_ id:UUID) -> Set<UUID> {
            var seen = Set<UUID>(), rest = list.first { $0.id == id }?.needs ?? []
            while let next = rest.popLast() { if seen.insert(next).inserted { rest += list.first { $0.id == next }?.needs ?? [] } }
            return seen
        }
        while let i = list.indices.first(where:{ reach(list[$0].id).contains(list[$0].id) }) {
            let id = list[i].id, ring = list.filter { $0.id == id || reach(id).contains($0.id) && reach($0.id).contains(id) }, gone = Set(ring.map(\.id))
            func texts(_ key:KeyPath<WorkGroup,[String]?>) -> [String]? { let all = ring.flatMap { $0[keyPath:key] ?? [] }.unique; return all.isEmpty ? nil : all }
            let needs = ring.flatMap { $0.needs ?? [] }.unique.filter { !gone.contains($0) }
            list[i] = WorkGroup(id:id,name:ring[0].name,ids:ring.flatMap(\.ids).sorted(),reason:ring.compactMap(\.reason).joined(separator:" ").nonEmpty,needs:needs.isEmpty ? nil : needs,provides:texts(\.provides),uses:ring.contains { $0.uses == nil } ? nil : texts(\.uses) ?? [])
            list.removeAll { $0.id != id && gone.contains($0.id) }
            for j in list.indices where list[j].id != id { if let old = list[j].needs { list[j].needs = old.map { gone.contains($0) ? id : $0 }.unique } }
        }
        return list
    }
}

#if ANALYSIS_CHECK
enum GroupCheck {
    /// 모든 기능이 함께 쓰는 값. Feature에 값을 추가하면 여기나 groupLinks 가운데 한 곳에 넣어야 한다.
    static let shared: Set<String> = ["project","title","spec","endpoint","expected","source","history","isModification","deferred","answers","questionHelp","spunOff","amendments","proposal","amendmentError","adding","addedIDs","unusedLines","edits","drafted","analysisSummary",
        "workID","workPath","baselineCoverage","agentUsage","docsError","writtenDocs","completedAt","baseCommit","sourceBranch","sourceFolder","mergeCheck","mergedTip","vaultSavedAt","vaultError","vaultTitle","part",
        "nonfunctional","technical","outOfScope","decisions","results","observations","retries","groups","merged","taskID","waits"]
    static func design(_ ids:[String],_ field:String) -> String {
        let rows = ids.map { #"{"fr":"\#($0)","endpoint":"GET /\#($0)","input":"{}","auth":"사용자","model":"제약","responses":[{"status":200,"condition":"성공","body":"{}","object":"Item"},{"status":400,"condition":"오류","body":"{}"}]}"# }
        return #"{"architecture":{"components":[{"name":"화면","role":"요청"},{"name":"서비스","role":"처리"}],"links":[{"from":"화면","to":"서비스","action":"요청"}]},"contracts":["# + rows.joined(separator:",") + #"],"objects":[{"name":"Item","fields":[{"name":"\#(field)"}]}],"unverified":["확인 \#(field)"]}"#
    }
    static func detail(_ ids:[String]) -> String { #"{"details":["# + ids.map { #"{"fr":"\#($0)","function":"run()","calls":["a.ts:run · 처리"],"storage":"없음","result":"결과","risk":"예외","mitigation":"대응"}"# }.joined(separator:",") + "]}" }
    static func run() throws {
        let step = Feature.mergeStep; precondition(step == 5); Feature.mergeStep = 3; defer { Feature.mergeStep = step }   // 앞부분은 설계만 기능마다 하던 때의 동작이다.
        var f = Feature(project:"P",title:"backend",spec:"원문",endpoint:"",expected:"",gates:[true,true,true]); f.workID = UUID(); f.analysisSummary = "요약"
        let labels = Set(Mirror(reflecting:f).children.compactMap(\.label)), linked = Set(Feature.groupLinks.map(\.name).filter { !$0.contains(".") })
        precondition(labels == shared.union(linked) && shared.isDisjoint(with:linked),"묶는 방법을 정하지 않은 값: \(labels.symmetricDifference(shared.union(linked)))")
        precondition(Set(Mirror(reflecting:GroupState()).children.compactMap(\.label)) == Set(Feature.groupLinks.map { $0.name.replacingOccurrences(of:"part.",with:"") }) && Feature.groupLinks[0].name == "step")
        // 나중에 추가한 값이 있는 데이터와 없는 예전 데이터를 모두 읽는다.
        for json in [#"{"id":"\#(UUID())","name":"조회","ids":["FR-01-01"],"work":{"since":1,"start":"a","changes":[{"n":1,"id":"c","before":"b"}],"touched":["a.ts"],"unrecorded":true},"touched":["a.ts"],"designed":1,"starts":true,"shelf":"s"}"#,#"{"id":"\#(UUID())","name":"조회","ids":["FR-01-01"]}"#] { let g = try JSONDecoder().decode(WorkGroup.self,from:JSONEncoder().encode(JSONDecoder().decode(WorkGroup.self,from:Data(json.utf8)))), new = json.contains("shelf"); precondition(g.name == "조회" && (g.work?.start == "a") == new && (g.work?.changes?.first?.before == "b") == new && (g.work?.unrecorded == true) == new && (g.work?.touched == ["a.ts"]) == new && (g.touched == ["a.ts"]) == new && (g.work?.since != nil) == new && (g.designed != nil) == new && (g.starts == true) == new && (g.shelf == "s") == new,json) }
        // 분석의 답: 모든 요구사항이 한 번씩 있어야 하고, 서로 기다리면 합친다.
        let ids = (1...4).map { String(format:"FR-%02d-01",$0) }
        func read(_ rows:String) -> [WorkGroup]? { WorkGroup.read("{\"groups\":[\(rows)]}",requirements:ids) }
        let made = read(#"{"name":"조회","ids":["FR-01-01","FR-03-01"],"provides":["목록 API"," "],"reason":3},{"name":"등록","ids":["FR-02-01"],"needs":["조회","없음"]},{"name":"집계","ids":["FR-04-01"]}"#)!
        let known = read(#"{"name":"가","ids":["FR-01-01","FR-03-01"],"uses":[]},{"name":"나","ids":["FR-02-01"],"uses":["x"]},{"name":"다","ids":["FR-04-01"]}"#)!; precondition(known.map(\.uses) == [[],["x"],nil])
        precondition(made.map(\.ids) == [[ids[0],ids[2]],[ids[1]],[ids[3]]] && made[1].needs == [made[0].id] && made[0].provides == ["목록 API"] && made[0].reason == nil)
        for bad in [#"{"name":"가","ids":["FR-01-01"]},{"name":"나","ids":["FR-02-01","FR-03-01"]}"#,#"{"name":"가","ids":["FR-01-01","FR-02-01"]},{"name":"나","ids":["FR-02-01","FR-03-01"]}"#,#"{"name":"가","ids":["FR-01-01","FR-02-01","FR-03-01","FR-04-01"]}"#,#"{"name":"가","ids":["FR-01-01","FR-02-01","FR-03-01"]},{"name":"가","ids":["FR-04-01"]}"#,#"{"name":"가","ids":"x"}"#] { precondition(read(bad) == nil,bad) }
        precondition(WorkGroup.read("{}",requirements:ids) == nil && WorkGroup.read(#"{"groups":[{"name":"가","ids":["FR-01-01"]},{"name":"나","ids":["FR-02-01"]}]}"#,requirements:Array(ids.prefix(2))) == nil)
        // 분석을 받아들이면 기능으로 나누고, 나누지 않거나 형식이 틀린 답이면 지금처럼 함께 진행한다. 분리한 요구사항은 기능에 넣지 않는다.
        func analysis(_ groups:String) -> String { #"{"summary":"요약","requirements":["# + (1...4).map { #"{"name":"요구 \#($0)","detail":"내용","references":["원문"],"cases":[{"setup":"a","action":"b","check":"c"}]}"# }.joined(separator:",") + #"],"nonfunctional":[],"decisions":[]"# + groups + "}" }
        let split = #","groups":[{"name":"조회","ids":["FR-01-01","FR-03-01"]},{"name":"등록","ids":["FR-02-01","FR-04-01"]}]"#
        var asked = f; asked.workID = UUID(); precondition(asked.analysisPrompt.contains("요구사항 1~3개를 기준으로") && !asked.amendmentPrompt.contains("groups"))
        try asked.acceptAnalysis(analysis(split)); precondition(asked.grouped && asked.groups?.map(\.name) == ["조회","등록"] && asked.openGroups.count == 2 && asked.step == 0)
        try asked.acceptAnalysis(analysis("")); precondition(asked.groups == nil && asked.requirements.count == 4)
        try asked.acceptAnalysis(analysis(#","groups":"틀린 값""#)); precondition(asked.groups == nil && asked.requirements.count == 4)
        asked.spunOff = ["FR-04-01"]; try asked.acceptAnalysis(analysis(split)); precondition(asked.groups == nil)
        let ring = read(#"{"name":"가","ids":["FR-01-01"],"needs":["나"]},{"name":"나","ids":["FR-02-01"],"needs":["가"]},{"name":"다","ids":["FR-03-01","FR-04-01"],"needs":["나"]}"#)!
        precondition(ring.map(\.ids) == [["FR-01-01","FR-02-01"],["FR-03-01","FR-04-01"]] && ring[1].needs == [ring[0].id] && ring[0].needs == nil)

        // 예전 태스크에는 groups가 없고, 그대로 읽고 진행한다.
        f.drafted = (1...4).map { Requirement("요구 \($0)","내용",references:["원문"],Scenario("a","b","c")) }
        f.decisions = [AnalysisDecision(question:"기준은?",choices:["a","b"],requirementIDs:[ids[3]])]; f.part = StoryPart(story:UUID(),storyTitle:"S",quotes:[])
        var fields = try JSONSerialization.jsonObject(with:JSONEncoder().encode(f)) as! [String:Any]; precondition(fields["groups"] == nil && fields["merged"] == nil); fields["groups"] = nil
        let old = try JSONDecoder().decode(Feature.self,from:JSONSerialization.data(withJSONObject:fields)); precondition(!old.grouped && old.slice(UUID()) == nil)

        // 답하지 않은 질문이 있는 기능은 두고 나머지를 승인한다.
        let g = made.map(\.id); f.groups = made; f.deferred = ["기준은?"]; precondition(f.grouped && f.slice(g[0]) == nil)
        f.approveGroup(g[0]); f.approveGroup(g[1]); precondition(f.step == 1 && f.groups?.map(\.step) == [1,1,nil])
        var a = f.slice(g[0])!, b = f.slice(g[1])!
        precondition(a.requirements.map(\.name) == ["요구 1","요구 3"] && a.agentWork(1).ids == [ids[0],ids[2]] && b.requirements.map(\.name) == ["요구 2"] && a.checks(6).map(\.id) == ["FR.01.STC.001","FR.03.STC.001"] && a.workID == g[0] && a.home == f.workID && a.designPrompt(1).contains("작성하세요: FR-01-01, FR-03-01.") && !a.designPrompt(1).contains("요구 2"))
        // 한 기능의 설계는 다른 기능의 값을 바꾸지 않는다. 다른 기능에 답하지 않은 질문이 있어도 승인할 수 있다.
        a.part?.held = nil; try a.acceptDesign(design([ids[0],ids[2]],"id"),stage:1); a.keepNote(design([],"id"),stage:1); a.part?.apis = [g[2]:Spec(text:[:],shape:["GET /x a"])]; a.workPath = "/w"; f.absorb(a,g[0])
        b = f.slice(g[1])!; b.part?.held = true; f.absorb(b,g[1])
        precondition(f.step == 1 && f.plans.isEmpty && f.workPath == "/w" && f.part?.held == nil && f.part?.apis == nil && f.edits?.keys.sorted() == [0,2] && f.slice(g[1])!.held && !f.slice(g[0])!.held && f.slice(g[0])!.plans.count == 2 && f.spunOff == nil && f.deferred == ["기준은?"])
        a = f.slice(g[0])!; a.advance(); precondition(a.step == 2,"\(a.history.suffix(2))"); try a.acceptDesign(detail([ids[0],ids[2]]),stage:2); f.absorb(a,g[0])
        precondition(f.step == 1 && f.slice(g[1])!.held && f.slice(g[1])!.edits == nil && f.history.contains("‘조회’ · Architect · API·아키텍처 직접 승인"))
        b = f.slice(g[1])!; b.part?.held = nil; try b.acceptDesign(design([ids[1]],"name"),stage:1); b.keepNote(design([],"name"),stage:1); b.part?.apis = [g[2]:Spec(text:[:],shape:["GET /x b"])]; b.advance(); try b.acceptDesign(detail([ids[1]]),stage:2); b.advance(); f.absorb(b,g[1])
        precondition(f.step == 2 && f.groups?.map(\.step) == [2,3,nil] && f.merged == nil)
        // 저장했다가 읽어도 같고, 앱을 다시 실행할 때의 확인이 단계를 되돌리지 않는다.
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(f); var again = try JSONDecoder().decode(Feature.self,from:data); let same = try encoder.encode(again); precondition(data == same)
        again.restoreProgress(); precondition(again.groups?.map(\.step) == [2,3,nil] && again.step == 2)
        // 한 기능만 앞 단계로 돌아간다.
        var back = again.slice(g[1])!; back.reopenDesign("재검토",note:"고쳐 주세요."); again.absorb(back,g[1]); precondition(again.groups?.map(\.step) == [2,1,nil] && again.slice(g[0])!.ready && !again.slice(g[1])!.ready)
        // 승인하지 않은 기능이 남으면 합치지 않고, 마지막 기능까지 끝나면 합쳐서 구현으로 간다.
        a = f.slice(g[0])!; a.advance(); f.absorb(a,g[0]); precondition(f.step == 2 && f.merged == nil)
        f.versions = [DesignVersion(label:"요구사항 승인",date:.distantPast,fields:["a":"b"])]; f.vaultReferences = [0:VaultReferences(documents:[VaultDocument(path:"docs/a.md",name:"a")])]
        f.answers = ["기준은?":"a"]; f.approveGroup(g[2]); var c = f.slice(g[2])!; precondition(c.requirements.map(\.name) == ["요구 4"] && c.designFields["결정 · 기준은?"] == "a")
        try c.acceptDesign(design([ids[3]],"id"),stage:1); c.advance(); try c.acceptDesign(detail([ids[3]]),stage:2); c.advance(); var parted = f; f.absorb(c,g[2])
        precondition(f.merged == true && !f.grouped && f.step == 3 && f.ready && f.deferred == [])
        // 보류했다가 답한 질문을 남겨 두면 그 요구사항이 빠지므로, 합친 태스크에서도 그 요구사항이 빠지지 않아야 한다.
        // 승인 전에 요구사항을 더하거나 고쳐도 모든 요구사항이 기능 하나에 들어 있다.
        var draft = Feature(project:"P",title:"backend",spec:"원문",endpoint:"",expected:""); draft.workID = UUID(); draft.drafted = (1...4).map { Requirement("요구 \($0)","내용",references:["원문"],Scenario("a","b","c")) }; draft.groups = made
        let rows = draft.drafted!; draft.drafted!.append(Requirement("조회","내용",references:["원문"],Scenario("a","b","c"))); draft.groupAdded(from:4); precondition(draft.groups?.last?.name == "조회 2" && draft.groups?.last?.ids == ["FR-05-01"])
        var cut = draft; cut.drafted = rows; cut.groups = made; cut.saveDraft([rows[2],rows[1]]); precondition(cut.groups?.map(\.ids) == [["FR-01-01"],["FR-02-01"]] && cut.groups?[1].needs == [g[0]])
        cut.saveDraft([rows[2],Requirement("새 요구","내용",Scenario("a","b","c"))]); precondition(cut.groups == nil && !cut.grouped)
        // 승인한 뒤에 한 요구사항이 바뀌면 그 기능만 다시 설계하고 다른 기능의 상세 설계는 그대로이다.
        var edit = again; edit.restoreProgress(); var ready = edit.slice(g[1])!; try ready.acceptDesign(design([ids[1]],"name"),stage:1); ready.advance(); try ready.acceptDesign(detail([ids[1]]),stage:2); edit.absorb(ready,g[1])
        // 요구사항에 디자인 화면을 연결하거나 빼도 기능의 단계와 설계는 그대로이고, 기능의 결과를 합쳐도 연결과 질문의 설명이 남는다.
        let screen = DesignScreen(name:"화면",image:"a.png",ratio:1.6); var plain = edit, shown = edit; plain.restoreProgress(); shown.link(0,[screen]); shown.questionHelp = ["기준은?":QuestionHelp(choices:["a","b"])]; shown.absorb(shown.slice(g[0])!,g[0]); shown.restoreProgress()
        precondition(shown.groups?.map(\.step) == plain.groups?.map(\.step) && shown.undesigned == plain.undesigned && shown.slice(g[0])!.ready && shown.drafted?[0].designs?.map(\.screen) == [screen.id] && shown.questionHelp?.count == 1 && shown.slice(g[0])!.questionHelp?.count == 1); shown.unlink(0,screen.id); precondition(shown.groups?.map(\.step) == plain.groups?.map(\.step) && shown.drafted == plain.drafted)
        edit.proposal = Amendment(added:[],decisions:[],modified:[ids[0]:Requirement("요구 1","바뀐 내용",references:["원문"],Scenario("a","b","c"))]); edit.amendments = ["추가"]
        let applied = edit.applyAmendment(number:9); precondition(applied.reopened && edit.groups?.map(\.step) == [1,2,nil] && edit.undesigned == [g[0]] && edit.slice(g[1])!.plans[0].function == "run()" && edit.slice(g[1])!.ready && edit.edits?[0] == nil && edit.edits?[2] != nil)
        // 기능이 참조한 문서는 그 기능에 남고, 내보내는 문서에서는 기능의 이름이 앞에 있어도 문서의 경로를 가린다.
        var list = [edit]; list.refer(g[1],VaultReferences(documents:[VaultDocument(path:"docs/비공개.md",name:"비공개.md")]),stage:2)
        precondition(list[0].slice(g[1])!.vaultReferences?[2]?.documents.count == 1 && list[0].vaultReferences == nil && list[0].history.last!.contains("비공개") && !list[0].sharedHistory.last!.contains("비공개") && list[0].sharedHistory.last!.hasPrefix("‘등록’ · 상세 설계 · 관련 문서"),list[0].sharedHistory.last!)
        // 결정을 기다리는 기능만 떼어 낼 수 있고, 남은 기능이 모두 끝났으면 합친다. 질문은 답하지 않은 채로 따라간다.
        var waits = edit; waits.proposal = Amendment(added:[],decisions:[],modified:[:]); precondition(waits.detachGroup(g[2],number:9) == nil)
        var apart = f; precondition(apart.detachGroup(g[0],number:9) == nil); let rest = edit.groups!.count; var single = edit; single.questionHelp = ["기준은?":QuestionHelp(choices:["a","b"],pending:UUID())]; let gone = single.detachGroup(g[2],number:9)!
        precondition(single.groups?.count == rest - 1 && single.spunOff == [ids[3]] && gone.requirements.map(\.name) == ["요구 4"] && gone.step == 0 && gone.unansweredCount == 1 && gone.groups == nil && gone.questionHelp?["기준은?"]?.choices == ["a","b"] && gone.questionHelp?["기준은?"]?.pending == nil && single.questionHelp?.isEmpty != false && single.questions.isEmpty && single.deferred?.isEmpty != false && single.slice(g[0])!.requirements.count == 2 && single.merged == nil)
        apart = single; for id in g.prefix(2) { var s = apart.slice(id)!; s.step = 3; s.designLevel = 2; apart.absorb(s,id) }; precondition(apart.merged == true && apart.requirements.count == 3)
        // 자동 승인 설정을 바꾸면 진행 중인 기능에도 적용한다.
        let auto = applying([true,true,false],from:[true,true,true],to:[edit])[0]; precondition(auto.slice(g[0])!.gates[2] == false && auto.slice(g[1])!.gates[2] == false && auto.groups?[2].state == nil)
        precondition(f.requirements.count == 4 && f.plans.map(\.endpoint) == ids.map { "GET /\($0)" } && f.blocker == "구현한 항목을 모두 체크해 주세요.","\(f.requirements.count) \(f.blocker ?? "")")
        precondition(f.apiObjects?.map(\.name) == ["Item","Item(등록)"] && f.plans[1].responses[0].object == "Item(등록)" && f.plans[0].responses[0].object == "Item" && f.architectureData?.links.count == 1)
        precondition(f.stageNotes?[1]?.unverified == ["조회: 확인 id","등록: 확인 name"] && f.part?.apis?[g[2]]?.shape.count == 3 && f.versions?.first?.label == "요구사항 승인" && f.versions?[1].label.hasPrefix("조회 · ") == true && f.vaultReferences?[0]?.documents.count == 1)
        f.restoreProgress(); precondition(f.step == 3)
        // 여기부터는 구현과 단위 테스트까지 기능별로 한다. 예전처럼 구현부터 함께 한 태스크도 나눌 수 있다.
        Feature.mergeStep = 5; f.restoreProgress(); precondition(f.merged == true && !f.grouped && f.step == 3 && !f.splittable && f.nextBuild == nil); try rejoin(f,g,together:true)
        parted.absorb(c,g[2]); precondition(parted.merged == nil && parted.step == 3 && parted.groups?.map(\.step) == [3,3,3])
        parted.link(0,[screen]); parted.questionHelp = ["기준은?":QuestionHelp(choices:["a","b"])]; parted.waits = ["x":start]; parted.addTime(0,work:5,wait:0)
        for (id,name) in [(g[0],"조회"),(g[2],"집계"),(g[1],"등록")] {
            parted.groups?[g.firstIndex(of:id)!].work = GroupWork(since:start,start:"a",touched:["src/\(name).ts"])
            // 단위 테스트를 통과하지 않은 기능이 잠금을 가지고 있으면 합치지 않는다. 통과했으면 풀고 합친다.
            var locked = parted; Feature.mergeStep = 3; locked.settleGroups(); precondition(locked.merged == nil && locked.builder != nil); Feature.mergeStep = 5
            var s = parted.slice(id)!; build(&s,name); parted.absorb(s,id)
        }
        precondition(parted.merged == true && parted.step == 5 && parted.groups!.allSatisfy { $0.work == nil } && parted.groups?.map(\.touched) == [["src/조회.ts"],["src/등록.ts"],["src/집계.ts"]])
        precondition(parted.completedTasks == [0,1,2,3] && parted.implementationNote == "src/조회.ts\nsrc/등록.ts\nsrc/집계.ts" && parted.testFiles == [4:["src/조회.test.ts","src/등록.test.ts","src/집계.test.ts"]] && parted.unitEvidence == "근거 등록" && parted.qualityConfirmed == true)
        precondition(parted.executionLogs?[4] == "‘조회’\n기록 조회\n\n‘등록’\n기록 등록\n\n‘집계’\n기록 집계" && parted.commandChanges?[3]?.count == 4 && parted.refused?[3]?.count == 1 && parted.stageTimes?[3] == StageTime(work:30,wait:3) && parted.history.last == "기능 3개가 모두 단위 테스트를 통과해서 함께 통합 테스트를 진행합니다.")
        try rejoin(parted,g,together:false)
    }
    private static let start = Date(timeIntervalSince1970:1000)
    /// 구현과 단위 테스트를 통과한 것으로 만든다.
    private static func build(_ f:inout Feature,_ name:String) {
        f.finishImplementation(["src/\(name).ts"],sources:["src/\(name).ts"]); f.commandChanges = [3:["a.test.ts","\(name).test.ts"]]; f.refused = [3:[.init(command:"npm publish",reason:"차단")]]; f.addTime(3,work:10,wait:1); f.advance()
        f.registerTests(["src/\(name).test.ts"],stage:4); for t in f.checks(4) { f.results = (f.results ?? [:]).merging([t.id:"통과"]) { $1 } }
        f.executionLogs = [4:"기록 \(name)"]; f.unitEvidence = "근거 \(name)"; f.qualityConfirmed = true; f.advance(); precondition(f.step == 5,f.blocker ?? "")
    }
    /// 합친 태스크를 다시 나누고 합쳐도 5·6단계의 자동 결과를 빼면 같다. together이면 구현부터 함께 한 태스크이다.
    private static func rejoin(_ merged:Feature,_ g:[UUID],together:Bool) throws {
        func text(_ f:Feature,_ change:(inout Feature) -> Void = { _ in }) throws -> String {   // UUID가 키인 값은 저장하는 순서가 정해지지 않으므로 따로 비교한다.
            var f = f; change(&f); f.part?.apis = nil; f.part?.seen = nil; f.groups = f.groups?.map { var g = $0; g.state?.apis = nil; g.state?.seen = nil; return g }
            let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys; return String(decoding:try encoder.encode(f),as:UTF8.self)
        }
        func refuses(_ f:Feature,_ ids:[UUID],_ target:Int = 3) throws { var x = f; precondition(!x.returnGroups(ids,to:target,cause:"구현 결함",note:"a")); let kept = try text(x) == text(f); precondition(kept) }
        var f = merged; if together { build(&f,"전체") }
        f.testFiles = (f.testFiles ?? [:]).merging([5:["orch.postman_collection.json"],6:["orch.spec.ts"]]) { $1 }; f.executionLogs?[5] = "통합"; f.revisions[5] = "고쳐 주세요."; f.addTime(5,work:7,wait:0); f.snapshot("합친 뒤")
        f.edits?[3]?.noAPI = NoAPI(reason:"이유",targets:[.init(kind:"배치",name:"정리",change:"바꿉니다.")]); f.edits?[3]?.customResponses = []   // 직접 확인할 요구사항
        for t in f.checks(5) + f.checks(6) { f.results?[t.id] = "통과"; f.observations = (f.observations ?? [:]).merging([t.id:"확인"]) { $1 } }
        let hand = f.checks(6).filter(\.manual).map(\.id), auto = (f.checks(5) + f.checks(6)).map(\.id).filter { !hand.contains($0) }; precondition(!hand.isEmpty && !auto.isEmpty)
        let step = Feature.mergeStep; Feature.mergeStep = 3; precondition(!f.splittable && f.step == 5); var no = f; precondition(!no.resplit()); try refuses(f,[g[0]]); Feature.mergeStep = 5; defer { Feature.mergeStep = step }; precondition(f.splittable)

        var apart = f; let split = apart.resplit(); precondition(split && apart.grouped && apart.step == 4 && apart.groups?.map(\.step) == [5,5,6] && !apart.splittable && apart.groups!.allSatisfy { $0.designed != nil })
        precondition(auto.allSatisfy { apart.results?[$0] == nil && apart.observations?[$0] == nil } && hand.allSatisfy { apart.results?[$0] == "통과" } && apart.totalTimes == f.totalTimes)
        let a = apart.slice(g[0])!, b = apart.slice(g[1])!
        precondition(a.apiObjects?.map(\.name) == ["Item"] && b.apiObjects?.map(\.name) == ["Item(등록)"] && b.plans[0].responses[0].object == "Item(등록)" && a.versions?.contains { $0.label.contains("조회") } != true && a.stageNotes?[1]?.unverified == ["확인 id"])
        precondition(a.testFiles == [4:[together ? "src/전체.test.ts" : "src/조회.test.ts"]] && a.unitEvidence == (together ? "근거 전체" : "근거 조회") && a.completedTasks == [0,1] && apart.testFiles?.keys.sorted() == [5,6])
        // 저장했다가 읽고, 앱을 다시 실행할 때의 확인을 하면 다시 합쳐진다.
        func plain(_ f:inout Feature) { f.groups = nil; f.history = []; f.completedTasks = nil; f.deferred = nil; for id in auto { f.results?[id] = nil; f.observations?[id] = nil } }
        var again = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(apart)); again.restoreProgress(); precondition(again.merged == true && again.step == 5)
        let one = try text(again,plain), two = try text(f,plain); precondition(one == two,"\(one)\n\(two)")
        precondition(again.part?.apis == f.part?.apis && again.part?.seen == f.part?.seen && Array(again.history.dropLast(2)) == f.history && again.stageTimes == f.stageTimes && again.waits == f.waits && again.drafted == f.drafted && again.completedTasks == f.completedTasks && again.deferred == f.deferred); again.restoreProgress(); precondition(again.step == 5)
        var twice = again; let more = twice.resplit(); twice.settleGroups(); let three = try text(twice,plain); precondition(more && three == one)

        // 한 기능만 돌아가고, 다시 끝내면 그 기능의 새 결과로 합쳐진다.
        var back = f; let returned = back.returnGroups([g[0]],to:3,cause:"구현 결함",note:"고쳐 주세요."), own = back.slice(g[0])!
        precondition(returned && back.groups?.map(\.step) == [3,5,6] && back.step == 3 && back.merged == nil && auto.allSatisfy { back.results?[$0] == nil } && hand.allSatisfy { back.results?[$0] == "통과" })
        precondition(own.revisions == [3:"고쳐 주세요."] && own.completedTasks == [] && own.plans.count == 2 && own.checks(4).allSatisfy { back.results?[$0.id] == nil } && back.slice(g[1])!.completedTasks == [0] && back.slice(g[1])!.checks(4).allSatisfy { back.results?[$0.id] == "통과" })
        back.restoreProgress(); precondition(back.groups?.map(\.step) == [3,5,6]); var redo = back.slice(g[0])!; build(&redo,"조회2"); back.absorb(redo,g[0])
        precondition(back.merged == true && back.step == 5 && back.unitEvidence == "근거 조회2" && back.implementationNote?.contains("src/조회2.ts") == true && back.testFiles?[5] == ["orch.postman_collection.json"] && back.revisions[5] == "고쳐 주세요." && back.stageTimes?[3] == f.stageTimes![3]! + StageTime(work:10,wait:1) && back.versions?.count == f.versions?.count && back.plans.count == 4)
        // 설계로 돌아가도 다른 기능의 설계는 그대로이고, 통합 테스트와 시스템 테스트는 다시 만든다.
        var design = f; let redesigned = design.returnGroups([g[1]],to:1,cause:"설계 결함",note:"고쳐 주세요.")
        precondition(redesigned && design.groups?.map(\.step) == [5,1,6] && design.slice(g[1])!.designLevel == 1 && design.slice(g[1])!.gates[1] && design.slice(g[0])!.plans.map(\.endpoint) == [f.plans[0].endpoint,f.plans[2].endpoint] && design.testFiles == [5:[],6:[]])
        // 다시 나눈 뒤 새 기능을 더하면, 설계를 시작할 때 통합 테스트와 시스템 테스트를 다시 만들게 한다.
        var wider = f; wider.amendments = ["원문"]; wider.proposal = Amendment(added:[Requirement("새 요구","내용",references:["원문"],Scenario("a","b","c"))],decisions:[],modified:[:]); _ = wider.applyAmendment(number:9)
        precondition(wider.groups?.map(\.step) == [5,5,6,nil] && wider.testFiles?[5] == ["orch.postman_collection.json"]); let added = wider.groups!.last!.id, started = wider.approveGroups(); precondition(started == [added])
        var fresh = wider.slice(added)!; try fresh.acceptDesign(GroupCheck.design(["FR-05-01"],"id"),stage:1); wider.absorb(fresh,added); precondition(wider.testFiles == [5:[],6:[]])
        fresh = wider.slice(added)!; fresh.advance(); try fresh.acceptDesign(GroupCheck.detail(["FR-05-01"]),stage:2); fresh.advance(); build(&fresh,"새"); wider.absorb(fresh,added)
        precondition(wider.merged == true && wider.step == 5 && wider.testFiles?[5] == [] && wider.testFiles?[6] == [] && wider.testFiles?[4]?.contains("src/새.test.ts") == true && wider.plans.count == 5,"\(wider.step) \(wider.testFiles ?? [:])")
        // 나눌 수 없으면 아무것도 바꾸지 않는다.
        try refuses(f,[]); try refuses(f,[g[0],UUID()]); try refuses(f,[g[0]],0); try refuses(f,[g[0]],5)
        var odd = f; odd.groups?[1].ids = []; try refuses(odd,[g[0]]); odd = f; odd.completedTasks = [0]; try refuses(odd,[g[0]]); odd = f; odd.groups?[0].state = nil; try refuses(odd,[g[0]])
        odd = f; odd.saveDraft(odd.drafted!.reversed()); precondition(odd.groups == nil && !odd.splittable)
    }
}
#endif
