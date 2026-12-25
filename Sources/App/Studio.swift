import SwiftUI
import AppKit
import AVKit
import UniformTypeIdentifiers

struct Draft: Equatable {
    var text = ""
    var speaker = ""
    var start = ""
    var font = SubtitleFont.alibaba
}

@MainActor final class Studio: ObservableObject {
    static let shared = Studio()
    @Published var source: URL?
    @Published var project: Project?
    private static let tasteKey = "shiju.localPreferences.v1"
    @Published var taste = (UserDefaults.standard.data(forKey:Studio.tasteKey).flatMap {
        try? JSONDecoder().decode(Taste.self,from:$0)
    } ?? Taste()) {
        didSet {
            if taste.votes.isEmpty { UserDefaults.standard.removeObject(forKey:Studio.tasteKey) }
            else if let data = try? JSONEncoder().encode(taste) { UserDefaults.standard.set(data,forKey:Studio.tasteKey) }
        }
    }
    @Published var voted = Set<Int>()
    func vote() {
        guard let item = choice else { return }
        let remove = voted.contains(item.id)
        taste.record(item,undo:remove)
        if remove { voted.remove(item.id) }
        else { voted.insert(item.id); taste.enabled = true }
    }
    func resetTaste() { voted = []; taste = Taste() }
    @Published var working = false
    @Published var step = ""
    @Published var progress = 0.0
    @Published var error: String?
    @Published var selected = 1
    @Published var draft = Draft() {
        didSet {
            if !changing { drafts[selected] = draft; preview() }
        }
    }
    @Published var query = ""
    @Published var previewImage: CGImage?
    @Published var previewError: String?
    @Published var previewing = false
    @Published var delivered = [Int:Delivery]()
    @Published var mode: Mode = .auto
    @Published var strict = false
    @Published var paused = false
    @Published var showingSource = false
    @Published var showingCues = false
    @Published var output: URL?
    @Published var thumbnail: CGImage?
    private var pending = [URL]()
    private var drafts = [Int:Draft]()
    private var saved = [Int:Draft]()
    private var automaticClips = [Int:Clip]()
    private var previewClip: Clip?
    private var changing = false
    private var job: Task<Void,Never>?
    private var check: Task<Void,Never>?
    private var token = UUID()

    var choice: Candidate? { project?.analysis.candidates.first(where:{ $0.id == selected }) }
    var current: Delivery? { saved[selected] == draft ? delivered[selected] : nil }
    var gif: URL? {
        guard let project, let current else { return nil }
        return project.path(for:current)
    }
    var original: Draft {
        Draft(text:choice?.text ?? "",speaker:project?.analysis.speaker ?? "",start:"")
    }
    var changed: Bool { draft != original }
    var start: Double {
        if let manual = Sidecar.seconds(draft.start) { return manual }
        return current?.rendered.start ?? previewClip?.start ?? automaticClips[selected]?.start ?? choice?.clip.start ?? 0
    }

    func choose() {
        guard !working else { return }
        let p = NSOpenPanel()
        p.title = "选取本地视频"
        p.allowedContentTypes = [.movie,.mpeg4Movie,.quickTimeMovie,.video]
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        p.prompt = "开始制作"
        if p.runModal() == .OK, let url = p.url { load(url) }
    }
    func chooseOutput() {
        let p = NSOpenPanel()
        p.title = "选取输出文件夹"
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "存到这里"
        if p.runModal() == .OK { output = p.url }
    }

    func open(_ urls: [URL]) {
        var queued = Set(pending.map(\.standardizedFileURL))
        if working, let source { queued.insert(source.standardizedFileURL) }
        let local = urls.filter { $0.isFileURL && queued.insert($0.standardizedFileURL).inserted }
        guard !local.isEmpty else { return }
        if working { pending += local }
        else {
            pending += Array(local.dropFirst())
            load(local[0])
        }
    }
    func cancel() {
        pending = []
        job?.cancel()
        check?.cancel()
        token = UUID()
        working = false
        if project == nil { source = nil }
    }

    private func reporter(id: UUID, offset: Double, range: Double) -> ProgressHandler {
        { [weak self] part, label in
            Task { @MainActor in
                guard let self, self.token == id, self.working else { return }
                let value = offset+range*part
                if value >= self.progress { self.progress = value; self.step = label }
            }
        }
    }

    private func begin(_ stage: String) -> UUID {
        check?.cancel()
        token = UUID()
        working = true
        error = nil
        previewing = false
        progress = 0
        step = stage
        return token
    }

    private func finish(_ id: UUID, error message: String? = nil) {
        guard token == id else { return }
        working = false
        error = message
        if message == nil, !pending.isEmpty { load(pending.removeFirst()) }
        else if message != nil { pending = [] }
    }


    func load(_ url: URL, fresh: Bool = false) {
        if working { return }
        let id = begin("读取视频")
        query = ""
        voted = []
        selected = 1
        source = url
        project = nil
        thumbnail = nil
        previewImage = nil
        delivered = [:]
        saved = [:]
        drafts = [:]
        automaticClips = [:]
        previewClip = nil
        let settings = Settings(directory:output,mode:mode,refresh:fresh,strict:strict,taste:taste)
        let preparation = reporter(id:id,offset:0,range:0.88)
        let saving = reporter(id:id,offset:0.88,range:0.12)
        Task {
            let g = AVAssetImageGenerator(asset:AVURLAsset(url:url))
            g.maximumSize = CGSize(width:1000,height:740)
            g.appliesPreferredTrackTransform = true
            if let (im,_) = try? await g.image(at:0.9.mediaTime), id == token { thumbnail = im }
        }
        job = Task {
            do {
                let p = try await Engine.prepare(video:url,settings:settings,progress:preparation)
                try Task.checkCancellation()
                guard token == id, let first = p.analysis.candidates.first else { return }
                let output = try await Engine.export(p,choice:first,progress:saving)
                try Task.checkCancellation()
                guard token == id else { return }
                install(p,first:output)
                finish(id)
            } catch is CancellationError { finish(id) }
            catch { finish(id,error:error.localizedDescription) }
        }
    }

    private func rememberShot(_ item: Delivery, in p: Project) {
        guard var clip = p.analysis.candidates.first(where:{ $0.id == item.candidateID })?.clip else { return }
        clip.start = item.rendered.start
        clip.duration = item.rendered.duration
        automaticClips[item.candidateID] = clip
    }

    func install(_ p: Project, first: Delivery) {
        project = p
        selected = first.candidateID
        delivered = [selected:first]
        rememberShot(first,in:p)
        saved = [selected:original]
        drafts = saved
        changing = true
        draft = original
        changing = false
        previewError = nil
        paused = false
        Task {
            let found = await Task.detached(priority:.utility) {
                p.analysis.candidates.dropFirst().compactMap { Library.previous(p,candidate:$0.id) }
            }.value
            guard p.directory == project?.directory else { return }
            for result in found where delivered[result.candidateID] == nil {
                let k = result.candidateID
                delivered[k] = result
                rememberShot(result,in:p)
                saved[k] = Draft(text:result.text,speaker:result.speaker ?? "",start:"")
                if k == selected { preview() }
            }
        }
    }

    func select(_ id: Int) {
        guard !working else { return }
        paused = false
        selected = id
        draft = drafts[id] ?? original
    }

    func chooseRange(_ range: ClosedRange<Int>) {
        guard let p = project else { return }
        do {
            let custom = try Selection.make(project:p,indices:range)
            var r = p.record
            r.analysis.candidates.removeAll { $0.id == 0 }
            r.analysis.candidates.insert(custom,at:0)
            project = Project(url:p.url,directory:p.directory,record:r,strict:p.strict)
            voted.remove(0)
            drafts[0] = nil
            saved[0] = nil
            delivered[0] = nil
            automaticClips[0] = nil
            showingCues = false
            query = ""
            select(0)
        } catch { self.error = error.localizedDescription }
    }

    func adjustTime(_ delta: Double) {
        guard let movie = project?.analysis.movie else { return }
        draft.start = String(format:"%.2f",(start+delta).clamped(0,movie.duration-min(2.82,movie.duration)))
    }

    func home() {
        cancel()
        project = nil
        source = nil
        thumbnail = nil
        previewImage = nil
    }
    func reveal() {
        if let gif { NSWorkspace.shared.activateFileViewerSelecting([gif]) }
        else if let url = project?.directory { NSWorkspace.shared.open(url) }
    }


    func preview() {
        check?.cancel()
        previewImage = nil
        previewError = nil
        previewClip = nil
        guard let p = project, let c = choice, gif == nil else { previewing = false; return }
        let edit = draft
        let label = edit.speaker == original.speaker ? p.analysis.speaker : edit.speaker
        previewing = true
        check = Task {
            do {
                try await Task.sleep(for:.milliseconds(240))
                let layout = try Lettering.make(edit.text,speaker:label,font:edit.font)
                let clip: Clip
                if edit.start.isEmpty, let saved = automaticClips[c.id] {
                    clip = saved
                } else {
                    let requested = Sidecar.seconds(edit.start)
                    if !edit.start.isEmpty && requested == nil {
                        throw Problem("请输入有效时间，例如 01:20.5。")
                    }
                    clip = try await Engine.shot(p,choice:c,start:requested,layout:layout)
                    try Task.checkCancellation()
                    if requested == nil { automaticClips[c.id] = clip }
                }
                let img = try await Renderer.preview(url:p.url,clip:clip,layout:layout,band:p.analysis.bandTop)
                try Task.checkCancellation()
                previewClip = clip
                previewImage = img
                previewing = false
            } catch {
                guard !Task.isCancelled else { return }
                previewError = error.localizedDescription
                previewing = false
            }
        }
    }

    func export() {
        guard let p = project, let c = choice, !working, !previewing, previewError == nil else { return }
        let edit = draft
        let frame = previewClip
        var options = Engine.Edits()
        options.font = edit.font
        if edit.text != original.text { options.text = edit.text }
        if edit.speaker != original.speaker { options.speaker = edit.speaker }
        if !edit.start.isEmpty {
            guard let time = Sidecar.seconds(edit.start) else { error = "取景时间格式有误。"; return }
            options.start = time
        }
        let id = begin("正在导出")
        let saving = reporter(id:id,offset:0,range:1)
        job = Task {
            do {
                let out = try await Engine.export(p,choice:c,edits:options,previewClip:frame,progress:saving)
                try Task.checkCancellation()
                guard token == id else { return }
                saved[c.id] = edit
                delivered[c.id] = out
                paused = false
                finish(id)
            } catch is CancellationError { finish(id) }
            catch { finish(id,error:error.localizedDescription) }
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func application(_ sender: NSApplication, open urls: [URL]) {
        Studio.shared.open(urls)
        NSApp.activate(ignoringOtherApps:true)
    }
}
