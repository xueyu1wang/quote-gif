import Foundation

enum Sidecar {
    static func discover(_ video: URL) -> URL? {
        let base = video.deletingPathExtension()
        return ["srt","vtt","zh.srt","zh-CN.srt","zh.vtt","zh-CN.vtt"].lazy
            .map { base.appendingPathExtension($0) }.first { FileManager.default.isReadableFile(atPath: $0.path) }
    }

    static func seconds(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            .split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var value = 0.0
        for part in parts {
            guard let n = Double(part), n.isFinite, n >= 0 else { return nil }
            value = value * 60 + n
        }
        return value.isFinite ? value : nil
    }

    static func load(_ url: URL, duration: Double) throws -> [Cue] {
        let data = try Data(contentsOf: url)
        let utf16 = data.starts(with: [0xff,0xfe]) || data.starts(with: [0xfe,0xff])
        guard let contents = String(data: data, encoding: utf16 ? .utf16 : .utf8) else {
            throw Problem("请将字幕另存为 UTF-8 或 UTF-16 文件。")
        }
        return try parse(contents, duration: duration)
    }

    static func parse(_ contents: String, duration: Double) throws -> [Cue] {
        let lines = contents.replacingOccurrences(of: "\u{feff}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var cues: [Cue] = []
        for (i,line) in lines.enumerated() where line.contains("-->") {
            let parts = line.components(separatedBy: "-->")
            guard parts.count == 2, let stamp = parts[1].split(whereSeparator: \.isWhitespace).first,
                  let a = seconds(parts[0]), let b = seconds(String(stamp)), b > a, a < duration else { continue }
            var blocks = [String]()
            for row in lines.dropFirst(i+1) {
                if row.isEmpty || row.contains("-->") { break }
                blocks.append(row)
            }
            let text = blocks.joined(separator: "\n")
                .replacingOccurrences(of: #"<v(?:\.[^ >]+)? ([^>]+)>"#, with: "$1：", options: .regularExpression)
                .replacingOccurrences(of: #"<[^>]*>|\{\\[^}]*\}"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&nbsp;", with: " ")
            for row in text.components(separatedBy: "\n") {
                let (name, body) = separate(row)
                guard !body.isEmpty else { continue }
                cues.append(Cue(start: a, end: min(duration,b), text: body, speaker: name))
            }
        }
        if cues.isEmpty { throw Problem("字幕没有与视频时间相符的有效内容。") }
        return cues.sorted { $0.start < $1.start }
    }

    static func separate(_ row: String) -> (String?,String) {
        let raw = row.trimmingCharacters(in: .whitespacesAndNewlines)
        if let ix = raw.firstIndex(where: { $0 == "：" || $0 == ":" }) {
            let lead = raw[..<ix].trimmingCharacters(in: CharacterSet(charactersIn: " -—【】[]"))
            let body = raw[raw.index(after: ix)...].trimmingCharacters(in: .whitespaces)
            let name = Host.name(lead)
            let handle = name.first == "@" || name.first == "＠"
            let letters = name.dropFirst(handle ? 1 : 0)
            if !body.isEmpty && (1...(handle ? 24 : 8)).contains(letters.count) &&
                (letters.first?.isLetter == true || handle) &&
                letters.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "·" || (handle && $0 == "_") }) {
                return (name,body)
            }
        }
        return (nil,raw)
    }

    static func srt(_ cues: [Cue]) -> String {
        func stamp(_ t: Double) -> String {
            let ms = Int((t*1000).rounded())
            return String(format:"%02d:%02d:%02d,%03d",ms/3600000,ms/60000%60,ms/1000%60,ms%1000)
        }
        return cues.enumerated().map { i,c in
            let name = c.speaker.map { $0+"：" } ?? ""
            return "\(i+1)\n\(stamp(c.start)) --> \(stamp(c.end))\n\(name)\(c.text)\n"
        }.joined(separator: "\n")
    }
}
