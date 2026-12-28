import SwiftUI

/// 한 단계에 걸린 시간(초). 다시 실행하면 더한다. 자동으로 실행하는 테스트 명령의 시간도 work에 넣는다.
struct StageTime: Codable, Equatable {
    var work: Double?, wait: Double?
    var total: Double { (work ?? 0) + (wait ?? 0) }
    static func + (a:StageTime,b:StageTime) -> StageTime { StageTime(work:(a.work ?? 0) + (b.work ?? 0),wait:(a.wait ?? 0) + (b.wait ?? 0)) }
}
extension Feature {
    mutating func addTime(_ stage:Int,work:Double,wait:Double) { stageTimes = (stageTimes ?? [:]).merging([stage:StageTime(work:max(0,work),wait:max(0,wait))],uniquingKeysWith:+) }
    /// 기능별로 진행하는 중이면 기능들의 시간까지 더한 값. 합친 뒤에는 stageTimes에 이미 들어 있다.
    var totalTimes: [Int:StageTime]? {
        let all = ([stageTimes] + (grouped ? groups ?? [] : []).map { $0.state?.stageTimes }).compactMap { $0 }
        return all.isEmpty ? nil : all.reduce(into:[:]) { $0.merge($1,uniquingKeysWith:+) }
    }
}
/// 1분이 넘으면 초를 적지 않는다.
func roughTime(_ seconds:Double) -> String { let s = Int(seconds); return AnalysisJob.elapsed(s < 60 ? s : s / 60 * 60) }
/// "걸린 시간 42분 · 가장 오래 걸린 단계 구현 25분". 기록이 없으면 nil
func timeSummary(_ times:[Int:StageTime]?) -> String? {
    guard let times, let top = times.max(by:{ ($0.value.total,$1.key) < ($1.value.total,$0.key) }), top.value.total >= 1 else { return nil }
    return "걸린 시간 " + roughTime(times.values.reduce(0) { $0 + $1.total }) + (times.count > 1 ? " · 가장 오래 걸린 단계 \(stages[top.key]) \(roughTime(top.value.total))" : "")
}

let stageGoalKey = "orch.env.stageGoalMinutes"
/// 한 단계의 목표 시간(분). 저장한 값이 없으면(0) 1시간이고, -1이면 사용하지 않는다.
func stageGoal(_ saved:Int) -> Int { [30,60,120,-1].contains(saved) ? saved : 60 }

/// 실행 중인 작업이 명령 승인을 기다린 시간과 목표를 넘었다고 알린 작업. 키는 작업의 번호이다.
// ponytail: 저장하지 않으므로 앱을 다시 실행하면 그전에 승인을 기다린 시간이 에이전트의 시간에 들어가고, 이미 넘은 작업은 한 번 더 알린다. 문제가 되면 작업 폴더에 저장한다.
struct StageClock {
    @MainActor static var shared = StageClock()
    private(set) var paused = [UUID:Double](), sent = [UUID:String](), last: Date?
    /// 1초마다 부른다. asking은 명령 승인을 기다리는 작업이다. 끝난 작업의 알림 식별자를 돌려준다.
    mutating func tick(running:Set<UUID>,asking:Set<UUID>,now:Date) -> [String] {
        let gap = max(0,now.timeIntervalSince(last ?? now)); last = now
        for id in asking { paused[id,default:0] += gap }
        paused = paused.filter { running.contains($0.key) }
        let ended = sent.filter { !running.contains($0.key) }; for id in ended.keys { sent[id] = nil }
        return Array(ended.values)
    }
    func worked(_ job:AnalysisJob,now:Date) -> Double { max(0,now.timeIntervalSince(job.started) - (paused[job.id] ?? 0)) }
    /// 디자인 근거를 찾는 작업은 단계의 작업이 아니므로 목표가 없다.
    func late(_ job:AnalysisJob,goal:Int,now:Date) -> Bool { goal > 0 && job.designs != true && worked(job,now:now) > Double(goal * 60) }
    /// 목표를 넘은 작업의 알림. 작업마다 한 번만 돌려준다.
    mutating func notice(_ job:AnalysisJob,_ f:Feature,goal:Int,now:Date) -> Notice? {
        guard let story = f.workID, sent[job.id] == nil, late(job,goal:goal,now:now) else { return nil }
        let notice = Notice(kind:.problem,story:story,stage:job.stage,request:"goal.\(job.id)",title:"\(stages[job.stage]) 작업이 \(AnalysisJob.elapsed(goal * 60))을 넘었습니다",
            place:"\(f.project) · \(f.documentTitle)",body:"작업은 멈추지 않고 계속합니다. Agent 화면에서 진행 과정을 확인해 주세요.")
        sent[job.id] = notice.id; return notice
    }
}
extension Workspace {
    /// checkNotices() 다음에 부른다. 보고 있는 태스크는 다른 화면으로 옮긴 뒤에 알린다.
    func checkGoal(now:Date = .now) {
        let notifier = Notifier.shared, goal = stageGoal(UserDefaults.standard.integer(forKey:stageGoalKey)), viewing = viewing
        let ended = StageClock.shared.tick(running:Set(jobs.values.map(\.id)),asking:Set(requests.keys),now:now)
        let post = !notifier.on.contains(.problem) ? [] : jobs.compactMap { id,job -> Notice? in
            guard !waiting.contains(id), let i = items.place(id), viewing != id, viewing != items[i].workID else { return nil }
            return StageClock.shared.notice(job,work(i,id),goal:goal,now:now)   // 기능의 작업이면 그 기능으로 알린다.
        }
        if !post.isEmpty || !ended.isEmpty { notifier.apply((post,ended)) }
    }
    /// 단계별로 걸린 시간. 기록이 없는 태스크에는 아무것도 만들지 않는다.
    @ViewBuilder var stageTimeNote: some View {
        if let times = f.totalTimes, let summary = timeSummary(times) {
            DisclosureGroup(summary) {
                VStack(alignment:.leading,spacing:6) {
                    ForEach(times.keys.sorted(),id:\.self) { stage in
                        HStack(spacing:16) {
                            Text(stages[stage]).frame(width:110,alignment:.leading)
                            Text("에이전트 " + roughTime(times[stage]?.work ?? 0)).frame(width:130,alignment:.leading)
                            Text("순서 대기 " + roughTime(times[stage]?.wait ?? 0))
                        }
                    }
                }
            }.disclosureGroupStyle(OrchDisclosure()).font(.callout).foregroundStyle(.secondary).monospacedDigit().id(f.workID)
        }
    }
}

#if ANALYSIS_CHECK
func stageTimeCheck() throws {
    // 다시 실행하면 더하고, 시계가 거꾸로 가도 줄지 않는다.
    var f = Feature.samples[1]; f.workID = UUID()
    precondition(f.stageTimes == nil && f.totalTimes == nil && timeSummary(f.totalTimes) == nil)
    f.addTime(3,work:1000,wait:100); f.addTime(3,work:400,wait:-5); f.addTime(1,work:1020,wait:0)
    precondition(f.stageTimes == [3:StageTime(work:1400,wait:100),1:StageTime(work:1020,wait:0)])
    precondition(timeSummary(f.totalTimes) == "걸린 시간 42분 · 가장 오래 걸린 단계 구현 25분" && timeSummary([0:StageTime(work:34)]) == "걸린 시간 34초" && timeSummary([0:StageTime()]) == nil)
    // 저장했다가 읽어도 같고, 값이 없는 예전 데이터도 읽는다.
    let data = try JSONEncoder().encode(f), read = try JSONDecoder().decode(Feature.self,from:data); precondition(read.stageTimes == f.stageTimes)
    var fields = try JSONSerialization.jsonObject(with:data) as! [String:Any]; precondition(fields.removeValue(forKey:"stageTimes") != nil)
    let old = try JSONDecoder().decode(Feature.self,from:JSONSerialization.data(withJSONObject:fields)), empty = try JSONDecoder().decode(StageTime.self,from:Data("{}".utf8))
    precondition(old.stageTimes == nil && old.title == f.title && empty == StageTime())
    // 기능별로 진행하는 동안에는 태스크와 기능의 시간을 더해서 보여 주고, 합쳐도 그대로이다.
    var g = Feature(project:"P",title:"t",spec:"s",endpoint:"",expected:""); g.workID = UUID(); g.addTime(0,work:60,wait:0)
    g.groups = [10,20].map { var w = WorkGroup(name:"기능 \($0)",ids:[]); w.state = GroupState(step:5,stageTimes:[1:StageTime(work:$0,wait:1)]); return w }
    let sum = [0:StageTime(work:60,wait:0),1:StageTime(work:30,wait:2)]; precondition(g.totalTimes == sum)
    g.settleGroups(); precondition(g.merged == true && g.stageTimes == sum && g.totalTimes == sum)
    // 목표: 저장한 값이 없으면 1시간이다. 승인을 기다린 시간은 넣지 않고, 작업마다 한 번만 알린다.
    precondition([0,30,60,120,-1,7].map(stageGoal) == [60,30,60,120,-1,60])
    let start = Date(timeIntervalSince1970:0); func at(_ minutes:Double) -> Date { start.addingTimeInterval(minutes * 60) }
    var job = AnalysisJob(agent:Analyst(account:UUID(),cli:"Claude Code",model:"m",effort:"High",server:"",api:false),stage:3); job.started = start
    var clock = StageClock(); precondition(clock.tick(running:[job.id],asking:[],now:at(10)).isEmpty)
    _ = clock.tick(running:[job.id],asking:[job.id],now:at(30)); precondition(clock.worked(job,now:at(50)) == 1800)
    precondition(!clock.late(job,goal:60,now:at(80)) && clock.late(job,goal:60,now:at(81)) && clock.late(job,goal:30,now:at(51)) && !clock.late(job,goal:-1,now:at(999)))
    precondition(clock.notice(job,f,goal:60,now:at(80)) == nil)
    let notice = clock.notice(job,f,goal:60,now:at(81)); precondition(notice?.title == "구현 작업이 1시간을 넘었습니다" && notice?.stage == 3 && clock.notice(job,f,goal:60,now:at(82)) == nil)
    var next = job; next.id = UUID(); precondition(clock.notice(next,f,goal:30,now:at(31))?.title == "구현 작업이 30분을 넘었습니다")
    precondition(clock.tick(running:[next.id],asking:[],now:at(90)) == [notice!.id] && clock.paused.isEmpty && clock.sent.count == 1)
    job.designs = true; precondition(!clock.late(job,goal:30,now:at(999)))
}
#endif
