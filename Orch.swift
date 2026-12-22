import SwiftUI
let purple = Color(red:0.38,green:0.32,blue:0.88)
let ink = Color(red:0.13,green:0.15,blue:0.23)
let mist = Color(red:0.965,green:0.969,blue:0.983)
let green = Color(red:0.05,green:0.55,blue:0.41)
let key = "orch.demo.features.v1"
let gatesKey = "orch.gates.v1", sourceStartKey = "orch.env.sourceStart"
func savedGates(_ value:Any?) -> [Bool] { (value as? [Bool]).flatMap { $0.count == 3 ? $0 : nil } ?? [true,true,true] }
}
func startFolder(_ saved:String?, home:String) -> String {
    let path = ((saved ?? "") as NSString).expandingTildeInPath; var folder: ObjCBool = false
    return path.hasPrefix("/") && FileManager.default.fileExists(atPath:path,isDirectory:&folder) && folder.boolValue ? path : home
}
func pill(_ str:String,_ color:Color) -> some View {
    Text(str).font(.system(size:11,weight:.semibold)).foregroundStyle(color).padding(.horizontal,9).padding(.vertical,4).background(color.opacity(0.1),in:Capsule())
}
#if !CHECK
@main enum OrchEntry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.count == 3 && args[1] == "--orch-worker" { AnalysisJob.worker(args[2]); return }
        Orch.main()
    }
}
struct Orch: App {
    var body: some Scene {
        Window("Orch", id:"main") { Workspace().preferredColorScheme(.light).tint(purple) }
            .defaultSize(width:1180,height:810).windowStyle(.hiddenTitleBar)
    }
}
#endif
struct Workspace: View {
    private static let whale = Bundle.main.url(forResource:"Orch",withExtension:"icns").flatMap { NSImage(contentsOf:$0) }
    @State var paneError = ""
    @State var settingsProject = ""
    @State var editIndex = 0
    @State var cause = 0
    @State var items = restore([Feature].self,key:key).value ?? []
    @State var index = 0
    @State var selected = 1
    @State var tab = 0
    @State var modal = ""
    @State var note = ""
    @State var stage = DiagramState()
    @State var pair = 0
    var body: some View {
        HStack(spacing:0) {
            sidebar.frame(width:224).background(mist)
            Divider()
                VStack(spacing:16) {
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
            VStack(spacing:0) {
                HStack {
                        Button("버전 비교") { show("버전 비교") }
                        Button("변경 파일과 Diff") { show("변경 내역") }.disabled(f.workPath == nil)
                        Button("실행 기록과 사용량") { show("실행 기록") }
                    ExportButton(f:f)
                    Button { show("설정") } label: { Label("설정",systemImage:"gearshape") }
                }.padding(.horizontal,26).frame(height:54)
                Divider()
                ScrollView {
                        VStack(alignment:.leading,spacing:16) {
                        HStack {
                            Text("0\(selected+1)").font(.headline).foregroundStyle(purple)
                            Text(stages[selected]).font(.title2.bold()); Spacer()
                            if selected == 0 {
                        }
                        VStack(alignment:.leading,spacing:14) {
                            if let error = f.docsError { Text("문서 갱신 실패 · " + error).foregroundStyle(.red) }
                        }
                    }.padding(26)
                }
            }.background(Color.white)
            }
        .disabled(modal == "프로젝트 설정")
        .overlay {
            if modal == "프로젝트 설정" {
                ZStack { ink.opacity(0.26).ignoresSafeArea(); projectManager }
            }
        }
        .sheet(isPresented:Binding(get:{ !modal.isEmpty && modal != "프로젝트 설정" },set:{ if !$0 && modal != "프로젝트 설정" { modal = "" } })) {
            if modal == "설정" {
            } else if modal == "변경 내역" { changesView
            } else if modal == "버전 비교" { versionView
            } else if modal == "실행 기록" { activityView
                }
            } else if modal == "설계 편집" {
                PlanEditor(plan:f.plans[editIndex],stage:f.step) { updated in
                    save(); syncDocuments(index); modal = ""
                }
            } else if modal == "요구사항 변경 검토" { amendmentReview
            } else if modal == "요구사항 작성" {
            } else { sheet }
        }
        .onAppear {
            if let whale = Self.whale { NSApplication.shared.applicationIconImage = whale }
            for i in items.indices {
                items[i].restoreProgress()
                items[i].recoverTestFiles(); items[i].restoreProgress()
            }
            save()
            focus(index)
        }
        .task {
            do { try await AgentPanes.shared.prepare() } catch { paneError = error.localizedDescription }
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(2)) } catch { return }
                    advance(i)
                }
            }
        }
    }
    func badge(_ str:String,_ color:Color) -> some View { pill(str,color) }
    var sidebar: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:9) {
                if let whale = Self.whale {
                    Image(nsImage:whale).resizable().frame(width:36,height:36)
                        .padding(.horizontal,-3).accessibilityHidden(true)
                }
                Text("Orch").font(.title.bold())
            }.padding(.top,16)
            Divider()
            HStack { Text("프로젝트").font(.caption.bold()).foregroundStyle(.secondary); Spacer()
                Button { settingsProject = ""; show("프로젝트 설정") } label: { Image(systemName:"folder.badge.plus") }.buttonStyle(.plain).help("프로젝트 추가")
            }
            ScrollView {
                VStack(alignment:.leading,spacing:5) {
                    ForEach(projects,id:\.self) { p in
                        HStack {
                            Button { settingsProject = p; show("프로젝트 설정") } label: { Image(systemName:"gearshape") }
                                .buttonStyle(.plain).help("\(p) 프로젝트 설정 · 소스 폴더")
                    }
                }
            }
            Divider()
            Button { showAgents = true } label: {
                    .padding(9).background(showAgents ? purple.opacity(0.11) : .clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.padding(16)
    }
    var footer: some View {
        HStack {
                    if let error = f.amendmentError { Text(error).foregroundStyle(.red).lineLimit(2).help(error) }
                    if f.proposal != nil { Button("변경 검토") { show("요구사항 변경 검토") } }
                }
                Button("현재 단계로 돌아가기") { focus(index) }
                testControls
                analysisControls
            } else if f.waiting {
                let blocker = f.blocker
                    Button { tab = 6 } label: {
                        Label(blocker + "  ›",systemImage:"exclamationmark.circle")
                    }.buttonStyle(.plain).foregroundStyle(amber)
                } else if f.step == 0 && f.activeRequirements.count < f.allRequirements.count {
                    Button { tab = 1 } label: {
                    }.buttonStyle(.plain).foregroundStyle(amber)
                Spacer()
            else { stageFooter }
        }.controlSize(.large)
    }
    var sheet: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(modal).font(.title2.bold())
            if modal == "설계와 테스트 비교" {
                ScrollView { HStack(alignment:.top,spacing:20) {
                    VStack(alignment:.leading,spacing:16) {
                    }.frame(width:350,alignment:.leading)
                    Divider()
                    VStack(alignment:.leading,spacing:16) {
                        Text(stages[6-pair]).font(.headline)
                        checkList(6-pair,editable:false)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.textSelection(.enabled).controlSize(.regular).fixedSize(horizontal:false,vertical:true) }.frame(height:380)
            }
            if modal == "실패 원인" { failureForm }
            if modal == "검증 요약" {
                ForEach(4...6,id:\.self) { level in row(stages[level],f.progress(level)) }
                row("품질 검사",f.unitEvidence ?? "기록 없음")
                row("보류 중", "\(f.deferred?.filter { f.answers?[$0] == nil }.count ?? 0)건")
                ExportButton(f:f)
            }
            if modal == "수정 요청" {
            } else if modal == "요구사항 추가" {
                Text("추가 요청만 분석해 변경 내용을 보여 줍니다. 확인 전에는 기존 요구사항과 진행 상태가 바뀌지 않습니다.")
                if Analyst.current(0) == nil { Text("요구사항 담당 에이전트를 먼저 설정해 주세요.").foregroundStyle(amber) }
            HStack { Spacer(); Button("닫기") { modal = "" }.keyboardShortcut(.cancelAction)
                if !["설계와 테스트 비교","검증 요약"].contains(modal) {
                }
            }
    }
    var invalid: Bool {
    }
    func apply() {
        switch modal {
        case "실패 원인":
            startAnalysis(index)
        case "요구사항 추가":
            // Keep the request only when the analysis job can start; startAnalysis drops it if no agent is set.
            items[index].amendments = (items[index].amendments ?? []) + [note.trimmingCharacters(in:.whitespacesAndNewlines)]
            startAnalysis(index,stage:0)
        default: break
        }
        save(); modal = ""
    }
}
extension View {
    func panel() -> some View { background(.white,in:RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(ink.opacity(0.12))) }
}
