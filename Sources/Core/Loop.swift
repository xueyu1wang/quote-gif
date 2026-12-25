import AVFoundation
import CoreGraphics
import Foundation

/// Search real forward motion for similar bookend frames. No reversal or crossfade.
enum Loop {
    private struct Thumb {
        var time: Double
        var pixels: [UInt8]
        var value: Double
        var motion: Double
        var focus: Double
    }
    private static func distance(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var sum = 0
        for i in a.indices { sum += abs(Int(a[i])-Int(b[i])) }
        return Double(sum)/Double(a.count)
    }
    private static func pixels(_ image: CGImage, rect: CGRect, top: Int) -> [UInt8] {
        let w = 144, h = 74
        var bytes = [UInt8](repeating:0,count:w*h)
        bytes.withUnsafeMutableBytes { b in
            let ctx = CGContext(data:b.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!
            ctx.interpolationQuality = .medium
            ctx.scaleBy(x:Double(w)/1080.0,y:Double(h)/Double(top))
            ctx.translateBy(x:0,y:Double(top-680))
            ctx.draw(image,in:rect)
        }
        return bytes
    }

    static func refine(_ proposed: Clip, quote: Candidate, url: URL, movie: Movie, layout: Lettering,
                       band: Double?, strict: Bool) async throws -> Clip {
        guard proposed.duration >= 1.8 && movie.duration > 3.2 else { return proposed }
        let a = proposed.start
        let b = a + proposed.duration
        let within = min(b,quote.end) - max(a,quote.start) > proposed.duration*0.7
        let confine = strict || (within && quote.end-quote.start > 2.36)
        let left = max(confine ? quote.start : 0, a-3.2)
        let right = min(confine ? quote.end : movie.duration, b+3.2)
        guard right-left >= 2.2 else { return proposed }
        let gen = AVAssetImageGenerator(asset:AVURLAsset(url:url))
        gen.maximumSize = CGSize(width:320,height:320)
        gen.appliesPreferredTrackTransform = true
        let gap = 0.06
        let times = stride(from:left,through:right-0.02,by:gap).map(\.mediaTime)
        gen.requestedTimeToleranceAfter = .zero
        gen.requestedTimeToleranceBefore = .zero
        var window = [Thumb]()
        for await item in gen.images(for:times) {
            try Task.checkCancellation()
            guard case let .success(time,image,_) = item else { continue }
            let box = Renderer.framing(image:image,layout:layout,face:proposed.face,band:band)
            let thumb = pixels(image,rect:box,top:layout.stillY)
            let value = Double(thumb.reduce(0) { $0+Int($1) })/Double(thumb.count)
            let w=144
            var edges = 0.0
            for y in 16..<44 {
                for x in 57..<87 {
                    let i=y*w+x
                    let lap = 4*Int(thumb[i])-Int(thumb[i-1])-Int(thumb[i+1])-Int(thumb[i-w])-Int(thumb[i+w])
                    edges += Double(lap*lap)
                }
            }
            window.append(Thumb(time:time.seconds,pixels:thumb,value:value,motion:0,focus:sqrt(edges/840)))
        }
        window.sort { $0.time < $1.time }
        guard window.count >= 22 else { return proposed }
        for i in 1..<window.count { window[i].motion = distance(window[i].pixels,window[i-1].pixels) }
        let anchor = window.min(by: { abs($0.time-(a+b)/2) < abs($1.time-(a+b)/2) })!
        let typicalFocus = window.map(\.focus).sorted()[window.count*3/4]
        var best = proposed, lowest = Double.infinity
        for i in window.indices {
            let first = window[i]
            if first.time > a+2.25 || first.value < 16 || first.value > 243 { continue }
            let minSteps = max(18, Int(min(proposed.duration*0.79,2.20)/gap))
            if i+minSteps >= window.count { break }
            let sameShot = distance(first.pixels, anchor.pixels)
            if sameShot > 30 { continue }
            let blur = max(0,1-first.focus / max(1,typicalFocus))
            let drift = max(window[min(i+1,window.count-1)].motion,i > 0 ? first.motion : 0)
            var peak = 0.0, motion = 0.0
            for j in (i+1)..<window.count {
                let last = window[j]
                let span = last.time-first.time
                if span > 2.98 || last.time-window[j-1].time > 0.16 { break }
                peak = max(peak,last.motion)
                motion += last.motion
                if peak > 20 { break }
                if j-i < minSteps || span < 1.44 { continue }
                let mean = motion / Double(j-i)
                if mean < 0.23 { continue }
                let seam = distance(first.pixels,last.pixels)
                let length = span*47/46
                if strict && first.time + length > quote.end { continue }
                let value = seam + 1.85*abs(length-2.82) + 0.12*abs(first.time-a)
                    + max(0,peak-5)*1.1 + max(0,0.90-mean)*3.7
                    + max(0,drift-0.55)*1.1 + max(0,last.motion-1.5)*0.45 + blur*14
                if value < lowest {
                    lowest = value
                    best = Clip(start:first.time.millis, duration:min(length,movie.duration-first.time).millis,
                                face:proposed.face,quality:proposed.quality)
                }
            }
        }
        return best
    }
}
