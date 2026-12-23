import SwiftUI

private struct AnalysisPending: Error {}   // 처음 나누려는데 분석 중인 저장소가 있다.

extension Workspace {
    /// 태스크를 나누기 전에 분석이 끝나기를 기다릴 저장소의 경로
    func analyzing(_ project:String) -> [String] { ProjectConfig.load(project).analyzing(AnalysisQueue.shared.state) }
    /// 아직 나누지 않은 스토리를 나눈다. 2초마다 부른다.
    func splitNew() { for id in stories.splittable(in:items,analyzing:analyzing) { startSplit(id) } }
    /// 앱을 다시 실행했을 때 나누던 작업을 이어받는다.
    func resumeSplits() {
        for story in stories {
            guard let pending = story.pendingJob, jobs[story.id] == nil else { continue }
            if let job = AnalysisJob.restore(pending) { startSplit(story.id,resume:job) } else { stories[story.id]?.lostSplit(in:items) }
        }
    }
    /// 원문을 저장소별 태스크로 나눈다. 처음 나눌 때와 다시 나눌 때 모두 쓴다. now이면 분석 중인 저장소를 기다리지 않는다.
        guard !locked, tasks[id] == nil, stories[id] != nil else { return }
        guard let agent = resume?.agent ?? Analyst.current() else {
            stories[id]?.splitError = "단계별 설정에서 요구사항 담당 에이전트를 선택해 주세요."; save(); return
        }
        let job = resume ?? AnalysisJob(agent:agent)
        jobs[id] = job; stories[id]?.pendingJob = job.id; stories[id]?.splitError = nil
        save()
        tasks[id] = Task { @MainActor in
            do {
                if resume == nil, let project = stories[id]?.project {
                    await refreshFolders(project)
                    try Task.checkCancellation()
                    if !now {
                        // 앱을 종료해서 남은 분석은 저절로 이어지지 않는다. 먼저 대기열에 넣지 않으면 앱을 다시 실행한 뒤에는 분석을 기다리지 않고 나눈다.
                        AnalysisQueue.shared.add(AnalysisQueue.shared.pending(ProjectConfig.load(project)))
                        while !analyzing(project).isEmpty {
                            if stories[id]?.neverSplit(in:items) == true { throw AnalysisPending() }
                            // 다시 나눌 때는 2초 반복이 시작하지 않으므로 여기에서 기다린다. 기다리는 동안에도 실행 중인 수에 들어간다.
                            outputs[id] = "저장소 분석이 끝나면 태스크를 나눕니다."
                            try await Task.sleep(for:.seconds(2))
                        }
                    }
                    try await turn(id)
                    job = jobs[id] ?? job   // 차례가 왔을 때 다시 만든 작업을 쓴다.
                    job.retried = failure == nil ? nil : true
                }
                guard var story = stories[id] else { throw CancellationError() }
            } catch is AnalysisPending {   // 아직 나누지 않은 스토리로 돌아가고, 분석이 끝나면 2초 반복이 다시 시작한다.
            for own in start { if let i = items.firstIndex(where:{ $0.workID == own }) { startAnalysis(i) } }
            if let retry { startSplit(id,now:true,failure:retry) }
        }
    }
            guard let story = stories[id] else { throw CancellationError() }
            try Task.checkCancellation()
        }
        try Task.checkCancellation()
        return AnalysisJob.answer(raw)
    }
}