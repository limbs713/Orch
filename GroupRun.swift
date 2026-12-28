import Foundation

extension Feature {
    /// 수정 잠금을 가진 기능
    var builder: UUID? { grouped ? groups?.first { $0.work != nil }?.id : nil }
    /// 구현을 기다리는 이유. 예: "구현 순서 대기 · ‘조회’ 다음"
    /// 수정 잠금을 잡는다. 다른 기능이 가지고 있으면 false를 돌려준다.
    /// 고친 파일(touched)을 기능에 옮기고 잠금(work)을 지운다.
}
extension Workspace {
    /// 기능을 태스크로 합친 뒤에 할 일
    func afterMerge(_ i:Int) { if items[i].step <= 3 { startAnalysis(i) } }
}

#if AUTOMATION_CHECK
#endif
