
let storiesKey = "orch.stories.v1"
/// 요구사항 원문 하나. 폴더별로 할 일은 태스크(part가 있는 Feature)로 나누어 items에 저장한다. 나중에 추가하는 값은 옵셔널이어야 한다.
struct Story: Codable, Identifiable {
    var id = UUID()
    var project, title, spec: String
    var source: URL?
    var gates: [Bool]
    var isModification: Bool?
    var created = Date()
    var history: [String]
    var split: StorySplit?        // 마지막으로 나눈 결과
    var splitError: String?       // 나누지 못했거나 중단한 이유
    var pendingJob: UUID?         // 나누는 중인 작업
    var usage: [AgentUsage]?
}
struct StorySplit: Codable, Equatable {
    struct Skipped: Codable, Equatable { var folder, reason: String }
    struct Excluded: Codable, Equatable { var quote, reason: String }
    var summary: String
    var skipped: [Skipped]        // 변경이 필요 없는 폴더
    var excluded: [Excluded]      // 코드와 무관한 원문
    var missing: [UUID]?          // 다시 나눈 결과에 없는 태스크의 workID
}
/// 태스크가 스토리에서 맡은 부분. 나중에 추가하는 값은 옵셔널이어야 한다.
struct StoryPart: Codable, Equatable {
    var story: UUID, storyTitle: String
    var reason: String?           // 맡은 이유
    var quotes: [String]          // 맡은 원문 구절
    var provides: [String]?       // 새로 만들거나 바꾸는 API
    var needs: [Need]?            // 다른 태스크가 만드는 API 가운데 사용하는 것
    var loose: [UUID]?            // needs 가운데 기다리지 않기로 한 태스크의 workID
    var held: Bool?               // API 설계를 기다리는 중
    var apis: [UUID:Spec]?        // 설계할 때 받은 상대 태스크의 명세
    var seen: [UUID:[String]]?    // 설계를 유지하기로 했을 때 확인한 명세의 모양
    var origin: UUID?             // 다른 태스크에서 분리되었으면 원래 태스크의 workID
}
/// API 명세. text는 에이전트에게 전달하는 내용이고 shape은 바뀌었는지 비교하는 내용이다.
struct Spec: Codable, Equatable { var text: [String:String], shape: [String] }

/// 저장한 내용을 읽지 못했을 때 보여 줄 창. 하나라도 있으면 아무것도 저장하지 않는다.
func unreadNotices(from defaults:UserDefaults = .standard) -> [String] {
    (restore([Feature].self,from:defaults,key:key).failed ? ["저장 복원 실패"] : []) + (restore([Story].self,from:defaults,key:storiesKey).failed ? ["스토리 복원 실패"] : [])
}
extension [Story] {
    /// 태스크만 남은 스토리를 태스크의 값으로 다시 만든다. 분리된 태스크에는 원문의 일부만 있으므로 분리되지 않은 태스크의 값을 먼저 쓴다.
    func restored(from items:[Feature]) -> [Story] {
        var all = self
        for id in items.compactMap({ $0.part?.story }) where !all.contains(where:{ $0.id == id }) {
            let own = items.filter { $0.part?.story == id }, f = own.first { $0.part?.origin == nil } ?? own[0]
            all.append(Story(id:id,project:f.project,title:f.part?.storyTitle ?? f.title,spec:f.spec,source:f.source,gates:f.gates,isModification:f.isModification,
                             history:["Orch · 태스크에 남은 내용으로 스토리를 다시 만들었습니다."]))
        }
        return all
    }
}
extension Feature {
    /// 스토리의 이름을 바꿀 때 태스크마다 적용한다. rename처럼 Obsidian에 저장한 태스크에는 지금 이름을 남겨 같은 문서를 계속 갱신한다.
    mutating func renameStory(_ name:String) {
        guard part != nil else { return }
        if vaultSavedAt != nil { vaultTitle = vaultName }
        part?.storyTitle = name
    }
}

#if STORY_CHECK
@main private enum StoryCheck {
    static let quote = "결과를 정렬합니다."
    static func task(_ story:UUID,_ name:String,_ title:String = "backend",origin:UUID? = nil) -> Feature {
        var f = Feature.samples[3]; f.title = title; f.workID = UUID(); f.designLevel = 2; f.sourceFolder = "/w/" + title
        f.part = StoryPart(story:story,storyTitle:name,quotes:[quote],origin:origin); f.complete()
        precondition(f.completedAt != nil && f.managed); return f
    }
    /// JSON에서 이전 버전이 모르는 값을 지운다. 이전 버전에서 저장한 것과 같다.
    static func previous(_ f:Feature) throws -> Feature {
        var fields = try JSONSerialization.jsonObject(with:JSONEncoder().encode(f)) as! [String:Any]
        fields["part"] = nil; fields["sourceFolder"] = nil
        return try JSONDecoder().decode(Feature.self,from:JSONSerialization.data(withJSONObject:fields))
    }
    static func files(_ f:Feature) -> [String] { FeatureDocuments(f:f).files().keys.sorted() }

    static func main() async throws {
        try checkStorage(); print("예전 데이터, 읽기 실패와 백업, 스토리 다시 만들기 확인 완료")
        try checkNames(); try await checkVault(); print("이름, 내보내기, Obsidian 저장과 이름 변경 확인 완료")
        checkSplit(); print("태스크에서 분리한 항목 확인 완료")
    }

    static func checkStorage() throws {
        // part가 없는 예전 데이터는 일반 스토리이고, 일반 스토리를 저장한 내용에는 part가 없다.
        let plain = try JSONSerialization.jsonObject(with:JSONEncoder().encode(Feature.samples)) as! [[String:Any]]
        let read = try JSONDecoder().decode([Feature].self,from:JSONSerialization.data(withJSONObject:plain))
        precondition(plain.allSatisfy { $0["part"] == nil } && read.count == Feature.samples.count && read.allSatisfy { $0.part == nil } && [Story]().restored(from:read).isEmpty)
        // 이전 버전에서 저장해서 part와 sourceFolder가 지워진 태스크는 진행 기록을 유지한 일반 스토리이다.
        let made = task(UUID(),"도서 신청"), old = try previous(made)
        precondition(old.part == nil && old.sourceFolder == nil && old.workID == made.workID && old.step == 7 && old.completedAt == made.completedAt && old.history == made.history && old.designLevel == 2)
        precondition(old.documentTitle == "backend" && old.vaultName == "backend" && old.folder == .done && [Story]().restored(from:[old]).isEmpty)

        func backups(_ key:String) -> [Data] { d.dictionaryRepresentation().filter { $0.key.hasPrefix(key + ".backup.") }.compactMap { $0.value as? Data } }
        precondition(unreadNotices(from:d).isEmpty)
        // 저장한 값이 그대로 돌아온다.
        let other = UUID(), split = StorySplit(summary:"요약",skipped:[.init(folder:"/w/docs",reason:"변경 없음")],excluded:[.init(quote:"일정",reason:"코드와 무관")],missing:[other])
        let story = Story(project:"P",title:"도서 신청",spec:"원문",source:URL(string:"https://example.com/1"),gates:[true,false,true],isModification:true,history:["접수"],split:split,splitError:"중단",pendingJob:other,usage:[AgentUsage(stage:0,agent:"A",input:1,output:2)])
        var full = made; full.part = StoryPart(story:story.id,storyTitle:"도서 신청",reason:"이유",quotes:[quote],provides:["신청 API"],needs:[Need(workID:other,api:"조회 API")],loose:[other],held:true,apis:[other:Spec(text:["GET /a":"응답"],shape:["GET /a 200"])],seen:[other:["GET /a 200"]],origin:other)
        d.set(try JSONEncoder().encode([full]),forKey:key); d.set(try JSONEncoder().encode([story]),forKey:storiesKey)
        let items = restore([Feature].self,from:d,key:key).value!, stories = restore([Story].self,from:d,key:storiesKey).value!, back = stories[0]
        precondition(items[0].part == full.part && back.id == story.id && back.split == split && back.gates == story.gates && back.source == story.source && back.created == story.created && back.pendingJob == other && back.usage?.first?.output == 2 && unreadNotices(from:d).isEmpty)
        // 스토리만 읽지 못하면 원본을 한 번만 백업하고 스토리 창만 보여 준다. 둘 다 읽지 못하면 목록의 창이 먼저이다.
        for bad in [Data("{broken".utf8),Data(#"[{"id":1}]"#.utf8)] {
            d.set(bad,forKey:storiesKey)
            for _ in 0..<2 { let r = restore([Story].self,from:d,key:storiesKey); precondition(r.value == nil && r.failed && unreadNotices(from:d) == ["스토리 복원 실패"]) }
            precondition(d.data(forKey:storiesKey) == bad && backups(storiesKey) == [bad] && backups(key).isEmpty)
            for name in d.dictionaryRepresentation().keys where name.hasPrefix(storiesKey + ".backup.") { d.removeObject(forKey:name) }
        }
        d.set(Data("{broken".utf8),forKey:key); precondition(unreadNotices(from:d) == ["저장 복원 실패","스토리 복원 실패"])

        // Story가 없는 태스크: 원문은 분리되지 않은 태스크의 것을 쓰고, 이미 있는 스토리는 바꾸지 않는다.
        let first = UUID(), second = UUID()
        func piece(_ story:UUID,_ name:String,_ spec:String,origin:UUID?) -> Feature {
            var f = task(story,name,origin:origin); f.project = "프로젝트 " + name; f.spec = spec; f.gates = [origin == nil,true,false]; f.isModification = origin == nil; f.source = URL(string:"https://example.com/" + (origin == nil ? "whole" : "part")); return f
        }
        let list = [Feature.samples[0],piece(first,"도서 신청","일부",origin:UUID()),piece(second,"대출 연장","연장의 일부",origin:UUID()),piece(first,"도서 신청","원문 전체",origin:nil),piece(story.id,"바뀐 이름","다른 원문",origin:nil)]
        let again = [story].restored(from:list)
        precondition(again.map(\.id) == [story.id,first,second] && again[0].title == "도서 신청" && again[0].spec == "원문" && again[0].split == split && again[0].history == ["접수"])
        precondition(again[1].project == "프로젝트 도서 신청" && again[1].title == "도서 신청" && again[1].spec == "원문 전체" && again[1].gates == [true,true,false] && again[1].isModification == true && again[1].source?.lastPathComponent == "whole" && again[1].split == nil && again[1].history.count == 1)
        precondition(again[2].title == "대출 연장" && again[2].spec == "연장의 일부" && again[2].gates == [false,true,false] && again[2].isModification == false && again[2].source?.lastPathComponent == "part")
        precondition(again.restored(from:list).map(\.history) == again.map(\.history))
    }

    static func checkNames() throws {
        // 기존 스토리의 이름은 그대로이다.
        var plain = Feature.samples[3]; plain.title = "행사: 복사"
        precondition(plain.documentTitle == plain.title && plain.vaultName == plain.title && files(plain).contains("LLD_행사-복사.md") && VaultReferences.topic(plain,0)[0] == plain.title)
        plain.title = String(repeating:"가",count:60); precondition(files(plain).contains("LLD_" + String(repeating:"가",count:44) + ".md"))
        // 태스크의 이름에는 스토리 이름과 폴더 이름이 모두 있고, 검색에는 스토리 이름만 쓴다.
        let one = task(UUID(),"도서 신청"), two = task(UUID(),"대출 연장")
        precondition(one.documentTitle == "도서 신청 · backend" && one.vaultName == one.documentTitle && one.shortTitle == "backend" && (0...1).allSatisfy { VaultReferences.topic(one,$0)[0] == "도서 신청" })
        // 긴 한글 이름은 줄여서 쓰고, 영문 폴더 이름은 잘리지 않는다.
        let long = task(UUID(),String(repeating:"가",count:60)), wide = task(UUID(),String(repeating:"가",count:60),String(repeating:"나",count:40))
        precondition(files(long).contains("LLD_" + String(repeating:"가",count:45) + "-backend.md") && VaultPath.name(long.vaultName).hasSuffix(" · backend"))
        precondition(files(wide).contains("LLD_" + String(repeating:"가",count:45) + "-" + String(repeating:"나",count:18) + ".md") && files(wide).allSatisfy { !$0.contains("feature") && $0.utf8.count <= 255 })
        // 폴더 이름이 같은 두 태스크를 내보내도 섞이지 않는다.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); defer { try? FileManager.default.removeItem(at:root) }
        for (f,name,absent) in [(one,"도서-신청-backend","대출 연장"),(two,"대출-연장-backend","도서 신청")] {
            let folder = try FeatureDocuments(f:f).write(to:root), text = try String(contentsOf:folder.appendingPathComponent("LLD_\(name).md"),encoding:.utf8)
            precondition(folder.lastPathComponent == name && text.contains(f.documentTitle) && !text.contains(absent))
        }
    }

    static func checkVault() async throws {
        let mock = try MockVault(); defer { mock.stop() }
        let vault = try VaultClient(server:mock.url,token:mock.token)
        func save(_ f:Feature) async throws { _ = try await VaultClient.archive(with:{ vault }) { (f,"docs") } }
        func owned(_ f:Feature) -> Set<String> { mock.with { Set($0.files.filter { docOwner($0.value) == f.workID }.keys) } }
        // 폴더 이름이 같은 태스크 세 개. 셋째는 스토리의 이름까지 같다.
        var one = task(UUID(),"도서 신청"); let two = task(UUID(),"대출 연장"), same = task(UUID(),"도서 신청"), count = files(one).count
        for f in [one,two,same,one] { try await save(f) }
        let suffix = " (\(same.workID!.uuidString.prefix(8).lowercased()))/"
        for (f,base) in [(one,"docs/Orch/도서 신청 · backend/"),(two,"docs/Orch/대출 연장 · backend/"),(same,"docs/Orch/도서 신청 · backend" + suffix)] {
            let found = try await vault.documents(of:f,in:"docs")
            precondition(owned(f).count == count && owned(f).allSatisfy { $0.hasPrefix(base) } && Set(found.map(\.path)) == owned(f),base)
        }
        precondition(mock.with { $0.files.count } == count * 3)
        // 저장한 뒤에 스토리와 태스크의 이름을 바꿔도 같은 문서를 찾고 갱신한다.
        let saved = owned(one)
        one.vaultSavedAt = one.completedAt; one.renameStory("신청 개선"); precondition(one.part?.storyTitle == "신청 개선" && one.vaultTitle == "도서 신청 · backend" && one.documentTitle == "신청 개선 · backend")
        one.renameStory("다시 개선"); precondition(one.rename("server") && one.vaultTitle == "도서 신청 · backend" && one.documentTitle == "다시 개선 · server")
        let found = try await vault.documents(of:one,in:"docs"); precondition(Set(found.map(\.path)) == saved)
        try await save(one); precondition(owned(one) == saved && mock.with { m in m.files.count == count * 3 && saved.contains { m.files[$0]!.contains("다시 개선 · server") } })
        // 태스크의 이름만 바꿔도 저장한 이름을 기억하고, 저장하는 동안 바꾸면 저장을 시작한 이름을 기억한다.
        var renamed = two; renamed.vaultSavedAt = renamed.completedAt; precondition(renamed.rename("server") && renamed.vaultTitle == "대출 연장 · backend")
        var midway = two; midway.renameStory("새 이름"); precondition(midway.vaultTitle == nil && midway.vaultName == "새 이름 · backend"); midway.wrote(as:two); precondition(midway.vaultName == "대출 연장 · backend")
        // 기존 스토리에는 적용하지 않는다.
        var plain = Feature.samples[0]; plain.vaultSavedAt = Date(); plain.renameStory("새 이름"); precondition(plain.part == nil && plain.vaultTitle == nil && plain.vaultName == plain.title)
    }

    static func checkSplit() {
        let need = UUID(), case1 = Scenario("결과","정렬","순서"), question = "정렬 기준은?"
        var f = Feature(project:"P",title:"backend",spec:"검색합니다.\n" + quote,endpoint:"POST /demo/features/1",expected:"")
        f.workID = UUID(); f.sourceFolder = "/w/backend"; f.drafted = [Requirement("검색","검색",references:["검색합니다."],case1),Requirement("정렬","정렬",references:[quote],case1)]
        f.decisions = [AnalysisDecision(question:question,choices:["이름","날짜"],requirementIDs:["FR-02-01"])]; f.deferred = [question]; f.step = 1; f.answers = [question:"이름"]
        f.part = StoryPart(story:UUID(),storyTitle:"도서 신청",reason:"이유",quotes:["검색합니다.",quote],provides:["검색 API"],needs:[Need(workID:need,api:"조회 API")],loose:[need],held:true,apis:[need:Spec(text:[:],shape:["GET /a"])],seen:[need:["GET /a"]])
        let part = f.part!, expected = { StoryPart(story:part.story,storyTitle:"도서 신청",quotes:[$0],needs:part.needs,loose:part.loose,origin:f.workID) }
        let item = f.spinOff(number:2)!
        precondition(item.part == expected(quote) && item.sourceFolder == "/w/backend" && item.workID != f.workID && item.step == 1 && f.part == part,"\(String(describing:item.part))")
        precondition(item.title == "backend · 정렬" && item.documentTitle == "도서 신청 · backend · 정렬" && item.history == ["도서 신청 · backend에서 분리 · 보류 결정: \(question) → 이름"] && item.spec.hasPrefix("[도서 신청 · backend에서 분리]\n"))
        // 요구사항 추가로 생기는 항목도 같다.
        f.amendments = ["필터를 지원합니다."]; f.proposal = Amendment(added:[Requirement("필터","필터",references:["필터를 지원합니다."],case1)],decisions:[[]],modified:[:])
        let extra = f.applyAmendment(number:3).added!
        precondition(extra.part == expected("필터를 지원합니다.") && extra.sourceFolder == "/w/backend" && extra.history == ["도서 신청 · backend에서 분리 · 요구사항 추가"] && f.part == part)
        // 분리한 태스크만 남아도 스토리를 다시 만든다.
        precondition([Story]().restored(from:[item,extra]).map(\.title) == ["도서 신청"])
        // 일반 스토리에서 분리하면 일반 스토리이다.
        f.part = nil; f.proposal = Amendment(added:extra.requirements,decisions:[[]],modified:[:])
        let plain = f.applyAmendment(number:4).added!; precondition(plain.part == nil && plain.history == ["backend에서 분리 · 요구사항 추가"])
    }
}
#endif
