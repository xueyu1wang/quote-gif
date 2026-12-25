import Foundation

enum Selection {
    static func make(project: Project, indices: ClosedRange<Int>) throws -> Candidate {
        let a = project.analysis
        guard a.cues.indices.contains(indices.lowerBound),a.cues.indices.contains(indices.upperBound) else {
            throw Problem("区间超出字幕范围。当前视频共有 \(a.cues.count) 条字幕。")
        }
        let cues = a.cues[indices]
        let start = cues.first!.start, end = cues.last!.end
        let preferred = a.candidates.filter {
            $0.id > 0 && $0.clip.start >= start && $0.clip.start+$0.clip.duration <= end
        }.max { $0.clip.quality < $1.clip.quality }
        let length = min(ClipFinder.loop,end-start)
        let clip = preferred?.clip ?? Clip(start:max(0,(start+end-length)/2),duration:length,face:nil,quality:0)
        let source = Set(cues.map(\.source)).sorted().joined(separator:"、")
        return Candidate(id:0,start:start,end:end,text:Quotes.join(cues),score:0,
                         reason:"自选第 \(indices.lowerBound+1) 至 \(indices.upperBound+1) 条字幕",clip:clip,source:source)
    }
}
