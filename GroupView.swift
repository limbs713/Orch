import SwiftUI

extension Feature {
    /// 단위 테스트를 통과하고 다른 기능을 기다리는, 잘라 낸 기능인지. 통합 테스트부터는 합친 태스크에서 함께 하므로 기능에서는 할 일이 없다.
    var passedUnit: Bool { taskID != nil && step > 4 }
    /// 테스트를 통과한 뒤에 누르는 버튼의 이름. 기능은 통합 테스트로 이동하지 않고 다른 기능을 기다린다.
    var moveTitle: String { taskID != nil && step == 4 ? "확인하고 계속" : "\(stages[nextStep])로 이동" }
}
extension Workspace {
    /// 태스크 화면에서 고른 기능. 기능별로 진행하지 않거나 이미 합쳤으면 nil이다.
    var activeGroup: UUID? { f.taskID == nil ? nil : f.workID }
    /// 화면에 보이는 태스크나 기능의 값을 고친다.
    func change(_ edit:(inout Feature) -> Void) { if let id = activeGroup { edit(&items[id]) } else { edit(&items[index]) } }
    /// 요구사항 추가를 분석하는 동안에는 기능을 승인할 수 없다.
    var amending: Bool { f.taskID != nil && tasks[f.taskID] != nil }
    /// 검토한 요구사항 변경을 적용하고, 다시 설계해야 하는 것만 시작한다. 창을 닫으면 f가 고른 기능으로 바뀌므로 태스크(items[index])로 판단한다.
    func applyAmendment() {
        let result = items[index].applyAmendment(number:items.count+1)
        if let item = result.added { items.adopt(item) }
        save(); syncDocuments(index); modal = ""
        if result.reopened && items[index].managed { if items[index].grouped { for id in items[index].undesigned { startAnalysis(index,group:id) } } else { startAnalysis(index) } }
        if result.added?.step == 1 { startAnalysis(items.count-1) }
        splitHeld(index)
    }
    /// 확인을 받은 뒤에 기능을 떼어 낸다. 남은 기능의 설계가 모두 끝나 합쳐졌으면 다음 단계를 시작한다.
    func detachGroup(_ id:UUID) {
        guard !locked, let i = items.place(id), tasks[items[i].workID] == nil, let item = items[i].detachGroup(id,number:items.count+1) else { return }
        items.adopt(item); save(); syncDocuments(i); if index == i { focus(i) }
        if item.step == 1 { startAnalysis(items.count-1) }
        if items[i].merged == true { afterMerge(i) }
    }
    /// 기능의 상태. 요구사항을 승인하지 않은 기능은 결정을 기다린다.
    func groupRow(_ i:Int,_ group:WorkGroup) -> (state:StoryState,text:String) {
        guard let f = items[i].slice(group.id) else {
            let open = items[i].openQuestions(group).count; return (.waiting,open > 0 ? "결정할 사항 \(open)개" : "요구사항 승인 대기")
        }
        return f.step >= Feature.mergeStep && !f.passedUnit ? (.done,"설계 완료") : groupStatus(i,f)
    }
    /// 요구사항을 승인한 기능의 상태와 문구. 구현할 순서를 기다리는 기능과 단위 테스트를 통과한 기능은 사용자가 할 일이 없다.
    func groupStatus(_ i:Int,_ f:Feature) -> (state:StoryState,text:String) {
        if let id = f.workID, tasks[id] == nil, items[i].needsStart(id) { return (.waiting,"구현 시작 대기") }
        return Self.groupStatus(f,f.state(busy:tasks[f.workID] != nil,asking:!commandRequests(f.workID).isEmpty),queued:queued(f.workID),wait:f.workID.flatMap { buildWait(i,$0) })
    }
    static func groupStatus(_ f:Feature,_ state:StoryState,queued:Bool,wait:String?) -> (state:StoryState,text:String) {
        if f.passedUnit { return (.done,"단위 테스트 통과") }
        if let wait, state == .waiting { return (.held,wait) }
        return (state,"\(stages[f.step]) · " + (state == .working && queued ? "순서 대기" : state == .working || state == .asking ? state.rawValue : f.status))
    }
    /// 구현할 순서를 기다리는 이유. 구현을 함께 하면 순서가 없다. 결과를 확인하기만 하면 되는 기능은 기다리지 않는다.
    func buildWait(_ i:Int,_ id:UUID) -> String? { Feature.mergeStep > 3 && items[i].slice(id)?.blocker != nil ? items[i].buildWait(id) : nil }
    /// 실패한 기능을 지금 다시 실행할 수 없는 이유. 작업 폴더를 함께 쓰므로 구현 중인 다른 기능이나 먼저 구현해야 하는 기능이 끝나야 한다.
    func buildBlock(_ i:Int,_ id:UUID) -> String? {
        guard Feature.mergeStep > 3, items[i].grouped, let groups = items[i].groups, let own = groups.first(where:{ $0.id == id }), items[i].builder != id else { return nil }
        let ahead = groups.first { $0.id == items[i].builder } ?? groups.first { own.needs?.contains($0.id) == true && ($0.step ?? 0) < Feature.mergeStep }
        return ahead.map { "‘\($0.name)’ 기능이 단위 테스트를 통과하면 실행할 수 있습니다." }
    }
    /// 저절로 시작하지 않는 기능의 구현이나, 단위 테스트로 돌아온 기능에서 누를 버튼의 이름. 지금 시작할 수 없거나 설정할 것이 있으면 nil이다.
    func unitAction(_ i:Int,_ id:UUID) -> String? {
        if tasks[id] == nil, items[i].needsStart(id) { return "구현 시작" }
        guard Feature.mergeStep > 3, let f = items[i].slice(id), f.step == 4, tasks[id] == nil, buildBlock(i,id) == nil else { return nil }
        switch f.unitWork(agent:Analyst.current(4) != nil) { case .generate?: return f.reviewNote(4) != nil ? "테스트 수정" : "테스트 생성"; case .run?: return "테스트 실행"; case nil: return nil }
    }
    /// 실패하거나 중단한 채로 수정 잠금을 가진 기능
    func stuckBuild(_ i:Int) -> Feature? { items[i].builder.flatMap { items[i].slice($0) }.flatMap { groupStatus(i,$0).state == .attention ? $0 : nil } }
    /// 멈춘 기능의 구현이나 단위 테스트를 다시 실행한다.
    func retryBuild(_ i:Int,_ id:UUID) {
        items[id].repairCount = 0
        if items[id].testRoot == nil { startAnalysis(i,group:id) } else { runTests(i,group:id) }
    }
    /// 단계 막대의 색. 사용자가 할 일이 있으면 상태의 색을 쓴다.
    static func groupColor(_ state:StoryState) -> Color { switch state { case .attention: .red; case .asking, .waiting: amber; case .working: liveBlue; default: purple } }
    /// 태스크 화면 위쪽의 기능 목록. 사용자가 할 일이 있는 기능이 먼저이다. 기능별로 진행하지 않으면 아무것도 보여 주지 않는다.
    @ViewBuilder var groupList: some View {
        if items.indices.contains(index), items[index].grouped, let groups = items[index].groups {
            let rows = groups.map { ($0,groupRow(index,$0)) }.enumerated().sorted { a,b in
                let x = Story.order.firstIndex(of:a.element.1.state) ?? 0, y = Story.order.firstIndex(of:b.element.1.state) ?? 0; return x == y ? a.offset < b.offset : x < y
            }.map(\.element)
            let builds = Feature.mergeStep > 3, steps = Array(["요구사항","API","상세","구현","단위"].prefix(Feature.mergeStep))
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:10) { Text("기능 \(groups.count)개").font(.headline); Text(builds ? "기능을 선택하면 설계와 구현을 볼 수 있습니다." : "기능을 선택하면 설계를 볼 수 있습니다.").font(.callout).foregroundStyle(.secondary); Spacer(minLength:0) }.padding(14)
                ForEach(rows,id:\.0.id) { group,row in
                    let chosen = activeGroup == group.id, fresh = items[index].slice(group.id) == nil && items[index].step > 0, open = items[index].slice(group.id) == nil && !items[index].openQuestions(group).isEmpty
                    Divider()
                    HStack(spacing:0) {
                    Button { if open { showDecisions(index) } else { focus(index,group:group.id) } } label: {
                        HStack(spacing:12) {
                            StoryDot(state:row.state)
                            Text(group.name).bold().lineLimit(1).help(group.reason ?? group.name).frame(width:145,alignment:.leading)   // 버튼이 있는 줄에서도 막대의 위치가 같게 한다.
                            Text("요구사항 \(group.ids.count)개").font(.callout).foregroundStyle(.secondary).fixedSize()
                            OrchSteps(names:steps,current:items[index].slice(group.id)?.step ?? 0,color:Self.groupColor(row.state)).frame(width:CGFloat(steps.count) * 38)
                            Text(row.text).font(.callout).foregroundStyle(row.state == .attention ? .red : row.state == .waiting ? amber : ink.opacity(0.75)).lineLimit(1).help(row.text).frame(maxWidth:.infinity,alignment:.leading)
                            Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(.tertiary)
                        }.padding(.horizontal,14).padding(.vertical,10).background(chosen ? purple.opacity(0.08) : .clear).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("\(group.name), \(row.text)").accessibilityAddTraits(chosen ? .isSelected : [])
                    if let action = unitAction(index,group.id) { Button(action) { focus(index,group:group.id); retryBuild(index,group.id) }.buttonStyle(OrchButton(.primary,small:true)).disabled(locked).fixedSize().padding(.trailing,14) }
                    if fresh && groups.count > 1 { Button("떼어 내기") { asking = .detach(group.id) }.buttonStyle(OrchButton(small:true)).disabled(locked || tasks[items[index].workID] != nil || items[index].proposal != nil).fixedSize().padding(.trailing,14).help(builds ? "결정이 늦어지면 별도 태스크로 떼어 내서, 나머지 기능이 기다리지 않고 통합 테스트로 넘어가게 합니다." : "결정이 늦어지면 별도 태스크로 떼어 내고 나머지를 먼저 구현합니다.") }
                    }
                }
                Divider()
                if let stuck = stuckBuild(index), let id = stuck.workID, let name = groups.first(where:{ $0.id == id })?.name {
                    HStack(spacing:8) {
                        Label("‘\(name)’ 기능이 멈췄습니다. 고친 파일이 작업 폴더에 남아 있어 다음 기능을 시작하지 않습니다.",systemImage:"exclamationmark.triangle").foregroundStyle(amber).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                        Spacer(minLength:8)
                        Group { Button("다시 실행") { retryBuild(index,id) }.disabled(locked); Button("변경 파일 보기") { show("변경 내역") }.disabled(stuck.workPath == nil) }.buttonStyle(OrchButton(small:true)).fixedSize()
                    }.padding(14).background(amber.opacity(0.07))
                    Divider()
                }
                Text(builds ? "구현과 단위 테스트는 기능마다 차례로 진행하고, 모든 기능이 통과하면 통합 테스트부터 함께 진행합니다." : "모든 기능의 설계를 승인하면 구현부터는 함께 진행합니다.").lineSpacing(3).fixedSize(horizontal:false,vertical:true).font(.callout).foregroundStyle(.secondary).padding(14).frame(maxWidth:.infinity,alignment:.leading).background(mist)
            }.clipShape(RoundedRectangle(cornerRadius:12)).panel()
            if activeGroup != nil, let name = groups.first(where:{ $0.id == activeGroup })?.name {
                HStack(spacing:8) { Text(name).font(.title3.bold()).lineLimit(1); pills(f.requirementIndices.map(f.requirementID),purple) }
            }
        }
    }
}

#if STORY_CHECK
private struct GroupHost: View { let screen:Workspace, connect:(Workspace) -> Void; var body: some View { connect(screen); return Color.clear.frame(width:1,height:1) } }
enum GroupViewCheck {
    @MainActor private static var renderers = [ImageRenderer<GroupHost>]()   // 없어지면 연결한 상태도 사라진다.
    @MainActor static func live(_ items:[Feature],tasks:[UUID] = [],cause:Int = 0,modal:String = "") -> Workspace {
        var screen: Workspace?
        renderers.append(ImageRenderer(content:GroupHost(screen:Workspace(tasks:Dictionary(uniqueKeysWithValues:tasks.map { ($0,Task {}) }),cause:cause,items:items,stories:[],unread:[],modal:modal,vaultLink:nil,folders:[:])) { screen = $0 }))
        _ = renderers.last?.cgImage; return screen!
    }
    /// 기능마다 단계가 steps인 태스크. 비어 있으면 기능으로 나누지 않은 태스크이다.
    static func task(_ steps:[Int]) -> Feature {
        let names = ["조회","등록","집계"]; var f = Feature(project:"P",title:"대여",spec:"원문",endpoint:"",expected:"",step:5); f.workID = UUID(); f.designLevel = 2
        f.drafted = names.map { Requirement("도서 \($0)","도서를 \($0)합니다.",references:["원문"],Scenario("a","b","c")) }
        if !steps.isEmpty { f.groups = steps.indices.map { WorkGroup(name:names[$0],ids:["FR-0\($0 + 1)-01"],state:GroupState(step:steps[$0],gates:[false,false,false],designLevel:2)) }; f.step = steps.min()! }
        return f
    }
    @MainActor static func run() throws {
        let merge = Feature.mergeStep; Feature.mergeStep = 3; defer { Feature.mergeStep = merge; renderers = [] }
        func todo(_ w:Workspace,_ id:UUID) -> [String] { w.noticeStories.first { $0.id == id }!.todo.map(\.title) }
        // 설계만 따로 하면 지금과 같다.
        let old = task([3,2]), before = live([old]); precondition(before.groupRow(0,old.groups![0]) == (.done,"설계 완료") && before.groupState(0) == .waiting && before.returnable.isEmpty && before.stuckBuild(0) == nil)
        Feature.mergeStep = 5
        // 기능마다 구현하기 전에 승인한 기능은 저절로 시작하지 않고 [구현 시작]을 눌러 달라고 알린다. 누르면 이어서 시작한다.
        var earlyDesign = task([3,2,2]); let first = earlyDesign.groups![0].id; earlyDesign.edits = [0:Feature.samples[1].plans[0]]
        let still = live([earlyDesign]); still.startBuild(0); let row0 = still.groupRow(0,still.items[0].groups![0])
        precondition(row0 == (.waiting,"구현 시작 대기") && still.unitAction(0,first) == "구현 시작" && todo(still,first) == ["구현을 시작해 주세요"] && still.items[0].slice(first)!.analysisState == nil && still.items[0].history == earlyDesign.history,"\(row0) \(todo(still,first))")
        still.retryBuild(0,first); precondition(still.items[0].groups![0].starts == true && still.items[0].slice(first)!.analysisState == "설정 필요" && !still.items[0].needsStart(first) && todo(still,first) != ["구현을 시작해 주세요"])
        // 다른 기능이 구현 중일 때 누르면 순서를 기다린다.
        var busy = task([3,3,2]); busy.edits = [0:Feature.samples[1].plans[0],1:Feature.samples[1].plans[0]]; busy.groups![1].work = GroupWork(); let queue = live([busy]); queue.retryBuild(0,busy.groups![0].id)
        precondition(queue.items[0].groups![0].starts == true && queue.items[0].slice(busy.groups![0].id)!.analysisState == nil && queue.groupRow(0,queue.items[0].groups![0]) == (.held,"구현 순서 대기 · ‘등록’ 다음"))
        // 통과한 기능은 완료로 보고 알리지 않는다. API가 없어 6단계로 간 기능도 같다. 나누지 않은 태스크는 지금처럼 알린다.
        var f = task([5,4,3]); let g = f.groups!.map(\.id); f.groups![1].work = GroupWork(); f.groups![2].starts = true; f.groups![1].state!.testError = "테스트가 실패했습니다."
        let w = live([f,task([])]), row = w.groupRow(0,f.groups![0]); precondition(row == (.done,"단위 테스트 통과") && todo(w,g[0]).isEmpty && todo(w,w.items[1].workID!) == ["통합 테스트를 생성해 주세요"],"\(row) \(todo(w,g[0]))")
        let skipped = task([6,4]); precondition(todo(live([skipped]),skipped.groups![0].id).isEmpty)
        // 통과한 순간에는 기능의 소식으로만 알리고 통합 테스트로 넘어가라고 하지 않는다. 확인이 필요한 단위 테스트는 버튼의 이름이 다르다.
        var earlier = f; earlier.groups![0].state!.step = 4
        let news = noticeChanges(from:live([earlier]).noticeStories,to:live([f]).noticeStories,viewing:nil,on:Set(NoticeKind.allCases)).post.filter { $0.story == g[0] }
        precondition(news.map(\.title) == ["단위 테스트를 통과했습니다"] && !news[0].body.contains("이동") && earlier.slice(g[0])!.moveTitle == "확인하고 계속" && task([]).moveTitle == "시스템 테스트로 이동","\(news)")
        // 순서를 기다리는 기능은 할 일로 보지 않는다. 실패했거나 실행 중이면 그 상태를 보여 준다.
        let third = f.slice(g[2])!, wait = "구현 순서 대기 · ‘등록’ 다음"
        precondition(Workspace.groupStatus(third,.waiting,queued:false,wait:wait) == (.held,wait) && Workspace.groupStatus(third,.attention,queued:false,wait:wait).state == .attention && Workspace.groupStatus(third,.working,queued:true,wait:wait).text == "구현 · 순서 대기")
        // 단위 테스트로 돌아온 기능은 할 일로 알리고, 다른 기능이 구현 중이면 끝날 때까지 알리지 않는다. 실패한 기능도 그동안에는 실행할 수 없다.
        var returned = f; returned.groups![1].state!.testError = nil; let fourth = returned.slice(g[1])!
        precondition(NoticeStory(fourth,busy:false)!.todo.map(\.title) == ["단위 테스트를 생성해 주세요"] && NoticeStory(fourth,busy:false,waiting:true)!.todo.isEmpty)
        precondition(w.buildBlock(0,g[1]) == nil && w.buildBlock(0,g[2]) == "‘등록’ 기능이 단위 테스트를 통과하면 실행할 수 있습니다." && w.unitAction(0,g[2]) == nil && before.buildBlock(0,old.groups![1].id) == nil)
        precondition(f.slice(g[0])!.status == "다른 기능 대기" && f.slice(g[1])!.status == "확인 필요" && task([]).status == "생성 대기")
        // 요구사항 추가를 분석하는 동안 끝난 구현은 분석이 끝난 뒤에 한 번만 넘어간다. 사용자가 확인할 것이 있거나 단위 테스트 단계이면 넘어가지 않는다.
        var built = task([3,2,2]); let own = built.groups![0].id; built.edits = [0:Feature.samples[1].plans[0]]; built.groups![0].work = GroupWork(); built.groups![0].state!.completedTasks = [0]; built.groups![0].state!.implementationNote = "a.ts"
        let analyzing = live([built],tasks:[built.workID!]); analyzing.startBuild(0); precondition(analyzing.items[0].groups?.map(\.step) == [3,2,2])
        let ended = live([built]); ended.startBuild(0); let count = ended.items[0].history.count; precondition(ended.items[0].groups?.map(\.step) == [4,2,2] && ended.items[0].builder == own && count > built.history.count,"\(ended.items[0].history)")
        for test in ended.items[0].slice(own)!.checks(4) { ended.items[own].record(test.id,passed:true,note:"확인") }; ended.items[own].unitEvidence = "근거"; ended.items[own].qualityConfirmed = true
        let recorded = ended.items[0].history.count; for _ in 0..<3 { ended.startBuild(0) }; precondition(ended.items[own].step == 4 && ended.items[own].blocker == nil && ended.items[0].history.count == recorded)
        var checking = built; checking.groups![0].state!.commandChanges = [3:["old.test.ts"]]; let confirming = live([checking]); confirming.startBuild(0); precondition(confirming.items[0].groups?.map(\.step) == [3,2,2] && confirming.items[0].history == checking.history)
        // 실패한 채로 잠금을 가진 기능만 멈춘 것으로 본다.
        precondition(w.stuckBuild(0)?.workID == g[1] && w.groupState(0) == .attention && live([f],tasks:[g[1]]).stuckBuild(0) == nil)
        w.focus(0,group:g[0]); precondition(w.selected == 4 && w.f.passedUnit); w.focus(0,group:g[1]); precondition(w.selected == 4 && !w.f.passedUnit); w.focus(1); precondition(w.selected == 5)
        // 기능별로 진행하는 동안 원인을 분류하면 고른 기능만 돌아가고 잠금은 그대로이다.
        w.focus(0,group:g[1]); w.show("실패 원인"); w.note = "고쳐 주세요."; precondition(w.returnable.isEmpty && !w.invalid); w.apply()
        precondition(w.items[0].groups!.map(\.step) == [5,3,3] && w.items[0].builder == g[1] && w.items[0].slice(g[1])!.repairReason == "고쳐 주세요." && w.items[0].slice(g[2])!.repairReason == nil && w.modal.isEmpty)
        // 합친 뒤에는 설계나 구현으로 돌려보낼 기능을 고른다. 테스트 결함과 요구사항으로 돌아가는 설계 결함에서는 고르지 않는다.
        var joined = task([3,3,3]); joined.merged = true; joined.step = 5; joined.failed = true
        for (step,cause,count) in [(5,0,3),(5,1,0),(5,2,3),(6,0,3),(6,1,0),(6,2,0)] { var x = joined; x.step = step; precondition(live([x],cause:cause).returnable.count == count,"\(step) \(cause)") }
        Feature.mergeStep = 3; precondition(live([joined]).returnable.isEmpty); Feature.mergeStep = 5
        let back = live([joined]); back.focus(0); back.show("실패 원인"); back.note = "고쳐 주세요."; let ids = joined.groups!.map(\.id)
        back.returning = []; precondition(back.invalid); back.apply(); precondition(back.items[0].step == 5 && back.modal == "실패 원인")
        back.returning = [ids[1]]; precondition(!back.invalid && back.returnIDs == [ids[1]]); back.apply()
        // 기능을 나누지 못하면 지금처럼 태스크 전체가 돌아가고 이력에 남긴다.
        let item = back.items[0]; precondition(item.grouped ? item.slice(ids[1])!.step == 3 && item.slice(ids[0])!.passedUnit : item.step == 3 && item.history.contains("기능을 나누어 돌려보내지 못해 모든 기능이 함께 돌아갑니다."),"\(item.step) \(item.history)")
    }
}
#endif
