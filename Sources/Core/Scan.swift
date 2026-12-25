import Foundation
import AVFoundation
import Vision
import CoreImage
import CoreGraphics

private struct DetectedText {
    var text: String
    var x, y, h, confidence: Double
}

private struct Reading {
    var sample: Sample
    var gray: [UInt8]
}

private final class ReadingBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [Reading] = []
    private var errors = 0
    private var last: String?
    func append(_ r: Reading) { lock.withLock { entries.append(r) } }
    func fail(_ e: Error) { lock.withLock { errors += 1; last = e.localizedDescription } }
    func snapshot() -> [Reading] { lock.withLock { entries.sorted { $0.sample.time < $1.sample.time } } }
    func verify() throws {
        if entries.isEmpty { throw Problem(last.map { "画面扫描失败。"+$0 } ?? "没有可解码的视频画面。") }
    }
}

enum Scanner {
    private static func grayscale(_ img: CGImage) -> ([UInt8], Double, Double) {
        let w = 56, h = 32
        var pixels = [UInt8](repeating: 0, count: w * h)
        pixels.withUnsafeMutableBytes { bytes in
            let c = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            c?.interpolationQuality = .medium
            c?.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var value = 0, detail = 0
        for i in w..<(w * 26) {
            let p = Int(pixels[i])
            value += p
            detail += abs(p - Int(pixels[i - w])) + abs(p - Int(pixels[i - 1]))
        }
        return (pixels, Double(value)/Double(w*25), Double(detail)/Double(w*50))
    }

    private static func readText(_ image: CGImage, from top: Double, to bottom: Double) throws -> [DetectedText] {
        let height = Double(image.height)
        let area = CGRect(x: 0, y: top * height, width: Double(image.width), height: (bottom - top) * height).integral
        guard let crop = image.cropping(to: area) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = Float(0.014 / (bottom - top))
        try VNImageRequestHandler(cgImage: crop).perform([request])
        return (request.results ?? []).compactMap { obs -> DetectedText? in
            guard let hit = obs.topCandidates(1).first else { return nil }
            let b = obs.boundingBox
            let text = hit.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return nil }
            return DetectedText(text: text, x: b.midX, y: top + (1-b.midY)*(bottom-top),
                                h: b.height*(bottom-top), confidence: Double(hit.confidence))
        }
    }

    private static let contrastContext = CIContext(options: [.workingColorSpace:NSNull(), .cacheIntermediates:false])

    // Most Chinese burned-in captions are brighter than diagrams behind them.
    // Keep the original reading if the bright-ink pass finds no centered line.
    private static func brightText(_ image: CGImage, center: Double) throws -> LineHit? {
        let y = max(0,center-0.07), h = min(0.14,1-y)
        guard let crop = image.cropping(to:CGRect(x:0,y:y*Double(image.height),width:Double(image.width),height:h*Double(image.height))) else { return nil }
        let k = 1400/Double(crop.width)
        let enhanced = CIImage(cgImage:crop)
            .applyingFilter("CIColorControls",parameters:["inputSaturation":0,"inputBrightness":-0.36,"inputContrast":1.0])
            .applyingFilter("CIColorControls",parameters:["inputContrast":7.0])
            .transformed(by:CGAffineTransform(scaleX:k,y:k))
        guard let im = contrastContext.createCGImage(enhanced,from:enhanced.extent) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans","en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage:im).perform([request])
        let best = (request.results ?? []).filter { abs($0.boundingBox.midX-0.5) < 0.062 &&
                abs($0.boundingBox.midY-0.5) < 0.17 && $0.boundingBox.height > 0.21 }
            .max { $0.boundingBox.width < $1.boundingBox.width }
        guard let box = best, let c = box.topCandidates(1).first, c.string.key.count >= 2 else { return nil }
        return LineHit(text:c.string,confidence:Double(c.confidence).millis,y:(y+(1-Double(box.boundingBox.midY))*h).millis,h:(h*Double(box.boundingBox.height)).millis)
    }

    private static func inspect(_ image: CGImage, time: Double, band: (Double, Double)?, full: Bool, text: Bool, highContrast: Bool) throws -> Reading {
        let (gray, luma, detail) = grayscale(image)
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        let views = (request.results ?? []).filter { $0.confidence > 0.5 && $0.boundingBox.height > 0.075 }
            .sorted { $0.boundingBox.width > $1.boundingBox.width }
        let face = views.first.map {
            let b = $0.boundingBox
            return Face(x: Double(b.midX).millis, y: Double(1-b.midY).millis, w: Double(b.width).millis, h: Double(b.height).millis)
        }
        var caption: LineHit?, title: String?
        if text {
            var top = 0.62, bottom = 0.995
            if !full, let (cy, th) = band {
                let pad = max(0.045, th * 0.90)
                top = max(0.45, cy - pad)
                bottom = min(1, cy + pad)
            } else if full {
                top = time < 12 ? 0.43 : 0.29
            }
            let boxes = try readText(image, from: top, to: bottom)
            let center = band?.0 ?? 0.885
            let size = band?.1 ?? 0.055
            let eligible = boxes.filter {
                $0.y > 0.58 && $0.h > 0.018 && $0.h < 0.14 && abs($0.x - 0.5) < 0.125 &&
                $0.text.contains(where: { $0.isLetter || $0.isNumber }) &&
                (band == nil || abs($0.y - center) < max(0.035, size * 0.65))
            }
            func cost(_ h: DetectedText) -> Double {
                3 * abs(h.x-0.5) + abs(h.y-center) + abs(h.h-size) - h.confidence * 0.025
            }
            if let best = eligible.min(by: { cost($0) < cost($1) }) {
                caption = LineHit(text: best.text, confidence: best.confidence.millis, y: best.y.millis, h: best.h.millis)
            }
            if highContrast || caption == nil || caption?.text.contains("*") == true {
                if let center = band?.0 ?? caption?.y, let alt = try? brightText(image,center:center) {
                    let old = caption?.text ?? ""
                    if old.isEmpty || alt.text.count >= old.count || old.has(["*","©","←"]) ||
                        alt.confidence > (caption?.confidence ?? 0) || boxes.count > 5 {
                        caption = alt
                    }
                }
            }
            if full {
                title = boxes.filter { $0.h >= max(0.085, size*1.37) && $0.y < 0.79 && $0.text.count >= 4 }
                    .map(\.text).joined(separator: " ")
                if title?.isEmpty == true { title = nil }
            }
        }
        return Reading(sample: Sample(time: time.millis, face: face, faces: views.count, motion: 0, detail: detail.millis,
                                       luma: luma.millis, caption: caption, headline: title), gray: gray)
    }

    private static func findBand(_ list: [Reading]) -> (Double, Double)? {
        let hits = list.compactMap { $0.sample.caption }
        guard hits.count >= 3 else { return nil }
        let histogram = Dictionary(grouping: hits) { Int(($0.y*40).rounded()) }
        guard let mode = histogram.max(by: { $0.value.count < $1.value.count }) else { return nil }
        let match = hits.filter { abs($0.y - Double(mode.key)/40) < 0.024 }
        guard match.count >= min(10, max(3, list.count/5)), Set(match.map(\.text)).count >= 2 else { return nil }
        return (match.map(\.y).sorted()[match.count/2], match.map(\.h).sorted()[match.count/2])
    }

    static func scan(url: URL, movie: Movie, step: Double = 0.4, recognizeText: Bool = true,
                     progress: @escaping ProgressHandler) async throws -> Scan {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Problem("缺少视频轨道。") }
        let transform = try await track.load(.preferredTransform)
        return try decode(asset: asset, track: track, movie: movie, transform: transform, step: step, recognizeText: recognizeText, progress: progress)
    }

    private static func decode(asset: AVAsset, track: AVAssetTrack, movie: Movie, transform: CGAffineTransform,
                               step: Double, recognizeText: Bool, progress: ProgressHandler) throws -> Scan {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Problem("视频解码失败。") }
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        let slots = DispatchSemaphore(value: 6)
        let readings = ReadingBuffer()
        let context = CIContext(options: [.cacheIntermediates: false])
        var next = 0.0, index = 0, band: (Double, Double)?
        let interval = min(step, max(0.08, movie.duration / 15))
        defer { queue.cancelAllOperations(); reader.cancelReading() }
        while let buffer = output.copyNextSampleBuffer() {
            let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            if time + 0.001 < next || !time.isFinite { continue }
            try Task.checkCancellation()
            next = max(next + interval, time + interval * 0.45)
            if index == 26 || (band == nil && index % 75 == 74) { band = findBand(readings.snapshot()) }
            let current = band
            let highContrast = !movie.audio || index % 2 == 0
            let full = (time < 9 && index % 2 == 0) || index % 5 == 1
            if index % 6 == 0 {
                progress(time / movie.duration, "读取画面与字幕 · \(time.clock) / \(movie.duration.clock)")
            }
            index += 1
            guard let pixel = CMSampleBufferGetImageBuffer(buffer) else { continue }
            slots.wait()
            let raw = CIImage(cvPixelBuffer: pixel)
            queue.addOperation {
                defer { slots.signal() }
                autoreleasepool {
                    // AVFoundation's transform has a top-left origin. Core Image uses bottom-left.
                    let oriented = raw.transformed(by: CGAffineTransform(
                        a: transform.a, b: -transform.b, c: -transform.c, d: transform.d, tx: 0, ty: 0))
                    let scale = min(1, 1440/oriented.extent.width, 1440/oriented.extent.height)
                    let resized = oriented.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    guard let img = context.createCGImage(resized, from: resized.extent, format: .RGBA8,
                                                          colorSpace: CGColorSpaceCreateDeviceRGB()) else { return }
                    do { readings.append(try inspect(img, time: time, band: current, full: full, text: recognizeText, highContrast: highContrast)) }
                    catch { readings.fail(error) }
                }
            }
        }
        if reader.status == .failed { throw reader.error ?? Problem("读取画面中断。") }
        queue.waitUntilAllOperationsAreFinished()
        try Task.checkCancellation()
        try readings.verify()
        let results = readings.snapshot()
        let measured = findBand(results) ?? band
        var samples = [Sample]()
        for (i, r) in results.enumerated() {
            let s = r.sample
            var motion: Double = 0
            if i > 0 {
                let prev = results[i-1].gray
                for p in 0..<(26*56) { motion += Double(abs(Int(prev[p])-Int(r.gray[p]))) }
                motion /= 26*56
            }
            var caption = s.caption
            if let (y, h) = measured, let c = caption, abs(y-c.y) > max(0.04, h*0.7) { caption = nil }
            samples.append(Sample(time: s.time, face: s.face, faces: s.faces, motion: motion.millis,
                                  detail: s.detail, luma: s.luma, caption: caption, headline: s.headline))
        }
        return Scan(samples: samples, bandTop: measured.map { ($0.0 - $0.1*0.60).millis }, step: interval)
    }
}
