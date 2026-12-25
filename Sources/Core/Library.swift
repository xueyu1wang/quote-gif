import Foundation
import CryptoKit

enum Mode: String, Codable, CaseIterable { case auto, speech, ocr }

struct Settings {
    var directory: URL?
    var subtitle: URL?
    var language = "zh-CN"
    var mode = Mode.auto
    var refresh = false
    var strict = false
    var taste = Taste()
}

struct Record: Codable {
    let key: String
    let inputName: String
    var analysis: Analysis
}

struct Delivery: Codable {
    let key, checksum: String
    let candidateID: Int
    let start, end: Double
    let text: String
    let speaker: String?
    let video: String
    let rendered: Rendered
}

struct Project {
    let url: URL
    let directory: URL
    let record: Record
    let strict: Bool
    var analysis: Analysis { record.analysis }
    var info: URL { directory.appendingPathComponent("资料",isDirectory:true) }
    func path(for item: Delivery) -> URL { directory.appendingPathComponent(item.rendered.filename) }
}

enum Library {
    private static let fm = FileManager.default

    static func fingerprint(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom:file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount:4*1024*1024), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data:data)
        }
        return hash.finalize().map { String(format:"%02x", $0) }.joined()
    }

    static func key(url: URL, sidecar: URL?, settings: Settings) throws -> String {
        let source = try fingerprint(url)
        let captions = try sidecar.map { try fingerprint($0) } ?? "-"
        return ["v4", source, captions, settings.language, settings.mode.rawValue,
                settings.strict ? "strict" : "nearby"].joined(separator:"|")
    }

    static func location(video: URL, settings: Settings) -> URL {
        let base = settings.directory ?? video.deletingLastPathComponent().appendingPathComponent("金句动图",isDirectory:true)
        let stem = String(video.deletingPathExtension().lastPathComponent.prefix(65))
        return base.appendingPathComponent(stem.isEmpty ? "未命名视频" : stem,isDirectory:true)
    }

    // Only reuse project-owned files. Never replace an unrelated directory.
    static func cached(_ root: URL, key: String, video: URL, strict: Bool) -> Project? {
        let parent = root.deletingLastPathComponent()
        let prefix = root.lastPathComponent
        guard let entries = try? fm.contentsOfDirectory(at:parent,includingPropertiesForKeys:nil) else { return nil }
        let candidates = entries.filter { $0.lastPathComponent == prefix || $0.lastPathComponent.hasPrefix(prefix+" (") }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
        for dir in candidates {
            let url = dir.appendingPathComponent("资料/识别.json")
            guard let data = try? Data(contentsOf:url),
                  let record = try? JSONDecoder().decode(Record.self,from:data), record.key == key,
                  !record.analysis.candidates.isEmpty, !record.analysis.cues.isEmpty,
                  record.analysis.speaker == Host.defaultName(for:record.analysis.cues) else { continue }
            return Project(url:video,directory:dir,record:record,strict:strict)
        }
        return nil
    }


    static func create(_ root: URL, video: URL, record: Record, strict: Bool) throws -> Project {
        try fm.createDirectory(at:root.deletingLastPathComponent(),withIntermediateDirectories:true)
        var dir = root
        for n in 1...10000 {
            if n > 1 { dir = root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent+" (\(n))",isDirectory:true) }
            do {
                try fm.createDirectory(at:dir,withIntermediateDirectories:false)
            } catch {
                if fm.fileExists(atPath:dir.path) && n < 10000 { continue }
                throw error
            }
            break
        }
        let project = Project(url:video,directory:dir,record:record,strict:strict)
        try fm.createDirectory(at:project.info,withIntermediateDirectories:false)
        try Sidecar.srt(record.analysis.cues).write(to:project.info.appendingPathComponent("逐句字幕.srt"),atomically:true,encoding:.utf8)
        var text = "《\(record.inputName)》\n\n"
        text += "每条时间指原话所在区间。动图可另取邻近人物镜头，实际画面时间见各 GIF 的导出记录。\n"
        if let label = record.analysis.speaker { text += "主持人默认署名为「\(label)」。\n" }
        for note in record.analysis.notes { text += note+"\n" }
        for c in record.analysis.candidates {
            text += "\n\(String(format:"%02d",c.id))   \(c.start.clock) – \(c.end.clock)   \(c.reason)\n\(c.text)\n"
        }
        try text.write(to:project.info.appendingPathComponent("候选金句.txt"),atomically:true,encoding:.utf8)
        try jsonData(record,pretty:true).write(to:project.info.appendingPathComponent("识别.json"),options:.atomic)
        return project
    }

    static func previous(_ p: Project, candidate id: Int) -> Delivery? {
        let stem = String(format:"%02d",id)+"-金句"
        guard let candidate = p.analysis.candidates.first(where:{ $0.id == id }),
              let names = try? fm.contentsOfDirectory(atPath:p.info.path) else { return nil }
        // A user may have kept an older GIF in place. Reuse a verified
        // numbered replacement instead of generating a third copy every time.
        let matches = names.filter { name in
            if name == stem+".json" { return true }
            guard name.hasPrefix(stem+" ("), name.hasSuffix(").json") else { return false }
            return Int(name.dropFirst(stem.count+2).dropLast(6)).map { $0 > 1 } ?? false
        }.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        for name in matches {
            let file = p.info.appendingPathComponent(name)
            guard let data = try? Data(contentsOf:file), let item = try? JSONDecoder().decode(Delivery.self,from:data),
                  p.record.key == item.key, item.candidateID == id, item.text == candidate.text,
                  item.speaker == p.analysis.speaker, item.rendered.font == SubtitleFont.alibaba.postScript,
                  item.rendered.filename == file.deletingPathExtension().lastPathComponent+".gif",
                  let checksum = try? fingerprint(p.path(for:item)), checksum == item.checksum else { continue }
            return item
        }
        return nil
    }

    static func freshFilename(_ p: Project, rank: Int, edited: Bool, selectedAt: Double) -> String {
        let base = rank == 0 ? "自选-"+selectedAt.clock.replacingOccurrences(of:":",with:"-") :
            String(format:"%02d",rank) + (edited ? "-自选" : "-金句")
        var result = base, n = 2
        while fm.fileExists(atPath:p.directory.appendingPathComponent(result+".gif").path) ||
              fm.fileExists(atPath:p.info.appendingPathComponent(result+".json").path) ||
              fm.fileExists(atPath:p.info.appendingPathComponent(result+".png").path) {
            result = "\(base) (\(n))"
            n += 1
        }
        return result
    }
}
