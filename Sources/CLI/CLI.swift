import Foundation

struct Command {
    static let usage = """
    拾句 · 本地视频转金句 GIF

    ./quote-gif 视频.mp4 [其他视频.mov ...] [选项]

    --output 文件夹     指定成品所在的父目录。默认使用视频旁的「金句动图」
    --count 3          每条视频导出排名靠前的 3 个不同段落，默认 1 个，最多 12 个
    --list             仅分析和列出候选，保存逐句字幕与时间
    --pick 2           只导出第 2 条
    --cues 12-16       用逐句字幕中第 12 至 16 条自选连续原话
    --speaker 名字      指定主持人署名，默认 @我就是老任，传空字符串则隐藏
    --font alibaba     字幕字体，默认阿里巴巴普惠 Medium，另可选 hand、pingfang
    --text "原话"       替换这一条的文字，支持手动换行及「姓名：台词」
    --start 04:33.5    固定取景起点，也可填秒数
    --strict           尽量只用原话区间内的画面
    --mode auto        auto 结合字幕和原声，speech 仅用听写，ocr 仅用画面文字
    --subtitle 路径     指定 SRT 或 VTT，默认寻找视频同名字幕
    --language zh-CN   使用已经安装的系统离线语音包
    --refresh          重新分析，保留之前的输出
    --json             将机器可读的结果输出到标准输出
    --help             显示此说明
    """

    var inputs = [URL](), settings = Settings(), edits = Engine.Edits()
    var span: ClosedRange<Int>?
    var pick: Int?, count = 1, list = false, json = false

    static func parse(_ arguments: [String]) throws -> Command {
        var request = Command()
        var iter = arguments.makeIterator()
        func value(_ arg: String) throws -> String {
            guard let v = iter.next() else { throw Problem("\(arg) 后缺少参数。") }
            return v
        }
        func path(_ s: String) -> URL {
            URL(fileURLWithPath:(s as NSString).expandingTildeInPath).standardizedFileURL
        }
        var literal = false
        while let arg = iter.next() {
            if literal { request.inputs.append(path(arg)); continue }
            switch arg {
            case "--": literal = true
            case "--output": request.settings.directory = path(try value(arg))
            case "--subtitle": request.settings.subtitle = path(try value(arg))
            case "--language": request.settings.language = try value(arg)
            case "--cues":
                let spec = try value(arg).split(separator:"-",omittingEmptySubsequences:false)
                guard (1...2).contains(spec.count),let lo = Int(spec[0]), let hi = Int(spec.last!), lo>0,hi>=lo else {
                    throw Problem("请按 12-16 这样的格式填写字幕序号。")
                }
                request.span = (lo-1)...(hi-1)
            case "--speaker": request.edits.speaker = try value(arg)
            case "--font": request.edits.font = try SubtitleFont.parse(value(arg))
            case "--text": request.edits.text = try value(arg)
            case "--start":
                guard let t = Sidecar.seconds(try value(arg)) else { throw Problem("取景时间应为秒数或 时:分:秒。") }
                request.edits.start = t
            case "--mode":
                guard let mode = Mode(rawValue:try value(arg)) else { throw Problem("模式应为 auto、ocr 或 speech。") }
                request.settings.mode = mode
            case "--strict": request.settings.strict = true
            case "--refresh": request.settings.refresh = true
            case "--list": request.list = true
            case "--json": request.json = true
            case "--pick","--count":
                guard let n = Int(try value(arg)), (1...12).contains(n) else { throw Problem("\(arg) 需要 1 到 12 的整数。") }
                if arg == "--count" { request.count = n } else { request.pick = n }
            default:
                if arg.hasPrefix("-") { throw Problem("未知选项 \(arg)，可用 --help 查看。") }
                request.inputs.append(path(arg))
            }
        }
        guard !request.inputs.isEmpty else { throw Problem("需要至少一个视频路径。") }
        if request.inputs.count > 1 && (request.settings.subtitle != nil || request.edits.text != nil || request.edits.start != nil) {
            throw Problem("自定义字幕、文字或取景时间时，请一次指定一个视频。")
        }
        if request.span != nil && (request.count > 1 || request.pick != nil || request.list || request.inputs.count > 1) {
            throw Problem("自选字幕区间时，请指定一个视频，且不要同时指定其他候选。")
        }
        if request.count > 1 && (request.pick != nil || request.edits.text != nil || request.edits.start != nil) {
            throw Problem("指定某一条、自定义文字或取景时间时，请导出单条。")
        }
        return request
    }

    struct Report: Encodable {
        let video, folder: String
        let candidates: [Candidate]
        let notes: [String]
        let exports: [Delivery]
    }
    private static func log(_ line: String) {
        FileHandle.standardError.write(Data((line+"\n").utf8))
    }
    private final class Printer: @unchecked Sendable {
        let lock = NSLock()
        var last = -5
        func show(_ percent: Double, label: String) {
            lock.withLock {
                let n = Int(percent*100)
                if n >= last+5 || n == 100 {
                    last = n
                    Command.log(String(format:"%3d%%  ",n)+label)
                }
            }
        }
    }


    static func run(_ args: [String]) async -> Int32 {
        if args.contains("--help") || args.contains("-h") || args.isEmpty {
            print(usage)
            return args.isEmpty ? 2 : 0
        }
        do {
            let request = try parse(args)
            var result = [Report]()
            var failed = false
            for url in request.inputs {
                do {
                    log("正在处理 \(url.lastPathComponent)")
                    let progress = Printer()
                    let p = try await Engine.prepare(video:url,settings:request.settings) { f,label in progress.show(f,label:label) }
                    var exports = [Delivery]()
                    for note in p.analysis.notes { log(note) }
                    if request.list && !request.json {
                        for c in p.analysis.candidates {
                            print(String(format:"%02d  ",c.id)+"\(c.start.clock) – \(c.end.clock)    \(c.text)")
                        }
                    }
                    if !request.list {
                        let choices = p.analysis.candidates
                        if let pick = request.pick, pick > choices.count { throw Problem("该视频只有 \(choices.count) 条候选。") }
                        let use: [Candidate]
                        if let span = request.span { use = [try Selection.make(project:p,indices:span)] }
                        else { use = request.pick.map { [choices[$0-1]] } ?? Array(choices.prefix(request.count)) }
                        for c in use {
                            let bar = Printer()
                            log((c.id == 0 ? "自选" : "第 \(c.id) 条")+"  \(c.start.clock) – \(c.end.clock)  \(c.text)")
                            let file = try await Engine.export(p,choice:c,edits:request.edits) { f,label in bar.show(f,label:label) }
                            exports.append(file)
                            if !request.json { print(p.path(for:file).path) }
                        }
                    }
                    result.append(Report(video:url.path,folder:p.directory.path,candidates:p.analysis.candidates,
                                         notes:p.analysis.notes,exports:exports))
                } catch {
                    log("\(url.lastPathComponent) 处理失败。\(error.localizedDescription)")
                    failed = true
                }
            }
            if request.json { FileHandle.standardOutput.write(try jsonData(result,pretty:true)) }
            return failed ? 1 : 0
        } catch {
            log(error.localizedDescription)
            return 2
        }
    }
}
