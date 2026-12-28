import SwiftUI

// MARK: 자료

/// 리뷰를 조회할 때 필요한 이 Mac의 정보
struct ReviewSource: Sendable {
    /// `differs`는 merge된 것으로 완료했지만 대상 브랜치에 있는 같은 Change-Id의 커밋과 내용이 다른 커밋이다.
    struct Entry: Equatable, Sendable { let commit: Repository.Commit, title: String, merged: Bool, differs: Bool }
    let root: URL, tip: String
    /// 스토리에서 만든 커밋(오래된 순서)과, amend나 rebase로 바뀌기 전의 커밋. 커밋이 많아 일부만 읽었으면 `cut`이 true이다.
    let commits: [Entry], cut: Bool, earlier: [String]
    let branches: [String], remote: Bool, integration: Integration?, project: String, target: String
    /// 변경 번호가 같은 변경을 가리키는지. 확인할 때마다 바뀌는 연동의 상태는 비교하지 않는다.
    func sameServer(_ other:Self?) -> Bool { project == other?.project && integration?.kind == other?.integration?.kind && integration?.base == other?.integration?.base && integration?.username == other?.integration?.username }
}

struct ReviewNote: Sendable { let id, who: String, date: Date?, text: String, mine: Bool }
struct ReviewThread: Identifiable, Sendable {
    struct Line: Equatable, Sendable { let number: Int, text: String }
    /// Gerrit의 답글은 마지막 코멘트와 같은 패치 세트, 파일, 줄에 등록한다.
    struct Anchor: Sendable { var path = "", patch: Int? = nil, line: Int? = nil, side: String? = nil, parent: Int? = nil, range: [String:Int]? = nil }
    /// GitLab은 토론, GitHub는 스레드, Gerrit은 첫 코멘트의 번호
    let id: String
    var place = "", patch = "", lines = [Line](), mark: Int? = nil, notes: [ReviewNote]
    /// nil이면 해결 여부가 없는 일반 코멘트이다.
    var resolved: Bool?
    var canReply = true, canResolve = true, anchor = Anchor()
}
/// 점수나 merge 조건 한 줄
struct ReviewRow: Identifiable, Sendable {
    let name: String
    var state = "", tone = Color.gray, detail = "", met = true, votes = [(who:String,value:Int)]()
    /// 줄 수 있는 점수. 점수를 주는 항목이 아니면 nil이고, 권한이 없으면 비어 있다.
    var allowed: [Int]?
    var mine = 0
    var id: String { name }
}
/// Gerrit의 변경, GitLab의 MR, GitHub의 PR, 아직 올리지 않은 커밋을 같은 형태로 다룬다.
struct ReviewItem: Identifiable, Sendable {
    enum State: Sendable { case open, local, merged, closed }
    let id: String, title: String, state: State
    var number = 0, change = "", badge = ""
    /// 서버의 현재 커밋과, 서버에 올라간 적이 있는 커밋
    var head = "", shas = Set<String>()
    var meta = [String](), when: Date?, note = "", web: URL?
    var rows = [ReviewRow](), threads = [ReviewThread](), commits = [(sha:String,title:String)]()
    /// 부족한 승인 수나 점수. 서버가 알려 주지 않으면 nil이다.
    var short: Int?
    /// 내가 승인했는지. 승인할 수 없으면 nil이다.
    var approved: Bool?
    /// GitHub에서 승인을 취소할 때 쓰는 내 리뷰의 번호
    var review = ""
    var unresolved = 0
    /// 이 Mac의 커밋과 서버의 내용이 다른 이유
    var drift: String?
    var limits = [String]()
    init(id:String,title:String,state:State) { self.id = id; self.title = title; self.state = state }
    init(_ entry:ReviewSource.Entry,note:String = "") {
        self.init(id:String(entry.commit.sha.prefix(7)),title:entry.title,state:entry.merged ? .merged : .local); self.note = entry.merged ? "" : note
    }
}

struct ReviewBoard: Sendable {
    /// 이 값이 바뀌면 다시 조회한다.
    struct Basis: Equatable, Sendable {
        var tip: String?, state: MergeCheck.State?, merged: Int?
        var path: String, link: RepositoryLink?, integrations: [Integration]
        init(_ story:Feature,_ config:ProjectConfig,_ all:[Integration]) {
            tip = story.mergeCheck?.tip; state = story.mergeCheck?.state; merged = story.mergeCheck?.merged
            path = config.path; link = config.repository
            integrations = all.map { var item = $0; item.account = ""; item.error = ""; return item }
        }
        func sameServer(_ other:Self) -> Bool { path == other.path && link == other.link && integrations == other.integrations }
    }
    var basis: Basis, source: ReviewSource?, items = [ReviewItem](), date: Date?, tried = Date(), error: String?, limits = [String]()
    init(_ basis:Basis) { self.basis = basis }
    var kind: Integration.Kind? { source?.integration.flatMap { $0.ssh ? nil : $0.kind } }
    /// 진행 중인 변경의 미해결 코멘트 수. 연동이 없거나 아직 확인하지 못했으면 nil이다.
    var unresolved: Int? { kind == nil || date == nil ? nil : items.filter { $0.state == .open }.reduce(0) { $0 + $1.unresolved } }
}

enum ReviewAction: Sendable { case reply(ReviewThread,String,resolve:Bool?), resolve(ReviewThread,Bool), score([String:Int]), approve(Bool) }
/// 전송하지 못한 이유. `unknown`은 서버가 처리했는지 알 수 없고, `partial`은 답글만 등록됐고, `stale`은 화면을 본 뒤에 새 커밋이 올라온 경우이다.
struct ReviewFailure: LocalizedError, Equatable {
    enum Kind: Sendable { case refused, unknown, partial, stale }
    let kind: Kind, message: String
    init(_ kind:Kind,_ message:String) { self.kind = kind; self.message = message }
    var errorDescription: String? { message }
}

// MARK: 서버의 응답 해석

private typealias JSON = [String:Any]
private func rows(_ value:Any?) -> [JSON] { value as? [JSON] ?? [] }
private func text(_ value:Any?) -> String { value as? String ?? "" }
private func person(_ value:Any?) -> String {
    let user = value as? JSON
    return ["name","login","username","email"].compactMap { user?[$0] as? String }.first { !$0.isEmpty } ?? (user?["_account_id"] as? Int).map { "계정 \($0)" } ?? "알 수 없음"
}
func signed(_ n:Int) -> String { n > 0 ? "+\(n)" : n < 0 ? "−\(-n)" : "0" }

enum ReviewText {
    /// 코멘트의 글자 수, 코드 한 줄의 글자 수, 상태별 스레드 수, 스레드 하나의 코멘트 수
    static let note = 4000, line = 300, threads = 50, notes = 30
    static func clip(_ text:String) -> String { text.count > note ? text.prefix(note) + "\n… 뒷부분은 웹에서 확인해 주세요." : text }
    static func date(_ value:Any?) -> Date? {
        guard let text = value as? String else { return nil }
        if let seconds = Integration.date(text) { return Date(timeIntervalSince1970:Double(seconds)) }
        let format = ISO8601DateFormatter(); if let date = format.date(from:text) { return date }
        format.formatOptions.insert(.withFractionalSeconds); return format.date(from:text)
    }
    static func when(_ date:Date) -> String {
        let format = DateFormatter(); format.doesRelativeDateFormatting = true; format.dateStyle = .medium; format.timeStyle = .short; return format.string(from:date)
    }
    static func snippet(_ all:[Substring],_ line:Int) -> [ReviewThread.Line] {
        (line-1...line+1).filter { $0 > 0 && $0 <= all.count }.map { .init(number:$0,text:String(all[$0-1].prefix(Self.line))) }
    }
    /// GitHub의 diff 조각은 코멘트를 단 줄에서 끝난다. 끝의 세 줄을 줄 번호와 함께 읽는다.
    static func hunk(_ text:String,left:Bool) -> [ReviewThread.Line] {
        let all = text.split(separator:"\n",omittingEmptySubsequences:false), mark: Character = left ? "-" : "+"
        guard let head = all.first, head.hasPrefix("@@"), let start = head.split(separator:" ").first(where:{ $0.first == mark })?.dropFirst().split(separator:",").first, var number = Int(start) else { return [] }
        var list = [ReviewThread.Line]()
        for row in all.dropFirst() where row.first != (left ? "+" : "-") && row.first != "\\" { list.append(.init(number:number,text:String(row.dropFirst().prefix(line)))); number += 1 }
        return list.suffix(3)
    }
    private static let reasons = [
        "not_approved":"승인이 더 필요합니다.","requested_changes":"리뷰어가 변경을 요청했습니다.","discussions_not_resolved":"해결되지 않은 코멘트가 있습니다.",
        "ci_still_running":"파이프라인을 실행하고 있습니다.","ci_must_pass":"파이프라인을 통과해야 합니다.","conflict":"충돌이 있습니다.","need_rebase":"rebase가 필요합니다.",
        "draft_status":"초안 상태입니다.","not_open":"열려 있지 않습니다.","commits_status":"소스 브랜치와 커밋을 확인해 주세요.","merge_request_blocked":"다른 MR이 먼저 merge되어야 합니다.",
        "merge_time":"예약된 시각 이후에 merge할 수 있습니다.","status_checks_must_pass":"외부 상태 확인을 통과해야 합니다.",
        "security_policy_pipeline_check":"보안 정책을 확인해 주세요.","security_policy_violations":"보안 정책을 확인해 주세요.",
        "jira_association_missing":"제목이나 설명에 Jira 이슈가 필요합니다.","title_regex":"제목 형식을 확인해 주세요.","locked_paths":"잠긴 파일이 있습니다.","locked_lfs_files":"잠긴 파일이 있습니다."]
    static func mergeable(_ value:String) -> String { reasons[value] ?? "웹에서 이유를 확인해 주세요." }
    static func pipeline(_ value:String) -> (name:String,tone:Color) {
        switch value.lowercased() {
        case "success": return ("통과",green)
        case "failed","failure","error": return ("실패",.red)
        case "canceled","canceling": return ("취소됨",amber)
        case "skipped": return ("건너뜀",.gray)
        case "manual": return ("직접 실행 대기",amber)
        case "": return ("확인할 수 없음",.gray)
        default: return ("실행 중",purple)
        }
    }
}

extension ReviewItem {
    /// 표시할 수를 줄이기 전에 미해결 수를 센다.
    mutating func attach(_ all:[ReviewThread],more:Bool = false) {
        unresolved = all.count { $0.resolved == false }
        if more { limits.append("코멘트가 많아 일부만 읽었습니다. 나머지는 웹에서 확인해 주세요.") }
        var shown = [ReviewThread]()
        for state in [false,nil,true] as [Bool?] { shown += all.filter { $0.resolved == state }.prefix(ReviewText.threads) }
        if shown.count < all.count { limits.append("코멘트가 많아 미해결, 일반, 해결된 코멘트를 각각 \(ReviewText.threads)건까지만 표시합니다. 나머지는 웹에서 확인해 주세요.") }
        if shown.contains(where:{ $0.notes.count > ReviewText.notes }) { limits.append("답글이 많은 코멘트는 첫 글과 최근 글만 표시합니다.") }
        // 답글을 보낼 때 첫 코멘트나 마지막 코멘트의 번호를 쓰므로 둘 다 남긴다.
        threads = shown.map { var item = $0; if item.notes.count > ReviewText.notes { item.notes = [item.notes[0]] + item.notes.suffix(ReviewText.notes-1) }; return item }
    }
    /// 이 Mac의 커밋과 서버의 변경을 맞춰 본다. `elsewhere`는 대상 브랜치가 아닌 곳에 올린 Change-Id와 그 브랜치이다.
    static func arrange(_ source:ReviewSource,_ found:[ReviewItem],elsewhere:[String:String] = [:]) -> [ReviewItem] {
        let gerrit = source.integration?.kind == .gerrit, uploaded = found.reduce(Set<String>()) { $0.union($1.shas) }, changes = Set(found.map(\.change)).subtracting([""])
        var list = found.sorted { $0.number < $1.number }
        for i in list.indices {
            let item = list[i]
            guard let own = gerrit ? source.commits.last(where:{ $0.commit.change == item.change }) : source.commits.last else { continue }
            let sha = gerrit ? own.commit.sha : source.tip
            if item.state == .merged {
                let late = !own.commit.precedes(item.when.map { Int($0.timeIntervalSince1970) })
                if gerrit && (!own.merged || own.differs) && !item.shas.contains(sha) { list[i].drift = late ? "merge된 뒤에 수정한 커밋이 있음" : "merge되지 않은 수정이 있음" }
            } else if item.state == .open, sha != item.head {
                if item.shas.contains(sha) { list[i].drift = gerrit ? "서버에 더 새로운 패치 세트가 있음" : "서버에 더 새로운 커밋이 있음" }
                else if gerrit || !uploaded.contains(sha) { list[i].drift = "올리지 않은 수정이 있음" }
            }
        }
        for entry in source.commits where !uploaded.contains(entry.commit.sha) && entry.commit.change.map(changes.contains) != true {
            let other = entry.commit.change.flatMap { elsewhere[$0] }
            list.append(ReviewItem(entry,note:other.map { "\($0) 브랜치의 리뷰에 있음" } ?? (gerrit && entry.commit.change == nil ? "Change-Id가 없는 커밋" : "아직 푸시하지 않은 커밋")))
        }
        return list
    }
}

// MARK: 조회

extension Integration {
    /// 코멘트까지 읽는 변경의 수
    private static let details = 15
    /// 서버가 알려 준 주소는 연동한 서버의 http, https 주소일 때만 연다.
    func web(_ address:String) -> URL? {
        guard let parts = URLComponents(string:address), ["http","https"].contains(parts.scheme?.lowercased()), !host.isEmpty, parts.host?.lowercased() == host, parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }
    private func root(_ project:String) -> String {
        kind == .gitlab ? "/projects/" + Self.encoded(project) : "/repos/" + project.split(separator:"/").map { Self.encoded(String($0)) }.joined(separator:"/")
    }
    private func optional(_ path:String,query:[URLQueryItem] = [],token:String) async throws -> Any? {
        do { return try await read(path,query:query,token:token) } catch let error as ServiceError where [403,404].contains(error.status) { return nil }
    }
    /// 이전 버전의 Gerrit은 모르는 조건이 있으면 400을 반환하므로 그 조건 없이 다시 조회한다.
    private func lenient(_ path:String,query:[URLQueryItem] = [],extra:[URLQueryItem],token:String) async throws -> Any? {
        do { return try await read(path,query:query + extra,token:token) } catch let error as ServiceError where error.status == 400 { return try await read(path,query:query,token:token) }
    }
    /// 스토리의 변경, MR, PR과 코멘트를 읽는다. 서버에 부담을 주지 않도록 요청은 하나씩 보낸다.
    func reviews(_ source:ReviewSource,token:String) async throws -> (items:[ReviewItem],limits:[String]) {
        if kind == .gerrit { return try await gerrit(source,token) }
        let me = kind == .gitlab ? (try await read("/user",token:token) as? JSON)?["id"] as? Int : nil
        let (found,limits) = try await requests(source,token)
        var items = [ReviewItem](), files = [String:[Substring]]()
        for entry in found {
            var item = kind == .gitlab ? try await gitlab(entry.number,source,me,&files,token) : try await github(entry.number,source,token)
            item.commits = entry.commits; item.shas = Set(entry.commits.map(\.sha)).union([item.head]).subtracting([""])
            items.append(item)
        }
        return (ReviewItem.arrange(source,items),limits)
    }

    // Gerrit
    private func gerrit(_ source:ReviewSource,_ token:String) async throws -> (items:[ReviewItem],limits:[String]) {
        let me = (try await read("/accounts/self",token:token) as? JSON)?["_account_id"] as? Int
        let ids = source.commits.compactMap(\.commit.change).reduce(into:[String]()) { if !$0.contains($1) { $0.append($1) } }
        var found = [JSON](), limits = [String]()
        // 주소가 너무 길어지지 않게 나눠서 조회한다.
        for start in stride(from:0,to:ids.count,by:20) {
            let changes = ids[start..<min(start+20,ids.count)].map { "change:" + $0 }.joined(separator:" OR ")
            var query = [URLQueryItem(name:"q",value:changes),URLQueryItem(name:"n",value:"200")]
            query += ["DETAILED_LABELS","DETAILED_ACCOUNTS","ALL_REVISIONS"].map { URLQueryItem(name:"o",value:$0) }
            let list = rows(try await lenient("/changes/",query:query,extra:[URLQueryItem(name:"o",value:"SUBMIT_REQUIREMENTS")],token:token))
            if list.last?["_more_changes"] as? Bool == true { limits.append("같은 Change-Id의 변경이 많아 일부만 표시합니다.") }
            found += list
        }
        found = found.filter { $0["project"] as? String == source.project }
        let elsewhere = Dictionary(found.filter { $0["branch"] as? String != source.target }.map { (text($0["change_id"]),text($0["branch"])) }) { $1 }
        // 진행 중인 변경의 코멘트를 먼저 읽는다.
        found = found.filter { $0["branch"] as? String == source.target }
        found = found.filter { text($0["status"]) == "NEW" } + found.filter { text($0["status"]) != "NEW" }
        var items = [ReviewItem]()
        for row in found {
            guard var item = change(row,me) else { continue }
            if items.count < Self.details {
                let extra = [URLQueryItem(name:"enable-context",value:"true"),URLQueryItem(name:"context-padding",value:"1")]
                let files = try await lenient("/changes/\(Self.encoded(source.project))~\(item.number)/comments",extra:extra,token:token) as? [String:[JSON]] ?? [:]
                item.attach(Self.threads(files,me:me,patch:((row["revisions"] as? JSON)?[item.head] as? JSON)?["_number"] as? Int))
            } else { item.limits.append("변경이 많아 이 변경의 코멘트는 읽지 않았습니다. 웹에서 확인해 주세요.") }
            items.append(item)
        }
        return (ReviewItem.arrange(source,items,elsewhere:elsewhere),limits)
    }
    private func change(_ row:JSON,_ me:Int?) -> ReviewItem? {
        guard let number = row["_number"] as? Int else { return nil }
        let status = text(row["status"]), state: ReviewItem.State = status == "NEW" ? .open : status == "MERGED" ? .merged : .closed
        var item = ReviewItem(id:String(number),title:text(row["subject"]),state:state)
        let revisions = row["revisions"] as? [String:JSON] ?? [:], reviewers = rows((row["reviewers"] as? JSON)?["REVIEWER"])
        item.number = number; item.change = text(row["change_id"]); item.head = text(row["current_revision"]); item.shas = Set(revisions.keys); item.when = ReviewText.date(row["submitted"])
        item.badge = state == .merged ? "merge됨" : state == .closed ? "중단됨" : row["work_in_progress"] as? Bool == true ? "작업 중" : "리뷰 중"
        if let patch = revisions[item.head]?["_number"] as? Int { item.meta.append("패치 세트 \(patch)") }
        item.meta.append(reviewers.isEmpty ? "리뷰어 없음" : "리뷰어 " + reviewers.map(person).joined(separator:", "))
        item.web = web(base + "/c/" + text(row["project"]).split(separator:"/").map { Self.encoded(String($0)) }.joined(separator:"/") + "/+/\(number)")
        item.rows = labels(row,me,voters:Set(reviewers.compactMap { $0["_account_id"] as? Int }),open:state == .open)
        item.short = item.rows.contains { !$0.met } ? 1 : 0
        return item
    }
    private func labels(_ row:JSON,_ me:Int?,voters:Set<Int>,open:Bool) -> [ReviewRow] {
        let labels = row["labels"] as? [String:JSON] ?? [:], permitted = row["permitted_labels"] as? [String:[String]] ?? [:], needs = row["submit_requirements"] as? [JSON]
        // 값은 "+1", " 0", "-1"처럼 문자열이다.
        func numbers(_ list:[String]) -> [Int] { list.compactMap { Int($0.trimmingCharacters(in:.whitespaces)) }.sorted() }
        var list = labels.sorted { $0.key < $1.key }.map { key,label -> ReviewRow in
            var item = ReviewRow(name:key); item.allowed = open ? numbers(permitted[key] ?? []) : nil
            let votes = rows(label["all"])
            for vote in votes {
                guard let value = vote["value"] as? Int, let id = vote["_account_id"] as? Int else { continue }
                if id == me {
                    // 내 점수는 점수를 고르는 곳에 표시하므로, 그곳에 없는 값일 때만 여기에 표시한다.
                    item.mine = value
                    if value != 0 && item.allowed?.contains(value) != true { item.votes.append(("나",value)) }
                } else if value != 0 || voters.contains(id) { item.votes.append((person(vote),value)) }
            }
            let low = votes.compactMap { $0["value"] as? Int }.min() ?? 0, top = numbers(Array((label["values"] as? JSON ?? [:]).keys)).last ?? 0
            func unmet(_ needsTop:Bool) { item.met = false; item.tone = amber; item.state = low < 0 ? "\(signed(low)) 있음" : needsTop && top > 0 ? "\(signed(top)) 필요" : "미충족" }
            if let needs {
                guard let need = needs.first(where:{ $0["name"] as? String == key }) else { item.state = "선택"; return item }
                switch text(need["status"]) {
                case "SATISFIED": item.state = "충족"; item.tone = green
                case "OVERRIDDEN","FORCED": item.state = "예외 적용"; item.tone = green
                case "NOT_APPLICABLE": item.state = "해당 없음"
                case "ERROR","TIMEOUT": item.met = false; item.tone = amber; item.state = "확인하지 못함"
                default: unmet(text((need["submittability_expression_result"] as? JSON)?["expression"]).contains("label:\(key)=MAX"))
                }
            } else if label["optional"] as? Bool == true { item.state = "선택" }
            else if label["approved"] == nil || label["rejected"] != nil || label["blocking"] as? Bool == true { unmet(true) }
            else { item.state = "충족"; item.tone = green }
            return item
        }
        // 점수가 아닌 조건은 충족하지 못한 것만 표시한다.
        for need in needs ?? [] where labels[text(need["name"])] == nil && ["UNSATISFIED","ERROR","TIMEOUT"].contains(text(need["status"])) {
            list.append(ReviewRow(name:text(need["name"]),state:"미충족",tone:amber,detail:String(text(need["description"]).prefix(ReviewText.line)),met:false))
        }
        return list
    }
    /// 답글을 부모 코멘트로 묶는다. 해결 여부는 시간상 마지막 코멘트가 결정한다.
    private static func threads(_ files:[String:[JSON]],me:Int?,patch:Int?) -> [ReviewThread] {
        var list = [ReviewThread]()
        for (path,comments) in files.sorted(by:{ $0.key < $1.key }) {
            let parents = Dictionary(comments.map { (text($0["id"]),text($0["in_reply_to"])) }) { $1 }
            func root(_ id:String) -> String { var id = id; for _ in parents { guard let next = parents[id], parents[next] != nil else { break }; id = next }; return id }
            let place = ["/PATCHSET_LEVEL":"변경 전체","/COMMIT_MSG":"커밋 메시지","/MERGE_LIST":"merge 목록"][path] ?? path
            var found = [ReviewThread]()
            for (id,group) in Dictionary(grouping:comments,by:{ root(text($0["id"])) }) {
                let all = group.sorted { text($0["updated"]) < text($1["updated"]) }, first = all.first { text($0["id"]) == id } ?? all[0], last = all[all.count-1]
                let line = first["line"] as? Int, set = first["patch_set"] as? Int
                var item = ReviewThread(id:id,notes:all.map { note in
                    let author = note["author"] as? JSON, mine = me != nil && author?["_account_id"] as? Int == me
                    return ReviewNote(id:text(note["id"]),who:mine ? "나" : person(author),date:ReviewText.date(note["updated"]),text:ReviewText.clip(text(note["message"])),mine:mine)
                })
                item.place = place + (line.map { " · \($0)번째 줄" } ?? ""); item.mark = line; item.resolved = last["unresolved"] as? Bool != true
                if let set, set != patch { item.patch = "패치 세트 \(set)" }
                item.lines = rows(first["context_lines"]).prefix(12).compactMap { row in (row["line_number"] as? Int).map { .init(number:$0,text:String(text(row["context_line"]).prefix(ReviewText.line))) } }
                item.anchor = .init(path:path,patch:last["patch_set"] as? Int,line:last["line"] as? Int,side:last["side"] as? String,parent:last["parent"] as? Int,range:last["range"] as? [String:Int])
                found.append(item)
            }
            list += found.sorted { ($0.mark ?? 0,$0.notes[0].date ?? .distantPast,$0.id) < ($1.mark ?? 0,$1.notes[0].date ?? .distantPast,$1.id) }
        }
        return list
    }

    // GitLab과 GitHub
    private struct Request { let number: Int, open: Bool, commits: [(sha:String,title:String)] }
    /// 스토리의 브랜치와 커밋으로 MR·PR을 찾는다. 열려 있는 것이 없으면 amend하기 전의 커밋으로도 찾는다.
    private func requests(_ source:ReviewSource,_ token:String) async throws -> (found:[Request],limits:[String]) {
        let root = root(source.project), lab = kind == .gitlab, unit = lab ? "MR" : "PR", list = root + (lab ? "/merge_requests" : "/pulls")
        var found = [Request](), seen = Set<String>(), limits = [String]()
        func add(_ all:[JSON]) async throws {
            for row in all {
                guard let number = row[lab ? "iid" : "number"] as? Int, !found.contains(where:{ $0.number == number }) else { continue }
                let open = ["opened","open","locked"].contains(text(row["state"])), target = lab ? text(row["target_branch"]) : text((row["base"] as? JSON)?["ref"])
                guard open || target == source.target else { continue }
                guard found.count < Self.details else { limits = ["관련된 \(unit)이 많아 \(Self.details)개만 표시합니다."]; return }
                let commits = rows(try await optional("\(list)/\(number)/commits",query:[URLQueryItem(name:"per_page",value:"100")],token:token)).map { row -> (sha:String,title:String) in
                    let title = lab ? text(row["title"]) : text((row["commit"] as? JSON)?["message"])
                    return (text(row[lab ? "id" : "sha"]),String(title.prefix { $0 != "\n" }.prefix(ReviewText.line)))
                }
                seen.formUnion(commits.map(\.sha)); found.append(Request(number:number,open:open,commits:commits))
            }
        }
        func search(_ shas:[String]) async throws {
            for sha in shas where !seen.contains(sha) {
                try await add(rows(try await read("\(root)/\(lab ? "repository/" : "")commits/\(sha)/\(lab ? "merge_requests" : "pulls")",query:[URLQueryItem(name:"per_page",value:"20")],token:token)))
            }
        }
        for branch in source.branches {
            let query = lab ? [URLQueryItem(name:"source_branch",value:branch),URLQueryItem(name:"state",value:"opened")]
                : [URLQueryItem(name:"head",value:"\(source.project.split(separator:"/").first ?? ""):\(branch)"),URLQueryItem(name:"state",value:"open")]
            try await add(rows(try await read(list,query:query + [URLQueryItem(name:"per_page",value:"20")],token:token)))
        }
        // ponytail: 최근 커밋 20개로만 찾는다. 커밋이 더 많은 스토리에서 빠지는 MR·PR이 있으면 늘린다.
        try await search(source.commits.suffix(20).map(\.commit.sha))
        if source.commits.dropLast(20).contains(where:{ !$0.merged && !seen.contains($0.commit.sha) }) { limits.append("커밋이 많아 최근 20개로만 \(unit)을 찾았습니다.") }
        if !found.contains(where:\.open) && source.commits.contains(where:{ !$0.merged }) { try await search(source.earlier) }
        return (found,limits)
    }
    private func pages(_ path:String,_ token:String) async throws -> (rows:[JSON],more:Bool) {
        var all = [JSON]()
        for page in 1...5 {
            let list = rows(try await read(path,query:[URLQueryItem(name:"per_page",value:"100"),URLQueryItem(name:"page",value:String(page))],token:token))
            all += list; if list.count < 100 { return (all,false) }
        }
        return (all,true)
    }
    private func gitlab(_ number:Int,_ source:ReviewSource,_ me:Int?,_ files:inout [String:[Substring]],_ token:String) async throws -> ReviewItem {
        let path = root(source.project) + "/merge_requests/\(number)"
        guard let row = try await read(path,token:token) as? JSON else { throw PaneError("GitLab의 응답을 읽지 못했습니다. 연동의 종류와 주소를 확인해 주세요.") }
        let status = text(row["state"]), state: ReviewItem.State = status == "merged" ? .merged : status == "closed" ? .closed : .open, open = state == .open
        var item = ReviewItem(id:"!\(number)",title:text(row["title"]),state:state)
        item.number = number; item.head = text(row["sha"]); item.when = ReviewText.date(row["merged_at"]); item.web = web(text(row["web_url"]))
        item.badge = state == .merged ? "merge됨" : state == .closed ? "닫힘" : row["draft"] as? Bool == true ? "초안" : "열림"
        let states = ["requested_changes":"변경 요청","reviewed":"리뷰함","review_started":"리뷰 중"]
        var reviewers = rows(try await optional(path + "/reviewers",token:token)).map { entry in person(entry["user"]) + (states[text(entry["state"])].map { "(\($0))" } ?? "") }
        if reviewers.isEmpty { reviewers = rows(row["reviewers"]).map(person) }
        item.meta = ["\(text(row["target_branch"]))에 merge 요청",reviewers.isEmpty ? "리뷰어 없음" : "리뷰어 " + reviewers.joined(separator:", ")]

        var approval = ReviewRow(name:"승인",state:"확인할 수 없음")
        if let value = try await optional(path + "/approvals",token:token) as? JSON {
            let people = rows(value["approved_by"]).compactMap { $0["user"] as? JSON }.map { me != nil && $0["id"] as? Int == me ? "나" : person($0) }
            // 필요한 승인 수는 Enterprise Edition만 알려 준다.
            let need = value["approvals_required"] as? Int ?? 0, left = value["approvals_left"] as? Int
            item.short = left; approval.met = (left ?? 0) == 0
            approval.state = need > 0 ? "\(need-(left ?? 0))/\(need)명" : people.isEmpty ? "아직 없음" : "\(people.count)명 승인"
            approval.tone = !approval.met ? amber : need > 0 || !people.isEmpty ? green : .gray
            var detail = people.isEmpty ? [] : [people.joined(separator:", ") + " 승인"]
            if let left, left > 0 { if open { detail.append("\(left)명이 더 승인해야 합니다.") } } else if need > 0 { detail.append("필요한 승인을 모두 받았습니다.") }
            approval.detail = detail.joined(separator:" · ")
            if open { item.approved = value["user_has_approved"] as? Bool == true ? true : value["user_can_approve"] as? Bool == true ? false : nil }
        }
        let run = row["head_pipeline"] as? JSON, result = ReviewText.pipeline(text(run?["status"])), ended = ReviewText.date(run?["finished_at"])
        item.rows = [approval,ReviewRow(name:"파이프라인",state:result.name,tone:result.tone,detail:run == nil ? "실행한 파이프라인이 없거나 볼 권한이 없습니다." : ended.map { ReviewText.when($0) + "에 끝남" } ?? "")]
        if open {
            let value = text(row["detailed_merge_status"]), ready = value == "mergeable", waiting = ["checking","unchecked","preparing","approvals_syncing"].contains(value), fine = ready || waiting || value.isEmpty
            item.rows.append(ReviewRow(name:"merge 가능 여부",state:ready ? "가능" : waiting ? "확인 중" : value.isEmpty ? "확인할 수 없음" : "아직 불가",tone:ready ? green : waiting ? purple : value.isEmpty ? .gray : amber,
                detail:ready || waiting ? "" : ReviewText.mergeable(value),met:fine))
        }
        let (discussions,more) = try await pages(path + "/discussions",token)
        var threads = [ReviewThread]()
        for discussion in discussions {
            let notes = rows(discussion["notes"]).filter { $0["system"] as? Bool != true }
            guard let first = notes.first else { continue }
            var thread = ReviewThread(id:text(discussion["id"]),place:"MR 전체",notes:notes.map { note in
                let author = note["author"] as? JSON, mine = me != nil && author?["id"] as? Int == me
                return ReviewNote(id:"\(note["id"] ?? "")",who:mine ? "나" : person(author),date:ReviewText.date(note["created_at"]),text:ReviewText.clip(text(note["body"])),mine:mine)
            })
            let resolvable = notes.filter { $0["resolvable"] as? Bool == true }
            thread.resolved = resolvable.isEmpty ? nil : resolvable.allSatisfy { $0["resolved"] as? Bool == true }
            if let position = first["position"] as? JSON {
                // 삭제된 줄에는 새 파일의 줄 번호가 없다.
                let line = position["new_line"] as? Int ?? position["old_line"] as? Int, removed = position["new_line"] as? Int == nil && line != nil
                let file = text(position[removed ? "old_path" : "new_path"]), sha = text(position[removed ? "base_sha" : "head_sha"])
                thread.place = file + (line.map { " · \($0)번째 줄" + (removed ? "(삭제됨)" : "") } ?? ""); thread.mark = line
                if let line, sha.range(of:"^[0-9a-f]{40,64}$",options:.regularExpression) != nil {
                    // 응답에는 코드가 없으므로 이 Mac의 저장소에서 읽는다. 이 Mac에 없는 커밋이면 코드를 표시하지 않는다.
                    let key = sha + ":" + file
                    if files[key] == nil, files.count < 60 { files[key] = (try? Worktree.git(source.root,["cat-file","blob",key]))?.split(separator:"\n",omittingEmptySubsequences:false) ?? [] }
                    thread.lines = ReviewText.snippet(files[key] ?? [],line)
                }
            }
            threads.append(thread)
        }
        item.attach(threads,more:more)
        return item
    }

    private static let pull = """
    query($owner:String!,$name:String!,$number:Int!,$after:String){viewer{login} repository(owner:$owner,name:$name){pullRequest(number:$number){
    title state isDraft url mergedAt headRefOid baseRefName reviewDecision mergeable mergeStateStatus viewerDidAuthor statusCheckRollup{state}
    reviewRequests(first:20){nodes{requestedReviewer{... on User{login} ... on Team{name}}}}
    latestOpinionatedReviews(first:50){nodes{fullDatabaseId state author{login}}}
    comments(last:50){totalCount nodes{id body createdAt viewerDidAuthor author{login}}}
    reviews(last:50){totalCount nodes{id body submittedAt viewerDidAuthor author{login}}}
    reviewThreads(first:100,after:$after){pageInfo{hasNextPage endCursor} nodes{id isResolved path line originalLine diffSide viewerCanReply viewerCanResolve viewerCanUnresolve
    comments(first:50){totalCount nodes{fullDatabaseId body createdAt viewerDidAuthor diffHunk author{login}}}}}}}}
    """
    private func github(_ number:Int,_ source:ReviewSource,_ token:String) async throws -> ReviewItem {
        let names = source.project.split(separator:"/").map(String.init)
        var found: JSON?, all = [JSON](), me = "", after: String?, more = true
        for _ in 0..<5 where more {
            var variables: JSON = ["owner":names.first ?? "","name":names.last ?? "","number":number]; variables["after"] = after
            let reply = try await read("/graphql",body:JSONSerialization.data(withJSONObject:["query":Self.pull,"variables":variables]),token:token) as? JSON, data = reply?["data"] as? JSON
            guard let row = (data?["repository"] as? JSON)?["pullRequest"] as? JSON else { throw PaneError(Self.reason(reply)) }
            let threads = row["reviewThreads"] as? JSON, page = threads?["pageInfo"] as? JSON
            found = found ?? row; me = text((data?["viewer"] as? JSON)?["login"]); all += rows(threads?["nodes"]); after = page?["endCursor"] as? String; more = page?["hasNextPage"] as? Bool == true
        }
        let row = found ?? [:], status = text(row["state"]), state: ReviewItem.State = status == "MERGED" ? .merged : status == "CLOSED" ? .closed : .open, open = state == .open
        func nodes(_ value:Any?) -> [JSON] {
            let list = rows((value as? JSON)?["nodes"]); if let total = (value as? JSON)?["totalCount"] as? Int, total > list.count { more = true }
            return list
        }
        func login(_ value:JSON) -> String { text((value["author"] as? JSON)?["login"]) }
        var item = ReviewItem(id:"#\(number)",title:text(row["title"]),state:state)
        item.number = number; item.head = text(row["headRefOid"]); item.when = ReviewText.date(row["mergedAt"]); item.web = web(text(row["url"]))
        item.badge = state == .merged ? "merge됨" : state == .closed ? "닫힘" : row["isDraft"] as? Bool == true ? "초안" : "열림"
        let reviews = nodes(row["latestOpinionatedReviews"]), waiting = nodes(row["reviewRequests"]).compactMap { $0["requestedReviewer"] as? JSON }.map(person)
        func people(_ state:String) -> [String] { reviews.filter { text($0["state"]) == state }.map { login($0) == me ? "나" : login($0) } }
        let approved = people("APPROVED"), blocked = people("CHANGES_REQUESTED"), reviewers = approved + blocked.map { $0 + "(변경 요청)" } + waiting
        item.meta = ["\(text(row["baseRefName"]))에 merge 요청",reviewers.isEmpty ? "리뷰어 없음" : "리뷰어 " + reviewers.joined(separator:", ")]
        let detail = approved.isEmpty ? "" : approved.joined(separator:", ") + " 승인"
        switch text(row["reviewDecision"]) {
        case "APPROVED": item.rows = [ReviewRow(name:"승인",state:"승인됨",tone:green,detail:detail)]; item.short = 0
        case "CHANGES_REQUESTED": item.rows = [ReviewRow(name:"승인",state:"변경 요청",tone:amber,detail:blocked.joined(separator:", "),met:false)]; item.short = 1
        case "REVIEW_REQUIRED": item.rows = [ReviewRow(name:"승인",state:"승인 필요",tone:amber,detail:detail,met:false)]; item.short = 1
        default: item.rows = [ReviewRow(name:"승인",state:approved.isEmpty ? "아직 없음" : "\(approved.count)명 승인",tone:approved.isEmpty ? .gray : green,detail:detail)]
        }
        let checks = row["statusCheckRollup"] as? JSON, result = ReviewText.pipeline(text(checks?["state"]))
        item.rows.append(ReviewRow(name:"파이프라인",state:result.name,tone:result.tone,detail:checks == nil ? "실행한 검사가 없거나 볼 권한이 없습니다." : ""))
        if open {
            let merge = text(row["mergeStateStatus"]), ready = ["CLEAN","HAS_HOOKS","UNSTABLE"].contains(merge), unknown = merge == "UNKNOWN" || merge.isEmpty
            let reasons = ["DIRTY":"충돌이 있습니다.","BEHIND":"대상 브랜치의 새 커밋을 반영해야 합니다.","BLOCKED":"승인이나 검사 조건을 충족해야 합니다.","DRAFT":"초안 상태입니다."]
            item.rows.append(ReviewRow(name:"merge 가능 여부",state:ready ? "가능" : unknown ? "확인 중" : "아직 불가",tone:ready ? green : unknown ? purple : amber,detail:ready || unknown ? "" : reasons[merge] ?? "웹에서 이유를 확인해 주세요.",met:ready || unknown))
            // 자신이 만든 PR은 승인할 수 없다.
            if row["viewerDidAuthor"] as? Bool != true { item.approved = approved.contains("나") }
            item.review = reviews.first { text($0["state"]) == "APPROVED" && login($0) == me }.map { "\($0["fullDatabaseId"] ?? "")" } ?? ""
            if item.approved == true && item.review.isEmpty { item.approved = nil }
        }
        func note(_ value:JSON,_ date:String) -> ReviewNote {
            let mine = value["viewerDidAuthor"] as? Bool == true
            return ReviewNote(id:"\(value["fullDatabaseId"] ?? value["id"] ?? "")",who:mine ? "나" : person(value["author"]),date:ReviewText.date(value[date]),text:ReviewText.clip(text(value["body"])),mine:mine)
        }
        var threads = all.compactMap { value -> ReviewThread? in
            let comments = nodes(value["comments"]), done = value["isResolved"] as? Bool == true, line = value["line"] as? Int ?? value["originalLine"] as? Int
            guard let first = comments.first else { return nil }
            var thread = ReviewThread(id:text(value["id"]),place:text(value["path"]) + (line.map { " · \($0)번째 줄" } ?? ""),notes:comments.map { note($0,"createdAt") },resolved:done)
            thread.lines = ReviewText.hunk(text(first["diffHunk"]),left:text(value["diffSide"]) == "LEFT"); thread.mark = thread.lines.last?.number
            thread.canReply = value["viewerCanReply"] as? Bool == true; thread.canResolve = value[done ? "viewerCanUnresolve" : "viewerCanResolve"] as? Bool == true
            return thread
        }
        // PR 전체에 남긴 글에는 스레드가 없어서 답글과 해결 처리를 할 수 없다.
        let general = nodes(row["comments"]).map { note($0,"createdAt") } + nodes(row["reviews"]).filter { !text($0["body"]).isEmpty }.map { note($0,"submittedAt") }
        threads += general.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }.map { note in var thread = ReviewThread(id:note.id,place:"PR 전체",notes:[note]); thread.canReply = false; return thread }
        item.attach(threads,more:more)
        return item
    }
    /// GraphQL은 실패해도 HTTP 200을 반환한다. 서버의 문장은 그대로 보여 주지 않고 원인만 분류한다.
    private static func reason(_ reply:JSON?) -> String {
        let types = rows(reply?["errors"]).map { text($0["type"]) + " " + text($0["message"]) }.joined(separator:" ")
        if ["FORBIDDEN","INSUFFICIENT_SCOPES","not accessible"].contains(where:types.contains) { return "GitHub 토큰의 권한이 부족합니다. Pull requests와 Contents 권한을 확인해 주세요." }
        if types.contains("RATE_LIMITED") { return "GitHub에 보낸 요청이 많아 제한되었습니다. 잠시 후 다시 확인해 주세요." }
        return "GitHub에서 PR을 찾거나 처리하지 못했습니다. 프로젝트 이름과 권한을 확인해 주세요."
    }

    // MARK: 전송

    /// 쓰기 요청을 한 번만 보낸다. 서버가 처리했는지 알 수 없는 실패는 `unknown`으로 구분한다.
    @discardableResult private func write(_ method:String,_ path:String,_ body:JSON,_ token:String,_ timeout:Double) async throws -> JSON? {
        let unknown = "\(kind.rawValue)의 응답을 받지 못해 등록되었는지 알 수 없습니다. 다시 조회해서 확인한 뒤 보내 주세요."
        let status: Int, data: Data
        do { (status,data) = try await call(method,path,body:JSONSerialization.data(withJSONObject:body),token:token,timeout:timeout) }
        catch let error as ServiceError { throw error.status < 0 ? ReviewFailure(.refused,error.message) : ReviewFailure(.unknown,unknown) }
        switch status {
        case 200...299:
            // 로그인 화면처럼 JSON이 아닌 응답이면 처리됐다고 볼 수 없다.
            guard let value = Self.json(data) else { throw ReviewFailure(.unknown,unknown) }
            return value as? JSON
        case 300...399: throw ReviewFailure(.refused,"\(kind.rawValue) 서버가 다른 주소로 연결을 요청해 보내지 않았습니다. 연동의 주소를 확인해 주세요.")
        case 401,403:
            let advice = switch kind {
            case .gitlab: "토큰에 api 범위가 있는지, 이 프로젝트에서 답글과 승인을 할 수 있는 계정인지 확인해 주세요. 승인할 때 비밀번호를 요구하는 프로젝트이면 웹에서 승인해 주세요."
            case .github: "토큰에 Pull requests 쓰기 권한이 있는지 확인해 주세요."
            case .gerrit: "HTTP 비밀번호와, Gerrit에서 이 계정에 허용한 권한을 확인해 주세요."
            }
            throw ReviewFailure(.refused,"보낼 권한이 없습니다. " + advice)
        case 404: throw ReviewFailure(.refused,"대상을 찾지 못했습니다. 삭제됐거나 접근할 권한이 없습니다.")
        case 409: throw ReviewFailure(.stale,"서버의 상태가 바뀌어 처리하지 못했습니다. 다시 조회한 내용을 확인한 뒤 보내 주세요.")
        case 429: throw ReviewFailure(.refused,"요청이 많아 서버가 거절했습니다. 잠시 후 다시 보내 주세요.")
        case 500...: throw ReviewFailure(.unknown,"\(kind.rawValue) 서버에 오류가 발생해 등록되었는지 알 수 없습니다. 다시 조회해서 확인한 뒤 보내 주세요. (HTTP \(status))")
        default: throw ReviewFailure(.refused,"서버가 요청을 거절했습니다. (HTTP \(status))")
        }
    }
    /// 화면에 표시한 커밋이 지금도 서버의 현재 커밋인지 확인한다.
    private func confirm(_ item:ReviewItem,_ path:String,_ token:String) async throws {
        let row: JSON?
        do { row = try await read(path,query:kind == .gerrit ? [URLQueryItem(name:"o",value:"CURRENT_REVISION")] : [],token:token) as? JSON }
        catch { throw ReviewFailure(.refused,"서버의 현재 상태를 확인하지 못해 보내지 않았습니다. " + error.localizedDescription) }
        let head = kind == .gerrit ? text(row?["current_revision"]) : text((row?["head"] as? JSON)?["sha"])
        guard !item.head.isEmpty, head == item.head, ["NEW","open"].contains(text(row?["status"] ?? row?["state"])) else {
            throw ReviewFailure(.stale,"화면을 확인한 뒤에 \(kind == .gerrit ? "새 패치 세트가" : "새 커밋이") 올라왔거나 상태가 바뀌어 보내지 않았습니다. 바뀐 내용을 확인한 뒤 다시 보내 주세요.")
        }
    }
    func send(_ action:ReviewAction,to item:ReviewItem,project:String,token:String,timeout:Double = 12) async throws {
        let path = kind == .gerrit ? "/changes/\(Self.encoded(project))~\(item.number)" : root(project) + (kind == .gitlab ? "/merge_requests/\(item.number)" : "/pulls/\(item.number)")
        func settle(_ thread:ReviewThread,_ done:Bool) async throws {
            if kind == .gitlab { try await write("PUT",path + "/discussions/" + Self.encoded(thread.id),["resolved":done],token,timeout); return }
            let name = done ? "resolveReviewThread" : "unresolveReviewThread"
            let reply = try await write("POST","/graphql",["query":"mutation($id:ID!){\(name)(input:{threadId:$id}){thread{isResolved}}}","variables":["id":thread.id]],token,timeout)
            guard rows(reply?["errors"]).isEmpty else { throw ReviewFailure(.refused,Self.reason(reply)) }
        }
        switch action {
        case .reply(let thread,let message,let done):
            guard kind != .gerrit else {
                let anchor = thread.anchor
                var comment: JSON = ["in_reply_to":thread.notes.last?.id ?? thread.id,"message":message]
                comment["line"] = anchor.line; comment["side"] = anchor.side; comment["parent"] = anchor.parent; comment["range"] = anchor.range; comment["unresolved"] = done.map { !$0 }
                // 코멘트가 달린 패치 세트에 등록해야 파일과 줄이 맞는다. drafts를 정하지 않으면 Gerrit 2.15 이하는 사용자가 웹에서 쓰던 초안을 지운다.
                try await write("POST",path + "/revisions/\(anchor.patch.map(String.init) ?? item.head)/review",["drafts":"KEEP","comments":[anchor.path:[comment]]],token,timeout); return
            }
            if kind == .gitlab { try await write("POST",path + "/discussions/" + Self.encoded(thread.id) + "/notes",["body":message],token,timeout) }
            else { try await write("POST",path + "/comments/" + Self.encoded(thread.notes[0].id) + "/replies",["body":message],token,timeout) }
            guard let done else { return }
            do { try await settle(thread,done) }
            catch { throw ReviewFailure(.partial,"답글은 보냈지만 \(done ? "해결 처리하지" : "미해결로 변경하지") 못했습니다. 답글을 다시 보내지 말고 ‘\(done ? "해결 처리" : "미해결로 변경")’만 다시 눌러 주세요. \(error.localizedDescription)") }
        case .resolve(let thread,let done):
            if kind == .gerrit { try await send(.reply(thread,"Done",resolve:done),to:item,project:project,token:token,timeout:timeout) } else { try await settle(thread,done) }
        case .score(let values):
            guard kind == .gerrit, !values.isEmpty, values.allSatisfy({ name,value in item.rows.contains { $0.name == name && $0.allowed?.contains(value) == true } }) else { throw ReviewFailure(.refused,"이 계정에 허용되지 않은 점수입니다.") }
            try await confirm(item,path,token)
            try await write("POST",path + "/revisions/\(item.head)/review",["drafts":"KEEP","labels":values],token,timeout)
        case .approve(let yes):
            if kind == .gitlab {
                do { try await write("POST",path + (yes ? "/approve" : "/unapprove"),yes ? ["sha":item.head] : [:],token,timeout) }
                catch let error as ReviewFailure where error.kind == .stale { throw ReviewFailure(.stale,"화면을 확인한 뒤에 새 커밋이 올라왔거나 내용이 바뀌어 보내지 않았습니다. 바뀐 내용을 확인한 뒤 다시 보내 주세요.") }
            } else if yes {
                try await confirm(item,path,token)
                try await write("POST",path + "/reviews",["commit_id":item.head,"event":"APPROVE"],token,timeout)
            } else { try await write("PUT",path + "/reviews/" + Self.encoded(item.review) + "/dismissals",["message":"승인 취소","event":"DISMISS"],token,timeout) }
        }
    }
}

// MARK: 화면의 상태

/// 작성 중인 답글. `resolve`는 답글과 함께 바꾸려는 해결 여부이다.
struct ReviewDraft: Equatable {
    var text = "", resolve: Bool? = nil
    /// 실제로 보낼 값. 작성하는 동안 서버의 상태가 이미 그렇게 바뀌었으면 답글만 보낸다.
    func target(_ thread:ReviewThread) -> Bool? { thread.canResolve && thread.resolved != nil && thread.resolved != resolve ? resolve : nil }
}

/// 스토리별 리뷰 자료와 작성 중인 내용. 저장하지 않으며, 모든 값이 스토리의 `workID`로 구분된다.
@MainActor @Observable final class ReviewStore {
    private(set) var boards = [UUID:ReviewBoard]()
    /// 진행 중인 확인. 다시 확인하거나 내용을 보내면 값이 바뀌어서 늦게 도착한 결과를 버린다.
    private(set) var runs = [UUID:UUID]()
    private(set) var sending: String?
    private(set) var notices = [String:ReviewFailure]()
    var drafts = [String:ReviewDraft]()
    var picks = [String:[String:Int]]()
    /// 고른 변경과 해결된 코멘트를 펼친 스토리. 탭이나 스토리를 바꾸면 뷰가 새로 만들어지므로 여기에 둔다.
    var chosen = [UUID:String]()
    var expanded = Set<UUID>()
    /// 전송하느라 멈추거나 미룬 확인이 있는지
    private var postponed = false
    /// 전송 뒤의 조회를 실행하고 있는 작업인지
    @TaskLocal private static var settling = false
    private let secret: Repository.Secret, timeout: Double
    init(timeout:Double = 12,secret:@escaping Repository.Secret = { try await RepositorySecrets.read($0) }) { self.timeout = timeout; self.secret = secret }

    static func key(_ id:UUID,_ item:ReviewItem,_ part:String) -> String { "\(id)/\(item.id)/\(part)" }
    /// 새 패치 세트가 올라오면 그 전에 고른 점수는 쓰지 않는다.
    static func pick(_ id:UUID,_ item:ReviewItem) -> String { key(id,item,"score/" + item.head) }
    func dismiss(_ key:String) { drafts[key] = nil; if notices[key]?.kind != .unknown { notices[key] = nil } }
    /// 내용이 바뀌었을 수 있으면 자동으로 다시 확인한다.
    func due(_ story:Feature,_ basis:ReviewBoard.Basis) -> Bool {
        guard let id = story.workID, runs[id] == nil, sending?.hasPrefix("\(id)/") != true else { return false }
        guard let board = boards[id], board.basis == basis else { return true }
        return story.completedAt == nil && Date().timeIntervalSince(board.tried) > 60
    }
    func check(_ story:Feature,config:ProjectConfig,integrations:[Integration]) async {
        guard let id = story.workID else { return }
        // 다른 확인이 전송 뒤의 조회를 대신하면 이전 내용이 보이는 채로 전송 잠금이 풀린다.
        guard Self.settling || sending?.hasPrefix("\(id)/") != true else { postponed = true; return }
        let ticket = UUID(); runs[id] = ticket
        let next = await Self.load(story,config:config,integrations:integrations,secret:secret)
        guard runs[id] == ticket else { return }
        runs[id] = nil
        if next.error != nil, var last = boards[id], last.date != nil, last.basis.sameServer(next.basis) { last.error = next.error; last.tried = next.tried; last.basis = next.basis; boards[id] = last; return }
        // 예전에 같은 글을 남겼을 수 있으므로, 등록 여부는 새로 생긴 코멘트로만 확인한다.
        let seen = boards[id].flatMap { $0.date != nil && $0.source?.sameServer(next.source) == true ? Set($0.items.flatMap(\.threads).flatMap(\.notes).map(\.id)) : nil }
        boards[id] = next
        guard next.error == nil else { return }
        // 다시 조회할 때마다 새로 고르면 보고 있던 자리에 다른 변경이 나타나므로, 처음이거나 목록에서 없어졌을 때만 고른다.
        let items = next.items
        if !items.contains(where:{ $0.id == chosen[id] }) { chosen[id] = (items.first { $0.state == .open && $0.unresolved > 0 } ?? items.first { $0.state == .open } ?? items.first { $0.state == .local } ?? items.first)?.id }
        for (key,notice) in notices where key.hasPrefix("\(id)/") {
            // 새 커밋이 올라왔다는 안내처럼 다시 조회해야 의미가 없어지는 안내는, 전송 직후의 조회가 아니라 그다음 조회에서 지운다.
            guard notice.kind == .unknown || sending == nil && notice.kind != .refused else { continue }
            notices[key] = nil
            guard notice.kind == .unknown else { continue }
            // 확인하지 못했던 답글이 등록되어 있으면 작성란을 비워 두 번 보내지 않게 한다.
            guard let seen, let sent = drafts[key].map({ ReviewText.clip($0.text.trimmingCharacters(in:.whitespacesAndNewlines)) }) else { continue }
            if items.contains(where:{ item in item.threads.contains { Self.key(id,item,$0.id) == key && $0.notes.contains { $0.mine && !seen.contains($0.id) && $0.text == sent } } }) { drafts[key] = nil }
        }
        // 답글을 쓰는 동안 해결된 스레드는 접힌 묶음으로 옮겨지므로, 묶음을 펼쳐 작성란이 계속 보이게 한다.
        if items.contains(where:{ item in item.state == .open && item.threads.contains { $0.resolved == true && drafts[Self.key(id,item,$0.id)] != nil } }) { expanded.insert(id) }
    }
    nonisolated static func load(_ story:Feature,config:ProjectConfig,integrations:[Integration],secret:Repository.Secret) async -> ReviewBoard {
        var board = ReviewBoard(.init(story,config,integrations))
        do {
            if let source = try Repository.reviewSource(story,config:config,integrations:integrations) {
                board.source = source; board.items = source.commits.map { ReviewItem($0) }
                if let integration = source.integration, !integration.ssh {
                    guard let token = try await secret(integration) else { throw PaneError("‘\(integration.name)’ 연동의 \(integration.kind.secret) 값을 다시 입력해 주세요.") }
                    (board.items,board.limits) = try await integration.reviews(source,token:token)
                }
                if source.cut { board.limits.append("커밋이 많아 최근 \(source.commits.count)개만 표시합니다.") }
            }
            board.date = Date()
        } catch { board.error = error.localizedDescription }
        board.tried = Date()
        return board
    }
    /// 사용자가 누른 버튼 하나를 보낸다. 다시 시도하지 않으며, 성공하면 다시 조회할 때까지 다른 전송을 막는다.
    /// `shown`은 버튼을 누른 화면의 자료이다. 그 뒤에 연동이 바뀌었으면 같은 번호의 다른 변경에 보내지 않도록 멈춘다.
    func send(_ action:ReviewAction,key:String,item:ReviewItem,from shown:ReviewSource?,story id:UUID,recheck:() async -> Void) async {
        guard sending == nil, notices[key]?.kind != .unknown, let board = boards[id] else { return }
        guard let shown, shown.sameServer(board.source) else { notices["\(id)/"] = ReviewFailure(.stale,"화면을 확인한 뒤에 저장소 연동이 바뀌어 보내지 않았습니다. 바뀐 내용을 확인한 뒤 다시 보내 주세요."); return }
        guard board.error == nil, let source = board.source, let integration = source.integration, !integration.ssh else { return }
        sending = key; notices[key] = nil; notices["\(id)/"] = nil
        defer { sending = nil }
        // 진행 중이던 확인에는 지금 보낸 내용이 없을 수 있다.
        postponed = runs.removeValue(forKey:id) != nil
        do {
            guard let token = try await secret(integration) else { throw ReviewFailure(.refused,"‘\(integration.name)’ 연동의 \(integration.kind.secret) 값을 다시 입력해 주세요.") }
            try await integration.send(action,to:item,project:source.project,token:token,timeout:timeout)
            drafts[key] = nil; if case .score = action { picks[Self.pick(id,item)] = nil }
            await Self.$settling.withValue(true) { await recheck() }
        } catch {
            let failure = error as? ReviewFailure ?? ReviewFailure(.refused,error.localizedDescription)
            notices[key] = failure
            if failure.kind == .partial { drafts[key] = nil }
            if postponed && failure.kind != .unknown || [.partial,.stale].contains(failure.kind) { await Self.$settling.withValue(true) { await recheck() } }
        }
    }
}

// MARK: 화면

private let quiet = ink.opacity(0.62)
private struct Sending: View { var body: some View { ProgressView { Text("보내는 중").font(.system(size:12)) }.progressViewStyle(OrchSpinner()).fixedSize() } }

struct ReviewPanel: View {
    let story: Feature, id: UUID, store: ReviewStore
    /// 순서대로: 저장소 연동 설정 열기, 다시 확인
    let configure: () -> Void, check: () async -> Void
    var folder: String?   // 설계 문서를 저장한 Obsidian 폴더
    private var board: ReviewBoard? { store.boards[id] }
    private var running: Bool { store.runs[id] != nil }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            if let board {
                if let error = board.error { failed(error,board) }
                if store.notices["\(id)/"] != nil { ReviewNotice(key:"\(id)/",store:store,running:running,check:check) }
                if board.source == nil { if board.error == nil { Text("이 \(story.unit)의 작업 폴더와 브랜치가 없어 커밋과 리뷰를 확인할 수 없습니다.") } }
                else if let kind = board.kind { if board.date == nil { commits(board) } else { linked(board,kind) } }
                else { unlinked(board) }
            } else { ProgressView { Text("리뷰를 확인하고 있습니다.") }.progressViewStyle(OrchSpinner()) }
        }
    }
    @ViewBuilder private func linked(_ board:ReviewBoard,_ kind:Integration.Kind) -> some View {
        if story.completedAt != nil { finished } else { tiles(board,kind) }
        ForEach(board.limits,id:\.self) { Text($0).foregroundStyle(amber) }
        if board.items.isEmpty { if board.error == nil { Text("\(story.unit)에서 만든 커밋이 없습니다. 작업 폴더에서 커밋하고 푸시하면 여기에 리뷰가 표시됩니다.").foregroundStyle(quiet) } }
        else {
            let item = board.items.first { $0.id == store.chosen[id] } ?? board.items[0]
            HStack(alignment:.top,spacing:20) {
                VStack(alignment:.leading,spacing:16) {
                    group("진행 중",.open,board,item.id); group("리뷰에 올리기 전",.local,board,item.id); group("\(board.source?.target ?? "")에 merge됨",.merged,board,item.id); group("닫힘",.closed,board,item.id)
                    HStack(spacing:8) {
                        if running { ProgressView().progressViewStyle(OrchSpinner()) }
                        if let date = board.date { Text(running ? "확인하고 있습니다." : "마지막 확인 " + ReviewText.when(date)).fixedSize(horizontal:false,vertical:true) }
                    }.font(.system(size:12)).foregroundStyle(quiet).padding(.horizontal,10)
                }.frame(width:212)
                ReviewDetail(item:item,source:board.source,kind:kind,id:id,store:store,locked:board.error != nil,check:check).id(item.id)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.leading,20).overlay(alignment:.leading) { Rectangle().fill(ink.opacity(0.1)).frame(width:1) }
            }
        }
    }
    private func tiles(_ board:ReviewBoard,_ kind:Integration.Kind) -> some View {
        let unit = kind == .gerrit ? "변경" : kind == .gitlab ? "MR" : "PR", open = board.items.filter { $0.state == .open }, short = open.compactMap(\.short), lack = short.reduce(0,+)
        return HStack(spacing:10) {
            tile("해결할 코멘트",board.unresolved ?? 0,board.unresolved == 0 ? green : amber)
            if open.isEmpty || !short.isEmpty { tile(kind == .gerrit ? "점수가 부족한 변경" : "부족한 승인",lack,lack == 0 ? green : amber) }
            tile("진행 중인 \(unit)",open.count,purple); tile("merge된 \(unit)",board.items.count { $0.state == .merged },green)
        }
    }
    // 요구사항 화면의 요약 타일과 같은 모양이다.
    private func tile(_ name:String,_ count:Int,_ color:Color) -> some View {
        HStack(spacing:6) { Text(name).lineLimit(1).minimumScaleFactor(0.85); Spacer(minLength:0); Text("\(count)").font(.title2.bold()).foregroundStyle(color) }
            .padding(13).background(color.opacity(0.055),in:RoundedRectangle(cornerRadius:9)).accessibilityElement(children:.combine)
    }
    private func banner<Actions:View>(_ icon:String,_ color:Color,_ title:String,_ detail:String,@ViewBuilder actions:() -> Actions) -> some View {
        HStack(alignment:.top,spacing:11) {
            Image(systemName:icon).font(.system(size:17)).foregroundStyle(color)
            VStack(alignment:.leading,spacing:5) {
                Text(verbatim:title).font(.system(size:14,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                if !detail.isEmpty { Text(verbatim:detail).foregroundStyle(quiet).lineSpacing(3).fixedSize(horizontal:false,vertical:true) }
            }
            Spacer(minLength:0)
            HStack(spacing:8,content:actions).fixedSize()
        }.padding(14).background(color.opacity(0.055),in:RoundedRectangle(cornerRadius:9))
    }
    private var finished: some View {
        let target = board?.source?.target ?? "", total = story.mergeCheck?.total ?? 0, saved = story.vaultSavedAt != nil && story.vaultSavedAt == story.completedAt
        let title = story.mergedTip == nil ? "사용자가 완료로 옮긴 \(story.unit)입니다." : (total > 0 ? "커밋 \(total)개가 모두 " : "커밋이 모두 ") + "\(target)에 merge됐습니다."
        let detail = [story.completedAt.map { ReviewText.when($0) + "에 완료로 옮겼습니다." },saved ? "설계 문서는 Obsidian에 저장했습니다." : nil].compactMap { $0 }.joined(separator:" ")
        return banner("checkmark.circle.fill",green,title,detail) { if saved, let folder { SavedDocuments(story:story,folder:folder) } }
    }
    private func failed(_ reason:String,_ board:ReviewBoard) -> some View {
        banner("exclamationmark.triangle.fill",.red,"리뷰를 확인하지 못했습니다. " + reason,
            board.date.map { "아래 내용은 \(ReviewText.when($0))에 확인한 것입니다. 다시 확인될 때까지 답글, 점수, 승인을 보낼 수 없습니다." } ?? "") {
            if running { ProgressView().progressViewStyle(OrchSpinner()) }
            Button("다시 확인") { Task { await check() } }.disabled(running)
            Button("연동 설정 열기",action:configure)
        }.buttonStyle(OrchButton(small:true))
    }
    private func unlinked(_ board:ReviewBoard) -> some View {
        let service = board.source?.integration, remote = board.source?.remote == true, name = service?.name ?? ""
        let title = service != nil ? "SSH 연결만으로는 리뷰를 볼 수 없습니다." : remote ? "저장소 연동을 설정하면 여기에서 리뷰를 볼 수 있습니다." : "원격 저장소가 없어 리뷰를 확인할 수 없습니다."
        let detail = service == nil && !remote ? "원격 저장소를 추가하고 푸시하면 리뷰를 확인할 수 있습니다. 지금은 이 Mac의 Git으로 merge 여부만 확인합니다."
            : service == nil ? "Gerrit, GitLab, GitHub의 리뷰어와 점수, 코멘트를 확인하고 답글을 보낼 수 있습니다. 지금은 이 Mac의 Git으로 merge 여부만 확인합니다."
            : service?.kind == .gerrit ? "Gerrit의 SSH 명령은 코멘트의 해결 여부와 답글 관계를 알려 주지 않습니다. 연동 설정에서 ‘\(name)’의 인증을 HTTP 비밀번호로 바꾸고, Gerrit 웹의 사용자 설정에서 만든 HTTP 비밀번호를 입력해 주세요. 지금은 merge 여부만 확인합니다."
            : "연동 설정에서 ‘\(name)’의 인증을 액세스 토큰으로 바꾸면 리뷰와 코멘트를 확인할 수 있습니다. 지금은 merge 여부만 확인합니다."
        return VStack(alignment:.leading,spacing:18) {
            HStack(spacing:16) {
                Image(systemName:service == nil ? "link" : "terminal").font(.system(size:17,weight:.semibold)).foregroundStyle(purple).frame(width:40,height:40).background(purple.opacity(0.1),in:Circle())
                VStack(alignment:.leading,spacing:5) {
                    Text(title).font(.system(size:15,weight:.bold))
                    Text(verbatim:detail).foregroundStyle(quiet).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
                if service != nil || remote { Button("저장소 연동 설정",action:configure).buttonStyle(OrchButton(.primary)).fixedSize() }
            }.padding(16).background(purple.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
            ForEach(board.limits,id:\.self) { Text($0).foregroundStyle(amber) }
            commits(board)
        }
    }
    private func commits(_ board:ReviewBoard) -> some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) { Text("\(story.unit)의 커밋"); Text("\(board.items.count)").foregroundStyle(quiet) }.font(.headline).padding(.bottom,6)
            if board.items.isEmpty { Text("\(story.unit)에서 만든 커밋이 없습니다.").foregroundStyle(quiet) }
            ForEach(board.items) { item in
                if item.id != board.items.first?.id { Divider() }
                HStack(spacing:12) {
                    Text(verbatim:item.id).foregroundStyle(quiet).monospacedDigit().frame(width:66,alignment:.leading)
                    Text(verbatim:item.title).font(.system(size:13,weight:.semibold)).lineLimit(1).help(item.title); Spacer()
                    item.state == .merged ? pill("\(board.source?.target ?? "")에 merge됨",green) : pill("merge 전",purple)
                }.padding(.vertical,11)
            }
        }
    }
    @ViewBuilder private func group(_ title:String,_ state:ReviewItem.State,_ board:ReviewBoard,_ selected:String) -> some View {
        let list = board.items.filter { $0.state == state }
        if !list.isEmpty {
            VStack(alignment:.leading,spacing:4) {
                HStack { Text(verbatim:title); Spacer(); Text("\(list.count)").monospacedDigit() }.font(.system(size:12,weight:.semibold)).foregroundStyle(quiet).padding(.horizontal,10).padding(.bottom,2)
                ForEach(list) { row($0,board.kind,$0.id == selected) }
            }
        }
    }
    private func row(_ item:ReviewItem,_ kind:Integration.Kind?,_ picked:Bool) -> some View {
        var parts = [item.drift,item.state == .open ? nil : item.note].compactMap { $0 }.filter { !$0.isEmpty }
        if item.state == .open {
            if item.unresolved > 0 { parts.append("코멘트 \(item.unresolved)건") }
            if let short = item.short, short > 0 { parts.append(kind == .gerrit ? "점수 부족" : kind == .gitlab ? "승인 \(short)명 부족" : "승인 부족") }
        }
        return Button { store.chosen[id] = item.id } label: {
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:5) { if item.state == .merged { Image(systemName:"checkmark.circle.fill").foregroundStyle(green) }; Text(verbatim:item.id).foregroundStyle(quiet).monospacedDigit() }.font(.system(size:12))
                Text(verbatim:item.title).font(.system(size:13,weight:.semibold)).foregroundStyle(picked ? purple : ink).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                if !parts.isEmpty { Text(verbatim:parts.joined(separator:" · ")).font(.system(size:12)).foregroundStyle(item.state == .open || item.drift != nil ? amber : quiet).multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true) }
            }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(picked ? purple.opacity(0.11) : .clear,in:RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(picked ? .isSelected : []).help(item.title)
    }
}

/// 고른 변경의 내용. 점수나 merge 조건, 코멘트, 커밋 순서로 보여 준다.
private struct ReviewDetail: View {
    let item: ReviewItem, source: ReviewSource?, kind: Integration.Kind, id: UUID, store: ReviewStore, locked: Bool, check: () async -> Void
    private var open: Bool { item.state == .open }
    private var blocked: Bool { locked || store.sending != nil }
    private func send(_ action:ReviewAction,_ key:String) { Task { await store.send(action,key:key,item:item,from:source,story:id,recheck:check) } }
    private func waiting(_ key:String) -> Bool { store.notices[key]?.kind == .unknown }
    var body: some View {
        VStack(alignment:.leading,spacing:20) {
            VStack(alignment:.leading,spacing:7) {
                HStack(alignment:.top,spacing:12) {
                    Text(verbatim:item.title).font(.title3.bold()).fixedSize(horizontal:false,vertical:true); Spacer(minLength:0)
                    if let web = item.web { Button("웹에서 열기 ↗") { NSWorkspace.shared.open(web) }.buttonStyle(OrchButton(small:true)).fixedSize() }
                }
                HStack(alignment:.firstTextBaseline,spacing:8) {
                    pill(item.badge.isEmpty ? item.state == .merged ? "merge됨" : "리뷰 전" : item.badge,item.state == .merged ? green : open ? purple : .gray).fixedSize()
                    Text(verbatim:(item.meta + [item.note,item.when.map { ReviewText.when($0) + "에 merge됨" } ?? ""]).filter { !$0.isEmpty }.joined(separator:" · ")).font(.system(size:13)).foregroundStyle(quiet).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                }
                if let drift = item.drift {
                    Label(drift + ". " + (drift.hasPrefix("서버") ? "이 Mac의 작업 폴더에는 아직 없는 내용입니다." : "이 Mac의 커밋이 서버의 내용과 다릅니다. 푸시하기 전에는 리뷰어에게 보이지 않습니다."),systemImage:"exclamationmark.circle")
                        .font(.system(size:13,weight:.semibold)).foregroundStyle(amber).fixedSize(horizontal:false,vertical:true).padding(.top,3)
                }
            }
            if item.number > 0 {
                if !item.rows.isEmpty { conditions }
                comments
                if !item.commits.isEmpty { commits }
            } else if item.state == .local { Text("커밋을 푸시하면 점수와 코멘트를 여기에서 확인할 수 있습니다.").foregroundStyle(quiet) }
        }
    }
    private var conditions: some View {
        let score = ReviewStore.key(id,item,"score"), approval = ReviewStore.key(id,item,"approval"), pick = ReviewStore.pick(id,item)
        let picks = store.picks[pick] ?? [:], changed = item.rows.filter { row in picks[row.name].map { $0 != row.mine } ?? false }
        return VStack(alignment:.leading,spacing:9) {
            HStack { Text(kind == .gerrit ? "점수" : item.state == .merged ? "merge 결과" : "merge 조건").font(.headline); Spacer(); if open && kind == .gerrit { Text("내 점수").font(.system(size:12)).foregroundStyle(quiet).padding(.trailing,14) } }
            VStack(spacing:0) {
                ForEach(item.rows) { row in
                    if row.id != item.rows.first?.id { Divider() }
                    HStack(spacing:12) {
                        info(row)
                        if let allowed = row.allowed {
                            if allowed.isEmpty { Text("점수 권한 없음").font(.system(size:12)).foregroundStyle(quiet).fixedSize() }
                            else {
                                OrchSegment(selection:Binding(get:{ picks[row.name] ?? row.mine },set:{ store.picks[pick,default:[:]][row.name] = $0; store.dismiss(score) }),options:allowed.map { ($0,signed($0)) })
                                    .frame(width:CGFloat(allowed.count)*42+6).disabled(blocked).accessibilityElement(children:.contain).accessibilityLabel(row.name)
                            }
                        }
                        if row.name == "승인", let approved = item.approved {
                            if store.sending == approval { Sending() }
                            else { Button(approved ? "승인 취소" : "승인") { send(.approve(!approved),approval) }.buttonStyle(OrchButton(approved ? .regular : .primary,small:true)).disabled(blocked || waiting(approval)).fixedSize() }
                        }
                    }.padding(.horizontal,14).frame(minHeight:46)
                }
                if open && !changed.isEmpty {
                    Divider()
                    HStack(spacing:12) {
                        Text(verbatim:"고른 점수 · " + changed.map { "\($0.name) \(signed(picks[$0.name]!))" }.joined(separator:", ")).font(.system(size:12,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                        Spacer(minLength:0)
                        if store.sending == score { Sending() }
                        Button("취소") { store.picks[pick] = nil; store.dismiss(score) }.buttonStyle(OrchButton(small:true)).disabled(store.sending == score)
                        Button("점수 보내기") { send(.score(Dictionary(uniqueKeysWithValues:changed.map { ($0.name,picks[$0.name]!) })),score) }.buttonStyle(OrchButton(.primary,small:true)).disabled(blocked || waiting(score)).fixedSize()
                    }.padding(.horizontal,14).padding(.vertical,10).background(mist.opacity(0.6))
                }
                ForEach([score,approval],id:\.self) { key in if store.notices[key] != nil { Divider(); ReviewNotice(key:key,store:store,running:store.runs[id] != nil,check:check).padding(14) } }
            }.clipShape(RoundedRectangle(cornerRadius:12)).panel()
        }
    }
    // 폭이 부족하면 설명을 다음 줄로 내린다.
    private func info(_ row:ReviewRow) -> some View {
        let head = HStack(spacing:8) { Text(verbatim:row.name).font(.system(size:13,weight:.semibold)).lineLimit(1).help(row.name); pill(row.state,row.tone).fixedSize() }
        let detail = row.votes.isEmpty ? Text(verbatim:row.detail).foregroundStyle(quiet) : votes(row.votes)
        return ViewThatFits(in:.horizontal) {
            HStack(spacing:14) { head; detail.lineLimit(1); Spacer(minLength:0) }.fixedSize(horizontal:true,vertical:false).frame(maxWidth:.infinity,alignment:.leading)
            HStack(spacing:0) { VStack(alignment:.leading,spacing:6) { head; detail.lineSpacing(3).fixedSize(horizontal:false,vertical:true) }; Spacer(minLength:0) }.padding(.vertical,11)
        }.font(.system(size:12))
    }
    /// 한 문장으로 이어 붙여서, 사람이 많아도 줄을 바꿔 모두 보여 준다.
    private func votes(_ list:[(who:String,value:Int)]) -> Text {
        var all = Text(verbatim:"")
        for (i,vote) in list.enumerated() {
            let value = Text(verbatim:vote.value == 0 ? "점수 없음" : signed(vote.value)).fontWeight(vote.value == 0 ? .regular : .semibold).foregroundStyle(vote.value > 0 ? green : vote.value < 0 ? .red : quiet)
            all = all + Text(verbatim:(i == 0 ? "" : "    ") + vote.who + " ").foregroundStyle(quiet) + value
        }
        return all
    }
    private var comments: some View {
        let open = item.threads.filter { $0.resolved == false }, plain = item.threads.filter { $0.resolved == nil }, closed = item.threads.filter { $0.resolved == true }
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:8) { Text("코멘트").font(.headline); if item.unresolved > 0 { Text("미해결 \(item.unresolved)건").font(.system(size:13,weight:.semibold)).foregroundStyle(amber) } }
            ForEach(item.limits,id:\.self) { Text($0).font(.system(size:13)).foregroundStyle(amber).fixedSize(horizontal:false,vertical:true) }
            if open.isEmpty && item.limits.isEmpty { Text(item.threads.isEmpty ? "아직 작성된 코멘트가 없습니다." : "해결되지 않은 코멘트가 없습니다.").foregroundStyle(quiet) }
            ForEach(open + plain) { card($0) }
            if !closed.isEmpty {
                DisclosureGroup("해결된 코멘트 \(closed.count)건",isExpanded:Binding(get:{ store.expanded.contains(id) },set:{ if $0 { store.expanded.insert(id) } else { store.expanded.remove(id) } })) { VStack(spacing:10) { ForEach(closed) { card($0) } } }.disclosureGroupStyle(OrchDisclosure(indent:0)).padding(.top,4)
            }
        }
    }
    private func card(_ thread:ReviewThread) -> some View {
        let key = ReviewStore.key(id,item,thread.id)
        return ReviewCard(thread:thread,key:key,store:store,live:open,gerrit:kind == .gerrit,blocked:blocked,running:store.runs[id] != nil,check:check) { send($0,key) }
    }
    private var commits: some View {
        DisclosureGroup("커밋 \(item.commits.count)개" + (item.commits.count >= 100 ? " 이상" : "")) {
            VStack(spacing:0) {
                ForEach(item.commits.indices,id:\.self) { i in
                    if i > 0 { Divider() }
                    HStack(spacing:12) { Text(verbatim:String(item.commits[i].sha.prefix(7))).foregroundStyle(quiet).monospacedDigit().frame(width:62,alignment:.leading); Text(verbatim:item.commits[i].title).lineLimit(1); Spacer() }.padding(.vertical,9)
                }
            }
        }.disclosureGroupStyle(OrchDisclosure()).font(.system(size:13))
    }
}

/// 전송하지 못한 이유. 등록되었는지 알 수 없으면 다시 조회하기 전에는 같은 내용을 보낼 수 없다.
private struct ReviewNotice: View {
    let key: String, store: ReviewStore, running: Bool, check: () async -> Void
    var body: some View {
        if let notice = store.notices[key] {
            HStack(alignment:.top,spacing:9) {
                Image(systemName:notice.kind == .unknown ? "questionmark.circle.fill" : "exclamationmark.triangle.fill")
                Text(verbatim:notice.message).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                if notice.kind == .unknown { Button(running ? "조회 중…" : "다시 조회") { Task { await check() } }.buttonStyle(OrchButton(small:true)).disabled(running).fixedSize() }
            }.font(.system(size:13)).foregroundStyle(notice.kind == .refused ? .red : amber)
        }
    }
}

/// 코멘트 스레드 하나. 입력할 때마다 작성 중인 글이 바뀌므로 화면 전체가 아니라 이 뷰에서만 읽는다.
private struct ReviewCard: View {
    let thread: ReviewThread, key: String, store: ReviewStore, live: Bool, gerrit: Bool, blocked: Bool, running: Bool, check: () async -> Void, send: (ReviewAction) -> Void
    private var turn: String { thread.resolved == true ? "미해결로 변경" : "해결 처리" }
    private var state: (String,Color) {
        guard let resolved = thread.resolved else { return ("일반 코멘트",.gray) }
        return resolved ? ("해결됨",green) : thread.notes.last?.mine == true ? ("리뷰어 확인 대기",.gray) : ("답변 필요",amber)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text(verbatim:thread.place).font(.system(size:13,weight:.semibold)).lineLimit(1).truncationMode(.head).help(thread.place)
                if !thread.patch.isEmpty { Text(thread.patch).font(.system(size:12)).foregroundStyle(quiet).fixedSize() }
                Spacer(minLength:0)
                pill(state.0,state.1).fixedSize()
            }
            if !thread.lines.isEmpty { code }
            ForEach(thread.notes,id:\.id) { note($0) }
            if live && (thread.canReply || thread.canResolve && thread.resolved != nil) { controls.padding(.leading,34) }
        }.padding(14).panel()
    }
    private var code: some View {
        VStack(alignment:.leading,spacing:0) {
            ForEach(thread.lines,id:\.number) { line in
                let hit = line.number == thread.mark
                HStack(alignment:.top,spacing:12) {
                    Text(verbatim:String(line.number)).monospacedDigit().foregroundStyle(hit ? amber : quiet).fixedSize().frame(minWidth:26,alignment:.trailing)
                    Text(verbatim:line.text).fixedSize(horizontal:false,vertical:true); Spacer(minLength:0)
                }.font(.system(size:12)).padding(.horizontal,8).padding(.vertical,4).background(hit ? amber.opacity(0.09) : .clear)
            }
        }.padding(.vertical,5).background(mist).clipShape(RoundedRectangle(cornerRadius:8))
    }
    private func note(_ note:ReviewNote) -> some View {
        HStack(alignment:.top,spacing:10) {
            Text(verbatim:String(note.who.prefix(1))).font(.system(size:11,weight:.bold)).foregroundStyle(note.mine ? .white : purple).frame(width:24,height:24).background(note.mine ? purple : purple.opacity(0.12),in:Circle()).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:7) { Text(verbatim:note.who).font(.system(size:13,weight:.semibold)); if let date = note.date { Text(ReviewText.when(date)).font(.system(size:12)).foregroundStyle(quiet) } }
                Text(verbatim:note.text).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            }.padding(.top,3)
        }
    }
    private var controls: some View {
        let busy = store.sending == key, unknown = store.notices[key]?.kind == .unknown, resolvable = thread.resolved != nil && thread.canResolve
        return VStack(alignment:.leading,spacing:10) {
            if let current = store.drafts[key] {
                let message = current.text.trimmingCharacters(in:.whitespacesAndNewlines), target = current.target(thread)
                OrchInput(hint:"답글을 입력하세요.",text:Binding(get:{ store.drafts[key]?.text ?? "" },set:{ store.drafts[key]?.text = $0 }),axis:.vertical,lineLimit:2...6).disabled(busy)
                HStack(spacing:8) {
                    if resolvable { Toggle(turn,isOn:Binding(get:{ target != nil },set:{ store.drafts[key]?.resolve = $0 ? thread.resolved != true : nil })).toggleStyle(OrchToggle()).fixedSize().disabled(busy) }
                    Spacer(minLength:0)
                    if busy { Sending() }
                    else {
                        Button("취소") { store.dismiss(key) }.buttonStyle(OrchButton(small:true))
                        Button(target == nil ? "답글 보내기" : "답글 보내고 " + turn) { send(.reply(thread,message,resolve:target)) }.buttonStyle(OrchButton(.primary,small:true)).disabled(blocked || unknown || message.isEmpty)
                    }
                }
            } else {
                HStack(spacing:8) {
                    if thread.canReply { Button("답글") { store.drafts[key] = ReviewDraft() } }
                    // Gerrit은 글과 함께 해결 여부를 바꾼다. 해결 처리는 "Done"을 보내고, 미해결로 바꿀 때는 이유를 직접 적게 한다.
                    if resolvable { Button(turn) { if gerrit && thread.resolved == true { store.drafts[key] = ReviewDraft(resolve:false) } else { send(.resolve(thread,thread.resolved != true)) } }.disabled(unknown) }
                    if busy { Sending() }
                }.buttonStyle(OrchButton(small:true)).disabled(blocked)
            }
            ReviewNotice(key:key,store:store,running:running,check:check)
        }
    }
}

/// 완료한 스토리에서 Obsidian에 저장한 문서의 목록
private struct SavedDocuments: View {
    let story: Feature, folder: String
    @State private var opened: VaultDocument?
    var body: some View {
        OrchMenu("저장한 문서 보기") { SavedList(story:story,folder:folder) { opened = $0 } }
            .sheet(item:$opened) { item in DocumentSheet(item:item,folder:folder,vault:VaultLink.saved?.vault) { opened = nil } }
    }
}
private struct SavedList: View {
    let story: Feature, folder: String, open: (VaultDocument) -> Void
    @State private var rows: [VaultDocument]?
    @State private var error = ""
    var body: some View {
        Group {
            if !error.isEmpty { Text(verbatim:error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true).frame(width:260,alignment:.leading).padding(8) }
            else if let rows { ForEach(rows) { row in Button { open(row) } label: { Text(verbatim:(row.name as NSString).deletingPathExtension) } } }
            else { ProgressView { Text("문서를 찾는 중") }.progressViewStyle(OrchSpinner()).padding(8) }
        }.task { do { rows = try await VaultClient.saved().documents(of:story,in:folder) } catch { self.error = error.localizedDescription } }
    }
}
extension VaultClient {
    /// 이름이 같은 다른 스토리의 폴더와 구분하려고 문서의 표식을 확인한다. Orch가 만드는 이름의 파일만 읽고 돌려주므로, 사용자가 폴더에 넣은 메모는 요청 수와 결과에 영향을 주지 않는다.
    func documents(of story:Feature,in folder:String) async throws -> [VaultDocument] {
        guard let id = story.workID else { return [] }
        let name = VaultPath.name(story.vaultName), names = Set(FeatureDocuments(f:story,name:story.vaultTitle).files().keys.map(VaultPath.key))
        for target in [name,"\(name) (\(id.uuidString.prefix(8).lowercased()))"] {
            let rows = try await documents("\(folder)/Orch/\(target)").rows.filter { names.contains(VaultPath.key($0.name)) }
            for row in rows {
                let owner = docOwner(try await read(row.path,in:folder).text)
                if owner == id { return rows }
                if owner != nil { break }   // 이름이 같은 다른 스토리의 폴더
            }
        }
        throw PaneError("저장한 문서를 찾지 못했습니다. 관련 문서 폴더에서 확인해 주세요.")
    }
}

extension Workspace {
    /// 지금 보고 있는 스토리의 미해결 코멘트 수. 연동이 없거나 아직 확인하지 못했으면 nil이다.
    var reviewComments: Int? { f.workID.flatMap { reviews.boards[$0]?.unresolved } }
    /// 리뷰 단계의 첫 탭
    @ViewBuilder var reviewStatus: some View {
        if f.step == 7 { commandFiles(f.commandGroups,named:true); noteCard(f.unverifiedNotes) }
        if f.step < 7 { Text("테스트가 끝나면 리뷰를 시작합니다.") }
        else if let id = f.workID, f.workPath != nil, connected {
            ReviewPanel(story:f,id:id,store:reviews,configure:{ show("설정",page:"저장소 연동") },check:{ if reviews.boards[id]?.error != nil { RepositorySecrets.reset() }; await runReviews(id) },folder:f.completedAt == nil ? nil : ProjectConfig.load(f.project).linkedFolder)
                // 설정을 닫거나 merge 확인이 끝나면 바뀐 내용이 있는지 확인한다. 화면을 벗어나도 확인은 계속한다.
                .task(id:[id.uuidString,"\(f.mergeCheck?.date.timeIntervalSince1970 ?? 0)",modal]) { if modal.isEmpty { checkReviews(id) } }.id(id)
        } else { Text(f.detachedNotice ?? "연결된 저장소와 작업 폴더가 없어 확인할 리뷰가 없습니다. 프로젝트 설정에서 소스 폴더를 연결해 주세요.") }
    }
    func checkReviews(_ id:UUID?,force:Bool = false) {
        guard let id, let story = items.first(where:{ $0.workID == id }), force || reviews.due(story,.init(story,story.config,Integration.load())) else { return }
        Task { @MainActor in await runReviews(id) }
    }
    private func runReviews(_ id:UUID) async {
        guard let story = items.first(where:{ $0.workID == id }) else { return }
        await reviews.check(story,config:story.config,integrations:Integration.load())
    }
}

#if REVIEW_CHECK
import Network

@MainActor @main private enum ReviewCheck {
    nonisolated static func expect(_ ok:Bool,_ note:@autoclosure () -> String = "",line:UInt = #line) {
        guard !ok else { return }
        print("실패 \(line)행 \(note())"); clean(); exit(1)
    }
    nonisolated static func clean() { for url in [Lab.root,Worktree.home] { try? FileManager.default.removeItem(at:url) } }
    /// "GET /경로"로 시작하는 요청에 정해 둔 응답을 돌려준다. 가장 긴 것이 우선이고, 값이 nil이면 응답하지 않는다.
    final class Fake: @unchecked Sendable {
        private let lock = NSLock(); private var table = [String:MockServer.Reply?](), base = 0
        private(set) var server: MockServer!
        init() throws { server = try MockServer { [unowned self] _,head in lock.withLock { table.filter { head.hasPrefix($0.key) }.max { $0.key.count < $1.key.count }?.value ?? (table.keys.contains { head.hasPrefix($0) } ? nil : MockServer.json(["message":"404 Not Found"],status:404)) } } }
        var address: String { "http://127.0.0.1:\(server.port)" }
        func on(_ key:String,_ value:Any,_ status:Int = 200) { set(key,MockServer.json(value,prefix:key.contains(" /a/") ? ")]}'\n" : "",status:status)) }
        func set(_ key:String,_ reply:MockServer.Reply?) { lock.withLock { table[key] = .some(reply) } }
        func mark() { base = server.requests.count }
        /// `mark` 뒤에 받은 요청의 첫 줄과 본문
        var lines: [String] { server.requests.dropFirst(base).map { String($0.split(separator:"\r\n").first ?? "").replacingOccurrences(of:" HTTP/1.1",with:"") } }
        var writes: [(line:String,body:NSDictionary)] {
            server.requests.dropFirst(base).filter { !$0.hasPrefix("GET") }.map { head in
                let line = String(head.split(separator:"\r\n").first ?? "").replacingOccurrences(of:" HTTP/1.1",with:""), body = head.range(of:"\r\n\r\n").map { Data(head[$0.upperBound...].utf8) }
                return (line,body.flatMap { try? JSONSerialization.jsonObject(with:$0) } as? NSDictionary ?? [:])
            }
        }
        func wrote(_ line:String,_ body:[String:Any],at row:UInt = #line) { ReviewCheck.expect(writes.count == 1 && writes[0].line == line && writes[0].body == NSDictionary(dictionary:body),"\(writes)",line:row); mark() }
    }
    nonisolated static let token = "tok-\(UUID().uuidString)"
    static func failure(_ work:() async throws -> Void) async -> ReviewFailure? {
        do { try await work(); return nil } catch { expect(!error.localizedDescription.contains(token)); return error as? ReviewFailure ?? ReviewFailure(.refused,error.localizedDescription) }
    }
    static func load(_ lab:Lab,_ item:Integration?) async -> ReviewBoard { await ReviewStore.load(lab.story,config:lab.config,integrations:item.map { [$0] } ?? [],secret:{ _ in token }) }

    /// 단계별로 확인하지 못한 것은 연결된 저장소가 없어도 리뷰 현황에 보이고, 제안만 있거나 아무것도 없으면 카드도 없다.
    static func notes() {
        var f = Feature.samples[3]; precondition(f.step == 7 && f.workPath == nil)
        func height() -> CGFloat {
            let screen = Workspace(items:[f],unread:[],selected:7,vaultLink:nil,folders:[:])
            return ImageRenderer(content:VStack(alignment:.leading,spacing:14) { screen.reviewStatus }.frame(width:900)).nsImage?.size.height ?? 0
        }
        let bare = height(); expect(bare > 0); f.stageNotes = [2:.init(suggestions:["제안"]),4:.init(suggestions:["제안"])]; expect(height() == bare,"\(height()) \(bare)")
        f.stageNotes?[3] = .init(unverified:["서버를 실행하지 못했습니다."]); let one = height(); f.stageNotes?[4]?.unverified = ["기존 테스트를 고쳤습니다."]; expect(one > bare + 40 && height() > one + 30,"\(bare) \(one) \(height())")
        expect(f.unverifiedNotes.map(\.title) == ["구현 · 확인하지 못한 것","단위 테스트 · 확인하지 못한 것"])
    }
    /// 결정할 사항 카드에서 질문의 둘째 줄부터 직접 입력 칸까지 모두 같은 왼쪽 선에서 시작하는지 그림에서 확인한다.
    @MainActor static func cards() {
        /// 카드의 바탕과 다른 점이 있는 줄을 묶어서, 묶음마다 가장 왼쪽의 위치를 구한다.
        func edges(_ image:NSBitmapImageRep) -> [CGFloat] {
            let scale = CGFloat(image.pixelsWide) / image.size.width; func at(_ x:Int,_ y:Int) -> CGFloat { let c = image.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!; return c.redComponent + c.greenComponent + c.blueComponent }
            let plain = at(image.pixelsWide / 2,Int(6 * scale)); var found = [CGFloat](), open = false
            for y in Int(9 * scale)..<image.pixelsHigh - Int(9 * scale) {
                let left = (Int(3 * scale)..<image.pixelsWide - Int(3 * scale)).first { abs(at($0,y) - plain) > 0.05 }.map { CGFloat($0) / scale }
                if let left { if open { found[found.count-1] = min(found.last!,left) } else { found.append(left) } }; open = left != nil
            }
            return found
        }
        let question = "예약을 취소하면 이미 보낸 알림도 함께 취소하고, 받은 사람에게 취소되었다는 사실을 다시 알려야 합니까? 다시 알린다면 누구에게 보내야 합니까? 예약한 사람에게만 보낼 수도 있습니다."
        var lines = [CGFloat]()
        for (width,count,answer,held,editing,unmapped) in [(560,12,nil,false,false,false),(900,1,nil,true,false,false),(900,12,"알림",false,false,false),(560,1,nil,false,true,false),(560,1,nil,false,false,true)] as [(CGFloat,Int,String?,Bool,Bool,Bool)] {
            let card = DecisionCard(question:question,related:(1...count).map { (String(format:"FR-%02d-01",$0),"요구 \($0)") },unmapped:unmapped,choices:["알림","그대로"],answer:answer,held:held,locked:false,holdable:true,commit:{ _,_ in },editing:editing)
            // ImageRenderer는 입력란을 노란 칸으로 그리지만 자리는 같다. NSHostingView는 여러 개 만들면 WindowServer에 부담이 되므로 쓰지 않는다.
            guard let picture = ImageRenderer(content:card.foregroundStyle(ink).buttonStyle(OrchButton()).frame(width:width)).cgImage else { expect(false,"카드를 그리지 못했습니다."); return }
            // 첫 묶음에는 배지가 있다.
            let found = edges(NSBitmapImageRep(cgImage:picture)).dropFirst(); expect(found.count >= 2 && found.allSatisfy { $0 > 60 } && found.max()! - found.min()! < 4,"\(width) \(count) \(found)"); lines.append(found.min()!)
        }
        expect(lines.max()! - lines.min()! < 1.1,"\(lines)")
    }
    static func main() async throws {
        setvbuf(stdout,nil,_IONBF,0)
        let home = Lab.root.appendingPathComponent("home"); try FileManager.default.createDirectory(at:home,withIntermediateDirectories:true); setenv("HOME",home.path,1); unsetenv("XDG_CONFIG_HOME")
        defer { clean() }
        values(); notes(); cards(); try await gerrit(); try await gitlab(); try await github(); try await failures(); try await store(); try await regressions()
        print("Review checks passed")
    }

    static func values() {
        let item = Integration(name:"L",address:"https://gl.example.com:8443/x/")
        expect(item.web("https://gl.example.com/lib/app/-/merge_requests/1")?.path == "/lib/app/-/merge_requests/1")
        for bad in ["https://evil.example.com/","javascript:alert(1)","file:///etc/passwd","//gl.example.com/a","https://gl.example.com@evil.com/","https://me:pw@gl.example.com/","https://gl.example.com.evil.com/","ssh://gl.example.com/",""] { expect(item.web(bad) == nil,bad) }
        expect(Integration().web("https:///a") == nil)
        expect(Integration.encoded("lib/앱 a+b?#%") == "lib%2F%EC%95%B1%20a%2Bb%3F%23%25" && Integration.encoded("a-b._~") == "a-b._~")
        let hunk = "@@ -10,4 +20,5 @@ func a() {\n one\n-old\n+new\n two\n\\ No newline"
        expect(ReviewText.hunk(hunk,left:false) == [.init(number:20,text:"one"),.init(number:21,text:"new"),.init(number:22,text:"two")])
        expect(ReviewText.hunk(hunk,left:true) == [.init(number:10,text:"one"),.init(number:11,text:"old"),.init(number:12,text:"two")] && ReviewText.hunk("깨진 값",left:false).isEmpty && ReviewText.hunk("@@ x",left:false).isEmpty)
        expect(ReviewText.snippet(["a","b","c"],1).map(\.number) == [1,2] && ReviewText.snippet(["a","b","c"],9).isEmpty && ReviewText.snippet([],0).isEmpty)
        expect(ReviewText.date("2026-12-01 10:00:00.000000000") == ReviewText.date("2026-12-01T10:00:00Z") && ReviewText.date("2026-12-01T19:00:00.000+09:00") == ReviewText.date("2026-12-01T10:00:00Z") && ReviewText.date(nil) == nil)
        expect(ReviewText.clip(String(repeating:"가",count:5000)).count < 4100)
        var item2 = ReviewItem(id:"1",title:"",state:.open)
        item2.attach((0..<130).map { n in var thread = ReviewThread(id:"\(n)",notes:(0..<(n == 0 ? 80 : 1)).map { ReviewNote(id:"\(n)-\($0)",who:"a",date:nil,text:"",mine:false) }); thread.resolved = n < 70 ? false : n < 80 ? nil : true; return thread })
        expect(item2.unresolved == 70 && item2.threads.count == 110 && item2.limits.count == 2 && item2.threads[0].notes.count == 30 && item2.threads[0].notes[0].id == "0-0" && item2.threads[0].notes.last!.id == "0-79")
        expect(signed(2) == "+2" && signed(-1) == "−1" && signed(0) == "0")
        print("웹 주소, URL 인코딩, 코드 조각, 날짜, 표시 개수 제한 통과")
    }

    // Gerrit
    static let ids = ["a1","b2","c3","d4","e5"].map { "I" + String(repeating:$0,count:20) }
    static func gerrit() async throws {
        let fake = try Fake(), server = Integration(name:"Gerrit",kind:.gerrit,address:fake.address + "/",username:"me"); var lab = try Lab()
        lab.config.repository = RepositoryLink(integration:server.id,project:"lib/app")
        func commit(_ n:Int,_ title:String) -> String { lab.commit(lab.folder,"\(n).txt","\(n)\n","\(title)\n\nChange-Id: \(ids[n])",date:1_800_000_000 + n) }
        let merged = commit(0,"합쳐진 변경"); Lab.git(lab.remote,["fetch","-q",lab.source.path,"+refs/heads/orch/\(lab.story.workID!):refs/heads/story"]); Lab.git(lab.remote,["merge","-q","--ff-only","story"]); Lab.git(lab.source,["fetch","-q"])
        let same = commit(1,"그대로인 변경"), before = commit(2,"올린 변경"); Lab.git(lab.folder,["commit","-q","--amend","-m","고친 변경\n\nChange-Id: \(ids[2])"]); let amended = Lab.git(lab.folder,["rev-parse","HEAD"])
        let other = commit(3,"다른 브랜치 변경"), plain = lab.commit(lab.folder,"p.txt","p\n","아직 안 올린 커밋")
        let people: [String:Any] = ["REVIEWER":[["_account_id":2,"name":"김리뷰"],["_account_id":3,"username":"ci-bot"]]]
        func row(_ number:Int,_ change:Int,_ head:String,_ values:[String:Any] = [:]) -> [String:Any] {
            ["_number":number,"project":"lib/app","branch":"main","change_id":ids[change],"subject":"변경 \(number)","status":"NEW","current_revision":head,"revisions":[head:["_number":3],"0123":["_number":2]],"reviewers":people].merging(values) { $1 }
        }
        let labels: [String:Any] = [
            "Code-Review":["values":["-2":"","-1":""," 0":"","+1":"","+2":""],"all":[["_account_id":1,"value":1],["_account_id":2,"name":"김리뷰","value":-1],["_account_id":3,"username":"ci-bot","value":0],["_account_id":9,"name":"지나간 사람","value":0]]],
            "Verified":["values":["-1":""," 0":"","+1":""],"approved":["_account_id":3],"all":[["_account_id":3,"username":"ci-bot","value":1]]]]
        let needs: [[String:Any]] = [["name":"Code-Review","status":"UNSATISFIED","submittability_expression_result":["expression":"label:Code-Review=MAX AND -label:Code-Review=MIN"]],["name":"Verified","status":"SATISFIED"],["name":"No-Unresolved","status":"UNSATISFIED","description":"코멘트를 해결해야 합니다."],["name":"Legacy","status":"NOT_APPLICABLE"]]
        let open = row(102,1,same,["labels":labels,"permitted_labels":["Code-Review":["-1"," 0","+1"]],"submit_requirements":needs])
        fake.on("GET /a/accounts/self",["_account_id":1,"name":"나"])
        fake.on("GET /a/changes/?q=",[row(101,0,"feed",["status":"MERGED","submitted":"2027-02-01 00:00:00.000000000"]),open,row(103,2,before),row(104,3,other,["branch":"release/1"]),row(105,1,same,["project":"lib/other"])])
        for n in 101...103 { fake.on("GET /a/changes/lib%2Fapp~\(n)/comments",[String:Any]()) }
        func note(_ id:String,_ who:Int,_ time:String,_ values:[String:Any] = [:]) -> [String:Any] { ["id":id,"author":["_account_id":who,"name":who == 1 ? "본인" : "김리뷰"],"updated":"2026-12-01 10:0\(time):00.000000000","message":"글 \(id)","patch_set":3].merging(values) { $1 } }
        let range = ["start_line":4,"start_character":0,"end_line":5,"end_character":3]
        fake.on("GET /a/changes/lib%2Fapp~102/comments",[
            "/PATCHSET_LEVEL":[note("g",2,"0",["unresolved":false])],
            "src/a.swift":[note("r2",1,"2",["in_reply_to":"r1","unresolved":true,"line":5,"range":range,"side":"PARENT","parent":1,"patch_set":2]),
                           note("r1",2,"1",["unresolved":false,"line":5,"patch_set":2,"context_lines":[["line_number":4,"context_line":"let a = 1"],["line_number":5,"context_line":"let b = 2"]]]),
                           note("s1",2,"3",["unresolved":true,"line":2]),note("s2",2,"4",["in_reply_to":"s1","unresolved":false,"line":2])]] as [String:Any])
        var board = await load(lab,server)
        expect(board.error == nil && board.items.count == 5,board.error ?? "\(board.items.map(\.id))")
        let list = fake.server.requests
        expect(list.allSatisfy { $0.hasPrefix("GET /a/") && $0.contains("Basic " + Data("me:\(token)".utf8).base64EncodedString()) } && list.contains { $0.contains("change:\(ids[0])%20OR%20change:\(ids[1])") && $0.contains("o=SUBMIT_REQUIREMENTS") && $0.contains("o=ALL_REVISIONS") })
        func item(_ id:String) -> ReviewItem { board.items.first { $0.id == id } ?? { expect(false,"\(id) 없음"); fatalError() }() }
        expect(item("101").state == .merged && item("101").drift == nil && item("102").state == .open && item("102").drift == nil && item("103").drift == "올리지 않은 수정이 있음")
        expect(item(String(other.prefix(7))).note == "release/1 브랜치의 리뷰에 있음" && item(String(plain.prefix(7))).note == "Change-Id가 없는 커밋" && item(String(plain.prefix(7))).state == .local && !board.items.contains { $0.id == String(merged.prefix(7)) || $0.id == String(amended.prefix(7)) })
        var change = item("102")
        expect(change.meta == ["패치 세트 3","리뷰어 김리뷰, ci-bot"] && change.web?.absoluteString == fake.address + "/c/lib/app/+/102")
        expect(change.rows.map(\.name) == ["Code-Review","Verified","No-Unresolved"] && change.rows.map(\.state) == ["−1 있음","충족","미충족"] && change.rows.map(\.met) == [false,true,false] && change.short == 1)
        expect(change.rows[0].allowed == [-1,0,1] && change.rows[0].mine == 1 && change.rows[0].votes.map(\.who) == ["김리뷰","ci-bot"] && change.rows[1].allowed == [] && change.rows[2].allowed == nil)
        expect(change.threads.map(\.id) == ["r1","g","s1"] && change.threads.map(\.resolved) == [false,true,true] && change.unresolved == 1 && board.unresolved == 1)
        let thread = change.threads[0]
        expect(thread.place == "src/a.swift · 5번째 줄" && thread.patch == "패치 세트 2" && thread.lines.map(\.text) == ["let a = 1","let b = 2"] && thread.notes.map(\.who) == ["김리뷰","나"] && change.threads[1].place == "변경 전체" && change.threads[1].patch.isEmpty)

        // 답글은 마지막 코멘트와 같은 위치에 등록하고, 해결 처리는 "Done"을 등록한다.
        fake.on("POST /a/changes/lib%2Fapp~102/revisions/",["ready":true]); fake.mark()
        func send(_ action:ReviewAction) async -> ReviewFailure? { await failure { try await server.send(action,to:change,project:"lib/app",token:token) } }
        var place: [String:Any] = ["in_reply_to":"r2","line":5,"side":"PARENT","parent":1,"range":range,"message":"고쳤습니다"]
        var result = await send(.reply(thread,"고쳤습니다",resolve:nil)); expect(result == nil); fake.wrote("POST /a/changes/lib%2Fapp~102/revisions/2/review",["drafts":"KEEP","comments":["src/a.swift":[place]]])
        place["unresolved"] = false; result = await send(.reply(thread,"고쳤습니다",resolve:true)); expect(result == nil); fake.wrote("POST /a/changes/lib%2Fapp~102/revisions/2/review",["drafts":"KEEP","comments":["src/a.swift":[place]]])
        place["message"] = "Done"; result = await send(.resolve(thread,true)); expect(result == nil); fake.wrote("POST /a/changes/lib%2Fapp~102/revisions/2/review",["drafts":"KEEP","comments":["src/a.swift":[place]]])
        result = await send(.reply(change.threads[1],"다시 봐 주세요",resolve:false)); expect(result == nil); fake.wrote("POST /a/changes/lib%2Fapp~102/revisions/3/review",["drafts":"KEEP","comments":["/PATCHSET_LEVEL":[["in_reply_to":"g","message":"다시 봐 주세요","unresolved":true]]]])

        // 점수는 화면에 표시한 패치 세트가 지금도 최신일 때만, 허용된 값만 보낸다.
        for values in [["Code-Review":2],["Verified":1],["Unknown":1],[:]] { result = await send(.score(values)); expect(result?.kind == .refused && fake.lines.isEmpty) }
        fake.on("GET /a/changes/lib%2Fapp~102?o=CURRENT_REVISION",["current_revision":same,"status":"NEW"]); result = await send(.score(["Code-Review":-1])); expect(result == nil && fake.lines.count == 2); fake.wrote("POST /a/changes/lib%2Fapp~102/revisions/\(same)/review",["drafts":"KEEP","labels":["Code-Review":-1]])
        for values in [["current_revision":"ffff","status":"NEW"],["current_revision":same,"status":"MERGED"]] { fake.on("GET /a/changes/lib%2Fapp~102?o=CURRENT_REVISION",values); result = await send(.score(["Code-Review":1])); expect(result?.kind == .stale && fake.writes.isEmpty) }
        fake.on("GET /a/changes/lib%2Fapp~102?o=CURRENT_REVISION",[:],500); result = await send(.score(["Code-Review":1])); expect(result?.kind == .refused && fake.writes.isEmpty)

        // 서버의 패치 세트가 더 새로운 경우, merge된 뒤에 고친 경우, 투표 권한이 없는 경우
        fake.on("GET /a/changes/?q=",[row(101,0,"feed",["status":"MERGED","submitted":"2027-02-01 00:00:00.000000000"]),row(102,1,"beef",["revisions":["beef":["_number":4],same:["_number":3]]]),row(103,2,before,["status":"MERGED","submitted":"2020-01-01 00:00:00.000000000"])])
        board = await load(lab,server); expect(item("102").drift == "서버에 더 새로운 패치 세트가 있음" && item("103").drift == "merge된 뒤에 수정한 커밋이 있음"); change = item("102"); expect(change.rows.isEmpty)
        // 올리지 않은 amend가 있는 동안 예전 패치 세트가 merge된 경우와, 지금 커밋이 패치 세트로 올라간 적이 있는 경우
        for (revisions,drift) in [([before],"merge되지 않은 수정이 있음"),([before,amended],nil)] as [([String],String?)] {
            fake.on("GET /a/changes/?q=",[row(103,2,before,["status":"MERGED","submitted":"2027-02-01 00:00:00.000000000","revisions":Dictionary(uniqueKeysWithValues:revisions.map { ($0,["_number":1]) })])])
            board = await load(lab,server); expect(item("103").state == .merged && item("103").drift == drift,"\(item("103").drift ?? "안내 없음")")
        }
        // 내용을 비교하지 않고 완료된 스토리에서도 올리지 않은 수정을 알려 준다. 이미 올린 커밋, 설명만 고친 커밋, 내용까지 비교한 결과, merge된 커밋을 아직 가져오지 않은 경우에는 알리지 않는다.
        var past = try Lab(); past.config = ProjectConfig(path:past.source.path); past.config.repository = lab.config.repository; let start = Lab.git(past.source,["rev-parse","HEAD"])
        let first = past.commit(past.folder,"a.txt","a\n","변경\n\nChange-Id: \(ids[2])"); past.push(); past.commit(past.remote,"o.txt","o\n"); Lab.git(past.remote,["cherry-pick","story"]); Lab.git(past.source,["fetch","-q"]); past.story.complete()
        func drift(_ exact:Bool?,_ revisions:[String],_ expected:String?,year:Int = 2020,line:UInt = #line) async {
            let tip = Lab.git(past.folder,["rev-parse","HEAD"]); past.story.mergedTip = tip; past.story.mergeCheck = MergeCheck(state:.merged,target:"main",merged:1,total:1,tip:tip,exact:exact)
            fake.on("GET /a/changes/?q=",[row(103,2,first,["status":"MERGED","submitted":"\(year)-01-01 00:00:00.000000000","revisions":Dictionary(uniqueKeysWithValues:revisions.map { ($0,["_number":1]) })])])
            let found = await load(past,server); expect(found.error == nil && found.items.count == 1 && found.items[0].state == .merged && found.items[0].drift == expected && found.source?.commits.first?.merged == true,"\(found.error ?? found.items.first?.drift ?? "안내 없음")",line:line)
        }
        await drift(nil,[first],nil); Lab.git(past.folder,["commit","-q","--amend","-m","설명만 고침\n\nChange-Id: \(ids[2])"]); await drift(nil,[first],nil)
        past.write(past.folder,"a.txt","a, 올리지 않은 수정\n"); Lab.git(past.folder,["commit","-qa","--amend","--no-edit"]); let fixed = Lab.git(past.folder,["rev-parse","HEAD"])
        for exact in [nil,false] as [Bool?] { await drift(exact,[first],"merge되지 않은 수정이 있음",year:2099); await drift(exact,[first],"merge된 뒤에 수정한 커밋이 있음"); await drift(exact,[first,fixed],nil) }
        await drift(true,[first],nil); Lab.git(past.source,["update-ref","refs/remotes/origin/main",start]); await drift(nil,[first],nil)

        // SUBMIT_REQUIREMENTS를 모르는 이전 버전
        fake.set("GET /a/changes/?q=",MockServer.Reply(status:400)); board = await load(lab,server); expect(board.error != nil && board.date == nil && board.items.count == 5 && board.unresolved == nil)
        let old = try Fake(), aged = Integration(name:"Gerrit",kind:.gerrit,address:old.address,username:"me"); lab.config.repository = RepositoryLink(integration:aged.id,project:"lib/app")
        old.on("GET /a/accounts/self",["_account_id":1]); old.on("GET /a/changes/lib%2Fapp~102/comments",["a":[note("x",2,"1",["unresolved":true])]])
        let options = "GET /a/changes/?q=" + "change:\(ids[0])%20OR%20change:\(ids[1])%20OR%20change:\(ids[2])%20OR%20change:\(ids[3])&n=200&o=DETAILED_LABELS&o=DETAILED_ACCOUNTS&o=ALL_REVISIONS"
        old.on(options,[row(102,1,same,["labels":labels])]); old.on(options + "&o=SUBMIT_REQUIREMENTS",[:],400)
        old.set("GET /a/changes/lib%2Fapp~102/comments?enable-context",MockServer.Reply(status:400))
        board = await load(lab,aged); expect(board.error == nil && item("102").rows.map(\.state) == ["−1 있음","충족"] && item("102").unresolved == 1,"\(board.error ?? "") \(old.server.requests.map { $0.prefix(300) })")
        print("Gerrit 조회, 스레드, 점수 권한, 답글, 해결, 점수, 올리지 않은 amend 통과")
    }

    // GitLab
    static func gitlab() async throws {
        let fake = try Fake(), server = Integration(name:"GitLab",address:fake.address); var lab = try Lab()
        lab.config.repository = RepositoryLink(integration:server.id,project:"lib/app")
        let one = lab.commit(lab.folder,"src/a.txt","1\n2\n3\n4\n","첫 커밋"), before = lab.commit(lab.folder,"b.txt","b\n","둘째 커밋"); Lab.git(lab.folder,["commit","-q","--amend","-m","둘째 커밋 수정"]); let tip = Lab.git(lab.folder,["rev-parse","HEAD"])
        let root = "/api/v4/projects/lib%2Fapp", path = root + "/merge_requests/7", branch = "orch%2F\(lab.story.workID!)".replacingOccurrences(of:"%2F",with:"/")
        let base = Lab.git(lab.folder,["rev-parse","HEAD~2"])
        func request(_ values:[String:Any] = [:]) -> [String:Any] {
            ["iid":7,"title":"작업 MR","state":"opened","target_branch":"main","sha":before,"web_url":fake.address + "/lib/app/-/merge_requests/7","detailed_merge_status":"not_approved","head_pipeline":["status":"failed","finished_at":"2026-12-01T10:00:00.000Z"]].merging(values) { $1 }
        }
        fake.on("GET /api/v4/user",["id":1,"username":"me"]); fake.on("GET \(root)/merge_requests?source_branch=\(branch)&state=opened",[request()])
        fake.on("GET \(root)/repository/commits/",[[String:Any]]())
        fake.on("GET \(path)",request()); fake.on("GET \(path)/commits",[["id":before,"title":"둘째 커밋"],["id":one,"title":"첫 커밋"]])
        fake.on("GET \(path)/reviewers",[["user":["id":2,"name":"박승인"],"state":"requested_changes"],["user":["id":3,"name":"이리뷰"],"state":"unreviewed"]])
        fake.on("GET \(path)/approvals",["approvals_required":2,"approvals_left":1,"approved_by":[["user":["id":2,"name":"박승인"]]],"user_can_approve":true,"user_has_approved":false])
        func note(_ id:Int,_ who:Int,_ values:[String:Any] = [:]) -> [String:Any] { ["id":id,"author":["id":who,"name":who == 1 ? "본인" : "박승인"],"created_at":"2026-12-01T10:00:00.000Z","body":"글 \(id)","system":false,"resolvable":true,"resolved":false].merging(values) { $1 } }
        fake.on("GET \(path)/discussions",[
            ["id":"d1","notes":[note(11,2,["position":["new_path":"src/a.txt","new_line":3,"head_sha":one,"base_sha":base,"old_path":"src/a.txt"]]),note(12,1)]],
            ["id":"d2","notes":[note(13,2,["resolvable":false])]],
            ["id":"d3","notes":[note(14,2,["resolved":true,"position":["new_path":"base.txt","old_path":"base.txt","old_line":2,"new_line":NSNull(),"head_sha":one,"base_sha":base]])]],
            ["id":"d4","notes":[note(15,2,["system":true])]]])
        var board = await load(lab,server); expect(board.error == nil && board.items.count == 2,board.error ?? "\(board.items.map(\.id)) \(fake.lines)")
        expect(fake.server.requests.allSatisfy { $0.hasPrefix("GET ") && $0.localizedCaseInsensitiveContains("private-token: " + token) })
        var item = board.items[0]
        expect(item.id == "!7" && item.state == .open && item.drift == "올리지 않은 수정이 있음" && board.items[1].id == String(tip.prefix(7)) && board.items[1].state == .local)
        expect(item.meta == ["main에 merge 요청","리뷰어 박승인(변경 요청), 이리뷰"] && item.rows.map(\.state) == ["1/2명","실패","아직 불가"] && item.rows[2].detail == "승인이 더 필요합니다." && item.short == 1 && item.approved == false && item.web != nil && item.commits.count == 2)
        expect(item.threads.map(\.id) == ["d1","d2","d3"] && item.threads.map(\.resolved) == [false,nil,true] && item.unresolved == 1)
        expect(item.threads[0].place == "src/a.txt · 3번째 줄" && item.threads[0].lines == [.init(number:2,text:"2"),.init(number:3,text:"3"),.init(number:4,text:"4")] && item.threads[2].place == "base.txt · 2번째 줄(삭제됨)" && item.threads[2].lines.map(\.text) == ["one","two","three"] && item.threads[0].notes.map(\.who) == ["박승인","나"])

        func send(_ action:ReviewAction) async -> ReviewFailure? { await failure { try await server.send(action,to:item,project:"lib/app",token:token) } }
        fake.on("POST \(path)/discussions/d1/notes",["id":20],201); fake.on("PUT \(path)/discussions/d1",["id":"d1"]); fake.mark()
        var result = await send(.reply(item.threads[0],"답 \"1\"\n둘째 줄",resolve:nil)); expect(result == nil); fake.wrote("POST \(path)/discussions/d1/notes",["body":"답 \"1\"\n둘째 줄"])
        result = await send(.resolve(item.threads[0],true)); expect(result == nil); fake.wrote("PUT \(path)/discussions/d1",["resolved":true])
        result = await send(.resolve(item.threads[0],false)); expect(result == nil); fake.wrote("PUT \(path)/discussions/d1",["resolved":false])
        result = await send(.reply(item.threads[0],"답",resolve:true)); expect(result == nil && fake.writes.map(\.line) == ["POST \(path)/discussions/d1/notes","PUT \(path)/discussions/d1"])
        // 답글만 등록된 경우
        fake.on("PUT \(path)/discussions/d1",["message":"403 \(token)"],403); fake.mark(); result = await send(.reply(item.threads[0],"답",resolve:true)); expect(result?.kind == .partial && result!.message.contains("답글은 보냈지만") && fake.writes.count == 2)
        fake.on("POST \(path)/discussions/d1/notes",[:],403); fake.mark(); result = await send(.reply(item.threads[0],"답",resolve:true)); expect(result?.kind == .refused && fake.writes.count == 1)
        // 승인은 화면에 표시한 커밋에만 적용된다.
        fake.on("POST \(path)/approve",["id":7],201); fake.on("POST \(path)/unapprove",["id":7],201); fake.mark()
        result = await send(.approve(true)); expect(result == nil); fake.wrote("POST \(path)/approve",["sha":before]); result = await send(.approve(false)); expect(result == nil); fake.wrote("POST \(path)/unapprove",[:])
        fake.on("POST \(path)/approve",["message":"SHA does not match HEAD of source branch"],409); result = await send(.approve(true)); expect(result?.kind == .stale && fake.writes.count == 1)

        // 올린 그대로인 MR, 다른 사람이 더 올린 MR, 승인 정보와 리뷰어를 볼 수 없는 버전, merge된 MR
        fake.on("GET \(path)",request(["sha":tip])); fake.on("GET \(path)/commits",[["id":tip,"title":"둘째"],["id":one,"title":"첫"]])
        fake.on("GET \(path)/approvals",[:],404); fake.on("GET \(path)/reviewers",[:],404); board = await load(lab,server); item = board.items[0]
        expect(board.items.count == 1 && item.drift == nil && item.rows[0].state == "확인할 수 없음" && item.approved == nil && item.short == nil)
        fake.on("GET \(path)",request(["sha":"aaaa"])); fake.on("GET \(path)/commits",[["id":"aaaa"],["id":tip],["id":one]]); board = await load(lab,server); expect(board.items[0].drift == "서버에 더 새로운 커밋이 있음")
        fake.on("GET \(root)/merge_requests?source_branch=\(branch)",[[String:Any]]()); fake.on("GET \(root)/repository/commits/\(tip)/merge_requests",[request(["state":"merged"]),request(["iid":8,"state":"merged","target_branch":"dev"])])
        fake.on("GET \(path)",request(["state":"merged","sha":tip,"merged_at":"2026-12-02T00:00:00Z"])); board = await load(lab,server); expect(board.items.count == 1 && board.items[0].state == .merged && board.items[0].rows.count == 2 && board.unresolved == 0,"\(board.items.map(\.id))")
        // 한 번도 푸시하지 않은 amend 전의 커밋으로 열린 MR을 찾는다.
        fake.on("GET \(root)/repository/commits/\(tip)/merge_requests",["message":"404 Commit Not Found"],404); fake.on("GET \(root)/repository/commits/\(before)/merge_requests",[request()]); fake.on("GET \(path)",request()); fake.on("GET \(path)/commits",[["id":before],["id":one]])
        board = await load(lab,server); expect(board.items.first?.id == "!7" && board.items[0].drift == "올리지 않은 수정이 있음")
        fake.on("GET \(path)/discussions",["message":token],401); board = await load(lab,server); expect(board.error?.contains("읽기 권한") == true && !board.error!.contains(token) && board.items.count == 2)
        // SSH만 연결했거나 연동이 없으면 요청을 보내지 않는다.
        fake.mark(); var ssh = server; ssh.ssh = true; board = await load(lab,ssh); expect(board.kind == nil && board.error == nil && board.items.count == 2 && board.unresolved == nil && board.source?.integration?.ssh == true && fake.lines.isEmpty)
        board = await load(lab,nil); expect(board.kind == nil && board.error == nil && board.items.count == 2 && fake.lines.isEmpty)
        print("GitLab 조회, 토론, 승인 현황, 답글, 해결, 승인, 부분 실패, 올리지 않은 amend 통과")
    }

    // GitHub
    static func github() async throws {
        let fake = try Fake(), server = Integration(name:"GitHub",kind:.github,address:fake.address); var lab = try Lab()
        lab.config.repository = RepositoryLink(integration:server.id,project:"lib/app"); let tip = lab.commit(lab.folder,"a.txt","a\n","커밋"), root = "/api/v3/repos/lib/app", path = root + "/pulls/5"
        func user(_ name:String) -> [String:Any] { ["login":name] }
        func note(_ id:Any,_ who:String,_ mine:Bool = false) -> [String:Any] { ["fullDatabaseId":id,"body":"글 \(id)","createdAt":"2026-12-01T10:00:00Z","viewerDidAuthor":mine,"diffHunk":"@@ -1,2 +1,3 @@\n one\n+two","author":user(who)] }
        func thread(_ id:String,_ done:Bool,_ notes:[[String:Any]]) -> [String:Any] { ["id":id,"isResolved":done,"path":"a.txt","line":2,"originalLine":2,"diffSide":"RIGHT","viewerCanReply":true,"viewerCanResolve":!done,"viewerCanUnresolve":done,"comments":["nodes":notes]] }
        func pull(_ threads:[[String:Any]],_ values:[String:Any] = [:],next:String? = nil) -> [String:Any] {
            let row: [String:Any] = ["title":"작업 PR","state":"OPEN","isDraft":false,"url":fake.address + "/lib/app/pull/5","headRefOid":tip,"baseRefName":"main","reviewDecision":"REVIEW_REQUIRED","mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","viewerDidAuthor":false,"statusCheckRollup":["state":"SUCCESS"],
                "reviewRequests":["nodes":[["requestedReviewer":["name":"lib-team"]]]],"latestOpinionatedReviews":["nodes":[["fullDatabaseId":"900","state":"APPROVED","author":user("kim")]]],
                "comments":["totalCount":1,"nodes":[["id":"IC1","body":"전체 글","createdAt":"2026-12-01T09:00:00Z","viewerDidAuthor":false,"author":user("kim")]]],"reviews":["totalCount":1,"nodes":[["id":"RV1","body":"","submittedAt":"2026-12-01T09:00:00Z"]]],
                "reviewThreads":["pageInfo":["hasNextPage":next != nil,"endCursor":next ?? NSNull()] as [String:Any],"nodes":threads]]
            return ["data":["viewer":user("me"),"repository":["pullRequest":row.merging(values) { $1 }]]]
        }
        fake.on("GET \(root)/pulls?head=lib:orch/",[["number":5,"state":"open","base":["ref":"main"]]]); fake.on("GET \(root)/commits/",[[String:Any]]()); fake.on("GET \(path)/commits",[["sha":tip,"commit":["message":"커밋\n\n설명"]]])
        fake.on("POST /api/graphql",pull([thread("T1",false,[note("77","kim"),note(78,"me",true)]),thread("T2",true,[note(80,"kim")])]))
        var board = await load(lab,server); expect(board.error == nil && board.items.count == 1,board.error ?? "\(fake.lines)")
        expect(fake.server.requests.allSatisfy { $0.localizedCaseInsensitiveContains("authorization: bearer " + token) } && fake.writes.count == 1 && (fake.writes[0].body["variables"] as? NSDictionary) == ["owner":"lib","name":"app","number":5])
        var item = board.items[0]
        expect(item.id == "#5" && item.drift == nil && item.commits.map(\.title) == ["커밋"] && item.meta == ["main에 merge 요청","리뷰어 kim, lib-team"] && item.rows.map(\.state) == ["승인 필요","통과","아직 불가"] && item.approved == false && item.review.isEmpty && item.web != nil)
        expect(item.threads.map(\.id) == ["T1","IC1","T2"] && item.unresolved == 1 && item.threads[0].lines == [.init(number:1,text:"one"),.init(number:2,text:"two")] && item.threads[0].notes.map(\.who) == ["kim","나"] && !item.threads[1].canReply && item.threads[1].resolved == nil)

        func send(_ action:ReviewAction) async -> ReviewFailure? { await failure { try await server.send(action,to:item,project:"lib/app",token:token) } }
        fake.on("POST \(path)/comments/77/replies",["id":90],201); fake.on("POST /api/graphql",["data":["resolveReviewThread":["thread":["isResolved":true]]]]); fake.mark()
        var result = await send(.reply(item.threads[0],"답",resolve:nil)); expect(result == nil); fake.wrote("POST \(path)/comments/77/replies",["body":"답"])
        result = await send(.resolve(item.threads[0],true)); expect(result == nil && fake.writes[0].line == "POST /api/graphql" && (fake.writes[0].body["query"] as! String).contains("resolveReviewThread(input:{threadId:$id})") && (fake.writes[0].body["variables"] as? NSDictionary) == ["id":"T1"])
        // GraphQL은 권한이 없어도 200을 반환한다.
        fake.on("POST /api/graphql",["data":NSNull(),"errors":[["type":"FORBIDDEN","message":token]]]); fake.mark(); result = await send(.reply(item.threads[0],"답",resolve:true)); expect(result?.kind == .partial && fake.writes.count == 2)
        result = await send(.resolve(item.threads[0],true)); expect(result?.kind == .refused && result!.message.contains("권한"))
        fake.on("GET \(path)",["head":["sha":tip],"state":"open"]); fake.on("POST \(path)/reviews",["id":1]); fake.mark(); result = await send(.approve(true)); expect(result == nil); fake.wrote("POST \(path)/reviews",["commit_id":tip,"event":"APPROVE"])
        fake.on("GET \(path)",["head":["sha":"ffff"],"state":"open"]); result = await send(.approve(true)); expect(result?.kind == .stale && fake.writes.isEmpty)
        // 내가 승인한 PR, 내가 만든 PR, 여러 쪽의 스레드
        fake.on("POST /api/graphql",pull([],["latestOpinionatedReviews":["nodes":[["fullDatabaseId":901,"state":"APPROVED","author":user("me")]]],"reviewDecision":"APPROVED","mergeStateStatus":"CLEAN"])); board = await load(lab,server); item = board.items[0]; expect(item.approved == true && item.review == "901" && item.short == 0 && item.rows.map(\.state) == ["승인됨","통과","가능"])
        fake.on("PUT \(path)/reviews/901/dismissals",["id":901]); fake.mark(); result = await send(.approve(false)); expect(result == nil); fake.wrote("PUT \(path)/reviews/901/dismissals",["message":"승인 취소","event":"DISMISS"])
        fake.on("POST /api/graphql",pull([thread("T9",false,[note(1,"kim")])],["viewerDidAuthor":true],next:"C1")); fake.mark(); board = await load(lab,server); expect(board.items[0].approved == nil && board.items[0].threads.count == 6 && fake.writes.count == 5 && !board.items[0].limits.isEmpty && (fake.writes[1].body["variables"] as? NSDictionary)?["after"] as? String == "C1")
        fake.on("POST /api/graphql",["errors":[["type":"NOT_FOUND","message":token]]]); board = await load(lab,server); expect(board.error != nil && !board.error!.contains(token))
        print("GitHub 조회, 스레드, 답글, 해결, 승인, 승인 취소 통과")
    }

    /// 실패해도 요청은 한 번만 보내고, 등록되었는지 알 수 없는 경우를 구분한다.
    static func failures() async throws {
        let fake = try Fake(), elsewhere = try Fake(), server = Integration(name:"GitLab",address:fake.address); var item = ReviewItem(id:"!7",title:"",state:.open); item.number = 7; item.head = "abcd"
        let thread = ReviewThread(id:"a/../b?c",notes:[ReviewNote(id:"1",who:"a",date:nil,text:"",mine:false)],resolved:false), path = "/api/v4/projects/lib%2Fapp/merge_requests/7"
        func send(_ action:ReviewAction,_ target:Integration? = nil) async -> ReviewFailure? { fake.mark(); return await failure { try await (target ?? server).send(action,to:item,project:"lib/app",token:token,timeout:0.6) } }
        for (key,action) in [("POST",ReviewAction.reply(thread,"답",resolve:nil)),("PUT",.resolve(thread,true)),("POST",.approve(true))] {
            let cases: [(MockServer.Reply?,ReviewFailure.Kind?)] = [
                (nil,.unknown),(.init(status:0),.unknown),(.init(status:200,body:Data("<html>login</html>".utf8)),.unknown),(MockServer.json(["message":token],status:500),.unknown),(MockServer.json(["message":token],status:502),.unknown),
                (.init(status:307,headers:["Location: \(elsewhere.address)/stolen"]),.refused),(.init(status:302,headers:["Location: \(elsewhere.address)/stolen"]),.refused),(MockServer.json(["message":token],status:401),.refused),(MockServer.json(["message":token],status:403),.refused),
                (MockServer.json([:],status:404),.refused),(MockServer.json([:],status:400),.refused),(MockServer.json([:],status:429),.refused),(MockServer.json([:],status:409),.stale),(MockServer.json([:],status:201),nil)]
            for (reply,kind) in cases {
                fake.set(key + " /",reply); let result = await send(action)
                expect(result?.kind == kind && fake.writes.count == 1 && fake.lines.count == 1,"\(key) \(reply?.status ?? -1): \(String(describing:result)) \(fake.lines)")
            }
        }
        expect(elsewhere.server.requests.isEmpty)
        fake.set("POST /",MockServer.json([:])); _ = await send(.reply(thread,"답",resolve:nil)); expect(fake.writes[0].line == "POST \(path)/discussions/a%2F..%2Fb%3Fc/notes",fake.writes[0].line)
        // 연결하지 못한 요청은 전송되지 않은 것이 확실하다.
        let closed = Integration(name:"GitLab",address:"http://127.0.0.1:1"), result = await send(.approve(true),closed); expect(result?.kind == .refused)
        // 조회도 redirect를 따라가지 않는다.
        fake.set("GET /",.init(status:302,headers:["Location: \(elsewhere.address)/stolen"])); do { _ = try await server.read("/user",token:token); expect(false) } catch { expect(elsewhere.server.requests.isEmpty) }
        print("제한 시간, 연결 끊김, 권한 오류, redirect 차단, 재시도 없음 통과")
    }

    /// 비밀 값을 읽는 곳에서 n번째 호출을 멈춰 둔다.
    actor Gate {
        var waiting: CheckedContinuation<Void,Never>?, count = 0
        var held: Bool { waiting != nil }
        func arm(_ n:Int = 1) { count = n }
        func pass() async { guard count > 0 else { return }; count -= 1; if count == 0 { await withCheckedContinuation { waiting = $0 } } }
        func open() { waiting?.resume(); waiting = nil }
        nonisolated func wait() async { while !(await held) { await Task.yield() } }
    }
    static func store() async throws {
        let fake = try Fake(), server = Integration(name:"GitLab",address:fake.address); var lab = try Lab(); lab.config.repository = RepositoryLink(integration:server.id,project:"lib/app")
        let tip = lab.commit(lab.folder,"a.txt","a\n","커밋"), path = "/api/v4/projects/lib%2Fapp/merge_requests/7", id = lab.story.workID!
        func title(_ text:String,_ head:String? = nil) { fake.on("GET \(path)",["iid":7,"title":text,"state":"opened","target_branch":"main","sha":head ?? tip]) }
        func notes(_ list:[(Int,String)]) { fake.on("GET \(path)/discussions",[["id":"d1","notes":list.enumerated().map { ["id":$0.offset,"author":["id":$0.element.0],"body":$0.element.1,"resolvable":true,"resolved":false] }]]) }
        fake.on("GET /api/v4/user",["id":1]); fake.on("GET /api/v4/projects/lib%2Fapp/merge_requests?source_branch=",[["iid":7,"state":"opened"]]); fake.on("GET \(path)/commits",[["id":tip]]); title("첫 제목"); notes([(2,"질문")])
        // 첫 번째 확인만 비밀 값을 읽는 곳에서 멈춰 두었다가 나중에 진행시킨다.
        let gate = Gate(), store = ReviewStore(timeout:0.6) { _ in await gate.pass(); return token }
        func check() async { await store.check(lab.story,config:lab.config,integrations:[server]) }
        func basis() -> ReviewBoard.Basis { .init(lab.story,lab.config,[server]) }
        expect(store.due(lab.story,basis())); await gate.arm(); let late = Task { await check() }
        await gate.wait()
        expect(!store.due(lab.story,basis()) && store.runs[id] != nil)
        await check(); expect(store.boards[id]?.items.first?.title == "첫 제목" && store.runs[id] == nil && !store.due(lab.story,basis()))
        title("늦은 제목"); await gate.open(); await late.value; expect(store.boards[id]?.items.first?.title == "첫 제목" && store.boards.count == 1)
        var moved = lab.story; moved.mergeCheck = MergeCheck(state:.partial,target:"main",merged:1,total:2); expect(store.due(moved,.init(moved,lab.config,[server])))

        // 고르거나 입력하기만 해서는 아무것도 보내지 않는다.
        var item = store.boards[id]!.items[0], key = ReviewStore.key(id,item,"d1"); let thread = item.threads[0]
        fake.mark(); store.drafts[key] = ReviewDraft(text:"답글"); store.picks[ReviewStore.pick(id,item)] = ["Code-Review":1]; expect(fake.lines.isEmpty)
        func reply() async { await store.send(.reply(thread,"답글",resolve:nil),key:key,item:item,from:store.boards[id]?.source,story:id) { await check() } }
        // 실패하면 작성한 글이 남고, 거절된 경우에는 다시 보낼 수 있다.
        fake.on("POST \(path)/discussions/d1/notes",[:],403); await reply(); expect(store.notices[key]?.kind == .refused && store.drafts[key]?.text == "답글" && store.sending == nil && fake.lines.count == 1)
        // 같은 MR과 스레드라도 다른 스토리에는 작성 중인 글과 전송 결과가 표시되지 않는다.
        let elsewhere = ReviewStore.key(UUID(),item,"d1"); expect(store.drafts[elsewhere] == nil && store.notices[elsewhere] == nil && store.picks[ReviewStore.pick(UUID(),item)] == nil)
        // 응답이 없으면 다시 조회하기 전에는 보내지 않는다. 조회해서 등록된 것을 확인하면 작성란을 비운다.
        fake.set("POST \(path)/discussions/d1/notes",nil); fake.mark(); await reply(); await reply(); expect(store.notices[key]?.kind == .unknown && store.drafts[key]?.text == "답글" && fake.writes.count == 1)
        store.dismiss(key); expect(store.notices[key]?.kind == .unknown); store.drafts[key] = ReviewDraft(text:" 답글\n")
        fake.on("GET \(path)",[:],500); await check(); expect(store.boards[id]?.error != nil && store.boards[id]?.items.first?.title == "첫 제목" && store.notices[key]?.kind == .unknown); fake.mark(); await reply(); expect(fake.lines.isEmpty)
        title("첫 제목"); await check(); expect(store.notices[key] == nil && store.drafts[key] != nil)
        fake.set("POST \(path)/discussions/d1/notes",.init(status:0)); await reply(); notes([(2,"질문"),(1,"답글")]); await check(); expect(store.notices[key] == nil && store.drafts[key] == nil && store.boards[id]?.items[0].threads[0].notes.count == 2)
        // 전송하면 진행 중이던 확인을 버리고 다시 조회한다. 전송하는 동안에는 다른 내용을 보내지 않는다.
        fake.on("POST \(path)/discussions/d1/notes",["id":9],201); store.drafts[key] = ReviewDraft(text:"답글"); await gate.arm(); let old = Task { await check() }; await gate.wait()
        title("새 제목"); fake.mark(); await reply(); expect(store.drafts[key] == nil && store.notices.isEmpty && store.boards[id]?.items[0].title == "새 제목" && fake.writes.count == 1); title("늦은 제목"); await gate.open(); await old.value; expect(store.boards[id]?.items[0].title == "새 제목")
        await gate.arm(); let first = Task { await reply() }; await gate.wait()
        fake.mark(); expect(store.sending == key && !store.due(lab.story,basis())); await store.send(.approve(true),key:"x",item:item,from:store.boards[id]?.source,story:id) {}; expect(fake.lines.isEmpty); await gate.open(); await first.value; expect(store.sending == nil && fake.writes.count == 1)
        // 승인하기 전에 새 커밋이 올라오면 알리고 다시 조회한다. 전에 고른 점수는 새 커밋에 쓰지 않는다.
        fake.on("POST \(path)/approve",[:],409); title("새 커밋","ffff"); key = ReviewStore.key(id,item,"approval"); await store.send(.approve(true),key:key,item:item,from:store.boards[id]?.source,story:id) { await check() }
        expect(store.notices[key]?.kind == .stale && store.boards[id]?.items[0].head == "ffff" && store.picks[ReviewStore.pick(id,item)] != nil); item = store.boards[id]!.items[0]; expect(store.picks[ReviewStore.pick(id,item)] == nil); await check(); expect(store.notices.isEmpty)
        // 연동이 바뀐 뒤 실패하면 다른 서버에서 받은 내용을 남기지 않는다.
        var next = server; next.address = "http://127.0.0.1:1"; await store.check(lab.story,config:lab.config,integrations:[next]); expect(store.boards[id]?.error != nil && store.boards[id]?.date == nil && store.boards[id]?.items.allSatisfy { $0.number == 0 } == true)
        print("늦게 도착한 응답, 전송 잠금, 실패한 글 유지, 다시 조회, 새 패치 세트 통과")
    }

    /// 검토에서 찾은 문제
    static func regressions() async throws {
        let fake = try Fake(), server = Integration(name:"GitLab",address:fake.address); var lab = try Lab(); lab.config.repository = RepositoryLink(integration:server.id,project:"lib/app")
        let tip = lab.commit(lab.folder,"a.txt","a\n","커밋"), root = "/api/v4/projects/lib%2Fapp/merge_requests", path = root + "/7", id = lab.story.workID!
        func notes(_ list:[(Int,String)],_ done:Bool = false,_ number:Int = 7) { fake.on("GET \(root)/\(number)/discussions",list.isEmpty ? [] : [["id":"d1","notes":list.enumerated().map { ["id":$0.offset,"author":["id":$0.element.0],"body":$0.element.1,"resolvable":true,"resolved":done] }]]) }
        func requests(_ numbers:[Int]) { fake.on("GET \(root)?source_branch=",numbers.map { ["iid":$0,"state":"opened"] }); for n in numbers { fake.on("GET \(root)/\(n)",["iid":n,"title":"MR \(n)","state":"opened","target_branch":"main","sha":tip]); fake.on("GET \(root)/\(n)/commits",[["id":tip]]) } }
        fake.on("GET /api/v4/user",["id":1]); requests([7]); notes([(2,"질문")])
        let gate = Gate(), store = ReviewStore(timeout:0.6) { _ in await gate.pass(); return token }
        func check() async { await store.check(lab.story,config:lab.config,integrations:[server]) }
        var item: ReviewItem { store.boards[id]!.items.first { $0.id == "!7" }! }
        var thread: ReviewThread { item.threads[0] }
        await check(); let key = ReviewStore.key(id,item,"d1"), source = store.boards[id]!.source
        func send(_ action:ReviewAction,_ recheck:() async -> Void) async { await store.send(action,key:key,item:item,from:source,story:id,recheck:recheck) }
        fake.on("POST \(path)/discussions/d1/notes",["id":9],201); fake.on("PUT \(path)/discussions/d1",["id":"d1"])

        // 1. 답글을 쓰는 동안 다른 사람이 먼저 해결했으면 답글만 보내고, 다시 미해결로 바꾸지 않는다.
        store.drafts[key] = ReviewDraft(text:"고쳤습니다",resolve:true); expect(store.drafts[key]!.target(thread) == true)
        notes([(2,"질문"),(2,"확인했어요")],true); await check(); expect(thread.resolved == true && store.drafts[key]!.target(thread) == nil)
        fake.mark(); await send(.reply(thread,"고쳤습니다",resolve:store.drafts[key]!.target(thread))) {}; fake.wrote("POST \(path)/discussions/d1/notes",["body":"고쳤습니다"])
        store.drafts[key] = ReviewDraft(text:"아직입니다",resolve:false); expect(store.drafts[key]!.target(thread) == false); notes([(2,"질문")]); await check(); expect(store.drafts[key]!.target(thread) == nil); store.dismiss(key)
        var plain = thread; plain.resolved = nil; expect(ReviewDraft(resolve:true).target(plain) == nil); plain = thread; plain.canResolve = false; expect(ReviewDraft(resolve:true).target(plain) == nil)

        // 2. 다시 조회했을 때 먼저 보여 줄 다른 MR이 생겨도 보고 있던 MR을 유지한다. 목록에서 없어졌을 때만 다시 고른다.
        expect(store.chosen[id] == "!7"); notes([]); requests([7,8]); notes([(2,"새 질문")],false,8); await check(); expect(store.boards[id]!.items.count == 2 && store.chosen[id] == "!7")
        fake.on("GET \(root)?source_branch=",[:],500); await check(); expect(store.boards[id]?.error != nil && store.chosen[id] == "!7")
        requests([8]); fake.on("GET /api/v4/projects/lib%2Fapp/repository/commits/",[[String:Any]]()); await check(); expect(store.chosen[id] == "!8"); requests([7]); notes([(2,"질문")]); await check(); expect(store.chosen[id] == "!7")

        // 3. 전송 뒤의 조회가 끝나기 전에는 다른 확인이 그 조회를 대신하지 않고, 같은 내용을 다시 보내지 않는다.
        fake.mark(); await gate.arm(2); let one = Task { await send(.resolve(thread,true)) { await check() } }; await gate.wait(); notes([(2,"질문")],true)
        let run = store.runs[id]; await check(); await send(.resolve(thread,true)) {}; expect(run != nil && store.runs[id] == run && store.sending == key && fake.writes.count == 1 && fake.lines.count == 1)
        await gate.open(); await one.value; expect(store.sending == nil && store.runs[id] == nil && thread.resolved == true && fake.writes.count == 1)
        // 거절된 전송 때문에 미룬 확인은 전송이 끝난 뒤에 실행한다. 스토리가 삭제돼 다시 조회하지 못해도 전송이 끝난다.
        fake.on("PUT \(path)/discussions/d1",[:],403); notes([(2,"질문")]); await gate.arm(); let two = Task { await send(.resolve(thread,false)) { await check() } }; await gate.wait()
        // 전송하는 동안 자동 확인을 미루는 것은 그 스토리뿐이다. 다른 스토리로 옮기면 바로 확인한다.
        var moved = lab.story; moved.mergeCheck = MergeCheck(state:.partial,target:"main",merged:1,total:2); expect(!store.due(moved,.init(moved,lab.config,[server])))
        moved.workID = UUID(); expect(store.sending == key && store.due(moved,.init(moved,lab.config,[server])))
        await check(); expect(store.runs[id] == nil && thread.resolved == true)
        await gate.open(); await two.value; expect(store.notices[key]?.kind == .refused && thread.resolved == false && store.sending == nil)
        fake.on("PUT \(path)/discussions/d1",["id":"d1"]); await send(.resolve(thread,true)) {}; expect(store.sending == nil && store.runs[id] == nil)

        // 4. 예전에 남긴 같은 글은 새로 등록된 답글로 보지 않는다. 표시할 때 자르는 긴 답글도 등록된 것을 확인한다.
        let long = String(repeating:"가",count:ReviewText.note + 100); fake.set("POST \(path)/discussions/d1/notes",.init(status:0))
        notes([(2,"질문"),(1,"수정했습니다."),(2,"아직 남았어요")]); await check()
        for (text,after,left) in [("수정했습니다.",[(2,"질문"),(1,"수정했습니다."),(2,"아직 남았어요")],true),("수정했습니다.",[(2,"질문"),(1,"수정했습니다."),(2,"아직 남았어요"),(1,"수정했습니다.")],false),(long,[(2,"질문"),(1,"수정했습니다."),(2,"아직 남았어요"),(1,"수정했습니다."),(1,long)],false)] {
            store.drafts[key] = ReviewDraft(text:text); await send(.reply(thread,text,resolve:nil)) {}; expect(store.notices[key]?.kind == .unknown)
            notes(after); await check(); expect(store.notices[key] == nil && (store.drafts[key] != nil) == left,"\(text.prefix(10)) \(after.count)")
        }

        // 답글을 쓰는 동안 해결된 스레드가 있을 때만 해결된 코멘트를 펼친다. 등록이 확인됐거나 merge되어 작성란이 없으면 펼치지 않는다.
        func opens(_ list:[(Int,String)]) async -> Bool { store.expanded = []; notes(list,true); await check(); expect(thread.resolved == true); return store.expanded.contains(id) }
        let asked = [(2,"질문")]; expect(store.drafts[key] == nil); var shown = await opens(asked); expect(!shown)
        notes(asked); await check(); store.drafts[key] = ReviewDraft(text:"고쳤습니다"); expect(!store.expanded.contains(id)); shown = await opens(asked); expect(shown && store.drafts[key]?.text == "고쳤습니다")
        notes(asked); await check(); await send(.reply(thread,"고쳤습니다",resolve:nil)) {}; expect(store.notices[key]?.kind == .unknown); shown = await opens(asked + [(1,"고쳤습니다")]); expect(!shown && store.drafts[key] == nil)
        store.drafts[key] = ReviewDraft(text:"고쳤습니다"); fake.on("GET \(path)",["iid":7,"title":"MR 7","state":"merged","target_branch":"main","sha":tip]); shown = await opens(asked); expect(!shown && item.state == .merged); store.dismiss(key); requests([7]); await check()

        // 등록 여부를 모르는 동안 연동의 이름만 바꿔도 등록된 답글을 알아본다.
        var renamed = server; renamed.name = "새 이름"; notes(asked); await check(); store.drafts[key] = ReviewDraft(text:"고쳤습니다"); await send(.reply(thread,"고쳤습니다",resolve:nil)) {}; expect(store.notices[key]?.kind == .unknown)
        notes(asked + [(1,"고쳤습니다")]); await store.check(lab.story,config:lab.config,integrations:[renamed]); expect(store.boards[id]?.error == nil && store.notices[key] == nil && store.drafts[key] == nil)

        // 5. 연결하는 중에 TLS가 실패하면 전송되지 않았다고 확정하지 않는다.
        let settings = NWParameters.tcp; settings.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any); let listener = try NWListener(using:settings)
        listener.newConnectionHandler = { $0.start(queue:.global()); $0.send(content:Data("HTTP/1.1 400 X\r\n\r\n".utf8),completion:.contentProcessed { _ in }) }
        listener.start(queue:.global()); while listener.port?.rawValue ?? 0 == 0 { await Task.yield() }
        let broken = Integration(name:"GitLab",address:"https://127.0.0.1:\(listener.port!.rawValue)"), result = await failure { try await broken.send(.approve(true),to:item,project:"lib/app",token:token,timeout:3) }; expect(result?.kind == .unknown,"\(String(describing:result))"); listener.cancel()

        // 6. 버튼을 누른 화면과 지금 자료의 서버가 다르면 어느 쪽에도 보내지 않고 이유를 알린다.
        let other = try Fake(), next = Integration(name:"GitLab2",address:other.address), old = item; other.on("GET /api/v4/user",["id":1]); other.on("GET \(root)?source_branch=",[[String:Any]]()); other.on("GET /api/v4/projects/lib%2Fapp/repository/commits/",[[String:Any]]())
        lab.config.repository = RepositoryLink(integration:next.id,project:"lib/app"); await store.check(lab.story,config:lab.config,integrations:[next]); expect(store.boards[id]?.error == nil); fake.mark(); other.mark()
        await store.send(.approve(true),key:"k",item:old,from:source,story:id) {}; expect(fake.lines.isEmpty && other.lines.isEmpty && store.notices["\(id)/"]?.kind == .stale && store.sending == nil)
        print("검토에서 찾은 문제 9건의 회귀 검사 통과")
    }
}
#endif
