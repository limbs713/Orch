import SwiftUI

/// "실행 중" 목록의 묶음 하나. cards는 실행 중인 작업의 번호(jobs나 testing의 키)이고 waits는 순서를 기다리는 작업의 번호이다. 태스크를 나누는 작업의 번호는 스토리의 id이다.
struct AgentGroup: Equatable, Identifiable { let id:UUID, title:String, project:String, cards:[UUID]; var waits = [UUID]() }
/// 실행하거나 순서를 기다리는(waiting) 작업을 스토리별로 묶는다. 보고 있는 스토리(story는 보던 스토리 화면, 없으면 viewing 태스크의 스토리)가 먼저이고 나머지는 사이드바의 순서이다. 묶음 안에서는 태스크를 나누는 작업이 먼저이고 나머지는 스토리 화면의 순서이다.
func agentGroups(_ items:[Feature],_ stories:[Story],busy:Set<UUID>,waiting:[UUID],viewing:Int,story:UUID? = nil) -> [AgentGroup] {
    let lines = storyLines(items,stories)
    func first(_ line:StoryLine) -> Bool { story.map { line.split && line.id == $0 } ?? line.items.contains(viewing) }
    return (lines.filter(first) + lines.filter { !first($0) }).compactMap { line in
        let all = ((line.split ? [line.id] : []) + line.items.flatMap { items[$0].workIDs }).compactMap { $0 }.filter(busy.contains)
        guard let id = line.id, !all.isEmpty else { return nil }
        let f = line.items.first.map { items[$0] }, own = line.split ? stories[id]?.title : f?.part?.storyTitle
        return AgentGroup(id:id,title:own ?? f?.title ?? "",project:line.project,cards:all.filter { !waiting.contains($0) },waits:all.filter(waiting.contains))
    }
}
/// 분석하거나 순서를 기다리는(waiting) 저장소를 연결한 프로젝트별로 묶는다. 여러 프로젝트에 연결한 저장소는 그 프로젝트의 이름을 함께 적은 묶음 하나에만 넣는다. 분석이 하나씩 끝나도 묶음의 순서가 바뀌지 않도록 저장된 프로젝트의 순서로 놓고, 연결한 프로젝트가 없는 저장소는 맨 뒤에 놓는다.
func analysisGroups(_ running:[String],waiting:[String],in saved:[(name:String,paths:[String])]) -> [(projects:[String],paths:[String],waits:[String])] {
    func order(_ key:[Int]) -> [Int] { key.isEmpty ? [saved.count] : key }
    return Dictionary(grouping:running + waiting) { path in saved.indices.filter { saved[$0].paths.contains(path) } }
        .sorted { order($0.key).lexicographicallyPrecedes(order($1.key)) }
        .map { key,paths in (projects:key.map { saved[$0].name },paths:paths.filter { running.contains($0) },waits:paths.filter { waiting.contains($0) }) }
}
/// 동시에 실행하는 수를 함께 세는 종류마다 실행 중인 작업의 수와 한도. jobs는 작업별 단계이고 순서를 기다리는 작업은 세지 않는다. 이어받은 작업도 세므로 한도를 넘을 수 있다.
func agentLoads(_ jobs:[UUID:Int],waiting:[UUID]) -> [(name:String,count:Int,limit:Int)] {
    let running = jobs.filter { !waiting.contains($0.key) }.values
    return [("분석·설계",running.count { $0 < 3 },agentLimit(0)),("구현·테스트",running.count { $0 >= 3 },agentLimit(3))]
}

extension Workspace {
    var activityView: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack { Text("실행 기록과 사용량").font(.title2.bold()); Spacer(); Button("닫기") { modal = "" }.buttonStyle(OrchButton()) }
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    usageView(f.agentUsage ?? [])
                    ForEach((f.executionLogs ?? [:]).keys.sorted(),id:\.self) { stage in
                        DisclosureGroup(stages[stage]) { Text(f.executionLogs?[stage] ?? "").font(.body).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.disclosureGroupStyle(OrchDisclosure())
                    }
                    historyList
                }
            }
        }.padding(24).frame(width:790,height:540)
    }
    @ViewBuilder func usageView(_ usage:[AgentUsage],work:String? = nil) -> some View {
        if !usage.isEmpty {
            let costs = usage.compactMap(\.cost)
            DisclosureGroup("누적 \(usage.reduce(0) { $0 + $1.input + $1.output })토큰 · " + (costs.isEmpty ? "비용 정보 없음" : String(format:"비용 보고 %d/%d건 · $%.4f",costs.count,usage.count,costs.reduce(0,+)))) {
                let groups = Dictionary(grouping:usage,by:\.agent)
                ForEach(groups.keys.sorted(),id:\.self) { agent in
                    let rows = groups[agent] ?? []
                    HStack { Text(agent).bold(); Spacer(); Text("\(rows.count)회 · \(rows.reduce(0) { $0 + $1.input + $1.output })토큰") }
                }
                Divider()
                ForEach(usage.reversed()) { entry in
                    HStack { Text(entry.kind ?? work ?? stages[entry.stage]); Text(entry.agent); Spacer(); Text("입력 \(entry.input) · 출력 \(entry.output)"); Text(entry.cost.map { String(format:"$%.4f",$0) } ?? "비용 미제공") }.font(.callout)
                }
            }.disclosureGroupStyle(OrchDisclosure())
        }
    }
    @ViewBuilder var analysisControls: some View {
        if let job = jobs[f.workID] {
            if commandRequests(f.workID).isEmpty {
                ProgressView().progressViewStyle(OrchSpinner()); Text((queued(f.workID) ? "순서 대기 · " : "") + job.agent.summary).lineLimit(1); Spacer()
                Button("Agent 현황") { session = f.workID; showAgents = true }.buttonStyle(OrchButton())
            } else { askingNotice }
            Button("중단") { tasks[f.workID]?.cancel() }.buttonStyle(OrchButton(.danger))
        } else {
            if (1...3).contains(f.step) { backButton }
            let notice = f.step < 3 && f.analysisError == nil ? f.sourceNotice : nil
            failureText(f.analysisError ?? notice ?? "\(stages[f.step]) 작업을 시작해 주세요.")
            Spacer()
            if f.step == 0 { Button("직접 작성") { show("요구사항 작성") }.buttonStyle(OrchButton()) }
            if f.failed && f.step >= 4 { Button("원인 분류") { cause = 0; show("실패 원인") }.buttonStyle(OrchButton()) }
            if f.step >= 3 || notice != nil { Button("프로젝트 설정") { settingsProject = f.project; show("프로젝트 설정") }.buttonStyle(OrchButton()) }
            if Analyst.current(f.step) == nil { Button("에이전트 설정") { show("설정") }.buttonStyle(OrchButton(.primary)) }
            else { Button(f.step == 0 ? "분석 시작" : "실행") { change { $0.repairCount = 0 }; items[index].absorbRequest(); startAnalysis(index) }.buttonStyle(OrchButton(.primary)) }
        }
    }
    /// 실패 안내. 고친 파일을 되돌린 결과는 다음 줄에 자르지 않고 보여 주고, 원인은 길면 줄이고 도움말에 전체를 넣는다.
    func failureText(_ message:String) -> some View {
        let (cause,undone) = AnalysisJob.failure(message)
        return VStack(alignment:.leading,spacing:3) {
            Text(cause).lineLimit(undone == nil ? 4 : 3).truncationMode(.middle)
            if let undone { Text(undone).fixedSize(horizontal:false,vertical:true) }
        }.help(message)
    }
    /// 명령이 답을 기다린다는 안내와 승인 카드로 이동하는 버튼. 태스크를 보고 있으면 알림이 나오지 않으므로 어느 단계를 보고 있어도 표시한다.
    var askingNotice: some View {
        HStack {
            Label("명령 실행 승인이 필요합니다.",systemImage:"exclamationmark.circle").foregroundStyle(amber); Spacer()
            Button("명령 보기") { session = f.workID; showAgents = true }.buttonStyle(OrchButton(.primary)).help("실행하려는 명령을 확인하고 답합니다.")
        }
    }
    @ViewBuilder var agentBoard: some View {
        if let s = session, let job = jobs[s] { sessionView(s,job) } else if let s = session, let run = helps[s] { helpSession(run) } else { QueueWatch { board(.shared) } }
    }
    /// 저장소 분석이 바뀌면 다시 그리는 화면. 보고 있던 분석이 끝나거나 중단되면 목록으로 돌아간다.
    @ViewBuilder func board(_ queue:AnalysisQueue) -> some View {
        if let (path,job) = openedAnalysis(queue) { analysisView(queue,path,job) } else { agentList(queue) }
    }
    /// 진행 과정을 보고 있는 저장소 분석
    func openedAnalysis(_ queue:AnalysisQueue) -> (path:String,job:AnalysisJob)? { queue.jobs.first { $0.value.id == session }.map { ($0.key,$0.value) } }
    /// 동시에 실행하는 수를 넘어 순서를 기다리는 작업이나 테스트인지
    func queued(_ id:UUID?) -> Bool { id.map { waiting.contains($0) || testing[$0] == false } == true }
    /// 에이전트의 작업, 질문 설명, 테스트를 합친 작업별 단계와 순서를 기다리는 작업. 설명은 분석과 설계의 동시 실행 수에 넣는다.
    var works: (stages:[UUID:Int],waiting:[UUID]) { allWorks(jobs.mapValues(\.stage).merging(helps.mapValues { _ in 0 }) { stage,_ in stage },testing,waiting:waiting) }
    /// 순서를 기다리는 작업을 뺀, 실행 중인 작업의 수. 테스트도 센다.
    var runningJobs: Int { let all = works; return Set(all.stages.keys).subtracting(all.waiting).count }
    /// 실행 중인 작업과 순서를 기다리는 작업의 수. 단계별 작업, 테스트, 태스크 나누기, 질문 설명, 저장소 분석을 모두 센다.
    func agentCounts(_ queue:AnalysisQueue) -> (running:Int,waiting:Int) { (runningJobs + queue.running.count,works.waiting.count + queue.waiting.count) }
    /// 저장된 프로젝트의 이름과 저장소의 경로. 카드마다 모든 프로젝트의 설정을 읽지 않도록 화면을 그릴 때 한 번만 읽는다.
    var savedProjects: [(name:String,paths:[String])] { ProjectConfig.names.map { ($0,ProjectConfig.load($0).folders.map(\.path)) } }
    /// 분석하는 저장소의 이름과 그 저장소를 연결한 프로젝트. 이름은 함께 분석하는 저장소와 연결한 프로젝트의 저장소에서 구분한다. 저장하지 않은 프로젝트의 저장소이면 프로젝트가 없다.
    func repositoryInfo(_ queue:AnalysisQueue,_ path:String,in saved:[(name:String,paths:[String])]) -> (name:String,projects:[String]) {
        let linked = saved.filter { $0.paths.contains(path) }
        return (folderTitle(path,in:queue.running + queue.waiting + linked.flatMap(\.paths)),linked.map(\.name))
    }
    /// 작업의 이름, 지금 하는 일, 맡은 요구사항의 번호와 이름. 태스크를 나누는 작업의 id는 스토리의 id이다.
    func agentInfo(_ id:UUID,_ stage:Int) -> (name:String,title:String,work:[(id:String,name:String)]) {
        if let story = stories[id] { return (story.title,jobs[id]?.supplement == nil ? story.work : "빠진 내용 배정",[]) }
        let item = items[id], (title,ids) = item.agentWork(stage)
        if jobs[id]?.designs == true { return (item.agentName,"디자인 근거를 찾고 있습니다",[]) }
        return (item.agentName,title,zip(ids,item.activeRequirements.map(\.name)).map { (id:$0,name:$1) })
    }
    /// 지금 하는 일 한 줄. 에이전트가 끝났거나 아직 응답이 없으면(current가 nil) 앱이 알린 상태의 마지막 줄을 쓴다.
    func agentStatus(_ id:UUID,_ job:AnalysisJob,_ current:String?) -> String {
        let done = FileManager.default.fileExists(atPath:job.file("done").path)
        let lines = (outputs[id] ?? "").components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespaces) }
        return (done ? nil : current) ?? lines.last { !$0.isEmpty } ?? current ?? "응답을 기다리고 있습니다."
    }
    /// 태스크의 이름은 뒤에 있는 저장소의 이름이 잘리지 않도록 가운데를 줄인다.
    private func cut(_ id:UUID?) -> Text.TruncationMode { items.place(id).map { items[$0].part != nil } == true ? .middle : .tail }
    func elapsedTime(_ job:AnalysisJob,prefix:String = "") -> some View {
        TimelineView(.periodic(from:.now,by:1)) { context in Text(prefix + AnalysisJob.elapsed(Int(context.date.timeIntervalSince(job.started))) + " 경과").monospacedDigit().lineLimit(1) }
    }
    /// 진행 과정을 보여 주는 화면의 제목 줄. link는 오른쪽 끝의 버튼이다.
    private func sessionHeader<Link:View>(_ name:String,help:String,cut:Text.TruncationMode = .tail,title:String,job:AnalysisJob,queued:Bool = false,stop:@escaping () -> Void,@ViewBuilder link:() -> Link) -> some View {
        HStack {
            Button("‹ 세션 목록") { session = nil }.buttonStyle(OrchButton())
            VStack(alignment:.leading,spacing:2) {
                Text(name).font(.title3.bold()).lineLimit(1).truncationMode(cut).help(help)
                HStack(spacing:8) { Text(title).lineLimit(1).help(title); Text(job.agent.summary).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1) }.font(.callout)
            }
            Spacer()
            if queued { badge("순서 대기",purple).fixedSize() } else { elapsedTime(job) }
            Button("중단",action:stop).buttonStyle(OrchButton(.danger)).keyboardShortcut(".",modifiers:.command).help((job.stopHelp + " ⌘.으로도 중단할 수 있습니다.").trimmingCharacters(in:.whitespaces))
            link().buttonStyle(OrchButton())
        }.padding(.horizontal,26).frame(height:54)
    }
    private func sessionFeed(_ id:UUID,_ job:AnalysisJob,work:[(id:String,name:String)] = []) -> some View {
        FeedLoader(job:job,wait:Self.working("진행 과정을 불러오고 있습니다.").frame(maxWidth:.infinity,maxHeight:.infinity)) {
            TimelineView(.periodic(from:.now,by:1)) { _ in
                let events = job.events()
                EventFeed(events:events,work:work,records:events.contains { $0.call != nil } ? Command.records(in:job.directory) : [],status:agentStatus(id,job,events.isEmpty ? nil : "다음 작업을 준비하고 있습니다."))
            }
        }.id(job.id)
    }
    /// 저장소 분석의 진행 과정. 파일을 고치지 않고 명령도 실행하지 않는 작업이므로 승인 카드와 추가 지시 입력란이 없다.
    private func analysisView(_ queue:AnalysisQueue,_ path:String,_ job:AnalysisJob) -> some View {
        let (name,projects) = repositoryInfo(queue,path,in:savedProjects)
        return VStack(spacing:0) {
            sessionHeader(name,help:path,title:"저장소 분석",job:job,stop:{ queue.stop(path) }) {
                if let project = projects.first { Button("프로젝트 설정") { settingsProject = project; show("프로젝트 설정") } }
            }
            Divider()
            sessionFeed(job.id,job)
        }.background(Color.white)
    }
    /// 질문 설명의 진행 과정. 파일을 고치지 않고 명령도 실행하지 않는다.
    private func helpSession(_ run:HelpRun) -> some View {
        VStack(spacing:0) {
            sessionHeader(items.first { $0.workID == run.work }?.agentName ?? "삭제된 태스크",help:run.question,title:"질문 설명 · " + run.question,job:run.job,queued:queued(run.job.id),stop:{ run.task?.cancel() }) {
                Button("질문 보기") { if let i = items.firstIndex(where:{ $0.workID == run.work }) { showDecisions(i) } }
            }
            Divider()
            sessionFeed(run.job.id,run.job)
        }.background(Color.white)
    }
    func sessionView(_ id:UUID,_ job:AnalysisJob) -> some View {
        let (name,title,work) = agentInfo(id,job.stage), split = stories[id] != nil
        return VStack(spacing:0) {
            sessionHeader(name,help:name,cut:cut(id),title:title,job:job,queued:queued(id),stop:{ tasks[id]?.cancel() }) {
                if split { Button("스토리 보기") { focus(index,story:id) } }
                else { Button("단계 보기") { if let i = items.place(id) { focus(i,group:id); selected = job.designs == true ? 0 : items[id].lastStage ?? items[id].step } } }
            }
            Divider()
            sessionFeed(id,job,work:work)
            if let item = items.place(id).map({ items[$0] }), !commandRequests(id).isEmpty {
                Divider()
                ApprovalCard(requests:commandRequests(id),unit:item.unit,root:item.workPath,repository:folderTitle(item.config.path,in:ProjectConfig.load(item.project).folders.map(\.path)),queue:Command.queue(queuedBuilds,asking:jobs.values.count { requests[$0.id]?.isEmpty == false })) { answer($0,to:$1) }.id(job.id).padding(16).layoutPriority(1)
            }
            if !split && job.designs != true {   // 디자인 근거를 찾는 작업은 다시 시작하지 않으므로 추가 지시를 받지 않는다.
                Divider()
                ExtraInstruction { text in instructions[id] = text; tasks[id]?.cancel() }.disabled(instructions[id] != nil).padding(16)
            }
        }.background(Color.white)
    }
    /// 끝나지 않은 일을 알리는 한 줄.
    static func working(_ text:String) -> some View { ProgressView(text).progressViewStyle(OrchSpinner()).font(.callout).foregroundStyle(.secondary).padding(.horizontal,16) }
    @ViewBuilder static func eventCard(_ e:AnalysisJob.Event,work:[(id:String,name:String)],mark:String?,open:Binding<Bool>) -> some View {
        let text = e.text.trimmingCharacters(in:.whitespacesAndNewlines)
        if e.kind == "진행 설명" {
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Image(systemName:"text.bubble").foregroundStyle(green)
                Text(codeText(text)).foregroundStyle(ink).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }.padding(16).panel()
        } else if e.kind == "생각" {
            let title = "추론 과정" + (e.tokens > 0 ? " · 약 \(e.tokens)토큰" : "")
            if e.live { working(text) }
            else if text == AnalysisJob.unsummarized { Text(title).font(.callout).foregroundStyle(.secondary).padding(.horizontal,16) }
            else {
                DisclosureGroup(title,isExpanded:open) {
                    VStack(alignment:.leading,spacing:6) {
                        Text("추론 요약은 영어로 제공됩니다.").font(.caption)
                        Text(text).textSelection(.enabled)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.disclosureGroupStyle(OrchDisclosure()).font(.callout).foregroundStyle(.secondary).padding(.horizontal,16)
            }
        } else if e.kind == "응답" && e.live { ProgressView(AnalysisJob.writing(e.text,work:work)).progressViewStyle(OrchSpinner()).frame(maxWidth:.infinity,alignment:.leading).padding(16).panel() }
        else if let command = e.command { commandCard(e,command,mark,open:open) }
        else { toolCard(e,open:open) }
    }
    /// 셸 명령 하나. 명령은 줄이지 않고 출력은 접어 둔다. 실행하지 않은 명령은 이유를 바로 보여 준다. 답을 기다리는 명령은 아직 실행하지 않았으므로 진행 표시를 하지 않는다.
    private static func commandCard(_ e:AnalysisJob.Event,_ command:String,_ mark:String?,open:Binding<Bool>) -> some View {
        let state = [" · 실패"," · 실행하지 않음"].first(where:e.title.hasSuffix) ?? "", asking = mark == "승인 대기"
        let color = asking ? amber : ["거부함","차단함"].contains(mark) ? .red : mark == "묻지 않고 실행" ? .gray : green
        return VStack(alignment:.leading,spacing:8) {
            HStack(spacing:8) {
                Label { Text("명령" + state) } icon: { if e.live && !asking { ProgressView().progressViewStyle(OrchSpinner()) } else { Image(systemName:"terminal") } }.font(.callout.bold()).foregroundStyle(state == " · 실패" ? .red : amber)
                Spacer(minLength:0); if let mark { pill(mark,color) }
            }
            Text(verbatim:Command.visible(command)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            if state == " · 실행하지 않음" { if !e.text.isEmpty { Text(verbatim:e.text).font(.callout).foregroundStyle(.secondary) } }
            else if !e.text.isEmpty {
                DisclosureGroup("출력",isExpanded:open) { Text(verbatim:e.text.trimmingCharacters(in:.newlines)).foregroundStyle(ink).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                    .disclosureGroupStyle(OrchDisclosure()).font(.callout).foregroundStyle(.secondary)
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).panel()
    }
    static func toolCard(_ e:AnalysisJob.Event,open:Binding<Bool>) -> some View {
        let icon = ["응답":"text.bubble","파일 찾기":"magnifyingglass","검색":"magnifyingglass","파일 읽기":"doc.text","수정":"pencil","작성":"doc.badge.plus","할 일":"checklist","명령":"terminal"][e.kind] ?? "wrench"
        let color = e.title.hasSuffix(" · 실패") ? Color.red : e.kind == "응답" ? green : amber
        let kind = e.kind == "응답" ? "결과" : e.kind, title = e.kind == "명령" ? Command.visible(e.title) : e.title
        return VStack(alignment:.leading,spacing:8) {
            Label { Text(title.isEmpty ? kind : kind + " · " + title) } icon: { if e.live { ProgressView().progressViewStyle(OrchSpinner()) } else { Image(systemName:icon) } }.font(.callout.bold()).foregroundStyle(color).lineLimit(2).help(title)
            if e.kind == "응답" { responseBody(e.text,open:open) }
            else if e.kind == "할 일" { ForEach(Array(e.text.components(separatedBy:"\n").enumerated()),id:\.offset) { Text($1).font(.callout).foregroundStyle($1.hasPrefix("완료") ? .secondary : ink).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) } }
            else if e.kind == "수정" && !e.detail.isEmpty {
                Text(e.text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(8).background(Color.red.opacity(0.08),in:RoundedRectangle(cornerRadius:6))
                Text(e.detail).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(8).background(green.opacity(0.1),in:RoundedRectangle(cornerRadius:6))
            } else if !e.text.isEmpty {
                Text(e.text.trimmingCharacters(in:.newlines)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }
        }.padding(16).panel()
    }
    private static let resultNames = ["summary":"요약","requirements":"기능 요구사항","nonfunctional":"비기능 요구사항","decisions":"결정할 사항","technicalConstraints":"기술 제약","outOfScope":"범위 밖 항목","added":"추가할 요구사항","modified":"수정할 요구사항","resolved":"결정된 사항","architecture":"구성","contracts":"API","objects":"공통 객체","common":"공통 규칙","details":"상세 설계","files":"파일","designDefect":"설계 결함","implementationDefect":"구현 결함","tasks":"태스크","skipped":"변경이 필요 없는 저장소","excluded":"코드와 관계없는 원문","build":"빌드 명령","unit":"단위 테스트 명령","baseURL":"테스트 서버 주소","document":"저장소 설명"]
    /// JSON 응답은 원문 대신 최상위 키별 요약을 보여 준다.
    @ViewBuilder static func responseBody(_ text:String,open:Binding<Bool>) -> some View {
        if let object = AnalysisJob.object(AnalysisJob.answer(text)) {
            VStack(alignment:.leading,spacing:4) {
                ForEach(object.keys.sorted(),id:\.self) { key in
                    let value = object[key], name = resultNames[key] ?? key
                    Text(value is [Any] ? "\(name) \((value as? [Any])?.count ?? 0)건" : value is [String:Any] ? "\(name) \((value as? [String:Any])?.count ?? 0)개 항목" : "\(name): " + String(String(describing:value ?? "").prefix(120)))
                }
                DisclosureGroup("원문 보기",isExpanded:open) { Text(text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.disclosureGroupStyle(OrchDisclosure())
            }
        } else { Text(text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
    }
    func agentList(_ queue:AnalysisQueue) -> some View {
        let recent = items.indices.filter { items[$0].analysisDate != nil && jobs[items[$0].workID] == nil }.sorted { (items[$0].analysisDate ?? .distantPast) > (items[$1].analysisDate ?? .distantPast) }
        return VStack(spacing:0) {
            HStack {
                Text("Agent").font(.title2.bold()); Spacer()
                Button { show("설정") } label: { Label("에이전트 설정",systemImage:"gearshape") }
            }.padding(.horizontal,26).frame(height:54)
            Divider()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    if !paneError.isEmpty { Text(paneError).foregroundStyle(.red) }
                    runningList(queue)
                    Text("스토리별 최근 작업").font(.title3.bold()).padding(.top,12)
                    if recent.isEmpty { Text("아직 작업 기록이 없습니다.") }
                    ForEach(recent,id:\.self) { i in recentCard(i) }
                }.padding(26)
            }
        }.background(Color.white)
    }
    /// 실행 중인 수와 동시 실행 수, 확인이 필요한 것, 스토리별과 저장소 분석의 프로젝트별 줄 목록
    @ViewBuilder func runningList(_ queue:AnalysisQueue) -> some View {
        let counts = agentCounts(queue), saved = queue.running.isEmpty && queue.waiting.isEmpty ? [] : savedProjects
        let all = works, groups = agentGroups(items,stories,busy:Set(all.stages.keys),waiting:all.waiting,viewing:index,story:viewedStory), asking = askingRows
        HStack(spacing:8) {
            Text("실행 중 \(counts.running)").font(.title3.bold()).monospacedDigit().help("저장소 분석과 테스트를 포함한 수입니다. 저장소 분석은 오른쪽의 동시 실행 수에 들어가지 않습니다.")
            if counts.waiting > 0 { badge("대기 \(counts.waiting)",purple) }
            if !asking.isEmpty { badge("확인 필요 \(asking.count)",amber) }
            Spacer(minLength:0)
            ForEach(agentLoads(all.stages,waiting:all.waiting),id:\.name) { load in
                HStack(spacing:7) {
                    Text(load.name).foregroundStyle(.secondary)
                    HStack(spacing:3) { ForEach(0..<load.limit,id:\.self) { RoundedRectangle(cornerRadius:2).fill($0 < load.count ? liveBlue : ink.opacity(0.12)).frame(width:12,height:8) } }
                    Text("\(load.count)/\(load.limit)").bold().monospacedDigit()
                }.font(.callout).padding(.leading,8).accessibilityElement(children:.ignore).accessibilityLabel("\(load.name) 최대 \(load.limit)개 중 \(load.count)개 실행 중")
            }
        }.lineLimit(1).fixedSize(horizontal:false,vertical:true)
        if !asking.isEmpty { askingList(asking) }
        if counts == (0,0) {
            Label("실행 중인 에이전트가 없습니다.",systemImage:"terminal").frame(maxWidth:.infinity).padding(30).background(mist,in:RoundedRectangle(cornerRadius:12))
        } else { Text("줄을 누르면 진행 과정을 볼 수 있습니다." + (testing.isEmpty ? "" : " 테스트는 해당 단계의 화면이 열립니다.")).font(.callout).foregroundStyle(.secondary) }
        ForEach(groups) { group in agentGroup(group.id,group.title,project:group.project,cards:group.cards,waits:group.waits) { sessionRow($0) } }
        ForEach(analysisGroups(queue.running,waiting:queue.waiting,in:saved),id:\.projects) { group in
            agentGroup(group.projects,group.projects.isEmpty ? "저장소 분석" : group.projects.joined(separator:", "),cards:group.paths,waits:group.waits) { analysisRow(queue,$0,saved) }
        }
        if !helps.isEmpty {
            let ids = helps.keys.sorted { $0.uuidString < $1.uuidString }
            agentGroup("질문 설명","질문 설명",cards:ids.filter { !queued($0) },waits:ids.filter { queued($0) }) { id in
                if let run = helps[id] {
                    let name = items.contains { $0.workID == run.work } ? cardName(run.work,0) : "삭제된 태스크"
                    AgentRow(name:name,help:run.question,kind:"질문 설명",job:run.job,queued:queued(id),stop:{ run.task?.cancel() },open:{ session = id }) { statusLine(id,run.job) }
                }
            }
        }
    }
    /// 사용자의 답이나 승인, 버튼을 기다리는 것. 알림을 끈 종류도 넣는다.
    var askingRows: [(notice:Notice,since:Date?,more:Int)] {
        let list = noticeStories, saved = items.compactMap(\.waits) + stories.compactMap(\.waits)
        let asked = items.flatMap(\.workIDs).flatMap { id in commandRequests(id).map { ["\(id).command.\($0.id)":$0.record.asked] } }   // 태스크와 그 기능의 작업
        return noticeRows(list,since:(saved + asked).reduce(into:[:]) { $0.merge($1) { first,_ in first } })
    }
    /// 할 일이 있는 스토리의 이름
    func askingTitle(_ id:UUID) -> String { stories[id]?.title ?? items[id].part?.storyTitle ?? items[id].title }
    /// 명령은 답하는 카드가 있는 진행 과정을, 나머지는 할 일이 있는 단계를 연다.
    func openAsking(_ notice:Notice) { if notice.kind == .command { session = notice.story } else { openTodo(notice.story,stage:notice.stage,kind:notice.kind) } }
    private func askingList(_ asking:[(notice:Notice,since:Date?,more:Int)]) -> some View {
        let key = AnyHashable("확인이 필요한 것"), open = openWaits.contains(key), limit = 5
        return VStack(alignment:.leading,spacing:12) {
            Text("확인이 필요한 것").font(.callout.bold()).foregroundStyle(amber)
            ForEach(open ? asking : Array(asking.prefix(limit)),id:\.notice.id) { askingRow($0.notice,since:$0.since,more:$0.more) }
            if asking.count > limit {
                Button(open ? "접기" : "\(asking.count - limit)개 더 보기") { if open { openWaits.remove(key) } else { openWaits.insert(key) } }.buttonStyle(OrchButton(small:true)).accessibilityLabel(open ? "확인이 필요한 것 접기" : "확인이 필요한 것 \(asking.count - limit)개 더 보기")
            }
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(amber.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
    }
    private func askingRow(_ notice:Notice,since:Date?,more:Int) -> some View {
        let id = notice.story, name = cardName(id,notice.stage), command = notice.kind == .command, action = command ? "명령 보기" : "확인하기"
        return HStack(spacing:12) {
            Image(systemName:"exclamationmark.circle.fill").foregroundStyle(amber)
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:8) {
                    Text(name).font(.headline).truncationMode(.middle).help(name).layoutPriority(1)
                    Text("\(askingTitle(id)) · \(stages[notice.stage])").font(.callout).foregroundStyle(.secondary).truncationMode(.middle)
                }
                HStack(spacing:8) {
                    if command {
                        // 여러 줄인 명령도 한 줄로 이어서 보여 준다. 전체는 "명령 보기"에서 확인하고 답한다.
                        Text(verbatim:"명령을 실행해도 되는지 답해 주세요: " + Command.visible(commandRequests(id).first { $0.id == notice.request }?.record.command ?? "").split(whereSeparator:\.isNewline).map { $0.trimmingCharacters(in:.whitespaces) }.joined(separator:" "))
                        if more > 0 { Text("외 \(more)개").foregroundStyle(.secondary).fixedSize() }
                    } else {
                        Text(verbatim:notice.title).layoutPriority(1)
                        Text(verbatim:notice.body).foregroundStyle(.secondary).help(notice.body)
                    }
                }
            }.lineLimit(1)
            Spacer(minLength:0)
            if let since { TimelineView(.periodic(from:.now,by:1)) { Text(waitText(since:since,now:$0.date)).monospacedDigit() }.font(.callout).foregroundStyle(.secondary).fixedSize() }
            else if !command { Text("앱을 켜기 전부터 기다림").font(.callout).foregroundStyle(.secondary).fixedSize() }
            Button(action) { openAsking(notice) }.buttonStyle(OrchButton(.primary,small:true)).fixedSize().help(command ? "실행하려는 명령을 확인하고 답합니다." : "할 일이 있는 화면을 엽니다.").accessibilityLabel("\(name) \(action)")
        }.contentShape(Rectangle()).onTapGesture { openAsking(notice) }
    }
    /// 묶음의 제목과 줄 목록. 순서를 기다리는 작업은 제목 옆의 버튼을 눌러 펼칠 때만 보여 준다. key는 펼친 상태를 기억하는 값이다.
    private func agentGroup<ID:Hashable,Row:View>(_ key:AnyHashable,_ title:String,project:String = "",cards:[ID],waits:[ID],@ViewBuilder row:@escaping (ID) -> Row) -> some View {
        let open = openWaits.contains(key), shown = cards + (open ? waits : [])
        return VStack(alignment:.leading,spacing:8) {
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text(title).font(.headline).lineLimit(1).help(title).layoutPriority(1)
                Text(project).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(project)
                Spacer(minLength:0)
                if !waits.isEmpty {
                    Button { if open { openWaits.remove(key) } else { openWaits.insert(key) } } label: {
                        HStack(spacing:6) { Text("대기 \(waits.count)개"); Image(systemName:open ? "chevron.down" : "chevron.right").font(.system(size:10,weight:.semibold)) }
                            .font(.callout.bold()).foregroundStyle(purple).padding(.leading,8).padding(.vertical,3).contentShape(Rectangle())
                    }.buttonStyle(.plain).fixedSize().layoutPriority(2).accessibilityLabel("\(title) 대기 \(waits.count)개").accessibilityValue(open ? "펼침" : "접힘")
                }
            }
            if !shown.isEmpty {
                VStack(spacing:0) { ForEach(shown,id:\.self) { id in if id != shown.first { Divider() }; row(id) } }.clipShape(RoundedRectangle(cornerRadius:12)).panel()
            }
        }.padding(.bottom,4)
    }
    /// 줄의 이름. 스토리의 이름은 묶음의 제목에 있으므로 저장소의 이름을 쓰고, 태스크를 나누는 작업처럼 저장소가 없는 작업은 하는 일에서 첫 " · "의 앞(단계)을 쓴다.
    func cardName(_ id:UUID,_ stage:Int) -> String {
        if stories[id] == nil {
            let item = items[id]
            var name = item.title
            if item.part == nil { let saved = ProjectConfig.load(item.project); name = folderTitle(saved.folder(item.sourceFolder).path,in:saved.folders.map(\.path)) + (item.taskID == nil ? "" : item.title.components(separatedBy:" · ").last.map { " · " + $0 } ?? "") }
            if !name.isEmpty { return name }
        }
        return agentInfo(id,stage).title.components(separatedBy:" · ")[0]
    }
    /// 스토리나 태스크 하나의 줄. 하나에 실행 중인 에이전트나 테스트는 하나뿐이다(jobs와 testing의 키는 workID이고, 태스크를 나누는 작업은 스토리의 id이다).
    @ViewBuilder func sessionRow(_ id:UUID) -> some View {
        if let job = jobs[id] {
            let name = cardName(id,job.stage), asking = !commandRequests(id).isEmpty
            AgentRow(name:name,help:name,stage:stories[id] == nil ? job.stage : nil,job:job,queued:queued(id),asking:asking,stop:{ tasks[id]?.cancel() },open:{ session = id }) {
                if asking { Text("명령 실행 승인을 기다리고 있습니다.").foregroundStyle(amber).help("명령 실행 승인을 기다리고 있습니다.") }
                else { statusLine(id,job,work:agentInfo(id,job.stage).work) }
            }
        } else if let started = testing[id], let item = items.first(where:{ $0.workID == id }) {
            // 에이전트가 아니므로 진행 과정이 없다. 누르면 테스트의 상태와 결과가 있는 태스크 화면을 연다.
            let name = cardName(id,item.step), status = started ? "테스트 명령을 실행하고 있습니다." : "다른 작업이 끝나면 테스트를 실행합니다."
            AgentRow(name:name,help:name,stage:item.step,job:nil,queued:!started,stop:{ tasks[id]?.cancel() },open:{ if let i = items.firstIndex(where:{ $0.workID == id }) { focus(i) } }) { Text(status).help(status) }
        }
    }
    /// 분석하거나 순서를 기다리는 저장소 하나의 줄. 에이전트를 시작하기 전에는 작업이 없어서 열 수 없다.
    private func analysisRow(_ queue:AnalysisQueue,_ path:String,_ saved:[(name:String,paths:[String])]) -> some View {
        let job = queue.jobs[path], waits = queue.state(path) == .waiting
        return AgentRow(name:repositoryInfo(queue,path,in:saved).name,help:path,kind:"저장소 분석",job:job,queued:waits,stop:{ queue.stop(path) },open:job.map { job in { session = job.id } }) {
            if let job { statusLine(job.id,job) }
            else { let text = waits ? "앞선 분석이 끝나면 시작합니다." : "저장소의 사본을 만들고 있습니다."; Text(text).help(text) }
        }
    }
    /// 지금 하는 일 한 줄
    private func statusLine(_ id:UUID,_ job:AnalysisJob,work:[(id:String,name:String)] = []) -> some View {
        FeedLoader(job:job,wait:Text("진행 상황을 불러오고 있습니다.")) {
            TimelineView(.periodic(from:.now,by:1)) { _ in
                let status = agentStatus(id,job,AnalysisJob.now(job.events(),work:work))
                Text(codeText(status)).help(status)
            }
        }.id(job.id)
    }
    func recentCard(_ i:Int) -> some View {
        let item = items[i], last = item.stageUsage
        let tokens = item.runTokens ?? last.map { $0.input + $0.output }
        let began = item.runStarted
        return VStack(alignment:.leading,spacing:14) {
            HStack(spacing:8) {
                Image(systemName:item.analysisError == nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(item.analysisError == nil ? green : amber)
                Text(item.project).foregroundStyle(.secondary).lineLimit(1); Text("›").foregroundStyle(.secondary)
                Text(item.agentName).bold().lineLimit(1).truncationMode(cut(item.workID)).help(item.agentName); Text("›").foregroundStyle(.secondary)
                badge(stages[item.lastStage ?? 0],purple); Spacer(minLength:8)
                badge(item.analysisState ?? "",item.analysisError == nil ? green : amber)
            }
            HStack(alignment:.top,spacing:12) {
                recentValue(began == nil && item.runSeconds == nil ? "종료" : "시작",(began ?? item.analysisDate).map { $0.formatted(date:.numeric,time:.standard) })
                recentValue("소요 시간",item.runSeconds.map { $0 < 60 ? String(format:"%.1f초",$0) : "\(Int($0) / 60)분 \(Int($0) % 60)초" })
                recentValue("토큰",tokens?.formatted())
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).panel().help(item.analysisError ?? "")
    }
    func recentValue(_ label:String,_ value:String?) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "–").font(.callout).monospacedDigit().foregroundStyle(ink).lineLimit(1)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

/// "실행 중" 목록의 줄 하나. stage가 있으면 단계 막대를, 없으면 그 자리에 kind를 보여 준다. 내용이 바뀌어도 높이와 각 칸의 위치는 그대로이다.
/// 줄에 포커스가 있으면 Return으로 열고 ⌘.으로 중단한다. "중단"은 마우스를 올리거나 포커스가 있을 때만 경과 시간의 자리에 보여 준다.
private struct AgentRow<Status:View>: View {
    let name:String, help:String
    var stage:Int?, kind = ""
    let job:AnalysisJob?, queued:Bool
    var asking = false
    let stop:() -> Void, open:(() -> Void)?
    @ViewBuilder let status:() -> Status
    @State private var hover = false
    @FocusState private var focused:Bool
    private var goal:Int { stageGoal(UserDefaults.standard.integer(forKey:stageGoalKey)) }
    private static var steps:[String] { ["요구사항","API","상세","구현","단위","통합","시스템"] }
    var body: some View {
        let color = asking ? amber : queued ? purple : liveBlue
        HStack(spacing:12) {
            Circle().fill(color.opacity(queued ? 0.45 : 1)).frame(width:7,height:7)
            Text(name).font(.system(size:13,weight:.semibold)).truncationMode(.middle).frame(minWidth:110,maxWidth:200,alignment:.leading)
            Group { if let stage { OrchSteps(names:Self.steps,current:stage,color:color) } else { Text(kind).font(.callout).foregroundStyle(.secondary) } }.frame(width:262,alignment:.leading)
            status().font(.callout).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
            ZStack(alignment:.trailing) {   // 보여 줄 것이 없어도 자리를 차지한다.
                if hover || focused {
                    // 포커스를 받으면 줄의 포커스가 사라져 버튼도 없어지므로, 키보드에서는 단축키로만 누른다.
                    Button("중단",action:stop).buttonStyle(OrchButton(.danger,small:true)).keyboardShortcut(focused ? KeyboardShortcut(".") : nil).focusable(false).help(((job?.stopHelp ?? "") + " Tab으로 줄을 선택하면 ⌘.으로도 중단할 수 있습니다.").trimmingCharacters(in:.whitespaces)).accessibilityHidden(true)
                } else if queued { pill("순서 대기",purple) }
                else if let job { TimelineView(.periodic(from:.now,by:1)) { Text(AnalysisJob.elapsed(Int($0.date.timeIntervalSince(job.started)))).monospacedDigit().foregroundStyle(stage != nil && StageClock.shared.late(job,goal:goal,now:$0.date) ? amber : .secondary) }.font(.callout) }
            }.minimumScaleFactor(0.8).frame(width:66,alignment:.trailing)
            Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(purple).opacity(open == nil ? 0 : 1)
        }.lineLimit(1).padding(.horizontal,14).frame(height:44).background(hover || focused ? purple.opacity(0.07) : .clear)
            .overlay { if focused { RoundedRectangle(cornerRadius:9).strokeBorder(purple,lineWidth:1.5).padding(2) } }
            .contentShape(Rectangle()).onHover { hover = $0 }.onTapGesture { open?() }
            .focusable().focused($focused).focusEffectDisabled().onKeyPress(.return) { open?(); return open == nil ? .ignored : .handled }
            .help(([help] + (job.map { [$0.agent.summary] } ?? [])).joined(separator:"\n"))
            .accessibilityElement(children:.combine).accessibilityAddTraits(open == nil ? [] : .isButton)
            .accessibilityAction { open?() }.accessibilityAction(named:"중단",stop)
    }
}

/// 처음 여는 작업의 기록은 메인 스레드 밖에서 해석하고, 그동안 안내(wait)를 보여 준다. 작업이 바뀌면 다시 읽도록 `.id(job.id)`를 붙여서 쓴다.
struct FeedLoader<Wait:View,Content:View>: View {
    let job:AnalysisJob, wait:Wait
    @ViewBuilder let content:() -> Content
    @State private var loaded = false
    var body: some View {
        if loaded || job.isRead { content() }
        else { wait.task { await job.load(); loaded = true } }
    }
}

/// 세션의 항목 목록. 맨 아래(80pt 이내)를 보고 있을 때만 새 항목을 따라 스크롤한다. status는 진행 중인 항목이 없을 때 맨 끝에 보여 줄 문구.
/// 여는 순간의 위치는 `defaultScrollAnchor`가 맞춘다. 이때 직접 옮기면 LazyVStack이 어림한 높이와 어긋난다. 반대로 내용이 화면을 처음 넘을 때처럼 `defaultScrollAnchor`가 새 항목을 놓치는 경우가 있어서, 항목이 바뀐 뒤에는 직접 맨 아래로 옮긴다.
private struct EventFeed: View {
    let events:[AnalysisJob.Event], work:[(id:String,name:String)], records:[Command.Record], status:String
    @State private var opened = Set<Int>()   // 열어 둔 항목의 위치. LazyVStack은 멀리 스크롤한 행의 @State를 버린다.
    @State private var held = false   // 방금 펼치거나 접었는지. 맨 아래에서 펼쳐도 누른 줄이 위로 밀려나지 않게 한다.
    @State private var position = ScrollPosition()
    @State private var bottom = [CGFloat(0),0]  // 맨 아래의 위치와 거기까지 남은 거리
    @State private var near = true              // 맨 아래에서 80pt 이내를 보고 있었는지
    @State private var scrolling = false        // 손으로 스크롤하는 중인지
    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:12) {
                ForEach(events.indices,id:\.self) { n in
                    EventCard(e:events[n],work:work,mark:events[n].mark(records),open:Binding(get:{ opened.contains(n) },set:{ held = true; if $0 { opened.insert(n) } else { opened.remove(n) } })).equatable()
                }
                if !events.contains(where:\.live) { Workspace.working(status) }
            }.padding(26)
        }
        .scrollPosition($position)
        // held일 때 nil을 주면 첫 줄의 .bottom이 다시 적용되므로 .top을 준다.
        .defaultScrollAnchor(.bottom).defaultScrollAnchor(.top,for:.alignment).defaultScrollAnchor(held ? .top : .bottom,for:.sizeChanges)
        .onScrollGeometryChange(for:[CGFloat].self) { let end = $0.contentSize.height - $0.containerSize.height; return [end,end - $0.contentOffset.y] } action: { old,new in
            bottom = new
            // 항목이 바뀐 것보다 먼저 불린다. 항목이 늘어 거리만 멀어졌으면 near를 그대로 두고, 위로 올렸거나 펼쳤을 때만 끈다.
            if new[1] <= 80 { near = true } else if held || new[0] - new[1] < old[0] - old[1] - 0.5 { near = false }
        }
        .onScrollPhaseChange { scrolling = $1 != .idle }
        .onChange(of:events) {
            guard near, !scrolling, !held else { return }
            // 긴 항목이 들어오면 어림한 높이가 한 프레임에 두 번 바뀌는데 한 번만 알려 준다. 다음 프레임부터 남은 거리를 확인해 맞춘다.
            Task { for _ in 0..<8 {
                try? await Task.sleep(for:.milliseconds(20))
                guard near, !scrolling, !held else { return }
                if bottom[1] > 0.5 { position.scrollTo(y:bottom[0]) }
            } }
        }
        .task(id:held) { if held { try? await Task.sleep(for:.milliseconds(300)); held = false } }   // 펼치는 움직임은 0.15초이다.
    }
}

private struct EventCard: View, Equatable {
    let e:AnalysisJob.Event, work:[(id:String,name:String)], mark:String?, open:Binding<Bool>
    // open은 비교하지 않는다. 펼침은 OrchDisclosure가 스스로 다시 그린다.
    nonisolated static func == (a:EventCard,b:EventCard) -> Bool { a.e == b.e && a.mark == b.mark && a.work.elementsEqual(b.work,by:==) }
    var body: some View { Workspace.eventCard(e,work:work,mark:mark,open:open) }
}

/// 에이전트가 실행하려는 명령을 보여 주고 답을 받는 카드. 여러 개가 기다리면 하나씩 보여 준다. 명령은 샌드박스 밖에서 실행되므로 판단할 내용을 모두 버튼보다 위에 둔다.
private struct ApprovalCard: View {
    let requests:[(id:String,record:Command.Record)], unit:String, root:String?, repository:String, queue:String?, answer:(Command.Answer,String) -> Bool
    @ObservedObject private var notifier = Notifier.shared
    @State private var chosen:String?    // 알림으로 고른 요청
    @State private var seen:(id:String,at:ContinuousClock.Instant)?   // 화면에 나온 요청과 그 시각. 지금 요청과 다르면 아직 허용할 수 없다.
    @State private var now = ContinuousClock.now   // 1초가 지나면 버튼을 다시 그리게 하는 값. 누를 때는 그때의 시각으로 다시 확인한다.
    @State private var failed:String?    // 답을 저장하지 못한 요청
    @State private var height = limit    // 명령 전체의 높이
    @State private var room = limit      // 명령을 보여 주는 칸의 높이
    @State private var lines = [CGFloat]()   // 화면에 나온 줄마다 아래쪽 끝의 위치. 긴 줄이 나뉘어 여러 줄로 보이는 것도 센다.
    private static let limit = CGFloat(240)
    /// 알림으로 고른 요청이 이 작업의 것이면 그 번호. 카드가 처음 나올 때부터 이 요청을 보여 주고, 읽은 뒤에는 비운다.
    private var picked:String? { notifier.selectedRequest.flatMap { id in requests.contains { $0.id == id } ? id : nil } }
    var body: some View {
        if let (id,record) = Command.shown(requests,selected:picked ?? chosen) {
            card(id,record).id(id)   // 요청이 바뀌면 스크롤 위치와 누르고 있던 버튼을 처음 상태로 되돌린다.
                .task(id:id) { seen = (id,.now); try? await Task.sleep(for:.seconds(1)); now = .now }
                .onChange(of:picked,initial:true) { if let picked { chosen = picked; notifier.selectedRequest = nil } }
        }
    }
    private func card(_ id:String,_ record:Command.Record) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                Image(systemName:"terminal").foregroundStyle(amber); Text("명령 실행 승인").font(.headline)
                if requests.count > 1 { pill("외 \(requests.count-1)개 대기 중",amber) }
                Spacer()
                TimelineView(.periodic(from:.now,by:1)) { Text(AnalysisJob.elapsed(Int($0.date.timeIntervalSince(record.asked))) + "째 기다림").monospacedDigit() }.font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                Text(verbatim:Command.visible(record.command)).font(.system(size:14,weight:.medium)).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    .onPreferenceChange(Text.LayoutKey.self) { lines = $0.flatMap { $0.layout.map { $0.typographicBounds.rect.maxY + 12 } } }   // 12는 위쪽 여백이다.
                    .padding(12).frame(maxWidth:.infinity,alignment:.leading)
            }.onScrollGeometryChange(for:[CGFloat].self) { [$0.contentSize.height,$0.containerSize.height] } action: { if $1[0] > 0 { height = $1[0]; room = $1[1] } }
                .background(mist,in:RoundedRectangle(cornerRadius:9)).frame(minHeight:min(height,72),maxHeight:min(height,Self.limit)).layoutPriority(-1)   // 창이 작으면 다른 설명을 자르지 않고 명령의 칸을 줄인다.
            if height > room + 1 { Label("전체 \(lines.count)줄 중 \(lines.count { $0 <= room })줄이 보입니다. 끝까지 확인해 주세요.",systemImage:"arrow.up.and.down").foregroundStyle(amber) }
            if Command.disguised(record.command) { Label(#"보이지 않거나 글자의 순서를 바꾸는 문자가 있어 \u{…}로 표시했습니다. 명령이 다르게 보일 수 있으니 주의해 주세요."#,systemImage:"exclamationmark.triangle").foregroundStyle(amber).fixedSize(horizontal:false,vertical:true) }
            details(id,record).fixedSize(horizontal:false,vertical:true)
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).panel().accessibilityElement(children:.contain).accessibilityLabel("명령 실행 승인")
    }
    private func details(_ id:String,_ record:Command.Record) -> some View {
        VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.leading,spacing:6) {
                line("실행할 폴더") {
                    if let root, (root as NSString).resolvingSymlinksInPath == (record.cwd as NSString).resolvingSymlinksInPath { Text(verbatim:repository + " 저장소의 작업 공간").bold() }
                    Text(verbatim:Command.visible(record.cwd)).textSelection(.enabled)
                }
                if let reason = record.reason.map(Command.visible), !reason.isEmpty { line("에이전트가 적은 이유") { Text(verbatim:reason).font(.callout).foregroundStyle(.secondary).lineLimit(3).help(reason) } }
            }
            VStack(alignment:.leading,spacing:4) {
                Label { Text("샌드박스 밖에서 실행하므로 이 Mac의 파일과 네트워크를 사용할 수 있습니다.").bold() } icon: { Image(systemName:"exclamationmark.triangle").foregroundStyle(amber) }
                Text("작업이 실패하면 이 \(unit)의 작업 공간에서 바뀐 파일만 되돌립니다. 이 명령이 실행되는 동안 직접 고친 파일도 되돌려질 수 있고, 작업 공간 밖에서 바뀐 내용은 되돌리지 못합니다.")
                Text("Git이 무시하는 파일이나 .env 같은 민감한 파일을 지우거나 바꾸면 되돌릴 수 없습니다.")
                if let queue { Text(queue) }
            }
            Divider()
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:3) {
                    Text(record.always ? "항상 허용: 글자가 완전히 같은 명령을 이 저장소에서 다음부터 묻지 않고 실행합니다. 프로젝트 설정에서 지울 수 있습니다." : "매번 묻는 명령이므로 ‘항상 허용’을 선택할 수 없습니다.")
                    if failed == id { Text("답을 저장하지 못했습니다. 다시 눌러 주세요.").foregroundStyle(.red) }
                }.font(.callout)
                Spacer(minLength:0)
                HStack(spacing:8) {
                    Button("거부") { send(.deny,id) }.buttonStyle(OrchButton())
                    Group {
                        if record.always { Button("이 저장소에서 항상 허용") { send(.always,id) }.buttonStyle(OrchButton()) }
                        Button("이번만 허용") { send(.once,id) }.buttonStyle(OrchButton(.primary))
                    }.disabled(!Command.accepts(.once,to:id,seen:seen,now:now))
                }.fixedSize()
            }
        }
    }
    private func line<Value:View>(_ name:String,@ViewBuilder _ value:() -> Value) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:12) {
            Text(name).font(.callout).foregroundStyle(.secondary).frame(width:120,alignment:.leading)
            VStack(alignment:.leading,spacing:2) { value() }
        }
    }
    private func send(_ value:Command.Answer,_ id:String) {
        guard Command.accepts(value,to:id,seen:seen) else { return }
        failed = answer(value,id) ? nil : id
    }
}

private struct ExtraInstruction: View {
    @State private var text = ""
    let send:(String)->Void
    var body: some View {
        HStack {
            OrchInput(hint:"추가 지시를 입력하면 현재 작업을 중단하고 다시 시작합니다.",text:$text)
            Button("지시 반영 후 재시작") { send(text); text = "" }.buttonStyle(OrchButton(.primary)).disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }
    }
}

#if AGENT_CHECK
/// 검사에서 앱처럼 상태를 바꿔 갱신하는 진행 과정 화면.
private final class FeedState: ObservableObject { @Published var feed:EventFeed; @Published var id = 0; init(_ feed:EventFeed) { self.feed = feed } }
private struct FeedHost: View { @ObservedObject var state:FeedState; var body: some View { state.feed.id(state.id) } }

extension Workspace {
    /// 진행 과정 화면은 짧은 목록이 화면을 넘어도 새 항목을 따라 내려가고, 위를 보는 동안에는 움직이지 않고, 위로 올리면서 보아도 항목이 빠지거나 순서가 바뀌지 않으며, 맨 아래에서 펼쳐도 화면이 그대로이다. 창은 화면에 올리지 않는다.
    static func checkFeed() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        func feed(_ count:Int,tail:String = "",more:String = "",thought:Bool = false) -> EventFeed {
            var events = (0..<count).map { n in
                let kind = ["진행 설명","파일 읽기","검색"][n % 3]
                return AnalysisJob.Event(kind:kind,title:kind == "진행 설명" ? "" : "\(n).swift",text:"항목 \(n)" + (n == 62 ? tail : "") + (n == 65 ? more : ""))
            }
            if thought { events.append(AnalysisJob.Event(kind:"생각",title:"",text:String(repeating:"This is a reasoning summary. ",count:105))) }
            return EventFeed(events:events,work:[],records:[],status:"끝")
        }
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:920,height:780),styleMask:[.titled],backing:.buffered,defer:true)
        window.isReleasedWhenClosed = false
        let state = FeedState(feed(3))
        let host = NSHostingView(rootView:FeedHost(state:state))
        window.contentView = host; window.setContentSize(NSSize(width:920,height:780))
        defer { window.contentView = nil }
        /// 조건이 맞을 때까지 최대 5초 기다린다.
        @discardableResult func wait(_ done:() -> Bool) -> Bool {
            let limit = Date().addingTimeInterval(5)
            repeat {
                host.layoutSubtreeIfNeeded(); RunLoop.main.run(until:Date().addingTimeInterval(0.02))
                if done() { return true }
            } while Date() < limit
            return false
        }
        func pause(_ seconds:Double) { let end = Date().addingTimeInterval(seconds); wait { Date() >= end } }
        /// 앞의 배치가 끝난 뒤에 바꾼다. 앱은 1초마다 갱신한다.
        func show(_ view:EventFeed) { pause(0.3); state.feed = view }
        func views(_ view:NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        var scroll = NSScrollView(), document = NSView()
        var clip:NSClipView { scroll.contentView }
        /// 지금 화면의 스크롤 뷰를 찾는다. old는 새로 열기 전의 것이며, 새것이 나타날 때까지 기다린다.
        func attach(replacing old:NSScrollView?) {
            precondition(wait {
                guard let new = views(host).compactMap({ $0 as? NSScrollView }).filter({ $0 !== old }).max(by:{ ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }), let content = new.documentView else { return false }
                scroll = new; document = content
                return true
            },"스크롤 화면이 없음")
        }
        attach(replacing:nil)
        /// 앞의 배치가 끝난 뒤에 화면을 새로 연다.
        func reopen(_ view:EventFeed) { pause(0.3); state.id += 1; state.feed = view; attach(replacing:scroll) }
        func gap() -> CGFloat { clip.documentRect.maxY - clip.bounds.maxY }
        /// 보이는 항목의 번호와 문서 안의 세로 위치. 위에서부터 센다.
        func visible() -> [(y:CGFloat,n:Int)] {
            views(document).compactMap { view -> (y:CGFloat,n:Int)? in
                guard let field = view as? NSTextField, !field.isHiddenOrHasHiddenAncestor else { return nil }
                let frame = field.convert(field.bounds,to:document), line = field.attributedStringValue.string.prefix { !$0.isNewline }
                guard frame.intersects(clip.documentVisibleRect), line.hasPrefix("항목 "), let n = Int(line.dropFirst(3)) else { return nil }
                return (frame.minY,n)
            }.sorted { $0.y < $1.y }.reduce(into:[]) { list,item in
                if let last = list.last, last.n == item.n, abs(last.y - item.y) <= 1 { return }
                list.append(item)
            }
        }
        /// 사용자의 스크롤로 처리되도록 휠 이벤트를 스크롤 뷰에 직접 전달한다. step이 양수이면 위로 올라간다.
        func wheel(_ step:Int32) {
            for (dy,phase) in [(0,1),(step,2),(step,2),(step,2),(0,4)] as [(Int32,Int64)] {
                let e = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:dy,wheel2:0,wheel3:0)!
                e.setIntegerValueField(.scrollWheelEventIsContinuous,value:1); e.setIntegerValueField(.scrollWheelEventScrollPhase,value:phase)
                scroll.scrollWheel(with:NSEvent(cgEvent:e)!)
                RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            }
        }
        func follows(_ last:Int) -> Bool { visible().last?.n == last && abs(gap()) <= 1 }
        func scrollToBottom() {
            for _ in 0..<100 where gap() > 1 {
                let y = clip.bounds.minY
                wheel(-100)
                if !wait({ clip.bounds.minY > y + 1 }) { break }
            }
        }
        var long = false
        for n in 3...16 {
            if n > 3 { show(feed(n)) }
            precondition(wait {
                long = document.frame.height > clip.bounds.height
                let shown = visible()
                guard shown.last?.n == n - 1, let first = shown.first else { return false }
                return long ? abs(gap()) <= 1 : first.n == 0 && first.y - clip.bounds.minY <= 60
            },"화면을 넘는 항목을 따라 내려가지 않음: \(n)개, \(gap())")
        }
        precondition(long,"16개가 화면보다 짧음")
        reopen(feed(60))
        precondition(wait { document.frame.height > clip.bounds.height && follows(59) },"맨 아래에서 시작하지 않음: \(gap())")
        // 항목이 바뀐 직후, 맨 아래로 옮기기를 되풀이하는 동안에 올린다.
        pause(0.3); state.feed = feed(61)
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        clip.scroll(to:NSPoint(x:0,y:clip.bounds.minY - 500)); scroll.reflectScrolledClipView(clip)
        pause(0.5)
        precondition(gap() > 400,"항목이 바뀐 직후에 올리면 맨 아래로 돌아감: \(gap())")
        scrollToBottom()
        precondition(wait { follows(60) },"맨 아래로 돌아가지 못함: \(gap())")
        show(feed(63))
        precondition(wait { follows(62) },"새 항목을 따라 내려가지 않음: \(gap())")
        let height = document.frame.height
        show(feed(63,tail:"\n둘째 줄\n셋째 줄\n넷째 줄"))
        precondition(wait { document.frame.height > height && follows(62) },"길어진 항목을 따라 내려가지 않음: \(gap())")
        let grown = document.frame.height
        show(feed(63,tail:String(repeating:"\n줄",count:39)))
        precondition(wait { document.frame.height > grown && follows(62) },"40줄 항목을 따라 내려가지 않음: \(gap())")
        let tall = document.frame.height
        show(feed(63,tail:"\n둘째 줄\n셋째 줄\n넷째 줄"))
        precondition(wait { document.frame.height < tall && follows(62) },"줄어든 항목에서 맨 아래를 벗어남: \(gap())")
        wheel(100)
        precondition(wait { gap() > 100 && !visible().isEmpty },"위로 올라가지 않음: \(gap())")
        pause(0.5)
        guard let before = visible().first else { preconditionFailure("보이는 항목이 없음") }
        let position = before.y - clip.bounds.minY
        show(feed(66,tail:"\n둘째 줄\n셋째 줄\n넷째 줄"))
        pause(0.5)
        let after = visible().first, moved = after.map { $0.y - clip.bounds.minY - position }
        precondition(after?.n == before.n && abs(moved ?? .infinity) <= 1,"위를 보는 중에 화면이 움직임: \(before.n) → \(String(describing:after?.n)), \(String(describing:moved))")
        scrollToBottom()
        precondition(wait { follows(65) },"맨 아래로 돌아가지 못함: \(gap())")
        // 스크롤 막대처럼 단계를 알리지 않는 스크롤로 올렸다가 맨 아래 가까이 돌아온다.
        func move(to y:CGFloat) { clip.scroll(to:NSPoint(x:0,y:y)); scroll.reflectScrolledClipView(clip); pause(0.3) }
        move(to:clip.bounds.minY - 500)
        move(to:clip.documentRect.maxY - clip.bounds.height - 40)
        show(feed(66,tail:"\n둘째 줄\n셋째 줄\n넷째 줄",more:"\n둘째 줄\n셋째 줄\n넷째 줄"))
        precondition(wait { abs(gap()) <= 1 },"단계 없이 돌아온 뒤 따라 내려가지 않음: \(gap())")
        show(feed(66,tail:"\n둘째 줄\n셋째 줄\n넷째 줄"))
        precondition(wait { follows(65) },"맨 아래로 돌아가지 못함: \(gap())")
        var seen = Set<Int>(), shown = [Int]()
        for _ in 0..<100 {
            precondition(wait {
                shown = visible().map(\.n)
                return !shown.isEmpty && zip(shown,shown.dropFirst()).allSatisfy { $1 == $0 + 1 }
            },"항목이 빠지거나 순서가 바뀜: \(shown)")
            seen.formUnion(shown)
            if clip.bounds.minY <= 0.5 { break }
            let y = clip.bounds.minY
            wheel(100); wait { clip.bounds.minY < y - 1 }
        }
        precondition(seen == Set(0..<66),"보이지 않은 항목: \(Set(0..<66).subtracting(seen).sorted())")
        // 맨 아래에서 "추론 과정"을 눌러 펼친다.
        scrollToBottom()
        precondition(wait { follows(65) },"맨 아래로 돌아가지 못함: \(gap())")
        let collected = document.frame.height
        show(feed(66,tail:"\n둘째 줄\n셋째 줄\n넷째 줄",thought:true))
        precondition(wait { document.frame.height > collected && abs(gap()) <= 1 },"추론 과정을 따라 내려가지 않음: \(gap())")
        pause(0.5)
        guard let top = visible().first else { preconditionFailure("보이는 항목이 없음") }
        let place = top.y - clip.bounds.minY, closed = document.frame.height, area = scroll.convert(scroll.bounds,to:nil)
        // 아래에서 63 = 여백 26 + 진행 표시 17 + 간격 12 + 줄 높이의 절반 8
        let point = NSPoint(x:area.minX + 110,y:area.minY + 63)
        // NSControl은 마우스를 떼는 이벤트를 계속 기다리므로 누르지 않는다.
        guard let target = host.hitTest(host.superview!.convert(point,from:nil)), !(target is NSControl) else { preconditionFailure("누를 뷰가 없음") }
        func mouse(_ type:NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)!
        }
        target.mouseDown(with:mouse(.leftMouseDown)); RunLoop.main.run(until:Date().addingTimeInterval(0.03)); target.mouseUp(with:mouse(.leftMouseUp))
        precondition(wait { document.frame.height > closed },"펼쳐지지 않음")
        pause(0.5)
        let kept = visible().first, shift = kept.map { $0.y - clip.bounds.minY - place }
        precondition(kept?.n == top.n && abs(shift ?? .infinity) <= 1 && gap() > 100,"펼칠 때 화면이 움직임: \(top.n) → \(String(describing:kept?.n)), \(String(describing:shift)), \(gap())")
        // 읽지 않은 작업의 줄(0, 1)과 태스크를 나누는 스토리 화면(2)은 메인 스레드에서 기록을 해석하지 않고 안내를 먼저 그린다. 읽은 뒤에는 줄의 높이가 그대로이고 기록의 내용이 나온다.
        var images = [Data]()
        for (n,name) in ["가","나","가"].enumerated() {
            let fm = FileManager.default, story = Story(project:"P",title:"스토리",spec:"",gates:[],history:[]), job = still(0)
            try! fm.createDirectory(at:job.directory,withIntermediateDirectories:false); defer { try? fm.removeItem(at:job.directory) }
            let path = "/" + String(repeating:name + " ",count:60)   // 한 줄을 넘는 상태
            try! Data((#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t","name":"Read","input":{"file_path":"\#(path)"}}]}}"# + "\n").utf8).write(to:job.file("stdout"))
            let board = Workspace(jobs:[story.id:job],items:[],stories:[story],unread:[],vaultLink:nil,folders:[:])
            let view = NSHostingView(rootView:(n < 2 ? AnyView(board.sessionRow(story.id)) : AnyView(board.storyDetails(story))).frame(width:724))
            func image() -> Data { let map = view.bitmapImageRepForCachingDisplay(in:view.bounds)!; view.cacheDisplay(in:view.bounds,to:map); return map.tiffRepresentation! }
            window.contentView = view; view.layoutSubtreeIfNeeded()
            precondition(!job.isRead,"메인 스레드에서 기록을 해석함: \(n)")
            let height = view.fittingSize.height; if n < 2 { images.append(image()) }
            precondition(wait { view.layoutSubtreeIfNeeded(); return job.isRead },"기록을 읽지 않음: \(n)")
            pause(0.3)
            if n < 2 { images.append(image()); precondition(view.fittingSize.height == height,"읽은 뒤 줄의 높이가 바뀜: \(height) → \(view.fittingSize.height)") }
        }
        precondition(images[0] == images[2] && Set(images).count == 3,"줄에 안내나 기록의 내용이 나오지 않음")
        checkRows()
        // Tab으로 줄에 포커스를 옮기면 Return은 그 줄을 열고 ⌘.은 그 줄만 중단한다. 포커스가 없거나 확인 창이 떠서 화면이 비활성화되면 ⌘.은 아무것도 중단하지 않는다.
        var done = [String]()
        func row(_ name:String,opens:Bool = true) -> some View { AgentRow(name:name,help:name,stage:3,job:still(3),queued:false,stop:{ done.append(name + " 중단") },open:opens ? { done.append(name + " 열기") } : nil) { Text("상태") } }
        func screen(locked:Bool) -> some View { VStack(spacing:0) { row("가"); row("나"); row("다",opens:false) }.frame(width:724).disabled(locked) }
        let rows = NSHostingView(rootView:screen(locked:false))
        window.contentView = rows; window.makeFirstResponder(rows)
        func press(_ key:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags = []) {
            let e = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:code)!
            if flags.isEmpty || !window.performKeyEquivalent(with:e) { window.sendEvent(e) }
            let end = Date().addingTimeInterval(0.2); repeat { rows.layoutSubtreeIfNeeded(); RunLoop.main.run(until:Date().addingTimeInterval(0.02)) } while Date() < end
        }
        press(".",47,.command); let idle = done
        for _ in 0..<3 { press("\t",48); press("\r",36); press(".",47,.command) }
        precondition(idle.isEmpty && done == ["가 열기","가 중단","나 열기","나 중단","다 중단"],"키보드로 열거나 중단하지 못함: \(idle) \(done)")
        // 앞에서 ⌘.이 동작한 "다"에 포커스가 있는 채로 비활성화한다.
        rows.rootView = screen(locked:true); pause(0.3); press(".",47,.command)
        precondition(done.count == 5,"비활성화한 화면에서 중단함: \(done)")
    }
    /// 경과 시간이 항상 0초인 작업
    private static func still(_ stage:Int) -> AnalysisJob { AnalysisJob(agent:Analyst(account:UUID(),cli:"Claude Code",model:"m",effort:"High",server:"",api:false),stage:stage,started:.distantFuture) }
    /// 이름이 길거나 짧아도, 승인이나 순서를 기다려도 줄의 높이가 같다. 묶음에 줄이 12개이면 구분선의 높이만 더해지고, 순서를 기다리는 작업은 펼칠 때만 줄로 나온다.
    private static func checkRows() {
        func height(_ view:some View) -> Int { ImageRenderer(content:view.frame(width:724)).cgImage!.height }
        func board(_ count:Int,_ name:String,asking:Bool = false,waits:Bool = false,open:Bool = false) -> Workspace {
            let story = Story(project:"P",title:name,spec:"",gates:[],history:[]), record = Command.Record(n:1,id:"t",command:"npm test",reason:nil,cwd:"/")
            let items = (0..<count).map { _ in var f = Feature.samples[3]; f.project = "P"; f.workID = UUID(); f.title = name; f.part = StoryPart(story:story.id,storyTitle:name,quotes:[]); return f }
            let ids = items.compactMap(\.workID), jobs = Dictionary(uniqueKeysWithValues:ids.map { ($0,still(3)) }), requests = Dictionary(uniqueKeysWithValues:jobs.values.map { ($0.id,asking ? [record] : []) })
            return Workspace(jobs:jobs,requests:requests,waiting:waits ? ids : [],openWaits:open ? [story.id] : [],items:items,stories:[story],unread:[],vaultLink:nil,folders:[:])
        }
        let long = String(repeating:"아주 긴 이름 ",count:30), boards = [board(1,"가"),board(1,long),board(1,long,asking:true),board(1,long,waits:true)]
        let tests = [true,false].map { started in var f = boards[1].items[0]; f.step = 4; return Workspace(testing:[f.workID!:started],items:[f],stories:[],unread:[],vaultLink:nil,folders:[:]) }
        let rows = (boards + tests).map { height($0.sessionRow($0.items[0].workID!)) }
        precondition(Set(rows).count == 1 && rows[0] > 0,"줄의 높이가 다름: \(rows)")
        let queue = AnalysisQueue { _,_,_ in throw CancellationError() }
        func list(_ view:Workspace) -> Int { height(VStack(alignment:.leading,spacing:14) { view.runningList(queue) }) }
        let one = list(board(1,"가")), twelve = list(board(12,"가")), longest = list(board(12,long)), more = 11 * (rows[0] + 1)
        precondition(twelve - one == more && longest == twelve,"12개의 높이: \(one) \(twelve) \(longest)")
        let closed = list(board(12,"가",waits:true)), opened = list(board(12,"가",waits:true,open:true))
        precondition(closed < one && opened - closed > more,"대기 접기: \(closed) \(opened)")
    }
}
#endif
