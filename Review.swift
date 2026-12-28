import SwiftUI

extension Workspace {
    @ViewBuilder func review(_ page:Int) -> some View {
        let all = f.allRequirements
        let active = f.activeRequirements
        if active.count < all.count {
            let spun = all.indices.filter { f.spunOff?.contains(f.requirementID(at:$0)) == true }
            let heldCases = all.reduce(0) { $0 + $1.cases.count } - active.reduce(0) { $0 + $1.cases.count } - spun.reduce(0) { $0 + all[$1].cases.count }
            if all.count - active.count > spun.count {
                Label("보류된 요구사항 \(all.count-active.count-spun.count)개와 사용자 시나리오 \(heldCases)개는 설계·구현·테스트에서 제외됩니다." + (f.step > 0 ? " 결정할 사항에서 답을 정하면 " + (f.grouped ? "이 \(f.unit)에서 설계를 시작합니다." : "해당 요구사항을 별도 \(f.unit)로 분리하여 설계부터 진행합니다.") : ""),systemImage:"pause.circle")
                    .foregroundStyle(amber)
            }
            if !spun.isEmpty { Label("요구사항 \(spun.count)개는 별도 \(f.unit)로 분리하여 진행 중입니다. 사이드바에서 확인할 수 있습니다.",systemImage:"arrow.triangle.branch").foregroundStyle(green) }
        }
        switch page {
        case 0: overview
        case 1: requirementRows
        case 2: scenarios
        case 3:
            Text(f.title).font(.headline)
            if let url = f.source { Link("원본 티켓 열기 ↗",destination:url) }
            let lines = f.spec.components(separatedBy:"\n")
            LazyVStack(alignment:.leading,spacing:5) {
                ForEach(lines.indices,id:\.self) { i in Text(verbatim:lines[i]).lineSpacing(4) }
            }
        case 5:
            if let rows = f.nonfunctional, !rows.isEmpty {
                ForEach(rows.indices,id:\.self) { i in
                    qualityRow(i,rows[i].name,rows[i].detail)
                    Evidence(feature:f,references:rows[i].references)
                    Divider()
                }
            } else { Text("아직 작성한 비기능 요구사항이 없습니다.") }
        case 6:
            if f.questions.isEmpty { Text("결정할 사항이 없습니다.") } else { decisions }
        default:
            historyList
        }
    }
    var historyList: some View {
        let rows = f.historyRows
        return VStack(alignment:.leading,spacing:15) {
            ForEach(rows,id:\.index) { item in
                if item.index != rows.first?.index { Divider() }
                if item.changes.isEmpty {
                    HStack(spacing:10) {
                        Image(systemName:"clock").foregroundStyle(purple)
                        Text(item.title)
                    }
                } else {
                    let held = f.deferred?.contains(item.title) == true
                    let answer = f.answers?[item.title]
                    VStack(alignment:.leading,spacing:10) {
                        HStack(alignment:.top,spacing:10) {
                            badge(answer != nil ? "결정 완료" : held ? "보류 중" : "검토 필요",answer == nil ? amber : green)
                            Text(item.title).font(.headline)
                        }
                        if let answer { row("현재 답변",answer) }
                        if item.changes.count > 1 {
                            DisclosureGroup {
                                VStack(alignment:.leading,spacing:8) {
                                    ForEach(1..<item.changes.count,id:\.self) { i in
                                        HStack(alignment:.top,spacing:12) {
                                            Text("\(item.changes.count-i)차").font(.caption.bold()).foregroundStyle(purple)
                                            Text(item.changes[i])
                                        }
                                    }
                                }.padding(.top,6).frame(maxWidth:.infinity,alignment:.leading)
                            } label: {
                                Text("이전 기록 \(item.changes.count-1)건 · 최신순").font(.callout).foregroundStyle(purple)
                            }.disclosureGroupStyle(OrchDisclosure())
                        }
                    }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(mist,in:RoundedRectangle(cornerRadius:9))
                }
            }
        }
    }
    var overview: some View {
        let finding = jobs[f.workID]?.designs == true, busy = jobs[f.workID]?.stage == 0 && !finding
        let rows = f.allRequirements
        let summary = f.analysisSummary ?? rows.first?.detail
        return VStack(alignment:.leading,spacing:16) {
            HStack {
                badge(finding ? "디자인 근거 찾는 중" : busy ? "분석 중" : rows.isEmpty ? "분석 전" : f.hasAnalysis ? "AI 분석" : "직접 작성",purple)
                Text(summary ?? (busy ? "에이전트가 원문에서 요구사항과 사용자 시나리오를 정리하고 있습니다." : "분석을 시작하면 에이전트가 원문을 검토합니다.")).bold()
                Spacer()
                if let url = f.source { Link("원본 티켓 ↗",destination:url) }
            }
            HStack(spacing:10) {
                metric("기능 요구사항",rows.count,purple,1)
                metric("비기능 요구사항",f.nonfunctional?.count ?? 0,ink,5)
                metric("사용자 시나리오",rows.reduce(0) { $0 + $1.cases.count },green,2)
                metric("결정할 사항",f.openCount,amber,6)
            }
            Text(f.changeTitle).font(.headline)
            if rows.isEmpty {
                Text(f.title).bold()
                Button("입력한 원문 보기") { tab = 3 }
            } else {
                if f.drafted != nil {
                    HStack(spacing:10) {
                        if f.step == 0 { Button("요구사항 편집") { show("요구사항 작성") }.disabled(busy || finding) }
                        DesignFindButton(project:f.project,blocked:designBlock(f)) { findDesigns(index) }
                    }
                    if let notice = designNotices[f.workID] { Text(verbatim:notice).fixedSize(horizontal:false,vertical:true) }
                }
                requirementRows
                if !f.questions.isEmpty {
                    Text("결정할 사항").font(.headline)
                    decisions
                }
            }
        }
    }
    func metric(_ label:String,_ value:Int,_ color:Color,_ target:Int) -> some View {
        Button { tab = target } label: {
            HStack { Text(label).foregroundStyle(ink); Spacer(); Text("\(value)").font(.title2.bold()).foregroundStyle(color) }
                .padding(13).background(color.opacity(0.055),in:RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
        }.buttonStyle(.plain).textSelection(.disabled).help("\(label) 보기")
    }
    var decisions: some View {
        ForEach(f.questions.indices,id:\.self) { i in
            let (question,choices) = f.questions[i]
            let unmapped = f.decisions?.first(where:{ $0.question == question })?.requirementIDs == nil
            let held = f.deferred?.contains(question) == true, answer = f.answers?[question]
            let ids = Set(f.relatedIDs(for:question)), related = f.allRequirements.enumerated().map { (id:f.requirementID(at:$0.offset),name:$0.element.name) }.filter { ids.contains($0.id) }
            // A held question takes one answer (after review it splits the feature); other questions are fixed after review.
            DecisionCard(question:question, related:related, unmapped:unmapped, choices:choices, answer:answer, held:held, locked:(held ? answer != nil : f.step != 0) || jobs[f.workID] != nil || tasks[f.workID] != nil, holdable:f.step == 0, help:AnyView(helpView(f,question))) { value,hold in
                items[index].decide(question,answer:value,hold:hold)
                save(); splitHeld(index)
            }.id(question)
        }
    }
    var amendmentReview: some View {
        let rows = f.allRequirements
        let busy = busy(items.indices.contains(index) ? items[index] : f)
        func text(_ cases:[Scenario]) -> String { cases.map { "\($0.setup) → \($0.action) → \($0.check)" }.joined(separator:"\n") }
        let pending = Set(f.pendingHolds.map(\.question)), resolved = (f.proposal?.resolved ?? []).filter { pending.contains($0.question) }
        return VStack(alignment:.leading,spacing:16) {
            Text("요구사항 변경 검토").font(.title2.bold())
            if let proposal = f.proposal, !proposal.added.isEmpty || !proposal.modified.isEmpty || !resolved.isEmpty {
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        ForEach(proposal.added.indices,id:\.self) { i in
                            let r = proposal.added[i]
                            VStack(alignment:.leading,spacing:6) {
                                Label("추가 · " + r.name,systemImage:"plus").bold()
                                Text(r.detail); Text(text(r.cases)).font(.callout)
                            }.foregroundStyle(green).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(green.opacity(0.07),in:RoundedRectangle(cornerRadius:9))
                        }
                        ForEach(resolved,id:\.question) { r in
                            VStack(alignment:.leading,spacing:6) {
                                Label("보류 결정 · " + r.question,systemImage:"checkmark.circle").bold()
                                Text("결정: " + r.answer); Text("근거: " + r.reference).font(.callout)
                            }.foregroundStyle(purple).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(purple.opacity(0.07),in:RoundedRectangle(cornerRadius:9))
                        }
                        ForEach(proposal.modified.keys.sorted(),id:\.self) { id in
                            if let old = rows.indices.first(where:{ f.requirementID(at:$0) == id }).map({ rows[$0] }), let new = proposal.modified[id] {
                                let fields = [("이름",old.name,new.name),("내용",old.detail,new.detail),("시나리오",text(old.cases),text(new.cases))].filter { $0.1 != $0.2 }
                                VStack(alignment:.leading,spacing:8) {
                                    HStack { Label("수정",systemImage:"pencil").bold().foregroundStyle(amber); badge(id,purple).fixedSize(); Text(old.name).bold().foregroundStyle(amber) }
                                    if f.spunOff?.contains(id) == true { Text("별도 \(f.unit)로 분리되어 반영되지 않습니다.").foregroundStyle(.secondary) }
                                    ForEach(fields,id:\.0) { field in
                                        Text(field.0).font(.caption.bold())
                                        HStack(alignment:.top,spacing:10) {
                                            Text(field.1).strikethrough().foregroundStyle(.red).frame(maxWidth:.infinity,alignment:.leading)
                                            Text(field.2).foregroundStyle(green).frame(maxWidth:.infinity,alignment:.leading)
                                        }
                                    }
                                }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(amber.opacity(0.07),in:RoundedRectangle(cornerRadius:9))
                            }
                        }
                    }.textSelection(.enabled)
                }.frame(height:380)
                if let notice = f.additionNotice { Text(notice).font(.callout).lineSpacing(3).fixedSize(horizontal:false,vertical:true) }
                HStack { Spacer()
                    Button("취소") { cancelAmendment() }.keyboardShortcut(.cancelAction)
                    Button("적용") {
                        applyAmendment()
                    }.buttonStyle(OrchButton(.primary)).disabled(busy)
                }
            } else {
                Text("기존 요구사항에서 변경할 내용이 없습니다.")
                HStack { Spacer(); Button("닫기") { applyAmendment() }.keyboardShortcut(.cancelAction) }
            }
        }.padding(26).frame(width:640).controlSize(.large)
    }
    func qualityRow(_ i:Int,_ name:String,_ detail:String) -> some View {
        VStack(alignment:.leading,spacing:9) {
            HStack { badge(String(format:"QA-%02d",i+1),purple).fixedSize(); Text(name).bold() }
            Text(detail).lineSpacing(3)
        }.padding(.vertical,3)
    }
    func row(_ name:String,_ value:String) -> some View {
        HStack(alignment:.top) { Text(name).foregroundStyle(ink).frame(width:135,alignment:.leading); jsonText(value).frame(maxWidth:.infinity,alignment:.leading) }.padding(.vertical,3)
    }
    var requirementRows: some View {
        let rows = f.allRequirements
        return VStack(alignment:.leading,spacing:13) {
            if rows.isEmpty { Text("아직 작성한 기능 요구사항이 없습니다.") }
            ForEach(rows.indices,id:\.self) { i in
                let r = rows[i]
                VStack(alignment:.leading,spacing:9) {
                    requirementTitle(i,r.name)
                    Text(r.detail).lineSpacing(3)
                    Evidence(feature:f,references:r.references,links:r.designs ?? [],edit:f.drafted == nil || modal == "설계와 테스트 비교" ? nil : (
                        add:{ editIndex = i; show("디자인 화면 추가",page:r.name) },
                        remove:{ items[index].unlink(i,$0); save() },
                        renew:{ items[index].renewLink(i,$0); save() }))
                    ScenarioList(index:i,cases:r.cases)
                }
                Divider()
            }
        }
    }
    @ViewBuilder func requirementTitle(_ i:Int,_ name:String) -> some View {
        let id = f.requirementID(at:i)
        let reasons = f.holdReasons(for:id), spun = f.spunOff?.contains(id) == true
        HStack {
            badge(id,purple).fixedSize()
            Text(name).bold()
            if spun { badge("별도 진행",green) } else if !reasons.isEmpty { badge("보류",amber) }
            if f.addedIDs?.contains(id) == true { pill("추가됨",green).help("빠져 있던 원문에서 더한 요구사항입니다.") }
        }
        if spun { Text("별도 \(f.unit)로 분리하여 진행 중입니다.").foregroundStyle(green) }
        else if !reasons.isEmpty {
            Text("보류 사유: " + reasons.joined(separator:"\n")).foregroundStyle(amber)
        }
    }
    var scenarios: some View {
        let rows = f.allRequirements, manual = Set(f.checks(6).filter(\.manual).map(\.id))
        return VStack(alignment:.leading,spacing:12) {
            if rows.isEmpty { Text("아직 작성한 사용자 시나리오가 없습니다.") }
            ForEach(rows.indices,id:\.self) { i in
                let r = rows[i]
                let held = !f.holdReasons(for:f.requirementID(at:i)).isEmpty
                requirementTitle(i,r.name)
                ForEach(r.cases.indices,id:\.self) { j in
                    let s = r.cases[j]
                    DisclosureGroup {
                        VStack(alignment:.leading) { row("시작 조건",s.setup); row("사용자 행동",s.action); row("확인할 내용",s.check) }.padding(10).background(mist)
                    } label: {
                        HStack {
                            Text(caseID(i,j)).font(.caption); badge(manual.contains(caseID(i,j)) ? "P2" : j == 0 ? "P0" : "P1",purple); Text(s.action); Spacer()
                            if f.spunOff?.contains(f.requirementID(at:i)) == true { badge("별도 진행",green) } else if held { badge("보류",amber) } else { resultBadge(caseID(i,j)) }
                        }
                    }.disclosureGroupStyle(OrchDisclosure())
                }
                Divider()
            }
        }
    }

}

private func caseID(_ i:Int,_ j:Int) -> String { String(format:"FR.%02d.STC.%03d",i+1,j+1) }

private struct ScenarioList: View {
    let index: Int
    let cases: [Scenario]
    @State private var expanded = false

    var body: some View {
        Button { expanded.toggle() } label: {
            HStack {
                Image(systemName:expanded ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(width:12)
                Text("사용자 시나리오 \(cases.count)개").foregroundStyle(green)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4).contentShape(Rectangle())
        }.buttonStyle(.plain).textSelection(.disabled).accessibilityValue(expanded ? "펼쳐짐" : "접힘")
        if expanded {
            VStack(alignment:.leading,spacing:8) {
                ForEach(cases.indices,id:\.self) { j in Text("\(caseID(index,j))  ·  \(cases[j].action)") }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
        }
    }
}

struct DecisionCard: View {
    let question: String
    let related: [(id:String,name:String)]   // 요구사항의 번호와 이름
    let unmapped: Bool
    let choices: [String]
    let answer: String?
    let held, locked, holdable: Bool
    var help = AnyView(EmptyView())   // 쉬운 설명
    let commit: (String?,Bool) -> Void
    @State var editing = false
    @State private var draft = ""
    private var custom: String? { answer.flatMap { choices.contains($0) ? nil : $0 } }

    var body: some View {
        // 배지의 폭은 상태가 바뀌어도 같으므로 오른쪽 열은 언제나 같은 선에서 시작한다.
        HStack(alignment:.firstTextBaseline,spacing:10) {
            ZStack { ForEach(["결정 완료","보류 중","검토 필요"],id:\.self) { Text($0).opacity($0 == (answer != nil ? "결정 완료" : held ? "보류 중" : "검토 필요") ? 1 : 0) } }.font(.system(size:11,weight:.semibold)).foregroundStyle(answer == nil ? amber : green).padding(.horizontal,9).padding(.vertical,4).background((answer == nil ? amber : green).opacity(0.1),in:Capsule()).fixedSize()
            VStack(alignment:.leading,spacing:10) {
                Text(question).bold().fixedSize(horizontal:false,vertical:true)
                if unmapped {
                    Text("관련 요구사항이 지정되지 않아 보류하면 모든 요구사항이 보류됩니다.").foregroundStyle(amber)
                } else {
                    VStack(alignment:.leading,spacing:4) {
                        Text("관련 요구사항").font(.caption)
                        // pills와 같은 배치이고, 번호마다 요구사항의 이름을 알린다.
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:78),spacing:6,alignment:.leading)],alignment:.leading,spacing:6) {
                            ForEach(related,id:\.id) { item in pill(item.id,purple).fixedSize().help(item.name).accessibilityLabel("\(item.id) \(item.name)") }
                        }
                    }
                }
                if let custom, !editing { Text(custom).foregroundStyle(purple) }
                HStack {
                    ForEach(choices,id:\.self) { choice in
                        Button { editing = false; commit(answer == choice ? nil : choice,false) } label: {
                            Label(choice,systemImage:answer == choice ? "checkmark.circle.fill" : "circle").foregroundStyle(answer == choice ? purple : ink)
                        }
                    }
                    if holdable { Button(held ? "보류 해제" : "보류") { editing = false; commit(nil,!held) } }
                    Button(custom == nil ? "직접 입력" : "답변 수정") { draft = custom ?? ""; editing = true }
                }.disabled(locked || editing)
                if editing && !locked {
                    HStack {
                        OrchInput(hint:"결정한 내용을 입력하세요.",text:$draft,axis:.vertical,lineLimit:1...5)
                        Button("취소") { editing = false }
                        Button("저장") { commit(draft,false); editing = false }.buttonStyle(OrchButton(.primary))
                            .disabled(draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                }
                help
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.padding(13).frame(maxWidth:.infinity,alignment:.leading).background(mist,in:RoundedRectangle(cornerRadius:9))
    }
}

/// 글을 읽는 동안 저장소가 계속 바뀌므로 요구사항 화면에서는 이 버튼만 저장소를 관찰한다.
private struct DesignAddButton: View {
    let project: String
    let add: () -> Void
    @ObservedObject private var store = DesignStore.shared

    var body: some View {
        if store.library(project)?.sources.isEmpty == false { Button(action:add) { Label("화면 추가",systemImage:"plus") }.accessibilityLabel("디자인 화면 추가") }
    }
}

private struct Evidence: View {
    let feature: Feature
    let references: [String]
    var links = [DesignLink]()
    var edit: DesignEdit? = nil   // 화면을 추가하거나 뺄 수 있는 요구사항에만 있다.
    @State private var expanded = false
    @State private var designs = false

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:18) {
                Button { expanded.toggle() } label: { Label(expanded ? "원문 근거 접기" : "원문 근거 보기",systemImage:expanded ? "chevron.up" : "text.quote") }
                if !links.isEmpty {
                    Button { designs.toggle() } label: { Label((designs ? "디자인 근거 접기" : "디자인 근거 보기") + (links.count > 1 ? " \(links.count)" : ""),systemImage:designs ? "chevron.up" : "photo") }
                        .accessibilityLabel((designs ? "디자인 근거 접기" : "디자인 근거 보기") + ", 화면 \(links.count)장")
                }
                if let edit { DesignAddButton(project:feature.project,add:edit.add) }
            }.font(.callout.bold()).foregroundStyle(purple).buttonStyle(.plain).textSelection(.disabled)
            if expanded {
                let quotes = feature.excerpts(for:references)
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Text("저장된 원문").bold()
                        Spacer()
                        if let url = feature.source { Link("원본 티켓 열기 ↗",destination:url) }
                    }
                    ForEach(quotes.indices,id:\.self) { i in
                        Divider()
                        Text("원문 \(quotes[i].line)행").font(.caption.bold()).foregroundStyle(purple)
                        Text(verbatim:quotes[i].text).lineSpacing(4).textSelection(.enabled)
                    }
                    if quotes.count < references.count {
                        Text("저장된 원문에서 찾지 못한 근거가 있습니다. 원문 탭에서 내용을 확인해 주세요.").foregroundStyle(amber)
                    }
                }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(mist,in:RoundedRectangle(cornerRadius:9))
            }
            if designs { DesignEvidence(links:links,project:feature.project,edit:edit) }
        }.task(id:feature.project) { if edit != nil || !links.isEmpty { await DesignStore.shared.load(feature.project) } }
    }
}
