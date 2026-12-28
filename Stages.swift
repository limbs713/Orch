import SwiftUI

extension Workspace {
    var pages: [String] {
        switch selected {
        case 1: return ["아키텍처","API 명세","이력"]
        case 2: return ["호출 흐름","함수 설계","위험과 대응","이력"]
        case 3: return ["구현 목록","이력"]
        case 7: return ["리뷰 현황","이력"]
        default: return ["검증 항목","실패 항목","이력"]
        }
    }
    @ViewBuilder var stageContent: some View {
        if tab == pages.count-1 { historyList }
        else if selected == 7 { reviewStatus }
        else if f.requirements.isEmpty {
            Text("요구사항을 정리하면 연결된 설계와 테스트 항목을 확인할 수 있습니다.").foregroundStyle(.secondary)
            Button("요구사항 보기") { selected = 0; tab = 0 }.buttonStyle(OrchButton())
        } else {
            if tab == 0 { commandResults; noteCard(f.stageNotes?[selected]?.sections ?? []) }
            if selected > f.step { Label("미리 보기 · 현재 단계에서 승인하거나 결과를 기록할 수 있습니다.",systemImage:"eye").foregroundStyle(.secondary) }
            if selected <= 2 {
                design(selected,tab)
            } else if selected == 3 { implementation }
            else { checkList(selected,editable:selected == f.step && !f.passedUnit && selected == 6,failedOnly:tab == 1) }
        }
    }
    /// 보고 있는 단계에서 실행하지 못한 명령과, 명령으로 바뀐 기존 파일
    @ViewBuilder var commandResults: some View {
        if let refused = f.refused?[selected], !refused.isEmpty {
            VStack(alignment:.leading,spacing:10) {
                Text("실행하지 못한 명령").font(.headline)
                ForEach(refused.indices,id:\.self) { i in
                    VStack(alignment:.leading,spacing:3) {
                        Text(verbatim:Command.visible(refused[i].command)).fixedSize(horizontal:false,vertical:true)
                        Text(verbatim:refused[i].reason).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(mist,in:RoundedRectangle(cornerRadius:12))
        }
        let groups = f.commandGroups.filter { $0.stage == selected }
        // 단계가 실패했거나 다시 실행하고 있으면 넘어갈 수 없으므로 안내하지 않는다.
        commandFiles(groups,link:!f.linksChanges(selected),note:selected == 3 && f.step == 3 && tasks[f.workID] == nil && f.blocker == nil && f.analysisError == nil ? "명령이 기존 테스트를 바꿔서 자동으로 넘어가지 않았습니다. 확인했으면 다음 단계로 이동해 주세요." : nil)
        if selected == 3 && tasks[f.workID] == nil && f.analysisError == nil && f.unreflected {
            Text("고칠 내용을 전달했지만 에이전트가 고친 파일이 없어서 자동으로 넘어가지 않았습니다. 변경 파일을 확인했으면 다음 단계로 이동해 주세요.").lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                .padding(12).frame(maxWidth:.infinity,alignment:.leading).background(amber.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
        }
    }
    /// 에이전트가 결과와 함께 적은 "확인하지 못한 것"과 "제안". 리뷰 현황에서는 단계별로 확인하지 못한 것을 보여 준다.
    @ViewBuilder func noteCard(_ sections:[(title:String,lines:[String])]) -> some View {
        if !sections.isEmpty {
            VStack(alignment:.leading,spacing:16) {
                ForEach(sections,id:\.title) { section in
                    VStack(alignment:.leading,spacing:8) {
                        Text(section.title).font(.headline)
                        ForEach(section.lines.indices,id:\.self) { i in
                            HStack(alignment:.firstTextBaseline,spacing:6) { Text("·"); Text(codeText(section.lines[i])).fixedSize(horizontal:false,vertical:true) }
                        }
                    }
                }
            }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(mist,in:RoundedRectangle(cornerRadius:12))
        }
    }
    /// 명령으로 바뀐 기존 파일의 이름. 리뷰 현황에서는 여러 단계의 것을 함께 보여 주므로(named) 단계의 이름도 적는다. 같은 화면에 [변경 파일 보기]가 있으면 link를 false로 한다.
    @ViewBuilder func commandFiles(_ groups:[(stage:Int,title:String,files:[String])],named:Bool = false,link:Bool = true,note:String? = nil) -> some View {
        if !groups.isEmpty {
            HStack(alignment:.top,spacing:12) {
                VStack(alignment:.leading,spacing:10) {
                    ForEach(groups,id:\.stage) { group in
                        VStack(alignment:.leading,spacing:3) {
                            Text((named ? stages[group.stage] + " · " : "") + group.title).font(.headline)
                            Text(verbatim:group.files.joined(separator:"\n"))
                        }
                    }
                    if let note { Text(note).lineSpacing(3).fixedSize(horizontal:false,vertical:true) }
                }
                Spacer(minLength:0)
                if link { Button("변경 파일 보기") { show("변경 내역") }.buttonStyle(OrchButton()).disabled(f.workPath == nil).fixedSize() }
            }.padding(12).background(amber.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
        }
    }
    var implementation: some View {
        let plans = f.plans
        return VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("구현한 항목").font(.headline)
                badge("\(f.completedTasks?.count ?? 0) / \(plans.count)",purple)
                Spacer(); Button("변경 파일 보기") { show("변경 내역") }.buttonStyle(OrchButton()).disabled(f.workPath == nil)
            }
            ForEach(plans.indices,id:\.self) { i in
                let p = plans[i]
                Divider()
                Toggle(isOn:.constant(f.completedTasks?.contains(i) == true)) { HStack { badge(f.activeRequirementID(at:i),purple).fixedSize(); Text(p.name).bold() } }.toggleStyle(OrchToggle()).disabled(true)
                Text(p.tidy.function).font(.body).foregroundStyle(purple)
                Text(p.mitigation)
            }
            Divider()
            Text("변경 내역").font(.headline)
            Text(f.implementationNote ?? "아직 기록한 변경 내역이 없습니다.")
        }
    }
    func checkList(_ level:Int,editable:Bool,failedOnly:Bool = false) -> some View {
        let checks = f.checks(level).filter { !failedOnly || f.result($0.id) == "실패" }
        let names = f.requirements.map(\.name)
        let none = level == 5 && !failedOnly ? zip(f.requirementIndices,f.plans).filter { $1.withoutAPI }.map { f.requirementID(at:$0.0) } : [], awaited = level == 5 && !failedOnly ? f.awaitedAPIs : []
        return VStack(alignment:.leading,spacing:13) {
            HStack {
                Text(["단위 테스트","통합 테스트 · Postman",f.headless ? "시스템 테스트 · 직접 확인" : "시스템 테스트 · Playwright"][level-4]).font(.headline)
                Spacer(); badge(f.progress(level),purple)
            }
            if !failedOnly, let files = f.testFiles?[level], !files.isEmpty {
                HStack {
                    Text(files.joined(separator:"\n")).font(.callout)
                    Spacer(); Button("변경 파일 보기") { show("변경 내역") }.buttonStyle(OrchButton())
                }
                if let log = f.executionLogs?[level] {
                    DisclosureGroup("실행 기록") { Text(verbatim:log).font(.callout).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.disclosureGroupStyle(OrchDisclosure())
                }
            }
            if !none.isEmpty { Text((f.withoutAPI ? "모든 요구사항에 API가 없습니다. " : "API가 없는 요구사항(\(none.joined(separator:", ")))은 ") + "단위 테스트와 시스템 테스트로 확인합니다.").foregroundStyle(.secondary) }
            if !awaited.isEmpty { Text("API가 정해지지 않은 요구사항은 설계를 다시 한 뒤 통합 테스트로 확인합니다.\n" + awaited.map { "\($0.id) · \($0.api)" }.joined(separator:"\n")).foregroundStyle(amber) }
            if checks.isEmpty && none.isEmpty && awaited.isEmpty { Text(failedOnly ? "실패한 항목이 없습니다." : "아직 작성한 테스트가 없습니다.").foregroundStyle(.secondary) }
            if editable && !f.failed && checks.contains(where:\.manual) {
                Text("배치와 내부 처리는 자동으로 실행하지 않습니다. 연결되는 데이터베이스와 외부 저장소를 확인하고 직접 실행한 뒤 결과를 기록해 주세요.").font(.callout)
            }
            if level == 4 && !failedOnly { row("품질 검사",f.unitEvidence ?? "측정 기록 없음") }
            ForEach(checks.indices,id:\.self) { i in
                let check = checks[i]
                if i == 0 || check.fr != checks[i-1].fr {
                    Divider(); HStack { badge(f.activeRequirementID(at:check.fr),purple).fixedSize(); Text(names[check.fr]).bold() }
                }
                DisclosureGroup {
                    VStack(alignment:.leading,spacing:8) {
                        row("시작 조건",check.setup); row("수행 절차",check.action); row("확인할 내용",check.expected)
                        if let observation = f.observations?[check.id] { row("실제 결과",observation) }
                        if editable && !f.failed && check.manual {
                            ResultEntry { passed,text in
                                change { $0.record(check.id,passed:passed,note:text) }; save()
                            }
                        }
                    }.padding(12).background(mist,in:RoundedRectangle(cornerRadius:8))
                } label: {
                    HStack {
                        Text(check.id).font(.caption); badge(check.priority,purple)
                        Text(check.title); Spacer(); if check.manual { badge("직접 확인",amber) }; resultBadge(check.id)
                    }
                }.disclosureGroupStyle(OrchDisclosure())
            }
        }
    }
    func resultBadge(_ id:String) -> some View {
        let value = f.result(id)
        return badge(value,value == "실패" ? .red : value == "통과" ? green : .gray)
    }
    @ViewBuilder var testControls: some View {
        let block = activeGroup.flatMap { buildBlock(index,$0) }
        if tasks[f.workID] != nil {
            ProgressView().progressViewStyle(OrchSpinner())
            Text(outputs[f.workID] ?? "테스트 실행 중").lineLimit(1)
            Spacer(); Button("중단") { tasks[f.workID]?.cancel() }.buttonStyle(OrchButton())
        } else if f.step == 5 && !f.awaitedAPIs.isEmpty {
            Text(f.blocker ?? "").lineLimit(2)
            Spacer()
            redesignButton.buttonStyle(OrchButton(.primary))
        } else if f.step == 6 && f.headless {
            Text(f.awaitingRecord ? "직접 실행한 결과를 검증 항목에 기록해 주세요." : f.blocker ?? "모든 항목을 통과했습니다.").lineLimit(2)
            Spacer()
            if f.failed { Button("원인 분류") { cause = 0; show("실패 원인") }.buttonStyle(OrchButton()) }
            Button("\(stages[f.nextStep])로 이동 →") { advance(index) }.buttonStyle(OrchButton(.primary)).disabled(f.blocker != nil)
        } else if f.testRoot == nil {
            let review = f.reviewNote(f.step) != nil
            let message = f.analysisError ?? f.testError ?? (f.failed ? f.blocker : nil) ?? (review ? "담당 에이전트가 요청한 내용에 맞춰 기존 테스트를 고칩니다." : "담당 에이전트가 테스트 파일을 작성합니다.")
            failureText(block ?? message)
            Spacer()
            if f.failed { Button("원인 분류") { cause = f.failedOnlyByRecord ? 0 : 1; show("실패 원인") }.buttonStyle(OrchButton()) }
            if Analyst.current(f.step) == nil { Button("에이전트 설정") { show("설정") }.buttonStyle(OrchButton()) }
            Button(review ? "테스트 수정" : "테스트 생성") { startAnalysis(index) }.buttonStyle(OrchButton(.primary)).disabled(Analyst.current(f.step) == nil || block != nil)
        } else {
            let passed = f.blocker == nil && f.testError == nil
            let config = f.config, command = f.step == 4 ? config.unit : f.step == 5 ? config.integration : config.system, notice = f.detachedNotice ?? (config.needsConfirmation(command) ? config.confirmationNotice : nil)
            let needsSetup = notice != nil || (f.step == 4 ? config.unit.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty : RequirementDraft.ticketURL(config.baseURL) == nil)
            let message = (passed ? nil : block) ?? notice ?? (needsSetup ? (f.step == 4 ? "실행 설정에서 단위 테스트 명령을 입력해 주세요." : "실행 설정에서 테스트 서버 주소를 입력해 주세요.") : f.testError ?? (f.failed ? f.blocker : nil) ?? (passed ? "모든 항목을 통과했습니다." + (f.unitHold.map { " " + $0 } ?? "") : f.awaitingRecord ? "직접 확인할 항목 \(f.checks(6).filter { $0.manual && f.result($0.id) != "통과" }.count)개의 결과를 기록해 주세요." : "프로젝트에 설정한 명령으로 실행합니다."))
            Text(message).lineLimit(2).help(message)
            Spacer()
            if f.failed { Button("원인 분류") { cause = f.failedOnlyByRecord ? 0 : 1; show("실패 원인") }.buttonStyle(OrchButton()) }
            Button("실행 설정") { settingsProject = f.project; show("프로젝트 설정") }.buttonStyle(OrchButton())
            if passed {
                Button("테스트 재실행") { runTests(index) }.buttonStyle(OrchButton()).disabled(needsSetup || block != nil).help(block ?? "")
                Button("\(f.moveTitle) →") { advance(index) }.buttonStyle(OrchButton(.primary))
            } else {
                Button("테스트 실행") { runTests(index) }.buttonStyle(OrchButton(.primary)).disabled(needsSetup || block != nil)
            }
        }
    }
    var backButton: some View {
        Button("← 이전 단계로 돌아가기") { goBack() }.buttonStyle(OrchButton())
            .help("\(stages[max(f.step-1,0)]) 단계로 돌아갑니다. 현재 결과는 유지됩니다.")
    }
    var stageFooter: some View {
        HStack {
            if f.step == 3 { backButton }
            if f.failed {
                Label("실패한 항목을 확인하고 원인을 분류하세요.",systemImage:"exclamationmark.triangle").foregroundStyle(.red)
                Spacer(); Button("실패 항목 보기") { tab = 1 }.buttonStyle(OrchButton())
                Button("원인 분류 및 재검증") { cause = 0; show("실패 원인") }.buttonStyle(OrchButton(.primary))
            } else if f.step == 7 {
                // 최소 창 너비에서는 상태와 버튼이 한 줄에 들어가지 않으므로 merge 상태와 단계를 옮기는 버튼은 둘째 줄에, Obsidian 저장 상태는 마지막 줄에 표시한다.
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Label(f.completedAt.map { "완료 · " + $0.formatted(date:.numeric,time:.omitted) } ?? f.stageTitle,systemImage:f.completedAt == nil ? "text.bubble.fill" : "checkmark.circle.fill").foregroundStyle(f.completedAt == nil ? purple : green)
                        Spacer(); Button("검증 요약") { show("검증 요약") }.buttonStyle(OrchButton()).fixedSize(); Button("이력 보기") { tab = pages.count-1 }.buttonStyle(OrchButton()).fixedSize()
                        mergeActions
                    }
                    if f.reviewing || (f.workPath != nil && connected) || f.movable(connected:connected) {
                        HStack {
                            mergeStatus
                            mergeFailure
                            Spacer()
                            if f.reviewing { Button("리뷰 의견 반영") { show("리뷰 의견 반영") }.buttonStyle(OrchButton()).disabled(locked).fixedSize() }
                            moveActions
                        }
                    }
                    vaultStatus
                }
            } else {
                if !(f.taskID != nil && f.step >= Feature.mergeStep) { Button("다시 실행") { startAnalysis(index) }.buttonStyle(OrchButton()) }
                if let blocker = f.blocker { Text(blocker).lineLimit(2).help(blocker) }
                Spacer()
                Button("\(stages[f.nextStep])로 이동 →") { advance(index) }.buttonStyle(OrchButton(.primary)).disabled(f.blocker != nil)
            }
        }
    }
    var failureForm: some View {
        let test = f.checks(f.step).first { f.result($0.id) == "실패" }
        let log = f.executionLogs?[f.step].map { $0.split(whereSeparator:\.isNewline).suffix(8).joined(separator:"\n") }
        return VStack(alignment:.leading,spacing:12) {
            if let test { Text(test.id).font(.body); Text(test.title).bold() }
            if let text = test.flatMap({ f.observations?[$0.id] }) ?? f.testError { Text(text) }
            else if log?.isEmpty != false { Text("기록된 관찰 결과가 없습니다.") }
            if let log, !log.isEmpty { Text(log).font(.caption).textSelection(.enabled) }
            if let test {
                if (f.retries?[test.id] ?? 0) >= 3 { Text("같은 항목이 세 번 이상 실패했습니다. 담당자와 원인을 검토한 뒤 조치 내용을 남겨 주세요.").foregroundStyle(amber) }
            }
            OrchSegment(selection:$cause,options:[(0,"구현 결함"),(1,"테스트 결함"),(2,"설계 결함")]).accessibilityLabel("원인")
            if !returnable.isEmpty {
                Text("돌려보낼 기능").font(.headline)
                ForEach(returnable) { group in
                    Toggle(group.name,isOn:Binding(get:{ returnIDs.contains(group.id) },set:{ on in returning = on ? Set(returnIDs).union([group.id]) : Set(returnIDs).subtracting([group.id]) })).toggleStyle(OrchToggle())
                }
                if returnIDs.isEmpty { Text("돌려보낼 기능을 하나 이상 선택해 주세요.").foregroundStyle(amber) }
            }
            Text((returnable.isEmpty ? "" : "선택한 기능만 ") + "\(stages[retryTarget]) 단계로 돌아갑니다. 이후 단계의 기존 결과는 이력에 남습니다.").fixedSize(horizontal:false,vertical:true)
            OrchInput(hint:"원인과 조치 내용을 입력하세요.",text:$note,axis:.vertical,lineLimit:2...5)
        }
    }
    var retryTarget:Int { cause == 0 ? 3 : cause == 1 ? f.step : 6-f.step }
    /// 실패 원인을 분류할 때 고를 수 있는 기능. 합친 태스크를 설계나 구현으로 돌려보낼 때만 있다. 테스트와 요구사항은 기능으로 나누지 않는다.
    var returnable:[WorkGroup] {
        guard Feature.mergeStep >= 5, items.indices.contains(index), items[index].splittable, (1...3).contains(retryTarget), let groups = items[index].groups, groups.count > 1 else { return [] }
        return groups
    }
    /// 돌려보내려고 고른 기능. 직접 고르기 전에는 실패한 테스트로 찾은 기능이다.
    var returnIDs:[UUID] { let all = returnable; guard !all.isEmpty else { return [] }; let picked = returning ?? Set(items[index].failedGroups(f.step)); return all.map(\.id).filter(picked.contains) }
}

private struct ResultEntry: View {
    let submit: (Bool,String) -> Void
    @State private var observation = ""
    var body: some View {
        HStack {
            OrchInput(hint:"실제 결과나 실행 로그 위치를 입력하세요.",text:$observation,axis:.vertical,lineLimit:1...5)
            HStack {
                Button("실패") { submit(false,observation); observation = "" }.buttonStyle(OrchButton(.danger,small:true))
                Button("통과") { submit(true,observation); observation = "" }.buttonStyle(OrchButton(.primary,small:true))
            }.disabled(observation.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }
    }
}

struct DraftReview: View {
    @Environment(\.dismiss) private var dismiss
    let feature: Feature
    /// 작업이 실행 중이어서 저장할 수 없는 이유
    let running: String?
    /// 고친 목록과 창을 열 때의 목록을 넘긴다.
    let submit: ([Requirement],[Requirement]?) -> Void
    @State private var rows: [Requirement]
    @State private var opened: [Requirement]?
    @State private var name = ""
    @State private var detail = ""
    @State private var setup = ""
    @State private var action = ""
    @State private var check = ""
    init(feature:Feature,running:String?,submit:@escaping ([Requirement],[Requirement]?)->Void) {
        self.feature = feature; self.running = running; self.submit = submit
        _rows = State(initialValue:feature.drafted ?? []); _opened = State(initialValue:feature.drafted)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("요구사항과 사용자 시나리오 작성").font(.title2.bold())
            Text("원문에서 문장을 선택한 뒤 요구사항과 확인 방법을 직접 정리하세요.")
            HStack(alignment:.top,spacing:20) {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10) {
                        let lines = feature.spec.components(separatedBy:"\n").filter { !$0.trimmingCharacters(in:.whitespaces).isEmpty }
                        ForEach(lines.indices,id:\.self) { i in
                            Button { detail = lines[i]; if name.isEmpty { name = feature.title } } label: {
                                Text(verbatim:lines[i]).frame(maxWidth:.infinity,alignment:.leading).padding(10).background(mist,in:RoundedRectangle(cornerRadius:8))
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(width:330)
                VStack(alignment:.leading,spacing:10) {
                    OrchInput(hint:"요구사항 이름",text:$name)
                    OrchInput(hint:"요구사항",text:$detail,axis:.vertical,lineLimit:2...4)
                    OrchInput(hint:"시작 조건",text:$setup)
                    OrchInput(hint:"사용자 행동",text:$action)
                    OrchInput(hint:"확인할 내용",text:$check,axis:.vertical,lineLimit:2...3)
                    Button("목록에 추가") {
                        rows.append(Requirement(name,detail,Scenario(setup,action,check)))
                        name = ""; detail = ""; setup = ""; action = ""; check = ""
                    }.buttonStyle(OrchButton()).disabled([name,detail,setup,action,check].contains { $0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty })
                    ScrollView {
                        ForEach(rows.indices,id:\.self) { i in
                            HStack { Text(rows[i].name); Spacer(); Button("삭제") { rows.remove(at:i) }.buttonStyle(OrchButton(.danger,small:true)) }
                        }
                    }
                }
            }.frame(height:390)
            let kept = feature.keepsSpunOff(rows), blocked = running ?? feature.draftBlock(since:opened)
            if !kept {
                let spun = feature.allRequirements.indices.filter { feature.spunOff?.contains(feature.requirementID(at:$0)) == true }.map { "\(feature.requirementID(at:$0)) · \(feature.allRequirements[$0].name)" }
                Text("별도 \(feature.unit)로 분리한 요구사항(\(spun.joined(separator:", ")))은 위치와 이름을 그대로 두어야 합니다.").foregroundStyle(.red)
            }
            if let blocked { Text(blocked).foregroundStyle(amber).fixedSize(horizontal:false,vertical:true) }
            HStack { Text("요구사항 \(rows.count)개"); Spacer(); Button("취소") { dismiss() }.buttonStyle(OrchButton()); Button("목록 저장") { submit(rows,opened) }.buttonStyle(OrchButton(.primary)).disabled(blocked != nil || rows.isEmpty || !kept || ![name,detail,setup,action,check].allSatisfy(\.isEmpty)) }
        }.padding(24).frame(width:800)
    }
}

struct PlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var plan: Plan
    let stage: Int
    let save: (Plan) -> Void
    @State private var detail: FunctionDetail
    @State private var responses: [APIResponse]
    init(plan:Plan,stage:Int,save:@escaping (Plan)->Void) {
        let shown = stage == 2 ? plan.tidy : plan
        _plan = State(initialValue:shown)
        _detail = State(initialValue:shown.detail)
        _responses = State(initialValue:plan.responses)
        self.stage = stage; self.save = save
    }
    func responseSection(_ success:Bool) -> some View {
        let title = success ? "성공 응답" : "오류 응답"
        let options = success ? APIResponse.successes : APIResponse.failures
        return VStack(alignment:.leading,spacing:10) {
            Divider()
            HStack {
                Text(title).font(.headline).foregroundStyle(success ? green : Color.red)
                Spacer()
                Button("+ " + title + " 추가") {
                    let status = options.first { value in !responses.contains { $0.status == value } } ?? options[0]
                    let entry = APIResponse(status:status,condition:"",body:success ? "{}" : #"{"code":"","message":""}"#)
                    responses.insert(entry,at:success ? responses.firstIndex(where:{ !$0.success }) ?? responses.count : responses.count)
                }.buttonStyle(OrchButton(small:true))
            }
            ForEach($responses) { $entry in
                if entry.success == success {
                    VStack(alignment:.leading,spacing:7) {
                        HStack {
                            OrchSelect("HTTP 상태",selection:$entry.status,options:(options.contains(entry.status) ? options : options + [entry.status]).map { ($0,APIResponse.label($0)) }).frame(width:310)
                            Spacer()
                            Button("삭제") { responses.removeAll { $0.id == entry.id } }.buttonStyle(OrchButton(.danger,small:true))
                                .disabled(success && responses.filter(\.success).count == 1)
                        }
                        OrchInput(hint:"이 응답을 반환하는 조건",text:$entry.condition,axis:.vertical)
                        if entry.noBody { Text("응답 본문 없음").font(.callout) }
                        else {
                            OrchInput(hint:"응답 본문 (JSON)",text:$entry.body,axis:.vertical,lineLimit:2...10)
                            if APIResponse.pretty(entry.body) == nil { Text("응답 본문을 올바른 JSON 형식으로 입력해 주세요.").foregroundStyle(.red) }
                        }
                    }.padding(10).background(mist,in:RoundedRectangle(cornerRadius:8))
                }
            }
        }
    }
    func submit() {
        var updated = plan
        if stage == 1 {
            updated.customResponses = responses.map { item in
                var entry = item
                entry.body = item.noBody ? "" : APIResponse.pretty(item.body) ?? item.body
                return entry
            }
        }
        if stage == 2 { updated.customDetail = detail }
        save(updated)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(plan.name).font(.title2.bold())
            Text("수정한 내용은 연결된 테스트 항목과 내보낼 문서에도 반영됩니다.")
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    if stage == 1, let none = Binding($plan.noAPI) {
                        let waiting: Binding<String>? = Binding(none.waiting)
                        Text((waiting == nil ? "API가 필요한 요구사항이면" : "API가 정해졌으면") + " 여기에서 고치지 말고 ‘수정 요청’으로 다시 설계해 주세요.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        if let waiting { field("기다리는 API",waiting) }
                        field(waiting == nil ? "API가 없는 이유" : "API를 정하지 못한 이유",none.reason)
                        ForEach(none.wrappedValue.targets.indices,id:\.self) { i in
                            VStack(alignment:.leading,spacing:10) {
                                Text("고칠 대상 \(i+1)").bold()
                                OrchSelect("종류",selection:none.targets[i].kind,options:NoAPI.kinds.map { ($0,$0) })
                                field("이름",none.targets[i].name); field("바뀌는 동작",none.targets[i].change)
                            }.padding(10).background(mist,in:RoundedRectangle(cornerRadius:8))
                        }
                    } else if stage == 1 {
                        field("메서드와 경로",$plan.endpoint)
                        field("설명",Binding(get:{ plan.summary ?? "" },set:{ plan.summary = $0 })); field("주의",Binding(get:{ plan.caution ?? "" },set:{ plan.caution = $0 }))
                        field("인증·권한",$plan.auth)
                        field("요청",$plan.input); field("데이터 모델",$plan.model)
                        responseSection(true); responseSection(false)
                    } else {
                        field("함수 이름 · 매개변수 · 반환 타입",$plan.function)
                        field("처리 순서와 분기 조건 · 번호 없이 한 줄에 한 단계씩 입력하세요",$detail.calls)
                        field((plan.noAPI == nil ? "DB 처리와 트랜잭션" : "데이터 저장과 트랜잭션") + " · 범위는 처리 순서의 번호로 적으세요 (예: 3~5)",$detail.storage)
                        field("정상 처리 결과",$detail.result)
                        field("예외 조건",$plan.risk); field("예외 처리",$plan.mitigation)
                    }
                }.padding(4)
            }.frame(height:415)
            HStack { Spacer(); Button("취소") { dismiss() }.buttonStyle(OrchButton()); Button("저장") { submit() }.buttonStyle(OrchButton(.primary)).disabled(!valid) }
        }.padding(24).frame(width:610)
    }
    var valid:Bool {
        let values = stage == 1 ? plan.noAPI.map { [$0.waiting ?? $0.reason,$0.reason] + $0.targets.flatMap { [$0.name,$0.change] } } ?? [plan.endpoint,plan.auth,plan.input,plan.model] : [detail.calls,detail.storage,detail.result,plan.function,plan.risk,plan.mitigation]
        if stage == 1 && !responses.allSatisfy({ $0.noBody || APIResponse.pretty($0.body) != nil }) { return false }
        return values.allSatisfy { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    }
    func field(_ label:String,_ value:Binding<String>) -> some View {
        VStack(alignment:.leading) { Text(label).bold(); OrchInput(hint:label,text:value,axis:.vertical,lineLimit:1...4) }
    }
}
