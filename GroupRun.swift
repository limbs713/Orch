import Foundation

/// 기능별 구현의 순서와 수정 잠금. 한 태스크의 기능은 작업 폴더를 함께 쓰므로 한 번에 하나만 구현하고 단위 테스트한다.
extension Feature {
    /// 수정 잠금을 가진 기능
    var builder: UUID? { grouped ? groups?.first { $0.work != nil }?.id : nil }
    /// 지금 구현을 시작할 기능. 먼저 구현해야 하는 기능을 모두 마친 것 가운데 상세 설계를 가장 먼저 승인한 것이다. 저절로 시작해도 되는 기능만 고른다.
    var nextBuild: UUID? {
        guard grouped, Self.mergeStep > 3, builder == nil else { return nil }
        return (groups ?? []).filter { $0.starts == true && unbuilt($0).isEmpty && awaitsBuild($0.id) }.min { ($0.designed ?? .distantPast) < ($1.designed ?? .distantPast) }?.id
    }
    /// 기능마다 구현하기 전에 설계를 승인해서, 사용자가 [구현 시작]을 눌러야 시작하는 기능인지
    func needsStart(_ id:UUID) -> Bool { grouped && Self.mergeStep > 3 && builder != id && groups?.first { $0.id == id }?.starts != true && awaitsBuild(id) }
    /// 구현을 기다리는 이유. 예: "구현 순서 대기 · ‘조회’ 다음"
    func buildWait(_ id:UUID) -> String? {
        guard grouped, let group = groups?.first(where:{ $0.id == id }), let f = slice(id), f.step >= 3, f.step < Self.mergeStep, !f.failed, f.analysisError == nil, builder != id, !needsStart(id) else { return nil }
        let ahead = groups?.first { $0.id == builder } ?? unbuilt(group).first ?? groups?.first { $0.id == nextBuild }
        return ahead.flatMap { $0.id == id ? nil : "구현 순서 대기 · ‘\($0.name)’ 다음" }
    }
    /// 수정 잠금을 잡는다. 다른 기능이 가지고 있으면 false를 돌려준다.
    mutating func claim(_ id:UUID) -> Bool {
        guard grouped, let i = groups?.firstIndex(where:{ $0.id == id }), builder == nil || builder == id else { return false }
        if groups?[i].work == nil { groups?[i].work = GroupWork(since:Date()) }
        return true
    }
    /// 고친 파일(touched)을 기능에 옮기고 잠금(work)을 지운다.
    mutating func release(_ id:UUID) {
        guard let i = groups?.firstIndex(where:{ $0.id == id }), groups?[i].work != nil else { return }
        let paths = touched(id); groups?[i].touched = paths.isEmpty ? nil : paths; groups?[i].work = nil
    }
    /// 이 기능이 지금까지 고친 파일
    func touched(_ id:UUID) -> [String] { groups?.first { $0.id == id }.map { Set(($0.touched ?? []) + ($0.work?.touched ?? [])).sorted() } ?? [] }
    /// 지금 구현이나 단위 테스트를 시작해도 되는지. 잠금을 가진 기능은 먼저 구현할 기능이 다시 설계로 돌아갔어도 이어서 한다. 기다리면 둘 다 시작하지 못한다.
    func canBuild(_ id:UUID) -> Bool { builder == id || builder == nil && groups?.first { $0.id == id }.map { unbuilt($0).isEmpty } == true }
    /// 설계를 승인했고 구현하지 않은 기능. 실패했거나 중단했으면 사용자가 다시 실행할 때까지 시작하지 않는다.
    func awaitsBuild(_ id:UUID) -> Bool { slice(id).map { $0.step == 3 && $0.ready && !$0.failed && $0.analysisError == nil && $0.pendingJob == nil && $0.blocker != nil } == true }
    /// 먼저 구현해야 하지만 아직 단위 테스트를 통과하지 않은 기능
    private func unbuilt(_ group:WorkGroup) -> [WorkGroup] { (groups ?? []).filter { group.needs?.contains($0.id) == true && ($0.step ?? 0) < Self.mergeStep } }
}
extension GroupWork {
    /// 작업 폴더에 남긴 변경이 없는지. 확실하지 않으면 false이다.
    var clean: Bool { changes?.isEmpty != false && touched?.isEmpty != false && unrecorded != true }
    /// 끝난 작업이 고친 것을 남긴다. 빌드하다가 앱이 종료되면 같은 작업의 결과를 다시 받으므로 이미 넣은 기록은 뺀다.
    mutating func record(_ made:[Command.Change],edited:[String]) {
        let known = Set((changes ?? []).map(\.id)), added = made.filter { !known.contains($0.id) }
        if !added.isEmpty { changes = (changes ?? []) + added }
        if !edited.isEmpty { touched = Set((touched ?? []) + edited).sorted() }
        if made.isEmpty && !edited.isEmpty { unrecorded = true }
    }
}
extension [Feature] {
    /// 기능이 가진 수정 잠금. 기능이 아니거나 잠금이 없으면 nil이고, 이때 옵셔널 체이닝으로 고치면 아무것도 바뀌지 않는다.
    subscript(work id:UUID) -> GroupWork? {
        get { place(id).flatMap { self[$0].groups?.first { $0.id == id }?.work } }
        set { if let i = place(id), let n = self[i].groups?.firstIndex(where:{ $0.id == id }) { self[i].groups?[n].work = newValue } }
    }
}
extension Workspace {
    /// nextBuild를 시작한다. 2초마다 모든 태스크에서 부르므로 시작할 것이 없으면 아무것도 바꾸지 않는다.
    /// 잠금을 가진 기능이 설계를 고쳤거나 테스트에서 구현으로 돌아왔으면 그 기능을 다시 시작한다. 요구사항 추가를 분석하는 동안 구현이 끝나서 넘어가지 못했으면 분석이 끝난 뒤에 넘어간다.
    func startBuild(_ i:Int) {
        guard Feature.mergeStep > 3, !locked, items.indices.contains(i), items[i].grouped, items[i].proposal == nil, tasks[items[i].workID] == nil else { return }
        guard let id = items[i].builder ?? items[i].nextBuild, tasks[id] == nil, jobs[id] == nil else { return }
        if items[i].builder == id, let f = items[i].slice(id), f.continues, f.analysisError == nil { advance(i,group:id); return }
        guard items[i].awaitsBuild(id) else { return }
        startAnalysis(i,group:id)
    }
    /// 기능을 태스크로 합친 뒤에 할 일
    func afterMerge(_ i:Int) { if items[i].step <= 3 { startAnalysis(i) } }
}

#if AUTOMATION_CHECK
enum GroupRunCheck {
    @MainActor static func run() async throws {
        let step = Feature.mergeStep; defer { Feature.mergeStep = step }
        let ids = (1...3).map { "FR-0\($0)-01" }, g = [UUID(),UUID(),UUID()]
        var f = Feature(project:"P",title:"backend",spec:"원문",endpoint:"",expected:""); f.workID = UUID(); f.step = 1; f.designLevel = 0
        f.drafted = ids.map { Requirement("요구 \($0)","내용",references:["원문"],Scenario("a","b","c")) }
        // 등록은 조회 다음에 구현한다. 삭제는 가장 늦게 승인했다.
        f.groups = zip(["조회","등록","삭제"],g).enumerated().map { n,row in WorkGroup(id:row.1,name:row.0,ids:[ids[n]],needs:n == 1 ? [g[0]] : nil,state:GroupState(step:1,gates:[true,true,true],designLevel:0)) }
        func design(_ n:Int,at date:Double) {
            var s = f.slice(g[n])!; s.edits = [n:Feature.samples[1].plans[0]]; s.step = 3; s.designLevel = 2; f.groups?[n].designed = Date(timeIntervalSince1970:date); f.groups?[n].starts = true; f.absorb(s,g[n])
        }
        func edit(_ n:Int,_ change:(inout Feature) -> Void) { var s = f.slice(g[n])!; change(&s); f.absorb(s,g[n]) }
        func saved() throws { f = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(f)); f.restoreProgress() }

        // 3단계에서 합치는 지금의 앱에서는 기능의 구현을 시작하지 않는다.
        Feature.mergeStep = 3; design(1,at:1); design(2,at:3); precondition(f.nextBuild == nil && f.buildWait(g[2]) == nil && f.merged == nil)
        Feature.mergeStep = 5
        // 등록을 먼저 승인했어도 조회를 기다리고, 조회와 관계없는 삭제가 먼저 시작한다.
        precondition(f.nextBuild == g[2] && !f.canBuild(g[1]) && f.buildWait(g[1]) == "구현 순서 대기 · ‘조회’ 다음" && f.buildWait(g[2]) == nil)
        design(0,at:2); precondition(f.nextBuild == g[0] && f.buildWait(g[2]) == "구현 순서 대기 · ‘조회’ 다음")
        precondition(f.claim(g[0]) && f.claim(g[0]) && !f.claim(g[2]) && f.builder == g[0] && f.nextBuild == nil && f.awaitsBuild(g[0]) && !f.canBuild(g[2]))

        // 기능마다 구현하기 전에 승인한 기능은 저절로 시작하지 않고, 다른 기능을 막지 않는다. 앱을 다시 실행해도 같다.
        var prior = f; prior.release(g[0]); prior.groups?[0].starts = nil; prior = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(prior)); prior.restoreProgress()
        precondition(prior.needsStart(g[0]) && prior.awaitsBuild(g[0]) && prior.nextBuild == g[2] && prior.buildWait(g[0]) == nil && !prior.needsStart(g[2])); prior.groups?[2].starts = nil; precondition(prior.nextBuild == nil)
        prior.groups?[0].starts = true; precondition(!prior.needsStart(g[0]) && prior.nextBuild == g[0]); Feature.mergeStep = 3; precondition(!prior.needsStart(g[2])); Feature.mergeStep = 5
        // 아무것도 고치지 않고 끝났으면 잠금을 풀 수 있고, 실패한 기능은 저절로 다시 시작하지 않는다.
        var list = [f]; precondition(list[work:g[0]]?.clean == true && list[work:g[1]] == nil); list[work:g[1]]?.unrecorded = true; precondition(list[work:g[1]] == nil)
        list[work:g[0]]?.start = "abc"; precondition(list[work:g[0]]?.clean == true); var stopped = list[0]; stopped.release(g[0]); precondition(stopped.builder == nil && stopped.nextBuild == g[0])
        var s = stopped.slice(g[0])!; s.analysisError = "중단"; stopped.absorb(s,g[0]); precondition(stopped.nextBuild == g[2] && stopped.buildWait(g[0]) == nil)
        // 되돌리지 못한 파일이 있으면 다음 작업이 깨끗하게 끝나도 잠금을 풀지 않는다.
        var kept = list; kept[work:g[0]]?.unrecorded = true; precondition(kept[work:g[0]]?.clean == false)

        // 빌드에 실패하거나 빌드 중에 중단해도 기록과 잠금이 남고, 앱을 다시 실행해도 같다. 같은 작업을 이어받으면 기록이 늘지 않는다.
        let change = Command.Change(n:1,id:"a",path:"src/a.swift",before:"1",after:"2")
        list[work:g[0]]?.record([change],edited:["src/a.swift"]); list[work:g[0]]?.record([change],edited:["src/a.swift"]); f = list[0]
        edit(0) { $0.failed = true; $0.analysisError = "검증을 통과하지 못했습니다." }; try saved()
        let work = f.groups![0].work!; precondition(!work.clean && work.start == "abc" && work.changes?.map(\.id) == ["a"] && work.touched == ["src/a.swift"] && work.unrecorded == nil)
        precondition(f.builder == g[0] && f.nextBuild == nil && !f.awaitsBuild(g[0]) && !f.claim(g[2]) && f.canBuild(g[0]))
        var plain = GroupWork(); plain.record([],edited:["b.swift"]); precondition(plain.unrecorded == true && !plain.clean)   // 기록을 남기지 않는 에이전트

        // 확인을 기다리거나 테스트하는 동안에도 잠금이 남는다. 통과하면 다음 기능을 시작하고, 고친 파일의 목록은 기능에 남는다.
        edit(0) { $0.failed = false; $0.analysisError = nil; $0.finishImplementation(["src/a.swift"],sources:["src/a.swift"]); $0.commandChanges = [3:["tests/old.swift"]] }
        try saved(); precondition(f.builder == g[0] && f.slice(g[0])!.confirming && !f.awaitsBuild(g[0]))
        edit(0) { $0.advance(manual:true); $0.testFiles = [4:["tests/a.swift"]] }; try saved(); precondition(f.groups?.map(\.step) == [4,3,3] && f.builder == g[0] && f.groups?[0].work?.start == "abc")
        func pass(_ n:Int) {
            var s = f.slice(g[n])!; for test in s.checks(4) { s.record(test.id,passed:true,note:"확인") }; s.unitEvidence = "TOTAL 90%"; s.qualityConfirmed = true
            s.advance(); precondition(s.step >= 5,s.blocker ?? ""); f.release(g[n]); f.absorb(s,g[n])
        }
        pass(0); try saved(); precondition(f.groups![0].step! >= 5 && f.builder == nil && f.groups?[0].touched == ["src/a.swift"] && f.nextBuild == g[1] && f.buildWait(g[2]) == "구현 순서 대기 · ‘등록’ 다음" && f.merged == nil)
        // 잠금을 가진 기능은 먼저 구현할 기능이 설계로 돌아가도 이어서 하고, 테스트에서 구현으로 돌아와도 다시 시작한다.
        precondition(f.claim(g[1])); var back = f; s = back.slice(g[0])!; s.reopenDesign("재검토",note:"고쳐 주세요."); back.absorb(s,g[0]); precondition(back.canBuild(g[1]) && back.awaitsBuild(g[1]) && !back.canBuild(g[2]))
        edit(1) { $0.finishImplementation(["b"],sources:["b"]); $0.advance(); $0.classify(3,cause:"구현 결함",note:"고쳐 주세요.") }; precondition(f.builder == g[1] && f.awaitsBuild(g[1]) && f.slice(g[0])!.step >= 5)
        for n in 1...2 { precondition(f.claim(g[n])); edit(n) { $0.finishImplementation(["b\(n)"],sources:["b\(n)"]); $0.advance() }; pass(n) }
        precondition(f.merged == true && f.builder == nil && f.nextBuild == nil)

        // 뒤의 기능을 되돌려도 앞 기능의 코드와 그 사이에 사용자가 고친 파일이 남는다.
        let fm = FileManager.default, source = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString), home = UUID(); try fm.createDirectory(at:source,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:source); try? fm.removeItem(at:Worktree.home.appendingPathComponent(home.uuidString)) }
        for args in [["init","-q"],["commit","--allow-empty","-qm","start"]] { try Worktree.git(source,["-c","user.name=Test","-c","user.email=test@example.com"] + args) }
        let root = try Worktree.prepare(path:source.path,id:home); func path(_ name:String) -> URL { root.appendingPathComponent(name) }
        try Data("a".utf8).write(to:path("a.txt")); try Data("u".utf8).write(to:path("user.txt")); let before = try Worktree.snapshot(root)
        try Data("ab".utf8).write(to:path("a.txt")); try Data("b".utf8).write(to:path("b.txt"))
        let undone = try Worktree.revert(root,to:before,touched:[path("a.txt").path,path("b.txt").path]); precondition(undone.count == 2 && undone.kept == 0 && !undone.failed)
        let texts = ["a.txt","user.txt","b.txt"].map { try? String(contentsOf:path($0),encoding:.utf8) }; precondition(texts == ["a","u",nil],"\(texts)")
    }
}
#endif
