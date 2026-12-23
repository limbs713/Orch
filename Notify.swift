import SwiftUI
import UserNotifications

let noticesKey = "orch.notices.v1"

// 설정을 rawValue로 저장하므로 case 이름을 바꾸지 않는다.
enum NoticeKind: String, CaseIterable {
    var todo: Bool { self != .progress && self != .done }   // 사용자가 할 일. 처음에는 할 일만 켠다.
    var title: String {
        switch self {
        case .command: "명령 실행 승인"
        case .approval: "단계 승인"
        case .decision: "결정할 사항"
        case .problem: "실패와 확인 필요"
        case .progress: "단계와 테스트 완료"
        case .done: "스토리 완료"
        }
    }
    var detail: String {
        switch self {
        case .command: "에이전트가 명령을 실행하기 전에 허용할지 물으면 알립니다."
        case .approval: "요구사항과 설계 결과, 추가한 요구사항의 변경 내용을 승인해야 하면 알립니다."
        case .decision: "요구사항을 분석한 뒤 직접 답해야 할 질문이 있으면 알립니다."
        case .problem: "작업이나 테스트가 실패해서 확인해야 하면 알립니다."
        case .done: "모든 단계를 마치고 스토리를 완료로 옮기면 알립니다."
        }
    }
}
struct Notice: Equatable {
    let kind: NoticeKind, story: UUID, stage: Int
    let title, place, body: String
    // 진행 소식은 단계와 관계없이 하나만 남겨 새 소식이 예전 소식을 대신한다. 같은 내용을 다시 알리지 않도록 개수나 문구는 넣지 않는다.
    var id: String { kind.todo ? "\(story).\(kind.rawValue).\(request ?? String(stage))" : "\(story).\(kind.rawValue)" }

    static func command(_ f:Feature,stage:Int,request:String,command:String) -> Notice? {
        guard let story = f.workID else { return nil }
        // ponytail: 이름 없이 적은 비밀 값(mysql -phunter2 등)은 찾지 못한다. 프로그램별 옵션은 끝이 없으므로, 문제가 되면 모든 명령을 숨긴다.
        let secret = VaultReferences.safe(command)?.omitted != false || command.range(of:"cookie",options:.caseInsensitive) != nil
        // ponytail: 50자는 배너에 두 줄 안에 보이는 길이를 어림한 값이다. 배너에서 잘리면 줄인다.
        let whole = !secret && !command.isEmpty && command.count <= 50 && command.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) }
        let hidden = CharacterSet.controlCharacters.union(.newlines)   // 보이지 않는 서식 문자도 controlCharacters에 들어 있다.
        let start = String(String.UnicodeScalarView(command.prefix(80).unicodeScalars.map { hidden.contains($0) ? " " : $0 }))
    }
}
private func brief(_ text:String) -> String {
    guard let safe = VaultReferences.safe(text)?.text else { return "Orch에서 내용을 확인해 주세요." }
    let line = safe.split(whereSeparator:\.isWhitespace).joined(separator:" ")
    return line.count > 140 ? line.prefix(140) + "…" : line
}

/// 스토리 하나의 상태 가운데 알림에 필요한 것. items의 위치가 아니라 workID로 가리킨다.
struct NoticeStory: Equatable {
    let todo: [Notice]
        guard let id = f.workID else { return nil }
        // 요구사항 추가 분석은 현재 단계를 바꾸지 않으므로 실행 중으로 보지 않는다. 기준은 resumeAgent와 같다.
        let working = busy && !(f.pendingJob != nil && f.lastStage == 0 && f.step > 0)
        // 다시 요청할 때까지 값이 남아 있으므로, 다른 작업이 끝날 때마다 다시 알리지 않도록 실행 중인지는 따지지 않는다.
        var list = commands.compactMap { Notice.command(f,stage:$0.stage,request:$0.request,command:$0.command) }
        func add(_ kind:NoticeKind,_ stage:Int,_ title:String,_ body:String,request:String? = nil) {
            list.append(Notice(kind:kind,story:id,stage:stage,request:request,title:title,place:place,body:body))
        }
            let holds = proposal.resolved?.count ?? 0
            add(.approval,0,"추가한 요구사항의 변경 내용을 검토해 주세요","\(stages[0]) · 추가 \(proposal.added.count)건, 수정 \(proposal.modified.count)건" + (holds > 0 ? ", 보류 결정 \(holds)건" : ""),request:"amendment")
        }
            if state == .attention {
                let message = f.analysisError ?? f.testError
            } else if f.step == 0 && f.ready && f.unansweredCount > 0 {
                let open = f.questions.map(\.0).filter { f.answers?[$0] == nil && f.deferred?.contains($0) != true }
                add(.decision,0,"결정할 사항 \(open.count)건에 답해 주세요","\(stages[0]) · " + brief(open[0]) + (open.count > 1 ? " 외 \(open.count-1)건" : ""))
            } else if f.step < 3 && f.ready && f.waiting && f.blocker == nil {
                add(.approval,f.step,"\(stages[f.step]) 결과를 승인해 주세요","승인하면 \(stages[f.step+1]) 단계를 시작합니다.")
            }
        }
        todo = list
    }
    fileprivate func news(since old:NoticeStory) -> [Notice] {
        var list = [Notice]()
        func add(_ kind:NoticeKind,_ stage:Int,_ title:String,_ body:String,request:String? = nil) {
            list.append(Notice(kind:kind,story:id,stage:stage,request:request,title:title,place:place,body:body))
        }
        // 다시 요청하기 전까지 값이 남아 있으므로 할 일로 세지 않는다.
        return list
    }
}

/// 이전 상태와 비교해 새로 알릴 것과 알림 센터에서 지울 것을 고른다. old가 nil이면(앱을 실행한 직후) 알리지 않는다.
func noticeChanges(from old:[NoticeStory]?,to new:[NoticeStory],viewing:UUID?,on:Set<NoticeKind>) -> (post:[Notice],clear:[String]) {
    guard let old else { return ([],[]) }
    let before = Dictionary(old.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first }), known = Set(old.flatMap(\.todo).map(\.id))
    var seen = Set<UUID>(), post = [Notice]()
    for story in new where seen.insert(story.id).inserted && story.id != viewing {
    }
    // 소식은 할 일과 달리 처리할 것이 없으므로 스토리를 보거나 삭제하면 지운다.
    let read = Set(before.keys).subtracting(seen).union(viewing.map { [$0] } ?? []).flatMap { ["\($0).progress","\($0).done","\($0).problem.amendment"] }
    return (post,known.subtracting(openNotices(new,on:on).map(\.id)).union(read).sorted())
}
/// 켜진 종류의 할 일. Dock 개수와 실행 직후의 정리에 쓴다.
func openNotices(_ stories:[NoticeStory],on:Set<NoticeKind>) -> [Notice] { stories.flatMap(\.todo).filter { on.contains($0.kind) } }
func enabledNotices(_ saved:[String:Bool]) -> Set<NoticeKind> { Set(NoticeKind.allCases.filter { saved[$0.rawValue] ?? $0.todo }) }

enum NoticeAccess { case unknown, undecided, off, silent, on }
@MainActor final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    // 번들이 없는 검사 프로그램에서 current()를 부르면 프로그램이 종료된다.
    private let center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    @Published var choices = UserDefaults.standard.dictionary(forKey:noticesKey) as? [String:Bool] ?? [:] { didSet { UserDefaults.standard.set(choices,forKey:noticesKey) } }
    @Published private(set) var access = NoticeAccess.unknown
    /// 사용자가 누른 알림. 화면이 준비되면 Workspace가 가져가고 비운다.
    @Published var opened: (story:UUID,stage:Int,kind:NoticeKind,request:String?)?
    /// 누른 알림이 가리키는 명령 승인 요청("작업 ID/도구 호출 ID"). 승인 카드를 보여 주는 화면이 읽고 비운다.
    @Published var selectedRequest: String?
    var stories: [NoticeStory]?   // 마지막으로 확인한 상태. 다음 확인에서 비교할 기준이다.
    private var wanted = [String:Notice](), cleared = Set<String>()
    var on: Set<NoticeKind> { enabledNotices(choices) }

    // 앱 실행이 끝나기 전에 delegate가 있어야 알림을 눌러 실행한 경우에도 응답을 받는다. 권한은 이유를 알 수 있을 때 묻도록 여기서 묻지 않는다.
    func start() {
        center?.delegate = self
    }
    func refresh() async {
        guard let settings = await center?.notificationSettings() else { return }
        access = switch settings.authorizationStatus {
        case .notDetermined: .undecided
        case .denied: .off
        default: settings.alertStyle == .none ? .silent : .on
        }
    }
    /// 아직 묻지 않았을 때만 허용을 묻는다. 동시에 여러 번 불려도 한 번만 묻는다.
    @discardableResult func authorize() async -> Bool {
        if let asking { return await asking.value }
        let task = Task {
            await refresh()
            // .badge를 빼면 Dock 개수가 보이지 않을 수 있다.
            if access == .undecided { _ = try? await center?.requestAuthorization(options:[.alert,.sound,.badge]); await refresh() }
            return access == .on || access == .silent
        }
        asking = task; defer { asking = nil }
        return await task.value
    }
    func apply(_ change:(post:[Notice],clear:[String])) {
        // 꺼 둔 종류와 보고 있는 스토리의 식별자는 확인할 때마다 들어오므로 한 번만 지운다.
        let clear = change.clear.filter { cleared.insert($0).inserted }
        for id in clear { wanted[id] = nil }
        if !clear.isEmpty { center?.removeDeliveredNotifications(withIdentifiers:clear) }
        for notice in change.post { cleared.remove(notice.id); wanted[notice.id] = notice; Task { await deliver(notice) } }
    }
    private func deliver(_ notice:Notice) async {
        guard let center, await authorize() else { return }
        // 허용을 묻는 동안 이미 처리된 일은 알리지 않는다.
        guard wanted[notice.id] == notice else { return }
        let content = UNMutableNotificationContent()
        content.title = notice.title; content.subtitle = notice.place; content.body = notice.body
        content.sound = choices["sound"] ?? true ? .default : nil
        content.threadIdentifier = notice.story.uuidString
        content.userInfo = ["story":notice.story.uuidString,"stage":notice.stage,"kind":notice.kind.rawValue].merging(notice.request.map { ["request":$0] } ?? [:]) { $1 }
        try? await center.add(UNNotificationRequest(identifier:notice.id,content:content,trigger:nil))
        if wanted[notice.id] == nil { center.removeDeliveredNotifications(withIdentifiers:[notice.id]) }
    }
    /// 이전 실행에서 남은 알림 가운데 지금 할 일이 아닌 것을 지운다.
    func prune(keeping ids:Set<String>) {
        guard let center else { return }
        Task {
            if !old.isEmpty { center.removeDeliveredNotifications(withIdentifiers:old) }
        }
    }
    func badge(_ count:Int) {
        let tile = NSApplication.shared.dockTile, label = count > 0 ? String(count) : nil
        if tile.badgeLabel != label { tile.badgeLabel = label }
    }
    // 창이 가려져 있을 때 App Nap이 작업의 감시를 늦추지 않게 한다.
    func keepAwake(_ busy:Bool) {
        if busy, activity == nil { activity = ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,reason:"에이전트 작업의 상태 확인") }
        else if !busy, let running = activity { ProcessInfo.processInfo.endActivity(running); activity = nil }
    }
    // 보고 있는 스토리는 noticeChanges에서 이미 걸렀으므로 앱이 맨 앞에 있어도 표시한다.
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completionHandler:@escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.list,.sound])
    }
    // async 형태는 응답을 main이 아닌 곳에서 끝낼 수 있어 completionHandler 형태를 쓴다.
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,withCompletionHandler completionHandler:@escaping () -> Void) {
        let info = response.notification.request.content.userInfo, action = response.actionIdentifier
        let story = (info["story"] as? String).flatMap(UUID.init(uuidString:)), kind = (info["kind"] as? String).flatMap(NoticeKind.init), stage = info["stage"] as? Int, request = info["request"] as? String
        Task { @MainActor in
            defer { completionHandler() }
            guard action != UNNotificationDismissActionIdentifier else { return }
            if let story, let kind, let stage, stages.indices.contains(stage) { opened = (story,stage,kind,request) }
            for window in NSApplication.shared.windows where window.isMiniaturized { window.deminiaturize(nil) }
            NSApplication.shared.activate(ignoringOtherApps:true)
        }
    }
}

struct NoticeWatch: ViewModifier {
    let check:() -> Void, open:() -> Void
    func body(content:Content) -> some View {
        // onChange는 화면을 다시 그릴 때만 불려 창이 가려져 있으면 늦어질 수 있으므로 쓰지 않는다.
        // .task는 onAppear의 복원이 끝난 뒤에 시작하므로 첫 확인이 기준 상태가 된다.
        content.task { while !Task.isCancelled { check(); do { try await Task.sleep(for:.seconds(1)) } catch { return } } }
            .onReceive(Notifier.shared.$opened) { if $0 != nil { Task { @MainActor in open() } } }   // 값이 저장된 뒤에 읽는다.
    }
}
extension Workspace {
    /// 사용자가 지금 보고 있는 스토리
        guard NSApplication.shared.isActive, NSApplication.shared.keyWindow != nil, !["설정","프로젝트 설정","새 스토리"].contains(modal) else { return nil }
    }
    func checkNotices() {
        let notifier = Notifier.shared, stories = noticeStories, on = notifier.on, open = openNotices(stories,on:on)
        if notifier.stories == nil { notifier.prune(keeping:Set(open.map(\.id))) }
        notifier.stories = stories
        openNotice()
    }
    func openNotice() {
        let notifier = Notifier.shared
        // 첫 확인 전에는 onAppear가 화면을 다시 정하므로 기다린다.
        guard let target = notifier.opened, notifier.stories != nil else { return }
        // 알림이 가리키는 검토 창이 이미 열려 있다. 남겨 두면 검토를 마친 뒤에 화면이 다시 바뀐다.
        if modal == "요구사항 변경 검토" && i == index && target.stage == 0 { notifier.opened = nil; return }
        // 그 밖의 창은 입력 중일 수 있으므로 닫힐 때까지 기다린다.
        // 문서 내보내기 창은 modal을 쓰지 않는다. 열려 있을 때 이동하면 다른 스토리의 문서를 저장하게 된다. 읽기 전용 창 위에 열린 경우도 기다린다.
        notifier.opened = nil; modal = ""
    }
}

struct NoticeSettings: View {
    @ObservedObject private var notifier = Notifier.shared
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("알림").font(.title3.bold())
            ScrollView { NoticeOptions(choices:$notifier.choices,access:notifier.access) { Task { await notifier.authorize() } }.frame(maxWidth:.infinity,alignment:.leading) }
        }.task { await notifier.refresh() }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in Task { await notifier.refresh() } }
    }
}
struct NoticeOptions: View {
    @Binding var choices: [String:Bool]
    let access: NoticeAccess, authorize: () -> Void
    private var guide: String? {
        switch access {
        case .unknown, .on: nil
        case .undecided: "아직 알림을 허용하지 않았습니다. 처음 알릴 일이 생기면 macOS가 허용할지 묻습니다."
        case .off: "macOS에서 Orch 알림이 꺼져 있습니다. 시스템 설정의 알림에서 Orch를 선택하고 ‘알림 허용’을 켜 주세요."
        case .silent: "macOS에서 Orch의 알림 스타일이 ‘없음’이라 배너가 나타나지 않습니다. 시스템 설정의 알림에서 Orch의 알림 스타일을 바꿔 주세요."
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Orch나 해당 스토리를 보고 있지 않을 때 macOS 알림으로 알려 줍니다. 켜 둔 할 일의 개수는 Dock 아이콘에도 표시합니다.").fixedSize(horizontal:false,vertical:true)
            if let guide {
                HStack(spacing:16) {
                    Text(guide).fixedSize(horizontal:false,vertical:true); Spacer(minLength:0)
                    if access == .undecided { Button("지금 허용",action:authorize).buttonStyle(OrchButton(.primary)) }
                    else { Button("시스템 설정 열기",action:openSystemSettings).buttonStyle(OrchButton()) }
                }.padding(20).panel()
            }
            group("할 일",todo:true); group("진행 소식",todo:false)
            toggle("소리","알림이 나타날 때 소리를 냅니다.",key:"sound",isOn:choices["sound"] ?? true).panel()
        }.frame(maxWidth:620,alignment:.leading)
    }
    @ViewBuilder private func group(_ title:String,todo:Bool) -> some View {
        Text(title).bold().padding(.top,6)
        VStack(spacing:0) { ForEach(kinds,id:\.self) { kind in
            if kind != kinds.first { Divider() }
            toggle(kind.title,kind.detail,key:kind.rawValue,isOn:on.contains(kind))
        } }.panel()
    }
    private func toggle(_ title:String,_ detail:String,key:String,isOn:Bool) -> some View {
        Toggle(isOn:Binding(get:{ isOn },set:{ choices[key] = $0; if $0 { authorize() } })) {
            VStack(alignment:.leading,spacing:3) { Text(title); Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
        }.toggleStyle(OrchToggle()).padding(.horizontal,20).padding(.vertical,12)
    }
    private func openSystemSettings() {
        if let url = URL(string:"x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=" + (Bundle.main.bundleIdentifier ?? "")) { NSWorkspace.shared.open(url) }
    }
}
#if ANALYSIS_CHECK
// Notifier는 만들지 않고, 알릴 것을 고르는 함수만 확인한다.
func noticeCheck() throws {
    let question = #","decisions":[{"question":"정렬 기준은?","choices":["이름","날짜"],"requirementIDs":["FR-01-01"]},{"question":"검색 범위는?","choices":["전체","제목"],"requirementIDs":["FR-01-01"]}]}"#
    let analysis = #"{"summary":"검색","requirements":[{"name":"검색","detail":"검색합니다.","references":["검색합니다."],"cases":[{"setup":"로그인","action":"검색","check":"결과 표시"}]}],"nonfunctional":[]"#
    let base = enabledNotices([:]), all = Set(NoticeKind.allCases)
    var fresh = RequirementDraft(title:"검색",text:"검색합니다.").feature(project:"테스트",number:1,gates:[true,true,true])!
    assert(NoticeStory(fresh,busy:false) == nil && Notice.command(fresh,stage:3,request:"r",command:"ls") == nil)
    fresh.workID = UUID()
    let id = fresh.workID!
    func change(_ old:[Feature],_ new:[Feature],viewing:UUID? = nil,on:Set<NoticeKind> = base,was:Bool = false,busy:Bool = false) -> (post:[Notice],clear:[String]) {
        noticeChanges(from:old.map { NoticeStory($0,busy:was)! },to:new.map { NoticeStory($0,busy:busy)! },viewing:viewing,on:on)
    }
    func edited(_ f:Feature,_ edit:(inout Feature) -> Void) -> Feature { var f = f; edit(&f); return f }

    // 새 승인 대기. 처음 실행, 같은 상태의 반복, 보고 있는 스토리, 실행 중인 스토리는 알리지 않는다.
    let ready = try fresh.analyzed(analysis + #","decisions":[]}"#), approval = "\(id).approval.0"
    assert(noticeChanges(from:nil,to:[NoticeStory(ready,busy:false)!],viewing:nil,on:all) == ([],[]))
    var made = change([fresh],[ready],was:true)
    assert(made.post.map(\.id) == [approval] && made.clear.isEmpty && made.post[0].place == "테스트 · 검색" && made.post[0].stage == 0 && made.post[0].title == "요구사항 결과를 승인해 주세요" && made.post[0].body == "승인하면 API·아키텍처 단계를 시작합니다.")
    assert(change([ready],[ready]) == ([],[]) && change([fresh],[ready],viewing:id).post.isEmpty && change([fresh],[ready],viewing:UUID()).post.count == 1)
    assert(change([fresh],[ready],busy:true).post.isEmpty && change([],[ready]).post.map(\.id) == [approval])
    // 보고 있는 동안 생긴 일은 화면을 떠난 뒤에도 다시 알리지 않는다.
    assert(change([ready],[ready],viewing:nil).post.isEmpty)
    // 처리하면 지우고, 자동 승인 단계는 알리지 않는다.
    assert(change([ready],[ready],busy:true).clear == [approval] && change([ready],[edited(ready) { $0.step = 1 }]).clear == [approval])
    let auto = edited(ready) { $0.gates = [false,true,true] }
    assert(auto.state(busy:false) == .waiting && change([fresh],[auto]).post.isEmpty)

    // 자동 승인이어도 답할 결정이 있으면 알린다. 보류한 질문은 세지 않고, 답한 뒤에는 같은 단계의 승인으로 바뀐다.
    let asked = try edited(fresh) { $0.gates = [false,true,true] }.analyzed(analysis + question)
    made = change([fresh],[asked],was:true)
    assert(made.post.map(\.id) == ["\(id).decision.0"] && made.post[0].title == "결정할 사항 2건에 답해 주세요" && made.post[0].body == "요구사항 · 정렬 기준은? 외 1건")
    let partly = edited(asked) { $0.decide("정렬 기준은?",answer:"날짜") }, answered = edited(partly) { $0.decide("검색 범위는?",answer:"제목") }
    assert(change([asked],[partly]) == ([],[]) && NoticeStory(partly,busy:false)?.todo.first?.body == "요구사항 · 검색 범위는?")
    assert(change([asked],[answered]).post.isEmpty && change([asked],[answered]).clear == ["\(id).decision.0"])
    assert(change([asked],[edited(answered) { $0.gates[0] = true }]).post.map(\.id) == [approval])
    assert(change([fresh],[edited(ready) { $0.decisions = asked.decisions; $0.deferred = ["정렬 기준은?","검색 범위는?"] }]).post.isEmpty)   // 진행할 기능이 없으면 승인할 수 없다.

    // 실패와 직접 중단. 실패한 뒤 다시 실행하면 지우고, 또 실패하면 다시 알린다.
    let failed = edited(ready) { $0.analysisError = "검증을 통과하지 못했습니다.\n실행 기록을 확인해 주세요." }, problem = "\(id).problem.0"
    made = change([ready],[failed])
    assert(made.post.map(\.id) == [problem] && made.clear == [approval] && made.post[0].title == "요구사항 단계를 확인해 주세요" && made.post[0].body == "검증을 통과하지 못했습니다. 실행 기록을 확인해 주세요.")
    assert(change([failed],[failed],busy:true).clear == [problem] && change([failed],[failed],was:true).post.map(\.id) == [problem])
    assert(NoticeStory(edited(ready) { $0.analysisError = String(repeating:"가",count:200) },busy:false)?.todo.first?.body == String(repeating:"가",count:140) + "…")
    // 비밀 값이 있는 줄은 본문에 넣지 않는다.
    for (text,body) in [("연결 실패\npassword=hunter2","연결 실패"),("Authorization: Bearer hunter2","Orch에서 내용을 확인해 주세요."),("비밀번호: hunter2","Orch에서 내용을 확인해 주세요.")] {
        assert(NoticeStory(edited(ready) { $0.analysisError = text },busy:false)?.todo.first?.body == body,text)
    }

    // 종류별 설정. 끄면 알리지 않고 이미 보낸 것은 지운다. 다시 켜도 예전 일을 한꺼번에 알리지 않는다.
    assert(change([fresh],[ready],on:base.subtracting([.approval])).post.isEmpty && change([ready],[ready],on:base.subtracting([.approval])).clear == [approval] && change([ready],[ready]).post.isEmpty)
    assert(openNotices([NoticeStory(ready,busy:false)!],on:base).map(\.id) == [approval] && openNotices([NoticeStory(ready,busy:false)!],on:[.problem]).isEmpty)

    let built = edited(sample) { $0.workID = id; $0.designLevel = 2; $0.edits = Dictionary(uniqueKeysWithValues:zip(sample.requirementIndices,sample.plans)); $0.step = 3 }
    made = change([testing],[files],on:all,was:true)
    // 앞 단계로 돌아가는 것은 소식이 아니다.

    // 요구사항 추가: 검토할 내용은 할 일이고, 실패는 한 번만 알린다. 다른 작업을 실행했다가 끝나도 다시 알리지 않는다.
    assert(made.post.map(\.id) == ["\(id).approval.amendment"] && made.post[0].body == "요구사항 · 추가 1건, 수정 0건" && made.post[0].stage == 0)
    assert(change([proposed],[proposed],busy:true) == ([],[]) && change([proposed],[proposed],was:true) == ([],[]) && NoticeStory(edited(finished) { $0.proposal = proposed.proposal },busy:false)?.todo.map(\.id) == ["\(id).approval.amendment"])
    // 추가한 요구사항을 분석하는 동안에도 현재 단계는 그대로이므로 시작할 때 지우거나 끝날 때 다시 알리지 않는다.
        let adding = edited(f) { $0.pendingJob = UUID(); $0.lastStage = 0 }
        assert(change([f],[adding],on:all,busy:true) == ([],[]) && change([adding],[f],on:all,was:true) == ([],[]) && NoticeStory(adding,busy:true)?.busy == true)
    }
    assert(change([designed],[edited(designed) { $0.pendingJob = UUID(); $0.lastStage = 1 }],busy:true).clear == ["\(id).approval.1"] && change([ready],[edited(ready) { $0.pendingJob = UUID(); $0.lastStage = 0 }],busy:true).clear == [approval])
    assert(made.post.map(\.id) == ["\(id).problem.amendment"] && made.post[0].body == "요구사항 · 요구사항 추가를 취소했습니다. 형식이 맞지 않습니다." && openNotices([NoticeStory(refused,busy:false)!],on:all).isEmpty)
    assert(change([refused],[refused],busy:true).post.isEmpty && change([refused],[refused],was:true).post.isEmpty && change([refused],[refused]).clear.isEmpty)

    // 순서가 바뀌거나 같은 식별자가 두 번 있어도 결과가 같다. 스토리를 보면 소식을, 삭제하면 할 일까지 지운다.
    let other = edited(failed) { $0.workID = UUID() }, second = other.workID!, news = ["\(id).done","\(id).problem.amendment","\(id).progress"]
    assert(change([ready,other],[other,ready]) == ([],[]) && change([ready,ready],[ready,ready]) == ([],[]) && change([ready,testing],[ready,testing],on:all) == ([],[]))
    assert(change([ready,other],[other]) == ([],(news + [approval]).sorted()) && change([ready,other],[ready,other],viewing:id) == ([],news))
    assert(change([edited(fresh) { $0.workID = second },fresh],[ready,other]).post.map(\.id) == [approval,"\(second).problem.0"])

    func command(_ text:String) -> Notice { Notice.command(testing,stage:3,request:"r1",command:text)! }
    let short = command("npm run build"), fifty = String(repeating:"a",count:50)
    for text in [fifty + "b","ls\nrm -rf x","ls\u{200B}","ls\t-a","ls 가","ls \u{202E}x"] {
        let long = command(text)
    }
    assert(command(String(repeating:"a",count:300)).body == "명령 전체는 Orch에서 확인해 주세요. " + String(repeating:"a",count:80) + "…")
    for text in ["PASSWORD=hunter2 run","run --token hunter2","run --client-secret hunter2","curl -H 'Authorization: x' a","curl -H 'Cookie: sid=x' a","curl --cookie sid=x a","git clone https://admin:hunter2@host/a",String(repeating:"a ",count:60) + "--token hunter2","mysql 비밀번호: hunter2"," "] {
    }
    let running = NoticeStory(testing,busy:true)!, asking = NoticeStory(testing,busy:true,commands:[("r1",3,"npm run build")])!, next = NoticeStory(testing,busy:true,commands:[("r2",3,"npm run build")])!
    assert(noticeChanges(from:[running],to:[asking],viewing:nil,on:base) == ([short],[]) && noticeChanges(from:[asking],to:[asking],viewing:nil,on:base) == ([],[]))
    assert(noticeChanges(from:[asking],to:[next],viewing:nil,on:base).post.map(\.id) == ["\(id).command.r2"] && noticeChanges(from:[asking],to:[running],viewing:nil,on:base) == ([],[short.id]))
    // 한 스토리의 요청이 두 개이면 둘 다 알리고, 하나만 처리되면 그 요청만 지운다.
    let first = (request:"job/tool-1",stage:3,command:"npm run build"), last = (request:"job/tool-2",stage:3,command:"npm test")
    let both = NoticeStory(testing,busy:true,commands:[first,last])!, left = NoticeStory(testing,busy:true,commands:[last])!
    assert(noticeChanges(from:[running],to:[both],viewing:nil,on:base).post.map(\.id) == ["\(id).command.job/tool-1","\(id).command.job/tool-2"] && openNotices([both],on:base).count == 2)
    assert(noticeChanges(from:[both],to:[left],viewing:nil,on:base) == ([],["\(id).command.job/tool-1"]))
}
private extension Feature {
    func analyzed(_ json:String) throws -> Feature { var f = self; try f.acceptAnalysis(json); return f }
}
#endif
