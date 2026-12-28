import SwiftUI
import AppKit

struct ExportButton: View {
    let f: Feature
    @State private var sheet = false
    @State private var result: (title: String, detail: String, url: URL?)?

    var body: some View {
        Button { result = nil; sheet = true } label: { Label("문서 내보내기", systemImage: "square.and.arrow.up") }.buttonStyle(OrchButton())
            .sheet(isPresented: $sheet) {
                if let result {
                    VStack(alignment:.leading,spacing:20) {
                        Text(result.title).font(.title2.bold())
                        Text(result.detail).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        HStack(spacing:10) {
                            Spacer()
                            Button("닫기") { sheet = false }.buttonStyle(OrchButton()).keyboardShortcut(.cancelAction)
                            if let url = result.url { Button("폴더 열기") { NSWorkspace.shared.open(url); sheet = false }.buttonStyle(OrchButton(.primary)).keyboardShortcut(.defaultAction) }
                        }
                    }.padding(28).frame(width:460).foregroundStyle(ink)
                } else {
                    VStack(alignment:.leading,spacing:10) {
                        Text("문서를 내보낼 폴더 선택").font(.title3.bold())
                        Text("선택한 폴더의 docs 아래에 스토리별로 문서를 저장합니다. 같은 이름의 폴더가 있으면 새 폴더에 저장합니다.").foregroundStyle(.secondary)
                        FolderBrowser(path:"",git:false,cancel:{ sheet = false }) { export($0) }
                    }.padding(24).frame(width:640,height:560)
                }
            }
    }

    private func export(_ path: String) {
        do {
            let url = try FeatureDocuments(f: f).write(to: URL(fileURLWithPath: path))
            result = ("문서를 저장했습니다.", url.path, url)
        } catch {
            result = ("문서를 저장하지 못했습니다.", error.localizedDescription, nil)
        }
    }
}

struct FeatureDocuments {
    let f: Feature
    var name: String? = nil   // 파일 이름에 쓸 이름. 없으면 지금 이름
    private var slug: String {
        let words = (name ?? f.documentTitle).precomposedStringWithCanonicalMapping.lowercased().split { !$0.isLetter && !$0.isNumber }
        // 태스크의 이름은 스토리 이름 뒤에 폴더 이름이 있어 더 길게 쓴다. 한글은 한 글자가 3바이트이므로 파일 이름의 길이 제한에 맞게 줄인다.
        var name = String(words.joined(separator: "-").prefix(f.part == nil ? 44 : 90))
        while f.part != nil && name.utf8.count > 190 { name.removeLast() }
        return name.isEmpty || name.utf8.count > 190 ? "feature" : name
    }

    func write(to root: URL) throws -> URL {
        let fm = FileManager.default
        let docs = root.appendingPathComponent("docs")
        try fm.createDirectory(at: docs, withIntermediateDirectories: true)
        let temp = docs.appendingPathComponent(".orch-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        try fm.createDirectory(at: temp.appendingPathComponent("testcase"), withIntermediateDirectories: false)
        for (name, text) in files() {
            try text.write(to: temp.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        var target = docs.appendingPathComponent(slug)
        var version = 1
        while fm.fileExists(atPath: target.path) {
            version += 1
            target = docs.appendingPathComponent("\(slug)-\(version)")
        }
        try fm.moveItem(at: temp, to: target)
        return target
    }

    private func cell(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: "|", with: "&#124;").components(separatedBy: .newlines).joined(separator: "<br>")
    }

    private func table(_ headers: String, _ rows: [[String]]) -> String {
        guard !rows.isEmpty else { return "미작성" }
        let rule = headers.split(separator: "|").map { _ in "---" }.joined(separator: "|")
        return "|\(headers)|\n|\(rule)|\n" + rows.map { "|" + $0.map(cell).joined(separator: "|") + "|" }.joined(separator: "\n")
    }

    func files() -> [String: String] {
        var docs = [String: String]()
        let date = String(Date().ISO8601Format().prefix(10))
        let notice = "> 내보낸 날짜: \(date) (UTC) · \(cell(f.project)) · \(f.historyTitle)"
        let reqs = f.requirements
        let indices = f.requirementIndices
        let plans = f.plans.map(\.tidy)
        let units = f.managed && f.step < 2 ? [] : f.checks(4)
        let integration = f.step >= 1 ? f.checks(5) : []
        let system = f.checks(6)
        let listName = "\(slug)_testcase.md"
        let apiName = "API_\(slug).md"
        let lldName = "LLD_\(slug).md"
        func available(_ i:Int) -> Bool { f.step >= i && (!f.managed || i <= (f.designLevel ?? 0)) }
        func status(_ i: Int) -> String { !available(i) || reqs.isEmpty ? "미작성" : f.step == i ? "미승인" : "승인 완료" }
        func number(_ i: Int) -> String { String(format: "%02d", i + 1) }
        func section(_ i: Int, _ body: @autoclosure () -> String) -> String {
            !available(i) ? "(\(i + 1)단계에서 작성)" : body()
        }
        func summary(_ name: String, _ it: [WorkCheck], _ st: [WorkCheck]) -> [String] {
            let all = it + st
            let counts = ["P0", "P1", "P2"].map { p in String(all.filter { $0.priority == p }.count) }
            let results = ["통과", "실패", "미실행"].map { r in String(all.filter { f.result($0.id) == r }.count) }
            return [name, String(it.count), String(st.count)] + counts + results
        }
        func known(_ p: Plan, _ value: String) -> String { p.noAPI?.label ?? value }
        var totals = [[String]](), trace = [[String]](), risks = [[String]]()
        var list = """
        # \(cell(f.documentTitle)) Functional Requirements — TC 전체 목록

        \(notice)

        ## 참고 문서 (출처)
        [설계서](../\(lldName)) · [API 명세](../\(apiName))

        ## TC 그룹핑 기준 (P0 / P1 / P2)
        - P0: 각 요구사항의 기본 동작입니다. 실패하면 병합을 중단합니다.
        - P1: 오류, 경계값, 권한, 옵션을 확인합니다.
        - P2: 자동화가 어려워 수동으로 확인합니다.

        ## 자동화 위치
        테스트 항목별 실행 근거는 각 요구사항의 상세 문서에 기록됩니다.
        """
        for (i, req) in reqs.enumerated() {
            let fr = "FR-" + number(indices[i])
            let plan = plans.indices.contains(i) ? plans[i] : nil
            let endpoint = plan.map { known($0,$0.endpoint) } ?? "미작성"
            let ut = units.filter { $0.fr == i }
            let it = integration.filter { $0.fr == i }, st = system.filter { $0.fr == i }
            let ids = (ut + it + st).map(\.id).joined(separator: "\n")
            let file = "\(slug)_FR\(number(indices[i])).md"
            trace.append([fr + "-01", req.name, req.detail, section(1, endpoint), ids.isEmpty ? "미작성" : ids])
            totals.append(summary(fr, it, st))
            if let plan { risks.append([plan.risk, plan.fmea?.symptom ?? "미정", plan.fmea?.cause ?? "미정", plan.fmea?.severity ?? "미정", plan.mitigation, ut.last?.id ?? "미연결"]) }
            list += "\n\n## [\(fr): \(cell(req.name))](\(file))\n\n> **테스트 목표**: \(cell(req.detail))\n\n### Unit Test\n\n"
            list += section(2,table("ID|테스트 목적|검증 내용|결과",ut.map { [$0.id,$0.title,$0.expected,f.result($0.id)] }))
            list += "\n\n### Integration Test\n\n"
            list += section(1, plan?.noAPI.map { $0.label + ($0.waiting == nil ? " · 단위 테스트와 시스템 테스트로 확인합니다." : " · 상대 API가 정해진 뒤 통합 테스트로 확인합니다.") } ?? table("ID|테스트 목적|검증 내용|방법|등급|실행 근거|결과", it.map {
                [$0.id, $0.title, $0.expected, endpoint, $0.priority, f.observations?[$0.id] ?? "미기록", f.result($0.id)]
            }))
            list += "\n\n### System Test\n\n" + table("ID|테스트 목적|검증 내용|등급|실행 근거|결과", st.map {
                [$0.id, $0.title, $0.expected, $0.priority, f.observations?[$0.id] ?? "미기록", f.result($0.id)]
            })
            var detail = "# [\(cell(f.documentTitle))] \(fr) \(cell(req.name))\n\n\(notice)\n\n[TC 전체 목록](\(listName))"
            for c in ut + it + st {
                detail += "\n\n## \(c.id) · \(cell(c.title))\n\n**Purpose**: \(cell(c.title))\n\n**Pre-condition**: \(cell(c.setup))\n\n**Constraints**: \(c.priority) · \(f.result(c.id))\n\n"
                detail += table("Step|Test Step|Test Data|Expected Result", [["1", c.action, c.id.contains(".ITC.") ? endpoint : c.setup, c.expected]])
                if let note = f.observations?[c.id] { detail += "\n\n**확인한 내용**: \(cell(note))" }
            }
            docs["testcase/" + file] = detail + "\n"
        }
        totals.append(summary("합계", integration, system))
        docs["testcase/" + listName] = list + "\n\n## 통합·시스템 테스트 집계\n\n" + table("FR|Integration Test|System Test|P0|P1|P2|통과|실패|미실행", totals) + "\n"
        func fieldTable(_ items: [APIParam], request: Bool = false) -> String {
            table(request ? "이름|위치|타입|필수|설명|가능한 값|제약" : "이름|타입|설명|가능한 값|제약", paramTree(items).map { row -> [String] in
                let i = row.item, type = i.type ?? "", notes = [i.description ?? "", i.choices ?? "", i.constraint ?? ""]
                return (request ? [i.name, i.place, type, i.requiredWhen ?? i.required.map { $0 ? "필수" : "선택" } ?? ""] : [i.name, type]) + notes
            })
        }
        func explanation(_ r: APIResponse) -> String {
            let detail = r.explained(f.apiObjects ?? [])
            return [detail.intro.map { cell($0) + (detail.object == nil ? "" : " 필드는 [공통 객체](#공통-객체)에서 설명합니다.") }, detail.fields.isEmpty ? nil : fieldTable(detail.fields)].compactMap { $0 }.map { "\n\n" + $0 }.joined()
        }
        func responses(_ p: Plan, success: Bool) -> String {
            let items = p.responses.filter { $0.success == success }
            return items.isEmpty ? "등록된 응답이 없습니다." : items.map { r in
                let body = r.body.isEmpty ? "본문 없음" : "```json\n\(r.body)\n```"
                return "##### HTTP \(r.status) · \(cell(r.condition))\n\n\(body)" + (p.templated && success && !r.noBody ? explanation(r) : "")
            }.joined(separator: "\n\n")
        }
        let apis = plans.filter { $0.noAPI == nil }, rows = plans.enumerated().map { i, p in (p, f.requirementID(at:indices[i])) }
        let absent = plans.isEmpty || !apis.isEmpty ? nil : f.withoutAPI ? "API 없음" : "API 미정"
        let without = rows.compactMap { p, id in p.withoutAPI ? p.noAPI.map { [id, p.name, $0.reason, $0.lines.joined(separator:"\n")] } : nil }
        let undecided = rows.compactMap { p, id in p.noAPI.flatMap { none in none.waiting.map { [id, p.name, $0, none.reason, none.lines.joined(separator:"\n")] } } }
        let endpoints = (absent ?? table("엔드포인트|설명|인증·권한|관련 FR", rows.filter { $0.0.noAPI == nil }.map { p, id in [p.endpoint, p.name, p.auth, id] }))
            + (without.isEmpty ? "" : "\n\n### API가 없는 요구사항\n\n" + table("관련 FR|요구사항|이유|고칠 대상", without))
            + (undecided.isEmpty ? "" : "\n\n### API가 정해지지 않은 요구사항\n\n" + table("관련 FR|요구사항|기다리는 API|이유|고칠 대상", undecided))
        let history = table("순서|변경 내용", f.sharedHistory.enumerated().map { [String($0.offset+1), $0.element] })
        let architecture = f.architectureData.map { ($0.links.isEmpty ? "" : table("호출 주체|대상|작업|관련 API",$0.links.map { [$0.from,$0.to,$0.action,($0.endpoints ?? []).joined(separator:", ").nonEmpty ?? "-"] }) + "\n\n") + table("구성 요소|종류|역할|참조",$0.components.map { [$0.name,$0.kind?.nonEmpty ?? "-",$0.role,$0.source?.nonEmpty ?? "-"] }) } ?? "요청 처리 → 권한·입력 검증 → 업무 규칙 적용 → 데이터 조회·저장"
        let components = f.architectureData?.components ?? []
        let outside = components.filter { $0.kind == "외부 시스템" }
        let external = !outside.isEmpty ? table("외부 시스템|역할|참조|호출 관계", outside.map { c in [c.name,c.role,c.source?.nonEmpty ?? "-",f.architectureData!.links.filter { $0.from == c.name || $0.to == c.name }.map { "\($0.from) → \($0.to) · \($0.action)" }.joined(separator:"\n").nonEmpty ?? "-"] }) : !components.isEmpty && components.allSatisfy { $0.kind != nil } ? "설계에서 확인된 외부 시스템이 없습니다." : "미확인"
        let held = f.allRequirements.indices.filter { !indices.contains($0) }
        let scope = held.map { [f.requirementID(at:$0) + " " + f.allRequirements[$0].name, f.spunOff?.contains(f.requirementID(at:$0)) == true ? "별도 \(f.unit)로 분리" : "결정 보류"] } + (f.outOfScope ?? []).map { [$0.name,$0.detail] }
        let common = [f.apiCommon?.headers.map { "공통 헤더: \(cell($0))." }, f.apiCommon?.version.map { "버전: \(cell($0))." }].compactMap { $0 }.joined(separator:" ").nonEmpty ?? "공통 헤더와 버전은 미정입니다."
        let quality = table("ID|품질 항목|기준|원문 근거",(f.nonfunctional ?? []).enumerated().map { i,q in ["QA-"+number(i),q.name,q.detail,q.references.joined(separator:"\n")] })
        let pending = f.questions.compactMap { q, _ -> String? in
            guard f.answers?[q] == nil else { return nil }
            return "- \(f.deferred?.contains(q) == true ? "보류" : "미결"): \(cell(q))"
        }
        docs[lldName] = """
        # LLD (Low-Level Design) · \(cell(f.documentTitle))

        \(notice)

        \(table("설계 단계|상태", (0...2).map { [stages[$0],status($0)] }))

        ## 문서 작성 근거
        \(table("소스|역할|비고", [[f.source?.absoluteString ?? "직접 입력", "요구사항", f.title], ["구현 기록", "변경 파일·커밋", f.implementationNote ?? "미기록"]]))

        ## 변경 이력
        \(history)

        ## 1. 개요 (Overview)
        \(cell(reqs.count == f.allRequirements.count ? f.spec : reqs.map(\.name).joined(separator:", ")))

        ## 1-B. Business Constraints
        \(table("결정할 사항|결정 내용", f.questions.map { [$0.0, f.answers?[$0.0] ?? (f.deferred?.contains($0.0) == true ? "보류" : "미결")] }))

        ## 1-C. Technical Constraints
        \(table("제약|내용|원문 근거", (f.technical ?? []).map { [$0.name,$0.detail,$0.references.joined(separator:"\n")] }))

        ## 2. 아키텍처 (Architecture)
        \(section(1, architecture))

        ## 2-B. Physical Perspectives (소스 디렉토리 구조)
        \(section(2, cell(f.implementationNote ?? "구현 전")))

        ## 3. 도메인별 상세 설계
        \(section(2, table("함수|호출 순서와 분기|DB 처리|정상 처리 결과|예외 조건|대응", plans.map { p in
            [p.function,p.detail.steps.enumerated().map { "\($0.offset+1). \($0.element)" }.joined(separator:"\n"),p.detail.storage,p.detail.result,p.risk,p.mitigation]
        })))

        ## 4. 호출 흐름 (Call Flows)
        \(section(2, table("API|서비스 함수|저장소·제약|충돌 처리", plans.map { [known($0,$0.endpoint), $0.function, known($0,$0.model), $0.mitigation] })))

        ## 5. API 목록
        \(section(1, endpoints))

        [API 명세](\(apiName)) · [테스트 목록](testcase/\(listName))

        ## 검증 기록
        \(table("단계|결과",(4...6).map { [stages[$0],f.progress($0)] }))

        \(cell(f.unitEvidence ?? "아직 단위 테스트 결과가 없습니다."))

        ## 6. 트랜잭션·동시성
        \(section(2, table("요구사항|충돌 방지 대책", plans.map { [$0.name, $0.mitigation] })))

        ## 7. 데이터 모델
        \(section(1, table("요구사항|데이터 모델·제약", plans.map { [$0.name, known($0,$0.model)] })))

        ## 8. 외부 의존성
        \(section(1, external))

        ## 9. 에러 코드 체계
        \(section(2, absent ?? table("HTTP 상태|오류 코드|조건|관련 API", plans.flatMap { p in
            p.responses.filter { !$0.success }.map { [String($0.status), $0.code, $0.condition, p.endpoint] }
        })))

        ## 10. 기능 요구사항 (Functional Requirements)
        \(table("ID|Function|Description|API|TC", trace))

        ### 범위 밖
        \(table("항목|사유", scope))

        ## 11. 비기능 요구사항 (Non-Functional Requirements)
        \(quality)

        ## 12. FMEA Review
        \(section(2, table("고장모드|증상|원인|심각도(Critical/Major/Minor)|대책|확인(TC)", risks)))

        ## 13. System Context
        \(cell(f.project)) · \(cell(f.documentTitle))

        ## 14. 용어 및 약어
        FR: 기능 요구사항 · ITC: 통합 테스트 · STC: 시스템 테스트

        ## 15. Reference
        \(section(2, cell(f.source?.absoluteString ?? "직접 입력")))

        ## 미결:
        \(pending.isEmpty ? "등록된 미결 사항이 없습니다." : pending.joined(separator: "\n"))

        """
        var api = "# \(cell(f.documentTitle)) API · \(status(1))\n\n\(notice)\n\n"
        if available(1) && absent != nil { api += "## 변경 이력\n\n\(history)\n\n## API summary\n\n\(endpoints)\n" }
        else if available(1) {
            api += "## 변경 이력\n\n\(history)\n\n## Table of contents\n\n" + apis.map { "- `\($0.endpoint)`" }.joined(separator: "\n")
            api += "\n\n## API summary\n\n\(endpoints)\n\n## Overview of the API\n\n인증과 권한은 각 API에 표시합니다. \(common)\n\n## Internal Notes\n\n입력과 응답은 설계 예시입니다.\n\n## Methods\n"
            for p in apis {
                let intro = [p.summary.map(cell), p.caution.map { "> **주의**: " + cell($0) }].compactMap { $0 }.map { $0 + "\n\n" }.joined()
                let params = p.templated ? (p.parameters.isEmpty ? nil : fieldTable(p.parameters, request: true)) : p.params.map { table("이름|위치|타입|필수|설명", $0.map { [$0.name, $0.location ?? "", $0.type ?? "", $0.required.map { $0 ? "필수" : "선택" } ?? "", $0.description ?? ""] }) }
                let examples = (p.templated ? p.unwrapped : p).requestBlocks.map { title, value in
                    title == "참고" ? "**참고**: \(cell(value))" : "**\(cell(title))**\n\n```json\n\(value)\n```"
                }.joined(separator: "\n\n")
                api += """

                ### \(cell(p.endpoint))

                \(intro)**인증·권한**: \(cell(p.auth))

                \(cell(p.name))

                #### 요청

                \(params.map { $0 + "\n\n" } ?? "")\(examples)

                #### 성공 응답

                \(responses(p, success: true))

                #### 오류 응답

                \(responses(p, success: false))

                """
            }
            if !f.commonObjects.isEmpty { api += "\n## 공통 객체\n" }
            for o in f.commonObjects { api += "\n### \(cell(o.name))\n\n" + (o.description.map { cell($0) + "\n\n" } ?? "") + fieldTable(o.fields) + "\n" }
        } else { api += "(2단계에서 작성)\n" }
        docs[apiName] = api
        return docs
    }
}

#if EXPORT_CHECK
@main private struct ExportCheck {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var feature = Feature.samples[0]
        feature.step = 0
        let draft = try FeatureDocuments(f: feature).write(to: root)
        let original = draft.appendingPathComponent("LLD_열람실-빈자리-보기.md")
        let text = try String(contentsOf: original, encoding: .utf8)
        precondition(text.contains("FR.01.STC.001") && !text.contains("FR.01.ITC.001"))
        feature.step = 2
        var plan = feature.plans[0]
        plan.endpoint = "GET /edited/seats"
        plan.customDetail = FunctionDetail("층 확인\n좌석 표시","센서 값 읽기 전용","좌석 번호 반환")
        plan.customResponses = plan.responses + [
            APIResponse(status: 202, condition: "대기", body: "{}"),
            APIResponse(status: 429, condition: "요청 횟수 초과", body: "{\"code\":\"RATE_LIMIT\"}")
        ]
        feature.edits = [0:plan]
        let next = try FeatureDocuments(f: feature).write(to: root)
        let lld = try String(contentsOf: next.appendingPathComponent("LLD_열람실-빈자리-보기.md"),encoding:.utf8)
        precondition(lld.contains("센서 값 읽기 전용") && lld.contains("좌석 표시"))
        let api = try String(contentsOf: next.appendingPathComponent("API_열람실-빈자리-보기.md"), encoding: .utf8)
        let detail = try String(contentsOf: next.appendingPathComponent("testcase/열람실-빈자리-보기_FR01.md"), encoding: .utf8)
        precondition(api.contains(plan.endpoint) && detail.contains(plan.endpoint))
        let unchanged = try String(contentsOf: original, encoding: .utf8)
        precondition(next != draft && text == unchanged && detail.contains("FR.01.ITC.001"))
        precondition(api.contains("HTTP 202 · 대기") && api.contains("HTTP 429 · 요청 횟수 초과") && api.contains("RATE_LIMIT"))
        precondition(detail.contains("202") && detail.contains("429"))
        // 완료로 옮기기 전에는 문서 머리말에 "완료"로 표시하지 않는다
        var story = Feature.samples[3]
        func headed(_ title:String) -> Bool { FeatureDocuments(f:story).files().values.allSatisfy { $0.contains("(UTC) · 날씨 · \(title)\n") } }
        precondition(headed("테스트 완료")); story.complete(); precondition(headed("완료"))
        // 참조한 문서의 이름과 경로, 에이전트의 설명은 앱의 이력에만 남고, 내보내는 문서에는 개수와 설명을 남겼다는 사실만 남습니다. 비슷한 문구와 경로는 그대로 둡니다.
        story.workID = UUID(); story.designLevel = 2; let log = story.history.count
        var list = [story]; list[0].history += ["요구사항 · 수정 요청: 관련 문서 2개 참조: 사용자 의견","구현 · 관련 문서/설계.md, src/A.swift"]
        list.refer(story.workID,VaultReferences(documents:["개인 노트 · 1.md","메모/개인 노트 2.md"].map { VaultDocument(path:"docs/" + $0,name:$0) },error:"읽지 못함: 개인 노트 3.md"),stage:1)
        list.refer(story.workID,VaultReferences(error:"읽지 못함: 개인 노트 4.md"),stage:2); list.refer(story.workID,VaultReferences(),stage:3); story = list[0]
        story.history.append("구현 · 에이전트가 결과와 함께 설명을 남겼습니다: 개인 노트 5.md를 참고했습니다.")
        precondition(story.history.filter { $0.contains("개인 노트") }.count == 3 && story.history[log + 2].contains("개인 노트 · 1, 개인 노트 2 · 관련 문서 일부를 찾거나 읽지 못했습니다."))
        precondition(story.sharedHistory.suffix(6) == ["요구사항 · 수정 요청: 관련 문서 2개 참조: 사용자 의견","구현 · 관련 문서/설계.md, src/A.swift","API·아키텍처 · 관련 문서 2개 참조","상세 설계 · 관련 문서를 참조하지 못했습니다.","구현 · 관련 문서를 찾지 못했습니다.","구현 · 에이전트가 결과와 함께 설명을 남겼습니다"] && story.sharedHistory.dropLast(4) == story.history.dropLast(4),"\(story.sharedHistory)")
        let shared = FeatureDocuments(f:story).files().values; precondition(!shared.contains { $0.contains("개인 노트") } && shared.filter { $0.contains("관련 문서 2개 참조|") }.count == 2)
        print("단계별 문서와 중복 저장, 참조한 문서의 이름 제외 확인 완료")
    }
}
#endif

extension Feature {
    /// Orch가 쓴 뒤에 사용자가 고친 문서는 덮어쓰거나 지우지 않고, 나머지를 모두 쓴 뒤에 오류로 알린다.
    mutating func syncDocs(root:URL) throws {
        struct Conflict: LocalizedError {
            let path:String
            var errorDescription:String? { "문서를 저장할 수 없습니다. 기존 파일이나 연결 경로를 확인해 주세요: \(path)" }
        }
        struct Edited: LocalizedError {
            let names:[String], folder:String
            var errorDescription:String? { "Orch가 저장한 뒤에 내용이 바뀐 문서는 덮어쓰지 않았습니다: \(names.joined(separator:", ")). Orch가 다시 쓰게 하려면 작업 폴더의 ‘docs/\(folder)’에서 이 파일을 지운 뒤 ‘문서 갱신’을 눌러 주세요." }
        }
        guard let workID else { throw Conflict(path:root.path) }
        let fm = FileManager.default
        func folder(_ parent:URL,_ name:String) throws -> URL {
            let url = parent.appendingPathComponent(name)
            if !fm.fileExists(atPath:url.path) { try fm.createDirectory(at:url,withIntermediateDirectories:false) }
            guard try fm.attributesOfItem(atPath:url.path)[.type] as? FileAttributeType == .typeDirectory else { throw Conflict(path:url.path) }
            return url
        }
        let docs = try folder(root,"docs")
        let target = try folder(docs,"orch-" + workID.uuidString.lowercased())
        let tc = try folder(target,"testcase")
        let marker = docMarker(workID)
        let content = FeatureDocuments(f:self).files().mapValues { marker + $0 }
        var obsolete = [(url:URL,key:String)](), edited = [String]()
        for dir in [target,tc] {
            for url in try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil) where url.pathExtension == "md" {
                let key = (dir == tc ? "testcase/" : "") + url.lastPathComponent
                let regular = try fm.attributesOfItem(atPath:url.path)[.type] as? FileAttributeType == .typeRegular
                // 사용자가 첫 줄의 표식까지 지웠을 수 있으므로 표식보다 먼저 확인한다.
                if regular, let last = writtenDocs?[key], let now = try? Data(contentsOf:url), Worktree.digest(now) != last, content[key].map({ Data($0.utf8) }) != now { edited.append(key); continue }
                let owned = regular && (try? String(contentsOf:url,encoding:.utf8).hasPrefix(marker)) == true
                if content[key] != nil && !owned { throw Conflict(path:url.path) }
                if owned && content[key] == nil { obsolete.append((url,key)) }
            }
        }
        // 중간에 실패해도 이미 쓴 문서를 다음에 사용자가 고친 것으로 보지 않도록 하나씩 기록한다.
        for (name,text) in content where !edited.contains(name) {
            try text.write(to:target.appendingPathComponent(name),atomically:true,encoding:.utf8)
            writtenDocs = (writtenDocs ?? [:]).merging([name:Worktree.digest(Data(text.utf8))]) { $1 }
        }
        for (url,key) in obsolete { try fm.removeItem(at:url); writtenDocs?[key] = nil }
        if !edited.isEmpty { throw Edited(names:edited.sorted(),folder:target.lastPathComponent) }
    }
}

extension String { var nonEmpty: String? { isEmpty ? nil : self } }

#if DESIGN_CHECK
@main private struct DesignCheck {
    // 색으로 찾은 글자 중 가장 위에 있는 줄의 가로 가운데(pt). 태그 아래의 보라색 소제목은 세지 않는다.
    private static func center(_ image:NSBitmapImageRep,_ match:(NSColor) -> Bool) -> Double? {
        var xs = [Int]()
        for y in 0..<min(image.pixelsHigh,180) {
            let row = (0..<min(image.pixelsWide,260)).filter { x in image.colorAt(x:x,y:y)?.usingColorSpace(.sRGB).map(match) == true }
            if row.isEmpty && !xs.isEmpty { break }
            xs += row
        }
        return xs.isEmpty ? nil : Double(xs.min()! + xs.max()! + 1) / 4
    }
    @MainActor private static func bitmap(_ screen:some View,width:CGFloat) -> NSBitmapImageRep? {
        let renderer = ImageRenderer(content:screen.frame(width:width,alignment:.leading).foregroundStyle(ink).background(.white).environment(\.colorScheme,.light))
        renderer.scale = 2
        return renderer.cgImage.map { NSBitmapImageRep(cgImage:$0) }
    }
    // 실패 응답의 JSON은 아무것도 누르지 않아도 하나만 보이고, 넓은 배치에서는 오른쪽 절반에 놓인다.
    @MainActor private static func checkFailures() {
        var x = Feature.samples[0]; x.workID = UUID(); x.designLevel = 1; x.step = 1
        x.drafted = [Requirement("기능","내용",Scenario("준비","동작","결과"))]
        var plan = Plan("계정 삭제","DELETE /accounts","{}","200 · {}","관리자","계정","f",invalid:"",missing:"",risk:"",mitigation:"")
        plan.customResponses = [APIResponse(status:204,condition:"삭제",body:""),APIResponse(status:400,condition:"입력 오류",body:"{\"code\":\"A\"}"),APIResponse(status:404,condition:"없음",body:"{\"code\":\"B\"}")]
        x.edits = [0:plan]
        let workspace = Workspace(items:[x],unread:[],vaultLink:nil,folders:[:])
        // 비트맵의 색 값은 색 공간 변환으로 지정한 값과 달라지므로, 같은 방법으로 그린 견본을 기준으로 삼는다.
        guard let box = bitmap(Color(red:0.07,green:0.12,blue:0.22).frame(height:10),width:10)?.colorAt(x:5,y:5)?.usingColorSpace(.sRGB) else { preconditionFailure("견본을 그리지 못했습니다.") }
        for wide in [false,true] {
            guard let image = bitmap(workspace.design(1,1,lazy:wide),width:1180) else { preconditionFailure("화면을 그리지 못했습니다.") }
            var boxes = 0, last = -100, left = image.pixelsWide
            for y in 0..<image.pixelsHigh {
                let row = stride(from:0,to:image.pixelsWide,by:4).filter { px in
                    guard let c = image.colorAt(x:px,y:y)?.usingColorSpace(.sRGB) else { return false }
                    return abs(c.redComponent - box.redComponent) < 0.02 && abs(c.greenComponent - box.greenComponent) < 0.02 && abs(c.blueComponent - box.blueComponent) < 0.02
                }
                if row.count < 20 { continue }
                if y - last > 8 { boxes += 1 }
                last = y; left = min(left,row[0])
            }
            precondition(boxes == 1,"JSON 상자 \(boxes)개, 넓은 배치 \(wide)")
            precondition(!wide || left > image.pixelsWide / 2,"JSON 상자의 왼쪽 끝 \(left) / \(image.pixelsWide)")
        }
    }
    @MainActor private static func checkAlignment() {
        for (number,method,match) in [(3,"GET",{ (c:NSColor) in c.greenComponent - c.redComponent > 0.3 }),(10,"DELETE",{ c in c.redComponent - c.greenComponent > 0.3 })] {
            var x = Feature.samples[0]; x.workID = UUID(); x.designLevel = 1; x.step = 1
            x.drafted = (1...10).map { Requirement("기능 \($0)","내용",Scenario("준비","동작","결과")) }
            x.spunOff = Set((0..<10).filter { $0 != number - 1 }.map { x.requirementID(at:$0) })
            x.edits = [number - 1:Plan("지점 선택","\(method) /libraries/{libraryId}","{}","200 · {}","관리자","설정","f",invalid:"",missing:"",risk:"",mitigation:"")]
            // UserDefaults를 읽는 기본값은 모두 인자로 넘긴다.
            let screen = Workspace(items:[x],unread:[],vaultLink:nil,folders:[:]).design(1,1,lazy:false)
            guard x.plans.count == 1, let image = bitmap(screen,width:683),
                  let tag = center(image,{ $0.blueComponent - $0.greenComponent > 0.3 }), let word = center(image,match) else { preconditionFailure("태그나 \(method)를 찾지 못했습니다.") }
            precondition(abs(tag - word) <= 1.5,"FR-\(number) 태그 가운데 \(tag), \(method) 가운데 \(word)")
        }
    }
    // API가 없는 요구사항: 섞인 설계는 API가 있는 항목만 통합 테스트를 하고, 모두 없으면 통합 테스트를 건너뛴다.
    private static func checkNoAPI() throws {
        func story(_ level:Int = 0) -> Feature {
            var x = Feature.samples[0]; x.workID = UUID(); x.designLevel = level
            x.drafted = (1...2).map { Requirement("기능 \($0)","내용 \($0)",Scenario("준비 \($0)","동작","결과")) }; return x
        }
        let two = #"{"architecture":{"components":[{"name":"화면","role":"표시"},{"name":"서버","role":"저장"}],"links":[{"from":"화면","to":"서버","action":"조회","endpoints":["GET /items"]}]},"contracts":["#
        let one = #"{"architecture":{"components":[{"name":"화면","role":"표시"}],"links":[]},"contracts":["#
        let api = #"{"fr":"FR-01-01","endpoint":"GET /items","input":"{}","auth":"관리자","model":"목록","noAPI":null,"responses":[{"status":200,"condition":"조회","body":"{}"},{"status":400,"condition":"누락","body":"{}"}]}"#
        let fold = #"{"fr":"FR-02-01","noAPI":{"reason":" 받은 목록만 접습니다. ","targets":[{"kind":"컴포넌트","name":" src/List.tsx:ItemList","change":"목록을 접습니다."}]}}"#, first = fold.replacingOccurrences(of:"FR-02",with:"FR-01")
        let details = #"{"details":["# + ["FR-01-01","FR-02-01"].map { #"{"fr":""# + $0 + #"","function":"ItemList(props)","calls":["src/List.tsx:ItemList · 접습니다."],"storage":"저장하지 않습니다.","result":"접힌 목록","risk":"빈 목록","mitigation":"안내 문구"}"# }.joined(separator:",") + "]}"
        func designed(_ text:String,part:StoryPart? = nil) throws -> Feature { var x = story(); x.part = part; try x.acceptDesign(text,stage:1); x.step = 2; try x.acceptDesign(details,stage:2); return x }
        func built(_ x:Feature) -> Feature { var x = x; x.completedTasks = [0,1]; x.implementationNote = "src/List.tsx"; x.step = 4; x.unitEvidence = "TOTAL 90%"; x.qualityConfirmed = true; return x }
        func pass(_ x:inout Feature) { for test in x.checks(x.step) { x.record(test.id,passed:true,note:"확인") } }
        // 리뷰에서 구현으로 돌아가면 직접 확인한 기록까지 지우고 수정 요청만 전달하며, 테스트를 다시 거쳐 리뷰로 돌아온다.
        func rework(_ review:Feature) {
            var x = review; x.rework(source:"안내 문구를 고쳐 주세요.",tests:""); let prompt = x.codePrompt(3,failure:x.repairReason)
            precondition(x.step == 3 && x.checks(6).allSatisfy { x.result($0.id) == "미실행" } && prompt.contains("수정 요청: 안내 문구를 고쳐 주세요.") && prompt.contains("실패 기록: 없음"),prompt)
            x = built(x); while x.step < 7 { let step = x.step; pass(&x); x.advance(); precondition(x.step > step,"\(step) \(x.blocker ?? "")") }
            // 테스트 의견만 있으면 자동 테스트가 있는 단계에만 전달하고 단위 테스트부터 다시 거친다.
            var y = review; y.rework(source:"",tests:"TEST-NOTE")
            precondition(y.step == 4 && y.completedTasks == review.completedTasks && y.checks(6).allSatisfy { y.result($0.id) == "미실행" })
            for stage in 4...6 {
                let automated = !y.automated(stage).isEmpty
                precondition((y.revisions[stage] == "TEST-NOTE") == automated && (y.testFiles?[stage] == []) == automated && (automated || y.revisions[stage] == nil),"\(stage) \(y.revisions)")
            }
            var visited = [Int]()
            while y.step < 7 {
                let step = y.step; visited.append(step)
                if step == 4 { y.unitEvidence = "TOTAL 90%"; y.qualityConfirmed = true }
                precondition(y.blocker != nil || y.checks(step).isEmpty); pass(&y); y.advance(); precondition(y.step > step,"\(step) \(y.blocker ?? "")")
            }
            precondition(visited == (review.withoutAPI ? [4,6] : [4,5,6]),"\(visited)")
        }

        var mixed = try designed(two + api + "," + fold + "]}")
        let plan = mixed.plans[1], fields = mixed.designFields, saved = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(mixed))
        precondition(plan.endpoint.isEmpty && plan.responses.isEmpty && plan.errors.isEmpty && plan.function == "ItemList(props)" && mixed.plans[0].noAPI == nil && !mixed.withoutAPI && mixed.apiCount == "1개 · API 없음 1개" && mixed.apiSummary == "API 1개의 명세와 구성 요소, API가 없는 요구사항 1개를 검토해 주세요.")
        precondition(fields["FR-02-01 · API"] == "API 없음\n받은 목록만 접습니다.\n컴포넌트 · src/List.tsx:ItemList: 목록을 접습니다." && fields["FR-02-01 · 응답"] == nil && fields["FR-01-01 · 응답"] != nil && saved.designFields == fields)
        precondition(mixed.designPrompt(2).contains("API가 없는 요구사항입니다: FR-02-01.") && Set(mixed.checks(5).map(\.fr)) == [0] && [4,6].allSatisfy { Set(mixed.checks($0).map(\.fr)) == [0,1] } && mixed.checks(4).filter { $0.title == "정상 처리" }.map(\.setup) == ["관리자","준비 2"])
        mixed = built(mixed); pass(&mixed); mixed.advance(); precondition(mixed.step == 5 && mixed.blocker != nil)
        let docs = FeatureDocuments(f:mixed).files(), rows = docs.values.flatMap { $0.components(separatedBy:"\n") }.filter { line in line.hasPrefix("|") && ["기능 2","FR-02","FR.02"].contains(where:line.contains) }
        precondition(rows.count > 10 && !rows.contains { $0.contains("||") || $0.contains("미작성") },"\(rows)")
        let lld = docs["LLD_열람실-빈자리-보기.md"]!, spec = docs["API_열람실-빈자리-보기.md"]!, list = docs["testcase/열람실-빈자리-보기_testcase.md"]!
        for part in ["|FR-02-01|기능 2|내용 2|API 없음|","|API 없음|ItemList(props)|API 없음|안내 문구|","|기능 2|API 없음|","|FR-02-01|기능 2|받은 목록만 접습니다.|컴포넌트 · src/List.tsx:ItemList: 목록을 접습니다.|"] { precondition(lld.contains(part),part) }
        precondition(spec.contains("## Table of contents\n\n- `GET /items`\n\n## API summary") && spec.contains("### API가 없는 요구사항") && spec.components(separatedBy:"#### 요청").count == 2 && list.contains("### Integration Test\n\nAPI 없음 · 단위 테스트와 시스템 테스트로 확인합니다."))

        var none = built(try designed(one + first + "," + fold + "]}"))
        precondition(none.withoutAPI && !none.headless && !story().withoutAPI && none.checks(5).isEmpty && none.progress(5) == "해당 없음" && none.nextStep == 6)
        none.advance(); precondition(none.step == 4)
        let ids = none.checks(4).map(\.id); for id in ids.dropLast() { none.record(id,passed:true,note:"확인") }; none.advance(); precondition(none.step == 4)
        none.record(ids.last!,passed:false,note:"오류"); none.advance(); precondition(none.step == 4 && none.failed)
        none.failed = false; none.testFiles = [4:["List.test.tsx"]]; pass(&none)
        precondition(NoticeStory(none,busy:false)?.todo.map(\.title) == ["시스템 테스트 단계로 이동해 주세요"])
        none.advance(); precondition(none.step == 6 && none.history.last == "통합 테스트 · 모든 요구사항에 API가 없어 건너뛰었습니다.")
        none.advance(); none.restoreProgress(); precondition(none.step == 6 && none.blocker != nil)
        let plain = FeatureDocuments(f:none).files(), without = plain["API_열람실-빈자리-보기.md"]!, design = plain["LLD_열람실-빈자리-보기.md"]!
        precondition(["Table of contents","Overview of the API","## Methods","미작성"].allSatisfy { !without.contains($0) } && without.contains("## API summary\n\nAPI 없음\n\n### API가 없는 요구사항"))
        precondition(design.contains("## 9. 에러 코드 체계\nAPI 없음\n") && design.contains("## 2. 아키텍처 (Architecture)\n|구성 요소|") && design.contains("|통합 테스트|해당 없음|"))
        pass(&none); none.advance(); none.restoreProgress(); precondition(none.step == 7)
        rework(none)

        // 통합 테스트를 건너뛴 뒤 API가 있는 설계로 바꾸면 통합 테스트를 해야 한다.
        none.reopen(1,reason:"API가 필요합니다."); none.invalidate(after:1); try none.acceptDesign(two + api + "," + fold + "]}",stage:1); none.step = 2; try none.acceptDesign(details,stage:2)
        none = built(none); none.testFiles = [4:["List.test.tsx"]]; pass(&none); precondition(none.nextStep == 5 && NoticeStory(none,busy:false)?.todo.map(\.title) == ["통합 테스트 단계로 이동해 주세요"])
        none.advance(); none.advance(); precondition(none.step == 5 && none.blocker != nil && !none.checks(5).isEmpty); pass(&none); none.advance(); precondition(none.step == 6)

        // 배치와 내부 처리는 자동으로 실행하지 않고, 사용자가 통과로 기록해야 이동한다.
        let batch = #"{"fr":"FR-01-01","noAPI":{"reason":"배치만 바꿉니다.","targets":[{"kind":"배치","name":"batch/cleanup.py:run","change":"기록을 남깁니다."}]}}"#
        func titles(_ x:Feature) -> [String]? { NoticeStory(x,busy:false)?.todo.map(\.title) }
        var alone = built(try designed(one + batch + "," + batch.replacingOccurrences(of:"FR-01",with:"FR-02") + "]}")); pass(&alone); alone.advance()
        let manual = alone.checks(6).map(\.id)
        precondition(alone.headless && alone.step == 6 && alone.automated(6).isEmpty && alone.checks(6).allSatisfy { $0.manual && $0.priority == "P2" } && !alone.checks(4).contains(where:\.manual) && alone.status == "직접 확인 대기" && titles(alone) == ["시스템 테스트 결과를 기록해 주세요"])
        alone.record(manual[0],passed:true,note:"확인"); alone.advance(); precondition(alone.step == 6 && alone.awaitingRecord)
        var broken = alone; broken.record(manual[1],passed:false,note:"오류"); broken.advance(); precondition(broken.step == 6 && broken.failed && !broken.awaitingRecord && broken.status == "테스트 실패")
        broken.reopen(6,reason:"다시 확인"); precondition(broken.result(manual[0]) == "통과" && broken.observations?[manual[0]] == "확인" && broken.result(manual[1]) == "미실행" && broken.awaitingRecord)
        broken.reopen(3,reason:"다시 구현"); precondition(manual.allSatisfy { broken.result($0) == "미실행" })
        pass(&alone); precondition(alone.testFiles?[6] == nil && alone.status == "테스트 통과" && titles(alone) == ["리뷰 단계로 이동해 주세요"] && FeatureDocuments(f:alone).files()["testcase/열람실-빈자리-보기_testcase.md"]!.contains("|합계|0|2|0|0|2|2|0|0|"))
        alone.advance(); alone.restoreProgress(); precondition(alone.step == 7)
        rework(alone)

        // 섞인 설계: 자동 테스트를 통과해도 직접 확인이 남고, 다시 실행해도 기록을 지우지 않는다.
        var both = built(try designed(one + batch + "," + fold + "]}")); let unit = both.codePrompt(4,failure:nil), prompt = both.codePrompt(6,failure:nil)
        precondition(unit.contains("연결하지 마세요: FR.01.UNIT.001, FR.01.UNIT.002.") && prompt.contains("실행하지 마세요: FR.01.STC.001.") && prompt.contains("[[\"FR.02.STC.001\"") && !prompt.contains("[\"FR.01.STC.001\"") && [4,6].allSatisfy { !mixed.codePrompt($0,failure:nil).contains("가짜 저장소") && !mixed.codePrompt($0,failure:nil).contains("직접 확인") })
        func script(_ id:String) -> String { "{\"files\":{\"orch.spec.ts\":\"import { test, expect } from '@playwright/test'\\ntest('\(id)', async ({ page }) => { await page.goto(process.env.ORCH_BASE_URL); await expect(page).toHaveTitle('a') })\"}}" }
        precondition((try? both.generatedFiles(script("FR.02.STC.001"),stage:6)) != nil && (try? both.generatedFiles(script("FR.01.STC.001"),stage:6)) == nil && (try? alone.generatedFiles(script("FR.01.STC.001"),stage:6)) == nil)
        func rejection(_ added:String) -> String? { do { _ = try both.generatedFiles(script("FR.02.STC.001").replacingOccurrences(of:"\\ntest(",with:"\\n\(added)\\ntest("),stage:6); return nil } catch { return error.localizedDescription } }
        precondition(rejection("test('FR_01_STC_001 배치', async () => {})") == "FR.01.STC.001 항목은 사용자가 직접 확인하므로 테스트에서 제외해 주세요." && rejection("  // FR.01.STC.001은 직접 확인하므로 test()를 만들지 않습니다.") == nil && rejection("/* test()에서 제외: FR.01.STC.001 */") == nil)
        let batchTwo = batch.replacingOccurrences(of:"FR-01",with:"FR-02")
        let joined = built(try designed(one + batch.replacingOccurrences(of:"\"targets\":[",with:#""targets":[{"kind":"화면","name":"정리 화면","change":"결과를 표시합니다."},"#) + "," + batchTwo + "]}"))
        precondition(joined.codePrompt(4,failure:nil).contains("연결하지 마세요: FR.01.UNIT.001, FR.01.UNIT.002, FR.02.UNIT.001, FR.02.UNIT.002.") && joined.codePrompt(6,failure:nil).contains("화면만 확인하고 배치나 내부 처리를 직접 실행하지 마세요: FR.01.STC.001.") && joined.codePrompt(6,failure:nil).contains("테스트를 만들거나 배치를 실행하지 마세요: FR.02.STC.001."))
        precondition(!unit.contains("화면만 확인하고") && !prompt.contains("화면만 확인하고") && (3...6).allSatisfy { !mixed.codePrompt($0,failure:nil).contains("화면만 확인하고") })
        func run(_ x:inout Feature,_ passed:Bool = true) { x.resetTestRun(6); x.applyEvidence(Automation.assess(feature:x,stage:6,code:passed ? 0 : 1,output:(passed ? "✓" : "✘") + " FR.02.STC.001"),stage:6); if !passed { x.testError = "테스트가 실패했습니다." } }
        pass(&both); both.advance(); both.testFiles = [6:["orch.spec.ts"]]; precondition(!both.headless && both.step == 6 && both.status == "실행 대기" && titles(both) == ["시스템 테스트를 실행해 주세요"])
        run(&both); both.advance(); precondition(both.step == 6 && both.result("FR.02.STC.001") == "통과" && both.status == "직접 확인 대기" && titles(both) == ["시스템 테스트 결과를 기록해 주세요"])
        var refused = both; refused.record("FR.01.STC.001",passed:false,note:"오류"); run(&refused); refused.advance()
        precondition(refused.step == 6 && refused.failed && refused.result("FR.02.STC.001") == "통과" && refused.result("FR.01.STC.001") == "실패" && refused.status == "테스트 실패" && refused.blocker == "실패 원인을 확인해 주세요.")
        refused.testFiles = nil; refused.registerTests(["orch.spec.ts"],stage:6); precondition(refused.failed && refused.status == "테스트 실패" && refused.result("FR.02.STC.001") == "미실행")
        // 직접 확인만 실패했으면 테스트 결함으로 분류해도 등록한 테스트와 통과한 기록을 남기고, 자동 테스트가 실패했으면 등록을 풀고 수정을 요구한다.
        var sorted = both; sorted.drafted![0] = Requirement("기능 1","내용 1",Scenario("준비 1","동작","결과"),Scenario("준비 1","다시 동작","결과"))
        sorted.record("FR.01.STC.002",passed:true,note:"두 번째 확인"); sorted.record("FR.01.STC.001",passed:false,note:"오류"); var crashed = sorted, stopped = sorted; run(&sorted); run(&crashed,false)
        stopped.resetTestRun(6); stopped.testError = "테스트를 중단했습니다."
        for (x,own) in [(sorted,true),(stopped,true),(crashed,false)] {
            var x = x; x.analysisError = "이전 오류"; x.repairReason = "이전 결함"; precondition(x.failed && x.recordedFailure && x.failedOnlyByRecord == own && (x.result("FR.02.STC.001") == "실패") != own)
            var back = x; back.classify(3,cause:"구현 결함",note:"배치 오류"); precondition(back.step == 3 && back.repairReason == "배치 오류" && back.testFiles?[6] == ["orch.spec.ts"] && back.checks(6).allSatisfy { back.result($0.id) == "미실행" })
            x.classify(6,cause:"테스트 결함",note:"다시 확인"); precondition(!x.failed && x.step == 6 && x.testFiles?[6] == (own ? ["orch.spec.ts"] : []) && x.repairReason == (own ? nil : "다시 확인") && x.analysisError == nil && x.repairCount == 0 && x.history.last!.hasSuffix(" · 테스트 결함 · 다시 확인"))
            precondition(x.result("FR.01.STC.001") == "미실행" && x.result("FR.02.STC.001") == "미실행" && x.result("FR.01.STC.002") == "통과" && x.observations?["FR.01.STC.002"] == "두 번째 확인")
        }
        both.record("FR.01.STC.001",passed:true,note:"배치 로그 확인"); run(&both); precondition(both.result("FR.01.STC.001") == "통과" && both.observations?["FR.01.STC.001"] == "배치 로그 확인")
        both.advance(); precondition(both.step == 7)
        rework(both)
        // 직접 확인만 실패했으면 아직 반영하지 않은 6단계의 리뷰 의견을 실패 원인으로 덮어쓰지 않는다.
        var waiting = both; waiting.rework(source:"",tests:"TEST-NOTE"); while waiting.step < 6 { let step = waiting.step; if step == 4 { waiting.unitEvidence = "TOTAL 90%"; waiting.qualityConfirmed = true }; pass(&waiting); waiting.advance(); precondition(waiting.step > step,"\(step) \(waiting.blocker ?? "")") }
        waiting.record(waiting.checks(6).first(where:\.manual)!.id,passed:false,note:"오류"); waiting.classify(6,cause:"테스트 결함",note:"다시 확인")
        precondition(waiting.revisions[6] == "TEST-NOTE" && waiting.reviewNote(6) == "TEST-NOTE",waiting.revisions[6] ?? "")

        // API 미정: 태스크에서만 받고, API가 있는 요구사항처럼 통합 테스트를 건너뛰지 않고 5단계에서 기다린다.
        let part = StoryPart(story:UUID(),storyTitle:"주문",quotes:[])
        func wait(_ text:String,_ value:String = "\" backend의 주문 조회 API \"") -> String { text.replacingOccurrences(of:"\"noAPI\":{",with:"\"noAPI\":{\"waiting\":\(value),") }
        for (text,part) in [(wait(fold),nil),(wait(fold,"\" \""),part),(wait(fold,"\"\""),part),(wait(fold,"\"\""),nil),(wait(fold,"1"),part),(wait(fold).replacingOccurrences(of:" 받은 목록만 접습니다. ",with:" "),part)] as [(String,StoryPart?)] {
            var x = story(); x.part = part; do { try x.acceptDesign(two + api + "," + text + "]}",stage:1); preconditionFailure(text) } catch {}; precondition(x.plans.isEmpty)
        }
        let settled = try designed(two + api + "," + wait(fold,"null") + "]}"); precondition(settled.designFields == fields && settled.awaitedAPIs.isEmpty && [settled,none,both].allSatisfy { !String(decoding:try! JSONEncoder().encode($0),as:UTF8.self).contains("\"waiting\"") })
        for (text,count,summary) in [(two + api + "," + wait(fold),"1개 · API 미정 1개","API 1개의 명세와 구성 요소, API가 정해지지 않은 요구사항 1개를 검토해 주세요."),(one + batch + "," + wait(batchTwo),"API 없음 1개 · API 미정 1개","구성 요소, API가 없는 요구사항 1개, API가 정해지지 않은 요구사항 1개를 검토해 주세요."),(one + wait(first) + "," + wait(batchTwo),"API 미정 2개","구성 요소, API가 정해지지 않은 요구사항 2개를 검토해 주세요.")] {
            var x = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(designed(text + "]}",part:part)))
            precondition(x.plans[1].noAPI?.waiting == "backend의 주문 조회 API" && x.designFields["FR-02-01 · API"]!.hasPrefix("API 미정\nbackend의 주문 조회 API\n") && x.apiCount == count && x.apiSummary == summary,x.apiCount)
            precondition(!x.withoutAPI && !x.headless && !x.checks(6).contains { $0.fr == 1 && $0.manual } && x.designPrompt(2).contains("정해지지 않았습니다: \(x.awaitedAPIs.map(\.id).joined(separator:", ")). endpoint나") && !x.designPrompt(2).contains("요구사항입니다: FR-02") && (3...6).allSatisfy { x.codePrompt($0,failure:nil).contains("구현에는 나중에 연결할 위치만") })
            x = built(x); pass(&x); precondition(x.nextStep == 5); x.advance(); pass(&x); x.advance(); x.restoreProgress()
            precondition(x.step == 5 && x.blocker == "상대 API가 정해진 뒤 설계를 다시 해 주세요." && x.status == "API 미정" && titles(x) == ["상대 API가 정해진 뒤 설계를 다시 해 주세요"])
            let docs = FeatureDocuments(f:x).files(), all = docs.values.joined(separator:"\n"), rows = all.components(separatedBy:"\n").filter { $0.hasPrefix("|") && !$0.hasPrefix("|400|") }, spec = docs.first { $0.key.hasPrefix("API_") }!.value
            precondition(!rows.contains { $0.contains("||") || $0.contains("미작성") } && all.contains("|FR-02-01|기능 2|내용 2|API 미정|") && spec.contains("### API가 정해지지 않은 요구사항\n\n|관련 FR|요구사항|기다리는 API|이유|고칠 대상|") && spec.contains("|FR-02-01|기능 2|backend의 주문 조회 API|") && all.contains("### Integration Test\n\nAPI 미정 · 상대 API가"),"\(rows)")
            if x.checks(5).isEmpty { precondition(x.progress(5) == "API 미정" && ["Table of contents","## Methods","미작성"].allSatisfy { !spec.contains($0) } && spec.contains("## API summary\n\nAPI 미정\n\n###")) }
            x.reopen(1,reason:"API가 정해졌습니다."); x.invalidate(after:1); try x.acceptDesign(two + api + "," + api.replacingOccurrences(of:"FR-01",with:"FR-02").replacingOccurrences(of:"GET /items",with:"GET /orders") + "]}",stage:1); x.step = 2; try x.acceptDesign(details,stage:2)
            x = built(x); pass(&x); x.advance(); precondition(x.step == 5 && x.awaitedAPIs.isEmpty && Set(x.checks(5).map(\.fr)) == [0,1]); pass(&x); x.advance(); precondition(x.step == 6)
        }

        // API가 없는 요구사항이 있으면 서로 호출하지 않는 구성 요소를 받고, 모든 요구사항에 API가 있으면 모두 연결해야 한다.
        let apart = two.replacingOccurrences(of:#"{"from":"화면","to":"서버","action":"조회","endpoints":["GET /items"]}"#,with:""), apiTwo = api.replacingOccurrences(of:"FR-01",with:"FR-02").replacingOccurrences(of:"GET /items",with:"GET /orders")
        let loose = two.replacingOccurrences(of:#"{"name":"서버","role":"저장"}"#,with:#"{"name":"서버","role":"저장"},{"name":"창고","role":"보관","kind":"외부 시스템"}"#)
        for text in [apart + first + "," + fold,loose + first + "," + api.replacingOccurrences(of:"FR-01",with:"FR-02"),loose + api + "," + fold] {
            let x = built(try designed(text + "]}")), docs = FeatureDocuments(f:x).files(), lld = docs.first { $0.key.hasPrefix("LLD_") }!.value
            precondition(!lld.components(separatedBy:"\n").contains { $0.hasPrefix("|") && !$0.hasPrefix("|400|") && $0.contains("||") } && lld.contains("|서버|-|저장|-|") && (x.architectureData!.components.count < 3 || lld.contains("|창고|보관|-|-|")),lld)
        }
        precondition(VaultReferences.topic(mixed,2) == [mixed.title,"GET /items","기능 1","기능 2","내용 1","내용 2"])
        let bad = [fold.replacingOccurrences(of:" 받은 목록만 접습니다. ",with:" "),fold.replacingOccurrences(of:"\"reason\":\" 받은 목록만 접습니다. \",",with:""),#"{"fr":"FR-02-01","noAPI":{"reason":"이유","targets":[]}}"#,fold.replacingOccurrences(of:"컴포넌트",with:"기타"),
                   fold.replacingOccurrences(of:"목록을 접습니다.",with:" "),fold.replacingOccurrences(of:"\"noAPI\"",with:"\"endpoint\":\"GET /b\",\"noAPI\""),fold.replacingOccurrences(of:"FR-02",with:"FR-03")].map { two + api + "," + $0 + "]}" }
            + [one + api + "," + fold + "]}",two.replacingOccurrences(of:"\"GET /items\"",with:"\"\"") + first + "," + fold + "]}",one.replacingOccurrences(of:#"{"name":"화면","role":"표시"}"#,with:"") + first + "," + fold + "]}",apart + api + "," + fold + "]}",apart + api + "," + apiTwo + "]}",loose + api + "," + apiTwo + "]}"]
        _ = try designed(two + api + "," + apiTwo + "]}")
        for text in bad { var x = story(); do { try x.acceptDesign(text,stage:1); preconditionFailure(text) } catch {}; precondition(x.plans.isEmpty) }

        let old = try JSONDecoder().decode(Plan.self,from:Data(#"{"name":"n","endpoint":"GET /a","input":"{}","output":"","auth":"a","model":"m","function":"","risk":"","mitigation":"","errors":[]}"#.utf8))
        var only = story(1); only.edits = [0:mixed.plans[0],1:old]; let text = String(decoding:try JSONEncoder().encode(only),as:UTF8.self)
        precondition(old.noAPI == nil && only.plans.count == 2 && !text.contains("noAPI") && !only.designPrompt(2).contains("API가 없는") && only.apiCount == "2개")
    }
    @MainActor static func main() throws {
        checkAlignment()
        checkFailures()
        try checkNoAPI()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        var feature = Feature.samples[0]
        feature.workID = UUID(); feature.designLevel = 0
        precondition(feature.plans.isEmpty)
        try feature.syncDocs(root:root)
        let folder = root.appendingPathComponent("docs/orch-" + feature.workID!.uuidString.lowercased())
        let other = folder.appendingPathComponent("notes.md")
        try "직접 작성한 문서".write(to:other,atomically:true,encoding:.utf8)
        let contract = #"{"architecture":{"components":[{"name":"화면","role":"요청"},{"name":"서버","role":"저장"}],"links":[{"from":"화면","to":"서버","action":"복제"}]},"contracts":[{"fr":"FR-01-01","endpoint":"POST /clone","input":"{}","auth":"관리자","model":"복제본","responses":[{"status":201,"condition":"완료","body":"{}"},{"status":400,"condition":"누락","body":"{}"}]}]}"#
        for bad in [contract.replacingOccurrences(of:"FR-01",with:"FR-02"), contract.replacingOccurrences(of:"201",with:"999"), contract.replacingOccurrences(of:"{}",with:"oops"), contract.replacingOccurrences(of:"\"to\":\"서버\"",with:"\"to\":\"없음\"")] {
            do { try feature.acceptDesign(bad,stage:1); preconditionFailure() } catch {}
            precondition(feature.plans.isEmpty && feature.versions == nil)
        }
        let rich = contract.replacingOccurrences(of:"\"role\":\"요청\"",with:"\"role\":\"요청\",\"kind\":\"화면\",\"source\":\"신규\"").replacingOccurrences(of:"\"action\":\"복제\"",with:"\"action\":\"복제\",\"endpoints\":[\"POST /clone\"]")
        var rich1 = feature; try rich1.acceptDesign(rich,stage:1)
        precondition(rich1.architectureData?.components[0].kind == "화면" && rich1.architectureData?.links[0].endpoints == ["POST /clone"] && feature.architectureData == nil)
        do { var bad = feature; try bad.acceptDesign(rich.replacingOccurrences(of:"[\"POST /clone\"]",with:"[\"GET /none\"]"),stage:1); preconditionFailure() } catch {}
        do { var bad = feature; try bad.acceptDesign(rich.replacingOccurrences(of:"[\"POST /clone\"]",with:"[\"POST /clone\",\"POST /clone\"]"),stage:1); preconditionFailure() } catch {}
        let cyc = ArchitectureData(components:["a","b","c"].map { .init(name:$0,role:"r") },links:[("a","b"),("b","c"),("c","a")].map { .init(from:$0.0,to:$0.1,action:"x") })
        precondition(cyc.lanes.map(\.title) == ["서비스"] && cyc.lanes[0].items.map(\.name) == ["a","b","c"])
        let kinds = ArchitectureData(components:[("메일","외부 시스템"),("주문 DB",nil),("주문 처리","컴포넌트"),("OrderRepository",nil),("주문 페이지",nil),("주문 컨트롤러",nil),("결제","화면")].map { .init(name:$0.0,role:"r",kind:$0.1) },links:[])
        precondition(kinds.lanes.map(\.title) == ["화면","API","서비스","저장소·외부 시스템"] && kinds.lanes.map { $0.items.map(\.name) } == [["주문 페이지","결제"],["주문 컨트롤러"],["주문 처리"],["메일","주문 DB","OrderRepository"]])
        let cross = ArchitectureData(components:[("화면1","화면"),("화면2","화면"),("화면3","화면"),("서비스1","서비스"),("서비스2","서비스"),("서비스3","서비스"),("저장소1","저장소"),("저장소2","저장소")].map { .init(name:$0.0,role:"r",kind:$0.1) },
            links:[("화면1","서비스3"),("화면2","서비스2"),("화면3","서비스1"),("서비스1","저장소2"),("서비스3","저장소1"),("저장소1","화면1"),("서비스1","서비스2")].map { .init(from:$0.0,to:$0.1,action:"x") })
        func crossings(_ order:[[ArchitectureData.Component]]) -> Int {
            let lines = cross.links.compactMap { l -> [Int]? in
                let ends = [l.from,l.to].flatMap { n in order.indices.flatMap { i in order[i].indices.filter { order[i][$0].name == n }.map { [i,$0] } } }.sorted { $0[0] < $1[0] }
                return ends[0][0] == ends[1][0] ? nil : [ends[0][0],ends[1][0],ends[0][1],ends[1][1]]
            }
            return lines.indices.reduce(0) { n, i in n + lines[..<i].filter { $0[0] == lines[i][0] && $0[1] == lines[i][1] && ($0[2]-lines[i][2])*($0[3]-lines[i][3]) < 0 }.count }
        }
        let sorted = cross.lanes
        precondition(crossings(["화면","서비스","저장소"].map { kind in cross.components.filter { $0.group == kind } }) == 4 && crossings(sorted.map(\.items)) == 0 && sorted.map(\.title) == ["화면","서비스","저장소"])
        precondition(sorted.flatMap(\.items).map(\.name).sorted() == cross.components.map(\.name).sorted() && sorted.flatMap(\.items).map(\.name) == cross.lanes.flatMap(\.items).map(\.name))
        var partial = feature
        partial.drafted = [Requirement("보류 기능","보류 내용",Scenario("준비","보류 동작","결과"))] + feature.requirements
        partial.decisions = [AnalysisDecision(question:"정책",choices:["A","B"],requirementIDs:["FR-01-01"])]
        partial.deferred = ["정책"]
        precondition(!partial.designPrompt(1).contains("보류 동작") && !partial.designPrompt(1).contains("FR-01-01"))
        do { try partial.acceptDesign(contract,stage:1); preconditionFailure() } catch {}
        try partial.acceptDesign(contract.replacingOccurrences(of:"FR-01",with:"FR-02"),stage:1)
        let exported = FeatureDocuments(f:partial).files()
        precondition(partial.edits?[1]?.endpoint == "POST /clone")
        precondition(exported["testcase/열람실-빈자리-보기_FR01.md"] == nil && exported["testcase/열람실-빈자리-보기_FR02.md"]?.contains("FR.02.STC.001") == true)
        try feature.acceptDesign(contract,stage:1)
        precondition(feature.designPrompt(2).contains("/clone") && feature.checks(4).isEmpty)
        feature.step = 2
        try feature.acceptDesign(#"{"details":[{"fr":"FR-01-01","function":"copy()","calls":["clone.swift:copy"],"storage":"DB","result":"복제","risk":"경합","mitigation":"잠금"}]}"#,stage:2)
        try feature.syncDocs(root:root)
        let doc = folder.appendingPathComponent("LLD_열람실-빈자리-보기.md")
        let text = try String(contentsOf:doc,encoding:.utf8)
        let untouched = try String(contentsOf:other,encoding:.utf8)
        precondition(text.contains("clone.swift:copy") && text.contains("FR.01.UNIT.001") && untouched == "직접 작성한 문서")
        let api = try String(contentsOf:folder.appendingPathComponent("API_열람실-빈자리-보기.md"),encoding:.utf8)
        for fixed in ["## 1-C. Technical Constraints\n미작성\n","## 8. 외부 의존성\n미확인\n","### 범위 밖\n미작성\n","|경합|미정|미정|미정|잠금|"] { precondition(text.contains(fixed)) }
        precondition(api.contains("공통 헤더와 버전은 미정입니다."))
        // Orch가 쓴 뒤에 사용자가 고친 문서는 남기고 나머지만 갱신한다. 오류에 적힌 파일을 지우면 다시 쓴다.
        do {
            let place = root.appendingPathComponent("edited"), fm = FileManager.default; try fm.createDirectory(at:place,withIntermediateDirectories:true)
            var x = feature; x.workID = UUID(); x.writtenDocs = nil; try x.syncDocs(root:place)
            let docs = place.appendingPathComponent("docs/orch-" + x.workID!.uuidString.lowercased()), lld = "LLD_열람실-빈자리-보기.md", spec = "API_열람실-빈자리-보기.md", list = "testcase/열람실-빈자리-보기_testcase.md"
            func read(_ name:String) -> String? { try? String(contentsOf:docs.appendingPathComponent(name),encoding:.utf8) }
            func write(_ name:String,_ text:String) throws { try text.write(to:docs.appendingPathComponent(name),atomically:true,encoding:.utf8) }
            func refusal() -> String? { do { try x.syncDocs(root:place); return nil } catch { return error.localizedDescription } }
            func notice(_ names:String) -> String { "Orch가 저장한 뒤에 내용이 바뀐 문서는 덮어쓰지 않았습니다: \(names). Orch가 다시 쓰게 하려면 작업 폴더의 ‘docs/orch-\(x.workID!.uuidString.lowercased())’에서 이 파일을 지운 뒤 ‘문서 갱신’을 눌러 주세요." }
            precondition(Set(x.writtenDocs!.keys) == Set(FeatureDocuments(f:x).files().keys) && read(list) != nil && refusal() == nil)
            let mine = read(lld)! + "사용자가 적은 내용\n"; try write(lld,mine); x.edits?[0]?.auth = "운영자만"
            for _ in 0..<2 { let text = refusal(); precondition(text == notice(lld) && read(lld) == mine && read(spec)!.contains("운영자만"),text ?? "") }
            x = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(x)); precondition(refusal() == notice(lld) && read(lld) == mine)   // 앱을 다시 실행해도 같다.
            try fm.removeItem(at:docs.appendingPathComponent(lld)); precondition(refusal() == nil && read(lld)!.hasPrefix(docMarker(x.workID!)) && read(lld)!.contains("운영자만"))
            // 첫 줄의 표식을 지운 문서와, 이름을 바꾼 뒤의 예전 문서도 남긴다. 고치지 않은 예전 문서는 지운다.
            try write(lld,"표식 없이 고친 문서"); try write(spec,read(spec)! + "추가\n"); precondition(refusal() == notice("\(spec), \(lld)") && read(lld) == "표식 없이 고친 문서")
            precondition(x.rename("빈자리 개선") && refusal() == notice("\(spec), \(lld)") && read(lld) == "표식 없이 고친 문서" && read(spec)!.hasSuffix("추가\n") && read(list) == nil && read("LLD_빈자리-개선.md") != nil && x.writtenDocs?[list] == nil)
            for name in [lld,spec] { try fm.removeItem(at:docs.appendingPathComponent(name)) }; precondition(refusal() == nil && read(lld) == nil)
            // 새로 쓸 내용과 같으면 고친 것으로 보지 않는다. 해시가 없는 예전 스토리는 지금처럼 덮어쓴다.
            let next = "LLD_빈자리-개선.md", now = read(next)!; x.writtenDocs?[next] = "예전 해시"; precondition(refusal() == nil && x.writtenDocs?[next] == Worktree.digest(Data(now.utf8)))
            try write(next,now + "사용자가 적은 내용\n"); x.writtenDocs = nil; precondition(refusal() == nil && read(next) == now && x.writtenDocs?[next] != nil)
        }
        do {
            let full = rich.replacingOccurrences(of:"{\"name\":\"서버\",\"role\":\"저장\"}",with:"{\"name\":\"결제사\",\"role\":\"결제 승인\",\"kind\":\"외부 시스템\",\"source\":\"신규\"},{\"name\":\"서버\",\"role\":\"저장\"}").dropLast() + #","common":{"headers":"Authorization","version":"URL 경로의 v1"}}"#
            let linked = String(full).replacingOccurrences(of:"\"links\":[",with:"\"links\":[{\"from\":\"서버\",\"to\":\"결제사\",\"action\":\"승인 요청\"},")
            var g = Feature.samples[0]; g.workID = UUID(); g.designLevel = 0
            try g.acceptDesign(linked,stage:1); g.step = 2
            precondition(g.apiCommon?.headers == "Authorization")
            try g.acceptDesign(#"{"details":[{"fr":"FR-01-01","function":"copy()","calls":["clone.swift:copy"],"storage":"DB","result":"복제","risk":"경합","mitigation":"잠금","symptom":"중복 복제","cause":"동시 요청","severity":"major"}]}"#,stage:2)
            g.technical = [QualityRequirement(name:"Swift 5",detail:"macOS 14 이상",references:["a"])]
            g.outOfScope = [QualityRequirement(name:"일괄 복제",detail:"이번 범위 제외",references:["b"])]
            let out = FeatureDocuments(f:g).files()
            let lld = out["LLD_열람실-빈자리-보기.md"]!, spec = out["API_열람실-빈자리-보기.md"]!
            precondition(lld.contains("Swift 5|macOS 14 이상") && lld.contains("|결제사|결제 승인|신규|서버 → 결제사 · 승인 요청|") && lld.contains("|일괄 복제|이번 범위 제외|") && lld.contains("|경합|중복 복제|동시 요청|Major|잠금|"))
            precondition(!lld.contains("## 1-C. Technical Constraints\n미작성") && !lld.contains("## 8. 외부 의존성\n미확인") && !lld.contains("### 범위 밖\n미작성") && !lld.contains("미정|미정"))
            precondition(spec.contains("공통 헤더: Authorization. 버전: URL 경로의 v1.") && !spec.contains("공통 헤더와 버전은 미정입니다."))
            var weak = g; try weak.acceptDesign(#"{"details":[{"fr":"FR-01-01","function":"copy()","calls":["clone.swift:copy"],"storage":"DB","result":"복제","risk":"경합","mitigation":"잠금","symptom":3,"cause":" ","severity":"Fatal"}]}"#,stage:2)
            precondition(weak.plans[0].fmea == nil)
            let held = FeatureDocuments(f:partial).files()["LLD_열람실-빈자리-보기.md"]!
            precondition(held.contains("|FR-01-01 보류 기능|결정 보류|") && !held.contains("### 범위 밖\n미작성"))
            var ed = g.plans[0]; ed.mitigation = "재시도"; precondition(ed.edited(from:g.plans[0]).fmea == nil && g.plans[0].edited(from:g.plans[0]).fmea != nil)
            var inj = g; inj.apiCommon = APICommon(headers:"A\n## 주입",version:"v1\n# x"); precondition(!FeatureDocuments(f:inj).files()["API_열람실-빈자리-보기.md"]!.contains("\n## 주입"))
            var kept = g; kept.step = 5; kept.testFiles = [5:[],6:["a"]]; kept.invalidate(after:1); precondition(kept.testFiles == [5:[],6:[]])
            var c = g; c.invalidate(after:1)
            precondition(c.plans[0].fmea == nil && c.apiCommon?.version == "URL 경로의 v1")
            c.invalidate(after:0)
            precondition(c.apiCommon == nil)
            let none = rich.replacingOccurrences(of:"{\"name\":\"서버\",\"role\":\"저장\"}",with:"{\"name\":\"서버\",\"role\":\"저장\",\"kind\":\"서비스\"}")
            var n = Feature.samples[0]; n.workID = UUID(); n.designLevel = 0; try n.acceptDesign(none,stage:1)
            precondition(FeatureDocuments(f:n).files()["LLD_열람실-빈자리-보기.md"]!.contains("설계에서 확인된 외부 시스템이 없습니다."))
        }
        do {
            func fresh() -> Feature { var x = Feature.samples[0]; x.workID = UUID(); x.designLevel = 0; return x }
            precondition(fresh().designPrompt(1).contains("\"params\":[{\"name\":\"title\",\"in\":\"body\"") && fresh().designPrompt(1).contains("card.number처럼 점으로 연결"))
            let typed = contract.replacingOccurrences(of:"\"model\":\"복제본\"",with:"\"model\":\"복제본\",\"params\":[{\"name\":\"id\",\"in\":\"path\",\"type\":\"integer\",\"required\":true,\"description\":\"원본 ID\"},{\"name\":\"opt.flag\",\"in\":\"body\",\"type\":\"boolean\"}]")
            var a = fresh(); try a.acceptDesign(typed,stage:1)
            let saved = a.plans[0].params ?? []
            precondition(saved.count == 2 && saved[0].location == "path" && saved[0].required == true && saved[1].required == nil && a.plans[0].parameters.map(\.name) == ["id","opt.flag"])
            let spec = FeatureDocuments(f:a).files()["API_열람실-빈자리-보기.md"]!
            precondition(spec.contains("#### 요청\n") && spec.contains("|이름|위치|타입|필수|설명|") && spec.contains("|id|path|integer|필수|원본 ID|") && spec.contains("|opt.flag|body|boolean|||"))
            for bad in ["\"oops\"","[{\"in\":\"body\"}]","[{\"name\":3}]"] {
                var b = fresh(); try b.acceptDesign(contract.replacingOccurrences(of:"\"model\":\"복제본\"",with:"\"model\":\"복제본\",\"params\":" + bad),stage:1)
                precondition(b.plans.count == 1 && b.plans[0].params == nil)
            }
            var e = a.plans[0]; e.input = "{\"x\":1}"
            precondition(e.edited(from:a.plans[0]).params == nil && a.plans[0].edited(from:a.plans[0]).params?.count == 2)
            let legacy = Plan("n","POST /cards/{libraryId}","libraryId = 42 · {\"card\":{\"number\":\"1\",\"valid\":true},\"amount\":3,\"tags\":[]}","200 · {}","a","m","f",invalid:"",missing:"",risk:"",mitigation:"")
            let derived = legacy.parameters
            precondition(derived.map(\.name) == ["libraryId","amount","card","card.number","card.valid","tags"] && derived.map { $0.location ?? "" } == ["path","body","body","body","body","body"])
            precondition(derived.map { $0.type ?? "" } == ["number","number","object","string","boolean","array"] && derived.allSatisfy { $0.required == nil && $0.description == nil })
            let query = Plan("n","GET /a","?title=sea&language=ko","200 · {}","a","m","f",invalid:"",missing:"",risk:"",mitigation:"").parameters
            precondition(query.map(\.name) == ["language","title"] && query.allSatisfy { $0.location == "query" && $0.type == "string" })
            func blocks(_ input:String) -> Plan { Plan("n","GET /a",input,"200 · {}","a","m","f",invalid:"",missing:"",risk:"",mitigation:"") }
            precondition(blocks("{\"query\":{\"owner\":\"A\"}}").parameters.map { ($0.location ?? "") + "." + $0.name } == ["query.owner"])
            precondition(blocks("{\"path\":{\"id\":1},\"body\":{\"on\":true}}").requestBlocks.map(\.0) == ["경로 매개변수","요청 본문"])
            precondition(["{\"query\":\"글\"}","{\"query\":{},\"name\":1}","{\"body\":{\"a\":1}}","{}"].allSatisfy { blocks($0).requestBlocks.map(\.0) == ["요청 본문"] })
            // 위치별로 묶은 예시의 header도 요청 헤더이다. 이미 저장된 설계도 위치별로 나누고, 위치의 이름은 파라미터가 되지 않는다.
            func request(_ endpoint:String,_ input:String,_ params:[(String,String?)] = []) -> Plan { var p = blocks(input); p.endpoint = endpoint; p.params = params.isEmpty ? nil : params.map { APIParam(name:$0.0,location:$0.1) }; return p }
            func titles(_ p:Plan) -> [String] { p.requestBlocks.map(\.0) }
            let grouped = #"{"path":{"branchId":"p"},"query":{"date":"2026-12-23"},"header":{"X-Caller":"night-batch"}}"#, places = [("branchId","path"),("date","query"),("X-Caller","header")] as [(String,String?)]
            for (endpoint,params) in [("GET /a",[]),("POST /a",[]),("GET /a",places)] {
                let p = request(endpoint,grouped,params); precondition(titles(p) == ["경로 매개변수","쿼리 매개변수","요청 헤더"] && p.parameters.map { $0.place + "." + $0.name } == ["path.branchId","query.date","header.X-Caller"])
            }
            // 본문에 있는 header 필드는 헤더로 읽지 않는다. 예시만으로 알 수 없으면 메서드와 파라미터 설명으로 확인하고, 그래도 알 수 없으면 본문이다.
            let message = #"{"header":{"title":"a"}}"#, both = #"{"header":{"X-Caller":"a"},"body":{"name":"b"}}"#, body = ["요청 본문"], head = ["요청 헤더"]
            precondition(titles(request("POST /a",#"{"header":{"title":"a"},"content":"b"}"#)) == body && titles(request("GET /a",#"{"header":"글","query":{}}"#)) == body)
            precondition(titles(request("POST /a",message)) == body && request("POST /a",message).parameters.map(\.name) == ["header","header.title"] && titles(request("POST /a",message,[("header.title","body")])) == body && titles(request("POST /a",message,[("title",nil)])) == body)
            precondition(titles(request("GET /a",message)) == head && titles(request("POST /a",message,[("Title","header")])) == head && titles(request("GET /a",message,[("header.title","body")])) == body)
            precondition(titles(request("POST /a",both)) == body && titles(request("POST /a",both,[("header.X-Caller","body"),("body.name","body")])) == body && titles(request("POST /a",both,[("name","body")])) == head + body && titles(request("POST /a",both,[("X-Caller","header")])) == head + body)
            // headers의 동작은 그대로이고, 둘이 함께 있어도 값이 사라지지 않는다.
            precondition(titles(request("POST /a",#"{"headers":{"A":"1"}}"#)) == head && titles(request("POST /a",#"{"headers":{"A":"1"},"body":{"b":1}}"#)) == head + body)
            let twice = request("POST /a",#"{"headers":{"A":"v1","B":"v2"},"header":{"B":"v3","C":"v4"}}"#), values = twice.requestBlocks.map(\.1).joined()
            precondition(titles(twice) == head + head && ["v1","v2","v3","v4"].allSatisfy { values.contains($0) } && twice.parameters.map { $0.place + "." + $0.name } == ["header.A","header.B","header.C"])
            // 내보낸 문서에도 위치별로 적는다.
            var kept = a; kept.edits?[0]?.input = grouped; kept.edits?[0]?.params = nil; precondition(FeatureDocuments(f:kept).files()["API_열람실-빈자리-보기.md"]!.contains("**요청 헤더**\n\n```json\n{\n  \"X-Caller\" : \"night-batch\"\n}\n```"))
            kept.edits?[0]?.summary = "요약"; let listed = FeatureDocuments(f:kept).files()["API_열람실-빈자리-보기.md"]!; precondition(listed.contains("|X-Caller|header|string|") && !listed.contains("\n|header") && !listed.contains("\n|path|"))
            func tree(_ names:[String]) -> [String] { paramTree(names.map { APIParam(name:$0) }).map { "\($0.depth)\($0.label)" } }
            precondition(tree(["card.number","amount","card","card.owner.name","items[]","items[].id","x.y"]) == ["0amount","0card","1number","1owner.name","0items[]","1id","0x.y"])
            precondition(tree(["a","a","a.b"]) == ["0a","1b","0a"] && tree([]).isEmpty)
            precondition(blocks("{\"a\":{\"b\":{\"c\":1}},\"l\":[{\"d\":1}]}").parameters.map(\.name) == ["a","a.b","a.b.c","l","l.d"])
            precondition(jsonDisplay("{\n  \"a\" : \"x : y\"\n}") == "{\n      \"a\": \"x : y\"\n}")
            precondition(sentences("a는 1.5. b는 America/New_York. c") == ["a는 1.5.","b는 America/New_York.","c"] && sentences("v1.0 하나") == ["v1.0 하나"] && sentences("첫 줄\n둘째. ") == ["첫 줄","둘째."])
            for text in ["{\n  \"a\\\"b\" : \"x\\\"y\",\n  \"n\" : -1.5e3,\n  \"t\" : [true, null]\n}","그냥 글입니다. \"닫히지 않은 따옴표","끝이 \"\\","", "{\"a\":1"] {
                precondition(String(jsonHighlight(text).characters) == text)
            }
            let colored = jsonHighlight("{\"a\\\"b\": \"c\"}")
            precondition(colored.runs.map { String(colored[$0.range].characters) }.contains("\"a\\\"b\""))
        }
        do {
            func fresh() -> Feature { var x = Feature.samples[0]; x.workID = UUID(); x.designLevel = 0; return x }
            func answer(_ extra:String,_ response:String,_ objects:String = "") -> String {
                #"{"architecture":{"components":[{"name":"화면","role":"요청"},{"name":"서버","role":"저장"}],"links":[{"from":"화면","to":"서버","action":"조회"}]},"contracts":[{"fr":"FR-01-01","endpoint":"POST /accounts","input":"{\"body\":{\"name\":\"A\",\"memo\":null}}","auth":"관리자","model":"계좌","# + extra + #""responses":[{"status":200,"condition":"조회","body":"{\"items\":[{\"id\":\"a\",\"owner\":{\"name\":\"b\"},\"rank\":1}],\"next\":null}""# + response + #"},{"status":201,"condition":"등록","body":"{\"id\":\"a\"}","fields":[{"name":"id","description":"계좌 ID입니다."}]},{"status":400,"condition":"누락","body":"{}"}]}]"# + objects + "}"
            }
            let account = #","objects":[{"name":"`Account`","description":" 계좌입니다. ","fields":[{"name":"id","type":"string","description":"고유 ID입니다."},{"name":"owner","type":"object"},{"name":"owner.name","type":"string"}]}]"#
            let rich = answer(#""summary":" 계좌를 `등록`합니다. ","caution":"한 번만 | 호출합니다.","params":[{"name":"name","in":"body","type":"string","required":true,"description":"이름입니다.","constraint":"최대 10자입니다.","requiredWhen":"`A`일 때만 필수입니다.","values":[{"value":"`A`","meaning":"가"},{"value":"B"}]}],"#,#","object":"Account","fields":[{"name":"items","type":"array","description":"목록입니다."}]"#,account)
            var a = fresh(); try a.acceptDesign(rich,stage:1)
            let p = a.plans[0], name = p.parameters[0]
            precondition(p.summary == "계좌를 `등록`합니다." && p.caution == "한 번만 | 호출합니다." && name.constraint == "최대 10자입니다." && name.requiredWhen == "`A`일 때만 필수입니다." && name.choices == "`A`(가), `B` 중 하나입니다.")
            precondition(p.parameters.map(\.name) == ["name","memo"] && p.parameters[1].type == nil && a.apiObjects?.map(\.name) == ["Account"] && p.responses[0].object == "Account" && p.responses[2].fields == nil)
            // 객체가 설명하는 필드는 빼고 예시에만 있는 키(items.rank, next)는 남긴다.
            let listed = p.responses[0].explained(a.apiObjects ?? [])
            precondition(listed.intro == "성공하면 `items` 배열에 `Account` 객체가 담겨 돌아옵니다." && listed.fields.map(\.name) == ["items","items.rank","next"] && listed.object?.description == "계좌입니다.")
            func intro(_ body:String,_ object:String? = "Account") -> String? { APIResponse(status:200,condition:"",body:body,object:object).explained(a.apiObjects ?? []).intro }
            precondition(intro("{\"id\":1}") == "성공하면 `Account` 객체가 돌아옵니다." && intro("[{\"id\":1}]") == "성공하면 `Account` 객체가 담긴 배열이 돌아옵니다." && intro("{\"data\":{\"a\":{\"id\":1}}}") == "성공하면 `data.a`에 `Account` 객체가 담겨 돌아옵니다.")
            precondition(intro("[{\"x\":1}]",nil) == "성공하면 아래 필드를 가진 항목의 배열이 돌아옵니다." && intro("{\"x\":1}",nil) == nil && intro("{}",nil) == nil)
            let spec = FeatureDocuments(f:a).files()["API_열람실-빈자리-보기.md"]!, fields = a.designFields
            for part in ["계좌를 `등록`합니다.\n\n> **주의**: 한 번만 &#124; 호출합니다.\n\n**인증·권한**","|name|body|string|`A`일 때만 필수입니다.|이름입니다.|`A`(가), `B` 중 하나입니다.|최대 10자입니다.|","|items|array|목록입니다.|||","## 공통 객체\n\n### Account\n\n계좌입니다.\n\n|이름|타입|설명|가능한 값|제약|","|owner.name|string||||"] { precondition(spec.contains(part),part) }
            precondition(fields["FR-01-01 · API"]!.contains("\n주의: 한 번만 | 호출합니다.\nbody name(string): 이름입니다. `A`(가), `B` 중 하나입니다. `A`일 때만 필수입니다. 최대 10자입니다.\n200 응답 객체: Account\n") && fields["공통 객체 · Account"]!.hasPrefix("계좌입니다.\nid(string): 고유 ID입니다."))
            // 형식이 틀린 새 값은 그 값만 버리고, 없는 객체 이름은 무시하고 예시의 필드를 쓴다.
            var b = fresh(); try b.acceptDesign(answer(#""summary":3,"caution":" ","params":[{"name":"name","description":"이름입니다.","constraint":1,"values":"A"},{"in":"body"}],"#,#","object":"None","fields":"oops""#,#","objects":[{"name":"X"},3]"#),stage:1)
            let q = b.plans[0]
            precondition(q.summary == nil && q.caution == nil && q.params?.count == 1 && q.params?[0].description == "이름입니다." && q.params?[0].constraint == nil && q.params?[0].values == nil && b.apiObjects == nil && q.responses[0].object == nil)
            precondition(q.responses[0].explained([]).fields.map(\.name) == ["items","items.id","items.owner","items.owner.name","items.rank","next"])
            // 본문을 고친 응답의 설명만 비우고, 쓰는 곳이 없어진 객체는 보여 주지 않는다.
            var e = p; e.summary = "  "; e.customResponses?[0].body = "{\"x\":1}"; e = e.edited(from:p)
            precondition(e.summary == nil && e.caution == p.caution && e.params?.count == 1 && e.customResponses?[0].object == nil && e.customResponses?[0].fields == nil && e.customResponses?[1].fields?.count == 1 && p.edited(from:p).customResponses?[0].object == "Account")
            var moved = a; moved.edits?[0] = e
            precondition(a.commonObjects.count == 1 && moved.commonObjects.isEmpty)
            var c = a; c.invalidate(after:1); precondition(c.apiObjects?.count == 1); c.invalidate(after:0); precondition(c.apiObjects == nil)
            let wrapped = Plan("n","POST /a","{\"body\":{\"a\":1}}","200 · {}","a","m","f",invalid:"",missing:"",risk:"",mitigation:"")
            var named = wrapped; named.params = [APIParam(name:"body.a",location:"body")]
            precondition(wrapped.parameters.map(\.name) == ["a"] && named.parameters.map(\.name) == ["body.a","body"])
            // 새 값이 없는 설계는 버전 비교와 문서가 예전과 한 글자도 다르지 않아야 한다.
            var old = fresh(); try old.acceptDesign(contract.replacingOccurrences(of:"\"model\":\"복제본\"",with:"\"model\":\"복제본\",\"params\":[{\"name\":\"id\",\"in\":\"path\",\"type\":\"integer\",\"required\":true,\"description\":\"원본 ID\"}]"),stage:1)
            precondition(!old.plans[0].templated && old.designFields["FR-01-01 · API"] == "POST /clone\n{}\n관리자\n복제본" && !old.designFields.keys.contains { $0.hasPrefix("공통 객체") })
            let before = "\n### POST /clone\n\n**인증·권한**: 관리자\n\n\(old.plans[0].name)\n\n#### 요청\n\n|이름|위치|타입|필수|설명|\n|---|---|---|---|---|\n|id|path|integer|필수|원본 ID|\n\n**요청 본문**\n\n```json\n{\n\n}\n```\n\n#### 성공 응답\n\n##### HTTP 201 · 완료\n\n```json\n{\n\n}\n```\n\n#### 오류 응답\n\n##### HTTP 400 · 누락\n\n```json\n{\n\n}\n```\n"
            precondition(FeatureDocuments(f:old).files()["API_열람실-빈자리-보기.md"]!.hasSuffix(before))
            // 새 프로퍼티가 없는 저장 데이터
            let saved = try JSONDecoder().decode(Plan.self,from:Data(#"{"name":"n","endpoint":"GET /a","input":"{}","output":"","auth":"a","model":"m","function":"","risk":"","mitigation":"","errors":[],"params":[{"name":"id","in":"path"}],"customResponses":[{"id":"00000000-0000-0000-0000-000000000001","status":200,"condition":"","body":"{}"}]}"#.utf8))
            precondition(saved.params?[0].name == "id" && saved.customResponses?[0].status == 200 && !saved.templated)
            let again = try JSONDecoder().decode(Feature.self,from:JSONEncoder().encode(a))
            precondition(again.designFields == a.designFields && again.plans[0].params?[0].values?.count == 2 && again.apiObjects?[0].fields.count == 3)
            for (text,shown,codes) in [("`a` b `c`","\u{a0}a\u{a0} b \u{a0}c\u{a0}",["\u{a0}a\u{a0}","\u{a0}c\u{a0}"]),("짝이 `없음","짝이 `없음",[]),("`a` `b","\u{a0}a\u{a0} `b",["\u{a0}a\u{a0}"]),("``빈``","``빈``",[]),("","",[]),("그냥 글","그냥 글",[])] {
                let styled = codeText(text)
                precondition(String(styled.characters) == shown && styled.runs[\.backgroundColor].filter { $0.0 != nil }.map { String(styled[$0.1].characters) } == codes,text)
            }
        }
        feature.step = 5; feature.results = ["FR.01.UNIT.001":"통과"]
        feature.invalidate(after:1)
        precondition(feature.designLevel == 1 && feature.plans[0].function.isEmpty && feature.versions?.count == 2 && feature.results == nil)
        // 이름을 바꾸면 같은 폴더에 새 이름의 문서만 남고 사용자의 문서는 그대로 둔다. 다시 설계해도 새 이름을 유지한다.
        precondition(feature.rename("빈자리 개선"))
        try feature.syncDocs(root:root)
        let renamed = try FileManager.default.contentsOfDirectory(atPath:folder.path).filter { $0.hasSuffix(".md") }
        precondition(renamed.contains("LLD_빈자리-개선.md") && !renamed.contains { $0.contains("열람실-빈자리-보기") } && renamed.contains("notes.md"))
        let kept = try String(contentsOf:other,encoding:.utf8); precondition(kept == "직접 작성한 문서")
        var redesigned = feature; redesigned.invalidate(after:0); redesigned.step = 1; try redesigned.acceptDesign(contract,stage:1)
        precondition(redesigned.title == "빈자리 개선")
        try "직접 작성한 문서".write(to:folder.appendingPathComponent("LLD_빈자리-개선.md"),atomically:true,encoding:.utf8)
        do { try feature.syncDocs(root:root); preconditionFailure() } catch {}
        // 상세 설계의 "신규 제안" 표시, 중복 번호, 작성 과정 설명을 정리한다. 실패 항목은 모아서 한 번에 알린다.
        do {
            var failed = [String]()
            func expect(_ ok:Bool,_ label:String) { if !ok { failed.append(label) } }
            var base = Feature.samples[0]; base.workID = UUID(); base.designLevel = 0; try base.acceptDesign(contract,stage:1); base.step = 2
            let function = "findRoute(from: Place, to: Place) → WalkRoute [신규 제안]"
            let calls = ["[신규 제안] campus/route/RouteCache:find · 1. 오늘 계산한 길이 있으면 그 길을 바로 돌려줍니다.",
                         "[신규 제안] campus/route/WalkPlanner:plan · 2. 계단이 가장 적은 길을 계산합니다. 5초 안에 끝나지 않으면 504 ROUTE_TIMEOUT을 반환합니다.",
                         "[신규 제안] campus/route/RouteCache:keep · 3. 계산한 길을 자정까지 보관합니다."]
            let storage = "계산한 길은 메모리에만 두고 자정에 지웁니다. 기존 코드와 스키마를 확인하지 못해, 이 문서의 파일 경로와 함수명은 모두 신규 제안이며 저장소 이름은 설계 자료를 따릅니다."
            let cleanStorage = "계산한 길은 메모리에만 두고 자정에 지웁니다."
            func answer(_ function:String,_ calls:[String],_ storage:Any) throws -> String {
                let row:[String:Any] = ["fr":"FR-01-01","function":function,"calls":calls,"storage":storage,"result":"복제","risk":"경합","mitigation":"잠금"]
                return String(decoding:try JSONSerialization.data(withJSONObject:["details":[row]]),as:UTF8.self)
            }
            var fresh = base; try fresh.acceptDesign(try answer(function,calls,storage),stage:2)
            let detail = fresh.plans[0].detail
            expect(fresh.plans[0].function == "findRoute(from: Place, to: Place) → WalkRoute","1 function")
            expect(detail.steps.count == 3 && detail.steps[1] == "campus/route/WalkPlanner:plan · 계단이 가장 적은 길을 계산합니다. 5초 안에 끝나지 않으면 504 ROUTE_TIMEOUT을 반환합니다." && detail.steps[2] == "campus/route/RouteCache:keep · 계산한 길을 자정까지 보관합니다.","1 steps")
            expect(detail.storage == cleanStorage,"1 storage")
            var old = base; var plan = old.plans[0]; plan.function = function; plan.risk = "경합"; plan.mitigation = "잠금"
            plan.customDetail = FunctionDetail(calls.joined(separator:"\n"),storage,"복제"); old.edits = [old.requirementIndices[0]:plan]; old.designLevel = 2
            let units = old.checks(4).map { [$0.setup,$0.action,$0.expected].joined(separator:"\n") }.joined(separator:"\n")
            let lld = FeatureDocuments(f:old).files()["LLD_열람실-빈자리-보기.md"]!, prompt = old.codePrompt(3,failure:nil)
            for (name,text) in [("checks",units),("LLD",lld),("codePrompt",prompt)] {
                expect(text.contains("WalkPlanner") && !text.contains("신규 제안"),"2 \(name) 신규 제안")
                expect(!text.contains("· 1. ") && !text.contains("· 3. "),"2 \(name) 중복 번호")
            }
            expect(old.designFields["FR-01-01 · 함수"] == [function,calls.joined(separator:"\n"),storage,"복제"].joined(separator:"\n"),"2 designFields 원문")
            var listed = base; do { try listed.acceptDesign(try answer("f()",["a.swift:f"],["1~1을 처리합니다.","저장소입니다."]),stage:2); expect(listed.plans[0].detail.storage == "1~1을 처리합니다.\n저장소입니다.","3 storage 배열") } catch { expect(false,"3 storage 배열 거부") }
            for empty:Any in ["",[String](),["  "]] { var bad = base; do { try bad.acceptDesign(try answer("f()",["a.swift:f"],empty),stage:2); expect(false,"3 빈 storage") } catch {} }
            var broken = base; try broken.acceptDesign(try answer("f()",["a.swift:f · 첫째입니다.\n둘째입니다.","b.swift:g · 셋째입니다."],"DB"),stage:2)
            expect(broken.plans[0].detail.steps == ["a.swift:f · 첫째입니다. 둘째입니다.","b.swift:g · 셋째입니다."],"4 단계 수")
            let keep = ["상태를 NEW(신규)로 저장합니다.","[신규] 버튼을 누르면 등록 화면을 엽니다.","1.5배와 `yyyy.MM.dd`, a.b.c를 확인합니다.",
                        "시작일이 2026. 1. 5. 이후인지 확인합니다.","(1) 자리가 있으면 저장하고 (2) 없으면 409를 반환합니다.","우선순위는 다음과 같습니다. 1. 오늘 행사 2. 내일 행사입니다.","상태가 [신규 제안]이면 담당자를 지정합니다."]
            var kept = base; try kept.acceptDesign(try answer("f()",keep.map { "a.swift:f · " + $0 },keep.joined(separator:" ")),stage:2)
            expect(kept.plans[0].detail.steps == keep.map { "a.swift:f · " + $0 } && kept.plans[0].detail.storage == keep.joined(separator:" "),"5 설계 내용 유지")
            let request = base.designPrompt(2)
            for (i,text) in ["측정한 기온을 1분마다 저장하며, 기존 스키마를 확인하지 못해 테이블 이름은 신규 제안입니다. 7일이 지난 기온은 지웁니다.","파일 경로와 신규 제안 상태를 proposal 테이블에 저장합니다. 이력은 남기지 않습니다."].enumerated() {
                var stored = base; try stored.acceptDesign(try answer("f()",["a.swift:f"],text),stage:2); expect(stored.plans[0].detail.storage == text,"5 storage 보존 \(i+1)")
            }
            var tight = base; try tight.acceptDesign(try answer("f()",["a.swift:f · 1.필수값을 확인합니다."],"DB"),stage:2)
            expect(tight.plans[0].detail.steps == ["a.swift:f · 필수값을 확인합니다."],"5 붙은 번호 제거")
            expect(sentences("시작일이 2026. 1. 5. 이후인지 봅니다. 끝입니다.").count == 2 && sentences("1. A합니다. 2. B합니다.") == ["1. A합니다.","2. B합니다."] && sentences("최대 100. 기본 20. 중복 불가").count == 3 && sentences("대출 기간(2026. 1. 5.~2026. 12. 31.)을 확인합니다. 끝입니다.") == ["대출 기간(2026. 1. 5.~2026. 12. 31.)을 확인합니다.","끝입니다."],"5 sentences")
            let again = old.designPrompt(2)
            expect(again.contains("WalkPlanner") && !again.contains("신규 제안") && !again.contains("· 1. "),"7 재설계 designPrompt")
            expect(["번호를 직접 쓰지 마세요","작성 과정에 대한 설명은 넣지 마세요","잠그거나 다시 확인해야 하는 조회 단계도"].allSatisfy { request.contains($0) },"7 designPrompt 규칙")
            expect(lld.contains("1. campus/route/RouteCache:find · 오늘") && lld.contains("3. campus/route/RouteCache:keep · 계산한"),"6 LLD 번호")
            expect(request.contains("3~5를 하나의 트랜잭션으로 처리합니다.") && !request.contains("새로 만들 항목은 명시하세요"),"7 designPrompt")
            precondition(failed.isEmpty,"상세 설계 정리 실패: " + failed.joined(separator:", "))
        }
        print("설계 검증, 인계, 버전 보존, 재검토, 문서 동기화 확인 완료")
    }
}
#endif
