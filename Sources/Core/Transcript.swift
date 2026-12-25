import Foundation

extension String {
    var key: String { lowercased().filter { $0.isLetter || $0.isNumber } }
    func starts(_ list: [String]) -> Bool { list.contains(where: hasPrefix) }
    func ends(_ list: [String]) -> Bool { list.contains(where: hasSuffix) }
    func has(_ list: [String]) -> Bool { list.contains(where: contains) }
    func cleaned() -> String {
        var line = trimmingCharacters(in: CharacterSet(charactersIn: " 。,，-*•©|—“”\t\n"))
        line = line.replacingOccurrences(of: #"(?<=[\p{Han}])\s+|\s+(?=[\p{Han}])"#, with: "", options: .regularExpression)
        if line.hasPrefix("（"), !line.contains("）") { line.removeFirst() }
        if line.hasPrefix("《《") { line.removeFirst() }
        return line
    }
}

enum Transcript {
    struct Cluster {
        var start, end: Double
        var hits: [LineHit]
    }
    struct Match {
        var words: [Word]
        var similarity: Double
        var text: String { words.map(\.text).joined() }
    }

    // Fuzzy matching allows a glyph to flicker without inventing a new subtitle.
    static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let x = Array(a), y = Array(b)
        if x.isEmpty || y.isEmpty { return 0 }
        var row = Array(0...y.count)
        for i in x.indices {
            var diagonal = row[0]
            row[0] = i+1
            for j in y.indices {
                let old = row[j+1]
                row[j+1] = min(diagonal + (x[i] == y[j] ? 0 : 1), row[j]+1, old+1)
                diagonal = old
            }
        }
        return 1 - Double(row[y.count])/Double(max(x.count,y.count))
    }

    static func clusters(_ scan: Scan, duration: Double) -> [Cluster] {
        var groups = [Cluster]()
        for frame in scan.samples {
            guard let hit = frame.caption, hit.text.key.count >= 1 else { continue }
            let start = max(0, frame.time - scan.step/2)
            let end = min(frame.time + scan.step/2, duration)
            if let prev = groups.last, start-prev.end < scan.step*1.6,
               let seed = prev.hits.first, similarity(seed.text.key,hit.text.key) >= 0.58 {
                groups[groups.count-1].end = end
                groups[groups.count-1].hits.append(hit)
            } else { groups.append(Cluster(start: start, end: end, hits: [hit])) }
        }
        return groups
    }

    // Semi-global alignment. Both ends of the word window are free so even
    // when subtitles lead the voice, the most likely spoken interval wins.
    static func align(_ key: String, with words: [Word], near start: Double) -> Match {
        let a = Array(key)
        let tokens = words.enumerated().flatMap { i,w in w.text.key.map { ($0,i) } }
        guard !a.isEmpty, !tokens.isEmpty, a.count <= 200 else { return Match(words: [], similarity: 0) }
        var row = Array(repeating: 0, count: tokens.count+1)
        var begin = Array(0...tokens.count)
        for i in a.indices {
            var d = row[0], b = begin[0]
            row[0] = i+1
            for j in tokens.indices {
                let cost = d + (tokens[j].0 == a[i] ? 0 : 1)
                let old = row[j+1], oldBegin = begin[j+1]
                if cost <= min(old,row[j])+1 { row[j+1] = cost; begin[j+1] = b }
                else if old < row[j] { row[j+1] = old+1 }
                else { row[j+1] = row[j]+1; begin[j+1] = begin[j] }
                d = old; b = oldBegin
            }
        }
        var best = Match(words: [], similarity: 0)
        var bestCost = Double.infinity
        for j in 1...tokens.count where begin[j] < j {
            let left = tokens[begin[j]].1, right = tokens[j-1].1
            let cost = Double(row[j]) + 0.32 * abs(words[left].start-start)
            if cost < bestCost {
                bestCost = cost
                best = Match(words: Array(words[left...right]), similarity: 1-Double(row[j])/Double(max(a.count, j-begin[j])))
            }
        }
        return best
    }


    // Correct only when the soundtrack supports the change. In particular,
    // do not replace a model name or a numeral with an acoustic homophone.
    private static func combine(_ printText: String, match: Match, agreement: Double) -> String {
        let sound = match.text.cleaned()
        let key = sound.key
        if key.isEmpty || key == printText.key || match.similarity < 0.56 { return printText }
        let a = Array(printText), b = Array(sound)
        if a.allSatisfy(\.isLetter) && b.allSatisfy(\.isLetter) && b.allSatisfy({ !$0.isASCII }) {
            if key.replacingOccurrences(of:"的",with:"") == printText.key.replacingOccurrences(of:"的",with:""),
               b.count > a.count { return sound }
            if b.count == a.count {
                var result = a
                for i in a.indices where b[i] != a[i] && !a[i].isASCII {
                    if (b[i] == "的" && "白自时的够钓眗朐盷昀晌旳鮑".contains(a[i])) ||
                        (agreement < 0.44 && match.similarity > 0.83 && !match.words.isEmpty) {
                        result[i] = b[i]
                    }
                }
                return String(result)
            }
        }
        if a.count >= b.count+3 && b.count >= 5 && printText.hasPrefix(sound) { return sound }
        return printText
    }

    static func build(scan: Scan, words: [Word], movie: Movie) -> [Cue] {
        let groups = clusters(scan, duration: movie.duration)
        var captions = [Cue]()
        var pointer = 0
        for group in groups {
            while pointer < words.count && words[pointer].end < group.start-1.2 { pointer += 1 }
            let local = Array(words.dropFirst(pointer).prefix { $0.start < group.end+1.2 })
            let options = Dictionary(grouping: group.hits) { $0.text.cleaned() }
            var bestScore = -1.0, best: Cue?
            for text in options.keys.sorted() where !text.key.isEmpty {
                guard let votes = options[text] else { continue }
                let hit = align(text.key, with: local, near: group.start)
                let fraction = Double(votes.count)/Double(group.hits.count)
                // A longer version fully confirmed by speech restores short particles
                // such as 的, which Vision can miss against a bright background.
                let complete = options.keys.contains { short in
                    text.count > short.count && text.key.contains(short.key) && !short.key.isEmpty
                } && hit.similarity > 0.985
                let score = (complete ? 0.34 : 0) + fraction*0.26 + (votes.map(\.confidence).max() ?? 0)*0.10 +
                    hit.similarity*0.85 + min(Double(text.count),20)*0.007
                if score <= bestScore { continue }
                let sustained = group.hits.count >= 2 || group.end-group.start >= 0.67
                let aligned = hit.similarity >= 0.55
                if !aligned && !sustained && !words.isEmpty { continue }
                if !sustained && text.key.count < 2 && !aligned { continue }
                if !local.isEmpty && hit.similarity < 0.32 && (fraction < 0.74 || group.hits.count < 3) { continue }
                if group.end-group.start > 18 && !aligned { continue }
                let t0 = aligned ? hit.words.first?.start ?? group.start : group.start
                let t1 = aligned ? hit.words.last?.end ?? group.end : group.end
                var fused = combine(text, match: hit, agreement: fraction)
                if let mark = fused.firstIndex(of: "*"), fused.distance(from: fused.startIndex, to: mark) >= 4 {
                    fused = String(fused[..<mark])
                }
                if fused.contains("《《") { fused = fused.replacingOccurrences(of: "《《", with: "《") }
                let confidence = aligned ? min(1, 0.48+hit.similarity*0.45+fraction*0.1) :
                    ((local.isEmpty && sustained) ? 0.8 : 0.45)
                bestScore = score
                best = Cue(start: t0.millis, end: min(movie.duration,t1).millis, text: fused,
                           confidence: confidence.millis, source: aligned ? "画面＋语音" : "画面")
            }
            if let result = best, result.end > result.start { captions.append(result) }
        }
        if captions.isEmpty || (scan.bandTop == nil && !words.isEmpty && captions.count < 4) {
            return spoken(words)
        }

        // Supply phrases where a title, a table, or a cut entirely hid the subtitle.
        var cues = [Cue]()
        var cursor = 0.0, wi = 0
        for next in captions.sorted(by: { $0.start < $1.start }) + [Cue(start: movie.duration, end: movie.duration, text: "")] {
            if next.start-cursor >= 0.85 {
                while wi < words.count && words[wi].start < cursor-0.04 { wi += 1 }
                let extra = words.dropFirst(wi).prefix { $0.start < next.start-0.055 }
                if extra.map(\.text).joined().key.count >= 3 { cues += spoken(Array(extra)) }
            }
            if next.text.isEmpty { continue }
            if let last = cues.last, next.start < last.end + 0.38 && similarity(next.text.key, last.text.key) > 0.76 {
                if next.confidence > last.confidence { cues[cues.count-1].text = next.text }
                cues[cues.count-1].end = max(last.end, next.end)
            } else {
                if !cues.isEmpty, next.start < cues.last!.end {
                    if next.end <= cues.last!.end { continue }
                    if next.start > cues.last!.start { cues[cues.count-1].end = next.start }
                    else { cues.removeLast() }
                }
                cues.append(next)
            }
            cursor = max(cursor, next.end)
        }
        return cues
    }


    static func spoken(_ words: [Word]) -> [Cue] {
        var cues = [Cue](), current = [Word]()
        var line = ""
        func commit() {
            defer { current.removeAll(keepingCapacity: true); line = "" }
            guard let first = current.first, let last = current.last, !line.key.isEmpty, last.end > first.start else { return }
            let q = current.map(\.confidence).reduce(0,+)/Double(current.count)
            cues.append(Cue(start: first.start, end: last.end, text: line.trimmingCharacters(in: .whitespacesAndNewlines),
                            confidence: (0.88*q).millis, source: "语音"))
        }
        for (i,word) in words.enumerated() {
            if word.text.key.isEmpty {
                if !line.isEmpty {
                    line += word.text
                    if word.text.has(["。","！","？","!","?","，",",","；","."]) { commit() }
                }
                continue
            }
            if let prev = current.last {
                let next = words[i..<min(words.count,i+5)].map(\.text).joined()
                let pause = word.start - prev.end
                let link = next.starts(["但","不过","所以","因为","其实","而是","为什么","如果","那就是","这就是","也就是说","无论","你会发现","从来","可是","我们","现在","首先","其次","最后","第一","第二","第三"])
                let completed = line.count >= 5 && line.ends(["了","呢","啊","吗","呀","吧"]) &&
                    !next.starts(["一个","一些","一件","一种","这么","很多","它","所有","什么","这","这个","超过","更","没有","大家","自己","以后","之后","多少","几","再"])
                if pause > 0.44 || (line.count >= 6 && link) || completed ||
                    (line.count >= 11 && (line.ends(["了","呢","吧","啊","的时候","的人","来说","的是","的原因"]) || prev.end-prev.start > 0.33)) ||
                    (line.count >= 18 && !word.text.starts(["的","了","呢","吗","吧"])) { commit() }
            }
            if word.text.first?.isASCII == true && line.last?.isASCII == true &&
                line.last?.isLetter == true && word.text.first?.isLetter == true { line += " " }
            current.append(word)
            line += word.text
        }
        commit()
        return cues
    }
}
