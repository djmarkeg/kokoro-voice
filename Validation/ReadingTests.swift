import Foundation

@main
struct ReadingTests {
    static func main() {
        let short = "Read this short sentence."
        precondition(ReadingPlan.parts(short, opening: true) == [short])
        let opening = "This short opening ends at a natural point to preserve the flow of the paragraph."
        let sampleText = opening + String(repeating: " Further detail follows in prose.", count: 14)
        precondition(ReadingPlan.parts(sampleText, opening: true).first == opening)
        for size in [64, 65, 99, 100, 149, 150, 151, 180, 300, 301, 340, 341, 4097] {
            let input = String(repeating: "x", count: size)
            let parts = ReadingPlan.parts(input, opening: true)
            precondition(parts.joined() == input && parts.allSatisfy { !$0.isEmpty })
            if size <= 150 { precondition(parts == [input]) }
            if size > 150 { precondition(parts.first?.count == 100) }
        }
        let repeated = String(repeating: "The same sentence. The same sentence. ", count: 40)
        precondition(ReadingPlan.parts(repeated, opening: true).joined() == repeated)
        let dense = String(repeating: "one two three four five six seven eight nine ten ", count: 100)
        let denseParts = ReadingPlan.parts(dense, opening: true)
        precondition(denseParts.joined() == dense && denseParts[0].count <= 110)
        precondition(denseParts.dropFirst().allSatisfy { $0.first?.isWhitespace == true })
        for n in [50, 100, 250, 500, 1000, 10000] {
            let sample = (1...n).map { $0 % 14 == 0 ? "end." : "word" + String($0) }.joined(separator: " ")
            let parts = ReadingPlan.parts(sample, opening: true)
            precondition(parts.joined() == sample)
            precondition(parts.first!.count <= ReadingPlan.openingLimit)
            precondition(parts.allSatisfy { !$0.isEmpty && $0.count <= ReadingPlan.bodyLimit })
        }
        let heading = "1. What a PhD Literature Review Actually Is"
        let passage = String(repeating: "Dr. Gray wrote v2.0 in 2026.\n" + heading + "\n", count: 100)
        let pieces = ReadingPlan.parts(passage, opening: true)
        precondition(pieces.joined() == passage)
        precondition(!pieces.contains { $0.hasSuffix("Dr.") || $0.hasSuffix("v2.") })
        let fraction = String(repeating: "e\u{301}🧑🏾‍🚀", count: 800)
        precondition(ReadingPlan.parts(fraction, opening: false).joined() == fraction)
        precondition(ReadingPlan.retry("x") == nil)
        for size in [179, 180, 181, 239, 240, 241, 383, 384, 385, 509, 510, 511, 4096] {
            let input = String(repeating: "x", count: size)
            var pending = [input]
            var output = ""
            while let part = pending.popLast() {
                if part.count <= 180 { output += part; continue }
                guard let (a,b) = ReadingPlan.retry(part) else { fatalError("overflow") }
                pending.append(b)
                pending.append(a)
            }
            precondition(output == input)
        }
        let ssml = "<speak><prosody rate='0%'>First.</prosody><break time='500ms'/>Second.</speak>"
        let segments = SSMLParser.parse(ssml)
        precondition(segments.count == 2 && segments[0].rate == 1 && segments[1].pauseBefore == 0.5)
        let malformed = SSMLParser.parse("<speak>First.</p> Last.</speak>")
        precondition(malformed.map { $0.text }.joined().contains("Last."))
        print("Reading plan and SSML checks passed")
    }
}
