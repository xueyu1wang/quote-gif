import Foundation
import AppKit
import CoreText
import ImageIO

// Drive the same state object used by SwiftUI. Keep test exports in a new
// directory so neither a user's edits nor previous GIFs can be overwritten.
@main struct Integration {
    static func check(_ ok: Bool, _ note: String) throws {
        if !ok { throw Problem("检查失败 · "+note) }
        print("✓ "+note)
    }
    @MainActor static func finish(_ studio: Studio) async throws {
        let until = ContinuousClock.now + .seconds(240)
        while studio.working || studio.previewing {
            if ContinuousClock.now >= until { studio.cancel(); throw Problem("测试超时。") }
            try await Task.sleep(for:.milliseconds(50))
        }
        if let message = studio.error ?? studio.previewError { throw Problem(message) }
    }

    @MainActor static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
            exit(1)
        }
    }

    @MainActor static func run() async throws {
        let fm = FileManager.default
        let video = URL(fileURLWithPath:"测试视频/测试视频.mp4")
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:temp,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:temp) }
        let settings = Settings()
        let key = try Library.key(url:video,sidecar:Sidecar.discover(video),settings:settings)
        let root = Library.location(video:video,settings:settings)
        if let old = Library.cached(root,key:key,video:video,strict:false) {
            _ = try Library.create(temp.appendingPathComponent(root.lastPathComponent),video:video,record:old.record,strict:false)
        }
        let studio = Studio()
        studio.output = temp
        studio.open([video,video])
        try await finish(studio)
        guard let p = studio.project, let first = studio.current, let file = studio.gif else {
            throw Problem("打开视频后未自动生成 GIF。")
        }
        try check(p.directory.deletingLastPathComponent().standardizedFileURL == temp.standardizedFileURL,"测试导出不影响成品")
        try check(first.speaker == Host.signature && first.rendered.rows.first?.hasPrefix("@我就是老任：") == true,
                  "首选动图的主持人署名")
        try check(first.rendered.font == "AlibabaPuHuiTi_3_65_Medium" && first.rendered.framesChanged == 46,
                  "字幕实际使用普惠 Medium，47 帧连续变化")
        let initial = first.rendered.start
        studio.draft.font = .pingfang
        try await finish(studio)
        try check(studio.previewImage != nil && studio.start == initial && studio.gif == nil,"换字体时保持取景不变")
        studio.export()
        try await finish(studio)
        try check(studio.current?.rendered.font == SubtitleFont.pingfang.postScript &&
                  studio.current?.rendered.start == initial && file != studio.gif,"字体另存与预览一致")
        let hash = try Library.fingerprint(file)
        try check(hash == first.checksum,"另存后原文件不变")
        if (try? SubtitleFont.hand.face(size:36)) != nil {
            studio.draft.font = .hand
            try await finish(studio)
            try check(studio.previewImage != nil && studio.start == initial,"手札体预览")
        }
        studio.draft = studio.original
        try await finish(studio)
        if studio.gif == nil { studio.export(); try await finish(studio) }
        try check(studio.gif == file && studio.current?.rendered.font == SubtitleFont.alibaba.postScript,"还原字体并复用首选")
        studio.draft.start = String(format:"%.2f",initial+0.25)
        try await finish(studio)
        try check(studio.previewImage != nil && abs(studio.start-initial-0.25) < 0.006,"手动取景")
        studio.draft.start = "not a time"
        while studio.previewing { try await Task.sleep(for:.milliseconds(50)) }
        try check(studio.previewError != nil,"错误的时间会提示修改")
        studio.draft = studio.original
        let indices = p.analysis.cues.indices.filter {
            p.analysis.cues[$0].start >= 515.7 && p.analysis.cues[$0].end < 528.6
        }
        guard let lo = indices.first,let hi = indices.last else { throw Problem("未找到测试片长句。") }
        studio.chooseRange(lo...hi)
        try await finish(studio)
        let previewStart = studio.start
        studio.export()
        try await finish(studio)
        guard let manual = studio.current else { throw Problem("没有导出自选片段。") }
        try check(manual.rendered.rows.count == 4 && manual.rendered.start == previewStart &&
                  manual.rendered.start >= manual.start && manual.rendered.start+manual.rendered.duration <= manual.end+0.002,
                  "四行长句在原话内取景，预览时间与导出一致")
        let changed = try Renderer.verify(p.path(for:manual))
        try check(changed == 46,"重新解码并验证自选动图")
        print("真实视频集成测试通过")
    }
}
