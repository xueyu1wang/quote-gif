import SwiftUI
import AppKit
import AVKit

// Explicitly select the property wrapper on command-line Swift toolchains.
typealias ViewState<Value> = SwiftUI.State<Value>

extension Color {
    static let paper = Color(red:0.970,green:0.969,blue:0.956)
    static let ink = Color(red:0.104,green:0.127,blue:0.134)
    static let soft = Color(red:0.392,green:0.425,blue:0.442)
    static let line = Color.black.opacity(0.095)
    static let orangeInk = Color(red:0.82,green:0.292,blue:0.10)
    static let tangerine = Color(red:0.99,green:0.425,blue:0.195)
    static let pine = Color(red:0.114,green:0.394,blue:0.32)
}

struct Mark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius:9,style:.continuous).fill(Color.ink)
            Image(systemName:"quote.closing").font(.system(size:19,weight:.black)).foregroundStyle(Color.tangerine)
        }.frame(width:33,height:33)
    }
}

struct ActionStyle: ButtonStyle {
    var bright = false
    var light = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size:13,weight:.semibold))
            .padding(.horizontal,15).frame(height:34)
            .foregroundStyle(light ? Color.ink : .white)
            .background(light ? Color.white : (bright ? Color.orangeInk : Color.ink),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(.black.opacity(light ? 0.12:0.06)))
            .opacity(configuration.isPressed ? 0.67 : 1)
            .contentShape(Rectangle())
    }
}

struct TextAction: ButtonStyle {
    var tint: Color = Color.soft
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:12,weight:.medium))
            .foregroundStyle(tint).padding(.vertical,4).contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

struct AnimatedPreview: NSViewRepresentable {
    let file: URL
    let paused: Bool
    final class Player: NSImageView {
        var current: URL?
        override var intrinsicContentSize: NSSize { NSSize(width:NSView.noIntrinsicMetric,height:NSView.noIntrinsicMetric) }
    }
    func makeNSView(context:Context) -> Player {
        let view = Player()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.imageAlignment = .alignCenter
        return view
    }
    func updateNSView(_ view: Player, context: Context) {
        if view.current != file {
            view.image = NSImage(contentsOf:file)
            view.current = file
        }
        view.animates = !paused
    }
}

struct Playback: View {
    @Environment(\.dismiss) var dismiss
    let video: URL
    let choice: Candidate
    @ViewState private var player = AVPlayer()
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("核对原片").font(.headline)
                Text("\(choice.start.clock) – \(choice.end.clock)").monospacedDigit().foregroundStyle(Color.soft)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            VideoPlayer(player:player).frame(width:740,height:416).clipShape(RoundedRectangle(cornerRadius:8))
            HStack(alignment:.top) {
                Text(choice.text).lineSpacing(4).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                Button("重播") { replay() }
            }
        }.padding(22).frame(width:784)
            .onAppear {
                let item = AVPlayerItem(url:video)
                item.forwardPlaybackEndTime = (choice.end+0.2).mediaTime
                player.replaceCurrentItem(with:item)
                replay()
            }.onDisappear { player.pause(); player.replaceCurrentItem(with:nil) }
    }
    private func replay() {
        player.seek(to:max(0,choice.start-0.12).mediaTime,toleranceBefore:.zero,toleranceAfter:.zero)
        player.play()
    }
}
