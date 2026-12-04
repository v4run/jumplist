import Foundation

/// Case-insensitive subsequence match. Nil means no match; higher is better; empty query scores 0.
/// Per matched character: +1, +5 if adjacent to the previous match, +3 at a word start
/// (after space, `-`, `_` or `.`). +10 more when the candidate starts with the whole query.
public func fuzzyScore(_ query: String, _ candidate: String) -> Int? {
    let q = Array(query.lowercased())
    let c = Array(candidate.lowercased())
    if q.isEmpty { return 0 }
    if q.count > c.count { return nil }

    func base(_ i: Int) -> Int {
        var s = 1
        if i > 0, " -_.".contains(c[i - 1]) { s += 3 }
        return s
    }

    // best[ci] = best score with q[qi] matched at c[ci]; nil if impossible.
    var prev: [Int?] = (0..<c.count).map { c[$0] == q[0] ? base($0) : nil }
    for qi in 1..<max(q.count, 1) {
        var cur = [Int?](repeating: nil, count: c.count)
        var bestBefore: Int? = nil  // best prev score at index < ci - 1
        for ci in 0..<c.count {
            if ci >= 2, let p = prev[ci - 2] { bestBefore = max(bestBefore ?? p, p) }
            guard c[ci] == q[qi] else { continue }
            var best: Int? = bestBefore.map { $0 + base(ci) }
            if ci >= 1, let p = prev[ci - 1] { best = max(best ?? Int.min, p + 5 + base(ci)) }
            cur[ci] = best
        }
        prev = cur
    }
    guard var score = prev.compactMap({ $0 }).max() else { return nil }
    if c.starts(with: q) { score += 10 }
    return score
}
