import SwiftUI
import UserNotifications

let noticesKey = "orch.notices.v1"

// 설정을 rawValue로 저장하므로 case 이름을 바꾸지 않는다.
enum NoticeKind: String, CaseIterable {
    case command, approval, decision, next, problem, progress, done
    var todo: Bool { self != .progress && self != .done }   // 사용자가 할 일. 처음에는 할 일만 켠다.
    var title: String {
        switch self {
        case .command: "명령 실행 승인"
        case .approval: "단계 승인"
        case .decision: "결정할 사항"
        case .next: "다음 단계 진행"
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
        case .next: "구현이나 테스트가 끝나고 버튼을 눌러야 이어지면 알립니다."
        case .problem: "작업이나 테스트가 실패해서 확인해야 하면 알립니다."
        case .progress: "단계가 끝나거나 테스트를 통과하면 알립니다. 할 일로 알린 것은 다시 알리지 않습니다."
        case .done: "모든 단계를 마치고 스토리를 완료로 옮기면 알립니다."
        }
    }
}
struct Notice: Equatable {
    let kind: NoticeKind, story: UUID, stage: Int
    var request: String? = nil      // 명령 승인 요청의 식별자. 요구사항 추가의 검토와 실패는 "amendment", 다음 단계 진행은 "<단계>.<버튼>"
    let title, place, body: String
    // 진행 소식은 단계와 관계없이 하나만 남겨 새 소식이 예전 소식을 대신한다. 같은 내용을 다시 알리지 않도록 개수나 문구는 넣지 않는다.
    var id: String { kind.todo ? "\(story).\(kind.rawValue).\(request ?? String(stage))" : "\(story).\(kind.rawValue)" }

    static func command(_ f:Feature,stage:Int,request:String,command:String) -> Notice? {
        guard let story = f.workID else { return nil }
        // ponytail: 이름 없이 적은 비밀 값(mysql -phunter2 등)은 찾지 못한다. 프로그램별 옵션은 끝이 없으므로, 문제가 되면 모든 명령을 숨긴다.
        let secret = VaultReferences.safe(command)?.omitted != false || command.range(of:"cookie",options:.caseInsensitive) != nil
        // 보이지 않는 문자나 줄바꿈으로 내용을 숨긴 명령을 전체가 보이는 것처럼 알리지 않도록 눈에 보이는 영문과 기호만 인정한다.
        // ponytail: 50자는 배너에 두 줄 안에 보이는 길이를 어림한 값이다. 배너에서 잘리면 줄인다.
        let whole = !secret && !command.isEmpty && command.count <= 50 && command.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) }
        let hidden = CharacterSet.controlCharacters.union(.newlines)   // 보이지 않는 서식 문자도 controlCharacters에 들어 있다.
        let start = String(String.UnicodeScalarView(command.prefix(80).unicodeScalars.map { hidden.contains($0) ? " " : $0 }))
        // 어느 저장소에서 실행할지 알 수 있어야 한다. 태스크의 이름은 저장소의 이름으로 시작하지만 사용자가 바꿀 수 있다.
        let folder = f.sourceFolder.map { ($0 as NSString).lastPathComponent } ?? "", named = folder.isEmpty || f.part != nil && f.title.contains(folder)
        return Notice(kind:.command,story:story,stage:stage,request:request,title:"명령 실행 승인이 필요합니다",place:"\(f.project) · \(f.documentTitle)\(named ? "" : " · " + folder) · \(stages[stage])",
            body:secret ? "명령 내용은 Orch에서 확인해 주세요." : whole ? command : "명령 전체는 Orch에서 확인해 주세요. " + start + "…")
    }
}
private func brief(_ text:String) -> String {
    guard let safe = VaultReferences.safe(text)?.text else { return "Orch에서 내용을 확인해 주세요." }
    let line = safe.split(whereSeparator:\.isWhitespace).joined(separator:" ")
    return line.count > 140 ? line.prefix(140) + "…" : line
}

/// 스토리 하나의 상태 가운데 알림에 필요한 것. items의 위치가 아니라 workID로 가리킨다.
struct NoticeStory: Equatable {
    enum Next: String { case generate, run, record, redesign, move }   // 테스트 단계에서 사용자가 눌러야 하는 버튼. record는 직접 확인한 결과의 기록, redesign은 상대 API가 정해진 뒤의 재설계
    let id: UUID, place: String, unit: String, step: Int, nextStep: Int, next: Next?, done: Bool, busy: Bool, amendment: String?, group: Bool   // group은 태스크에서 잘라 낸 기능인지
    let todo: [Notice]
    /// 저장소별 태스크로 나누는 스토리. 태스크의 상태는 태스크마다 알리므로 나누지 못한 것만 알린다.
    init(_ story:Story,busy:Bool) {
        id = story.id; place = "\(story.project) · \(story.title)"; unit = "스토리"; step = 0; nextStep = 0; next = nil; done = false; self.busy = busy; amendment = nil; group = false
        // 사용자가 직접 중단한 것은 알리지 않는다. failSplit에서 저장하는 문구와 같아야 한다.
        let error = busy || story.splitError == "나누기를 중단했습니다." ? nil : story.splitError
        todo = error.map { [Notice(kind:.problem,story:story.id,stage:0,title:story.assigning == true ? "빠진 내용을 배정하지 못했습니다" : "태스크를 나누지 못했습니다",place:"\(story.project) · \(story.title)",body:brief($0))] } ?? []
    }
    /// starting은 사용자가 [구현 시작]을 눌러야 하는 기능인지이다.
    /// waiting은 다른 기능의 구현이 끝나기를 기다려서 지금은 버튼을 누를 수 없는지이다.
    /// changed는 이 태스크를 설계한 뒤에 API가 바뀐 상대 태스크이고, missing은 이 태스크가 기다리지만 만드는 태스크가 없는 API이다.
    init?(_ f:Feature,busy:Bool,commands:[(request:String,stage:Int,command:String)] = [],changed:[Feature] = [],missing:[String] = [],waiting:Bool = false,starting:Bool = false) {
        guard let id = f.workID else { return nil }
        // 요구사항 추가 분석은 현재 단계를 바꾸지 않으므로 실행 중으로 보지 않는다. 기준은 resumeAgent와 같다.
        let working = busy && !(f.pendingJob != nil && f.lastStage == 0 && f.step > 0)
        let place = "\(f.project) · \(f.documentTitle)", state = f.state(busy:working)
        self.id = id; self.place = place; self.busy = busy; unit = f.unit; step = f.step; nextStep = f.nextStep; done = f.completedAt != nil; group = f.taskID != nil
        // 화면의 버튼(testControls)과 같은 순서로 정한다. 만들거나 실행하다가 중단해도 예전 파일과 결과는 남아 있으므로, 확인이 필요한 상태에서는 비워 둔다.
        // 디스크의 파일은 보지 않는다. 작업 폴더에서 git stash나 git rebase를 하는 동안 파일이 잠시 없어지면 생성하라고 잘못 알리고, 파일이 돌아오면 같은 일을 다시 알리게 된다.
        // ponytail: 등록한 파일을 완전히 지우면 화면의 버튼은 "테스트 생성"인데 알림은 실행이나 이동을 안내할 수 있다. 문제가 되면 일정 시간 넘게 없을 때만 바꾼다.
        next = state != .waiting || !(4...6).contains(f.step) || f.passedUnit || waiting ? nil : f.step == 5 && !f.awaitedAPIs.isEmpty ? .redesign : f.testFiles?[f.step]?.isEmpty != false && !(f.step == 6 && f.headless) ? .generate : f.blocker == nil ? .move : f.awaitingRecord ? .record : .run
        // 다시 요청할 때까지 값이 남아 있으므로, 다른 작업이 끝날 때마다 다시 알리지 않도록 실행 중인지는 따지지 않는다.
        // 요구사항 추가는 태스크의 일이므로 잘라 낸 기능에서는 다시 알리지 않는다.
        amendment = f.taskID != nil ? nil : f.amendmentError.flatMap { $0.hasSuffix("작업을 중단했습니다.") ? nil : $0 }
        var list = commands.compactMap { Notice.command(f,stage:$0.stage,request:$0.request,command:$0.command) }
        func add(_ kind:NoticeKind,_ stage:Int,_ title:String,_ body:String,request:String? = nil) {
            list.append(Notice(kind:kind,story:id,stage:stage,request:request,title:title,place:place,body:body))
        }
        // 다른 작업이 실행 중이거나 완료된 스토리에서도 검토할 수 있다. 요구사항 단계로 돌아가 있는 동안에는 빠져 있던 원문을 더할 때만 검토하는 버튼이 있다.
        if f.taskID == nil, f.amends, let proposal = f.proposal {
            let holds = proposal.resolved?.count ?? 0
            add(.approval,0,"추가한 요구사항의 변경 내용을 검토해 주세요","\(stages[0]) · 추가 \(proposal.added.count)건, 수정 \(proposal.modified.count)건" + (holds > 0 ? ", 보류 결정 \(holds)건" : ""),request:"amendment")
        }
        // 승인하지 않은 기능의 질문에 답할 때까지 다른 기능이 모두 통과해도 통합 테스트를 시작하지 못한다.
        if !working && f.grouped && f.step > 0 {
            let open = (f.groups ?? []).filter { $0.state == nil }.flatMap(f.openQuestions).unique
            if !open.isEmpty { add(.decision,0,"결정할 사항 \(open.count)건에 답해 주세요","답할 때까지 \(Feature.mergeStep > 3 ? "통합 테스트를" : "구현을") 시작하지 않습니다. " + brief(open[0]) + (open.count > 1 ? " 외 \(open.count-1)건" : "")) }
        }
        if !working && f.completedAt == nil && !(f.grouped && f.step > 0) {   // 요구사항을 승인한 뒤에는 기능마다 알린다.
            if !changed.isEmpty { add(.problem,1,"사용하는 API가 바뀌었습니다",changed.names + "의 API가 바뀌었습니다. 설계를 유지할지 다시 설계할지 정해 주세요.",request:"api") }
            // 직접 승인하는 설정이면 승인을 요청하는 알림이 나가므로 자동 승인을 멈춘 태스크만 알린다.
            else if !missing.isEmpty && state == .waiting && f.running { add(.problem,1,"기다리는 API를 만드는 태스크가 없습니다","기다리는 API · " + brief(missing.joined(separator:", ")),request:"api.missing") }
            if state == .attention {
                // 사용자가 직접 중단한 작업은 알리지 않는다. Pipeline.swift에서 저장하는 문구와 같아야 하고, 되돌린 파일이 있으면 그 뒤에 개수가 붙는다.
                let message = f.analysisError ?? f.testError
                if message?.hasPrefix("작업을 중단했습니다.") != true && message != "테스트를 중단했습니다." { add(.problem,f.step,"\(stages[f.step]) 단계를 확인해 주세요",message.map(brief) ?? f.status) }
            } else if f.step == 0 && f.ready && f.unansweredCount > 0 {
                let open = f.questions.map(\.0).filter { f.answers?[$0] == nil && f.deferred?.contains($0) != true }
                add(.decision,0,"결정할 사항 \(open.count)건에 답해 주세요","\(stages[0]) · " + brief(open[0]) + (open.count > 1 ? " 외 \(open.count-1)건" : ""))
            } else if f.step < 3 && f.ready && f.waiting && f.blocker == nil {
                add(.approval,f.step,"\(stages[f.step]) 결과를 승인해 주세요","승인하면 \(stages[f.step+1]) 단계를 시작합니다.")
            } else if f.confirming {
                // 알림은 잠금 화면에도 보일 수 있으므로 파일의 이름은 넣지 않는다.
                let count = f.commandChanges?[3]?.count ?? 0
                add(.next,3,"구현 결과를 확인해 주세요",(count > 0 ? "명령이 기존 테스트 \(count)개를 바꿨습니다. " : "") + (f.unreflected ? "고칠 내용을 전달했지만 에이전트가 고친 파일이 없습니다. " : "") + "변경 파일을 확인한 뒤 ‘\(stages[f.nextStep])로 이동’을 누르면 이어집니다.",request:"3.confirm")
            } else if starting {
                add(.next,3,"구현을 시작해 주세요","상세 설계가 끝났습니다. ‘구현 시작’을 누르면 담당 에이전트가 코드를 작성합니다.",request:"3.start")
            } else if let next {
                // 단계 안에서 상태가 바뀌면 예전 알림을 지우고 새로 알리도록 식별자에 버튼을 넣는다.
                let name = stages[f.step], (title,body) = switch next {
                case .generate: f.reviewNote(f.step) != nil ? ("\(name)를 수정해 주세요","‘테스트 수정’을 누르면 담당 에이전트가 요청한 내용을 반영합니다.") : ("\(name)를 생성해 주세요",(f.step == 4 ? "구현이 끝났습니다. " : "") + "‘테스트 생성’을 누르면 담당 에이전트가 테스트 파일을 작성합니다.")
                case .run: ("\(name)를 실행해 주세요","테스트 파일이 준비되어 있습니다. 실행 설정을 확인하고 ‘테스트 실행’을 눌러 주세요.")
                case .record: ("\(name) 결과를 기록해 주세요","배치와 내부 처리는 자동으로 실행하지 않습니다. 직접 실행한 뒤 ‘검증 항목’에서 결과를 기록해 주세요.")
                case .redesign: ("상대 API가 정해진 뒤 설계를 다시 해 주세요","기다리는 API · " + brief(f.awaitedAPIs.map { "\($0.id) \($0.api)" }.joined(separator:", ")))
                case .move: (group ? "\(name) 결과를 확인해 주세요" : "\(stages[f.nextStep]) 단계로 이동해 주세요","\(name)를 통과했습니다. " + (f.unitHold.map { $0 + " " } ?? "") + "‘\(f.moveTitle)’을 누르면 이어집니다.")
                }
                add(.next,f.step,title,body,request:"\(f.step).\(next.rawValue)")
            }
        }
        todo = list
    }
    fileprivate func news(since old:NoticeStory) -> [Notice] {
        var list = [Notice]()
        func add(_ kind:NoticeKind,_ stage:Int,_ title:String,_ body:String,request:String? = nil) {
            list.append(Notice(kind:kind,story:id,stage:stage,request:request,title:title,place:place,body:body))
        }
        if done && !old.done { add(.done,step,"\(unit)를 완료했습니다","모든 단계를 마치고 완료로 옮겼습니다.") }
        else if next == .move && old.next != .move { add(.progress,step,"\(stages[step])를 통과했습니다",group ? "결과를 확인하면 다음 기능으로 이어집니다." : "\(stages[nextStep]) 단계로 이동할 수 있습니다.") }
        else if next == .run && old.next != .run && step == old.step { add(.progress,step,"\(stages[step]) 파일을 만들었습니다","테스트를 실행할 수 있습니다.") }
        else if step > old.step && (old.step < 4 || old.step == 4 && old.next != .move) {   // 단위 테스트를 자동으로 통과하면 .move를 거치지 않는다.
            if group && step > 4 { add(.progress,4,"\(stages[4])를 통과했습니다","모든 기능이 통과하면 통합 테스트를 함께 진행합니다."); return list }
            add(.progress,step-1,"\(stages[step-1]) 단계가 끝났습니다","다음은 \(stages[step]) 단계입니다.") }
        // 다시 요청하기 전까지 값이 남아 있으므로 할 일로 세지 않는다.
        if let amendment, old.amendment == nil { add(.problem,0,amendment.hasPrefix("빠진 내용을") ? "빠진 내용을 더하지 못했습니다" : "추가한 요구사항을 분석하지 못했습니다","\(stages[0]) · " + brief(amendment),request:"amendment") }
        return list
    }
}

/// 이전 상태와 비교해 새로 알릴 것과 알림 센터에서 지울 것을 고른다. old가 nil이면(앱을 실행한 직후) 알리지 않는다.
func noticeChanges(from old:[NoticeStory]?,to new:[NoticeStory],viewing:UUID?,on:Set<NoticeKind>) -> (post:[Notice],clear:[String]) {
    guard let old else { return ([],[]) }
    let before = Dictionary(old.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first }), known = Set(old.flatMap(\.todo).map(\.id))
    var seen = Set<UUID>(), post = [Notice]()
    for story in new where seen.insert(story.id).inserted && story.id != viewing {
        let fresh = story.todo.filter { !known.contains($0.id) && on.contains($0.kind) }, asked = fresh.contains { $0.kind == .next }
        // 같은 일을 할 일로 알리면 진행 소식으로 다시 알리지 않는다.
        post += fresh + (before[story.id].map(story.news) ?? []).filter { on.contains($0.kind) && !(asked && $0.kind == .progress) }
    }
    // 소식은 할 일과 달리 처리할 것이 없으므로 스토리를 보거나 삭제하면 지운다.
    let read = Set(before.keys).subtracting(seen).union(viewing.map { [$0] } ?? []).flatMap { ["\($0).progress","\($0).done","\($0).problem.amendment"] }
    return (post,known.subtracting(openNotices(new,on:on).map(\.id)).union(read).sorted())
}
/// 켜진 종류의 할 일. Dock 개수와 실행 직후의 정리에 쓴다.
func openNotices(_ stories:[NoticeStory],on:Set<NoticeKind>) -> [Notice] { stories.flatMap(\.todo).filter { on.contains($0.kind) } }
func enabledNotices(_ saved:[String:Bool]) -> Set<NoticeKind> { Set(NoticeKind.allCases.filter { saved[$0.rawValue] ?? $0.todo }) }
/// 할 일마다 기다리기 시작한 시각. 명령은 요청에 시각이 있으므로 저장하지 않는다.
/// known은 직전 확인의 할 일이고, 앱을 실행한 직후에는 nil이다. 전부터 있던 할 일은 언제 생겼는지 모르므로 시각을 넣지 않는다.
func noticeWaits(_ saved:[String:Date]?,_ todo:[Notice],known:Set<String>?,now:Date) -> [String:Date]? {
    var waits = [String:Date]()
    for notice in todo where notice.kind != .command { waits[notice.id] = saved?[notice.id] ?? (known?.contains(notice.id) == false ? now : nil) }
    return waits.isEmpty ? nil : waits
}
/// 태스크와 그 기능들의 할 일. 기능의 할 일이 생긴 시각도 태스크에 저장한다.
func noticeTodos(_ f:Feature,_ todo:[UUID:[Notice]]) -> [Notice] { f.workIDs.flatMap { todo[$0] ?? [] } }
/// "확인이 필요한 것"의 줄. 한 태스크의 명령은 가장 오래된 것 하나로 합치고 나머지의 수를 more에 넣는다. 오래 기다린 것이 먼저이다.
/// 시각을 모르는 것은 앱을 켜기 전부터 기다려 가장 오래 멈췄을 수 있으므로 맨 앞에 원래 순서대로 놓는다. 명령은 요청에 시각이 있으므로 해당하지 않는다.
func noticeRows(_ stories:[NoticeStory],since:[String:Date]) -> [(notice:Notice,since:Date?,more:Int)] {
    func date(_ notice:Notice) -> Date { since[notice.id] ?? (notice.kind == .command ? .distantFuture : .distantPast) }
    let rows = stories.flatMap { story in
        let commands = story.todo.filter { $0.kind == .command }, first = commands.min { date($0) < date($1) }
        return (first.map { [($0,commands.count - 1)] } ?? []) + story.todo.filter { $0.kind != .command }.map { ($0,0) }
    }
    return rows.enumerated().sorted { (date($0.element.0),$0.offset) < (date($1.element.0),$1.offset) }.map { ($0.element.0,since[$0.element.0.id],$0.element.1) }
}
/// "20초째 기다림", "3분째 기다림", "1시간 40분째 기다림". 1분이 넘으면 초는 버린다.
func waitText(since:Date,now:Date) -> String {
    let seconds = Int(now.timeIntervalSince(since))
    return AnalysisJob.elapsed(seconds < 60 ? seconds : seconds / 60 * 60) + "째 기다림"
}

/// 그 태스크를 보고 있을 때나 앱이 꺼진 동안 생겨 배너가 가지 않은 명령 승인 요청을 고른다.
struct MissedNotices {
    private var sent = Set<String>(), left: ContinuousClock.Instant?   // 배너를 보낸 요청, 비활성이 된 시각
    mutating func due(_ open:[Notice],sending post:[Notice],active:Bool,now:ContinuousClock.Instant) -> [Notice] {
        sent.formUnion(post.map(\.id))
        if active { left = nil; return [] }
        let since = left ?? now; left = since
        guard now - since >= .seconds(5) else { return [] }
        return open.filter { $0.kind == .command && sent.insert($0.id).inserted }
    }
    /// 알림 센터의 목록에서 지울 것을 돌려주고, 남기는 것은 보낸 것으로 기억한다.
    mutating func stale(_ delivered:[String],keeping:(String) -> Bool) -> [String] {
        sent.formUnion(delivered.filter(keeping))
        return delivered.filter { !keeping($0) }
    }
}

enum NoticeAccess { case unknown, undecided, off, silent, on }
/// 시트가 열려 있는 창의 수. modal을 쓰지 않는 시트도 센다.
@MainActor func openSheets() -> Int { NSApplication.shared.windows.count { $0.attachedSheet != nil } }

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
    /// 알림에서 거부한 명령 승인 요청. 화면이 준비되면 Workspace가 가져가고 비운다. 명령의 위험을 모두 보여 줄 수 없으므로 알림에서는 허용하지 않는다.
    var denied = [String]()
    /// 응답이 거부이면 그 요청. 이전 버전이 남긴 알림의 "이번만 허용"(allow)을 포함해 나머지는 화면만 연다.
    nonisolated static func denial(_ action:String,_ request:String?) -> String? { action == "deny" ? request : nil }
    var stories: [NoticeStory]?   // 마지막으로 확인한 상태. 다음 확인에서 비교할 기준이다.
    private var wanted = [String:Notice](), cleared = Set<String>()
    var missed = MissedNotices()
    private var asking: Task<Bool,Never>?
    private(set) var activity: NSObjectProtocol?
    var on: Set<NoticeKind> { enabledNotices(choices) }

    // 앱 실행이 끝나기 전에 delegate가 있어야 알림을 눌러 실행한 경우에도 응답을 받는다. 권한은 이유를 알 수 있을 때 묻도록 여기서 묻지 않는다.
    func start() {
        center?.delegate = self
        center?.setNotificationCategories([UNNotificationCategory(identifier:"command",actions:[UNNotificationAction(identifier:"deny",title:"거부")],intentIdentifiers:[])])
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
        if notice.kind == .command { content.categoryIdentifier = "command" }
        try? await center.add(UNNotificationRequest(identifier:notice.id,content:content,trigger:nil))
        if wanted[notice.id] == nil { center.removeDeliveredNotifications(withIdentifiers:[notice.id]) }
    }
    /// 이전 실행에서 남은 알림 가운데 지금 할 일이 아닌 것을 지운다.
    func prune(keeping ids:Set<String>) {
        guard let center else { return }
        Task {
            let delivered = await center.deliveredNotifications().map(\.request.identifier)
            let old = missed.stale(delivered) { ids.contains($0) || wanted[$0] != nil }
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
            if let request = Self.denial(action,request) { denied.append(request); return }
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
    /// 디자인 근거를 찾는 작업은 단계를 바꾸지 않으므로 실행 중으로 보지 않는다. 그러지 않으면 끝날 때 이미 알린 할 일을 다시 알린다.
    /// 기능별로 진행하는 태스크이면 기능마다 하나씩 더한다.
    var noticeStories: [NoticeStory] {
        var works = [Feature]()
        for item in items { works.append(item); if item.grouped { works += (item.groups ?? []).compactMap { item.slice($0.id) } } }
        return works.compactMap(notice) + stories.map { NoticeStory($0,busy:tasks[$0.id] != nil) }
    }
    private func notice(_ item:Feature) -> NoticeStory? {
        let job = jobs[item.workID], commands = commandRequests(item.workID).map { ($0.id,job?.stage ?? item.step,$0.record.command) }
        return NoticeStory(item,busy:tasks[item.workID] != nil && job?.designs != true,commands:commands,changed:items.changedAPIs(for:item),missing:items.missingAPIs(for:item)?.apis ?? [],waiting:item.taskID != nil && item.workID.flatMap { id in items.place(id).flatMap { buildWait($0,id) } } != nil,starting:item.taskID != nil && item.workID.flatMap { id in items.place(id).map { items[$0].needsStart(id) } } == true)
    }
    /// 사용자가 지금 보고 있는 스토리
    var viewing: UUID? {
        guard NSApplication.shared.isActive, NSApplication.shared.keyWindow != nil, !["설정","프로젝트 설정","새 스토리"].contains(modal) else { return nil }
        guard showAgents else { return openedStory?.id ?? f.workID }
        return session.flatMap { jobs[$0] != nil ? $0 : nil }
    }
    func checkNotices() {
        readRequests()
        for request in Notifier.shared.denied { answer(.deny,to:request) }
        Notifier.shared.denied = []
        let notifier = Notifier.shared, stories = noticeStories, on = notifier.on, open = openNotices(stories,on:on)
        let change = noticeChanges(from:notifier.stories,to:stories,viewing:viewing,on:on)
        notifier.apply(change)
        notifier.apply((notifier.missed.due(open,sending:change.post,active:NSApplication.shared.isActive,now:.now),[]))
        if notifier.stories == nil { notifier.prune(keeping:Set(open.map(\.id))) }
        recordWaits(stories,known:notifier.stories.map { Set($0.flatMap(\.todo).map(\.id)) })
        notifier.stories = stories
        notifier.badge(open.count); notifier.keepAwake(watching || AnalysisQueue.shared.busy)   // 태스크를 나누는 작업, 질문 설명, 저장소 분석도 포함한다.
        openNotice()
    }
    /// 할 일이 새로 생긴 시각을 태스크와 스토리에 저장한다. 1초마다 불리므로 달라졌을 때만 바꾼다.
    private func recordWaits(_ list:[NoticeStory],known:Set<String>?) {
        guard !locked else { return }
        let todo = Dictionary(list.map { ($0.id,$0.todo) },uniquingKeysWith:{ first,_ in first }), now = Date(); var changed = false
        for i in items.indices {
            let waits = noticeWaits(items[i].waits,noticeTodos(items[i],todo),known:known,now:now)
            if waits != items[i].waits { items[i].waits = waits; changed = true }
        }
        for i in stories.indices {
            let waits = noticeWaits(stories[i].waits,todo[stories[i].id] ?? [],known:known,now:now)
            if waits != stories[i].waits { stories[i].waits = waits; changed = true }
        }
        if changed { save() }
    }
    func openNotice() {
        let notifier = Notifier.shared
        // 첫 확인 전에는 onAppear가 화면을 다시 정하므로 기다린다.
        guard let target = notifier.opened, notifier.stories != nil else { return }
        let i = items.place(target.story)
        guard i != nil || stories[target.story] != nil else { notifier.opened = nil; return }
        // 알림이 가리키는 검토 창이 이미 열려 있다. 남겨 두면 검토를 마친 뒤에 화면이 다시 바뀐다.
        if modal == "요구사항 변경 검토" && i == index && target.stage == 0 { notifier.opened = nil; return }
        // 그 밖의 창은 입력 중일 수 있으므로 닫힐 때까지 기다린다.
        guard ["","변경 내역","버전 비교","실행 기록","설계와 테스트 비교","검증 요약","달라진 API"].contains(modal) else { return }
        // 문서 내보내기 창은 modal을 쓰지 않는다. 열려 있을 때 이동하면 다른 스토리의 문서를 저장하게 된다. 읽기 전용 창 위에 열린 경우도 기다린다.
        guard openSheets() <= (modal.isEmpty ? 0 : 1) else { return }
        notifier.opened = nil; modal = ""
        // 이미 답했거나 끝난 요청이면 아래에서 그 스토리의 화면을 연다.
        if target.kind == .command, commandRequests(target.story).contains(where:{ $0.id == target.request }) { showAgents = true; session = target.story; notifier.selectedRequest = target.request; return }
        openTodo(target.story,stage:target.stage,kind:target.kind)
    }
    /// 할 일이 있는 단계를 연다. story가 기능의 id이면 그 태스크를 열고 기능을 고른다. 알림과 Agent 화면의 "확인이 필요한 것"이 함께 쓴다.
    func openTodo(_ story:UUID,stage:Int,kind:NoticeKind) {
        guard let i = items.place(story) else { focus(index,story:story); return }   // 태스크를 나누는 스토리
        focus(i,group:items[i].workID == story ? nil : story); selected = stage
        if kind == .decision { tab = 6 }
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
        let kinds = NoticeKind.allCases.filter { $0.todo == todo }, on = enabledNotices(choices)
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

    // 다른 태스크의 API를 기다리는 동안에는 예전 설계가 있어도 승인을 요청하지 않는다. 기다림이 끝나면 다시 요청한다.
    let designed1 = edited(ready) { $0.step = 1; $0.designLevel = 1; $0.edits = [0:Feature.samples[2].plans[0]]; $0.part = StoryPart(story:UUID(),storyTitle:"도서 신청",quotes:[]) }, held = edited(designed1) { $0.part?.held = true }
    assert(NoticeStory(designed1,busy:false)?.todo.map(\.id) == ["\(id).approval.1"] && held.state(busy:false) == .held && NoticeStory(held,busy:false)?.todo == [])
    assert(change([ready],[held],on:all).post.map(\.kind) == [.progress] && change([designed1],[held]).clear == ["\(id).approval.1"] && change([held],[designed1]).post.map(\.id) == ["\(id).approval.1"])
    assert(NoticeStory(edited(held) { $0.designLevel = 0; $0.edits = nil },busy:false)?.todo == [])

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
    let undone = [(0,0,false,false),(3,0,false,false),(3,1,false,false),(0,1,false,false),(3,0,true,false),(3,1,true,false),(0,1,true,false),(0,0,true,false),(0,0,false,true),(3,0,false,true),(3,1,true,true),(0,0,true,true)].map { AnalysisJob.undone($0.0,kept:$0.1,failed:$0.2,again:$0.3) }
    assert(undone == ["",
        "\n에이전트가 바꾼 파일 3개를 작업 전 상태로 되돌렸습니다. 이력에서 확인할 수 있습니다.",
        "\n에이전트가 바꾼 파일 3개를 작업 전 상태로 되돌렸고, 1개는 그대로 두었습니다. 이력에서 확인할 수 있습니다.",
        "\n확인이 필요한 파일 1개를 그대로 두었습니다. 이력에서 확인해 주세요.",
        "\n에이전트가 바꾼 파일 3개를 작업 전 상태로 되돌렸습니다. 되돌리지 못한 파일도 있습니다. 이력에서 확인해 주세요.",
        "\n에이전트가 바꾼 파일 3개를 작업 전 상태로 되돌렸고, 1개는 그대로 두었습니다. 되돌리지 못한 파일도 있습니다. 이력에서 확인해 주세요.",
        "\n확인이 필요한 파일 1개를 그대로 두었습니다. 되돌리지 못한 파일도 있습니다. 이력에서 확인해 주세요.",
        "\n에이전트가 바꾼 파일을 모두 되돌리지는 못했습니다. 이력에서 확인해 주세요.",
        "\n직접 고친 파일 가운데 에이전트가 다시 바꾼 파일이 있습니다. 이력에서 확인해 주세요.",
        "\n에이전트가 바꾼 파일 3개를 작업 전 상태로 되돌렸습니다. 직접 고친 파일 가운데 에이전트가 다시 바꾼 파일이 있습니다. 이력에서 확인해 주세요.",
        "\n에이전트가 바꾼 파일 3개를 작업 전 상태로 되돌렸고, 1개는 그대로 두었습니다. 되돌리지 못한 파일도 있습니다. 직접 고친 파일 가운데 에이전트가 다시 바꾼 파일이 있습니다. 이력에서 확인해 주세요.",
        "\n에이전트가 바꾼 파일을 모두 되돌리지는 못했습니다. 직접 고친 파일 가운데 에이전트가 다시 바꾼 파일이 있습니다. 이력에서 확인해 주세요."],undone.joined(separator:"\n"))
    // 예전에는 한 줄로 이어서 저장했다. 어느 쪽이든 중단한 작업은 알리지 않고 알림의 본문도 같다.
    let joined = undone.map { $0.replacingOccurrences(of:"\n",with:" ") }
    for text in undone + joined {
        let stopped = edited(ready) { $0.analysisError = "작업을 중단했습니다." + text }
        assert(change([ready],[stopped],was:true) == ([],[]) && NoticeStory(stopped,busy:false)?.todo == [])
    }
    for (text,old) in zip(undone,joined) {
        for cause in ["실행 시간이 초과되었습니다.","검증을 통과하지 못했습니다.\n실행 기록을 확인해 주세요."] {
            let parts = AnalysisJob.failure(cause + text); assert(parts.cause == cause && parts.undone == (text.isEmpty ? nil : String(text.dropFirst())),cause + text)
            assert(AnalysisJob.failure(cause + old) == (cause + old,nil),cause + old)
            assert(NoticeStory(edited(ready) { $0.analysisError = cause + text },busy:false)?.todo == NoticeStory(edited(ready) { $0.analysisError = cause + old },busy:false)?.todo,cause + text)
        }
    }
    assert(NoticeStory(edited(ready) { $0.analysisError = String(repeating:"가",count:200) },busy:false)?.todo.first?.body == String(repeating:"가",count:140) + "…")
    // 비밀 값이 있는 줄은 본문에 넣지 않는다.
    for (text,body) in [("연결 실패\npassword=hunter2","연결 실패"),("Authorization: Bearer hunter2","Orch에서 내용을 확인해 주세요."),("비밀번호: hunter2","Orch에서 내용을 확인해 주세요.")] {
        assert(NoticeStory(edited(ready) { $0.analysisError = text },busy:false)?.todo.first?.body == body,text)
    }

    // 종류별 설정. 끄면 알리지 않고 이미 보낸 것은 지운다. 다시 켜도 예전 일을 한꺼번에 알리지 않는다.
    assert(change([fresh],[ready],on:base.subtracting([.approval])).post.isEmpty && change([ready],[ready],on:base.subtracting([.approval])).clear == [approval] && change([ready],[ready]).post.isEmpty)
    assert(openNotices([NoticeStory(ready,busy:false)!],on:base).map(\.id) == [approval] && openNotices([NoticeStory(ready,busy:false)!],on:[.problem]).isEmpty)
    assert(base == [.command,.approval,.decision,.next,.problem] && enabledNotices(["approval":false,"done":true,"sound":false,"없는 종류":true]) == [.command,.decision,.next,.problem,.done])
    // 종류를 추가하기 전에 저장한 값은 그대로 두고, 저장하지 않은 종류만 기본값을 쓴다.
    assert(enabledNotices(["command":true,"approval":false,"decision":true,"problem":false,"progress":true,"done":false]) == [.command,.decision,.next,.progress] && enabledNotices(["next":false]) == base.subtracting([.next]))

    // 테스트 단계: 사용자가 버튼을 눌러야 이어지는 상태를 할 일 하나로 알린다. 등록한 파일이 디스크에 없어도 결과가 같다.
    func passing(_ f:Feature) -> Feature { edited(f) { f in for test in f.checks(f.step) { f.record(test.id,passed:true,note:"ok") }; f.unitEvidence = "통과"; f.qualityConfirmed = true } }
    func todo(_ f:Feature,busy:Bool = false) -> [Notice] { NoticeStory(f,busy:busy)!.todo }
    let sample = Feature.samples[2], quiet = all.subtracting([.next])
    let built = edited(sample) { $0.workID = id; $0.designLevel = 2; $0.edits = Dictionary(uniqueKeysWithValues:zip(sample.requirementIndices,sample.plans)); $0.step = 3 }
    let testing = edited(built) { $0.step = 4 }, files = edited(testing) { $0.testFiles = [4:["a_test.py"],5:["b_test.py"],6:["c_test.py"]] }, tested = passing(files), later = edited(tested) { $0.step = 5 }
    let generate = "\(id).next.4.generate", run = "\(id).next.4.run", move = "\(id).next.4.move"
    assert(files.testRoot == nil && tested.testRoot == nil && [built,testing,files,tested,later].map { todo($0).map(\.id) } == [[],[generate],[run],[move],["\(id).next.5.run"]])
    // 구현을 통과했지만 자동으로 넘어가지 않으면 이유와 함께 확인을 요청한다. 자동으로 넘어가면 알리지 않는다.
    let implemented = edited(built) { $0.finishImplementation(["a.swift"],sources:["a.swift"]) }, confirm = "\(id).next.3.confirm", ending = "변경 파일을 확인한 뒤 ‘단위 테스트로 이동’을 누르면 이어집니다."
    assert(implemented.continues && !implemented.confirming && todo(implemented).isEmpty && implemented.status == "진행 중")
    let altered = edited(implemented) { $0.commandChanges = [3:["secret_test.py","b_test.py"]] }, ignored = edited(built) { $0.revisions[3] = "고쳐 주세요."; $0.finishImplementation([],sources:["a.swift"]) }, twice = edited(ignored) { $0.commandChanges = altered.commandChanges }
    let tests = "명령이 기존 테스트 2개를 바꿨습니다. ", request = "고칠 내용을 전달했지만 에이전트가 고친 파일이 없습니다. "
    for (f,reason) in [(altered,tests),(ignored,request),(twice,tests + request)] {
        made = change([built],[f],on:all,was:true)
        assert(made.post.map(\.id) == [confirm] && made.clear.isEmpty && made.post[0].kind == .next && made.post[0].stage == 3 && made.post[0].title == "구현 결과를 확인해 주세요" && made.post[0].body == reason + ending,"\(made)")
        assert(f.state(busy:false) == .waiting && f.status == "확인 대기" && todo(f) == made.post && openNotices([NoticeStory(f,busy:false)!],on:base).map(\.id) == [confirm],f.status)
        // 같은 상태의 반복과 보고 있는 스토리는 알리지 않는다. 다시 실행하면 지우고, 다시 멈추면 또 알리고, 다음 단계로 이동하면 지운다.
        assert(change([f],[f],on:all) == ([],[]) && change([built],[f],viewing:id,was:true).post.isEmpty && change([built],[f],on:quiet,was:true).post.isEmpty)
        assert(change([f],[f],on:all,busy:true) == ([],[confirm]) && change([f],[f],on:all,was:true).post.map(\.id) == [confirm])
        let moved = edited(f) { $0.advance() }; made = change([f],[moved],on:all); assert(moved.step == 4 && made.post.map(\.id) == [generate] && made.clear == [confirm],"\(moved.step) \(made)")
        // 실패하거나 직접 중단했으면 확인을 요청하지 않는다.
        assert(todo(edited(f) { $0.failed = true }).map(\.id) == ["\(id).problem.3"] && todo(edited(f) { $0.analysisError = "오류" }).map(\.id) == ["\(id).problem.3"] && todo(edited(f) { $0.analysisError = "작업을 중단했습니다." }).isEmpty)
    }
    // 구현이 끝나면 생성, 파일을 만들면 실행, 통과하면 이동을 알린다. 같은 일을 진행 소식으로 다시 알리지 않는다.
    made = change([built],[testing],on:all,was:true)
    assert(made.post.map(\.id) == [generate] && made.post[0].stage == 4 && made.post[0].title == "단위 테스트를 생성해 주세요" && made.post[0].body == "구현이 끝났습니다. ‘테스트 생성’을 누르면 담당 에이전트가 테스트 파일을 작성합니다.")
    made = change([testing],[files],on:all,was:true)
    assert(made.post.map(\.id) == [run] && made.post[0].title == "단위 테스트를 실행해 주세요" && made.post[0].body == "테스트 파일이 준비되어 있습니다. 실행 설정을 확인하고 ‘테스트 실행’을 눌러 주세요.")
    made = change([files],[tested],on:all,was:true)
    assert(made.post.map(\.id) == [move] && made.post[0].title == "통합 테스트 단계로 이동해 주세요" && made.post[0].body == "단위 테스트를 통과했습니다. ‘통합 테스트로 이동’을 누르면 이어집니다.")
    assert(change([tested],[tested],on:all,was:true).post.map(\.id) == [move] && change([built],[testing],was:true).post.map(\.id) == [generate])
    assert(todo(edited(later) { $0.testFiles = [:] })[0].body == "‘테스트 생성’을 누르면 담당 에이전트가 테스트 파일을 작성합니다." && todo(passing(edited(tested) { $0.step = 6 }))[0].title == "리뷰 단계로 이동해 주세요")
    // 반영하지 않은 리뷰 의견이 있으면 같은 식별자로 테스트 수정을 알린다.
    let reviewed = edited(testing) { $0.revisions[4] = "빈 목록"; $0.testFiles = [4:[]] }
    assert(todo(reviewed).map(\.id) == [generate] && todo(reviewed)[0].title == "단위 테스트를 수정해 주세요" && todo(reviewed)[0].body == "‘테스트 수정’을 누르면 담당 에이전트가 요청한 내용을 반영합니다." && reviewed.status == "수정 대기" && testing.status == "생성 대기")
    assert(change([files],[edited(tested) { $0.amendmentError = "형식이 맞지 않습니다." }],on:all,was:true).post.map(\.kind) == [.next,.problem])   // 진행 소식만 뺀다.
    // API가 없으면 통합 테스트를 건너뛴다. 문구의 단계가 실제로 이동하는 단계와 같고, 배치는 직접 확인한 결과를 기록하게 한다.
    func without(_ kind:String) -> Feature { edited(files) { f in f.edits = f.edits?.mapValues { var p = $0; p.endpoint = ""; p.customResponses = []; p.noAPI = NoAPI(reason:"이유",targets:[.init(kind:kind,name:"이름",change:"변경")]); return p } } }
    for (f,step) in [(files,5),(without("화면"),6),(without("배치"),6)] {
        let f = edited(f) { $0.completedTasks = Set($0.requirements.indices); $0.implementationNote = "변경" }, done = passing(f), moved = edited(done) { $0.advance() }
        assert(moved.step == step && todo(done)[0].title == "\(stages[step]) 단계로 이동해 주세요" && todo(done)[0].body.contains("‘\(stages[step])로 이동’") && change([f],[done],on:quiet,was:true).post.map(\.body) == ["\(stages[step]) 단계로 이동할 수 있습니다."])
    }
    let batch = edited(without("배치")) { $0.step = 6; $0.testFiles = nil }, recorded = passing(batch)
    made = change([batch],[recorded],on:all)
    assert(todo(batch).map(\.id) == ["\(id).next.6.record"] && todo(batch)[0].title == "시스템 테스트 결과를 기록해 주세요" && made.post.map(\.title) == ["리뷰 단계로 이동해 주세요"] && made.clear == ["\(id).next.6.record"])
    // 버튼을 누르면 지우고 세지 않는다. 같은 상태의 반복과 보고 있는 스토리는 알리지 않는다.
    for (f,step) in [(testing,generate),(files,run),(tested,move)] {
        assert(change([f],[f],on:all,busy:true) == ([],[step]) && openNotices([NoticeStory(f,busy:true)!],on:all).isEmpty && change([f],[f],on:all) == ([],[]) && change([f],[f],viewing:id,was:true).post.isEmpty,step)
    }
    made = change([tested],[later],on:all)
    assert(made.post.map(\.id) == ["\(id).next.5.run"] && made.clear == [move])
    // 실패, 직접 중단, 리뷰, 완료에는 만들지 않는다.
    let defect = edited(files) { $0.failed = true; $0.testError = "테스트가 실패했습니다." }, review = edited(tested) { $0.step = 7 }, finished = edited(review) { $0.complete() }
    made = change([files],[defect],on:all,was:true)
    assert(made.post.map(\.id) == ["\(id).problem.4"] && made.post[0].title == "단위 테스트 단계를 확인해 주세요" && todo(edited(files) { $0.failed = true })[0].body == "테스트 실패")
    for f in [files,tested] { for text in ["작업을 중단했습니다.","테스트를 중단했습니다."] { assert(change([f],[edited(f) { $0.testError = text }],on:all,was:true) == ([],[]) && change([f],[edited(f) { $0.analysisError = text }],on:all,was:true) == ([],[])) } }
    assert(todo(review).isEmpty && todo(finished).isEmpty)

    // 할 일을 끄고 진행 소식을 켜면 소식으로 알린다. 모두 같은 식별자를 써서 새 소식이 예전 소식을 대신한다.
    made = change([built],[testing],on:quiet,was:true)
    assert(made.post.map(\.id) == ["\(id).progress"] && made.post[0].stage == 3 && made.post[0].title == "구현 단계가 끝났습니다" && change([built],[files],on:quiet).post == made.post)
    made = change([testing],[files],on:quiet,was:true)
    assert(made.post.map(\.id) == ["\(id).progress"] && made.post[0].stage == 4 && made.post[0].title == "단위 테스트 파일을 만들었습니다" && made.post[0].body == "테스트를 실행할 수 있습니다.")
    made = change([files],[tested],on:quiet,was:true)
    assert(made.post.map(\.id) == ["\(id).progress"] && made.post[0].title == "단위 테스트를 통과했습니다" && made.post[0].body == "통합 테스트 단계로 이동할 수 있습니다." && change([tested],[tested],on:quiet,was:true).post == made.post)
    assert(change([files],[later],on:quiet,was:true).post.map(\.title) == ["단위 테스트 단계가 끝났습니다"])   // 자동으로 통과해서 넘어감
    assert(change([files],[defect],on:quiet,was:true).post.map(\.kind) == [.problem] && change([tested],[later],on:quiet).post.isEmpty && change([files],[files],on:quiet).post.isEmpty)
    assert(change([review],[finished],on:all).post.map(\.id) == ["\(id).done"] && change([review],[finished]).post.isEmpty && change([finished],[finished],on:all) == ([],[]))
    // 앞 단계로 돌아가는 것은 소식이 아니다.
    assert(change([finished],[testing],on:quiet).post.isEmpty && change([testing],[built],on:all) == ([],[generate]))

    // 요구사항 추가: 검토할 내용은 할 일이고, 실패는 한 번만 알린다. 다른 작업을 실행했다가 끝나도 다시 알리지 않는다.
    let proposed = edited(built) { $0.proposal = Amendment(added:ready.requirements,decisions:[],modified:[:]) }
    made = change([built],[proposed])
    assert(made.post.map(\.id) == ["\(id).approval.amendment"] && made.post[0].body == "요구사항 · 추가 1건, 수정 0건" && made.post[0].stage == 0)
    assert(change([proposed],[built]).clear == ["\(id).approval.amendment"] && NoticeStory(edited(ready) { $0.proposal = proposed.proposal },busy:false)?.todo.map(\.id) == [approval])
    assert(change([proposed],[proposed],busy:true) == ([],[]) && change([proposed],[proposed],was:true) == ([],[]) && NoticeStory(edited(finished) { $0.proposal = proposed.proposal },busy:false)?.todo.map(\.id) == ["\(id).approval.amendment"])
    // 추가한 요구사항을 분석하는 동안에도 현재 단계는 그대로이므로 시작할 때 지우거나 끝날 때 다시 알리지 않는다.
    let designed = edited(built) { $0.step = 1 }
    assert(NoticeStory(designed,busy:false)?.todo.map(\.id) == ["\(id).approval.1"])
    for f in [designed,defect,testing,files,tested] {
        let adding = edited(f) { $0.pendingJob = UUID(); $0.lastStage = 0 }
        assert(change([f],[adding],on:all,busy:true) == ([],[]) && change([adding],[f],on:all,was:true) == ([],[]) && NoticeStory(adding,busy:true)?.busy == true)
    }
    assert(change([designed],[edited(designed) { $0.pendingJob = UUID(); $0.lastStage = 1 }],busy:true).clear == ["\(id).approval.1"] && change([ready],[edited(ready) { $0.pendingJob = UUID(); $0.lastStage = 0 }],busy:true).clear == [approval])
    let refused = edited(built) { $0.amendmentError = "요구사항 추가를 취소했습니다. 형식이 맞지 않습니다." }
    made = change([built],[refused])
    assert(made.post.map(\.id) == ["\(id).problem.amendment"] && made.post[0].body == "요구사항 · 요구사항 추가를 취소했습니다. 형식이 맞지 않습니다." && openNotices([NoticeStory(refused,busy:false)!],on:all).isEmpty)
    assert(change([refused],[refused],busy:true).post.isEmpty && change([refused],[refused],was:true).post.isEmpty && change([refused],[refused]).clear.isEmpty)
    assert(change([built],[edited(built) { $0.amendmentError = "요구사항 추가를 취소했습니다. 작업을 중단했습니다." }]).post.isEmpty)

    // 순서가 바뀌거나 같은 식별자가 두 번 있어도 결과가 같다. 스토리를 보면 소식을, 삭제하면 할 일까지 지운다.
    // 승인하기 전에 빠진 내용을 더하던 작업이면 제목이 다르다.
    assert(change([built],[edited(built) { $0.amendmentError = "빠진 내용을 더하지 못했습니다. 시간 초과" }]).post.map(\.title) == ["빠진 내용을 더하지 못했습니다"] && made.post[0].title == "추가한 요구사항을 분석하지 못했습니다")
    let other = edited(failed) { $0.workID = UUID() }, second = other.workID!, news = ["\(id).done","\(id).problem.amendment","\(id).progress"]
    assert(change([ready,other],[other,ready]) == ([],[]) && change([ready,ready],[ready,ready]) == ([],[]) && change([ready,testing],[ready,testing],on:all) == ([],[]))
    assert(change([ready,other],[other]) == ([],(news + [approval]).sorted()) && change([ready,other],[ready,other],viewing:id) == ([],news))
    assert(Set(news).isSuperset(of:[made.post[0].id] + change([files],[tested],on:quiet).post.map(\.id) + change([review],[finished],on:all).post.map(\.id)))
    assert(change([edited(fresh) { $0.workID = second },fresh],[ready,other]).post.map(\.id) == [approval,"\(second).problem.0"])

    // 사용하는 API가 바뀐 태스크: 다른 할 일과 따로 한 번만 알린다. 실행하는 동안과 완료한 뒤에는 알리지 않고, 정하면 지운다.
    var backend = designed1; backend.workID = UUID(); backend.title = "backend"
    func watch(_ f:Feature,busy:Bool = false,_ changed:[Feature]) -> [NoticeStory] { [NoticeStory(f,busy:busy,changed:changed)!] }
    func compare(_ old:[NoticeStory],_ new:[NoticeStory],viewing:UUID? = nil) -> (post:[Notice],clear:[String]) { noticeChanges(from:old,to:new,viewing:viewing,on:all) }
    let api = "\(id).problem.api"
    made = compare(watch(designed1,[]),watch(designed1,[backend]))
    assert(made.post.map(\.id) == [api] && made.clear.isEmpty && made.post[0].kind == .problem && made.post[0].stage == 1 && made.post[0].title == "사용하는 API가 바뀌었습니다" && made.post[0].body == "‘backend’의 API가 바뀌었습니다. 설계를 유지할지 다시 설계할지 정해 주세요." && made.post[0].place == "테스트 · 도서 신청 · 검색")
    assert(compare(watch(designed1,[backend]),watch(designed1,[backend])) == ([],[]) && compare(watch(designed1,[backend]),watch(designed1,[])) == ([],[api]) && compare(watch(designed1,[]),watch(designed1,[backend]),viewing:id).post.isEmpty)
    assert(watch(designed1,busy:true,[backend])[0].todo.isEmpty && watch(edited(designed1) { $0.step = 7; $0.complete() },[backend])[0].todo.isEmpty && NoticeStory(designed1,busy:false)?.todo.map(\.id) == ["\(id).approval.1"])
    assert(watch(edited(designed1) { $0.step = 1; $0.gates[1] = false },[backend])[0].todo.map(\.id) == [api])   // 자동 승인을 멈춘 태스크도 알린다.
    // 기다리는 API를 만드는 태스크가 없으면 자동 승인을 멈춘 태스크만 알린다. 직접 승인하는 태스크는 승인을 요청하는 알림이, API가 바뀐 태스크는 그 알림이 대신한다.
    let paused = edited(designed1) { $0.gates[1] = false }, none = "\(id).problem.api.missing"
    func wait(_ f:Feature,busy:Bool = false,_ changed:[Feature] = [],_ missing:[String] = ["‘backend’의 역할 조회 API","‘backend’의 이력 API"]) -> [NoticeStory] { [NoticeStory(f,busy:busy,changed:changed,missing:missing)!] }
    func ids(_ list:[NoticeStory]) -> [String] { list[0].todo.map(\.id) }
    made = compare(wait(paused,[],[]),wait(paused))
    assert(made.post.map(\.id) == [none] && made.clear.isEmpty && made.post[0].kind == .problem && made.post[0].stage == 1 && made.post[0].title == "기다리는 API를 만드는 태스크가 없습니다" && made.post[0].body == "기다리는 API · ‘backend’의 역할 조회 API, ‘backend’의 이력 API")
    assert(compare(wait(paused),wait(paused)) == ([],[]) && compare(wait(paused),wait(paused,[],[])) == ([],[none]) && ids(wait(designed1)) == ["\(id).approval.1"])
    assert(ids(wait(paused,[backend])) == [api] && compare(wait(paused),wait(paused,[backend])).post.map(\.id) == [api] && compare(wait(paused),wait(paused,[backend])).clear == [none])
    assert(ids(wait(paused,busy:true)).isEmpty && ids(wait(edited(paused) { $0.analysisError = "오류" })) == ["\(id).problem.1"])
    // 태스크의 완료는 태스크라고 부른다.
    let last7 = edited(designed1) { $0.step = 7 }
    assert(change([last7],[edited(last7) { $0.complete() }],on:all).post.map(\.title) == ["태스크를 완료했습니다"] && change([review],[finished],on:all).post.map(\.title) == ["스토리를 완료했습니다"])

    // 태스크를 나누지 못한 스토리. 나누는 중이거나 사용자가 중단했으면 알리지 않는다.
    var split = Story(project:"테스트",title:"도서 신청",spec:"원문",gates:[true,true,true],history:[]); let whole = split; split.splitError = "연결된 소스 폴더를\n읽지 못했습니다."
    let broken = "\(split.id).problem.0"
    made = compare([NoticeStory(whole,busy:true)],[NoticeStory(split,busy:false)])
    assert(made.post.map(\.id) == [broken] && made.post[0].title == "태스크를 나누지 못했습니다" && made.post[0].place == "테스트 · 도서 신청" && made.post[0].body == "연결된 소스 폴더를 읽지 못했습니다." && made.post[0].stage == 0 && made.post[0].story == split.id)
    assert(compare([NoticeStory(split,busy:false)],[NoticeStory(split,busy:false)]) == ([],[]) && compare([NoticeStory(split,busy:false)],[NoticeStory(split,busy:true)]).clear == [broken] && compare([NoticeStory(whole,busy:true)],[NoticeStory(split,busy:false)],viewing:split.id).post.isEmpty)
    var halted = whole; _ = halted.failSplit(CancellationError(),cancelled:true,retried:false)
    assert(halted.splitError != nil && NoticeStory(halted,busy:false).todo.isEmpty && compare([NoticeStory(whole,busy:true)],[NoticeStory(halted,busy:false)]) == ([],[]) && NoticeStory(whole,busy:false).todo.isEmpty)
    // 형식 오류의 자세한 내용은 알림에도 넣지 않는다.
    var format = whole; _ = format.failSplit(SplitFormatError(errorDescription:"tasks[0] · 오류"),cancelled:false,retried:true)
    assert(NoticeStory(format,busy:false).todo.map(\.id) == [broken] && !NoticeStory(format,busy:false).todo[0].body.contains("tasks["))

    // 명령: 전체를 그대로 보여 줄 수 있을 때만 본문이 명령이다. 실행 중에도 알린다.
    func command(_ text:String) -> Notice { Notice.command(testing,stage:3,request:"r1",command:text)! }
    let short = command("npm run build"), fifty = String(repeating:"a",count:50)
    assert(short.body == "npm run build" && short.id == "\(id).command.r1" && short.place == "구내식당 · 식단 별점 남기기 · 구현" && command(fifty).body == fifty)
    // 태스크의 위치에는 스토리와 태스크의 이름이 모두 있어 폴더 이름이 같은 두 태스크의 알림을 구분할 수 있다.
    let parts = ["도서 신청","대출 연장"].map { name in edited(ready) { $0.workID = UUID(); $0.title = "backend"; $0.part = StoryPart(story:UUID(),storyTitle:name,quotes:[]) } }
    assert(change([],parts).post.map(\.place).sorted() == ["테스트 · 대출 연장 · backend","테스트 · 도서 신청 · backend"] && Set(change([],parts).post.map(\.id)).count == 2)
    assert(parts.map { Notice.command($0,stage:3,request:"r1",command:"ls")!.place } == ["테스트 · 도서 신청 · backend · 구현","테스트 · 대출 연장 · backend · 구현"])
    for text in [fifty + "b","ls\nrm -rf x","ls\u{200B}","ls\t-a","ls 가","ls \u{202E}x"] {
        let long = command(text)
        assert(long.body.hasPrefix("명령 전체는 Orch에서 확인해 주세요. ") && long.body.hasSuffix("…") && !long.body.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) },text)
    }
    assert(command(String(repeating:"a",count:300)).body == "명령 전체는 Orch에서 확인해 주세요. " + String(repeating:"a",count:80) + "…")
    // 비밀 값이 있을 수 있는 명령은 내용을 숨긴다.
    for text in ["PASSWORD=hunter2 run","run --token hunter2","run --client-secret hunter2","curl -H 'Authorization: x' a","curl -H 'Cookie: sid=x' a","curl --cookie sid=x a","git clone https://admin:hunter2@host/a",String(repeating:"a ",count:60) + "--token hunter2","mysql 비밀번호: hunter2"," "] {
        assert(command(text).body == "명령 내용은 Orch에서 확인해 주세요.",text)
    }
    for text in ["mkdir -p a/b","git push -u origin main","docker run -p 3000:3000 app"] { assert(command(text).body == text,text) }
    let running = NoticeStory(testing,busy:true)!, asking = NoticeStory(testing,busy:true,commands:[("r1",3,"npm run build")])!, next = NoticeStory(testing,busy:true,commands:[("r2",3,"npm run build")])!
    assert(noticeChanges(from:[running],to:[asking],viewing:nil,on:base) == ([short],[]) && noticeChanges(from:[asking],to:[asking],viewing:nil,on:base) == ([],[]))
    assert(noticeChanges(from:[asking],to:[next],viewing:nil,on:base).post.map(\.id) == ["\(id).command.r2"] && noticeChanges(from:[asking],to:[running],viewing:nil,on:base) == ([],[short.id]))
    // 위치에는 저장소의 이름도 있어야 한다. 이름이 저장소와 같은 태스크에는 되풀이하지 않는다.
    func place(_ f:Feature,_ folder:String,_ title:String? = nil) -> String { Notice.command(edited(f) { $0.sourceFolder = folder; $0.title = title ?? $0.title },stage:3,request:"r1",command:"ls")!.place }
    assert(place(testing,"/w/library-api") == "구내식당 · 식단 별점 남기기 · library-api · 구현" && place(testing,"/w/api","api 개선").hasSuffix(" · api · 구현"))
    assert(place(parts[0],"/w/backend") == "테스트 · 도서 신청 · backend · 구현" && place(parts[0],"/w/backend","서버") == "테스트 · 도서 신청 · 서버 · backend · 구현")
    // 알림에서는 거부만 할 수 있다. 이전 버전이 남긴 "이번만 허용"과 알림을 누른 것, 닫은 것은 답으로 쓰지 않는다.
    assert(Notifier.denial("deny","job/tool-1") == "job/tool-1" && Notifier.denial("deny",nil) == nil && ["allow","always","once",UNNotificationDefaultActionIdentifier,UNNotificationDismissActionIdentifier,""].allSatisfy { Notifier.denial($0,"job/tool-1") == nil })
    // 한 스토리의 요청이 두 개이면 둘 다 알리고, 하나만 처리되면 그 요청만 지운다.
    let first = (request:"job/tool-1",stage:3,command:"npm run build"), last = (request:"job/tool-2",stage:3,command:"npm test")
    let both = NoticeStory(testing,busy:true,commands:[first,last])!, left = NoticeStory(testing,busy:true,commands:[last])!
    assert(noticeChanges(from:[running],to:[both],viewing:nil,on:base).post.map(\.id) == ["\(id).command.job/tool-1","\(id).command.job/tool-2"] && openNotices([both],on:base).count == 2)
    assert(noticeChanges(from:[both],to:[left],viewing:nil,on:base) == ([],["\(id).command.job/tool-1"]))

    // 놓친 배너. 시각은 시작부터 지난 밀리초로 넘긴다.
    let start = ContinuousClock.now
    var missed = MissedNotices()
    func due(_ ms:Int,_ stories:[NoticeStory] = [asking],active:Bool = false,post:[Notice] = [],on:Set<NoticeKind> = base) -> [String] {
        missed.due(openNotices(stories,on:on),sending:post,active:active,now:start + .milliseconds(ms)).map(\.id)
    }
    // 보고 있을 때 생긴 요청은 비활성이 되고 5초 뒤에 한 번만 보낸다. 답하면 그 배너를 지운다.
    assert(due(0,active:true) == [] && due(60_000,active:true) == [])
    assert(due(61_000) == [] && due(65_900) == [])
    let late = due(66_000)
    assert(late == [short.id] && due(67_000) == [] && due(68_000,active:true) == [] && due(70_000) == [] && due(80_000) == [])
    assert(noticeChanges(from:[asking],to:[running],viewing:nil,on:base).clear == late)
    // 5초 전에 다시 활성이 되면 처음부터 센다.
    missed = MissedNotices()
    assert(due(0) == [] && due(4_000) == [] && due(4_500,active:true) == [] && due(6_000) == [] && due(10_900) == [] && due(11_000) == [short.id])
    // 보통의 경로로 보낸 요청은 다시 보내지 않는다.
    missed = MissedNotices()
    assert(due(0,active:true,post:[short]) == [] && due(1_000) == [] && due(6_000) == [])
    // 앱을 다시 실행한 직후
    missed = MissedNotices()
    assert(due(0) == [] && due(5_000) == [short.id] && due(6_000) == [])
    missed = MissedNotices()
    assert(due(0,active:true) == [] && due(60_000,active:true) == [])
    missed = MissedNotices()
    assert(missed.stale([short.id,"old"]) { $0 == short.id } == ["old"] && due(0) == [] && due(5_000) == [])
    missed = MissedNotices()
    assert(missed.stale([short.id]) { _ in false } == [short.id] && due(0) == [] && due(5_000) == [short.id])   // 지운 것은 보낸 것이 아니다.
    // 보내지 않은 명령 요청만 보낸다. 다른 할 일과 꺼 둔 명령 알림은 보내지 않는다.
    missed = MissedNotices()
    let posted = Array(openNotices([both],on:base).prefix(1))
    assert(due(0,[both],post:posted) == [] && due(5_000,[both]) == ["\(id).command.job/tool-2"])
    missed = MissedNotices()
    assert(!openNotices([NoticeStory(ready,busy:false)!],on:base).isEmpty && due(0,[NoticeStory(ready,busy:false)!]) == [] && due(5_000,[NoticeStory(ready,busy:false)!]) == [])
    let muted = base.subtracting([.command])
    assert(due(6_000,on:muted) == [] && due(20_000,on:muted) == [])

    // 기다리기 시작한 시각. 앱을 실행한 직후에 이미 있던 할 일은 시각을 모르고, 그 뒤에 생긴 할 일만 시각이 있다.
    do {
        let t0 = Date(timeIntervalSince1970:1_000.25), t1 = t0.addingTimeInterval(60), t2 = t0.addingTimeInterval(120), open = NoticeStory(ready,busy:false)!.todo
        assert(noticeWaits(nil,open,known:nil,now:t0) == nil && noticeWaits(nil,open,known:[approval],now:t0) == nil)
        let waits = noticeWaits(nil,open,known:[],now:t0)
        assert(waits == [approval:t0] && noticeWaits(waits,open,known:[approval],now:t1) == waits && noticeWaits(waits,open,known:nil,now:t1) == waits && noticeWaits(waits,open,known:[],now:t1) == waits)
        // 사라지면 지우고, 다시 생기면 새 시각이다. 다른 할 일의 시각은 그대로이다.
        assert(noticeWaits(waits,[],known:[approval],now:t1) == nil && noticeWaits(nil,open,known:[],now:t2) == [approval:t2])
        let failure = NoticeStory(failed,busy:false)!.todo; assert(noticeWaits(waits,open + failure,known:[approval],now:t1) == [approval:t0,problem:t1] && noticeWaits(waits,failure,known:[approval],now:t1) == [problem:t1])
        assert(both.todo.count == 2 && noticeWaits(nil,both.todo,known:[],now:t0) == nil)   // 명령은 요청에 시각이 있다.
        // 기능의 할 일이 생긴 시각은 태스크에 저장한다. 한 기능의 결과를 합쳐도 남고, 처리한 기능의 것만 지운다.
        var split = ready, state = GroupState(); state.step = 1; state.analysisError = "오류"; split.step = 1; split.groups = ["FR-01-01","FR-02-01"].map { WorkGroup(name:$0,ids:[$0],state:state) }
        let parts = split.groups!.map(\.id), errors = parts.map { "\($0).problem.1" }
        func todos(_ f:Feature) -> [Notice] { noticeTodos(f,Dictionary(uniqueKeysWithValues:([f] + parts.compactMap { f.slice($0) }).map { ($0.workID!,NoticeStory($0,busy:false)!.todo) })) }
        split.waits = noticeWaits(nil,todos(split),known:[],now:t0); assert(errors.allSatisfy { split.waits?[$0] == t0 },"\(todos(split))")
        let filled = split.waits; var part = split.slice(parts[0])!; part.analysisError = nil; split.absorb(part,parts[0]); assert(split.waits == filled)
        split.waits = noticeWaits(split.waits,todos(split),known:Set(errors),now:t1); assert(split.waits?[errors[0]] == nil && split.waits?[errors[1]] == t0)
        // 저장했다가 읽어도 같고, 시각이 없는 예전 데이터도 읽는다.
        let kept = edited(ready) { $0.waits = waits }, whole = Story(project:"P",title:"A",spec:"",gates:[],history:[],waits:waits)
        func old<T:Codable>(_ value:T) throws -> T {
            var object = try JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) as! [String:Any]; assert(object.removeValue(forKey:"waits") != nil)
            return try JSONDecoder().decode(T.self,from:JSONSerialization.data(withJSONObject:object))
        }
        let again = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(kept)), story = try JSONDecoder().decode(Story.self,from:JSONEncoder().encode(whole)), before = try (old(kept),old(whole))
        assert(again.waits == waits && noticeWaits(again.waits,open,known:nil,now:t2) == waits && story.waits == waits && before.0.waits == nil && before.0.workID == id && before.1.waits == nil && before.1.id == whole.id)

        // 목록. 시각을 모르는 것을 맨 앞에 원래 순서대로 놓고, 나머지는 오래 기다린 것이 먼저이다. 명령은 태스크마다 가장 오래된 것 하나로 합친다.
        func other(_ f:Feature) -> NoticeStory { NoticeStory(edited(f) { $0.workID = UUID() },busy:false)! }
        let unknown = [other(ready),other(failed),other(ready)], recent = other(asked), same = [other(ready),other(ready)], tools = both.todo.map(\.id)
        let times = [tools[0]:t1,tools[1]:t0,recent.todo[0].id:t2,same[0].todo[0].id:t1,same[1].todo[0].id:t1], rows = noticeRows([unknown[0],recent,unknown[1],same[0],both,same[1],unknown[2]],since:times)
        let order: [String] = unknown.map { $0.todo[0].id } + [tools[1]] + (same + [recent]).map { $0.todo[0].id }, dates: [Date?] = [nil,nil,nil,t0,t1,t1,t2]
        assert(rows.map(\.notice.id) == order && rows.map(\.since) == dates && rows.map(\.more) == [0,0,0,1,0,0,0])
        assert(noticeRows([],since:times).isEmpty && noticeRows([both],since:[:]).map(\.notice.id) == [tools[0]] && noticeRows([left],since:times).map(\.more) == [0])
        // 명령과 함께 있는 다른 할 일은 따로 나온다.
        let review = NoticeStory(ready,busy:false,commands:[first,last])!; assert(noticeRows([review],since:[tools[0]:t0]).map { "\($0.notice.kind) \($0.more)" } == ["approval 0","command 1"])
        assert([-5,0,20,59,60,119,180,3_599,3_600,6_059].map { waitText(since:t0,now:t0.addingTimeInterval($0)) } == ["0초","0초","20초","59초","1분","1분","3분","59분","1시간","1시간 40분"].map { $0 + "째 기다림" })
    }
}
private extension Feature {
    func analyzed(_ json:String) throws -> Feature { var f = self; try f.acceptAnalysis(json); return f }
}
#endif
