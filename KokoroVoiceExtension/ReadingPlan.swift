import Foundation

/// A bounded text window limits the work before first audio. The actual
/// token budget is enforced in KokoroSwift after language-specific G2P.
enum ReadingPlan {
    static let openingLimit = 180
    static let bodyLimit = 300

    // Keep delimiters with the source so joined() reproduces the input.
    static func parts(_ text: String, opening: Bool) -> [String] {
        let chars = Array(text)
        var result = [String]()
        var start = 0
        while start < chars.count {
            let limit = opening && result.isEmpty ? openingLimit : bodyLimit
            let high = min(chars.count, start + limit)
            if high == chars.count {
                result.append(String(chars[start...]))
                break
            }
            let low = start + limit / 3
            let cut = boundary(chars, low: low, high: high, target: high)
            result.append(String(chars[start..<cut]))
            start = cut
        }
        return result
    }

    static func retry(_ text: String) -> (String, String)? {
        let chars = Array(text)
        guard chars.count > 1 else { return nil }
        let margin = max(1, chars.count / 4)
        let cut = boundary(chars, low: margin, high: chars.count - margin,
                           target: chars.count / 2)
        let left = String(chars[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
        let right = String(chars[cut...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return left.isEmpty || right.isEmpty ? nil : (left, right)
    }

    private static let abbreviations: Set<String> = [
        "dr.", "mr.", "mrs.", "ms.", "prof.", "st.", "e.g.", "i.e.", "etc.", "fig.", "vs."
    ]

    private static func boundary(_ c: [Character], low: Int, high: Int, target: Int) -> Int {
        var best = target
        var score = Int.max
        for i in low...high where c[i].isWhitespace {
            let previous = c[i - 1]
            var priority = 2
            if c[i].isNewline || "!?。！？".contains(previous) {
                priority = 0
            } else if previous == "." {
                let word = String(c[max(0, i - 9)..<i].reversed().prefix { !$0.isWhitespace }.reversed()).lowercased()
                let initial = word.count == 2 && word.first?.isLetter == true
                let number = word.dropLast().allSatisfy { $0.isNumber }
                priority = abbreviations.contains(word) || initial || number ? 3 : 0
            } else if ",;:".contains(previous) {
                priority = 1
            }
            let rank = priority * (high - low + 1) + abs(target - i)
            if rank < score { score = rank; best = i }
        }
        return best
    }
}
