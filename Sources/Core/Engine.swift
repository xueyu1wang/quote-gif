import Foundation

private final class Stages: @unchecked Sendable {
    let log: ProgressHandler
    private let lock = NSLock()
    private var voice: Double = 0
    private var vision: Double = 0
    init(_ log: @escaping ProgressHandler) { self.log = log }
    func emit(speech: Bool, percent: Double, text: String) {
        lock.withLock {
            if speech { voice = max(voice,percent) } else { vision = max(vision,percent) }
            log(0.03 + 0.14*voice + 0.77*vision,text)
        }
    }
}

enum Engine {
    private static func listen(_ video: URL, movie: Movie, settings: Settings, enabled: Bool, stages: Stages) async throws -> ([Word], String?) {
        guard enabled else { stages.emit(speech:true,percent:1,text:"分析镜头"); return ([],nil) }
        do {
            let result = try await Transcribe.words(url:video,movie:movie,localeID:settings.language) { part,label in
                stages.emit(speech:true,percent:part,text:label)
            }
            stages.emit(speech:true,percent:1,text:"听写完成 · 正在比对画面")
            return (result,nil)
        } catch {
            try Task.checkCancellation()
            if settings.mode == .speech { throw error }
            stages.emit(speech:true,percent:1,text:"正在读取画面字幕")
            return ([],error.localizedDescription)
        }
    }


    static func prepare(video: URL, settings: Settings,
                        progress: @escaping ProgressHandler) async throws -> Project {
        progress(0,"检查本地视频")
        let movie = try await Movie.inspect(video)
        var notes: [String] = []
        var side = settings.subtitle ?? (settings.mode == .auto ? Sidecar.discover(video) : nil)
        var given = [Cue]()
        if let url = side {
            do { given = try Sidecar.load(url,duration:movie.duration) }
            catch {
                if settings.subtitle != nil { throw error }
                notes.append("同名字幕无法读取，已改用视频本身。"+error.localizedDescription)
                side = nil
            }
        }
        let root = Library.location(video:video,settings:settings)
        let key = try Library.key(url:video,sidecar:side,settings:settings)
        if !settings.refresh, let found = Library.cached(root,key:key,video:video,strict:settings.strict) {
            progress(1,"已载入上次识别结果")
            return found
        }
        let stages = Stages(progress)
        let enabled = given.isEmpty && movie.audio && settings.mode != .ocr
        progress(0.03,"定位画面字幕和人物")
        async let audio = listen(video,movie:movie,settings:settings,enabled:enabled,stages:stages)
        let scan = try await Scanner.scan(url:video,movie:movie) { part,label in
            stages.emit(speech:false,percent:part,text:label)
        }
        let (words,warning) = try await audio
        try Task.checkCancellation()
        if let warning { notes.append(warning) }
        progress(0.95,"核对原话和时间")
        let cues: [Cue]
        if !given.isEmpty {
            cues = given
            notes.append("采用外挂字幕《\(side!.lastPathComponent)》。")
        } else if settings.mode == .speech {
            cues = Transcript.spoken(words)
        } else {
            cues = Transcript.build(scan:scan,words:words,movie:movie)
        }
        guard !cues.isEmpty else {
            throw Problem(([warning].compactMap { $0 } + ["没有识别到可用的台词。请检查视频，或在旁边放置同名 SRT / VTT 后重试。"]).joined(separator:"\n"))
        }
        if cues.allSatisfy({ $0.source == "画面" }) { notes.append("仅从画面识别文字，请核对人名与数字。") }
        if cues.allSatisfy({ $0.source == "语音" }) { notes.append("仅从原声识别台词，请核对专有名词。") }
        progress(0.97,"挑选完整金句与连续镜头")
        let ranked = Quotes.ranked(cues:cues,scan:scan,movie:movie,limit:12,strict:settings.strict,taste:settings.taste)
        try Task.checkCancellation()
        guard !ranked.isEmpty else { throw Problem("未找到可以独立成句的台词，可尝试导入同名 SRT 或 VTT。") }
        let label = Host.defaultName(for:cues)
        let result = Analysis(movie:movie, cues:cues, candidates:ranked, bandTop:scan.bandTop,
                              speaker:label, notes:notes)
        let doc = Record(key:key,inputName:video.lastPathComponent,analysis:result)
        let p = try Library.create(root,video:video,record:doc,strict:settings.strict)
        progress(1,"已选出 \(ranked.count) 段金句")
        return p
    }

    struct Edits {
        var text: String?
        var speaker: String?
        var start: Double?
        var font = SubtitleFont.alibaba
        var isEdited: Bool { text != nil || speaker != nil || start != nil || font != .alibaba }
    }

    // Preview and export share the same time, crop and loop. A change to the
    // lettering alone should not jump to a different moment in the video.
    static func shot(_ project: Project, choice: Candidate, start: Double?, layout: Lettering) async throws -> Clip {
        let a = project.analysis
        try Task.checkCancellation()
        var clip = choice.clip
        if let requested = start {
            guard requested.isFinite && requested >= 0 && requested < a.movie.duration else { throw Problem("取景时间超出了视频长度。") }
            clip.start = requested
            clip.duration = min(ClipFinder.loop, a.movie.duration-requested)
            clip.face = try await Renderer.currentFrame(at:requested,url:project.url,movie:a.movie,fallback:clip.face)
        } else {
            if choice.id == 0, clip.face == nil {
                clip.face = try await Renderer.currentFrame(at:clip.start,url:project.url,movie:a.movie,fallback:nil)
            }
            clip = try await Loop.refine(clip,quote:choice,url:project.url,movie:a.movie,layout:layout,band:a.bandTop,strict:project.strict || choice.id == 0)
        }
        return clip
    }

    static func export(_ project: Project, choice: Candidate, edits: Edits = Edits(), previewClip: Clip? = nil,
                       progress: @escaping ProgressHandler) async throws -> Delivery {
        let a = project.analysis
        try Task.checkCancellation()
        if choice.id > 0, !edits.isEdited, let item = Library.previous(project,candidate:choice.id) {
            progress(1,"已找到原动图")
            return item
        }
        let text = edits.text ?? choice.text
        let name = edits.speaker.map(Host.name) ?? a.speaker
        let layout = try Lettering.make(text,speaker:name,font:edits.font)
        let clip: Clip
        if let previewClip { clip = previewClip }
        else {
            progress(0,"匹配循环首尾画面")
            clip = try await shot(project,choice:choice,start:edits.start,layout:layout)
        }
        try Task.checkCancellation()
        let stem = Library.freshFilename(project,rank:choice.id,edited:edits.isEdited,selectedAt:choice.start)
        let out = project.directory.appendingPathComponent(stem+".gif")
        let png = project.info.appendingPathComponent(stem+".png")
        let result = try await Renderer.render(url:project.url,output:out,clip:clip,movie:a.movie,layout:layout,
                                               band:a.bandTop,poster:png) { f,label in progress(0.18+f*0.80,label) }
        let delivery = Delivery(key:project.record.key,checksum:try Library.fingerprint(out),candidateID:choice.id,
                                start:choice.start,end:choice.end,text:text,speaker:name,video:project.url.lastPathComponent,
                                rendered:result)
        try jsonData(delivery,pretty:true).write(to:project.info.appendingPathComponent(stem+".json"),options:.atomic)
        progress(1,result.framesChanged == 0 ? "已保存 · 原片段画面静止" : "动图已保存")
        return delivery
    }
}
