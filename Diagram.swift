import SwiftUI

let amber = Color(red:0.72,green:0.39,blue:0.02)
let liveBlue = Color(red:0.04,green:0.42,blue:0.93)
struct Diagram: View {
    let f: Feature
    let selected: Int
    let expanded: Bool
    let agentStage: Int?
    let openAgent: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let select: (Int) -> Void
    let compare: (Int) -> Void
    var progress: Double? = nil // 보이는 진행도(0 = 컴팩트, 1 = 확장). 없으면 expanded를 따른다.
    private let slate = Color(red:0.34,green:0.39,blue:0.48)
    static let summaryHeight: CGFloat = 43
    static let growth: CGFloat = 172 + summaryHeight // 확장하면 늘어나는 높이
    // 모델에서 구하는 표시 값은 Diagram 하나당 한 번만 계산한다. 전환과 회전 중에는 Orbit.body가 프레임마다 다시 실행된다.
    private let memo = Memo()
    private func once<T>(_ slot:ReferenceWritableKeyPath<Memo,T?>,_ make:() -> T) -> T {
        if let value = memo[keyPath:slot] { return value }
        let value = make(); memo[keyPath:slot] = value; return value
    }
    private var current: Int { f.step }
    private var scenarioCount: Int { once(\.scenarioCount) { f.scenarioCount } }
    private var requirements: String { once(\.requirements) { let n = f.requirements.count; return n == 0 ? "요구사항 미작성" : "요구사항 \(n)개" } }
    private var scenarios: String { scenarioCount == 0 ? "시나리오 미작성" : "시나리오 \(scenarioCount)개" }
    private func tone(_ i:Int) -> Color {
            if i == agentStage { return liveBlue }
            if i > current { return slate }
            return f.failed ? .red : f.waiting ? amber : purple
        } }[i]
    }
    private func state(_ i:Int) -> String {
            let unwritten = i == 6 && scenarioCount == 0
        } }[i]
    }
    private var summary: String { once(\.summary) {
        if f.failed { return "\(stages[current]) · \(f.progress(current)). 실패 원인을 확인해 주세요." }
        if let issue = f.blocker { return issue }
    } }
    var body: some View {
        CompactStages(diagram:self)
    }
    private struct CompactStages: View {
        let diagram: Diagram
        @State private var phase: Double
        init(diagram:Diagram) {
            self.diagram = diagram
            _phase = State(initialValue:Double(diagram.selected))
        }
        var body: some View {
            Orbit(diagram:diagram,phase:phase,t:diagram.progress ?? (diagram.expanded ? 1 : 0))
                .onChange(of:[diagram.selected,diagram.expanded ? 1 : 0]) { old, next in // 컴팩트 상태가 유지될 때만 회전을 보여 준다
                    withAnimation(diagram.reduceMotion || old[1] + next[1] > 0 ? nil : .smooth(duration:0.32 + abs(delta)*0.075)) { phase += delta }
                }
        }
    }
    // t: 0 = 컴팩트 궤도, 1 = 확장 V자. 두 배치를 보간하고 매 프레임 값은 변환·도형으로만 그린다.
    private struct Orbit: View, Animatable {
        let diagram: Diagram
        var phase: Double
        var t: Double
        var animatableData: AnimatablePair<Double,Double> {
            get { AnimatablePair(phase,t) }
            set { phase = newValue.first; t = newValue.second }
        }
        var body: some View {
            let d = diagram
            // 배치 높이는 expanded에 따라 한 번에 바뀌고, 보이는 높이(패널·내용)는 t로 직접 그린다.
            // 프레임마다 바뀌는 것은 모두 GeometryReader 안에 있어서 창 전체의 배치를 다시 계산하지 않는다.
            GeometryReader { geo in
                let w: CGFloat = geo.size.width, k = CGFloat(t)
                let radius: CGFloat = min(w/2 - 82, 510)
                    let ox: CGFloat = w/2 + radius*CGFloat(sin(angles[i])), oy: CGFloat = 105 + 73*CGFloat(cos(angles[i]))
                }
                ZStack {
                    if t > 0 || d.expanded {
                        ForEach(0..<3,id:\.self) { i in
                            Path { p in p.move(to:points[i]); p.addLine(to:points[6-i]) }
                                .stroke(d.tone(6-i).opacity(0.32*t),style:StrokeStyle(lineWidth:1,dash:[4,4]))
                        }
                    }
                    if t > 0 || d.expanded {
                        ForEach(0..<3,id:\.self) { i in
                            d.link(i).position(x:w/2,y:points[i].y).opacity(t).allowsHitTesting(t > 0.5)
                        }
                    }
                        let depth: Double = (1+cos(angles[i]))/2
                        let scale = CGFloat(0.88 + depth*0.13 + focus*0.21)
                    }
                    if t > 0 || d.expanded {
                        summary.frame(width:w,height:Diagram.summaryHeight).position(x:w/2,y:224 + 172*k + Diagram.summaryHeight/2).opacity(max(0,2*t - 1)).allowsHitTesting(t > 0.5)
                    }
                }.frame(width:w,height:224 + Diagram.growth*k,alignment:.top).background(mist.opacity(0.48)).clipShape(RoundedRectangle(cornerRadius:12)).panel()
            }.frame(height:224 + (d.expanded ? Diagram.growth : 0)).transaction { $0.animation = nil }
        }
        private var summary: some View {
            let d = diagram
            return VStack(spacing:0) {
                Divider()
                HStack(spacing:10) {
                    Label("Orch",systemImage:"sparkles").bold().foregroundStyle(purple)
                    Text(d.summary).lineLimit(1); Spacer()
                }.padding(.horizontal,18).frame(maxHeight:.infinity).background(purple.opacity(0.045))
            }
        }
        // 정지 상태를 포함해 항상 이 구조로 그린다. 카드는 t로 보간한 사각형이고, 두 모양의 내용은 고정 레이아웃을 균등 확대·축소하며 교차 페이드한다. 필요 없는 쪽 내용은 만들지 않는다.
        private func tween(_ i:Int,at p:CGPoint,width:CGFloat,focus:Double,scale:CGFloat) -> some View {
            let d = diagram
            let small: CGFloat = 140*scale, low: CGFloat = (36+20*focus)*scale
            let cw: CGFloat = small + (width - small)*t, ch: CGFloat = low + (80 - low)*t
            let shrink: CGFloat = scale/1.22 + (1 - scale/1.22)*t // 컴팩트 노드는 1.22배 기준으로 그린 뒤 줄인다
            let line: CGFloat = (live ? 2.5 : 1)*shrink
            let rect = CGRect(x:p.x - cw/2,y:p.y - ch/2,width:cw,height:ch)
            let card = RoundedRectangle(cornerRadius:10*scale + (10 - 10*scale)*t)
            let fadeOut: Double = min(1,max(0,(0.55 - t)/0.35)), fadeIn: Double = min(1,max(0,(t - 0.35)/0.4))
            let glow: Color = t == 1 ? ink.opacity(0.06) : (live ? liveBlue : purple).opacity(0.05 + focus*0.11 + (0.01 - focus*0.11)*t)
            let grow: CGFloat = scale/1.22 + (14/(13*1.22) - scale/1.22)*CGFloat(t) // 컴팩트 이름 글자 크기 → 확장 이름 글자 크기
            return ZStack {
                card.path(in:rect).fill(.white).shadow(color:glow,radius:(3 + 6*focus*(1-t))*shrink,y:2*shrink)
                card.path(in:rect).fill(d.tone(i).opacity(active ? 0.055 : 0))
                card.path(in:rect.insetBy(dx:line/2,dy:line/2)).stroke(live ? liveBlue : d.slate.opacity(0.19),lineWidth:line)
                if t < 1 || !d.expanded { d.node(i,width:140*1.22,focus:focus,scale:1.22*grow,wide:false).opacity(fadeOut).position(p).allowsHitTesting(t < 0.5) }
                if t > 0 || d.expanded { d.node(i,width:width).scaleEffect(min(cw/width,ch/80)).opacity(fadeIn).position(p).allowsHitTesting(t > 0.5) }
            }
        }
    }
    private func link(_ i:Int) -> some View {
        let test = 6-i
        return Button { compare(i) } label: {
            HStack(spacing:5) { Text(label); if current >= i { Image(systemName:"chevron.right").font(.caption2) } }
                .font(.system(size:12,weight:.medium)).foregroundStyle(tone(test)).padding(.horizontal,11).padding(.vertical,6)
                .background(.white,in:Capsule()).overlay(Capsule().stroke(tone(test).opacity(0.22)))
        }.buttonStyle(.plain).disabled(current < i).help(current < i ? "설계를 시작하면 비교할 수 있습니다." : "\(stages[i])와 \(stages[test]) 비교")
    }
    private func detail(_ i:Int) -> String {
        once(\.details) {
        }[i]
    }
    private func node(_ i:Int,width:CGFloat,focus:Double = 0,scale:CGFloat = 1,wide:Bool = true) -> some View {
        let color = tone(i)
        let live = agentStage == i
        let status = state(i)
        let busy = active && status == "진행 중"
        let s: CGFloat = wide ? scale : 1.22, h: CGFloat? = wide ? nil : (36 + 20*focus)*1.22
        let shape = RoundedRectangle(cornerRadius:10*s)
        return Button { if live { openAgent() } else { select(i) } } label: {
            VStack(alignment:wide ? .leading : .center,spacing:5) {
                HStack(spacing:6) {
                    ZStack {
                        Circle().fill(done || active ? color : slate.opacity(0.11))
                        if done { Image(systemName:"checkmark").font(.system(size:10*s,weight:.bold)).foregroundStyle(.white) }
                        else if busy { Image(systemName:"arrow.triangle.2.circlepath").font(.system(size:10*s,weight:.bold)).foregroundStyle(.white) }
                        else { Text("\(i+1)").font(.system(size:11*s,weight:.bold)).foregroundStyle(active ? .white : slate) }
                    }.frame(width:19*s,height:19*s)
                    Text(stages[i]).font(.system(size:wide ? 14 : 13*s,weight:.semibold)).foregroundStyle(live ? liveBlue : chosen ? purple : ink)
                    if wide { Spacer() }
                    if live { Image(systemName:"terminal.fill").foregroundStyle(liveBlue) }
                    else if wide && active && once(\.running,{ f.running }) { ProgressView().progressViewStyle(OrchSpinner()) }
                }
                if wide {
                    Text(detail(i)).font(.system(size:12)).foregroundStyle(slate)
                }
            }.lineLimit(1).padding(.horizontal,12)
            .offset(y:-9*focus*s)
            .frame(width:width,height:wide ? 80 : 56*1.22)
            .overlay {
                if !wide { Text(status).font(.system(size:10*s,weight:.semibold)).foregroundStyle(color).padding(.bottom,8*s).opacity(focus*focus).frame(height:h,alignment:.bottom) }
            }
            .overlay(shape.fill(.clear).frame(height:h).contentShape(shape))
        }.buttonStyle(.plain).scaleEffect(wide ? 1 : scale/1.22).help(live ? "Agent에서 진행 상황 보기" : busy ? "\(stages[i]) · 진행 중" : stages[i]).accessibilityLabel(wide ? "\(stages[i]), \(status), \(detail(i))" : "\(stages[i]), \(status)").accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

// 다이어그램 아래 화면에 붙인다. 배치는 expanded에 따라 한 번에 바뀌고, 보이는 위치는 진행도에 맞춰 변환으로 옮긴다.
// 배치로 옮기면 그 안의 요소마다 프레임별로 위치를 다시 계산한다.
struct DiagramFollower: GeometryEffect {
    let expanded: Bool
    var progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX:0,y:CGFloat(progress - (expanded ? 1 : 0))*Diagram.growth)) }
}

// 확대 상태. Workspace의 @State로 두면 전환할 때마다 Workspace.body 전체가 다시 실행된다.
@Observable final class DiagramState {
    private(set) var expanded = true // 배치
    private(set) var progress = 1.0  // 보이는 진행도(0 = 컴팩트, 1 = 확장)
    // 배치는 애니메이션 없이 한 번에 바꾸고, 보이는 진행도만 애니메이션한다.
    // 한 트랜잭션에서 함께 바꾸면 SwiftUI가 바뀐 배치를 요소마다 따로 애니메이션한다.
    func set(expanded value: Bool, animation: Animation? = nil) {
        expanded = value
        withAnimation(animation) { progress = value ? 1 : 0 }
    }
}
    let state: DiagramState
    let f: Feature
    let selected: Int
    let agentStage: Int?
    let openAgent: () -> Void
    let select: (Int) -> Void
    let compare: (Int) -> Void
    @ViewBuilder let title: Title
    @ViewBuilder let lower: Lower
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                title; Spacer()
                Button { state.set(expanded:!expanded,animation:reduceMotion ? nil : .smooth(duration:0.4)) } label: { Label(expanded ? "축소" : "확대",systemImage:expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            lower.modifier(DiagramFollower(expanded:expanded,progress:state.progress))
        }
    }
}