import CoreGraphics
import CoreText
import Foundation
import ImageIO

@main struct Regression {
    static func main() throws {
        var count = 0
        func expect(_ condition: Bool, _ note: String) throws {
            guard condition else { throw Problem("检查失败 · "+note) }
            count += 1
        }
        try expect(Sidecar.seconds("01:02:03,250") == 3723.25,"SRT 时间")
        try expect(Sidecar.seconds("00:35.9") == 35.9,"VTT 时间")
        try expect(Sidecar.seconds("-3") == nil && Sidecar.seconds("nan") == nil,"无效时间")
        let captions = """
        WEBVTT

        00:01.000 --> 00:03.200 align:start
        <v 小林>什么才算找到答案？

        00:03.200 --> 00:05.800
        <v 小陈>不是背得多，

        00:05.800 --> 00:08.000
        小陈：而是能说清楚。
        """
        let cues = try Sidecar.parse(captions.replacingOccurrences(of:"\n",with:"\r\n"),duration:7.2)
        try expect(cues.count == 3 && cues[2].end == 7.2 && cues[0].speaker == "小林","裁切和识别说话人")
        let read = try Sidecar.parse(Sidecar.srt(cues),duration:7.2)
        try expect(read == cues,"SRT 往返")
        let joined = Quotes.join(cues[...])
        try expect(joined == "小林：什么才算找到答案？\n小陈：不是背得多，而是能说清楚。","合并同一说话人的台词")
        let layout = try Lettering.make(joined,speaker:nil)
        try expect(layout.rows.count == 2 && layout.rows[0].ink != layout.rows[1].ink,"说话人颜色")
        try expect(layout.fontName == "AlibabaPuHuiTi_3_65_Medium","默认使用普惠体 3.0 的 65 Medium")
        let font = try SubtitleFont.alibaba.face(size:36)
        let characters = Array("@我就是老任：字幕测试。".utf16)
        var glyphs = [CGGlyph](repeating:0,count:characters.count)
        try expect(CTFontGetGlyphsForCharacters(font,characters,&glyphs,characters.count) &&
                   glyphs.allSatisfy({ $0 > 0 }),"署名和字幕均有真实字形")
        try expect(Host.defaultName(for:[Cue(start:0,end:1,text:"早上好")]) == "@我就是老任","单人默认署名")
        try expect(Host.defaultName(for:cues) == nil,"命名对话不附加默认名")
        let named = try Sidecar.parse(captions.replacingOccurrences(of:"小林",with:"主持人"),duration:7.2)
        let both = try Lettering.make(Quotes.join(named[...]),speaker:nil)
        try expect(both.rows[0].text == "@我就是老任：什么才算找到答案？" && both.rows[1].speaker == "小陈","仅替换主持人")
        let reloaded = try Sidecar.parse(Sidecar.srt(named),duration:7.2)
        try expect(named == reloaded,"带 @ 账号的 VTT 转 SRT 往返")
        let aliases = ["主持人","老任","@老任","@我就是老任","Host","主播","老任（主持人）"]
        try expect(aliases.allSatisfy { Sidecar.separate($0+"：老任说得对。").0 == Host.signature },"规范化主持人署名")
        let labels = try Lettering.make("老任：老任说得对。\n@小李：我也这样想。",speaker:Host.signature)
        try expect(labels.rows.map(\.text) == ["@我就是老任：老任说得对。","@小李：我也这样想。"],"不重复署名、不改嘉宾和台词内容")
        let hidden = try Lettering.make("老任：早上好！\n小林：你好！",speaker:"")
        try expect(hidden.rows.map(\.text) == ["早上好！","小林：你好！"],"隐藏主持人时仍保留其他人")
        let plain = try Command.parse(["测试.mp4","--font","阿里巴巴普惠 Medium"])
        try expect(plain.edits.font == .alibaba && !plain.edits.isEdited,"指定默认字体可复用成品")
        let alternate = try Command.parse(["测试.mp4","--font","pingfang"])
        try expect(alternate.edits.font == .pingfang && alternate.edits.isEdited,"更换字体会另存")
        try expect((try? Command.parse(["测试.mp4","--font","missing"])) == nil,"阻止错误字体静默回退")
        let long = try Lettering.make("风从山谷里吹过。\n云在天边停下来。\n下一场雨快来了。\n我们还有一点时间。",speaker:"小林")
        try expect(long.stillY == 518 && long.rows.count == 4,"四行模板与参考图一致")
        let separated = try Lettering.make("一辆车能不能满足全家人的出行需求，不能光看轴距和空间，还得看看 ET5T 在路上真正的表现。",speaker:"小陈")
        try expect(separated.rows.contains { $0.text.contains("ET5T") },"英文型号不能被拆开")
        try expect(separated.rows.allSatisfy { $0.bounds.width < 1001 && $0.bounds.height < 55 },"文字安全边距")
        try expect((try? Lettering.make("一\n二\n三\n四\n五",speaker:nil)) == nil,"过多换行明确报错")
        try expect((try? Lettering.make("",speaker:nil)) == nil,"空白字幕报错")
        let words = Array("这不是一次普通的比赛").enumerated().map { i,c in
            Word(start:Double(i)/5,end:Double(i+1)/5,text:String(c),confidence:1)
        }
        let match = Transcript.align("一次普通的比赛",with:words,near:0.6)
        try expect(match.similarity == 1 && match.words.first?.start == 0.6 && match.words.last?.end == 2,"字级时间对齐")
        let movie = Movie(duration:7.2,width:1920,height:1080,fps:30,audio:true)
        let empty = Scan(samples:[],bandTop:nil,step:0.4)
        let choices = Quotes.ranked(cues:cues,scan:empty,movie:movie)
        try expect(choices.first?.text == joined,"优先完整问答")
        try expect(choices.allSatisfy { $0.clip.start >= 0 && $0.clip.start + $0.clip.duration <= movie.duration },"取景不越界")
        let args = try Command.parse(["--count","2","--mode","ocr","--","-本地 示例.mp4"])
        try expect(args.inputs.count == 1 && args.count == 2 && args.settings.mode == .ocr,"命令行参数")
        try expect((try? Command.parse(["测试.mp4","--pick","0"])) == nil,"错误的候选编号")


        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:temp) }
        let out = temp.appendingPathComponent("动图测试.gif")
        let w = 152, h = 112, locked = 81
        var bytes = [UInt8](repeating:0,count:w*h*4*47)
        for i in 0..<47 {
            for y in 0..<h {
                for x in 0..<w {
                    let j = 4*(x+w*(i*h+y))
                    let time = y >= locked ? 0 : i
                    bytes[j] = UInt8(truncatingIfNeeded:x + 7*time)
                    bytes[j+1] = UInt8(truncatingIfNeeded:y*3 + x*time)
                    bytes[j+2] = UInt8(truncatingIfNeeded:x*y + time*x + 37*y)
                    bytes[j+3] = 255
                }
            }
        }
        let encoded = bytes.withUnsafeBufferPointer { raw in
            encode_loop_gif(out.path,raw.baseAddress,Int32(w),Int32(h),47,6,Int32(locked),5,6)
        }
        try expect(encoded == 1,"GIF 写入")
        guard let src = CGImageSourceCreateWithURL(out as CFURL,nil) else { throw Problem("读取测试 GIF 失败。") }
        try expect(CGImageSourceGetCount(src) == 47,"GIF 帧数")
        var base: [UInt8] = []
        var change = 0, stable = true
        for i in 0..<47 {
            guard let img = CGImageSourceCreateImageAtIndex(src,i,nil) else { throw Problem("第 \(i) 帧无法解码") }
            var raw = [UInt8](repeating:0,count:w*h*4)
            raw.withUnsafeMutableBytes { b in
                let ctx = CGContext(data:b.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
                ctx.draw(img,in:CGRect(x:0,y:0,width:w,height:h))
            }
            if i == 0 { base = raw }
            else {
                if base != raw { change += 1 }
                if base[(locked*w*4)...] != raw[(locked*w*4)...] { stable = false }
            }
        }
        try expect(change == 46,"上方动画变化")
        try expect(stable,"下方字幕稳定")
        let rec = Record(key:"测试",inputName:"测试.mp4",analysis:Analysis(movie:movie,cues:cues,candidates:choices,
                                                                      bandTop:nil,speaker:nil,notes:[]))
        let p1 = try Library.create(temp.appendingPathComponent("成品"),video:out,record:rec,strict:false)
        let p2 = try Library.create(temp.appendingPathComponent("成品"),video:out,record:rec,strict:false)
        try expect(p1.directory != p2.directory,"不会覆盖同名项目")
        try expect(Library.cached(p1.directory,key:"测试",video:out,strict:false)?.directory.lastPathComponent == p2.directory.lastPathComponent,
                   "重用最近一次完成的识别")
        try expect(Library.cached(p1.directory,key:"不同",video:out,strict:false) == nil,"不误用不相关视频的识别")
        let path = p1.directory.appendingPathComponent("01-金句.gif")
        try FileManager.default.copyItem(at:out,to:path)
        func cachedItem(_ face:String, speaker:String?, stem:String = "01-金句") throws -> Delivery? {
            let item = Delivery(key:rec.key,checksum:try Library.fingerprint(path),candidateID:1,
                start:0,end:7.2,text:choices[0].text,speaker:speaker,video:"测试.mp4",
                rendered:Rendered(filename:stem+".gif",start:0,duration:2.82,frameCount:47,
                    delayMS:60,bytes:0,rows:[],font:face,size:36,framesChanged:46))
            try jsonData(item).write(to:p1.info.appendingPathComponent(stem+".json"))
            return Library.previous(p1,candidate:1)
        }
        let oldFace = try cachedItem(SubtitleFont.hand.postScript,speaker:nil)
        let oldLabel = try cachedItem(SubtitleFont.alibaba.postScript,speaker:"老任")
        let matching = try cachedItem(SubtitleFont.alibaba.postScript,speaker:nil)
        try expect(oldFace == nil && oldLabel == nil && matching != nil,"只复用字体和署名一致的动图")
        let copy = "01-金句 (2)"
        try FileManager.default.copyItem(at:path,to:p1.directory.appendingPathComponent(copy+".gif"))
        _ = try cachedItem(SubtitleFont.alibaba.postScript,speaker:nil,stem:copy)
        try Data("已被用户修改".utf8).write(to:path)
        try expect(Library.previous(p1,candidate:1)?.rendered.filename == copy+".gif","保留已有文件并复用后续带编号的有效版本")
        try expect(Double.greatestFiniteMagnitude.clock == "––:––","超出范围的时间不会导致显示异常")
        let selected = try Selection.make(project:p1,indices:0...2)
        try expect(selected.id == 0 && selected.text == joined && selected.end == 7.2,"逐句选段")
        try expect((try? Selection.make(project:p1,indices:1...4)) == nil,"阻止越界选段")
        let rangeArgs = try Command.parse(["测试.mp4","--cues","1-3"])
        try expect(rangeArgs.span == 0...2,"从 1 开始的字幕编号")
        try expect((try? Command.parse(["测试.mp4","--cues","4-2"])) == nil,"拒绝逆序范围")
        let within = ClipFinder(scan:empty,movie:movie).find(start:1.4,end:1.9,strict:true)
        try expect(within.start >= 1.4-0.001 && within.start+within.duration <= 1.901,"短区间严格取景")
        var taste = Taste()
        let example = choices[0]
        let voteScore = { (p:Taste) in p.bonus(reason:example.reason,count:example.text.key.count) }
        try expect(voteScore(taste) == 0,"未投票时不改变顺序")
        taste.record(example)
        let saved = String(decoding:try jsonData(taste),as:UTF8.self)
        try expect(voteScore(taste)>0 && !saved.contains("小林") && !saved.contains("答案"),"偏好只记录类别")
        taste.enabled = false
        try expect(voteScore(taste) == 0,"暂停偏好")
        taste.record(example,undo:true)
        try expect(taste.votes.isEmpty,"撤销偏好")
        let bad = try Command.parse(["--cues","1","a.mp4"])
        try expect(bad.span == 0...0,"单条字幕选择")
        print("通过 \(count) 项检查")
    }
}
