import Foundation
@main struct Check {
    static func main() throws {
        for mask in 0..<8 {
            var f = Feature.samples[2]
            f.gates = (0..<3).map { mask & (1 << $0) != 0 }
            var stops = [Int]()
            for i in 0..<7 {
                assert(f.step == i)
                if f.waiting { stops.append(i); f.revise("조건"); assert(f.step == i && !f.running) }
                else if i < 3 { assert(f.running) }
                if i >= 3 {
                    f.advance(); assert(f.step == i)
                    if i == 3 { f.completedTasks = [0]; f.implementationNote = "change 123" }
                    else {
                        for test in f.checks(i) { f.record(test.id,passed:true,note:"log: ok") }
                        if i == 4 {
                            f.advance(); assert(f.step == 4)
                            f.unitEvidence = "검사 실패"; f.advance(); assert(f.step == 4)
                            f.unitEvidence = "검사 통과, 기준선 없음"; f.qualityConfirmed = true
                        }
                    }
                }
                f.advance()
            }
            assert(stops == f.gates.indices.filter { f.gates[$0] })
            assert(f.step == 7 && !f.running)
            let restored = try JSONDecoder().decode(Feature.self, from: JSONEncoder().encode(f))
            assert(restored.history == f.history && restored.revisions == f.revisions)
            f.restoreProgress(); assert(f.step == 7)
        }
        var failed = Feature.samples[1]; failed.advance(); assert(!failed.running && failed.step == 6)
        let url = RequirementDraft.ticketURL(" https://tickets.example.org/issue/123?view=full\n")
        assert(url?.host == "tickets.example.org")
        for invalid in ["file:///tmp/test", "javascript:alert(1)", "https://", "https://a:b@example.org", "not a URL"] {
            assert(RequirementDraft.ticketURL(invalid) == nil)
        }
        var draft = RequirementDraft(title:"검색", text:"첫 줄\n둘째 줄")
        let manual = draft.feature(project:"도서관", number:1, gates:[true,true,true])!
        assert(manual.source == nil && manual.spec == draft.text)
        draft.source = url
        let ticket = draft.feature(project:"도서관", number:2, gates:[true,false,true])!
        let data = try JSONEncoder().encode([manual,ticket])
        let saved = try JSONDecoder().decode([Feature].self, from:data)
        assert(saved[0].source == nil && saved[1].source == url && saved[1].spec == draft.text)
        assert(manual.requirements.isEmpty && ticket.scenarioCount == 0)
        var legacy = manual
        legacy.step = 1
        legacy.restoreProgress(); assert(legacy.step == 0 && legacy.spec == manual.spec)
        legacy = Feature.samples[3]
        legacy.restoreProgress(); assert(legacy.step == 3)
        // 요구사항 3개, 시나리오 4개, 결정할 사항 3개가 있고 에이전트를 실행하지 않은 스토리
        var review = ticket
        review.endpoint = "POST /readings"; review.isModification = true
        review.drafted = [
            Requirement("모임 신청","읽기 모임에 신청합니다.",Scenario("자리가 남았습니다.","신청을 누릅니다.","참가자 목록에 표시됩니다."),Scenario("자리가 없습니다.","신청을 누릅니다.","대기 순서를 안내합니다.")),
            Requirement("모임 알림","모임 전날 참가자에게 알립니다.",Scenario("내일 모임이 있습니다.","알림 시각이 됩니다.","참가자가 알림을 받습니다.")),
            Requirement("감상 남기기","읽은 책의 감상을 남깁니다.",Scenario("모임이 끝났습니다.","감상을 저장합니다.","모임 화면에 표시됩니다."))
        ]
        review.decisions = [
            AnalysisDecision(question:"대기 순서는 어떻게 정할까요?",choices:["신청한 순서","추첨"],requirementIDs:["FR-01-01"]),
            AnalysisDecision(question:"알림은 어디로 보낼까요?",choices:["이메일","문자"],requirementIDs:["FR-02-01"]),
            AnalysisDecision(question:"감상을 누구에게 보여 줄까요?",choices:["참가자","모든 이용자"],requirementIDs:["FR-03-01"])
        ]
        assert(!review.managed && review.requirements.count == 3 && review.scenarioCount == 4 && review.openCount == 3)
        review.answers = [review.questions[0].0:review.questions[0].1[0]]
        let decoded = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(review))
        assert(decoded.openCount == 2 && decoded.requirements.allSatisfy { !$0.cases.isEmpty })
        assert(manual.changeTitle == "신규 요구사항" && review.changeTitle == "신규 수정사항")
        draft.isModification = true
        assert(draft.feature(project:"도서관", number:3, gates:[true,true,true])?.changeTitle == "신규 수정사항")
        let q = review.questions[0].0
        review.decide(q,hold:true)
        let held = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(review))
        assert(held.openCount == 3 && held.deferred?.contains(q) == true && held.answers?[q] == nil)
        review.decide(q,answer:"  ")
        assert(review.deferred?.contains(q) == true)
        review.decide(q,answer:"  사서가 직접 정함  ")
        let custom = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(review))
        assert(custom.openCount == 2 && custom.deferred?.isEmpty == true && custom.answers?[q] == "사서가 직접 정함")
        let another = review.questions[1].0
        review.decide(another,hold:true)
        review.decide(another)
        let rows = review.historyRows
        assert(rows.count == 3 && rows[0].title == another && rows[0].changes == ["보류 해제", "보류"])
        assert(rows[1].title == q && rows[1].changes == ["사서가 직접 정함", "보류"])
        assert(rows[2].title == ticket.history[0] && rows[2].changes.isEmpty)
        review.advance()
        assert(review.step == 0 && review.unansweredCount == 2)
        review.decide(another,hold:true)
        let last = review.questions[2].0
        review.decide(last,answer:review.questions[2].1[0])
        assert(review.unansweredCount == 0 && review.openCount == 1)
        review.decide(another)
        review.advance(); assert(review.step == 0)
        review.decide(another,hold:true)
        review.advance(); review.decide(q,hold:true)
        assert(review.step == 1 && review.answers?[q] == custom.answers?[q])
        review.spec = "모임 신청\n\n자리가 없으면 기다립니다.\n다른 기능"
        let quotes = review.excerpts(for:["없는 구절","모임 신청\n\n자리가 없으면 기다립니다."])
        assert(quotes.count == 1 && quotes[0].line == 1 && quotes[0].text == "모임 신청\n\n자리가 없으면 기다립니다.")
        var work = decoded
        work.step = 1
        assert(work.plans.count == 3 && work.checks(4).count == 6 && work.checks(5).count == 15 && work.checks(6).count == 4)
        let pickup = Feature.samples[1].plans[0]
        assert(pickup.detail.steps.last?.contains("Courier.reroute") == true && pickup.detail.steps[1].contains("Shipment.status"))
        var plan = work.plans[0]; plan.endpoint = "GET /revised"
        plan.customDetail = FunctionDetail("권한 확인\n모임 조회","읽기 전용","신청한 모임만 반환")
        assert(pickup.requestBlocks.first?.1.contains("\"holdId\" : 501") == true)
        assert(pickup.requestBlocks.count == 2)
        assert(plan.responses.map(\.status) == [200,400,403,404,409])
        assert(plan.responses.allSatisfy { APIResponse.pretty($0.body) != nil })
        plan.customResponses = [plan.responses[0],APIResponse(status:204,condition:"변경 없음",body:"")]
        work.edits = [0:plan]
        assert(work.checks(4)[0].expected == "신청한 모임만 반환" && work.checks(4)[0].action.contains("모임 조회"))
        assert(work.checks(5)[0].action.contains(plan.endpoint))
        assert(work.checks(5).count == 12 && work.checks(5)[1].expected.contains("본문 없음"))
        work.step = 5
        let id = work.checks(5)[0].id
        work.record(id,passed:true,note:"  "); assert(work.result(id) == "미실행")
        work.record(id,passed:false,note:"500")
        work.advance(); assert(work.failed && work.step == 5)
        work.reopen(1,reason:"계약 검토"); assert(work.step == 1 && work.waiting && !work.failed && work.result(id) == "미실행")
        let back = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(work))
        assert(back.plans[0].endpoint == plan.endpoint && back.retries?[id] == 1)
        assert(back.plans[0].responses.map(\.status) == [200,204])
        assert(back.plans[0].detail.storage == "읽기 전용")
        // 완료 시각이 없는 기존 JSON의 7단계는 리뷰로 읽고, 저장된 이력의 문구는 바꾸지 않는다
        let json = #"{"project":"P","title":"T","spec":"S","endpoint":"POST /t","expected":"E","step":7,"gates":[true,true,true],"history":["QA · 시스템 테스트 완료","테스트 완료 → 완료","완료 → 진행 중"],"revisions":{},"failed":false}"#
        var story = try JSONDecoder().decode(Feature.self,from:Data(json.utf8))
        assert(story.step == 7 && stages[story.step] == "리뷰" && story.folder == .active && story.history.count == 3)
        assert(story.stageTitle == "리뷰 중" && story.status == "리뷰 중" && story.state(busy:false) == .review && story.state(busy:false).rawValue == story.status)
        story.complete()
        assert(story.stageTitle == "완료" && story.status == "완료" && story.state(busy:false) == .done && story.folder == .done && story.history.last == "테스트 완료 → 완료")
        story.reactivate(); assert(story.stageTitle == "리뷰 중" && story.history.last == "완료 → 진행 중")
        story.reopen(7,reason:"리뷰"); assert(story.step == 7 && story.history.count == 5) // 되돌릴 수 있는 단계는 테스트까지이다
        // 창 너비 1000, 1180, 1600의 다이어그램. 기존 카드 7개의 값은 리뷰 단계를 추가하기 전에 계산한 것이다
        let spread: [(CGFloat,CGFloat,[CGFloat])] = [(723,190.37,[110.185,145.75,181.315,361.5,541.685,577.25,612.815]),(903,224.57,[127.285,190.75,254.215,451.5,648.785,712.25,775.715]),(1323,266,[148,295.75,443.5,661.5,879.5,1027.25,1175])]
        for (w,width,xs) in spread {
            let layout = DiagramLayout(w:w)
            let cards = (0..<8).map { CGRect(x:layout.card($0).x-layout.width/2,y:layout.card($0).y-40,width:layout.width,height:80) }
            assert(abs(layout.width-width) < 0.001)
            for i in 0..<7 { assert(abs(cards[i].midX-xs[i]) < 0.001 && cards[i].midY == [54,150,246,342,246,150,54][i] && !cards[7].intersects(cards[i])) }
            assert(cards[7].midX == cards[6].midX && cards[7].midY == cards[3].midY && cards[7].maxX < w)
            let line = CGRect(x:cards[6].midX+layout.drop-1,y:54,width:2,height:288)
            assert((0..<6).allSatisfy { !line.intersects(cards[$0]) } && line.maxX < cards[6].maxX)
        }
        for phase in 0..<8 {
            let angles = (0..<9).map { DiagramLayout.angle($0,phase:Double(phase),t:0) }
            assert(angles[phase] == 0 && (0..<8).allSatisfy { abs(angles[$0+1]-angles[$0]-Double.pi/4) < 1e-9 })
            assert(abs(cos(DiagramLayout.angle(3,phase:Double(phase),t:1))-1) < 1e-9)
        }
        assert(DiagramLayout.veil(0) == 1 && DiagramLayout.veil(1) == 1 && [0.25,0.5,0.625,0.75,0.9].allSatisfy { DiagramLayout.veil($0) == 0 })
        print("Review stage, legacy JSON and diagram layout passed")
        print("Implementation gate, linked checks, edits, failure rollback and persistence passed")
        print("Unanswered approval gate, hold release and verbatim source checks passed")
        assert(Feature.samples[1].scenarioCount == 2)
        print("Review counts, decision persistence and sample isolation passed")
        print("Manual entry, URL validation and source persistence passed")
        print("8 gate combinations, revisions, persistence and failure stop passed")
    }
}
