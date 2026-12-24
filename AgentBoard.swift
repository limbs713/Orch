import SwiftUI

    let lines = storyLines(items,stories)
    func first(_ line:StoryLine) -> Bool { story.map { line.split && line.id == $0 } ?? line.items.contains(viewing) }
    return (lines.filter(first) + lines.filter { !first($0) }).compactMap { line in
        let f = line.items.first.map { items[$0] }, own = line.split ? stories[id]?.title : f?.part?.storyTitle
    }
}
    func order(_ key:[Int]) -> [Int] { key.isEmpty ? [saved.count] : key }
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
    }
    /// 저장소 분석이 바뀌면 다시 그리는 화면. 보고 있던 분석이 끝나거나 중단되면 목록으로 돌아간다.
    @ViewBuilder func board(_ queue:AnalysisQueue) -> some View {
        if let (path,job) = openedAnalysis(queue) { analysisView(queue,path,job) } else { agentList(queue) }
    }
    /// 진행 과정을 보고 있는 저장소 분석
    func openedAnalysis(_ queue:AnalysisQueue) -> (path:String,job:AnalysisJob)? { queue.jobs.first { $0.value.id == session }.map { ($0.key,$0.value) } }
    /// 저장된 프로젝트의 이름과 저장소의 경로. 카드마다 모든 프로젝트의 설정을 읽지 않도록 화면을 그릴 때 한 번만 읽는다.
    var savedProjects: [(name:String,paths:[String])] { ProjectConfig.names.map { ($0,ProjectConfig.load($0).folders.map(\.path)) } }
    /// 분석하는 저장소의 이름과 그 저장소를 연결한 프로젝트. 이름은 함께 분석하는 저장소와 연결한 프로젝트의 저장소에서 구분한다. 저장하지 않은 프로젝트의 저장소이면 프로젝트가 없다.
    func repositoryInfo(_ queue:AnalysisQueue,_ path:String,in saved:[(name:String,paths:[String])]) -> (name:String,projects:[String]) {
        let linked = saved.filter { $0.paths.contains(path) }
        return (folderTitle(path,in:queue.running + queue.waiting + linked.flatMap(\.paths)),linked.map(\.name))
    }
        let item = items[id], (title,ids) = item.agentWork(stage)
    }
    /// 지금 하는 일 한 줄. 에이전트가 끝났거나 아직 응답이 없으면(current가 nil) 앱이 알린 상태의 마지막 줄을 쓴다.
    func agentStatus(_ id:UUID,_ job:AnalysisJob,_ current:String?) -> String {
        let done = FileManager.default.fileExists(atPath:job.file("done").path)
        let lines = (outputs[id] ?? "").components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespaces) }
        return (done ? nil : current) ?? lines.last { !$0.isEmpty } ?? current ?? "응답을 기다리고 있습니다."
    }
    /// 태스크의 이름은 뒤에 있는 저장소의 이름이 잘리지 않도록 가운데를 줄인다.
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
            link().buttonStyle(OrchButton())
        }.padding(.horizontal,26).frame(height:54)
    }
    private func sessionFeed(_ id:UUID,_ job:AnalysisJob,work:[(id:String,name:String)] = []) -> some View {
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
    func sessionView(_ id:UUID,_ job:AnalysisJob) -> some View {
        return VStack(spacing:0) {
            sessionHeader(name,help:name,cut:cut(id),title:title,job:job,queued:queued(id),stop:{ tasks[id]?.cancel() }) {
                if split { Button("스토리 보기") { focus(index,story:id) } }
            }
            Divider()
            sessionFeed(id,job,work:work)
                Divider()
                ApprovalCard(requests:commandRequests(id),unit:item.unit,root:item.workPath,repository:folderTitle(item.config.path,in:ProjectConfig.load(item.project).folders.map(\.path)),queue:Command.queue(queuedBuilds,asking:jobs.values.count { requests[$0.id]?.isEmpty == false })) { answer($0,to:$1) }.id(job.id).padding(16).layoutPriority(1)
            }
                Divider()
                ExtraInstruction { text in instructions[id] = text; tasks[id]?.cancel() }.disabled(instructions[id] != nil).padding(16)
            }
        }.background(Color.white)
    }
    /// 끝나지 않은 일을 알리는 한 줄.
    static func working(_ text:String) -> some View { ProgressView(text).progressViewStyle(OrchSpinner()).font(.callout).foregroundStyle(.secondary).padding(.horizontal,16) }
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
                    VStack(alignment:.leading,spacing:6) {
                        Text("추론 요약은 영어로 제공됩니다.").font(.caption)
                        Text(text).textSelection(.enabled)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.disclosureGroupStyle(OrchDisclosure()).font(.callout).foregroundStyle(.secondary).padding(.horizontal,16)
            }
        } else if e.kind == "응답" && e.live { ProgressView(AnalysisJob.writing(e.text,work:work)).progressViewStyle(OrchSpinner()).frame(maxWidth:.infinity,alignment:.leading).padding(16).panel() }
    }
    /// 셸 명령 하나. 명령은 줄이지 않고 출력은 접어 둔다. 실행하지 않은 명령은 이유를 바로 보여 준다. 답을 기다리는 명령은 아직 실행하지 않았으므로 진행 표시를 하지 않는다.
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
                    .disclosureGroupStyle(OrchDisclosure()).font(.callout).foregroundStyle(.secondary)
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).panel()
    }
        let icon = ["응답":"text.bubble","파일 찾기":"magnifyingglass","검색":"magnifyingglass","파일 읽기":"doc.text","수정":"pencil","작성":"doc.badge.plus","할 일":"checklist","명령":"terminal"][e.kind] ?? "wrench"
        let color = e.title.hasSuffix(" · 실패") ? Color.red : e.kind == "응답" ? green : amber
        let kind = e.kind == "응답" ? "결과" : e.kind, title = e.kind == "명령" ? Command.visible(e.title) : e.title
        return VStack(alignment:.leading,spacing:8) {
            Label { Text(title.isEmpty ? kind : kind + " · " + title) } icon: { if e.live { ProgressView().progressViewStyle(OrchSpinner()) } else { Image(systemName:icon) } }.font(.callout.bold()).foregroundStyle(color).lineLimit(2).help(title)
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
        if let object = AnalysisJob.object(AnalysisJob.answer(text)) {
            VStack(alignment:.leading,spacing:4) {
                ForEach(object.keys.sorted(),id:\.self) { key in
                    let value = object[key], name = resultNames[key] ?? key
                    Text(value is [Any] ? "\(name) \((value as? [Any])?.count ?? 0)건" : value is [String:Any] ? "\(name) \((value as? [String:Any])?.count ?? 0)개 항목" : "\(name): " + String(String(describing:value ?? "").prefix(120)))
                }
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
    @ViewBuilder func runningList(_ queue:AnalysisQueue) -> some View {
        if counts == (0,0) {
            Label("실행 중인 에이전트가 없습니다.",systemImage:"terminal").frame(maxWidth:.infinity).padding(30).background(mist,in:RoundedRectangle(cornerRadius:12))
        }
    }
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text(project).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(project)
            }
    }
        if stories[id] == nil {
            let item = items[id]
            var name = item.title
        }
    }
        if let job = jobs[id] {
            }
        }
    }
            if let job { statusLine(job.id,job) }
        }
    }
    private func statusLine(_ id:UUID,_ job:AnalysisJob,work:[(id:String,name:String)] = []) -> some View {
    }
    func recentCard(_ i:Int) -> some View {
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

private struct EventFeed: View {
    let events:[AnalysisJob.Event], work:[(id:String,name:String)], records:[Command.Record], status:String
    var body: some View {
        }
    }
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