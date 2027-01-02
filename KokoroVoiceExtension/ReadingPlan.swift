import Foundation

/// A shorter opening reduces the first inference for long requests.
/// The actual phoneme budget remains enforced by KokoroSwift.
enum ReadingPlan {
    static let openingLimit = 150
    static let bodyLimit = 300
    private static let openingTarget = 100

    // Keep delimiters so joined() reproduces every input character.
    static func parts(_ text: String, opening: Bool) -> [String] {
        let chars = Array(text)
        var result = [String]()
        var start = 0
        while start < chars.count {
            let first = opening && result.isEmpty
            let limit = first ? openingLimit : bodyLimit
            let remaining = chars.count - start
            if remaining <= limit {
                result.append(String(chars[start...]))
                break
            }
            // Avoid leaving a tiny last fragment or a one-word first phrase.
            let high = start + min(limit, remaining - 40)
            let low = start + (first ? 65 : 100)
            let target = first ? start + openingTarget : high
            let cut = boundary(chars, start: start, low: low, high: high,
                               target: target, preferEarlySentence: first)
            result.append(String(chars[start..<cut]))
            start = cut
        }
        return result
    }

    static func retry(_ text: String) -> (String, String)? {
        let chars = Array(text)
        guard chars.count > 1 else { return nil }
        let margin = max(1, chars.count / 4)
        let cut = boundary(chars, start: 0, low: margin, high: chars.count - margin,
                           target: chars.count / 2)
        let left = String(chars[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
        let right = String(chars[cut...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return left.isEmpty || right.isEmpty ? nil : (left, right)
    }

    private static let abbreviations: Set<String> = [
        "dr.", "mr.", "mrs.", "ms.", "prof.", "st.", "e.g.", "i.e.", "etc.", "fig.", "vs."
    ]
    private static let weakWords: Set<String> = [
        "a", "an", "the", "of", "to", "in", "for", "and", "or", "with", "from", "at", "on"
    ]

    private static func boundary(_ c: [Character], start: Int, low: Int, high: Int, target: Int,
                                 preferEarlySentence: Bool = false) -> Int {
        var best: Int?
        var score = Int.max
        for i in low...high where c[i].isWhitespace && !c[i - 1].isWhitespace {
            let previous = c[i - 1]
            let word = String(c[max(start, i - 10)..<i].reversed().prefix { !$0.isWhitespace }.reversed()).lowercased()
            let priority: Int
            if c[i].isNewline || "!?。！？".contains(previous) {
                priority = 0
            } else if previous == "." {
                let initial = word.count == 2 && word.first?.isLetter == true
                let number = word.dropLast().allSatisfy { $0.isNumber }
                priority = abbreviations.contains(word) || initial || number ? 4 : 0
            } else if ",;:".contains(previous) {
                priority = 1
            } else {
                priority = weakWords.contains(word) ? 3 : 2
            }
            let distance = preferEarlySentence && priority == 0
                ? i - low
                : abs(target - i)
            let rank = priority * (c.count + 1) + distance
            if rank < score { score = rank; best = i }
        }
        if let best = best { return best }
        // Try earlier whitespace before cutting through an unusually long word.
        if let earlier = c[(start + 1)..<low].lastIndex(where: { $0.isWhitespace }) {
            return earlier
        }
        return min(target, high)
    }
}
