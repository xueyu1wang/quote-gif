import SwiftUI
import AppKit

struct FilmArt: View {
    var body: some View {
        ZStack {
            film(.init(red:0.38,green:0.58,blue:0.56)).rotationEffect(.degrees(-13)).offset(x:-72,y:9)
            film(.init(red:0.91,green:0.72,blue:0.36)).rotationEffect(.degrees(13)).offset(x:72,y:9)
            ZStack {
                film(Color.tangerine)
                Image(systemName:"quote.closing").font(.system(size:46,weight:.heavy)).foregroundStyle(.white)
                    .offset(y:-6)
                Capsule().fill(.white.opacity(0.82)).frame(width:64,height:3).offset(y:28)
                Capsule().fill(.white.opacity(0.82)).frame(width:46,height:3).offset(y:34)
            }
        }.compositingGroup().shadow(color:.black.opacity(0.22),radius:14,y:9)
            .frame(width:350,height:155)
    }
    private func film(_ color: Color) -> some View {
        HStack(spacing:6) {
            holes
            RoundedRectangle(cornerRadius:4).fill(color.gradient)
            holes
        }.padding(6).frame(width:150,height:108)
            .background(Color.ink,in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(.white.opacity(0.22)))
    }
    private var holes: some View {
        VStack(spacing:7) { ForEach(0..<7,id:\.self) { _ in
            RoundedRectangle(cornerRadius:1.5).fill(.white.opacity(0.67)).frame(width:6,height:7)
        } }
    }
}

struct Home: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(spacing:22) {
            VStack(spacing:0) {
                Spacer(minLength:20)
                FilmArt()
                Text("把视频拖到这里").font(.system(size:31,weight:.bold)).foregroundStyle(.white).padding(.top,13)
                Text("从原话中挑选金句，配上人物镜头，自动导出一张 GIF。")
                    .font(.system(size:15)).foregroundStyle(.white.opacity(0.72)).padding(.top,10)
                Button { studio.choose() } label: {
                    HStack(spacing:12) {
                        Image(systemName:"folder.fill")
                        Text("选择本地视频")
                        Text("⌘O").foregroundStyle(.white.opacity(0.72)).font(.system(size:12))
                    }
                    .font(.system(size:15,weight:.semibold))
                    .padding(.horizontal,23).frame(height:46)
                    .background(Color.orangeInk,in:RoundedRectangle(cornerRadius:12))
                }.buttonStyle(.plain).foregroundStyle(.white).padding(.top,32)
                Text("MP4  /  MOV  /  M4V     ·     可搭配同名 SRT 或 VTT 字幕")
                    .font(.system(size:12)).foregroundStyle(.white.opacity(0.6)).padding(.top,18)
                Spacer(minLength:22)
            }
            .frame(maxWidth:.infinity)
            .background(
                ZStack {
                    LinearGradient(colors:[Color(red:0.115,green:0.168,blue:0.188),Color.ink],
                                   startPoint:.topLeading,endPoint:.bottomTrailing)
                    RadialGradient(colors:[Color(red:0.21,green:0.315,blue:0.335).opacity(0.92),.clear],
                                   center:UnitPoint(x:0.48,y:0.2),startRadius:3,endRadius:420)
                }
            ).clipShape(RoundedRectangle(cornerRadius:21))
            .overlay(RoundedRectangle(cornerRadius:15).stroke(.white.opacity(0.17),
                     style:StrokeStyle(lineWidth:1,dash:[5,6])).padding(12))
            HStack(spacing:22) {
                VStack(alignment:.leading,spacing:8) {
                    Text("获取台词").font(.system(size:12)).foregroundStyle(Color.soft)
                    Picker("",selection:$studio.mode) {
                        Text("自动识别").tag(Mode.auto)
                        Text("只听原声").tag(Mode.speech)
                        Text("只读画面").tag(Mode.ocr)
                    }.labelsHidden().fixedSize()
                }.frame(width:142,alignment:.leading)
                Divider().frame(height:42)
                VStack(alignment:.leading,spacing:8) {
                    Text("取景范围").font(.system(size:12)).foregroundStyle(Color.soft)
                    Picker("",selection:$studio.strict) {
                        Text("优先附近人物镜头").tag(false)
                        Text("尽量限于原话区间").tag(true)
                    }.labelsHidden().fixedSize()
                }
                Divider().frame(height:42)
                VStack(alignment:.leading,spacing:9) {
                    Text("保存位置").font(.system(size:12)).foregroundStyle(Color.soft)
                    Button { studio.chooseOutput() } label: {
                        HStack {
                            Image(systemName:"folder")
                            Text(studio.output?.path ?? "视频所在目录 / 金句动图").lineLimit(1).truncationMode(.middle)
                            Image(systemName:"chevron.down").font(.caption)
                        }
                    }.buttonStyle(.plain)
                }
                Spacer()
                if studio.output != nil {
                    Button("恢复默认") { studio.output = nil }.buttonStyle(TextAction())
                }
                if studio.taste.votes.isEmpty {
                    Text("1080 × 680     2.82 秒").monospacedDigit().font(.system(size:12,weight:.medium)).foregroundStyle(Color.soft)
                } else {
                    Menu {
                        Text(studio.taste.summary)
                        Toggle("新分析使用本机偏好",isOn:$studio.taste.enabled)
                        Button("清空本机偏好") { studio.resetTaste() }
                    } label: { Label("选句偏好",systemImage:"hand.thumbsup") }.fixedSize()
                }
            }.padding(.horizontal,18).frame(height:70)
        }.padding(.horizontal,32).padding(.top,14).padding(.bottom,26)
    }
}


struct InProgress: View {
    @ObservedObject var studio: Studio
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.ink
                if let im = studio.thumbnail {
                    Image(decorative:im,scale:1).resizable().scaledToFill()
                        .frame(width:proxy.size.width,height:proxy.size.height).clipped()
                        .blur(radius:8).opacity(0.41)
                }
                LinearGradient(colors:[.black.opacity(0.12),Color.ink.opacity(0.76)],startPoint:.top,endPoint:.bottom)
                VStack(spacing:18) {
                    Text("\(Int(studio.progress*100))%")
                        .font(.system(size:62,weight:.semibold,design:.rounded)).monospacedDigit()
                    ProgressView(value:studio.progress).tint(Color.tangerine).frame(width:330)
                    Text(studio.step).font(.system(size:16,weight:.medium)).monospacedDigit()
                    Text(studio.progress < 0.08 ? "首次载入系统识别资源可能需要一点时间" : "原视频保持不变")
                        .font(.system(size:12)).foregroundStyle(.white.opacity(0.64))
                    Button("取消") { studio.cancel() }.buttonStyle(ActionStyle(light:true)).padding(.top,15)
                }.foregroundStyle(.white)
            }.frame(width:proxy.size.width,height:proxy.size.height)
                .clipShape(RoundedRectangle(cornerRadius:20))
        }.padding(30)
    }
}
