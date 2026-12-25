import Foundation

enum Quotes {
    private static let endings = ["。","！","？","!","?","；","…","."]
    private static let pivots = ["但","反而","却","而是","而非","不是","而在","只是","不过","其实","可是","所以","甚至","相反","换句话说","结果","最终","反过来","另一方面","要知道"]
    private static let questions = ["什么","为什么","怎么","如何","多大","有没有","到底","谁","会不会","能不能","是不是","凭什么","究竟","要不要","多少"]
    private static let ordinals = ["第一","第二","第三","第四","第五","首先","其次","最后"]
    private static let dependent = ["但","而是","却","然后","以及","也","又","都","从而","更","才","和","或者","让那些","既","就能","就让","这个","这一","这就","那就","这里","这些","那种","他们","它","因此","再加","还有","仍然","甚至","因为","而且","同时","并","相匹配","那么","还是","那都是","是因为","才是","这也","这样","这其实","这可能","这反而","肯定要","能否","才会","比如","至于","看的","提到","还有","所有的","现在其实","从来就","越来越","需要","也就是说"]
    private static let trailing = ["的","是","跟","都","有一个","就","到","得","了一个","在","对于","能够","还有","可以","之后","如果","可能","而是","时候","来说","而言","当中","来讲","而已吗","因此","所以","因为","其实","不仅","但是","为什么","虽然","之所以","里面","想要","需要","没有必要","发现","主要","为了","其中","之前","看起来","带来","是因为","能承载","更大的","让","那些","这件事","我们认为","我们觉得","以下两类","接下来","一种","当然可以","很多人","从","以及","还是","也就是","去","一个","部分","非常","比如","那就是"]
    private static let skip = ["关注我","点赞","转发","一键三连","订阅","本期","欢迎","大家好","下期","评论区","扫码","点击链接","记得","好久不见","我们就来","打个广告","我们来看","本视频","大家理了","表格","谢谢大家"]
    private static func removeListPrefix(_ text: String) -> String {
        guard let prefix = ordinals.first(where: text.hasPrefix) else { return text }
        var rest = String(text.dropFirst(prefix.count))
        if rest.hasPrefix("就是") && rest.count >= 6 { rest = String(rest.dropFirst(2)) }
        if rest.starts(["台","个","款","种","位","次","名","步","年","类","代","届","件","天","点","批","部","辆","家","张","组","期","季","项","轮","站","手","只","款","梯队","印象","时间","原则","性","次","排","眼","反应","笔","人","阶段","关键词"]) || rest.count < 2 { return text }
        return rest.trimmingCharacters(in: CharacterSet(charactersIn: "、： ，,"))
    }
    private static func question(_ line: String) -> Bool {
        line.ends(["吗","么呢","呢？","?","？"]) || (line.has(questions) && !line.has(["无论","不知道","不管","发现","要看","没有多少","我们关心","不在乎","不关注","都要","这就是","好像"]))
    }

    private static func punctuation(_ left: String, _ right: String, soFar: String, pause: Double, embedded: Bool) -> String {
        if left.ends(endings+["，",",","、","：","—","”"]) { return "" }
        if left.last?.isASCII == true && left.last?.isLetter == true && right.first?.isASCII == true && right.first?.isLetter == true { return " " }
        if left.ends(["没有变","不会变","不一样"]) && right.starts(["在","从","这","那","所以"]) { return "。" }
        if right.starts(["而传统","这可能","就图","不差","这就是","这或许","这大概"]) { return "，" }
        if question(left) && (right.starts(["我","就","这","那","答案","我们","因为","是","其实","当然","并","可能"]) || left.ends(["吗","呢"])) { return "？" }
        if pause >= 0.58 || left.ends(["了","没变","终结","不够用","有意思","不在意","买单","档次"]) && !right.starts(pivots+["吗","吧","呢","嘛"]) { return "。" }
        if right.starts(pivots+["无论","即便","既然","要是","如果","其实","不过","多一种","这种","我们认为","这才","我觉得","这就是","咱们","最后","实际上","总之"]) { return "，" }
        if right.starts(["就能","就会","就只能","都会"]) && (left.count > 6 || soFar.has(["只要","既然","无论","还是","如果"])) { return "，" }
        if left.ends(["时候","而言","来说","的话","之后","之前","市场里","路线上","一起","时代","情况下","问题","才发现","们认为","认为啊","开始时"]) { return "，" }
        if left.count > 1 && right.hasPrefix(String(left.suffix(2))) { return "，" }
        if right.has(["就是","代表了"]) && left.count >= 5 && !left.ends(["不","其实","我们","才"]) { return "，" }
        if left.ends(["的话","为了","的","想","得","让","要","该","是","过","一个","些","这","到","必要","有","跟","从","把","覆盖","所谓","那个"]) { return "" }
        if pause > 0.20 && !right.starts(["都","和","也","是","才"]) { return "，" }
        if embedded && right.starts(["也","那","当然","我们","用户","大家","在","比如","其实"]) && left.count >= 8 { return "，" }
        return ""
    }


    static func join(_ section: ArraySlice<Cue>) -> String {
        var lines = [String](), line = ""
        for i in section.indices {
            let c = section[i]
            var phrase = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if i == section.startIndex && c.source != "字幕" { phrase = removeListPrefix(phrase)
                if phrase.hasPrefix("所以") && phrase.count >= 6 { phrase.removeFirst(2) }
            }
            if i == section.startIndex || (c.speaker != nil && c.speaker != section[i-1].speaker) {
                if !line.isEmpty { lines.append(line) }
                line = (c.speaker.map { $0+"：" } ?? "") + phrase
            } else {
                let prev = section[i-1]
                line += punctuation(prev.text, phrase, soFar: line, pause: c.start-prev.end, embedded: c.source != "字幕")
                line += phrase
            }
        }
        if !line.isEmpty { lines.append(line) }
        if let last = lines.last, !last.ends(endings+["”","」","’","…"]) {
            let tail = last.components(separatedBy: CharacterSet(charactersIn: "。？！")).last ?? ""
            if question(tail) && !tail.has(["不在意","不关注","我觉得","并不","有没有必要","为的是","还是不够","而是","都没","有一个","都为","去买单"]) { lines[lines.count-1] += "？" }
        }
        return lines.joined(separator:"\n").trimmingCharacters(in: CharacterSet(charactersIn: "，,、 "))
    }

    struct Draft {
        let start, end, rank: Double
        let reason, text, source: String
    }

    // Rank structural evidence rather than generating or paraphrasing the quotation.
    private static func evaluate(_ slice: ArraySlice<Cue>, previous: Cue?, next: Cue?, titles: [String]) -> Draft? {
        guard let first = slice.first, let last = slice.last else { return nil }
        let text = join(slice)
        let k = text.key
        let n = k.count
        guard (10...96).contains(n), text.filter({ $0 == "\n" }).count <= 3, !text.has(skip) else { return nil }
        let a = first.text, b = last.text
        let start = first.start, end = last.end
        let confidence = slice.map(\.confidence).reduce(0,+)/Double(slice.count)
        let low = slice.map(\.confidence).min() ?? 0
        if low < 0.54 || text.has(["*","©","�","←","→","□","■"]) { return nil }
        var s = 8 - abs(Double(n)-47)/7 + (confidence-0.9)*26 + (low-0.8)*9
        var signals = [(Double,String)]()
        func bonus(_ points: Double, _ reason: String) { s += points; signals.append((points,reason)) }
        if first.start <= 0.12 { s += 2 }
        if previous == nil || start - previous!.end >= 0.24 || previous!.text.ends(endings) { s += 4 }
        if previous?.text.ends(["了","吧","呢","嘛","啊"]) == true && !a.starts(dependent) { s += 3 }
        if first.source == "语音" && slice.count > 1 && a.hasSuffix("了") && !slice[slice.startIndex+1].text.starts(pivots) { s -= 9 }
        if next == nil || next!.start-end >= 0.24 || b.ends(endings) { s += 5 }
        if a.starts(dependent) { s -= 13 }
        if a.starts(["而","甚至","这","那","也是","真正","就是","接下来","现在","所以","只是","已经","在这","有些","都","就","对这","在如今","你会","只会","可以","让","会","还是","再","大家都","更多","过去也","大多数","能","还","也","倒是","既可以","肯定","只能","当时","到底","可是","更加","非常","什么","才","作为","让我","当然","真正","是","相对","看起来","正在","其实就是","需要","都为","通过"]) { s -= 8 }
        if a.starts(["所以","对于"]) { s += 2 }
        if a.starts(ordinals) || a.starts(["如果","即便","一般","无论","我们认为","传统","你以为","我认为","有人说","问题是","许多人","很多","大家以为","对于","所有","没有","与其"]) { s += 5 }
        if a.starts(["并不","没有必要","不是","别","永远不"]) && a.count > 4 { s += 6 }
        if previous?.text.ends(["是","的","想","没有必要","如果","虽然","但","发现","认为","他说","包括","想要","可以","这些","需要","就","然后","这","而","让","还有","把","以及","所谓","都是","其实","的用户","真正","让你","既然","一个"]) == true &&
            first.start-previous!.end < 0.3 && !a.starts(ordinals) { s -= 6 }
        let nominalEnd = b.hasSuffix("的") && (b.has(["不是","就是","是用","来的","不够","一样","自己","重要","正确","做的"]) || text.has(["才是","不是用"]))
        if b.ends(trailing) && !nominalEnd { s -= 14 }
        if b.ends(["的原因","的产品","这件事","最重要的原因","就是","好在呢","其实呢","最近两年","这个问题","和我们","一种","的问题"]) { s -= 10 }
        if b.hasPrefix("而") && !b.has(["并","不","都","会","是","能"]) { s -= 4 }
        if a.hasPrefix("所以") && a.count >= 6 { s += 4 }
        if slice.count > 1, slice[slice.startIndex+1].text.starts(["所以","而且","然而","这就是"]) &&
            !a.starts(["因为","如果","只要","一旦"]) && !a.ends(["了","。","？","！"]) { s -= 14 }
        if slice.dropFirst().contains(where: { $0.text.starts(["我当","我曾","我自己","本期","所以大家","最近我们","这一次","例如","比如","今天我们"]) }) { s -= 8 }
        if slice.count > 1, let before = slice.dropLast().last, before.text.ends(["？","呢"]) && question(before.text) && !b.starts(["就","这","那","答案","因为","我","也","其实","是"]) { s -= 10 }
        if a.starts(["越","而是","而且","其实就","从而","又","再","整个","他还"]) { s -= 5 }
        if b.ends(["了","吗","呢","啊","吧","？","。","！"]) { s += 2.6 }
        if let next {
            if next.text.starts(["但","而是","可是","却","而非","甚至","才","所以","因为","只不过","就能","其实就是","就让","就会","就只能","那就","也没有","如果说","还是","也就是说","或者","都","这时候","需要","而且","还有","也能","又能"]) && next.start-end < 0.24 { s -= 8 }
            if next.text.starts(ordinals + ["所以","我们","比如","而在","其实对于","无论","这是","如果","现在我们","至于","今天","这就是","接下来","当然"]) { s += 3.5 }
        }
        if slice.dropFirst().contains(where: { $0.text.starts(ordinals) }) { s -= 16 }
        if text.has(["其实对于","我们自己","我自己","我当时","在这里","咱们就","而这次","而我们"]) && !a.starts(["其实对于","我自己","我当时"]) { s -= 4 }
        let names = Set(slice.compactMap(\.speaker))
        if names.count > 1 { bonus(9, "对话") }
        if n > 76 { s -= Double(n-76)*0.45 }
        if (54...84).contains(n),text.contains("。"), (text.has(["无论","不管","一旦","即便","既然","虽然"]) && text.has(["都","还是","只要","就会","但","仍然"])) {
            bonus(9.3, "完整论述")
        }
        if a.count <= 6 && slice.dropFirst().first?.text.hasPrefix("而在") == true { s -= 13 }
        if a.first?.isNumber == true && a.has(["那批","那种","这个","那类"]) { s -= 12 }
        if a.count <= 7 && a.contains("也") && a.hasSuffix("了") && (previous?.text.hasSuffix("了") ?? false) { s -= 8 }
        if n < 17 && !nominalEnd { s -= 4 }
        if k.filter(\.isNumber).count > 6 { s -= 7 }
        if k.filter({ $0.isASCII && $0.isLetter }).count > 11 { s -= 6 }
        if slice.count > 7 { s -= 1.4*Double(slice.count-7) }


        let body = text.components(separatedBy: "？")
        let turn = text.has(["，但","，可是","，然而","，而是","，反而","，相反","，不过","，却","，只是","，而非","，但是","，并不"])
        let contrast = text.has(["不是","没有必要","不需要","不是说","并不","用不着","绝不","不代表","无需","却没有","反而","从来不","不会","不等于","未必","根本","不可能","不值","不一定","不用"])
        if turn { bonus(8, "观点转折") }
        if turn && contrast { bonus(6, "反差") }
        if text.has(["不是","并不","不在于"]) && text.has(["而是","在于","而在于","相反"]) { bonus(10,"对比") }
        if text.has(["从来","一直","曾经","以为","表面","往往","看似","明明"]) && contrast { bonus(9,"反常识") }
        if text.has(["没有必要","不等于","没必要","不代表","不一定","不是所有","未必","不能说明","不需要","不要为了"]) {
            bonus(6,"鲜明观点")
        }
        if text.has(["但没有必要","却不需要","但不代表","但不等于","但没必要","并不意味着","但不意味着"]) &&
            text.has(["可以","当然","的确","确实","虽然","能够","足够","本来","可能","完全"]) { bonus(9,"取舍") }
        if text.has(["走向","改变了","正在","终结","归根结底","变得","真正的","本质","代价","关键","意味着","决定了","永远","往往","绝不是","将会","代表了","最重要","天生","注定","打破","一旦","终于","根本","最大的","核心","唯一","时代","只有","取决于","仍然","才是"]) { bonus(5,"判断") }
        if text.has(["只要","既然","因为","之所以","如果","一旦","多一","少一"]) && text.has(["就能","就会","所以","就是因为","才能","才会","就要"]) { bonus(7, "因果") }
        if body.count > 1 && body.last!.key.count >= 5 { bonus(9, "自问自答") }
        else if text.has(["？","?"]) { bonus(2, "设问") }
        if text.has(["如果","只要","既然","无论","不仅","不但","虽然","即便","之所以","即使"]) &&
            !text.has(["都","就","也","所以","因为","还","但","却","才","那么","仍","依然","只会"]) { s -= 12 }
        if a.hasPrefix("如果") && !text.has(["就","会","那么","的话","还是","也"]) { s -= 7 }
        if text.has(["还是","与其"]) && text.has(["无论","不如"]) { s += 3 }
        if slice.count > 1 {
            for i in slice.indices.dropFirst() {
                let left = slice[i-1].text.key, right = slice[i].text.key
                if left.count >= 3 && right.count >= 3 && left.suffix(2) == right.prefix(2) {
                    bonus(10,"前后呼应")
                    break
                }
            }
        }
        if !titles.isEmpty {
            let pairs = Set(zip(k,k.dropFirst()).map { String([$0,$1]) })
            let rate = titles.map { title -> Double in
                let t = title.key
                let other = Set(zip(t,t.dropFirst()).map { String([$0,$1]) })
                let common = Double(other.intersection(pairs).count)
                return common / max(8,Double(other.count)*0.62+Double(pairs.count)*0.38)
            }.max() ?? 0
            if rate > 0.36 { bonus(min(17,18*rate),"呼应片中标题") }
            if rate > 0.76 && n <= 28 { s += 8 }
        }
        let reason = signals.sorted { $0.0 > $1.0 }.map(\.1).prefix(2).joined(separator:" · ")
        return Draft(start: start,end: end,rank: s,reason: reason.isEmpty ? "完整陈述" : reason,
                     text: text,source: Set(slice.map(\.source)).sorted().joined(separator:"、"))
    }


    static func ranked(cues: [Cue], scan: Scan, movie: Movie, limit: Int = 12, strict: Bool = false, taste: Taste = Taste()) -> [Candidate] {
        let finder = ClipFinder(scan: scan, movie: movie)
        let heads = scan.samples.compactMap { s in s.headline.map { (s.time, $0) } }
        var drafts = [Draft]()
        var hi = 0
        for i in cues.indices {
            if Task.isCancelled { return [] }
            while hi < heads.count && heads[hi].0 < cues[i].start - 0.75 { hi += 1 }
            var length = 0
            for j in i..<min(cues.count,i+13) {
                let a = cues[i].start, b = cues[j].end
                length += cues[j].text.count
                if length > 105 || b-a > 25 || (j > i && cues[j].start-cues[j-1].end > 1.25) { break }
                if length < 10 { continue }
                let titles = Array(Set(heads.dropFirst(hi).prefix { $0.0 < b+0.4 }.map(\.1)))
                if let d = evaluate(cues[i...j], previous: i > 0 ? cues[i-1] : nil,
                                    next: j+1 < cues.count ? cues[j+1] : nil, titles: titles) {
                    let extra = taste.bonus(reason:d.reason,count:d.text.key.count)
                    drafts.append(Draft(start:d.start,end:d.end,rank:d.rank+extra,reason:d.reason,text:d.text,source:d.source))
                }
            }
        }
        if drafts.isEmpty, let c = cues.max(by: { $0.text.count < $1.text.count }), !c.text.key.isEmpty {
            drafts.append(Draft(start:c.start,end:c.end,rank:0,reason:"短片原句",text:join([c][...]),source:c.source))
        }
        drafts.sort { $0.rank == $1.rank ? $0.start < $1.start : $0.rank > $1.rank }
        var initial = [Candidate]()
        for d in drafts.prefix(max(220, limit*35)) {
            let c = finder.find(start: d.start, end: d.end, strict: strict)
            let overlap = max(0, min(d.end,c.start+c.duration)-max(d.start,c.start))/max(0.01,c.duration)
            let clipScore = c.quality.clamped(0,44)/6 + overlap*4.3 + (c.face != nil ? 3.6 : 0)
            initial.append(Candidate(id:0,start:d.start, end:d.end, text:d.text, score:(d.rank+clipScore).millis,
                                     reason:d.reason,clip:c,source:d.source))
        }
        initial.sort { $0.score == $1.score ? $0.start < $1.start : $0.score > $1.score }
        var final = [Candidate]()
        for var c in initial {
            if final.count >= limit { break }
            if final.count >= 6, let leader = initial.first, c.score < leader.score*0.64 { break }
            if final.contains(where: { other in
                let common = min(c.end, other.end)-max(c.start, other.start)
                return common >= 0.16 || abs(c.start-other.start) < 5 || Transcript.similarity(c.text.key,other.text.key) > 0.65
            }) { continue }
            c.id = final.count+1
            final.append(c)
        }
        return final
    }
}
