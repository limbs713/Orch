import SwiftUI

struct NewFeature: View {
    @Environment(\.dismiss) private var dismiss
    @State var project: String
    let number: Int
    /// 상위 폴더에 새로 추가한 저장소를 프로젝트에 포함하고, 문서가 없는 저장소를 분석한다.
    let refreshFolders: (String) async -> Void
    let openSettings: (String) -> Void
    let create: (Feature) -> Void
    /// 연결된 소스 폴더가 없을 때의 안내. 설정을 읽어야 하므로 프로젝트 이름이 바뀔 때만 구한다.
    @State private var sourceNotice: String?
    /// 저장소별 태스크로 나누는 프로젝트의 안내. sourceNotice와 같은 때에 구한다.
    @State var splitNotice: (text:String,names:String)?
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

    private var projectName: String { project.trimmingCharacters(in:.whitespacesAndNewlines) }
    var body: some View {
        let draft = fromTicket ? $imported : $manual
        let result = draft.wrappedValue.feature(project:project, number:number, gates:gates)
        VStack(alignment:.leading,spacing:14) {
            Text("새 스토리").font(.title2.bold())
            OrchInput(hint:"프로젝트 이름",text:$project)
            if let sourceNotice {
                HStack(spacing:12) {
                    // 설정 화면을 열면 이 화면이 닫혀서 입력한 내용이 사라진다.
                    let typed = [manual.title,manual.text,imported.title,imported.text,address].contains { !$0.isEmpty }
                    Text(sourceNotice + (typed ? " 설정으로 이동하면 지금 입력한 내용은 저장되지 않습니다." : "")).font(.callout).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:0)
                    Button("프로젝트 설정") { openSettings(projectName) }.fixedSize()
                }.padding(12).background(mist,in:RoundedRectangle(cornerRadius:9))
            }
            if let splitNotice {
                // 저장소의 이름은 고르는 항목처럼 보이지 않게 글자로만 보여 준다.
                VStack(alignment:.leading,spacing:6) {
                    Text(splitNotice.text).font(.callout).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                    Text(splitNotice.names).font(.caption).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal:false,vertical:true).help(splitNotice.names)
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(mist,in:RoundedRectangle(cornerRadius:9))
            }
            OrchSegment(selection:$fromTicket,options:[(false,"직접 입력"),(true,"티켓 URL")]).accessibilityLabel("요구사항 입력 방식")
            if fromTicket {
                HStack {
                    OrchInput(hint:"https://…",text:$address).disabled(request != nil || imported.source != nil || challenge != nil)
                    if request != nil { ProgressView().progressViewStyle(OrchSpinner()); Text("읽는 중…") }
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
                        OrchInput(hint:"아이디 또는 이메일", text:$username)
                        OrchInput(hint:"비밀번호", text:$password, secure:true)
                        Button("로그인하고 가져오기") {
                            message = ""; request = RequirementDraft.ticketURL(address)
                        }.disabled(username.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || password.isEmpty)
                    }.disabled(request != nil)
                    Text("로그인에 성공하면 이 사이트의 계정 정보를 Mac 키체인에 저장하고 다음부터 자동으로 로그인합니다.").font(.callout).foregroundStyle(.secondary)
                }
                if !message.isEmpty { Text(message).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
                else if challenge != nil { EmptyView() }
                else if imported.source == nil { Text("ego lite에 로그인한 계정으로 티켓을 읽습니다. ego lite는 Chrome과 로그인을 따로 저장하므로 사이트마다 처음 한 번은 로그인해야 합니다.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
                else { Text("티켓에서 가져온 제목과 내용을 확인하세요. 여기서 수정해도 원본은 바뀌지 않습니다.").foregroundStyle(.secondary) }
            }
            if !fromTicket || imported.source != nil {
                OrchInput(hint:"스토리 이름",text:draft.title)
                OrchSegment(selection:Binding(get:{ draft.wrappedValue.isModification ?? false },set:{ draft.wrappedValue.isModification = $0 }),options:[(false,"신규 기능"),(true,"기존 기능 수정")]).accessibilityLabel("요구사항 유형")
                Text("요구사항").font(.headline)
                OrchInput(hint:"요구사항을 입력하거나 붙여넣으세요.",text:draft.text,axis:.vertical,lineLimit:8...8)
            }
            Divider()
            Text("직접 승인할 단계").font(.headline)
            HStack(spacing:20) { ForEach(0..<3,id:\.self) { i in Toggle(stages[i],isOn:$gates[i]).toggleStyle(OrchToggle()).fixedSize() } }
            HStack {
                Text("선택하지 않은 단계는 자동으로 진행됩니다.").font(.callout).foregroundStyle(.secondary)
                Spacer(); Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(Analyst.current() == nil ? "생성" : splitNotice == nil ? "생성 후 분석" : "생성 후 태스크 나누기") { if let result { create(result) } }.buttonStyle(OrchButton(.primary)).disabled(result == nil)
            }
        }.padding(24).frame(width:590).buttonStyle(OrchButton())
        .task(id:projectName) {
            await refreshFolders(projectName)
            if !Task.isCancelled {
                let config = ProjectConfig.load(projectName)
                sourceNotice = projectName.isEmpty ? nil : Feature.sourceNotice(folder:nil,in:config); splitNotice = config.splitNotice
            }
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
