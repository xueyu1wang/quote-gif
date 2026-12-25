import Foundation

/// Opt-in local voting. Only structural categories and lengths are kept.
/// No quotation, source path, audio, or video is stored in preferences.
struct Taste: Codable {
    private(set) var votes: [String:Int] = [:]
    var enabled = true

    static func tags(reason: String, count: Int) -> [String] {
        var tags = [count < 28 ? "短句" : (count < 55 ? "中等长度" : "长句")]
        if !reason.hasPrefix("自选") { tags += reason.components(separatedBy:" · ").prefix(2) }
        return tags
    }

    mutating func record(_ item: Candidate, undo: Bool = false) {
        for feature in Self.tags(reason:item.reason,count:item.text.key.count) {
            let n = max(0, votes[feature,default:0]+(undo ? -1 : 1))
            votes[feature] = n == 0 ? nil : n
        }
    }

    func bonus(reason: String, count: Int) -> Double {
        guard enabled, !votes.isEmpty else { return 0 }
        let tags = Self.tags(reason:reason,count:count)
        var points = 0.0
        for (i,feature) in tags.enumerated() {
            let n = Double(votes[feature] ?? 0)
            points += [5.0,7.0,3.0][i] * n/(n+0.7)
        }
        return min(11,points)
    }
    var summary: String {
        votes.keys.sorted { a,b in
            if votes[a] == votes[b] { return a < b }
            return votes[a]! > votes[b]!
        }.prefix(3).joined(separator:"、")
    }
}
