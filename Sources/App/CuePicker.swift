import SwiftUI

struct CuePicker: View {
    @ObservedObject var studio: Studio
    let project: Project
    let choice: Candidate
    @ViewState private var first: Int
    @ViewState private var last: Int
    @ViewState private var query = ""
    private var cues: [Cue] { project.analysis.cues }

    init(studio: Studio, project: Project, choice: Candidate) {
        self.studio = studio
        self.project = project
        self.choice = choice
        let rows = project.analysis.cues
        let lo = rows.firstIndex { $0.end > choice.start+0.02 } ?? 0
        let hi = rows.lastIndex { $0.start < choice.end-0.02 } ?? lo
        _first = ViewState(initialValue:lo)
        _last = ViewState(initialValue:max(lo,hi))
    }

    var body: some View {
        let snippet = last - first < 42 ? Quotes.join(cues[first...last]) : ""
        let allowed = !snippet.isEmpty && snippet.count <= 220
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("逐句选段").font(.system(size:20,weight:.bold))
                Spacer()
                Text("\(cues.count) 条字幕").foregroundStyle(Color.soft)
            }
            Text("点一句设为开头，再点另一句右侧的「选到这里」。选中的连续原话可以继续编辑。")
                .foregroundStyle(Color.soft)
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(Color.soft)
                TextField("定位关键词或时间，例如 04:31",text:$query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.padding(10).background(Color.paper,in:RoundedRectangle(cornerRadius:9))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:3) {
                        ForEach(cues.indices,id:\.self) { i in
                            let cue = cues[i]
                            let inRange = (first...last).contains(i)
                            let hit = !query.isEmpty && (cue.text.localizedCaseInsensitiveContains(query) || cue.start.clock.contains(query))
                            HStack {
                                Button {
                                    first = i; last = i
                                } label: {
                                    HStack(spacing:11) {
                                        Text(String(i+1)).frame(width:33,alignment:.trailing).foregroundStyle(Color.soft)
                                        Text(cue.start.clock).monospacedDigit().foregroundStyle(inRange ? Color.orangeInk : Color.soft)
                                        Text((cue.speaker.map { $0+"：" } ?? "")+cue.text)
                                            .frame(maxWidth:.infinity,alignment:.leading).multilineTextAlignment(.leading)
                                            .fontWeight(inRange || hit ? .semibold : .regular)
                                    }.padding(.vertical,8).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if i == first {
                                    Text("开头").foregroundStyle(Color.orangeInk).font(.caption)
                                } else if i > first {
                                    Button(i == last ? "结尾" : "选到这里") { last = i }
                                        .buttonStyle(TextAction(tint:i == last ? Color.orangeInk : Color.soft))
                                }
                            }.padding(.horizontal,12).frame(minHeight:35)
                                .background(inRange ? Color.tangerine.opacity(0.135) : (hit ? Color.yellow.opacity(0.18) : .clear),
                                            in:RoundedRectangle(cornerRadius:7)).id(i)
                        }
                    }.padding(6)
                }.background(Color.white,in:RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).stroke(Color.line))
                    .onAppear { proxy.scrollTo(first,anchor:.center) }
                    .onChange(of:query) { _,value in
                        if value.isEmpty { proxy.scrollTo(first,anchor:.center); return }
                        if let i = cues.firstIndex(where:{ $0.text.localizedCaseInsensitiveContains(value) || $0.start.clock.contains(value) }) {
                            proxy.scrollTo(i,anchor:.center)
                        }
                    }
            }
            Text(allowed ? snippet : "这段内容太长，请缩小选段范围。").font(.system(size:14))
                .lineSpacing(3).lineLimit(4).frame(height:85,alignment:.topLeading)
            HStack {
                Text("\(cues[first].start.clock) – \(cues[last].end.clock)  ·  \(last-first+1) 条").monospacedDigit().foregroundStyle(Color.soft)
                Spacer()
                Button("取消") { studio.showingCues = false }.buttonStyle(ActionStyle(light:true)).keyboardShortcut(.cancelAction)
                Button("使用这段原话") { studio.chooseRange(first...last) }.buttonStyle(ActionStyle(bright:true)).disabled(!allowed)
            }
        }.padding(24).frame(width:730,height:655).foregroundStyle(Color.ink).background(Color.white)
    }
}
