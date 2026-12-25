import Foundation
import AVFoundation

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

typealias ProgressHandler = @Sendable (_ fraction: Double, _ stage: String) -> Void

extension Double {
    var mediaTime: CMTime { CMTime(seconds: self, preferredTimescale: 60000) }
    var clock: String {
        guard isFinite, self >= 0, self < Double(Int.max) else { return "––:––" }
        let t = Int(self)
        if t >= 3600 { return String(format: "%d:%02d:%02d", t/3600, t/60%60, t%60) }
        return String(format: "%02d:%02d", t/60, t%60)
    }
    var millis: Double { (self * 1000).rounded() / 1000 }
    func clamped(_ lo: Double, _ hi: Double) -> Double { min(max(self, lo), max(lo, hi)) }
}

struct Movie: Codable {
    let duration: Double
    let width, height: Int
    let fps: Double
    let audio: Bool
    static func inspect(_ url: URL) async throws -> Movie {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else {
            throw Problem("无法读取视频，请选取本机上可打开的文件。")
        }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              duration.isFinite, duration > 0 else { throw Problem("没有找到可用的视频轨道，请换用 MP4 或 MOV 文件。") }
        let size = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let upright = size.applying(transform)
        return Movie(duration: duration, width: Int(abs(upright.width)), height: Int(abs(upright.height)),
                     fps: Double(try await video.load(.nominalFrameRate)), audio: try await !asset.loadTracks(withMediaType: .audio).isEmpty)
    }
}

struct Word: Codable {
    let start, end: Double
    let text: String
    let confidence: Double
}

// All geometry here uses normalized coordinates, top left origin, after rotation.
struct Face: Codable {
    let x, y, w, h: Double
}
struct LineHit: Codable {
    let text: String
    let confidence, y, h: Double
}
struct Sample: Codable {
    let time: Double
    let face: Face?
    let faces: Int
    let motion, detail, luma: Double
    let caption: LineHit?
    let headline: String?
}

struct Scan: Codable {
    var samples: [Sample]
    var bandTop: Double?
    var step: Double
}

struct Cue: Codable, Equatable {
    var start, end: Double
    var text: String
    var speaker: String? = nil
    var confidence: Double = 1
    var source: String = "字幕"
}

struct Candidate: Identifiable, Codable {
    var id: Int
    var start, end: Double
    var text: String
    var score: Double
    var reason: String
    var clip: Clip
    var source: String
}

struct Clip: Codable {
    var start, duration: Double
    var face: Face?
    var quality: Double
}

struct Analysis: Codable {
    var movie: Movie
    var cues: [Cue]
    var candidates: [Candidate]
    var bandTop: Double?
    var speaker: String?
    var notes: [String]
}

func jsonData<T: Encodable>(_ value: T, pretty: Bool = false) throws -> Data {
    let e = JSONEncoder()
    e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.withoutEscapingSlashes]
    return try e.encode(value)
}
