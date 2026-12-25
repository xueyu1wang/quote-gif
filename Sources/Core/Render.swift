import Foundation
import AVFoundation
import CoreGraphics
import ImageIO
import Vision
import CoreImage

struct Rendered: Codable {
    let filename: String
    let start, duration: Double
    let frameCount, delayMS, bytes: Int
    let rows: [String]
    let font: String
    let size: Double
    let framesChanged: Int
}

enum Renderer {
    static let width = 1080, height = 680, count = 47, delayCS = 6
    private static let stride = width*height*4
    private static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

    static func framing(image: CGImage, layout: Lettering, face: Face?, band: Double?) -> CGRect {
        let w = Double(image.width), h = Double(image.height)
        let safe = ((band ?? 1.0) - (band == nil ? 0.0 : 0.012)).clamped(0.48,1)
        let top = Double(layout.stillY)
        // A full-bleed crop of portrait footage can cut off the speaker's
        // mouth. Fit the central image and extend its colors into the wings.
        let portrait = w/h < 1.13
        let base = portrait ? max(min(1080/w,680/(h*safe)),min(530/w,870/(h*safe))) : max(1080/w,top/(h*safe))
        var scale = base, dx = 0.5, dy = 0.0
        if let f = face, f.h > 0.065, f.h < 0.68 {
            let aim = top*0.365/(h*f.h)
            scale = max(base,min(aim,1.82*base))
            dx = f.x
            let hair = max(0, (f.y-1.04*f.h)*h*scale - 46)
            dy = min(hair,max(0,(f.y*h*scale) - top*0.397))
        } else {
            dy = max(0,(h*scale*safe-top)*0.30)
        }
        let left = w*scale < 1080 ? (w*scale-1080)/2 : (dx*w*scale - 540).clamped(0,w*scale-1080)
        dy = dy.clamped(0, h*scale*safe-top)
        return CGRect(x:-left.rounded(), y:680+dy.rounded()-h*scale, width:w*scale, height:h*scale)
    }

    private static func canvas(at pointer: UnsafeMutableRawPointer) throws -> CGContext {
        guard let ctx = CGContext(data:pointer,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                                  space:rgb,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { throw Problem("没有足够的内存绘制画面。") }
        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        return ctx
    }

    private static let context = CIContext(options:[.cacheIntermediates:false])

    private static func extensionImage(_ image: CGImage) -> CGImage? {
        guard Double(image.width)/Double(image.height) < 1.13 else { return nil }
        let ratio = 270/Double(image.width)
        let m = CIImage(cgImage:image).transformed(by:CGAffineTransform(scaleX:ratio,y:ratio))
        let sample = CGRect(x:0,y:(m.extent.height-170)*0.5,width:270,height:170)
        let blur = m.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:["inputRadius":16.0])
        return context.createCGImage(blur,from:sample)
    }

    private static func compose(_ image: CGImage, into p: UnsafeMutableRawPointer, background: CGImage, extensionBG: CGImage?,
                                layout: Lettering, face: Face?, band: Double?) throws {
        let ctx = try canvas(at:p)
        let frame = framing(image:image,layout:layout,face:face,band:band)
        let bottom = CGFloat(height-layout.stillY)
        if frame.width < 1079.99 {
            let rect = CGRect(x:0,y:0,width:1080,height:680)
            if let extensionBG { ctx.draw(extensionBG,in:rect) }
            ctx.setFillColor(CGColor(gray:0.08,alpha:extensionBG == nil ? 1 : 0.36))
            ctx.fill(rect)
        }
        if bottom > 0 {
            ctx.saveGState()
            ctx.clip(to:CGRect(x:0,y:0,width:1080,height:bottom))
            // Continue the frame through the still strips without reintroducing source subtitles.
            let safe = CGFloat(min(1,(band ?? 1)-0.016))
            let lastPixel = frame.maxY-safe*frame.height
            let bg = frame.offsetBy(dx:0,dy:-max(0,lastPixel))
            ctx.draw(background,in:bg)
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.clip(to:CGRect(x:0,y:bottom,width:1080,height:CGFloat(layout.stillY)))
        ctx.draw(image,in:frame)
        ctx.restoreGState()
        layout.draw(ctx)
    }

    static func writePNG(_ image: CGImage, url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL,"public.png" as CFString,1,nil) else {
            throw Problem("无法在这个文件夹中创建截图。")
        }
        CGImageDestinationAddImage(dest,image,nil)
        if !CGImageDestinationFinalize(dest) { throw Problem("写入 PNG 截图失败。") }
    }

    private static func generator(_ url: URL) -> AVAssetImageGenerator {
        let gen = AVAssetImageGenerator(asset:AVURLAsset(url:url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width:2400,height:2400)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        return gen
    }


    static func currentFrame(at time: Double, url: URL, movie: Movie, fallback: Face?) async throws -> Face? {
        let gen = generator(url)
        gen.maximumSize = CGSize(width:832,height:832)
        let (image,_) = try await gen.image(at:time.clamped(0,movie.duration-0.05).mediaTime)
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage:image).perform([request])
        guard let list = request.results else { return fallback }
        if list.count != 1 { return nil }
        let box = list[0].boundingBox
        return Face(x:box.midX,y:1-box.midY,w:box.width,h:box.height)
    }

    static func preview(url: URL, clip: Clip, layout: Lettering, band: Double?) async throws -> CGImage {
        let gen = generator(url)
        let (image,_) = try await gen.image(at:clip.start.mediaTime)
        var buffer = Data(count:stride)
        return try buffer.withUnsafeMutableBytes { bytes in
            let p = bytes.baseAddress!
            try compose(image,into:p,background:image,extensionBG:extensionImage(image),layout:layout,face:clip.face,band:band)
            guard let source = CGDataProvider(data:Data(bytes:p,count:stride) as CFData),
                  let result = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,
                                       space:rgb,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                                       provider:source,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
            else { throw Problem("生成预览失败。") }
            return result
        }
    }

    static func render(url: URL, output: URL, clip: Clip, movie: Movie, layout: Lettering,
                       band: Double?, poster: URL? = nil,
                       progress: @escaping ProgressHandler) async throws -> Rendered {
        let gen = generator(url)
        let d = clip.duration.clamped(0.01,movie.duration)
        let start = clip.start.clamped(0,movie.duration-d)
        let step = d / Double(count)
        let times = (0..<count).map { (start + step * Double($0)).mediaTime }
        progress(0,"选取清晰画面")
        let (still,_) = try await gen.image(at:times[0])
        let sides = extensionImage(still)
        var frames = Data(count:stride*count)
        var seen = Set<Int>()
        for await item in gen.images(for:times) {
            try Task.checkCancellation()
            switch item {
            case let .success(requested, image, _):
                let idx = Int(((requested.seconds-start)/step).rounded())
                guard idx >= 0 && idx < count else { continue }
                try frames.withUnsafeMutableBytes { b in
                    try autoreleasepool {
                        try compose(image,into:b.baseAddress!+stride*idx,background:still,extensionBG:sides,layout:layout,face:clip.face,band:band)
                    }
                }
                seen.insert(idx)
                if seen.count % 4 == 0 { progress(Double(seen.count)/Double(count)*0.76,"合成画面 · \(seen.count) / \(count)") }
            case let .failure(_, error): throw Problem("截取视频帧失败。"+error.localizedDescription)
            @unknown default: throw Problem("无法读取视频帧。")
            }
        }
        guard seen.count == count else { throw Problem("视频只有 \(seen.count) 帧可用，请改选取景时间。") }
        progress(0.78,"优化颜色与帧间变化")
        let tmp = output.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at:tmp) }
        let ok = frames.withUnsafeBytes { b in
            encode_loop_gif(tmp.path, b.bindMemory(to:UInt8.self).baseAddress, Int32(width),Int32(height),
                            Int32(count), Int32(delayCS), Int32(layout.stillY), 5, 6)
        }
        guard ok == 1 else { throw Problem("写入 GIF 失败，请检查目标文件夹的权限和可用空间。") }
        frames = Data()
        try Task.checkCancellation()
        progress(0.92,"核对尺寸、帧数和循环")
        let changed = try verify(tmp, poster:poster)
        let size = try tmp.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        try FileManager.default.moveItem(at:tmp,to:output)
        let result = Rendered(filename:output.lastPathComponent,start:start.millis,duration:d.millis,frameCount:count,
                              delayMS:delayCS*10,bytes:size,rows:layout.rows.map(\.text),font:layout.fontName,
                              size:layout.pointSize,framesChanged:changed)
        progress(1,"已完成")
        return result
    }


    @discardableResult static func verify(_ url: URL, poster: URL? = nil) throws -> Int {
        guard let input = CGImageSourceCreateWithURL(url as CFURL,nil), CGImageSourceGetCount(input) == count,
              let meta = CGImageSourceCopyProperties(input,nil) as? [String:Any],
              let loop = meta[kCGImagePropertyGIFDictionary as String] as? [String:Any],
              loop[kCGImagePropertyGIFLoopCount as String] as? Int == 0 else { throw Problem("GIF 帧数或循环设置校验失败。") }
        var last = [UInt8](), changed = 0
        for i in 0..<count {
            try autoreleasepool {
                guard let img = CGImageSourceCreateImageAtIndex(input,i,nil),img.width == width,img.height == height,
                      let props = CGImageSourceCopyPropertiesAtIndex(input,i,nil) as? [String:Any],
                      let gif = props[kCGImagePropertyGIFDictionary as String] as? [String:Any],
                      let delay = gif[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double,
                      abs(delay*100-Double(delayCS)) < 0.01 else { throw Problem("第 \(i+1) 帧无法解码或时长异常。") }
                if i==0, let poster { try writePNG(img,url:poster) }
                var small = [UInt8](repeating:0,count:108*68)
                small.withUnsafeMutableBytes { bytes in
                    let ctx = CGContext(data:bytes.baseAddress,width:108,height:68,bitsPerComponent:8,bytesPerRow:108,
                                        space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)
                    ctx?.draw(img,in:CGRect(x:0,y:0,width:108,height:68))
                }
                if !last.isEmpty && last != small { changed += 1 }
                last = small
            }
        }
        return changed
    }
}
