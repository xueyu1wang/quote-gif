import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct RootView: View {
    @ObservedObject var studio: Studio
    @ViewState private var dropping = false
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:11) {
                Button { studio.home() } label: { Mark() }.buttonStyle(.plain).disabled(studio.working).help("返回首页")
                Text("拾句").font(.system(size:20,weight:.bold))
                Divider().frame(height:19).padding(.horizontal,4)
                if let url = studio.source {
                    Text(url.lastPathComponent).font(.system(size:14,weight:.medium)).lineLimit(1).truncationMode(.middle)
                    if let project = studio.project {
                        Text(project.analysis.movie.duration.clock).monospacedDigit().font(.caption).foregroundStyle(Color.soft)
                    }
                } else { Text("视频转 GIF").font(.system(size:14)).foregroundStyle(Color.soft) }
                Spacer()
                if let project = studio.project, !studio.working {
                    Button { studio.reveal() } label: { Image(systemName:"folder") }.buttonStyle(TextAction()).help("打开输出文件夹")
                    Menu {
                        Button("重新分析") { studio.load(project.url,fresh:true) }
                        if !studio.taste.votes.isEmpty {
                            Toggle("新分析使用本机偏好",isOn:$studio.taste.enabled)
                            Button("清空本机偏好") { studio.resetTaste() }
                        }
                        Button("返回首页") { studio.home() }
                    } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton)
                        .menuIndicator(.hidden).frame(width:26).help("更多选项")
                    Button { studio.choose() } label: { Label("换个视频",systemImage:"plus") }
                        .buttonStyle(ActionStyle(light:true))
                } else {
                    Label("本机处理",systemImage:"lock.fill").font(.system(size:12,weight:.medium)).foregroundStyle(Color.soft)
                }
            }.padding(.horizontal,26).frame(height:62)
            Divider()
            if studio.working { InProgress(studio:studio) }
            else if let p = studio.project, let c = studio.choice { Editor(studio:studio,project:p,choice:c) }
            else { Home(studio:studio) }
        }
        .frame(minWidth:966,minHeight:704)
        .foregroundStyle(Color.ink).background(Color.paper)
        .tint(Color.orangeInk).preferredColorScheme(.light)
        .onOpenURL { studio.open([$0]) }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius:19).fill(Color.ink.opacity(0.85)).padding(10)
                    .overlay(Text("松开以制作金句动图").font(.title2.bold()).foregroundStyle(.white))
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for:URL.self) { urls,_ in
            guard !urls.isEmpty else { return false }
            studio.open(urls)
            return true
        } isTargeted: { dropping = $0 }
        .alert("没能完成制作",isPresented:Binding(get:{ studio.error != nil },set:{ if !$0 { studio.error = nil } })) {
            Button("好") { studio.error = nil; if studio.project == nil { studio.source = nil } }
        } message: { Text(studio.error ?? "") }
    }
}

struct StudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var studio = Studio.shared
    var body: some Scene {
        Window("拾句",id:"main") { RootView(studio:studio) }
            .defaultSize(width:1100,height:800)
            .windowResizability(.contentMinSize)
            .commands {
                CommandGroup(replacing:.newItem) {
                    Button("打开视频…") { studio.choose() }.keyboardShortcut("o").disabled(studio.working)
                    Button("显示成品") { studio.reveal() }.keyboardShortcut("r",modifiers:[.command,.shift]).disabled(studio.project == nil)
                    Button("导出 GIF") { studio.export() }.keyboardShortcut("e")
                        .disabled(studio.project == nil || studio.working || studio.previewing || studio.gif != nil || studio.previewError != nil)
                }
            }
    }
}

#if !CHECK_UI
@main struct Start {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == "--cli" {
            Task.detached { exit(await Command.run(Array(CommandLine.arguments.dropFirst(2)))) }
            dispatchMain()
        } else {
            StudioApp.main()
        }
    }
}
#endif
