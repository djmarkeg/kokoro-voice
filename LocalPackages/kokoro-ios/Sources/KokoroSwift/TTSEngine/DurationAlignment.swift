// Pure Swift so the mapping can be tested without MLX or model weights.
enum DurationAlignment {
  enum Failure: Error { case invalidShape, invalidDuration, excessiveSize }

  // Row i contains one 1 for each consecutive frame belonging to token i.
  // The model has 510 input positions plus BOS/EOS, max_dur 50 and a
  // minimum supported provider rate of 0.25. Bound malformed predictions.
  static func build(_ counts: [Int32], rows: Int) throws -> (values: [Float], frames: Int) {
    guard rows == counts.count, (1...512).contains(rows) else { throw Failure.invalidShape }
    var frames = 0
    for count in counts {
      guard count > 0 else { throw Failure.invalidDuration }
      frames += Int(count)
      guard frames <= 512 * 50 * 4 else { throw Failure.excessiveSize }
    }
    try Task.checkCancellation()
    var values = [Float](repeating: 0, count: rows * frames)
    var column = 0
    for (row, count) in counts.enumerated() {
      let start = row * frames + column
      for index in start..<(start + Int(count)) { values[index] = 1 }
      column += Int(count)
    }
    return (values, frames)
  }
}
