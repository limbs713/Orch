import SwiftUI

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
            Button("중단") { tasks[f.workID]?.cancel() }.buttonStyle(OrchButton(.danger))
        } else {
            if (1...3).contains(f.step) { backButton }
            let notice = f.step < 3 && f.analysisError == nil ? f.sourceNotice : nil
            Spacer()
            if f.step == 0 { Button("직접 작성") { show("요구사항 작성") }.buttonStyle(OrchButton()) }
            if f.failed && f.step >= 4 { Button("원인 분류") { cause = 0; show("실패 원인") }.buttonStyle(OrchButton()) }
            if f.step >= 3 || notice != nil { Button("프로젝트 설정") { settingsProject = f.project; show("프로젝트 설정") }.buttonStyle(OrchButton()) }
            if Analyst.current(f.step) == nil { Button("에이전트 설정") { show("설정") }.buttonStyle(OrchButton(.primary)) }
        }
    }
    @ViewBuilder var agentBoard: some View {
    }
        let item = items[id], (title,ids) = item.agentWork(stage)
    }
    /// 지금 하는 일 한 줄. 에이전트가 끝났거나 아직 응답이 없으면(current가 nil) 앱이 알린 상태의 마지막 줄을 쓴다.
    func agentStatus(_ id:UUID,_ job:AnalysisJob,_ current:String?) -> String {
        let done = FileManager.default.fileExists(atPath:job.file("done").path)
        let lines = (outputs[id] ?? "").components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespaces) }
    }
    /// 태스크의 이름은 뒤에 있는 저장소의 이름이 잘리지 않도록 가운데를 줄인다.
    func elapsedTime(_ job:AnalysisJob,prefix:String = "") -> some View {
        TimelineView(.periodic(from:.now,by:1)) { context in Text(prefix + AnalysisJob.elapsed(Int(context.date.timeIntervalSince(job.started))) + " 경과").monospacedDigit().lineLimit(1) }
    }
    func sessionView(_ id:UUID,_ job:AnalysisJob) -> some View {
        return VStack(spacing:0) {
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
        let color = e.title.hasSuffix(" · 실패") ? Color.red : e.kind == "응답" ? green : amber
        return VStack(alignment:.leading,spacing:8) {
            else if e.kind == "할 일" { ForEach(Array(e.text.components(separatedBy:"\n").enumerated()),id:\.offset) { Text($1).font(.callout).foregroundStyle($1.hasPrefix("완료") ? .secondary : ink).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) } }
            else if e.kind == "수정" && !e.detail.isEmpty {
                Text(e.text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(8).background(Color.red.opacity(0.08),in:RoundedRectangle(cornerRadius:6))
                Text(e.detail).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(8).background(green.opacity(0.1),in:RoundedRectangle(cornerRadius:6))
            } else if !e.text.isEmpty {
                Text(e.text.trimmingCharacters(in:.newlines)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }
        }.padding(16).panel()
    }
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
                    Text("스토리별 최근 작업").font(.title3.bold()).padding(.top,12)
                    if recent.isEmpty { Text("아직 작업 기록이 없습니다.") }
                    ForEach(recent,id:\.self) { i in recentCard(i) }
                }.padding(26)
            }
        }.background(Color.white)
    }
        if let job = jobs[id] {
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
    var body: some View {
        }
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