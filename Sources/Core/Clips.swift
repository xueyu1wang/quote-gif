import Foundation

struct ClipFinder {
    static let loop = 2.82
    let choices: [Clip]
    let movie: Movie

    init(scan: Scan, movie: Movie) {
        self.movie = movie
        var selections = [Clip]()
        let ss = scan.samples
        guard ss.count >= 2 else { choices = []; return }
        let n = max(2, Int(ceil((Self.loop + 0.08) / scan.step)))
        // A short shot may be gently slowed instead of spanning a cut.
        let lengths = [n, max(2, n-2), max(2, n-4)]
        for k in ss.indices {
            for span in lengths where k+span < ss.count {
                let end = k+span
                let d = min(Self.loop, ss[end].time-ss[k].time-0.10)
                if d < 0.5 { continue }
                let frames = ss[k...end]
                if frames.contains(where: { $0.luma < 12 || $0.luma > 248 }) { continue }
                let changes = frames.dropFirst().map(\.motion)
                let peak = changes.max() ?? 0
                let movement = changes.reduce(0,+)/Double(span)
                let detail = frames.map(\.detail).reduce(0,+)/Double(span+1)
                let faces = frames.compactMap(\.face)
                let ratio = Double(faces.count)/Double(span+1)
                let single = frames.filter { $0.faces == 1 }.count
                let hasTitle = frames.contains { $0.headline != nil }
                let full = d/Self.loop
                var score = 8 + 8*full - 19*(1-full) + min(2,detail/7)
                score -= max(0,peak-14)*0.85 + abs(movement-3.7)*0.45
                if movement < 0.55 { score -= 14 }
                if hasTitle { score -= 11 }
                if detail < 4 { score -= 8 }
                var anchor: Face?
                if ratio > 0.6 && single > span/2, let first = faces.first, let last = faces.last {
                    let f = Face(x: faces.map(\.x).sorted()[faces.count/2], y: faces.map(\.y).sorted()[faces.count/2],
                                 w: faces.map(\.w).sorted()[faces.count/2], h: faces.map(\.h).sorted()[faces.count/2])
                    let shake = faces.map { abs($0.x-f.x)+abs($0.y-f.y)+abs($0.h-f.h) }.max() ?? 0
                    let join = abs(last.x-first.x) + abs(last.y-first.y) + abs(last.h-first.h)
                    score += 27*ratio + min(4, f.h*18) - shake*55 - join*60
                    if f.y > 0.50 || f.y < 0.14 || f.h < 0.135 { score -= 9 }
                    if shake < 0.16 { anchor = f }
                } else if ratio > 0.4 && single <= span/2 {
                    score += 12
                }
                let start = ((ss[k].time+ss[end].time-d)/2).clamped(0, movie.duration-d)
                selections.append(Clip(start: start.millis, duration: d.millis, face: anchor, quality: score.millis))
            }
        }
        choices = selections.sorted { $0.start < $1.start }
    }

    func find(start: Double, end: Double, strict: Bool = false) -> Clip {
        let mid = (start+end)/2
        let slack = strict ? 0.0 : 14.0
        let radius = max(0, (end-start)/2)
        var low = 0, high = choices.count
        while low < high {
            let m = (low+high)/2
            if choices[m].start < start - slack - Self.loop { low = m+1 } else { high = m }
        }
        var best: Clip?, highScore = -Double.infinity
        for c in choices.dropFirst(low) {
            if c.start > end+slack { break }
            let m = c.start + c.duration/2
            let gap = max(0, abs(mid-m)-radius)
            if gap > slack || (strict && (c.start < start || c.start+c.duration > end)) { continue }
            let overlap = max(0, min(end, c.start+c.duration) - max(start,c.start))
            let cost = gap*1.05 + min(6,abs(mid-m)*0.43)
            let value = c.quality - cost + 5*overlap/c.duration
            if value > highScore { highScore = value; best = c }
        }
        if let best { return best }
        let d = min(Self.loop,movie.duration,strict ? end-start : movie.duration)
        return Clip(start: (mid-d/2).clamped(0, movie.duration-d), duration: d, face: nil, quality: 0)
    }
}
