// Check the exact production mapper against the original expanded-index
// definition using the Swift standard library alone.
@main
struct AlignmentTests {
    static func check(_ counts: [Int32]) throws {
        let result = try DurationAlignment.build(counts, rows: counts.count)
        var indices = [Int]()
        for (row, n) in counts.enumerated() {
            indices.append(contentsOf: repeatElement(row, count: Int(n)))
        }
        precondition(result.frames == indices.count)
        precondition(result.values.count == counts.count * indices.count)
        for row in counts.indices {
            for (frame, token) in indices.enumerated() {
                let expected: Float = token == row ? 1 : 0
                precondition(result.values[row * result.frames + frame] == expected)
            }
        }
    }

    static func reject(_ counts: [Int32], rows: Int) {
        do {
            _ = try DurationAlignment.build(counts, rows: rows)
            fatalError("Accepted invalid durations")
        } catch is DurationAlignment.Failure {
            return
        } catch {
            fatalError("Unexpected error \(error)")
        }
    }

    static func main() throws {
        try check([1])
        try check([3, 1, 5, 2, 1])
        try check([200, 199, 1])
        for rows in [3, 10, 39, 181, 182, 183, 385, 386, 387, 511, 512] {
            let counts = (0..<rows).map { Int32(($0 * 19 + rows) % 11 + 1) }
            try check(counts)
        }
        reject([], rows: 0)
        reject([2], rows: 2)
        reject([1, 0, 1], rows: 3)
        reject([1, -1, 1], rows: 3)
        reject([Int32.max], rows: 1)
        reject([Int32](repeating: 1, count: 513), rows: 513)
        print("Bulk duration alignment exactly matches expanded-index reference")
    }
}
