import SwiftUI

private struct AnalysisPending: Error {}   // 처음 나누려는데 분석 중인 저장소가 있다.

extension Workspace {
    /// 태스크를 나누기 전에 분석이 끝나기를 기다릴 저장소의 경로
    func analyzing(_ project:String) -> [String] { ProjectConfig.load(project).analyzing(AnalysisQueue.shared.state) }
    /// 아직 나누지 않은 스토리를 나눈다. 2초마다 부른다.
    func splitNew() { for id in stories.splittable(in:items,analyzing:analyzing) { startSplit(id) } }
    /// 앱을 다시 실행했을 때 나누던 작업을 이어받는다.
    func resumeSplits() {
        for story in stories {
            guard let pending = story.pendingJob, jobs[story.id] == nil else { continue }
            if let job = AnalysisJob.restore(pending) { startSplit(story.id,resume:job) } else { stories[story.id]?.lostSplit(in:items) }
        }
    }
    /// 원문을 저장소별 태스크로 나눈다. 처음 나눌 때와 다시 나눌 때 모두 쓴다. now이면 분석 중인 저장소를 기다리지 않는다.
    /// failure는 직전 결과의 형식 오류이고, 자동으로 다시 실행할 때만 있다. assign이면 전체를 나누지 않고 맡은 태스크가 없는 줄만 배정한다.
    func startSplit(_ id:UUID,now:Bool = false,assign:Bool = false,failure:String? = nil,resume:AnalysisJob? = nil) {
        guard !locked, tasks[id] == nil, stories[id] != nil else { return }
        if resume == nil { stories[id]?.assigning = assign ? true : nil }
        guard let agent = resume?.agent ?? Analyst.current() else {
            stories[id]?.splitError = "단계별 설정에서 요구사항 담당 에이전트를 선택해 주세요."; save(); return
        }
        let job = resume ?? AnalysisJob(agent:agent)
        jobs[id] = job; stories[id]?.pendingJob = job.id; stories[id]?.splitError = nil
        let assigning = stories[id]?.assigning == true, work = stories[id]?.work ?? ""
        if resume != nil { stories[id]?.history.append("\(work) · 작업 복구 · \(agent.label)") }
        save()
        tasks[id] = Task { @MainActor in
            var job = job, start = [UUID](), retry:String?, latest:Error?
            do {
                if resume == nil, let project = stories[id]?.project {
                    await refreshFolders(project)
                    try Task.checkCancellation()
                    if !now {
                        // 앱을 종료해서 남은 분석은 저절로 이어지지 않는다. 먼저 대기열에 넣지 않으면 앱을 다시 실행한 뒤에는 분석을 기다리지 않고 나눈다.
                        AnalysisQueue.shared.add(AnalysisQueue.shared.pending(ProjectConfig.load(project)))
                        while !analyzing(project).isEmpty {
                            if stories[id]?.neverSplit(in:items) == true { throw AnalysisPending() }
                            // 다시 나눌 때는 2초 반복이 시작하지 않으므로 여기에서 기다린다. 기다리는 동안에도 실행 중인 수에 들어간다.
                            outputs[id] = "저장소 분석이 끝나면 태스크를 나눕니다."
                            try await Task.sleep(for:.seconds(2))
                        }
                    }
                    try await turn(id)
                    job = jobs[id] ?? job   // 차례가 왔을 때 다시 만든 작업을 쓴다.
                    job.retried = failure == nil ? nil : true
                    stories[id]?.history.append("\(work) · 작업 시작 · \(job.agent.label)"); save()
                }
                var copy:SourceCopy?, saved = job.supplement, result:SplitResult
                if let saved { result = saved.draft } else if assigning { result = SplitResult(split:StorySplit(summary:"",skipped:[],excluded:[]),pieces:[],droppedQuotes:0,droppedUses:0) } else {
                    let answer = try await runSplit(job,id,failure:failure,resuming:resume != nil,copy:&copy), (story,items,_,folders) = try splitState(id)
                    result = try story.readSplit(answer,folders:folders,items:items)
                }
                result = try await Story.supplement(result,from:saved,now:{ try splitState(id) }) { next in
                    if saved != nil { saved = nil; return try await splitAnswer(job,id,resuming:true) }
                    return try await runSupplement(next,id,job:&job,copy:&copy)
                } failed: { latest = $0; stories[id]?.noteSupplement($0) }
                let folders = try splitState(id).folders
                guard var story = stories[id] else { throw CancellationError() }
                start = try story.finish(result.connected(to:folders),into:&items,running:Set(jobs.keys),failure:latest); stories[id] = story
            } catch is AnalysisPending {   // 아직 나누지 않은 스토리로 돌아가고, 분석이 끝나면 2초 반복이 다시 시작한다.
            } catch { retry = stories[id]?.failSplit(error,in:items,cancelled:Task.isCancelled,retried:job.retried == true) }
            // 여기부터는 await가 없다.
            tasks[id] = nil; outputs[id] = nil; closeSplit(job,id)
            for own in start { if let i = items.firstIndex(where:{ $0.workID == own }) { startAnalysis(i) } }
            if let retry { startSplit(id,now:true,failure:retry) }
        }
    }
    /// 실행 중이거나 순서를 기다리는 작업. 태스크는 workID, 나누는 스토리는 id이다.
    var runningIDs: Set<UUID> { Set(jobs.keys).union(tasks.keys) }
    /// 태스크를 다시 나눌 수 없는 이유. nil이면 startSplit으로 시작할 수 있다.
    func resplitBlock(_ story:Story) -> String? { story.resplitBlock(in:items,running:runningIDs,analyzing:analyzing(story.project)) }
    /// 빠진 내용을 배정할 수 없는 이유
    func assignBlock(_ story:Story) -> String? { locked ? "저장되지 않는 상태여서 빠진 내용을 배정할 수 없습니다." : story.resplitBlock(in:items,running:runningIDs,analyzing:analyzing(story.project),then:"빠진 내용을 배정할") }
    /// 맡은 태스크가 없는 줄만 배정한다. 잃는 것이 없으므로 확인하지 않고 바로 시작한다. 시작할 수 없으면 false를 돌려준다.
    @discardableResult func assign(_ id:UUID) -> Bool {
        guard !locked, let story = stories[id], assignBlock(story) == nil else { return false }
        startSplit(id,now:true,assign:true); return true
    }
    /// 함께 지울 항목의 위치. 실행 중인 것이 있어 지울 수 없으면 nil이다. 버튼을 막을 때도 쓴다.
    func removable(_ rows:Set<Int> = [],story:UUID? = nil) -> Set<Int>? { items.removal(rows,story:story,running:runningIDs) }
    /// 태스크나 기존 스토리를 지운다. story를 넘기면 그 스토리와 태스크를 모두 지운다. 확인 창을 연 뒤에 시작한 작업이 있을 수 있으므로 여기에서 다시 확인하고, 지울 수 없으면 아무것도 바꾸지 않는다.
    /// Git 작업 폴더와 브랜치도 함께 지운다. 확인 창에서 알렸으므로 커밋하지 않은 변경이 있어도 지운다.
    @discardableResult func remove(_ rows:Set<Int> = [],story:UUID? = nil) -> Bool {
        guard let rows = removable(rows,story:story) else { return false }
        let closed = story != nil && openStory == story, gone = closed || rows.contains(index), board = showAgents
        // 보고 있던 태스크를 지우면 그 스토리의 화면을 열고, 열려 있던 스토리를 지우면 그 스토리의 자리에서 가장 가까운 항목을 연다.
        let next = nearest(closed ? rows.min() ?? index : index,removing:rows,of:items.count), parent = showsWork ? f.part?.story : openStory
        if let id = session, id == story || rows.contains(where:{ items[$0].workID == id }) { session = nil }
        let unsplit = stories.filter { $0.unsplit(in:items) }.map(\.id), removed = rows.sorted().map { items[$0] }
        items = items.indices.filter { !rows.contains($0) }.map { items[$0] }; stories.removeAll { $0.id == story }
        // 나눈 결과가 저장되지 않은 스토리도 태스크를 모두 지웠을 때 저절로 다시 나누지 않게 한다.
        for i in stories.indices where stories[i].unsplit(in:items) && !unsplit.contains(stories[i].id) { stories[i].split = StorySplit(summary:"",skipped:[],excluded:[]) }
        hovered = nil; renaming = nil
        if gone { focus(next,story:parent.flatMap { stories[$0]?.id }); showAgents = board } else { index = next }
        dropHelps(); let saved = !locked && store(items,stories) && ProjectConfig.defaults.synchronize()
        discard(removed,saved:saved); return true
    }
    /// 지운 항목의 Git 작업 폴더와 브랜치를 메인 스레드 밖에서 하나씩 지운다. 지운 결과를 저장하지 못했으면 다시 실행했을 때 항목이 돌아오므로 남긴다. 남긴 것이 있으면 이유와 위치를 알린다.
    private func discard(_ gone:[Feature],saved:Bool) {
        // 기다리는 동안 프로젝트의 설정이 바뀔 수 있으므로 저장소는 먼저 구한다.
        let gone = gone.compactMap { f in f.workID.flatMap { id in f.workPath.map { (id:id,path:$0,title:f.title,source:f.sourceFolder ?? f.config.path) } } }
        guard !gone.isEmpty else { return }
        cleaning = Task { @MainActor [before = cleaning] in
            await before?.value   // 같은 저장소에서 Git을 동시에 실행하면 잠금 때문에 실패할 수 있다.
            for f in gone {
                // 지우기 전에 시작한 확인이 이 폴더를 읽고 있을 수 있다. 지운 항목은 새로 확인하지 않는다.
                while saved && (mergeRun.active || reviews.runs[f.id] != nil) { try? await Task.sleep(for:.milliseconds(200)) }
                let place = "\n작업 폴더: \(f.path)\n브랜치: orch/\(f.id)", notice:String?
                if !saved { notice = "삭제한 결과를 저장하지 못해서 작업 폴더와 브랜치를 지우지 않았습니다." + place }
                else if let other = items.first(where:{ $0.workID == f.id || $0.workPath == f.path }) { notice = "‘\(other.title)’ \(other.unit)에서 사용하고 있어서 작업 폴더와 브랜치를 지우지 않았습니다." + place }
                else {
                    let sources = ProjectConfig.names.flatMap { ProjectConfig.load($0).folders.map(\.path) }
                    notice = await Task.detached(priority:.utility) { Worktree.discard(f.id,saved:f.path,source:f.source,sources:sources) }.value
                }
                if let notice { leftovers.append("‘\(f.title)’: " + notice) }
            }
        }
    }
    /// 저장소의 태스크를 직접 추가하고 요구사항 분석을 시작한다. 화면은 옮기지 않는다. 추가할 수 없으면 false를 돌려준다.
    @discardableResult func addTask(_ folder:String,to id:UUID,note:String,needs:[UUID]) -> Bool {
        guard !locked, var story = stories[id], story.add(folder,note:note,needs:needs,folders:ProjectConfig.load(story.project).folders.map(\.path),to:&items) != nil else { return false }
        stories[id] = story; save(); startAnalysis(items.count-1); return true
    }
    /// 나누는 스토리와 결과를 합칠 태스크, 실행 중인 작업, 연결된 저장소의 지금 값. 스토리를 지웠으면 중단한 것으로 본다.
    private func splitState(_ id:UUID) throws -> (story:Story,items:[Feature],running:Set<UUID>,folders:[String]) {
        guard let story = stories[id] else { throw CancellationError() }
        return (story,items,Set(jobs.keys),ProjectConfig.load(story.project).folders.map(\.path))
    }
    /// 끝난 작업의 사용량을 더하고 next로 바꾼다. 앱이 그 사이에 종료되어도 앞에서 나눈 결과를 잃지 않도록 저장한 뒤에 작업 폴더를 지운다.
    private func closeSplit(_ job:AnalysisJob,_ id:UUID,next:AnalysisJob? = nil) {
        if let usage = job.usage { stories[id]?.usage = (stories[id]?.usage ?? []) + [usage] }
        if FileManager.default.fileExists(atPath:job.file("wide").path) { stories[id]?.history.append("태스크 나누기 · " + Worktree.wideNotice) }
        stories[id]?.pendingJob = next?.id; jobs[id] = next; save()
        try? FileManager.default.removeItem(at:job.directory)
        Task.detached(priority:.utility) { Worktree.removeSources(job.id) }
    }
    /// 연결된 저장소의 사본을 읽게 해서 에이전트의 답변을 받는다. 순서와 방법은 perform의 0단계와 같다. 빠진 줄을 배정할 때 다시 쓰도록 사본을 copy에 남긴다.
    private func runSplit(_ job:AnalysisJob,_ id:UUID,failure:String?,resuming:Bool,copy:inout SourceCopy?) async throws -> String {
        if resuming { return try await splitAnswer(job,id,resuming:true) }
        guard let story = stories[id] else { throw CancellationError() }
        var current = job
        let report = splitReport(job,id), sources = ProjectConfig.load(story.project).folders
        await report("소스 폴더의 사본을 준비하고 있습니다.")
        let made = try await splitSources(sources,job.id,id); copy = made
        let agentic = job.agent.cli == "Claude Code"
        var todo = agentic
        if todo && job.agent.api { todo = await Task.detached { AgentCommand.supportsRestricted() }.value }
        try Task.checkCancellation()
        var prompt = story.splitPrompt(items:items,documents:sources.documents,failure:failure)
        prompt += await splitOverview(made,tools:agentic,hints:prompt)
        prompt += try await consult(Feature(project:story.project,title:story.title,spec:story.spec,endpoint:"",expected:""),stage:0,split:id,report:report)
        prompt += AnalysisJob.guide(files:agentic,todo:todo)
        if agentic { current.root = made.root.path; current.writes = false }
        return try await splitAnswer(current,id,prompt:prompt)
    }
    /// 나눈 결과에서 빠진 줄을 배정하는 작업으로 바꾸고 에이전트의 답변을 받는다. 이미 실행 중인 자리를 이어서 쓰므로 순서를 다시 기다리지 않는다.
    private func runSupplement(_ next:Supplement,_ id:UUID,job:inout AnalysisJob,copy:inout SourceCopy?) async throws -> String {
        var new = AnalysisJob(agent:Analyst.current() ?? job.agent); new.supplement = next
        let agentic = new.agent.cli == "Claude Code", prompt:String
        outputs[id] = "빠진 내용 \(next.lines.count)줄을 배정하고 있습니다."
        do {
            guard let story = stories[id] else { throw CancellationError() }
            let sources = ProjectConfig.load(story.project).folders, made:SourceCopy
            if let copy { made = try Worktree.moveSources(copy,to:new.id) } else { made = try await splitSources(sources,new.id,id) }
            copy = made
            let request = story.supplementPrompt(next.lines,draft:next.draft,items:items,folders:sources.map(\.path))
            prompt = request + (await splitOverview(made,tools:agentic,hints:request)) + AnalysisJob.guide(files:agentic,todo:false)
            if agentic { new.root = made.root.path; new.writes = false }
            try Task.checkCancellation()
            try new.store()   // 앞 작업의 폴더를 지운 뒤에 앱이 종료되어도 앞에서 나눈 결과를 여기에서 다시 읽는다.
        } catch {   // 앞의 작업에 남아 있는 사본은 그 작업을 끝낼 때 지운다.
            copy = nil; try? FileManager.default.removeItem(at:new.directory)
            Task.detached(priority:.utility) { [id = new.id] in Worktree.removeSources(id) }
            throw error
        }
        stories[id]?.history.append("\(stories[id]?.work ?? "") · 빠진 내용 \(next.lines.count)줄 배정 시작 · \(new.agent.label)")
        // 프롬프트까지 만든 뒤에 바꾼다. 그 전에 앱이 종료되면 앞 작업의 저장된 답을 다시 읽어 이어서 한다.
        closeSplit(job,id,next:new); job = new
        return try await splitAnswer(new,id,prompt:prompt)
    }
    private func splitReport(_ job:AnalysisJob,_ id:UUID) -> @Sendable (String) async -> Void {
        { text in await MainActor.run { if jobs[id]?.id == job.id { outputs[id] = String(text.suffix(4000)) } } }
    }
    private func splitSources(_ sources:[ProjectConfig],_ job:UUID,_ id:UUID) async throws -> SourceCopy {
        let work = Task.detached { try Worktree.copySources(sources,id:job) }
        let copy = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        for name in copy.skipped { stories[id]?.history.append("\(stories[id]?.work ?? "") · 소스 폴더 ‘\(name)’을 읽지 못해 제외했습니다.") }
        guard !copy.folders.isEmpty else { throw PaneError("연결된 소스 폴더를 읽지 못했습니다.") }
        return copy
    }
    private func splitOverview(_ copy:SourceCopy,tools:Bool,hints:String) async -> String {
        await Task.detached { "\n" + copy.overview(tools:tools) + (tools ? "" : "\n" + copy.text(hints:hints)) }.value
    }
    private func splitAnswer(_ job:AnalysisJob,_ id:UUID,prompt:String = "",resuming:Bool = false) async throws -> String {
        let raw = try await AgentPanes.shared.run(job,prompt:prompt,resuming:resuming,report:splitReport(job,id))
        try Task.checkCancellation()
        if let remark = AnalysisJob.remark(raw) { stories[id]?.history.append("\(stories[id]?.work ?? "") · 에이전트가 결과와 함께 설명을 남겼습니다: " + remark) }
        return AnalysisJob.answer(raw)
    }
}

/// 확인 창에서 묻는 것. 기존 스토리와 태스크는 위치이고 나눈 스토리는 id이다.
enum Asking: Equatable { case detach(UUID), remove(Int), removeStory(UUID), resplit(UUID), complete(Int) }
extension Workspace {
    /// 열려 있는 창이 없어서 화면의 내용이 저절로 바뀌어도 되는지. 자동 승인은 이때만 한다.
    var undisturbed: Bool { modal.isEmpty && asking == nil && leftovers.isEmpty }
    func busyNotice(_ unit:String) -> String { "이 \(unit)의 작업이 실행 중이어서 삭제할 수 없습니다." }
    /// 확인 창의 내용. 창을 연 뒤에 작업이 시작되어 할 수 없게 되면 그 이유를 보여 준다. 기존 스토리의 문구는 바꾸지 않는다.
    var question: (title:String,message:String,confirm:String,role:OrchButton.Kind)? {
        switch asking {
        case .detach(let id)?: items.place(id).flatMap { i in items[i].groups?.first { $0.id == id } }.map { ("‘\($0.name)’ 기능을 별도 태스크로 떼어 낼까요?","새 태스크와 브랜치에서 결정할 사항에 답한 뒤 진행합니다. 다시 합칠 수는 없습니다. " + (Feature.mergeStep > 3 ? "남은 기능이 모두 단위 테스트를 통과했으면 바로 합쳐서 통합 테스트로 넘어갑니다." : "남은 기능의 설계가 모두 끝났으면 바로 구현을 시작합니다."),"떼어 내기",.primary) }
        case .remove(let i)?: items.indices.contains(i) ? ("‘\(items[i].title)’ \(items[i].unit)를 삭제할까요?",items[i].part != nil && removable([i]) == nil ? busyNotice(items[i].unit) : items.removalNotice(i),"삭제",.danger) : nil
        case .removeStory(let id)?: stories[id].map { ("‘\($0.title)’ 스토리를 삭제할까요?",removable(story:id) == nil ? busyNotice("스토리") : items.removalNotice(story:id),"삭제",.danger) }
        case .resplit(let id)?: stories[id].map { ("‘\($0.title)’ 스토리의 태스크를 다시 나눌까요?",resplitBlock($0) ?? $0.resplitNotice(in:items) ?? "","다시 나누기",.primary) }
        case .complete(let i)?: items.indices.contains(i) ? ("‘\(items[i].title)’ \(items[i].unit)를 완료로 옮길까요?",items[i].completeNotice,"완료로 이동",.primary) : nil
        case nil: nil
        }
    }
    func confirmed() {
        switch asking {
        case .detach(let id)?: detachGroup(id)
        case .remove(let i)?: if items.indices.contains(i) { remove([i]) }
        case .removeStory(let id)?: remove(story:id)
        case .resplit(let id)?: resplit(id,confirmed:true)
        // complete는 이미 완료했거나 리뷰 단계가 아닌 스토리를 바꾸지 않는다.
        case .complete(let i)?: if items.indices.contains(i) { items[i].complete("직접 완료로 옮김 · " + (items[i].mergeCheck?.summary ?? "merge를 확인하지 않음")); save() }
        case nil: break
        }
    }
    /// "다시 나누기" 버튼이 모두 부른다. 태스크가 있으면 확인을 받고 없으면 바로 시작한다. 확인하는 동안 작업이 시작될 수 있으므로 매번 다시 확인하고, 나눌 수 없으면 false를 돌려준다.
    @discardableResult func resplit(_ id:UUID,confirmed:Bool = false) -> Bool {
        guard let story = stories[id], resplitBlock(story) == nil else { return false }
        if confirmed || story.resplitNotice(in:items) == nil { startSplit(id) } else { asking = .resplit(id) }
        return true
    }
    /// 태스크를 추가할 수 없는 이유
    func addBlock(_ story:Story) -> String? {
        storyFolders.isEmpty ? "연결된 저장소가 없습니다." : story.addable(storyFolders,items:items).isEmpty ? "모든 저장소에 태스크가 있습니다." : nil
    }
    /// 요구사항을 추가할 수 없는 이유. "요구사항 추가" 버튼이 나오는 조건과 같다.
    func amendBlock(_ f:Feature) -> String? {
        if locked { return "저장되지 않는 상태여서 요구사항을 추가할 수 없습니다." }
        if busy(f) { return "‘\(f.title)’의 작업이 실행 중입니다. 끝나면 요구사항을 추가할 수 있습니다." }
        if f.proposal != nil { return "‘\(f.title)’에 검토할 요구사항 변경이 있습니다. 검토를 마치면 요구사항을 추가할 수 있습니다." }
        return f.amendable ? nil : "‘\(f.title)’의 요구사항을 승인하면 요구사항을 추가할 수 있습니다."
    }
    /// 상대 태스크로 이동해서, 지금 태스크가 기다리는 API를 적은 "요구사항 추가" 창을 연다.
    func requestAPI(from peer:Feature) {
        request(items.missingRequest(f,to:peer),from:peer)
    }
    /// 요구사항을 승인한 태스크로 이동해서, 그 태스크가 맡기로 한 원문의 줄을 적은 "요구사항 추가" 창을 연다. 사용자가 확인하고 시작한다.
    func requestLines(_ request:StorySplit.Request) {
        guard let peer = items.first(where:{ $0.workID == request.task }) else { return }
        self.request("원문의 다음 내용을 추가합니다.\n" + request.lines.joined(separator:"\n"),from:peer)
    }
    private func request(_ text:String,from peer:Feature) {
        guard amendBlock(peer) == nil, let i = items.firstIndex(where:{ $0.workID == peer.workID }) else { return }
        focus(i); selected = 0; show("요구사항 추가"); note = text
    }
    /// 승인한 태스크에 추가할 줄의 버튼을 막은 이유. 잠겨 있으면 추가하지 않기로 정할 수도 없다.
    func requestBlock(_ f:Feature) -> String? { locked ? "저장되지 않는 상태여서 요구사항을 추가하거나 추가하지 않기로 정할 수 없습니다." : amendBlock(f) }
    /// 승인한 태스크에 추가하지 않기로 한다. 다른 태스크도 맡지 않은 줄은 이유와 함께 제외한다.
    func declineLines(_ request:StorySplit.Request,of id:UUID) {
        guard !locked, stories[id] != nil else { return }
        stories[id]?.decline(request.lines,by:request.task,in:items)
        stories[id]?.history.append("빠진 내용 배정 · ‘\(items.first { $0.workID == request.task }?.title ?? "삭제된 태스크")’ 태스크에 원문 \(request.lines.count)줄을 추가하지 않기로 했습니다."); save()
    }
    /// "요구사항 변경 검토"를 취소한다. 빠져 있던 원문을 더하던 중이었으면 그 태스크에 더하지 않기로 한 것이므로 다시 더하지 않게 한다.
    func cancelAmendment() {
        let adding = f.adding; items[index].proposal = nil; items[index].dropRequest()
        if let adding, let id = f.home, let story = f.part?.story { stories[story]?.decline(adding,by:id,in:items) }
        save(); modal = ""; splitHeld(index)   // 검토하는 동안 답한 기능을 시작한다.
    }
    /// 빠져 있던 원문을 더하려면 기존 요구사항을 바꿔야 하는 태스크의 검토 창을 연다.
    func reviewAddition(_ i:Int) { focus(i); selected = 0; show("요구사항 변경 검토") }
    /// 태스크의 "결정할 사항"을 연다.
    func showDecisions(_ i:Int) { focus(i); selected = 0; tab = 6 }
}
/// 저장소 분석이 시작되거나 끝나면 다시 그린다. 태스크를 다시 나눌 수 있는지와 실행 중인 에이전트의 목록은 분석하는 저장소에 따라 달라지는데, 화면 전체를 다시 그리지 않도록 Workspace는 대기열을 지켜보지 않는다.
struct QueueWatch<Content:View>: View {
    @ObservedObject private var queue = AnalysisQueue.shared
    @ViewBuilder let content:() -> Content
    var body: some View { content() }
}

/// 태스크를 나누기 전의 안내. 저장소 하나의 분석이 끝날 때마다 문구를 바꾸려고 대기열을 지켜본다.
private struct AnalysisWait: View {
    @ObservedObject private var queue = AnalysisQueue.shared
    let analyzing:() -> [String], start:() -> Void
    var body: some View {
        let paths = analyzing(), names = paths.map { "‘\(folderTitle($0,in:paths))’" }.joined(separator:", ")
        HStack(spacing:12) {
            ProgressView().progressViewStyle(OrchSpinner())
            Text(paths.isEmpty ? "곧 태스크를 나눕니다." : names + " 저장소를 분석하고 있습니다. 끝나면 태스크를 나눕니다.").lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
            if !paths.isEmpty { Button("기다리지 않고 나누기",action:start).buttonStyle(OrchButton()).fixedSize() }
        }
    }
}

extension Workspace {
    /// 사용하는 API가 바뀌었거나 기다리는 API를 만드는 태스크가 없으면 사용자가 정할 일이 있으므로 실행 중이거나 완료한 것이 아니면 확인 필요로 본다.
    func workState(_ i:Int) -> StoryState {
        let state = items[i].grouped ? groupState(i) : items[i].state(busy:tasks[items[i].workID] != nil,asking:!commandRequests(items[i].workID).isEmpty)
        return [.asking,.working,.done,.attention].contains(state) || items.changedAPIs(for:items[i]).isEmpty && items.missingAPIs(for:items[i]) == nil ? state : .attention
    }
    /// 기능별로 진행하는 태스크의 상태. 사용자가 할 일이 있는 기능이 먼저이다. 결정을 기다리는 기능도 할 일로 본다.
    func groupState(_ i:Int) -> StoryState {
        let own = (items[i].groups ?? []).map { g in items[i].slice(g.id).map { groupStatus(i,$0).state } ?? .waiting }
        return tasks[items[i].workID] != nil ? .working : Story.order.first(where:own.contains) ?? .waiting
    }
    /// 사이드바의 도움말과 스토리 화면의 카드에 쓰는 자세한 상태. state는 workState의 값이다.
    func workStatus(_ i:Int,_ state:StoryState) -> String {
        // 기능마다 구현하는 동안 태스크에는 테스트 파일이 없어서 태스크의 status는 맞지 않는다.
        if [.asking,.working].contains(state) || items[i].grouped && items[i].step > 2 { return queued(items[i].workID) ? "순서 대기" : state.rawValue }
        return state == .attention && items[i].state(busy:false) != .attention ? items.changedAPIs(for:items[i]).isEmpty ? "API 확인" : "API 변경" : items[i].status
    }

    // MARK: 태스크 화면
    /// 제목 아래에 보여 주는, 사용하는 API가 바뀌었거나 만드는 태스크가 없을 때의 안내. 둘은 함께 나오지 않는다(missingAPIs 참고). 안내가 없으면 빈 간격이 남지 않도록 아무것도 만들지 않는다.
    @ViewBuilder var taskNotes: some View {
        groupList
        if f.part != nil {
            let changed = items.changedAPIs(for:f)
            if !changed.isEmpty {
                HStack(spacing:8) {
                    Label(changed.names + "의 API가 바뀌었습니다.",systemImage:"exclamationmark.triangle").foregroundStyle(amber).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:8)
                    Group {
                        Button("달라진 내용 보기") { show("달라진 API") }
                        Button("설계 유지") { if let id = f.workID { items.keepDesign(id); save() } }.disabled(locked || tasks[f.workID] != nil)
                        redesignButton
                    }.buttonStyle(OrchButton(small:true)).fixedSize()
                }.padding(12).background(amber.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
            }
            if let notice = items.missingNotice(f) {
                VStack(alignment:.leading,spacing:12) {
                    Label(notice,systemImage:"exclamationmark.triangle").foregroundStyle(amber).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                    // 상대가 여럿이거나 이름이 길면 버튼을 세로로 놓는다.
                    ViewThatFits(in:.horizontal) { HStack(spacing:8) { missingActions }; VStack(alignment:.leading,spacing:8) { missingActions } }
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(amber.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
            }
        }
        stageTimeNote
    }
    /// 만드는 태스크가 없는 API를 상대 태스크에 요청하거나 이 태스크의 설계를 다시 하는 버튼
    @ViewBuilder private var missingActions: some View {
        ForEach(items.missingAPIs(for:f)?.peers ?? [],id:\.workID) { peer in
            let block = amendBlock(peer)
            Button("‘\(peer.title)’에 요구사항 추가") { requestAPI(from:peer) }.disabled(block != nil).help(block ?? "‘\(peer.title)’ 태스크로 이동해서 기다리는 API를 요구사항으로 추가합니다.").fixedSize()
        }.buttonStyle(OrchButton(small:true))
        Button("수정 요청") { show("수정 요청") }.buttonStyle(OrchButton(small:true)).disabled(locked || tasks[f.workID] != nil).fixedSize()
    }
    /// 바뀐 API나 기다리던 API에 맞춰 1단계를 다시 여는 버튼. 요구사항 단계로 돌아가 있으면 1단계를 열 수 없으므로 요구사항을 승인한 뒤에 누를 수 있다.
    var redesignButton: some View {
        Button("다시 설계") { if let id = f.workID, items.redesign(id) { save(); focus(index); startAnalysis(index) } }
            .disabled(locked || tasks[f.workID] != nil || f.step == 0).help(f.step == 0 ? "요구사항을 승인한 뒤에 다시 설계할 수 있습니다." : "")
    }
    /// 설계할 때 받은 명세와 지금 명세를 상대 태스크와 endpoint별로 비교하는 창
    var apiChangesView: some View {
        let changed = items.changedAPIs(for:f)
        return VStack(alignment:.leading,spacing:14) {
            HStack { Text("달라진 API").font(.title2.bold()); Spacer(); Button("닫기") { modal = "" }.buttonStyle(OrchButton()).keyboardShortcut(.cancelAction) }
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:26) {
                    // 창을 연 뒤에 상대 태스크가 API를 다시 검토하거나 원래대로 되돌릴 수 있다.
                    if changed.isEmpty { Text("지금은 달라진 내용이 없습니다.") }
                    ForEach(changed,id:\.workID) { other in
                        let given = f.part?.apis?[other.workID]
                        VStack(alignment:.leading,spacing:12) {
                            Text(other.title).font(.title3.bold())
                            if given == nil { Text("설계할 때는 승인된 명세가 없었으므로 지금 명세의 모든 내용을 보여 줍니다.").foregroundStyle(.secondary) }
                            ForEach(apiChanges(given?.shape ?? [],other.apiSpec.shape),id:\.endpoint) { change in
                                Text(verbatim:change.endpoint).font(.headline)
                                HStack(alignment:.top,spacing:10) {
                                    comparisonColumn("빠진 내용",change.removed.isEmpty ? "없음" : change.removed.joined(separator:"\n"),amber)
                                    comparisonColumn("추가된 내용",change.added.isEmpty ? "없음" : change.added.joined(separator:"\n"),green)
                                }
                            }
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).lineSpacing(4).textSelection(.enabled)
            }
        }.padding(24).frame(width:820,height:580)
    }

    // MARK: 사이드바
    /// 스토리 줄과 그 아래의 태스크 줄. 태스크가 없으면 펼칠 것이 없으므로 기존 스토리와 같은 한 줄이다.
    func storyGroup(_ story:Story,_ line:StoryLine) -> some View {
        let key = line.key, single = line.items.isEmpty, open = !single && isOpen(folders,story.project,story.id,line.folder)
        let (state,note) = story.state(line.items.map(workState),busy:tasks[story.id] != nil)
        return VStack(alignment:.leading,spacing:2) {
            HStack(spacing:0) {
                if !single {
                    Button { withAnimation(.easeOut(duration:0.15)) { folders[story.project,default:[:]][story.id.uuidString] = !open } } label: {
                        Image(systemName:open ? "chevron.down" : "chevron.right").font(.system(size:9,weight:.semibold)).frame(width:18,height:33).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("\(story.title)의 태스크").accessibilityValue(open ? "펼침" : "접힘")
                }
                if renaming == key {
                    HStack { StoryDot(state:state); RenameField("스토리 이름",text:story.title) { name in renaming = nil; if let name { renameStory(story.id,name) } } }
                        .padding(.leading,single ? 9 : 0).padding(.trailing,3).padding(.vertical,3)
                } else {
                    Button { focus(index,story:story.id) } label: {
                        HStack { StoryDot(state:state); Text(story.title).lineLimit(1); Spacer(minLength:0) }
                            .padding(.leading,single ? 9 : 0).padding(.trailing,9).padding(.vertical,9).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(story.title + "\n" + note).accessibilityLabel("\(story.title), \(note)")
                    if hovered == key {
                        Button { renaming = key } label: { Image(systemName:"pencil") }.buttonStyle(.plain).padding(.trailing,8)
                            .help("이름 수정").accessibilityLabel("\(story.title) 이름 수정")
                        let busy = removable(story:story.id) == nil
                        Button { asking = .removeStory(story.id) } label: { Image(systemName:"trash") }.buttonStyle(.plain).padding(.trailing,9).disabled(busy)
                            .help(busy ? busyNotice("스토리") : "스토리 삭제").accessibilityLabel("\(story.title) 삭제")
                    }
                }
            }.background(openStory == story.id ? purple.opacity(0.11) : .clear,in:RoundedRectangle(cornerRadius:7))
                .onHover { hovered = $0 ? key : hovered == key ? nil : hovered }
            if open {
                VStack(alignment:.leading,spacing:1) { ForEach(line.items,id:\.self) { storyRow($0) } }
                    .padding(.leading,10).overlay(alignment:.leading) { Rectangle().fill(ink.opacity(0.12)).frame(width:1).padding(.leading,6) }
            }
        }
    }
    /// 스토리의 이름을 바꾼다. 태스크의 문서를 다시 쓰는 조건은 rename과 같다.
    func renameStory(_ id:UUID,_ text:String) {
        let name = text.trimmingCharacters(in:.whitespacesAndNewlines), own = items.indices.filter { items[$0].part?.story == id }
        guard let story = stories[id], !name.isEmpty, name != story.title else { return }
        stories[id]?.title = name
        for i in own { items[i].renameStory(name) }
        save()
        for i in own where tasks[items[i].workID] == nil && items[i].completedAt == nil { syncDocuments(i) }
    }

    // MARK: 스토리 화면
    func storyScreen(_ story:Story) -> some View {
        VStack(spacing:0) {
            HStack {
                Text(story.project).foregroundStyle(.secondary); Text("/").foregroundStyle(.tertiary); Text(story.title).bold().lineLimit(1).help(story.title); Spacer()
                Button { show("설정") } label: { Label("설정",systemImage:"gearshape") }
            }.padding(.horizontal,26).frame(height:54)
            Divider()
            ScrollView { storyDetails(story).padding(26) }.id(story.id)
        }.background(Color.white)
            // 설정 창에서 저장소를 바꾸거나 나누기가 끝나면 다시 읽는다.
            .task(id:[story.id.uuidString,story.project,modal,"\(jobs[story.id] == nil)"]) { storyFolders = ProjectConfig.load(story.project).folders.map(\.path) }
    }
    func storyDetails(_ story:Story) -> some View {
        let cards = items.cards(story.id), gaps = cards.isEmpty ? (lost:[],requests:[]) : story.shownGaps(in:items), rest = story.unchecked(storyFolders,items:items)
        return VStack(alignment:.leading,spacing:18) {
            VStack(alignment:.leading,spacing:8) {
                HStack(alignment:.firstTextBaseline,spacing:16) {
                    Text(story.title).font(.system(size:25,weight:.bold)).lineLimit(2).textSelection(.enabled).help(story.title); Spacer(minLength:0)
                    // 처음 나누기를 기다리는 동안 태스크를 추가하면 저절로 나누지 않게 되므로 그때는 메뉴를 보여 주지 않는다.
                    if !story.unsplit(in:items) { OrchMenu("나눈 결과 고치기") { splitMenu(story) }.fixedSize() }
                    if let url = story.source { Link("원본 티켓 ↗",destination:url).fixedSize() }
                }
                if let goal = story.split?.summary, !goal.isEmpty { Text(goal).lineSpacing(4).textSelection(.enabled) }
            }
            splitStatus(story,empty:cards.isEmpty)
            if !gaps.lost.isEmpty {
                gapNotice("원문 \(gaps.lost.count)줄을 맡은 태스크가 없습니다.",gaps.lost) {
                    // 배정하는 동안에는 위에 진행 상황이 나온다.
                    if jobs[story.id] == nil {
                        QueueWatch {
                            let block = assignBlock(story)
                            HStack(spacing:12) {
                                Button("빠진 내용 배정") { assign(story.id) }.buttonStyle(OrchButton(.primary,small:true)).disabled(locked || block != nil).fixedSize()
                                Text(block ?? ["전체를 다시 나누지 않고 이 내용만 맡을 태스크를 정합니다.",story.redesignNotice(in:items)].compactMap { $0 }.joined(separator:"\n")).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                            }
                        }
                    }
                }
            }
            ForEach(gaps.requests,id:\.task) { request in
                if let peer = items.first(where:{ $0.workID == request.task }) {
                    let block = requestBlock(peer)
                    gapNotice("‘\(peer.title)’ 태스크에 추가할 원문 \(request.lines.count)줄이 있습니다.",request.lines) {
                        Text(block ?? "요구사항을 이미 승인한 태스크여서 저절로 바꾸지 않았습니다. 내용을 확인하고 추가해 주세요.").foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                        HStack(spacing:8) {
                            Button("‘\(peer.title)’에 요구사항 추가") { requestLines(request) }.disabled(block != nil)
                            Button("추가하지 않기") { declineLines(request,of:story.id) }.disabled(locked).accessibilityLabel("‘\(peer.title)’에 추가하지 않기")
                        }.buttonStyle(OrchButton(small:true))
                    }
                }
            }
            approvalNotice(items.approvals(cards,running:runningIDs))
            if !cards.isEmpty {
                VStack(alignment:.leading,spacing:12) {
                    Text("태스크 \(cards.count)개 · " + cards.map(workState).counts).font(.headline)
                    ForEach(cards,id:\.self) { taskCard($0,story) }
                }
            }
            VStack(alignment:.leading,spacing:14) {
                let decisions = items.decisions(cards), unchanged = story.unchanged(in:items)
                if !decisions.isEmpty { StoryDecisions(items:items,groups:decisions,open:showDecisions) { helpView(items[$0],$1) } }
                if let split = story.split, !split.excluded.isEmpty {
                    DisclosureGroup("구현하지 않는 원문 \(split.excluded.count)개") {
                        VStack(alignment:.leading,spacing:10) {
                            ForEach(split.excludedGroups,id:\.reason) { group in
                                VStack(alignment:.leading,spacing:3) { quotes([group.text],purple); Text(verbatim:group.reason).foregroundStyle(.secondary).lineSpacing(3) }
                            }
                        }.textSelection(.enabled)
                    }
                }
                if !unchanged.isEmpty {
                    DisclosureGroup("변경이 필요 없는 저장소 \(unchanged.count)개") {
                        VStack(alignment:.leading,spacing:10) {
                            ForEach(unchanged,id:\.folder) { item in
                                VStack(alignment:.leading,spacing:3) { Text(folderTitle(item.folder,in:storyFolders)).bold().help(item.folder); Text(item.reason).lineSpacing(3) }
                            }
                        }.textSelection(.enabled)
                    }
                }
                if !rest.isEmpty {
                    DisclosureGroup {
                        VStack(alignment:.leading,spacing:8) {
                            Text("태스크가 없고, 변경이 필요 없다는 결과도 없는 저장소입니다. 고쳐야 할 내용이 있는지 확인해 주세요.").foregroundStyle(.secondary)
                            ForEach(rest,id:\.self) { Text(folderTitle($0,in:storyFolders)).bold().help($0) }
                        }
                    } label: { Text("확인하지 못한 저장소 \(rest.count)개").foregroundStyle(amber) }
                }
                DisclosureGroup("원문") { Text(verbatim:story.spec).lineSpacing(5).textSelection(.enabled) }
                DisclosureGroup("이력과 사용량") {
                    VStack(alignment:.leading,spacing:12) {
                        usageView(story.usage ?? [],work:"태스크 나누기")
                        ForEach(Array(story.history.enumerated().reversed()),id:\.offset) { _,text in
                            HStack(alignment:.firstTextBaseline,spacing:10) { Image(systemName:"clock").foregroundStyle(purple); Text(verbatim:text).lineSpacing(3).textSelection(.enabled) }
                        }
                    }
                }
            }.disclosureGroupStyle(OrchDisclosure())
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    /// 원문의 줄과 할 일을 알리는 안내. 줄이 많아도 화면이 느려지지 않게 다섯 줄 뒤는 글 하나로 보여 준다.
    private func gapNotice<Actions:View>(_ title:String,_ lines:[String],@ViewBuilder actions:() -> Actions) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Label(title,systemImage:"exclamationmark.triangle").foregroundStyle(amber)
            quotes(Array(lines.prefix(5)),amber)
            if lines.count > 5 { DisclosureGroup("나머지 \(lines.count - 5)줄") { quotes([lines.dropFirst(5).joined(separator:"\n")],amber) }.disclosureGroupStyle(OrchDisclosure()) }
            actions()
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(amber.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
    }
    /// "나눈 결과 고치기" 메뉴의 내용
    func splitMenu(_ story:Story) -> some View {
        QueueWatch {
            VStack(alignment:.leading,spacing:0) {
                splitAction("다시 나누기",resplitBlock(story)) { resplit(story.id) }
                splitAction("태스크 추가",addBlock(story)) { show("태스크 추가") }
            }
        }
    }
    @ViewBuilder private func splitAction(_ name:String,_ block:String?,action:@escaping () -> Void) -> some View {
        Button(name,action:action).disabled(locked || block != nil)
        // 메뉴는 내용의 폭에 맞춰 넓어지므로 이유의 폭을 정해서 줄을 바꾼다.
        if let block { Text(block).font(.caption).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal:false,vertical:true).frame(width:240,alignment:.leading).padding(.horizontal,10).padding(.bottom,8) }
    }
    private func resplitButton(_ story:Story) -> some View {
        QueueWatch {
            let block = resplitBlock(story)
            Button("다시 나누기") { resplit(story.id) }.buttonStyle(OrchButton(.primary)).disabled(locked || block != nil).fixedSize().help(block ?? "")
        }
    }
    @ViewBuilder var addTaskView: some View {
        if let story = openedStory {
            AddTask(folders:story.addable(storyFolders,items:items),all:storyFolders,locked:locked,peers:{ items.suppliers(story.id,except:$0) },close:{ modal = "" }) { folder,note,needs in
                let done = addTask(folder,to:story.id,note:note,needs:needs); if done { modal = "" }; return done
            }
        }
    }
    /// 승인할 것과 결정할 것의 수, 한꺼번에 처리하는 버튼. 할 일이 없으면 보여 주지 않는다.
    @ViewBuilder private func approvalNotice(_ found:(ready:[Approval],blocked:[(task:Int,reason:String)])) -> some View {
        let asking = found.blocked.filter { items[$0.task].unansweredCount > 0 && !items[$0.task].unreviewed }, open = asking.reduce(0) { $0 + items[$1.task].unansweredCount }
        let text = [found.ready.isEmpty ? nil : "승인할 것 \(found.ready.count)개",open == 0 ? nil : "결정할 사항 \(open)개"].compactMap { $0 }
        if !text.isEmpty {
            HStack(spacing:12) {
                Label(text.joined(separator:" · "),systemImage:"exclamationmark.circle").bold().foregroundStyle(amber); Spacer(minLength:0)
                if let first = asking.first { Button("결정하기") { showDecisions(first.task) }.fixedSize() }
                if !found.ready.isEmpty { Button("준비된 것 승인") { show("준비된 것 승인") }.buttonStyle(OrchButton(.primary)).disabled(locked).fixedSize() }
            }.padding(14).background(amber.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
        }
    }
    @ViewBuilder var approvalView: some View {
        if let story = openedStory {
            let found = items.approvals(items.cards(story.id),running:runningIDs)
            ApprovalList(ready:found.ready,blocked:found.blocked.map { ($0.task,items[$0.task].title,$0.reason,items[$0.task].unansweredCount > 0 && !items[$0.task].unreviewed) },locked:locked,close:{ modal = "" },
                         open:{ id in if let i = items.firstIndex(where:{ $0.workID == id }) { modal = ""; focus(i) } },decide:{ i,asks in modal = ""; if asks { showDecisions(i) } else if items[i].unreviewed { reviewAddition(i) } else { focus(i) } }) { if approve($0,of:story.id) == $0.count { modal = "" } }   // 빠진 태스크가 있으면 창에 남아 바뀐 내용을 다시 확인하게 한다.
        }
    }
    /// 승인 창에서 켜 둔 태스크를 승인하고 승인한 수를 돌려준다. 앞의 승인이 다른 태스크의 내용을 바꿀 수 있으므로, 하나씩 승인하기 직전에 사용자가 본 내용과 같은지 다시 확인한다.
    @discardableResult func approve(_ chosen:[Approval],of story:UUID) -> Int {
        guard !locked else { return 0 }
        return chosen.count { seen in
            guard items.approvals(items.cards(story),running:runningIDs).ready.contains(seen), let i = items.firstIndex(where:{ $0.workID == seen.id }) else { return false }
            advance(i,manual:true); return items.first { $0.workID == seen.id }?.step != seen.step
        }
    }
    /// 태스크를 나누는 상태. 다 나눴으면 아무것도 보여 주지 않는다.
    @ViewBuilder private func splitStatus(_ story:Story,empty:Bool) -> some View {
        Group {
            let assigning = story.assigning == true
            if let job = jobs[story.id] {
                let queued = queued(story.id)
                HStack(alignment:.top,spacing:12) {
                    ProgressView().progressViewStyle(OrchSpinner())
                    VStack(alignment:.leading,spacing:6) {
                        Text(queued ? "\(assigning ? "빠진 내용을 배정할" : "태스크를 나눌") 순서를 기다리고 있습니다." : job.supplement.map { "빠진 내용 \($0.lines.count)줄을 배정하고 있습니다." } ?? (assigning ? "빠진 내용을 배정하고 있습니다." : "태스크를 나누고 있습니다.")).bold()
                        if !queued {
                            FeedLoader(job:job,wait:Text("진행 상황을 불러오고 있습니다.")) {
                                TimelineView(.periodic(from:.now,by:1)) { _ in
                                    let status = agentStatus(story.id,job,AnalysisJob.now(job.events(),work:[]))
                                    Text(codeText(status)).lineLimit(2).help(status)
                                }
                            }.id(job.id)
                        }
                        Group { if queued { Text(job.agent.summary) } else { elapsedTime(job,prefix:job.agent.summary + " · ") } }.font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                    Button("Agent 현황") { session = story.id; showAgents = true }.buttonStyle(OrchButton()).fixedSize()
                    Button("중단") { tasks[story.id]?.cancel() }.buttonStyle(OrchButton(.danger)).fixedSize().help(job.stopHelp)
                }
            } else if let error = story.splitError {
                HStack(alignment:.top,spacing:12) {
                    Image(systemName:"exclamationmark.circle").foregroundStyle(.red)
                    VStack(alignment:.leading,spacing:6) {
                        Text(assigning ? "빠진 내용을 배정하지 못했습니다." : "태스크를 나누지 못했습니다.").bold()
                        Text(verbatim:error).lineSpacing(3).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                    }
                    Spacer(minLength:0)
                    // 다시 배정하는 버튼은 아래의 안내에 있다. 남은 줄을 직접 맡겼으면 안내가 없으므로 닫을 수 있어야 한다.
                    if assigning { Button("닫기") { stories[story.id]?.splitError = nil; stories[story.id]?.assigning = nil; save() }.buttonStyle(OrchButton()).fixedSize() } else { resplitButton(story) }
                }
            } else if story.unsplit(in:items) {
                AnalysisWait(analyzing:{ analyzing(story.project) }) { startSplit(story.id,now:true) }
            } else if empty { HStack(spacing:12) { Text("남은 태스크가 없습니다."); Spacer(minLength:0); resplitButton(story) } }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).background(mist,in:RoundedRectangle(cornerRadius:12)).panel()
    }
    private func taskCard(_ i:Int,_ story:Story) -> some View {
        let f = items[i], part = f.part, state = workState(i), working = [.asking,.working].contains(state), left = working ? 0 : f.unansweredCount
        let made = part?.provides ?? []
        let used: [String] = (part?.needs ?? []).map { need in
            let name = items.first { $0.workID == need.workID }?.title
            return "\(name ?? "삭제된 태스크") · \(need.api)"
        }
        let status = workStatus(i,state), stage = state == .held || f.step == 7 && state != .attention ? status : "\(stages[f.step]) · \(status)"
        return VStack(alignment:.leading,spacing:12) {
            HStack(spacing:10) {
                StoryDot(state:state)
                Text(f.title).font(.headline).lineLimit(1).truncationMode(.middle).help(f.sourceFolder ?? f.title)
                Spacer(minLength:12)
                Text(stage).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                Button("열기") { focus(i) }.buttonStyle(OrchButton(small:true)).accessibilityLabel("\(f.title) 열기")
            }
            Text(verbatim:f.partReason).lineSpacing(4).textSelection(.enabled)
            if state == .asking {
                Button { session = f.workID; showAgents = true } label: { Label("명령 실행 승인이 필요합니다.  ›",systemImage:"exclamationmark.circle").contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(amber).help("실행하려는 명령을 확인하고 답합니다.").accessibilityLabel("\(f.title)의 명령 실행 승인이 필요합니다.")
            }
            if left > 0 {
                Button { showDecisions(i) } label: { Label("결정할 사항 \(left)개에 답해 주세요.  ›",systemImage:"exclamationmark.circle").contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(amber).accessibilityLabel("\(f.title)의 결정할 사항 \(left)개에 답해 주세요.")
            }
            if f.step == 0, !working, f.unreviewed {
                Button { reviewAddition(i) } label: { Label("요구사항 변경을 검토해 주세요.  ›",systemImage:"exclamationmark.circle").contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(amber).help("빠져 있던 원문을 더하려면 기존 요구사항을 바꿔야 합니다.").accessibilityLabel("\(f.title)의 요구사항 변경을 검토해 주세요.")
            }
            if f.step == 0, !f.addedNames.isEmpty {
                Button { focus(i); selected = 0; tab = 1 } label: { Label("빠져 있던 원문에서 요구사항 \(f.addedNames.count)개를 더했습니다: \(f.addedNames.joined(separator:", "))  ›",systemImage:"plus.circle").multilineTextAlignment(.leading).lineSpacing(3).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(green).accessibilityLabel("\(f.title)에 더한 요구사항 \(f.addedNames.count)개 보기")
            }
            if !working, story.stuck(f,in:items) {
                Text("검토할 요구사항 변경이 있어 빠진 내용을 더할 수 없습니다. 요구사항을 승인한 뒤 변경을 검토해 주세요.").foregroundStyle(amber).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            }
            if f.step == 0, !working, let error = f.amendmentError { Text(verbatim:error).foregroundStyle(.red).lineSpacing(3).fixedSize(horizontal:false,vertical:true).textSelection(.enabled) }
            if story.dropped(f) {
                let busy = removable([i]) == nil
                HStack(spacing:12) {
                    Text("다시 나눈 결과에는 없는 태스크입니다.").lineSpacing(3).fixedSize(horizontal:false,vertical:true); Spacer(minLength:0)
                    Button("삭제") { asking = .remove(i) }.buttonStyle(OrchButton(.danger,small:true)).disabled(busy).fixedSize()
                        .help(busy ? busyNotice("태스크") : "태스크 삭제").accessibilityLabel("\(f.title) 삭제")
                }.padding(12).background(mist,in:RoundedRectangle(cornerRadius:9))
            }
            if let lines = part?.quotes, !lines.isEmpty { DisclosureGroup("맡은 원문 \(lines.count)곳") { quotes(lines,purple) }.disclosureGroupStyle(OrchDisclosure()) }
            if let lines = f.unusedLines {
                DisclosureGroup { quotes([lines.joined(separator:"\n")],purple) } label: { Text(verbatim:"요구사항을 새로 만들지 않은 원문 \(lines.count)줄: \(lines[0])").lineLimit(2).multilineTextAlignment(.leading) }
                    .disclosureGroupStyle(OrchDisclosure()).help("맡은 원문에는 더했지만 새 요구사항이나 고친 요구사항의 근거에 없는 줄입니다. 필요한 내용이 빠지지 않았는지 확인해 주세요.")
            }
            if !made.isEmpty { apis("만드는 API",made) }
            if !used.isEmpty { apis("사용하는 API",used) }
            if f.held && !working {
                HStack(spacing:12) {
                    Text(waitNotice(f)).lineSpacing(3).fixedSize(horizontal:false,vertical:true); Spacer(minLength:0)
                    if !items.awaited(by:f).isEmpty { Button("기다리지 않고 진행") { proceed(i) }.buttonStyle(OrchButton(small:true)).disabled(locked).fixedSize() }
                }.padding(12).background(mist,in:RoundedRectangle(cornerRadius:9))
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).panel()
    }
    private func apis(_ name:String,_ list:[String]) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:12) {
            Text(name).foregroundStyle(.secondary).frame(width:80,alignment:.leading)
            VStack(alignment:.leading,spacing:4) { ForEach(list.indices,id:\.self) { Text(verbatim:list[$0]).textSelection(.enabled) } }
        }
    }
    /// 원문에서 인용한 구절
    private func quotes(_ lines:[String],_ color:Color) -> some View {
        VStack(alignment:.leading,spacing:8) { ForEach(lines.indices,id:\.self) { Text(verbatim:lines[$0]).lineSpacing(3).textSelection(.enabled) } }
            .padding(.leading,12).overlay(alignment:.leading) { Rectangle().fill(color.opacity(0.35)).frame(width:2) }
    }
    /// API 대기인 태스크가 무엇을 기다리는지 알리는 문구
    func waitNotice(_ f:Feature) -> String {
        let others = items.awaited(by:f)
        if others.isEmpty { return f.proposal == nil ? "곧 API 설계를 시작합니다." : "요구사항 변경을 검토하면 API 설계를 시작합니다." }
        let states = others.map { $0.state(busy:tasks[$0.workID] != nil).rawValue }.joined(separator:", ")
        return "\(others.names)의 API 설계가 승인되면 시작합니다. (지금: \(states))"
    }
    /// 기다리던 API 설계를 기다리지 않고 시작한다. 검토할 요구사항 변경이 있으면 검토를 마친 뒤에 2초 반복이 시작한다.
    func proceed(_ i:Int) {
        let own = i == index ? activeGroup : nil, waits = items.awaited(by:work(i,own)).compactMap(\.workID)
        if let own { items[own].part?.loose = (items[own].part?.loose ?? []) + waits } else { items[i].part?.loose = (items[i].part?.loose ?? []) + waits }
        save()
        if items[i].proposal == nil { startAnalysis(i,group:own) }
    }
}

/// 모든 태스크의 "결정할 사항"과 고른 답. 답이 서로 맞는지 비교할 수 있게 답을 한 열에 놓고, 다른 태스크의 비슷한 질문에 다른 답을 골랐으면 그 답도 보여 준다. 답은 태스크 화면에서 고친다.
struct StoryDecisions<Help:View>: View {
    let items:[Feature], groups:[(task:Int,rows:[StoryDecision])], open:(Int) -> Void, help:(Int,String) -> Help
    @State private var expanded:Bool
    init(items:[Feature],groups:[(task:Int,rows:[StoryDecision])],open:@escaping (Int) -> Void,@ViewBuilder help:@escaping (Int,String) -> Help) {
        self.items = items; self.groups = groups; self.open = open; self.help = help
        _expanded = State(initialValue:groups.contains { items[$0.task].unansweredCount > 0 })   // 답할 것이 있으면 다른 태스크의 답을 보면서 정할 수 있게 펼친다.
    }
    var body: some View {
        let left = groups.reduce(0) { $0 + items[$1.task].unansweredCount }
        DisclosureGroup(isExpanded:$expanded) {
            VStack(alignment:.leading,spacing:18) {
                ForEach(groups,id:\.task) { group in
                    VStack(alignment:.leading,spacing:8) {
                        Text(items[group.task].title).bold().help(items[group.task].sourceFolder ?? "")
                        VStack(spacing:0) {
                            ForEach(group.rows.indices,id:\.self) { i in
                                if i > 0 { Divider() }
                                row(group.rows[i],group.task)
                                // 위의 줄은 전체가 버튼이므로 설명은 그 아래에 따로 놓는다.
                                help(group.task,group.rows[i].question).padding(.horizontal,12).padding(.bottom,12).id(group.rows[i].question)
                            }
                        }.panel()
                    }
                }
            }.padding(.top,4)
        } label: { Text("결정할 사항 \(groups.reduce(0) { $0 + $1.rows.count })개") + Text(left > 0 ? " · 답하지 않음 \(left)개" : "").foregroundColor(amber) }
    }
    private func row(_ item:StoryDecision,_ task:Int) -> some View {
        let state = item.answer != nil ? "선택한 답" : item.held ? "보류" : "답하지 않음"
        return Button { open(task) } label: {
            HStack(alignment:.top,spacing:16) {
                Text(verbatim:item.question).lineSpacing(3).frame(maxWidth:.infinity,alignment:.leading)
                VStack(alignment:.leading,spacing:4) {
                    if let answer = item.answer { Text(state).font(.caption).foregroundStyle(.secondary); Text(verbatim:answer).bold().lineSpacing(3) }
                    else { pill(state,item.held ? .gray : amber) }
                    ForEach(item.others,id:\.self) { Text(verbatim:$0).font(.callout).foregroundStyle(item.answer == nil ? Color.secondary : amber).lineSpacing(2) }
                }.frame(width:240,alignment:.leading)
                Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(.tertiary).padding(.top,4)
            }.multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true).padding(12).contentShape(Rectangle())
        }.buttonStyle(.plain).help("‘\(items[task].title)’의 결정할 사항 보기")
            .accessibilityLabel("\(items[task].title), \(item.question)").accessibilityValue(([state,item.answer].compactMap { $0 } + item.others).joined(separator:", "))
    }
}

/// 승인할 수 있는 태스크를 한꺼번에 승인하는 창. 열려 있는 동안 설계가 바뀌거나 작업이 시작될 수 있으므로 목록은 그릴 때마다 다시 받고, 켤 때 본 내용과 달라진 태스크는 꺼진다.
struct ApprovalList: View {
    let ready:[Approval], blocked:[(task:Int,title:String,reason:String,asks:Bool)], locked:Bool
    let close:() -> Void, open:(UUID) -> Void, decide:(Int,Bool) -> Void, approve:([Approval]) -> Void
    @State private var seen:[UUID:Approval]   // 켜 둔 태스크와, 켤 때 본 내용
    init(ready:[Approval],blocked:[(task:Int,title:String,reason:String,asks:Bool)],locked:Bool,close:@escaping () -> Void,open:@escaping (UUID) -> Void,decide:@escaping (Int,Bool) -> Void,approve:@escaping ([Approval]) -> Void) {
        self.ready = ready; self.blocked = blocked; self.locked = locked; self.close = close; self.open = open; self.decide = decide; self.approve = approve
        _seen = State(initialValue:Dictionary(uniqueKeysWithValues:ready.filter { $0.warning == nil }.map { ($0.id,$0) }))   // 확인할 것이 있는 태스크는 꺼 둔다.
    }
    var body: some View {
        let chosen = ready.filter { seen[$0.id] == $0 }
        VStack(alignment:.leading,spacing:14) {
            Text("준비된 것 승인").font(.title2.bold())
            Text("켜 둔 태스크만 승인합니다. 승인하면 다음 단계를 시작합니다.").foregroundStyle(.secondary)
            ScrollView { rows }.frame(height:460)
            HStack { Spacer(); Button("닫기",action:close).keyboardShortcut(.cancelAction); Button("\(chosen.count)개 승인") { approve(chosen) }.buttonStyle(OrchButton(.primary)).disabled(locked || chosen.isEmpty) }
        }.padding(24).frame(width:680)
    }
    var rows: some View {
        VStack(alignment:.leading,spacing:12) {
            if ready.isEmpty { Text("지금은 승인할 태스크가 없습니다.") }
            ForEach(ready) { item in
                let changed = seen[item.id].map { $0 != item } ?? false
                VStack(alignment:.leading,spacing:9) {
                    Toggle(isOn:Binding(get:{ seen[item.id] == item },set:{ seen[item.id] = $0 ? item : nil })) {
                        HStack(spacing:8) { Text(item.title).font(.headline).lineLimit(1).truncationMode(.middle); pill(stages[item.step],purple).fixedSize(); Text("다음 단계: \(stages[item.step+1])").font(.callout).foregroundStyle(.secondary).fixedSize() }
                    }.toggleStyle(OrchToggle())
                    ForEach(item.lines.indices,id:\.self) { Text(codeText(item.lines[$0])).font(.callout).lineSpacing(3).fixedSize(horizontal:false,vertical:true) }
                    if let notice = changed ? "창을 연 뒤에 내용이 바뀌어 껐습니다. 확인한 뒤 다시 켜 주세요." : item.warning { Label(notice,systemImage:"exclamationmark.circle").font(.callout).foregroundStyle(amber).fixedSize(horizontal:false,vertical:true) }
                    Button("자세히 보기  ›") { open(item.id) }.buttonStyle(.plain).font(.callout.bold()).foregroundStyle(purple).accessibilityLabel("\(item.title) 자세히 보기")
                }.padding(14).frame(maxWidth:.infinity,alignment:.leading).panel()
            }
            if !blocked.isEmpty {
                VStack(alignment:.leading,spacing:10) {
                    Text("아직 승인할 수 없는 태스크 \(blocked.count)개").bold()
                    ForEach(blocked,id:\.task) { item in
                        HStack(spacing:10) {
                            Text(item.title).lineLimit(1).truncationMode(.middle); Text(item.reason).foregroundStyle(amber).lineLimit(2); Spacer(minLength:0)
                            Button(item.asks ? "결정하기" : "확인하기") { decide(item.task,item.asks) }.buttonStyle(OrchButton(small:true)).fixedSize()
                        }.font(.callout)
                    }
                }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(mist,in:RoundedRectangle(cornerRadius:12))
            }
        }
    }
}

/// 저장소의 태스크를 직접 추가하는 창. 열려 있는 동안 나누기가 끝나서 태스크가 생길 수 있으므로 고를 수 있는 저장소와 태스크는 그릴 때마다 다시 받는다.
struct AddTask: View {
    let folders:[String], all:[String], locked:Bool   // folders는 태스크를 추가할 수 있는 저장소, all은 연결된 모든 저장소
    let peers:(String?) -> [Feature], close:() -> Void, add:(String,String,[UUID]) -> Bool
    @State var chosen = ""
    @State var note = ""
    @State var needs = Set<UUID>()
    @State var failed = false
    /// 태스크를 추가할 저장소. 분석을 바로 시작하므로 하나뿐일 때만 대신 고른다. 고른 저장소에 그사이 태스크가 생겼으면 다른 저장소로 바꾸지 않고 다시 고르게 한다.
    static func picked(_ chosen:String,in folders:[String]) -> String? { folders.contains(chosen) ? chosen : chosen.isEmpty && folders.count == 1 ? folders[0] : nil }
    var body: some View {
        let folder = Self.picked(chosen,in:folders), peers = peers(folder)
        VStack(alignment:.leading,spacing:14) {
            Text("태스크 추가").font(.title2.bold())
            Text("고른 저장소를 맡을 태스크를 추가하고 바로 요구사항을 분석합니다.").foregroundStyle(.secondary)
            Text("저장소").font(.headline)
            OrchSelect("저장소를 선택해 주세요.",selection:Binding(get:{ folder ?? "" },set:{ chosen = $0; failed = false }),options:folders.map { ($0,folderTitle($0,in:all) + "  ·  " + ($0 as NSString).abbreviatingWithTildeInPath) }).help(folder ?? "")
            Text("맡길 내용 (선택)").font(.headline)
            OrchInput(hint:"이 저장소에서 할 일을 적어 주세요. 적지 않으면 에이전트가 원문에서 고릅니다.",text:$note,axis:.vertical,lineLimit:3...8)
            if !peers.isEmpty {
                VStack(alignment:.leading,spacing:4) {
                    Text("API를 받을 태스크 (선택)").font(.headline)
                    Text("고른 태스크의 API 설계가 승인되면 그 명세를 받아 설계를 시작합니다.").font(.callout).foregroundStyle(.secondary)
                }
                VStack(spacing:10) {
                    ForEach(peers,id:\.workID) { peer in
                        Toggle(isOn:Binding(get:{ peer.workID.map(needs.contains) == true },set:{ on in if let id = peer.workID { if on { needs.insert(id) } else { needs.remove(id) } } })) {
                            Text(peer.title).lineLimit(1).truncationMode(.middle).help(peer.sourceFolder ?? "")
                        }.toggleStyle(OrchToggle())
                    }
                }.padding(12).panel()
            }
            if failed { Text("태스크를 추가하지 못했습니다. 이 저장소에 이미 태스크가 있거나 프로젝트에서 저장소의 연결이 해제되었는지 확인해 주세요.").foregroundStyle(.red).lineSpacing(3).fixedSize(horizontal:false,vertical:true) }
            HStack {
                Spacer(); Button("취소",action:close).keyboardShortcut(.cancelAction)
                Button("추가 후 분석") { if let folder { failed = !add(folder,note,peers.compactMap(\.workID).filter(needs.contains)) } }.buttonStyle(OrchButton(.primary)).disabled(locked || folder == nil)
            }
        }.padding(24).frame(width:590)
    }
}
