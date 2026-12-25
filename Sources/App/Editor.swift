import SwiftUI
import AppKit

struct CandidateList: View {
    @ObservedObject var studio: Studio
    let project: Project
    var filtered: [Candidate] {
        let q = studio.query.trimmingCharacters(in:.whitespacesAndNewlines)
        return project.analysis.candidates.filter { q.isEmpty || $0.text.localizedCaseInsensitiveContains(q) }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                Text("候选金句").font(.system(size:18,weight:.bold))
                Text("\(project.analysis.candidates.count)").font(.system(size:12,weight:.semibold)).foregroundStyle(Color.soft)
                    .padding(.horizontal,8).padding(.vertical,3).background(.black.opacity(0.05),in:Capsule())
                Spacer()
            }.padding(.top,22).padding(.horizontal,22)
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(Color.soft)
                TextField("搜索候选内容",text:$studio.query).textFieldStyle(.plain)
                if !studio.query.isEmpty {
                    Button { studio.query = "" } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                }
            }.padding(.horizontal,10).frame(height:34)
                .background(.white,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).stroke(Color.line))
                .padding(.horizontal,19).padding(.vertical,16)
            ScrollView {
                LazyVStack(spacing:7) {
                    if filtered.isEmpty {
                        Text("没有匹配的候选").foregroundStyle(Color.soft).padding(.top,32)
                    }
                    ForEach(filtered) { c in
                        let active = c.id == studio.selected
                        Button { studio.select(c.id) } label: {
                            VStack(alignment:.leading,spacing:9) {
                                HStack(spacing:7) {
                                    Text(c.id == 0 ? "选" : String(format:"%02d",c.id))
                                        .font(.system(size:12,weight:.bold,design:.rounded))
                                        .foregroundStyle(active ? Color.white : Color.soft)
                                        .frame(width:25,height:20)
                                        .background(active ? Color.orangeInk : Color.black.opacity(0.055),in:RoundedRectangle(cornerRadius:5))
                                    Text("\(c.start.clock) – \(c.end.clock)").font(.system(size:12,weight:.medium,design:.monospaced)).foregroundStyle(Color.soft)
                                    Spacer()
                                    if studio.delivered[c.id] != nil {
                                        Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.pine).help("已导出")
                                    } else if c.id == 1 { Text("首选").font(.caption).foregroundStyle(Color.orangeInk) }
                                }
                                Text(c.text).font(.system(size:14,weight:active ? .semibold : .regular))
                                    .lineSpacing(4).multilineTextAlignment(.leading).lineLimit(active ? 6 : 3)
                                    .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
                            }.padding(13).background(active ? .white : Color.clear,in:RoundedRectangle(cornerRadius:12))
                                .overlay(RoundedRectangle(cornerRadius:12).stroke(active ? Color.orangeInk.opacity(0.6) : .clear,lineWidth:1))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal,14).padding(.bottom,16)
            }
            Divider()
            HStack {
                Button { studio.showingCues = true } label: {
                    Label("逐句选段",systemImage:"text.alignleft")
                }.buttonStyle(TextAction())
                Spacer()
                Button { NSWorkspace.shared.open(project.info) } label: {
                    Label("全部资料",systemImage:"folder")
                }.buttonStyle(TextAction())
            }.padding(.horizontal,22).frame(height:52)
        }
    }
}

struct Picture: View {
    @ObservedObject var studio: Studio
    var body: some View {
        ZStack {
            Color.ink
            if let path = studio.gif {
                AnimatedPreview(file:path,paused:studio.paused)
                VStack {
                    HStack {
                        Spacer()
                        Button { studio.paused.toggle() } label: {
                            Image(systemName:studio.paused ? "play.fill" : "pause.fill")
                                .font(.system(size:12,weight:.bold)).foregroundStyle(.white)
                                .frame(width:32,height:32).background(.black.opacity(0.5),in:Circle())
                        }.buttonStyle(.plain).help(studio.paused ? "播放" : "暂停")
                    }
                    Spacer()
                }.padding(13)
            } else if let im = studio.previewImage {
                Image(decorative:im,scale:1).resizable().scaledToFit()
                VStack {
                    HStack {
                        Spacer()
                        Text("静帧预览").font(.system(size:11,weight:.medium)).foregroundStyle(.white)
                            .padding(.horizontal,9).padding(.vertical,5).background(.black.opacity(0.52),in:Capsule())
                    }
                    Spacer()
                }.padding(12)
            } else if let msg = studio.previewError {
                Label(msg,systemImage:"exclamationmark.triangle").foregroundStyle(.white).padding(25)
            } else { ProgressView().controlSize(.small).colorScheme(.dark) }
        }.clipShape(RoundedRectangle(cornerRadius:13)).aspectRatio(1080.0/680,contentMode:.fit)
    }
}

struct EditControls: View {
    @ObservedObject var studio: Studio
    let project: Project
    let choice: Candidate
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:9) {
                Text("字幕").font(.system(size:14,weight:.semibold))
                Picker("字幕字体",selection:$studio.draft.font) {
                    ForEach(SubtitleFont.allCases,id:\.self) { style in
                        Text(style.title).tag(style)
                    }
                }.labelsHidden().pickerStyle(.menu).frame(width:180)
                    .help("切换当前金句的字体，署名与正文统一使用所选字体")
                Text("可手动换行").font(.system(size:12)).foregroundStyle(Color.soft)
                Spacer()
                if studio.changed {
                    Button("还原") { studio.draft = studio.original }.buttonStyle(TextAction(tint:Color.orangeInk))
                }
                Text("\(studio.draft.text.count) 字").monospacedDigit().foregroundStyle(Color.soft).font(.caption)
            }.frame(height:22)
            TextEditor(text:$studio.draft.text).font(.system(size:14)).lineSpacing(4)
                .scrollContentBackground(.hidden)
                .padding(.horizontal,7).padding(.vertical,9).frame(height:79)
                .background(Color.paper,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).stroke(Color.line))
            HStack(spacing:12) {
                if !studio.draft.text.components(separatedBy:.newlines).contains(where:{ Sidecar.separate($0).0 != nil }) {
                    HStack(spacing:5) {
                        Text("署名").font(.system(size:12)).foregroundStyle(Color.soft)
                        TextField("不显示",text:$studio.draft.speaker).textFieldStyle(.roundedBorder)
                            .frame(width:123).help("清空此栏可隐藏人名")
                    }
                }
                HStack(spacing:6) {
                    Text("取景起点").foregroundStyle(Color.soft).font(.system(size:12))
                    TextField("自动",text:$studio.draft.start).textFieldStyle(.roundedBorder)
                        .frame(width:79).monospacedDigit().help("可输入 01:23 或 83.5 秒，留空自动选择")
                    Stepper("") { studio.adjustTime(0.25) } onDecrement: { studio.adjustTime(-0.25) }
                        .labelsHidden().help("每次调整 0.25 秒")
                }
                Spacer()
                if let file = studio.gif {
                    Button { studio.reveal() } label: { Label("显示成品",systemImage:"folder") }
                        .buttonStyle(ActionStyle()).help(file.path)
                } else {
                    Button { studio.export() } label: { Label(studio.changed ? "另存 GIF" : "导出 GIF",systemImage:"square.and.arrow.down") }
                        .buttonStyle(ActionStyle(bright:true))
                        .disabled(studio.previewError != nil || studio.previewing || studio.working)
                }
            }.padding(.top,3)
        }
    }
}

struct Editor: View {
    @ObservedObject var studio: Studio
    let project: Project
    let choice: Candidate
    @ViewState private var more = false
    var body: some View {
        HStack(spacing:0) {
            CandidateList(studio:studio,project:project).frame(width:310)
            Divider()
            VStack(alignment:.leading,spacing:11) {
                HStack(spacing:8) {
                    Text(studio.gif == nil ? "预览" : "已生成").font(.system(size:16,weight:.bold))
                    if studio.gif != nil { Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.pine) }
                    Text(choice.reason).font(.system(size:12)).foregroundStyle(Color.soft).lineLimit(1)
                    Spacer()
                    let voted = studio.voted.contains(choice.id)
                    Button { studio.vote() } label: {
                        Label(voted ? "已记偏好" : "多选这类",systemImage:voted ? "hand.thumbsup.fill" : "hand.thumbsup")
                    }.buttonStyle(TextAction(tint:voted ? Color.orangeInk : Color.soft))
                        .help("仅记录长度与句式偏好。下次新分析时优先考虑，再点可撤销。")
                    Divider().frame(height:14)
                    Button { studio.showingSource = true } label: { Label("核对原片",systemImage:"play.circle") }
                        .buttonStyle(TextAction(tint:Color.ink))
                    Button { more.toggle() } label: { Image(systemName:"info.circle").font(.system(size:15)) }
                        .buttonStyle(.plain).foregroundStyle(Color.soft)
                        .popover(isPresented:$more) { info }
                }.frame(height:26)
                Picture(studio:studio).frame(maxWidth:.infinity,maxHeight:.infinity)
                HStack {
                    Text("原话 \(choice.start.clock) – \(choice.end.clock)    取景 \(studio.start.clock)")
                    Spacer()
                    if let item = studio.current {
                        Text("1080 × 680   ·   2.82 秒   ·   "+String(format:"%.1f MB",Double(item.rendered.bytes)/1_000_000))
                    } else { Text("1080 × 680   ·   2.82 秒") }
                }.font(.system(size:12)).monospacedDigit().foregroundStyle(Color.soft)
                Divider().padding(.vertical,3)
                EditControls(studio:studio,project:project,choice:choice)
            }.padding(.horizontal,26).padding(.top,17).padding(.bottom,22)
                .frame(maxWidth:.infinity,maxHeight:.infinity).background(.white)
        }.sheet(isPresented:$studio.showingCues) { CuePicker(studio:studio,project:project,choice:choice) }
        .sheet(isPresented:$studio.showingSource) { Playback(video:project.url,choice:choice) }
    }

    private var info: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("选句与画面").font(.headline)
            Text("文字来源为\(choice.source)。可先核对原片，再确认人名、数字与标点。")
            if let name = project.analysis.speaker { Text("主持人默认署名为「\(name)」，可在下方修改或清空。") }
            else { Text("带姓名的字幕会保留嘉宾署名，主持人统一显示为「\(Host.signature)」。") }
            Text("取景会优先选择连贯的人物镜头。手动设置起点可固定画面。")
            if !studio.taste.votes.isEmpty {
                Text("新分析偏好为"+studio.taste.summary+"。只记录长度和句式类别。")
                Toggle("使用本机偏好",isOn:$studio.taste.enabled)
                Button("清空本机偏好") { studio.resetTaste() }
            }
            ForEach(project.analysis.notes,id:\.self) { Text($0) }
            if studio.current?.rendered.framesChanged == 0 { Text("当前片段的画面静止，可尝试更改起点。").foregroundStyle(Color.orangeInk) }
        }.lineSpacing(4).padding(18).frame(width:306)
    }
}
