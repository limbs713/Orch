import SwiftUI
let purple = Color(red:0.38,green:0.32,blue:0.88)
let ink = Color(red:0.13,green:0.15,blue:0.23)
let mist = Color(red:0.965,green:0.969,blue:0.983)
let green = Color(red:0.05,green:0.55,blue:0.41)
let key = "orch.demo.features.v1"
let gatesKey = "orch.gates.v1", sourceStartKey = "orch.env.sourceStart"
func savedGates(_ value:Any?) -> [Bool] { (value as? [Bool]).flatMap { $0.count == 3 ? $0 : nil } ?? [true,true,true] }
// 이미 지나간 단계와, 설정을 바꾸지 않은 단계의 승인 대기는 그대로 둡니다.
func applying(_ gates:[Bool], from old:[Bool], to items:[Feature]) -> [Feature] {
    items.map { f in var f = f; f.gates = applying(gates,from:old,to:f.gates,step:f.step)
        for i in (f.groups ?? []).indices { if let own = f.groups![i].state { f.groups![i].state!.gates = applying(gates,from:old,to:own.gates ?? f.gates,step:own.step ?? 0) } }
        return f }
}
// 스토리의 값은 나중에 만드는 태스크가 이어받으므로 지나간 단계가 없습니다.
func applying(_ gates:[Bool], from old:[Bool], to own:[Bool], step:Int = 0) -> [Bool] {
    own.indices.map { $0 >= step && $0 < gates.count && gates[$0] != old[$0] ? gates[$0] : own[$0] }
}
func startFolder(_ saved:String?, home:String) -> String {
    let path = ((saved ?? "") as NSString).expandingTildeInPath; var folder: ObjCBool = false
    return path.hasPrefix("/") && FileManager.default.fileExists(atPath:path,isDirectory:&folder) && folder.boolValue ? path : home
}
// 프로젝트별 폴더의 펼침 상태. 저장한 값이 없으면 진행 중만 펼칩니다.
typealias FolderState = [String:[String:Bool]]
let foldersKey = "orch.folders.v1"
func savedFolders(_ value:Any?) -> FolderState { value as? FolderState ?? [:] }
func isOpen(_ state:FolderState,_ project:String,_ folder:StoryFolder) -> Bool { state[project]?[folder.rawValue] ?? (folder == .active) }
// 프로젝트 자체의 펼침 상태. StoryFolder의 case 이름과 겹치지 않아야 합니다.
let projectOpenKey = "project"
func isOpen(_ state:FolderState,_ project:String) -> Bool { state[project]?[projectOpenKey] ?? true }
// 스토리의 태스크 목록의 펼침 상태. 저장한 값이 없으면 진행 중인 스토리만 펼칩니다.
func isOpen(_ state:FolderState,_ project:String,_ story:UUID,_ folder:StoryFolder) -> Bool { state[project]?[story.uuidString] ?? (folder == .active) }
func moving(_ state:FolderState,_ project:String,to name:String?) -> FolderState {
    var state = state; let value = state.removeValue(forKey:project)
    if let name { state[name] = value }
    return state
}
// 새로 추가되거나 다른 폴더로 옮겨진 스토리의 new에서의 위치. 추가와 삭제가 함께 일어나도 구분하도록 id로 비교합니다.
func relocated(_ old:[StoryLine],_ new:[StoryLine]) -> [Int] {
    new.indices.filter { i in
        if let same = old.first(where:{ $0.id != nil && $0.id == new[i].id }) { return same.folder != new[i].folder }
        guard old.indices.contains(i) else { return true }
        // 실행한 적이 없는 예전 스토리에는 id가 없고 처음 실행할 때 생기므로 위치로 비교합니다. 삭제하면 뒤의 위치가 밀리므로 비교하지 않습니다.
        guard old[i].id == nil else { return new[i].id != nil }
        return new.count >= old.count && old[i].folder != new[i].folder
    }
}
func pill(_ str:String,_ color:Color) -> some View {
    Text(str).font(.system(size:11,weight:.semibold)).foregroundStyle(color).padding(.horizontal,9).padding(.vertical,4).background(color.opacity(0.1),in:Capsule())
}
/// 폭에 맞춰 줄바꿈하는 배지 묶음. 요구사항 번호처럼 길이가 비슷한 짧은 값에 쓴다.
func pills(_ labels:[String],_ color:Color) -> some View {
    LazyVGrid(columns:[GridItem(.adaptive(minimum:78),spacing:6,alignment:.leading)],alignment:.leading,spacing:6) { ForEach(labels,id:\.self) { pill($0,color).fixedSize() } }
}
struct OrchButton: ButtonStyle {
    enum Kind { case regular, primary, danger }
    let kind:Kind, small:Bool
    @Environment(\.isEnabled) private var enabled
    init(_ kind:Kind = .regular,small:Bool = false) { self.kind = kind; self.small = small }
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:small ? 12 : 13,weight:.semibold))
            .foregroundStyle(kind == .primary ? Color.white : kind == .danger ? Color.red : ink)
            .padding(.horizontal,small ? 10 : 14).frame(minHeight:small ? 28 : 35)
            .background(kind == .primary ? purple : kind == .regular ? .white : .clear,in:RoundedRectangle(cornerRadius:small ? 7 : 9))
            .overlay(RoundedRectangle(cornerRadius:small ? 7 : 9).strokeBorder(kind == .regular ? ink.opacity(0.19) : .clear))
            .contentShape(Rectangle()).opacity(!enabled ? 0.45 : configuration.isPressed ? 0.68 : 1)
    }
}
struct OrchInput: View {
    let hint:String
    @Binding var text:String
    var axis = Axis.horizontal, lineLimit = 1...1, secure = false, small = false, autofocus = false
    @FocusState private var focused:Bool
    @Environment(\.isEnabled) private var enabled
    var body:some View {
        Group { if secure { SecureField(hint,text:$text) } else { TextField(hint,text:$text,axis:axis).lineLimit(lineLimit) } }
            .textFieldStyle(.plain).focused($focused).focusEffectDisabled()
            .font(.system(size:small ? 13 : 14)).accessibilityLabel(hint).padding(.horizontal,small ? 8 : 12).padding(.vertical,axis == .vertical ? 10 : 0).frame(minHeight:small ? 28 : 38)
            .background(.white,in:RoundedRectangle(cornerRadius:small ? 7 : 9))
            .overlay(RoundedRectangle(cornerRadius:small ? 7 : 9).strokeBorder(focused ? purple : ink.opacity(0.22),lineWidth:focused ? 1.5 : 1)).opacity(enabled ? 1 : 0.45)
            .task { if autofocus { focused = true } }   // onAppear는 포커스를 가진 다른 입력란이 함께 사라질 때 포커스를 주지 못한다.
    }
}
struct OrchToggle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration) -> some View {
        Button { withAnimation(.easeOut(duration:0.15)) { configuration.isOn.toggle() } } label: {
            HStack(spacing:12) {
                configuration.label.font(.system(size:14)).foregroundStyle(ink); Spacer(minLength:0)
                Capsule().fill(configuration.isOn ? purple : ink.opacity(0.2)).frame(width:34,height:20)
                    .overlay(alignment:configuration.isOn ? .trailing : .leading) { Circle().fill(.white).shadow(color:ink.opacity(0.25),radius:1,y:0.5).padding(2) }
            }.contentShape(Rectangle()).opacity(enabled ? 1 : 0.45)
        }.buttonStyle(.plain).accessibilityElement(children:.combine).accessibilityAddTraits(.isToggle).accessibilityValue(configuration.isOn ? "켬" : "끔")
    }
}
struct OrchSelect<T:Hashable>: View {
    let title:String
    @Binding var selection:T
    let options:[(T,String)]
    @State private var open = false
    @State private var cursor = 0
    @FocusState private var focused:Bool
    @Environment(\.isEnabled) private var enabled
    init(_ title:String,selection:Binding<T>,options:[(T,String)]) { self.title = title; _selection = selection; self.options = options }
    var body:some View {
        let current = options.first { $0.0 == selection }?.1 ?? title
        Button { open = true } label: {
            HStack(spacing:8) { Text(current).lineLimit(1); Spacer(minLength:0); Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold)) }
                .font(.system(size:14)).foregroundStyle(ink).padding(.horizontal,12).frame(maxWidth:.infinity,minHeight:38)
                .background(.white,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(open ? purple : ink.opacity(0.22),lineWidth:open ? 1.5 : 1))
                .contentShape(Rectangle()).opacity(enabled ? 1 : 0.45)
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(current)
            .popover(isPresented:$open,arrowEdge:.bottom) { list }
    }
    private var list:some View {
        VStack(spacing:0) {
            ForEach(options.indices,id:\.self) { i in
                let selected = options[i].0 == selection
                Button { choose(i) } label: {
                    HStack { Text(options[i].1).lineLimit(1); Spacer(); if selected { Image(systemName:"checkmark").foregroundStyle(purple) } }
                        .padding(.horizontal,10).frame(height:32).contentShape(Rectangle())
                        .background(selected ? purple.opacity(0.12) : cursor == i ? mist : .clear,in:RoundedRectangle(cornerRadius:6))
                }.buttonStyle(.plain).onHover { if $0 { cursor = i } }
            }
        }.padding(6).frame(minWidth:170).fixedSize().foregroundStyle(ink).background(.white)
            .focusable().focused($focused).focusEffectDisabled()
            .onAppear { cursor = options.firstIndex { $0.0 == selection } ?? 0; focused = true }
            .onKeyPress(.downArrow) { cursor = min(options.count-1,cursor+1); return .handled }
            .onKeyPress(.upArrow) { cursor = max(0,cursor-1); return .handled }
            .onKeyPress(.return) { if options.indices.contains(cursor) { choose(cursor) }; return .handled }
            .onKeyPress(.escape) { open = false; return .handled }
    }
    private func choose(_ i:Int) { open = false; selection = options[i].0 }
}
struct OrchSegment<T:Hashable>: View {
    @Binding var selection:T
    let options:[(T,String)]
    @Environment(\.isEnabled) private var enabled
    var body:some View {
        HStack(spacing:2) {
            ForEach(options.indices,id:\.self) { i in
                let selected = options[i].0 == selection
                Button { selection = options[i].0 } label: {
                    Text(options[i].1).font(.system(size:13,weight:.semibold)).foregroundStyle(selected ? purple : ink.opacity(0.7)).lineLimit(1)
                        .frame(maxWidth:.infinity,minHeight:29).background(selected ? Color.white : .clear,in:RoundedRectangle(cornerRadius:7))
                        .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(selected ? ink.opacity(0.14) : .clear)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(3).background(mist,in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(ink.opacity(0.1))).opacity(enabled ? 1 : 0.45)
    }
}
struct OrchDisclosure: DisclosureGroupStyle {
    var indent = CGFloat(20)
    func makeBody(configuration:Configuration) -> some View { Content(configuration:configuration,indent:indent,open:configuration.isExpanded) }
    // LazyVStack이 스크롤 중에 만든 행에서는 펼침 값이 바뀌어도 makeBody가 다시 실행되지 않아(macOS 15.6) 이 뷰가 펼침 상태를 직접 가진다.
    private struct Content: View {
        let configuration:Configuration
        let indent:CGFloat
        @State var open:Bool
        var body:some View {
            VStack(alignment:.leading,spacing:8) {
                Button { withAnimation(.easeOut(duration:0.15)) { open.toggle(); configuration.isExpanded = open } } label: {
                    HStack(spacing:8) {
                        Image(systemName:open ? "chevron.down" : "chevron.right").font(.system(size:10,weight:.semibold)).frame(width:12)
                        configuration.label; Spacer(minLength:0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(open ? "펼침" : "접힘")
                if open { configuration.content.padding(.leading,indent) }
            }.onChange(of:configuration.isExpanded) { open = $1 }
        }
    }
}
struct OrchSpinner: ProgressViewStyle {
    func makeBody(configuration:Configuration) -> some View {
        HStack(spacing:8) {
            TimelineView(.animation) { context in
                Circle().trim(from:0,to:0.7).stroke(purple,style:StrokeStyle(lineWidth:2,lineCap:.round))
                    .background(Circle().stroke(purple.opacity(0.15),lineWidth:2))
                    .rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:0.9) / 0.9 * 360))
            }.frame(width:14,height:14).padding(1).accessibilityLabel("진행 중")
            configuration.label
        }
    }
}
// 작업 중이면 동그라미만 1.2초 주기로 깜빡입니다. 그 밖에는 타이머가 없습니다.
struct StoryDot: View {
    let state:StoryState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var color: Color {
        switch state {
        case .working: liveBlue
        case .done: .gray
        case .attention: .red
        case .review: purple
        case .asking, .waiting, .held: amber
        }
    }
    var body: some View {
        Group {
            if state == .held { Circle().strokeBorder(color,lineWidth:1.5) }
            else if state == .working && !reduceMotion {
                TimelineView(.animation(minimumInterval:1.0/30)) { context in
                    Circle().fill(color).opacity(0.65 + 0.35 * cos(context.date.timeIntervalSinceReferenceDate / 1.2 * 2 * .pi))
                }
            } else { Circle().fill(color) }
        }.frame(width:7,height:7)
    }
}
/// 단계의 진행 정도를 보여 주는 막대. 지난 단계는 초록색이고 지금 단계(current)는 color이다.
struct OrchSteps: View {
    let names:[String], current:Int, color:Color
    var body: some View {
        HStack(spacing:3) {
            ForEach(names.indices,id:\.self) { i in
                VStack(spacing:4) {
                    Capsule().fill(i < current ? green : i == current ? color : ink.opacity(0.12)).frame(height:5)
                    Text(names[i]).font(.system(size:10,weight:i > current ? .regular : .semibold)).foregroundStyle(i < current ? green : i == current ? color : .secondary).lineLimit(1).fixedSize()
                }.frame(maxWidth:.infinity)
            }
        }.accessibilityElement(children:.ignore).accessibilityLabel(names.indices.contains(current) ? "\(current + 1)/\(names.count)단계 \(names[current])" : "모든 단계 완료")
    }
}
/// 목록의 줄에서 이름을 고치는 입력란. Enter는 저장이고 Esc는 취소(nil)이다.
struct RenameField: View {
    let hint:String
    @State private var text:String
    let done:(String?) -> Void
    init(_ hint:String,text:String,done:@escaping (String?) -> Void) { self.hint = hint; _text = State(initialValue:text); self.done = done }
    var body:some View {
        OrchInput(hint:hint,text:$text,small:true,autofocus:true).onSubmit { done(text) }.onExitCommand { done(nil) }.help("Enter를 누르면 저장하고 Esc를 누르면 취소합니다.")
    }
}
struct OrchMenu<Content:View>: View {
    let title:String
    @ViewBuilder let content:() -> Content
    @State private var open = false
    init(_ title:String,@ViewBuilder content:@escaping () -> Content) { self.title = title; self.content = content }
    var body:some View {
        Button { open = true } label: { HStack(spacing:6) { Text(title); Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold)) } }
            .buttonStyle(OrchButton())
            .popover(isPresented:$open,arrowEdge:.bottom) {
                VStack(alignment:.leading,spacing:0) { content() }.buttonStyle(OrchMenuItem { open = false })
                    .padding(6).frame(minWidth:180).fixedSize().foregroundStyle(ink).background(.white)
            }
    }
}
private struct OrchMenuItem: PrimitiveButtonStyle {
    let close:() -> Void
    func makeBody(configuration:Configuration) -> some View { OrchMenuRow(configuration:configuration,close:close) }
}
private struct OrchMenuRow: View {
    let configuration:PrimitiveButtonStyleConfiguration, close:() -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body:some View {
        Button { close(); configuration.trigger() } label: {
            configuration.label.font(.system(size:14)).padding(.horizontal,10).frame(maxWidth:.infinity,minHeight:32,alignment:.leading).contentShape(Rectangle())
                .background(hover && enabled ? mist : .clear,in:RoundedRectangle(cornerRadius:6)).opacity(enabled ? 1 : 0.45)
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}
// 닫으면 호출한 쪽이 대상 값을 비울 수 있으므로 동작을 먼저 실행한다.
private struct OrchConfirm: ViewModifier {
    let title:String
    @Binding var isPresented:Bool
    let message, confirm:String, cancel:String?, role:OrchButton.Kind, keys:Bool, action:() -> Void
    func body(content:Content) -> some View {
        content.disabled(isPresented).overlay {
            if isPresented {
                ZStack {
                    ink.opacity(0.26).ignoresSafeArea()
                    VStack(alignment:.leading,spacing:20) {
                        Text(title).font(.title2.bold())
                        if !message.isEmpty { Text(message).lineSpacing(4).fixedSize(horizontal:false,vertical:true) }
                        HStack(spacing:10) {
                            Spacer()
                            if let cancel { Button(cancel) { isPresented = false }.buttonStyle(OrchButton()).keyboardShortcut(keys ? .cancelAction : nil) }
                            if role == .danger || !keys { Button(confirm) { action(); isPresented = false }.buttonStyle(OrchButton(role)) }
                            else { Button(confirm) { action(); isPresented = false }.buttonStyle(OrchButton(role)).keyboardShortcut(.defaultAction) }
                        }
                    }.padding(28).frame(width:460).foregroundStyle(ink)
                        .background { RoundedRectangle(cornerRadius:20).fill(.white).shadow(color:ink.opacity(0.16),radius:28,y:12) }
                        .accessibilityAddTraits(.isModal)
                }
            }
        }
    }
}
extension View {
    /// keys는 Return 키로 확인하고 Esc 키로 취소할 수 있는지를 나타낸다. 작업이 끝난 뒤에 갑자기 나타나는 확인 창에서는 입력하던 키가 선택으로 처리되지 않게 끈다.
    func orchConfirm(_ title:String,isPresented:Binding<Bool>,message:String = "",confirm:String = "확인",cancel:String? = "취소",role:OrchButton.Kind = .primary,keys:Bool = true,action:@escaping () -> Void = {}) -> some View {
        modifier(OrchConfirm(title:title,isPresented:isPresented,message:message,confirm:confirm,cancel:cancel,role:role,keys:keys,action:action))
    }
}
/// ⌃⌘F인지. 한글 입력 중에도 같은 키로 보도록 글자 대신 키의 번호(3)로 비교한다.
func togglesFullScreen(_ event:NSEvent) -> Bool { event.keyCode == 3 && !event.isARepeat && event.modifierFlags.intersection([.command,.control,.option,.shift]) == [.command,.control] }
#if !CHECK
@main enum OrchEntry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.count == 3 && args[1] == "--orch-worker" { AnalysisJob.worker(args[2]); return }
        if args.count == 3 && args[1] == "--orch-hook" { exit(Command.hook(args[2])) }
        Orch.main()
    }
}
struct Orch: App {
    init() {
        Notifier.shared.start()
        // SwiftUI가 만든 메뉴에는 전체 화면 항목이 없어 단축키가 동작하지 않는다. 글을 입력하는 중이거나 창 위에 시트가 있어도 받도록 메뉴 대신 여기에서 처리한다.
        NSEvent.addLocalMonitorForEvents(matching:.keyDown) { event in
            guard togglesFullScreen(event), let window = NSApp.mainWindow ?? NSApp.keyWindow else { return event }
            (window.sheetParent ?? window).toggleFullScreen(nil); return nil
        }
    }
    var body: some Scene {
        Window("Orch", id:"main") { Workspace().preferredColorScheme(.light).tint(purple) }
            .defaultSize(width:1180,height:810).windowStyle(.hiddenTitleBar)
    }
}
#endif
struct Workspace: View {
    private static let whale = Bundle.main.url(forResource:"Orch",withExtension:"icns").flatMap { NSImage(contentsOf:$0) }
    @State var instructions: [UUID:String] = [:]
    @State var showAgents = false { didSet { if showAgents { if !oldValue { viewedStory = openStory }; openStory = nil } } }
    @State var openStory: UUID?   // 열려 있는 스토리 화면. 태스크나 다른 화면을 열면 비운다.
    @State var viewedStory: UUID?   // Agent 화면을 열기 직전에 보고 있던 스토리 화면. 태스크를 보고 있었으면 nil이다.
    @State var storyFolders = [String]()   // 열려 있는 스토리의 프로젝트에 연결된 저장소의 경로
    @State var session: UUID?
    @State var jobs: [UUID:AnalysisJob] = [:]
    @State var tasks: [UUID:Task<Void,Never>] = [:]
    @State var outputs: [UUID:String] = [:]
    @State var helps: [UUID:HelpRun] = [:]   // 실행 중이거나 순서를 기다리는 질문 설명. 키는 작업 번호이고, 진행 상황은 outputs에 같은 키로 넣는다.
    @State var requests: [UUID:[Command.Record]] = [:]   // 실행 중인 작업의 번호별로 답을 기다리는 명령. checkNotices()가 1초마다 확인한다.
    @State var waiting: [UUID] = []   // 동시에 실행하는 수를 넘어 순서를 기다리는 작업. jobs나 helps에도 들어 있다.
    @State var openWaits = Set<AnyHashable>()   // Agent 화면에서 대기 중인 작업을 펼친 묶음. 진행 과정을 보고 돌아와도 그대로이다.
    @State var testing: [UUID:Bool] = [:]   // 실행하는 테스트 명령. 값은 시작했는지이고, 자동으로 실행하는 테스트는 자리가 날 때까지 false이다.
    @State var preparing = Set<UUID>()   // 작업 폴더를 준비하는 태스크
    @State var paneError = ""
    @State var designNotices: [UUID:String] = [:]   // 스토리마다 마지막으로 디자인 근거를 찾은 결과. 저장하지 않는다.
    @State var settingsProject = ""
    @State var editIndex = 0
    @State var cause = 0
    @State var returning: Set<UUID>?   // 실패 원인을 분류하면서 직접 고른 기능. 고르기 전에는 nil이다.
    @State var items = restore([Feature].self,key:key).value ?? []
    @State var stories = restore([Story].self,key:storiesKey).value ?? []
    @State var unread = unreadNotices()
    @State var index = 0
    @State var group: UUID?   // 태스크 화면에서 고른 기능
    @State var selected = 1
    @State var tab = 0
    @State var modal = ""
    @State var page = ""   // 설정 화면을 열 때 처음 보여 줄 항목
    @State var archiving = Set<UUID>()
    @State var vaultSaves = [String:Int]()   // 프로젝트별로 Obsidian에 저장한 횟수
    @State var vaultLink = VaultLink.saved
    @State var documents = [String:VaultList]()
    @State var note = ""
    @State var testNote = ""
    @State var reworkError = ""   // 적용하기 직전에 작업 폴더를 확인해서 리뷰 의견을 반영하지 않은 이유
    @State var stage = DiagramState()
    @State var pair = 0
    @State var hovered: AnyHashable?   // 사이드바의 줄. 태스크와 기존 스토리는 위치, 나눈 스토리는 id이다.
    @State var asking: Asking?   // 확인 창에서 묻고 있는 것
    @State var cleaning: Task<Void,Never>?   // 삭제한 항목의 작업 폴더와 브랜치를 지우는 작업. 여러 번 삭제하면 차례로 이어진다.
    @State var leftovers = [String]()   // 삭제한 항목의 작업 폴더나 브랜치 가운데 지우지 못한 것의 안내
    @State var renaming: AnyHashable?
    @State var mergeRun = MergeRun()
    @State var reviews = ReviewStore()
    @State var folders = savedFolders(UserDefaults.standard.object(forKey:foldersKey))
    /// 화면에 보이는 태스크. 기능을 골랐으면 그 기능만 잘라 낸 것이다. 요구사항과 결정할 사항은 기능으로 나누지 않으므로 요구사항 단계와 변경 검토에서는 언제나 태스크 전체이다.
    var f: Feature { items.indices.contains(index) ? (selected == 0 || modal == "요구사항 변경 검토" ? nil : group.flatMap { items[index].slice($0) }) ?? items[index] : Feature(project:projects.first ?? "",title:"",spec:"",endpoint:"",expected:"") }
    var openedStory: Story? { openStory.flatMap { stories[$0] } }
    /// 태스크나 기존 스토리의 화면을 보고 있는지
    var showsWork: Bool { !showAgents && openedStory == nil }
    var locked: Bool { !unread.isEmpty }
    var projects: [String] { (items.map(\.project) + ProjectConfig.names + stories.map(\.project)).reduce(into:[]) { if !$0.contains($1) { $0.append($1) } } }
    func save() { if !locked { store(items,stories) } }
    /// 불러온 내용으로 이어서 시작한다. 잠겨 있으면 작업을 시작할 수 없으므로 잠금을 푼 뒤에 부른다.
    func resume() {
        stories = stories.restored(from:items)
        for i in items.indices {
            resumeAgent(i)
            if jobs[items[i].workID] == nil && items[i].analysisState == "분석 중" {
                items[i].analysisState = "중단됨"; items[i].analysisError = "이전 분석이 중단됐습니다. 다시 시작해 주세요."
            }
        }
        resumeSplits(); resumeHelps()
    }
    /// 태스크나 기존 스토리를 연다. story를 넘기면 그 스토리의 화면을 연다. 첫 스토리를 나누는 중이라 태스크가 하나도 없으면 스토리 화면을 연다.
    /// 기능별로 진행하는 태스크이면 고른 기능을 유지하고, 다른 태스크를 열면 첫 기능을 고른다.
    func focus(_ i:Int,story:UUID? = nil,group next:UUID? = nil) {
        if items.indices.contains(i) { group = next ?? (i == index && group.flatMap { items[i].slice($0) } != nil ? group : (items[i].groups ?? []).first { items[i].slice($0.id) != nil }?.id) }
        showAgents = false; openStory = story ?? (items.isEmpty ? stories.last?.id : nil); index = i; let shown = items.indices.contains(i) ? group.flatMap { items[i].slice($0) } ?? items[i] : nil; selected = shown.map { $0.passedUnit ? 4 : $0.step } ?? 0; tab = 0 }
    func show(_ name:String,page:String = "") { note = ""; testNote = ""; reworkError = ""; returning = nil; self.page = page; modal = name }
    var body: some View {
        HStack(spacing:0) {
            sidebar.frame(width:224).background(mist)
            Divider()
            if showAgents { agentBoard } else if let story = openedStory { storyScreen(story) } else if items.isEmpty {
                VStack(spacing:16) {
                    if projects.isEmpty {
                        Text("첫 프로젝트를 추가해 주세요.").font(.title2.bold())
                        Button("프로젝트 추가") { settingsProject = ""; show("프로젝트 설정") }.buttonStyle(OrchButton(.primary)).disabled(locked)
                    } else {
                        Text("첫 스토리를 등록해 주세요.").font(.title2.bold())
                        Button("새 스토리") { settingsProject = projects.first ?? ""; show("새 스토리") }.buttonStyle(OrchButton(.primary)).disabled(locked)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
            VStack(spacing:0) {
                HStack {
                    Text(f.project).foregroundStyle(.secondary); Text("/").foregroundStyle(.tertiary)
                    if let part = f.part {
                        Button { focus(index,story:part.story) } label: { Text(part.storyTitle).foregroundStyle(.secondary).lineLimit(1).contentShape(Rectangle()) }
                            .buttonStyle(.plain).disabled(stories[part.story] == nil).help("\(part.storyTitle) 스토리 보기")
                        Text("/").foregroundStyle(.tertiary)
                    }
                    Text(f.title).bold().lineLimit(1).help(f.title).layoutPriority(f.part == nil ? 0 : 1); Spacer()
                    OrchMenu("작업 기록") {
                        Button("버전 비교") { show("버전 비교") }
                        Button("변경 파일과 Diff") { show("변경 내역") }.disabled(f.workPath == nil)
                        Button("실행 기록과 사용량") { show("실행 기록") }
                        Button("문서 갱신") { syncDocuments(index) }.disabled(locked || f.workPath == nil || tasks[f.workID] != nil)
                    }
                    ExportButton(f:f)
                    Button { show("설정") } label: { Label("설정",systemImage:"gearshape") }
                }.padding(.horizontal,26).frame(height:54)
                Divider()
                ScrollView {
                    DiagramSection(state:stage,f:f,selected:selected,agentStage:jobs[f.workID].flatMap { $0.designs == true ? nil : $0.stage },openAgent:{ showAgents = true },select:{ selected = $0; tab = 0 },compare:{ pair = $0; show("설계와 테스트 비교") },reviewComments:reviewComments,queued:queued(f.workID)) { taskTitle } note: { taskNotes } lower: {
                        VStack(alignment:.leading,spacing:16) {
                        HStack {
                            Text("0\(selected+1)").font(.headline).foregroundStyle(purple)
                            Text(stages[selected]).font(.title2.bold()); Spacer()
                            if selected == 0 {
                                OrchSegment(selection:$tab,options:[(0,"분석 결과"),(1,"기능 요구사항"),(5,"비기능 요구사항"),(2,"사용자 시나리오"),(6,"결정할 사항"),(3,"원문"),(4,"검토 이력")]).frame(maxWidth:720)
                            } else { OrchSegment(selection:$tab,options:pages.indices.map { ($0,pages[$0]) }).frame(maxWidth:selected == 1 ? 600 : selected == 7 ? 300 : 475) }
                        }
                        VStack(alignment:.leading,spacing:14) {
                            if let error = f.docsError { Text("문서 갱신 실패 · " + error).foregroundStyle(.red) }
                            if tab == 0, let found = f.vaultReferences?[selected] { ReferencedDocuments(references:found,project:f.project) }
                            Group { if selected == 0 { review(tab) } else { stageContent } }.disabled(tasks[f.workID] != nil && ![0,7].contains(selected))                        }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(20).panel().id("\(f.workID?.uuidString ?? String(index))-\(selected)-\(tab)")
                        }
                    }.padding(26)
                }
                Divider(); footer.padding(.horizontal,26).padding(.vertical,8).frame(minHeight:66)
            }.background(Color.white)
            }
        }.foregroundStyle(ink).buttonStyle(OrchButton()).frame(minWidth:1000,minHeight:660)
        .disabled(modal == "프로젝트 설정")
        .overlay {
            if modal == "프로젝트 설정" {
                ZStack { ink.opacity(0.26).ignoresSafeArea(); projectManager }
            }
        }
        .orchConfirm(question?.title ?? "",isPresented:Binding(get:{ asking != nil },set:{ if !$0 { asking = nil } }),
            message:question?.message ?? "",confirm:question?.confirm ?? "확인",role:question?.role ?? .primary) { confirmed() }
        // 안내가 길면 버튼이 창 밖으로 나가므로 한 번에 2개까지만 보여 주고, 확인하면 보여 준 것만 지워서 나머지를 이어서 보여 준다.
        .orchConfirm("지우지 못한 작업 폴더나 브랜치가 있습니다",isPresented:Binding(get:{ asking == nil && !leftovers.isEmpty },set:{ [shown = min(leftovers.count,2)] in if !$0 { leftovers.removeFirst(min(shown,leftovers.count)) } }),
            message:leftovers.prefix(2).joined(separator:"\n\n"),cancel:nil,keys:false)
        .modifier(VaultFolderWatch())
        .sheet(isPresented:Binding(get:{ !modal.isEmpty && modal != "프로젝트 설정" },set:{ if !$0 && modal != "프로젝트 설정" { modal = "" } })) {
            Group {
            if modal == "설정" {
                appSettings(page.isEmpty ? "단계별 설정" : page) { modal = "" }
            } else if modal == "변경 내역" { changesView
            } else if modal == "버전 비교" { versionView
            } else if modal == "실행 기록" { activityView
            } else if modal == "달라진 API" { apiChangesView
            } else if modal == "태스크 추가" { addTaskView
            } else if modal == "준비된 것 승인" { approvalView
            } else if modal == "새 스토리" {
                NewFeature(project:settingsProject.isEmpty ? f.project : settingsProject, number:items.count+1, refreshFolders:{ await refreshFolders($0); AnalysisQueue.shared.add(AnalysisQueue.shared.pending(ProjectConfig.load($0))) }, openSettings:{ settingsProject = $0; show("프로젝트 설정") }) { feature in
                    if ProjectConfig.load(feature.project).splitNotice == nil { items.append(feature); focus(items.count-1); save(); modal = ""; startAnalysis(index); return }
                    // 저장소가 2개 이상이면 스토리만 만든다. 나누기는 2초 반복이 시작한다.
                    let story = Story(project:feature.project,title:feature.title,spec:feature.spec,source:feature.source,gates:feature.gates,isModification:feature.isModification,history:feature.history)
                    stories.append(story); focus(index,story:story.id); save(); modal = ""
                }
            } else if modal == "설계 편집" {
                PlanEditor(plan:f.plans[editIndex],stage:f.step) { updated in
                    change { $0.saveEdit(updated,at:editIndex) }
                    save(); syncDocuments(index); modal = ""
                }
            } else if modal == "요구사항 변경 검토" { amendmentReview
            } else if modal == "디자인 화면 추가" { designPicker
            } else if modal == "요구사항 작성" {
                DraftReview(feature:f,running:runningBlock) { saveDraft($0,opened:$1) }
            } else { sheet }
            }.buttonStyle(OrchButton())
        }
        .onChange(of:folders) { UserDefaults.standard.set(folders,forKey:foldersKey) }
        .onChange(of:storyLines(items,stories)) { old,new in
            let moved = relocated(old,new)
            if new.count < old.count || moved.contains(where:{ new[$0].key == renaming }) { renaming = nil }   // 삭제로 번호가 밀리거나 고치는 스토리가 다른 폴더로 옮겨지면 편집을 끝냅니다.
            // 자동으로 완료되거나 되돌아간 스토리는 지금 보고 있을 때만 펼칩니다. 직접 옮기는 스토리는 항상 선택된 스토리입니다.
            for i in moved {
                let line = new[i], added = line.id.map { id in !old.contains { $0.id == id } } ?? !old.indices.contains(i)
                let work = openStory == nil && line.items.contains(index)
                guard added || work || line.split && line.id == openStory else { continue }
                folders[line.project,default:[:]].merge([projectOpenKey:true,line.folder.rawValue:true]) { $1 }
                if work && line.split, let id = line.id { folders[line.project]?[id.uuidString] = true }   // 완료한 스토리는 접혀 있어서 보고 있는 태스크가 목록에서 사라진다.
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:VaultLink.changed)) { _ in vaultLink = VaultLink.saved }
        .onChange(of:completions(items)) { old,new in for (id,date) in new where old[id] != date { archive(id) } }
        .onAppear {
            if let whale = Self.whale { NSApplication.shared.applicationIconImage = whale }
            for i in items.indices {
                items[i].restoreProgress()
                items[i].recoverTestFiles(); items[i].restoreProgress()
            }
            if !locked { ProjectConfig.nameVaults(); resume() }
            save()
            if !locked { let kept = Set(items.flatMap(\.pendingJobs) + stories.compactMap(\.pendingJob) + items.pendingHelps.map(\.job)); Worktree.clean(keeping:kept); AnalysisJob.clean(keeping:kept)
                // 요구사항이 있는 스토리가 없으면 설정이 없어져서 빈 목록으로 다시 시작한 것일 수 있다. 근거로만 쓰는 이미지를 지우지 않는다.
                if items.contains(where:{ $0.drafted != nil }) { DesignStore.shared.sweep(items:items,backups:UserDefaults.standard.dictionaryRepresentation().filter { $0.key.hasPrefix(key + ".backup.") }.compactMap { $0.value as? Data }) } }
            if let notice = unread.first { modal = notice }
            focus(index)
        }
        .modifier(MergeWatch { checkMerges() })
        .modifier(NoticeWatch(check:{ checkNotices(); checkGoal() },open:{ openNotice() }))
        .task {
            do { try await AgentPanes.shared.prepare() } catch { paneError = error.localizedDescription }
            while !Task.isCancelled {
                // 기다리는 동안 위치가 바뀔 수 있어 workID로 기억한다. 실행한 적이 없는 예전 스토리의 workID는 nil이다.
                let active = items.indices.filter { canAdvance($0) && undisturbed }.map { items[$0].workID }
                let ready = undisturbed ? items.indices.flatMap { i in (items[i].grouped ? items[i].groups ?? [] : []).filter { canAdvance(i,group:$0.id) }.map { (i,$0.id) } } : []
                do { try await Task.sleep(for:.seconds(2)) } catch { return }
                for i in items.indices where active.contains(items[i].workID) && canAdvance(i) && undisturbed {
                    advance(i)
                }
                for (i,id) in ready where items.indices.contains(i) && canAdvance(i,group:id) && undisturbed { advance(i,group:id) }
                // 요청한 작업을 이어서 하는 것이므로 창이 열려 있어도 시작한다.
                for i in items.released { startAnalysis(i) }
                for (i,id) in items.releasedGroups { startAnalysis(i,group:id) }
                for i in items.indices { startBuild(i) }
                splitNew()
            }
        }
    }
    /// 앱 설정 화면. category는 처음 보여 줄 항목이다.
    func appSettings(_ category:String,close:@escaping () -> Void) -> some View {
        AgentSettings(close:close, featuresLocked:locked, category:category) { value in
            let old = savedGates(UserDefaults.standard.array(forKey:gatesKey))
            UserDefaults.standard.set(value,forKey:gatesKey); items = applying(value,from:old,to:items)
            for i in stories.indices { stories[i].gates = applying(value,from:old,to:stories[i].gates) }
            save()
        }
    }
    func badge(_ str:String,_ color:Color) -> some View { pill(str,color) }
    /// 태스크나 기존 스토리 화면의 제목과 상태
    @ViewBuilder var taskTitle: some View {
        Text(f.title).font(.system(size:25,weight:.bold)).lineLimit(2).textSelection(.enabled).help(f.title); badge(tasks[f.workID] == nil ? f.passedUnit ? "단위 테스트 통과" : f.status : queued(f.workID) ? "순서 대기" : "실행 중", f.failed ? .red : f.completedAt != nil || f.passedUnit ? green : f.waiting ? amber : purple)
        if f.step < 7, let check = f.mergeCheck, check.state == .merged { badge(check.summary,green).help(check.checkedAt) }
    }
    var sidebar: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:9) {
                if let whale = Self.whale {
                    Image(nsImage:whale).resizable().frame(width:36,height:36)
                        .padding(.horizontal,-3).accessibilityHidden(true)
                }
                Text("Orch").font(.title.bold())
            }.padding(.top,16)
            Divider()
            HStack { Text("프로젝트").font(.caption.bold()).foregroundStyle(.secondary); Spacer()
                Button { settingsProject = ""; show("프로젝트 설정") } label: { Image(systemName:"folder.badge.plus") }.buttonStyle(.plain).help("프로젝트 추가")
            }
            ScrollView {
                VStack(alignment:.leading,spacing:5) {
                    ForEach(projects,id:\.self) { p in
                        HStack {
                            Button { withAnimation(.easeOut(duration:0.15)) { folders[p,default:[:]][projectOpenKey] = !isOpen(folders,p) } } label: {
                                HStack { Label(p,systemImage:"folder").font(.headline).multilineTextAlignment(.leading); Spacer(minLength:0) }.padding(.vertical,7).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityValue(isOpen(folders,p) ? "펼침" : "접힘")
                            Button { settingsProject = p; show("새 스토리") } label: { Image(systemName:"plus") }
                                .buttonStyle(.plain).disabled(locked).help("\(p)에 새 스토리 추가").accessibilityLabel("\(p)에 새 스토리 추가").keyboardShortcut(p == (openedStory?.project ?? f.project) ? KeyboardShortcut("n") : nil)
                            Button { settingsProject = p; show("프로젝트 설정") } label: { Image(systemName:"gearshape") }
                                .buttonStyle(.plain).help("\(p) 프로젝트 설정 · 소스 폴더")
                        }
                        if isOpen(folders,p) { ForEach(StoryFolder.allCases,id:\.self) { folderGroup(p,$0) } }
                    }
                }
            }
            Divider()
            if locked { Button { show(unread.first ?? "") } label: { Label("저장되지 않는 상태  ›",systemImage:"exclamationmark.triangle") }.buttonStyle(.plain).foregroundStyle(amber) }
            Button { showAgents = true } label: {
                HStack { Label("Agent",systemImage:"terminal").bold(); Spacer(); QueueWatch { let counts = agentCounts(.shared); badge("\(counts.running)",counts == (0,0) ? purple : green) } }
                    .padding(9).background(showAgents ? purple.opacity(0.11) : .clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.padding(16)
    }
    @ViewBuilder func folderGroup(_ project:String,_ folder:StoryFolder) -> some View {
        let expanded = Binding(get:{ isOpen(folders,project,folder) },set:{ folders[project,default:[:]][folder.rawValue] = $0 })
        if folder == .documents {
            RelatedDocuments(project:project,settled:modal.isEmpty,saves:vaultSaves[project] ?? 0,expanded:expanded,list:$documents[project],connect:{ show("설정",page:"Obsidian") },configure:{ settingsProject = project; show("프로젝트 설정",page:"관련 문서") })
        } else {
            let rows = storyLines(items,stories).filter { $0.project == project && $0.folder == folder }
            DisclosureGroup(isExpanded:expanded) {
                VStack(alignment:.leading,spacing:5) {
                    if rows.isEmpty {
                        Text(folder == .active ? "진행 중인 스토리가 없습니다." : "완료한 스토리가 없습니다.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).padding(.leading,12)
                    }
                    ForEach(rows,id:\.key) { line in if line.split, let story = line.id.flatMap({ stories[$0] }) { storyGroup(story,line) } else { storyRow(line.items[0]) } }
                }
            } label: { folderLabel(folder,"\(rows.count)") }.disclosureGroupStyle(OrchDisclosure(indent:8))
        }
    }
    func storyRow(_ i:Int) -> some View {
        let a = items[i], key = AnyHashable(i), task = a.part != nil, unit = a.unit
        let state = workState(i), status = workStatus(i,state)
        let note = state == .working || state.rawValue == status ? status : "\(state.rawValue) · \(status)"
        let name = a.title
        return HStack(spacing:0) {
            if renaming == key {
                HStack { StoryDot(state:state); RenameField("스토리 이름",text:a.title) { name in renaming = nil; if let name { rename(i,name) } } }
                    .padding(.leading,9).padding(.trailing,3).padding(.vertical,3)
            } else {
                Button { focus(i) } label: {
                    // 저장소의 이름은 뒤쪽이 달라서 가운데를 줄인다.
                    HStack { StoryDot(state:state); Text(name).font(task ? .system(size:12.5) : nil).lineLimit(1).truncationMode(task ? .middle : .tail); Spacer(minLength:task ? 0 : nil) }
                        .padding(.horizontal,task ? 7 : 9).padding(.vertical,task ? 6 : 9).contentShape(Rectangle())
                }.buttonStyle(.plain).help(task ? name + "\n" + note : note).accessibilityLabel("\(name), \(note)")
                if hovered == key {
                    if !task {
                        Button { renaming = key } label: { Image(systemName:"pencil") }.buttonStyle(.plain).padding(.trailing,8)
                            .help("이름 수정").accessibilityLabel("\(a.title) 이름 수정")
                    }
                    let busy = removable([i]) == nil
                    Button { asking = .remove(i) } label: { Image(systemName:"trash") }.buttonStyle(.plain).padding(.trailing,9).disabled(busy)
                        .help(busy ? busyNotice(unit) : "\(unit) 삭제").accessibilityLabel("\(a.title) 삭제")
                }
            }
        }.background(showsWork && index == i ? purple.opacity(0.11) : .clear,in:RoundedRectangle(cornerRadius:7))
            .onHover { hovered = $0 ? key : hovered == key ? nil : hovered }
    }
    func rename(_ i:Int,_ name:String) {
        guard items.indices.contains(i), items[i].rename(name) else { return }
        save()
        // 작업 중에 문서를 고치면 에이전트의 변경으로 보일 수 있고 끝나면 어차피 갱신한다. 완료한 스토리의 문서는 이미 merge된 것이라 바꾸지 않는다.
        if tasks[items[i].workID] == nil && items[i].completedAt == nil { syncDocuments(i) }
    }
    var footer: some View {
        HStack {
            if f.passedUnit {
                Label("단위 테스트를 통과했습니다. 모든 기능이 통과하면 통합 테스트를 함께 진행합니다.",systemImage:"checkmark.circle").foregroundStyle(green); Spacer()
            } else if selected != f.step {
                Text("현재 단계 · \(f.stageTitle)"); if commandRequests(f.workID).isEmpty { Spacer() } else { askingNotice }
                if selected == 0 && f.amendable {
                    if let error = f.amendmentError { Text(error).foregroundStyle(.red).lineLimit(2).help(error) }
                    if f.proposal != nil { Button("변경 검토") { show("요구사항 변경 검토") } }
                    else { Button("요구사항 추가") { show("요구사항 추가") }.disabled(amendBlock(f) != nil) }
                }
                Button("현재 단계로 돌아가기") { focus(index) }
            } else if f.grouped && f.step > 0 {
                Text("결정할 사항에 답하면 설계를 시작합니다.").foregroundStyle(amber); Spacer(); Button("결정하기") { showDecisions(index) }
            } else if let id = activeGroup, tasks[id] == nil, items[index].needsStart(id) {
                backButton.fixedSize(); Text("상세 설계가 끝났습니다. 구현을 시작하면 에이전트가 코드를 작성합니다.").lineLimit(2); Spacer()
                Button("구현 시작") { startAnalysis(index,group:id) }.buttonStyle(OrchButton(.primary)).disabled(locked).fixedSize()
            } else if jobs[f.workID] == nil && f.analysisError == nil && !f.failed, let wait = activeGroup.flatMap({ buildWait(index,$0) }) {
                backButton.fixedSize(); Text(wait).lineLimit(2).help(wait); Spacer()
            } else if f.managed && (4...6).contains(f.step) && jobs[f.workID] == nil {
                testControls
            } else if f.held && jobs[f.workID] == nil && f.analysisError == nil {
                backButton.fixedSize()
                Text(waitNotice(f)).lineSpacing(3).fixedSize(horizontal:false,vertical:true); Spacer()
                if !items.awaited(by:f).isEmpty { Button("기다리지 않고 진행") { proceed(index) }.disabled(locked).fixedSize() }
            } else if jobs[f.workID] != nil || f.analysisError != nil || (f.step < 3 && !f.ready) {
                analysisControls
            } else if f.waiting {
                let blocker = f.blocker
                if f.unreviewed {
                    Label("검토할 요구사항 변경이 있습니다.",systemImage:"exclamationmark.circle").foregroundStyle(amber)
                    Button("변경 검토") { show("요구사항 변경 검토") }
                } else if let blocker, f.step == 0 {
                    Button { tab = 6 } label: {
                        Label(blocker + "  ›",systemImage:"exclamationmark.circle")
                    }.buttonStyle(.plain).foregroundStyle(amber)
                } else if f.step == 0 && f.activeRequirements.count < f.allRequirements.count {
                    Button { tab = 1 } label: {
                        Label("\(f.spunOff?.isEmpty == false ? "별도로 진행하거나 보류된" : "보류된") 요구사항을 제외하고 \(f.activeRequirements.count)개만 설계합니다.  ›",systemImage:"pause.circle")
                    }.buttonStyle(.plain).foregroundStyle(amber)
                } else if f.step > (f.taskID == nil ? 0 : 1) { backButton }
                Spacer()
                Button("수정 요청") { show("수정 요청") }
                if f.hasNextResult { Button("\(stages[f.step+1]) 다시 실행") { advance(index,rerun:true) }.disabled(blocker != nil) }
                Button("승인하고 계속 →") { advance(index) }.buttonStyle(OrchButton(.primary)).disabled(blocker != nil || amending).help(amending ? "요구사항 추가를 분석하고 있습니다. 끝나면 승인할 수 있습니다." : "")
            } else if f.running, let notice = items.pauseNotice(f) {
                Text(notice).lineSpacing(3).fixedSize(horizontal:false,vertical:true); Spacer()
                if items.missingAPIs(for:f) != nil { Button("수정 요청") { show("수정 요청") }.fixedSize() }
                Button("승인하고 계속 →") { advance(index,manual:true) }.buttonStyle(OrchButton(.primary)).disabled(f.blocker != nil).fixedSize()
            } else if f.running { ProgressView().progressViewStyle(OrchSpinner()); Text("자동 승인 대기 중"); Spacer() }
            else { stageFooter }
        }.controlSize(.large)
    }
    var sheet: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(modal).font(.title2.bold())
            if modal == "설계와 테스트 비교" {
                ScrollView { HStack(alignment:.top,spacing:20) {
                    VStack(alignment:.leading,spacing:16) {
                        Text(stages[pair]).font(.headline); if pair == 0 { requirementRows } else { design(pair,1,lazy:false) }
                    }.frame(width:350,alignment:.leading)
                    Divider()
                    VStack(alignment:.leading,spacing:16) {
                        Text(stages[6-pair]).font(.headline)
                        checkList(6-pair,editable:false)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.textSelection(.enabled).controlSize(.regular).fixedSize(horizontal:false,vertical:true) }.frame(height:380)
            }
            if modal == "실패 원인" { failureForm }
            if modal == "검증 요약" {
                ForEach(4...6,id:\.self) { level in row(stages[level],f.progress(level)) }
                row("품질 검사",f.unitEvidence ?? "기록 없음")
                row("보류 중", "\(f.deferred?.filter { f.answers?[$0] == nil }.count ?? 0)건")
                ExportButton(f:f)
            }
            if modal == "수정 요청" {
                Text("수정할 내용을 담당 에이전트에게 전달합니다."); OrchInput(hint:"어떤 부분을 어떻게 바꾸면 좋을지 적어 주세요.",text:$note,axis:.vertical,lineLimit:3...6)
                if let runningBlock { Text(runningBlock).foregroundStyle(amber).fixedSize(horizontal:false,vertical:true) }
            } else if modal == "리뷰 의견 반영" {
                Text("고칠 내용을 하나 이상 적어 주세요. 테스트를 다시 통과하면 리뷰로 돌아옵니다." + (f.checks(6).contains(where:\.manual) ? " 직접 확인한 결과도 다시 기록해야 합니다." : ""))
                    .lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                Text("소스에서 고칠 내용").font(.headline)
                OrchInput(hint:"구현 담당 에이전트에게 전달합니다.",text:$note,axis:.vertical,lineLimit:2...5)
                Text("설계한 함수의 이름은 ‘작업 기록’의 ‘버전 비교’에서 상세 설계부터 바꿔 주세요.").font(.callout).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                Text("테스트에서 고칠 내용").font(.headline)
                OrchInput(hint:"각 테스트 단계의 담당 에이전트에게 전달합니다.",text:$testNote,axis:.vertical,lineLimit:2...5)
                if let block = reworkBlock ?? reworkError.nonEmpty { Text(block).foregroundStyle(amber).fixedSize(horizontal:false,vertical:true) }
            } else if modal == "요구사항 추가" {
                Text("추가 요청만 분석해 변경 내용을 보여 줍니다. 확인 전에는 기존 요구사항과 진행 상태가 바뀌지 않습니다.")
                if Analyst.current(0) == nil { Text("요구사항 담당 에이전트를 먼저 설정해 주세요.").foregroundStyle(amber) }
                OrchInput(hint:"추가하거나 바꿀 요구사항을 적어 주세요.",text:$note,axis:.vertical,lineLimit:4...10)
            } else if modal == "저장 복원 실패" { Text("저장된 스토리 목록을 읽지 못했습니다. 원본은 따로 백업해 두었습니다. 지금은 빈 목록이 보이며 저장되지 않습니다.")
            } else if modal == "스토리 복원 실패" { Text("스토리 정보를 읽지 못했습니다. 원본은 따로 백업해 두었습니다. 태스크에 남은 내용으로 스토리를 다시 만들 수 있습니다.") }
            HStack { Spacer(); Button("닫기") { modal = "" }.keyboardShortcut(.cancelAction)
                if !["설계와 테스트 비교","검증 요약"].contains(modal) {
                    Button(modal == "저장 복원 실패" ? "빈 목록으로 새로 시작" : modal == "스토리 복원 실패" ? "다시 만들고 계속" : modal == "수정 요청" ? modal : modal == "리뷰 의견 반영" ? reworkTitle : "적용") { apply() }.buttonStyle(OrchButton(.primary)).disabled(invalid)
                }
            }
        }.padding(26).frame(width:modal == "설계와 테스트 비교" ? 920 : 470).controlSize(.large).buttonStyle(OrchButton())
    }
    /// 테스트 의견만 있으면 구현은 건너뛰고 단위 테스트부터 다시 한다.
    var reworkTitle: String {
        note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !testNote.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "단위 테스트로 돌아가기" : "구현으로 돌아가기"
    }
    /// 리뷰 의견을 반영할 수 없는 이유. 창을 연 동안 merge가 확인되면 스토리가 자동으로 완료된다.
    /// 작업 폴더가 없으면 구현 단계에서 다시 만들지 못해 막히고 테스트 결과만 지워진다.
    var reworkBlock: String? {
        if !f.reviewing { return "그동안 완료되어 의견을 반영할 수 없습니다." }
        if f.workPath.map(Worktree.missing) == true { return "작업 폴더를 찾을 수 없어 의견을 반영할 수 없습니다." }
        return tasks[f.workID] != nil || jobs[f.workID] != nil ? "실행 중인 작업이 끝난 뒤 의견을 반영할 수 있습니다." : nil
    }
    /// 편집한 요구사항을 저장한다. 창을 연 동안 작업이 시작되었거나 요구사항이 바뀌었으면 저장하지 않는다. opened는 창을 열 때의 drafted이다.
    func saveDraft(_ rows:[Requirement],opened:[Requirement]?) {
        guard runningBlock == nil, f.draftBlock(since:opened) == nil else { return }
        items[index].saveDraft(rows,opened:opened)
        save(); syncDocuments(index); tab = 1; modal = ""
    }
    /// 창을 연 동안 작업이 시작되어 고친 내용을 적용할 수 없는 이유. 적용해도 작업의 결과가 덮어쓰거나 요청이 전달되지 않는다.
    var runningBlock: String? {
        tasks[f.workID] != nil || jobs[f.workID] != nil ? "이 \(f.unit)의 작업이 실행 중입니다. 작업이 끝난 뒤에 적용할 수 있습니다." : nil
    }
    var invalid: Bool {
        let fields = ["수정 요청","실패 원인","요구사항 추가"].contains(modal) ? [note] : modal == "리뷰 의견 반영" ? [note + testNote] : []
        return fields.contains { $0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty } || (modal == "요구사항 추가" && (locked || Analyst.current(0) == nil || tasks[f.workID] != nil || jobs[f.workID] != nil))
            || (modal == "리뷰 의견 반영" && reworkBlock != nil) || (modal == "수정 요청" && runningBlock != nil) || (modal == "실패 원인" && !returnable.isEmpty && returnIDs.isEmpty)
    }
    func apply() {
        guard !invalid else { return }
        switch modal {
        case "실패 원인":
            let target = retryTarget, reason = ["구현 결함","테스트 결함","설계 결함"][cause], ids = returnIDs
            if !ids.isEmpty, items[index].returnGroups(ids,to:target,cause:reason,note:note) {
                focus(index,group:ids[0])
                if target == 3 { startBuild(index) } else { for id in ids { startAnalysis(index,group:id) } }
                break
            }
            if !ids.isEmpty { items[index].history.append("기능을 나누어 돌려보내지 못해 모든 기능이 함께 돌아갑니다.") }
            change { $0.classify(target,cause:reason,note:note) }; focus(index)
            if target < 4 { startAnalysis(index) }
        case "수정 요청": change { $0.revise(note) }; tab = 0
            startAnalysis(index)
        case "리뷰 의견 반영":
            // 다른 브랜치에서는 구현과 테스트를 시작하지 못하고 테스트 결과만 지워진다. 화면을 그릴 때마다 git을 실행하지 않도록 여기에서만 확인한다.
            if let path = f.workPath {
                let root = URL(fileURLWithPath:path)
                do { try Worktree.validate(root); reworkError = "" }
                catch { reworkError = "작업 폴더의 브랜치가 ‘orch/\(root.lastPathComponent)’인지 확인하지 못해서 의견을 반영하지 않았습니다. 이 브랜치로 되돌린 뒤 다시 시도해 주세요."; return }
            }
            items[index].rework(source:note,tests:testNote); focus(index)
            startAnalysis(index)
        case "요구사항 추가":
            // Keep the request only when the analysis job can start; startAnalysis drops it if no agent is set.
            guard tasks[f.workID] == nil else { break }
            items[index].amendmentError = nil; items[index].jobInstructions?[0] = nil   // 예전 지시가 새 요청과 함께 전달되지 않게 한다.
            items[index].amendments = (items[index].amendments ?? []) + [note.trimmingCharacters(in:.whitespacesAndNewlines)]
            startAnalysis(index,stage:0)
        case "저장 복원 실패", "스토리 복원 실패":
            unread = Array(unread.dropFirst())
            if let next = unread.first { modal = next; return }
            resume()
        default: break
        }
        save(); modal = ""
    }
}
extension View {
    func panel() -> some View { background(.white,in:RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(ink.opacity(0.12))) }
}
