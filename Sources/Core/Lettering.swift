import Foundation
import CoreText
import CoreGraphics

struct Lettering {
    static let white = CGColor(srgbRed:1, green:1, blue:1, alpha:1)
    static let shades = [CGColor(srgbRed:1, green:198/255, blue:101/255, alpha:1),
                         CGColor(srgbRed:151/255, green:202/255, blue:230/255, alpha:1),
                         CGColor(srgbRed:153/255, green:222/255, blue:178/255, alpha:1)]
    struct Row {
        let text: String
        let speaker: String?
        let ink: CGColor
        let path: CGPath
        let name: CGPath?
        let bounds: CGRect
    }

    let rows: [Row]
    let lineHeight: Int
    let fontName: String
    let pointSize: Double
    var stillY: Int { 680 - (rows.count-1)*lineHeight }

    static func make(_ text: String, speaker: String?, font style: SubtitleFont = .alibaba) throws -> Lettering {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty, !text.key.isEmpty else { throw Problem("请提供要显示的金句。") }
        guard lines.count <= 4, text.count <= 220 else { throw Problem("金句最多显示四行，请精简内容或减少手动换行。") }
        let paragraphs = lines.map { Sidecar.separate($0) }
        let hasLabels = paragraphs.contains { $0.0 != nil }
        let explicit = speaker?.trimmingCharacters(in: .whitespacesAndNewlines)
        var spans = [(String?,String)]()
        for (i,p) in paragraphs.enumerated() {
            var label = p.0
            if (i == 0 && !hasLabels || label == Host.signature), let explicit {
                label = explicit.isEmpty ? nil : Host.name(explicit)
            }
            spans.append((label,p.1))
        }
        let startSize: Int = text.key.count <= 22 ? 40 : (text.key.count < 55 ? 36 : 33)
        for size in stride(from: startSize, through: 26, by: -1) {
            let font = try style.face(size:CGFloat(size))
            var layout = [(String?,String)]()
            for (name, paragraph) in spans {
                let label = name.map { $0+"：" } ?? ""
                let parts = wrap(paragraph, name: label, font: font, allowShort: lines.count > 1)
                for (i,p) in parts.enumerated() { layout.append((i==0 ? name : nil,p)) }
            }
            if layout.count > 4 || layout.isEmpty { continue }
            var colors = [String:CGColor]()
            var rows = [Row]()
            for (name, fragment) in layout {
                let prefix = name.map { $0+"：" } ?? ""
                let ink: CGColor
                if let name {
                    ink = colors[name] ?? shades[colors.count%shades.count]
                    colors[name] = ink
                } else { ink = white }
                let first = makeGlyphs(prefix,font:font,shift:0)
                let body = makeGlyphs(fragment,font:font,shift:first.advance)
                let bounds = prefix.isEmpty ? body.path.boundingBoxOfPath :
                    first.path.boundingBoxOfPath.union(body.path.boundingBoxOfPath)
                guard bounds.isFiniteRect, bounds.width <= 1000 else { break }
                rows.append(Row(text:prefix+fragment, speaker:name, ink:ink, path:body.path,
                                name:prefix.isEmpty ? nil : first.path, bounds:bounds))
            }
            if rows.count == layout.count {
                let h = rows.count >= 4 ? 54 : rows.count == 3 ? 62 : 68
                return Lettering(rows:rows,lineHeight:h,fontName:CTFontCopyPostScriptName(font) as String,pointSize:Double(size))
            }
        }
        throw Problem("这段文字在四行内放不下。请删减文字或减少手动换行。")
    }


    private static func line(_ string: String, _ font: CTFont) -> CTLine {
        let attrs = [NSAttributedString.Key(kCTFontAttributeName as String):font]
        return CTLineCreateWithAttributedString(NSAttributedString(string:string, attributes:attrs))
    }

    private static func makeGlyphs(_ text: String, font: CTFont, shift: Double) -> (path: CGPath, advance: Double) {
        let path = CGMutablePath()
        let l = line(text,font)
        for run in CTLineGetGlyphRuns(l) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = attributes[kCTFontAttributeName] as! CTFont
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating:0,count:count)
            var positions = [CGPoint](repeating:.zero,count:count)
            CTRunGetGlyphs(run,CFRange(location:0,length:0),&glyphs)
            CTRunGetPositions(run,CFRange(location:0,length:0),&positions)
            for i in 0..<count {
                if let p = CTFontCreatePathForGlyph(runFont,glyphs[i],nil) {
                    path.addPath(p,transform:CGAffineTransform(translationX:positions[i].x+shift,y:positions[i].y))
                }
            }
        }
        return (path,CTLineGetTypographicBounds(l,nil,nil,nil))
    }

    // Global line breaking, with large penalties for separating Latin model
    // names and placing closing punctuation or a lone particle on the next line.
    private static func wrap(_ text: String, name: String, font: CTFont, allowShort: Bool) -> [String] {
        let chars = Array(text)
        let n = chars.count
        if n < 2 { return [text] }
        let fontSize = Double(CTFontGetSize(font))
        let words = line(text,font)
        var prefix: [Double] = [0]
        var index = 0
        for c in chars {
            index += String(c).utf16.count
            prefix.append(Double(CTLineGetOffsetForStringIndex(words,index,nil))/fontSize)
        }
        let label = CTLineGetTypographicBounds(line(name,font),nil,nil,nil)/fontSize
        let total = prefix[n]+label
        let width = 990/fontSize
        let fewest = max(1, Int(ceil(total/width)))
        if fewest > 4 { return Array(repeating:"",count:5) }
        let ideal = min(4, max(fewest, allowShort ? 1 : (total < 15 ? 1 : (total < 36 ? 2 : total < 57 ? 3 : 4))))
        let closing = "，。！？；：、）》”’…,.!?:;)]】"
        let open = "《“‘（(【["
        var breaks = Array(repeating:0.0,count:n+1)
        for j in 1..<n {
            let left = chars[j-1], right = chars[j]
            let after = String(chars[j..<min(n,j+6)])
            let before = String(chars[max(0,j-5)..<j])
            if closing.contains(right) || open.contains(left) { breaks[j] = 1e5 }
            else if "。！？.!?".contains(left) { breaks[j] = -14 }
            else if "，；：,;:".contains(left) { breaks[j] = -10 }
            else if left.isWhitespace || right.isWhitespace || left == "、" { breaks[j] = -2 }
            else if left.isASCII && right.isASCII { breaks[j] = 1600 }
            else if after.starts(["但是","但","而是","可是","反而","也不","就是","在于","当然","从来","都","也会","正在","变得","原来","因为","所以","其实","时候","也就","才","没有","总是","能不能","就能","还要","这个","就会","是为了","还是","最终","应该","只会","而且","现在","更是"]) { breaks[j] = -6 }
            else if "了的着是吗啊呢吧、".contains(right) || "不一在和把让每很而为有更比或要这到那就才可".contains(left) { breaks[j] = 35 }
            else if before.ends(["用户","对于","如果","选择","产品","时代","时候","人们","设计","我们","今天","市场","很多人"]) { breaks[j] = -3 }
            else { breaks[j] = 6 }
        }
        for count in ideal...4 {
            let goal = total / Double(count)
            var costs = Array(repeating: Array(repeating: Double.infinity,count:n+1),count:count+1)
            var prev = Array(repeating:Array(repeating:0,count:n+1),count:count+1)
            costs[0][0] = 0
            for k in 1...count {
                for j in 1...n {
                    for i in 0..<j where costs[k-1][i].isFinite {
                        let units = prefix[j]-prefix[i] + (i == 0 ? label : 0)
                        if units > width || units < 0 { continue }
                        let delta = units-goal
                        let cost = costs[k-1][i]+delta*delta*0.185+breaks[j]+(units < 5 && count > 1 ? 25 : 0)
                        if cost < costs[k][j] { costs[k][j]=cost; prev[k][j]=i }
                    }
                }
            }
            if costs[count][n].isFinite && costs[count][n] < 1e5 {
                var result = [String]()
                var j = n
                for k in (1...count).reversed() {
                    let i = prev[k][j]
                    let r = String(chars[i..<j]).trimmingCharacters(in:.whitespaces)
                    if !r.isEmpty { result.insert(r,at:0) }
                    j = i
                }
                return result
            }
        }
        return Array(repeating:"",count:5)
    }


    func draw(_ ctx: CGContext) {
        let fromBottom = 680-stillY
        ctx.saveGState()
        let base = CGFloat(fromBottom)
        let fade = CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(), colors:[CGColor(gray:0,alpha:0),
                               CGColor(gray:0,alpha:0.16),CGColor(gray:0,alpha:0.67)] as CFArray,
                             locations:[0,0.43,1])!
        ctx.drawLinearGradient(fade,start:CGPoint(x:0,y:base+CGFloat(lineHeight)*1.92),
                               end:CGPoint(x:0,y:base),options:[])
        for i in rows.indices.dropFirst() {
            let rect = CGRect(x:0, y:Double(fromBottom-i*lineHeight),width:1080,height:Double(lineHeight))
            ctx.setFillColor(CGColor(gray:0,alpha:i%2 == 0 ? 0.61:0.55))
            ctx.fill(rect)
            ctx.setFillColor(CGColor(gray:1,alpha:0.18))
            ctx.fill(CGRect(x:0,y:rect.maxY-1,width:1080,height:1))
        }
        let black = CGColor(gray:0.015,alpha:1)
        for (i,row) in rows.enumerated() {
            let x = (540-row.bounds.midX).rounded()
            let y = (base + CGFloat(lineHeight)*(0.5-CGFloat(i)) - row.bounds.midY).rounded()
            ctx.saveGState()
            ctx.translateBy(x:x,y:y)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.setShadow(offset:CGSize(width:0,height:-1),blur:3,color:CGColor(gray:0,alpha:0.75))
            ctx.setStrokeColor(black)
            ctx.setLineWidth(5.1)
            ctx.addPath(row.path)
            if let label = row.name { ctx.addPath(label) }
            ctx.strokePath()
            ctx.setShadow(offset:.zero,blur:0,color:nil)
            ctx.setLineWidth(0.48)
            func fill(_ path: CGPath, _ color: CGColor) {
                ctx.setStrokeColor(color); ctx.setFillColor(color)
                ctx.addPath(path)
                ctx.drawPath(using:fontName == SubtitleFont.hand.postScript ? .fillStroke : .fill)
            }
            fill(row.path,Self.white)
            if let label = row.name { fill(label,row.ink) }
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }
}

private extension CGRect {
    var isFiniteRect: Bool { !isNull && !isInfinite && width > 0 && height > 0 }
}
