import Foundation

/// 있으면 이 기능이 수정 잠금을 가진 것이다. 단위 테스트를 통과하거나 남긴 변경이 없을 때만 지운다. 나중에 추가하는 값은 옵셔널이어야 한다.
struct GroupWork: Codable {
    var since: Date?                  // 잠금을 잡은 시각
    var start: String?                // 첫 작업 직전의 커밋(ref로 고정)
    var changes: [Command.Change]?    // 끝난 작업들의 변경 기록, 실행 순서
    var touched: [String]?            // 에이전트가 고친 경로
    var unrecorded: Bool?             // 변경 기록이 없는 작업이 있었는지
}
/// 보관한 결과. clean이 아니면 잠금을 풀지 않는다.
struct Shelved { let commit:String, clean:Bool, text:String }
extension Worktree {
    static func shelve(_ root:URL,_ work:GroupWork,ref:String) throws -> Shelved { throw PaneError("아직 보관할 수 없습니다.") }
    /// 충돌하면 아무것도 바꾸지 않고 false를 돌려준다.
    static func unshelve(_ root:URL,start:String,shelf:String) throws -> Bool { false }
}

#if WORKTREE_CHECK
enum ShelfCheck { static func run() throws {} }
#endif
