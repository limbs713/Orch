import SwiftUI

struct NewFeature: View {
    @Environment(\.dismiss) private var dismiss
    @State var project: String
    let number: Int
    let create: (Feature) -> Void
    @State private var gates = savedGates(UserDefaults.standard.array(forKey:gatesKey))
    @State private var fromTicket = false
    @State private var manual = RequirementDraft()
    @State private var imported = RequirementDraft()
    @State private var address = ""
    @State private var request: URL?
    @State private var message = ""
    @State private var challenge: Ticket.LoginRequired?
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        let draft = fromTicket ? $imported : $manual
        let result = draft.wrappedValue.feature(project:project, number:number, gates:gates)
        VStack(alignment:.leading,spacing:14) {
            if fromTicket {
                HStack {
                    else if imported.source != nil || challenge != nil {
                        Button("다른 티켓 선택") {
                            imported = RequirementDraft(); address = ""; challenge = nil
                            username = ""; password = ""; message = ""
                        }
                    } else {
                        Button("가져오기") {
                            message = ""
                            request = RequirementDraft.ticketURL(address)
                            if request == nil { message = "http:// 또는 https://로 시작하는 티켓 주소를 입력해 주세요." }
                        }
                    }
                }
                if let challenge {
                    Text("\(challenge.origin) 로그인").font(.headline)
                    HStack {
                        Button("로그인하고 가져오기") {
                            message = ""; request = RequirementDraft.ticketURL(address)
                        }.disabled(username.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || password.isEmpty)
                    }.disabled(request != nil)
                    Text("로그인에 성공하면 이 사이트의 계정 정보를 Mac 키체인에 저장하고 다음부터 자동으로 로그인합니다.").font(.callout).foregroundStyle(.secondary)
                }
                if !message.isEmpty { Text(message).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
                else if challenge != nil { EmptyView() }
                else { Text("티켓에서 가져온 제목과 내용을 확인하세요. 여기서 수정해도 원본은 바뀌지 않습니다.").foregroundStyle(.secondary) }
            }
            if !fromTicket || imported.source != nil {
                Text("요구사항").font(.headline)
            }
            Divider()
            Text("직접 승인할 단계").font(.headline)
            HStack {
                Text("선택하지 않은 단계는 자동으로 진행됩니다.").font(.callout).foregroundStyle(.secondary)
                Spacer(); Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        .task(id:request) {
            guard let url = request else { return }
            do {
                let login = challenge == nil ? nil : Login(username:username,password:password)
                password = ""
                let ticket = try await Ticket.read(url, login:login)
                guard !Task.isCancelled else { return }
                challenge = nil; username = ""
                imported = RequirementDraft(title:ticket.title,text:ticket.body,source:url)
            } catch let required as Ticket.LoginRequired {
                challenge = required
                message = required.rejected ? "로그인하지 못했습니다. 아이디와 비밀번호를 확인해 주세요." : ""
            } catch { message = error.localizedDescription }
            request = nil
        }
    }
}
