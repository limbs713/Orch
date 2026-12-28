import SwiftUI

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
    func detachGroup(_ id:UUID) {
        guard !locked, let i = items.place(id), tasks[items[i].workID] == nil, let item = items[i].detachGroup(id,number:items.count+1) else { return }
        items.adopt(item); save(); syncDocuments(i); if index == i { focus(i) }
        if item.step == 1 { startAnalysis(items.count-1) }
    }
    /// 기능의 상태. 요구사항을 승인하지 않은 기능은 결정을 기다린다.
    func groupRow(_ i:Int,_ group:WorkGroup) -> (state:StoryState,text:String) {
        guard let f = items[i].slice(group.id) else {
            let open = items[i].openQuestions(group).count; return (.waiting,open > 0 ? "결정할 사항 \(open)개" : "요구사항 승인 대기")
        }
    }
    /// 태스크 화면 위쪽의 기능 목록. 사용자가 할 일이 있는 기능이 먼저이다. 기능별로 진행하지 않으면 아무것도 보여 주지 않는다.
    @ViewBuilder var groupList: some View {
        if items.indices.contains(index), items[index].grouped, let groups = items[index].groups {
            let rows = groups.map { ($0,groupRow(index,$0)) }.enumerated().sorted { a,b in
                let x = Story.order.firstIndex(of:a.element.1.state) ?? 0, y = Story.order.firstIndex(of:b.element.1.state) ?? 0; return x == y ? a.offset < b.offset : x < y
            }.map(\.element)
            VStack(alignment:.leading,spacing:0) {
                ForEach(rows,id:\.0.id) { group,row in
                    let chosen = activeGroup == group.id, fresh = items[index].slice(group.id) == nil && items[index].step > 0, open = items[index].slice(group.id) == nil && !items[index].openQuestions(group).isEmpty
                    Divider()
                    HStack(spacing:0) {
                    Button { if open { showDecisions(index) } else { focus(index,group:group.id) } } label: {
                        HStack(spacing:12) {
                            StoryDot(state:row.state)
                            Text("요구사항 \(group.ids.count)개").font(.callout).foregroundStyle(.secondary).fixedSize()
                            Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(.tertiary)
                        }.padding(.horizontal,14).padding(.vertical,10).background(chosen ? purple.opacity(0.08) : .clear).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("\(group.name), \(row.text)").accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                Divider()
            }.clipShape(RoundedRectangle(cornerRadius:12)).panel()
            if activeGroup != nil, let name = groups.first(where:{ $0.id == activeGroup })?.name {
                HStack(spacing:8) { Text(name).font(.title3.bold()).lineLimit(1); pills(f.requirementIndices.map(f.requirementID),purple) }
            }
        }
    }
}

#if STORY_CHECK
#endif
