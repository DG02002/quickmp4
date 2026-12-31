import CoreGraphics
import CoreText
import Foundation

enum LineShapes {
  static func dots(_ image: GrayImage, screenHeight: Int) -> String? {
    let rows = image.rowRuns()
    let columns = image.columnRuns()
    guard rows.count == 1, Double(rows[0].count) < 0.016 * Double(screenHeight),
      (2...4).contains(columns.count),
      columns.allSatisfy({ abs($0.count - rows[0].count) < 4 })
    else { return nil }
    return String(repeating: ".", count: columns.count)
  }

  static func isItalic(_ image: GrayImage, _ box: CGRect) -> Bool {
    let width = Double(image.width)
    let height = Double(image.height)
    let area = CGRect(
      x: box.minX * width, y: (1 - box.maxY) * height, width: box.width * width,
      height: box.height * height
    ).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
    guard area.width > 20, area.height > 8 else { return false }
    let line = image.part(
      Int(area.minX)..<Int(area.maxX), Int(area.minY)..<Int(area.maxY))
    func sharpness(_ degrees: Double) -> Double {
      let slope = tan(degrees * .pi / 180)
      var columns = [Double](repeating: 0, count: line.width + 2 * line.height)
      for row in 0..<line.height {
        let shift = line.height + Int(Double(row) * slope)
        for column in 0..<line.width {
          columns[column + shift] += Double(line.pixels[row * line.width + column])
        }
      }
      return zip(columns, columns.dropFirst()).reduce(0) {
        $0 + ($1.0 - $1.1) * ($1.0 - $1.1)
      }
    }
    let slanted = max(sharpness(10), sharpness(12), sharpness(14))
    return slanted > 1.15 * max(sharpness(0), sharpness(-3), sharpness(3))
  }

  static func columnsToLines(_ image: GrayImage) -> GrayImage? {
    var columns: [Range<Int>] = []
    for run in image.columnRuns() {
      if let last = columns.last, run.lowerBound - last.upperBound < 6 {
        columns[columns.count - 1] = last.lowerBound..<run.upperBound
      } else {
        columns.append(run)
      }
    }
    let side = columns.map(\.count).max() ?? 0
    columns.removeAll { $0.count <= side / 3 }
    guard side > 12, Double(image.height) > 1.5 * Double(side) else { return nil }
    let lines = columns.reversed().map { characters(image.part($0, 0..<image.height), side) }
    guard let longest = lines.map(\.count).max(), longest > 1 else { return nil }
    let step = side + 8
    var output = GrayImage(width: step * longest + 60, height: (step + 34) * lines.count + 40)
    for (line, characters) in lines.enumerated() {
      for (index, character) in characters.enumerated() {
        for row in 0..<character.height {
          for column in 0..<character.width {
            let x = 30 + index * step + column
            let y = 20 + line * (step + 34) + row
            if x < output.width, y < output.height {
              output.pixels[y * output.width + x] =
                character.pixels[row * character.width + column]
            }
          }
        }
      }
    }
    return output
  }

  private static func characters(_ column: GrayImage, _ side: Int) -> [GrayImage] {
    var cells: [Range<Int>] = []
    for run in column.rowRuns() {
      if let last = cells.last,
        run.upperBound - last.lowerBound <= Int(Double(side) * 1.08)
      {
        cells[cells.count - 1] = last.lowerBound..<run.upperBound
      } else {
        cells.append(run)
      }
    }
    return cells.map { cell in
      let middle = cell.lowerBound + cell.count / 2
      return column.part(0..<column.width, (middle - side / 2 - 2)..<(middle + side / 2 + 2))
    }
  }
}

struct WordShapes {
  let words: [[Range<Int>]]
  private let image: GrayImage
  private let top: Int
  private let height: Double

  init?(_ image: GrayImage, _ box: CGRect, isItalic: Bool, words: inout [String]) {
    let upper = Int((1 - box.maxY) * Double(image.height))
    let lower = Int((1 - box.minY) * Double(image.height))
    let extra = (lower - upper) / 6
    let first = max(0, upper - extra)
    var line = image.part(
      0..<image.width, first..<max(first, min(image.height, lower + extra)))
    if isItalic { line = line.sheared(12) }
    let columns = line.columnRuns()
    let rows = line.rowRuns()
    guard !columns.isEmpty, let top = rows.first?.lowerBound, let bottom = rows.last?.upperBound,
      bottom - top > 8
    else { return nil }
    let height = Double(bottom - top)
    let splits = stride(from: 0.30, through: 0.10, by: -0.02).map {
      WordShapes.split(columns, gap: $0 * height)
    }
    self.image = line
    self.top = top
    self.height = height
    if let exact = splits.first(where: { $0.count == words.count }) {
      self.words = exact
      return
    }
    for split in splits where split.count == words.count + 1 {
      if let note = MusicNotes.find(line, split[0], lineHeight: height) {
        words.insert(note, at: 0)
        self.words = split
        return
      }
      if let note = MusicNotes.find(line, split[split.count - 1], lineHeight: height) {
        words.append(note)
        self.words = split
        return
      }
    }
    return nil
  }

  private static func split(_ columns: [Range<Int>], gap: Double) -> [[Range<Int>]] {
    var words: [[Range<Int>]] = []
    var previous: Range<Int>?
    for column in columns {
      if let previous, Double(column.lowerBound - previous.upperBound) <= gap {
        words[words.count - 1].append(column)
      } else {
        words.append([column])
      }
      previous = column
    }
    return words
  }

  func note(_ index: Int) -> String? {
    MusicNotes.find(image, words[index], lineHeight: height)
  }

  func openingMarks(_ index: Int) -> Int { words[index].prefix { isHighMark($0) }.count }

  func closingMarks(_ index: Int) -> Int {
    words[index].reversed().prefix { isHighMark($0) }.count
  }

  private func isHighMark(_ columns: Range<Int>) -> Bool {
    let rows = image.part(columns, 0..<image.height).rowRuns()
    guard let upper = rows.first?.lowerBound, let lower = rows.last?.upperBound else {
      return false
    }
    return Double(lower - top) < 0.5 * height && Double(columns.count) < 0.28 * height
      && Double(lower - upper) > 0.10 * height
  }
}

enum MusicNotes {
  private static let side = 24
  private static let characters = [
    "♪", "♫", "♬", "&", "J", "j", "s", "S", "d", "f", "1", "I", "l", "a", "A", "0", "O", "P",
    "D", "b", "#", "7", "y", "-", "?", "!", "2", "5", "E", "Y",
  ]
  private static let fonts = [
    "Helvetica", "AppleSymbols", "HiraginoSans-W4", "Menlo-Regular", "Georgia",
    "ArialUnicodeMS",
  ]
  private static let shapes: [(text: String, shape: [Double])] = characters.flatMap { text in
    fonts.compactMap { font in shape(draw(text, font)).map { (text, $0) } }
  }

  static func find(_ line: GrayImage, _ columns: [Range<Int>], lineHeight: Double) -> String? {
    guard let left = columns.first?.lowerBound, let right = columns.last?.upperBound,
      Double(right - left) < 1.3 * lineHeight,
      let wanted = shape(line.part(left..<right, 0..<line.height))
    else { return nil }
    let best = shapes.map { known in
      (known.text, zip(known.shape, wanted).reduce(0) { $0 + $1.0 * $1.1 })
    }.max { $0.1 < $1.1 }
    guard let best, best.1 > 0.72, "♪♫♬".contains(best.0) else { return nil }
    return best.0
  }

  private static func draw(_ text: String, _ font: String) -> GrayImage {
    GrayImage(width: 160, height: 160) { context in
      let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String):
          CTFontCreateWithName(font as CFString, 90, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String):
          CGColor(gray: 1, alpha: 1),
      ]
      context.textPosition = CGPoint(x: 40, y: 50)
      CTLineDraw(
        CTLineCreateWithAttributedString(
          NSAttributedString(string: text, attributes: attributes)), context)
    }
  }

  private static func shape(_ image: GrayImage) -> [Double]? {
    guard let trimmed = image.trimmed(), let picture = trimmed.image else { return nil }
    let factor = Double(side) / Double(max(trimmed.width, trimmed.height))
    let width = Double(trimmed.width) * factor
    let height = Double(trimmed.height) * factor
    let small = GrayImage(width: side, height: side) { context in
      context.interpolationQuality = .high
      context.draw(
        picture,
        in: CGRect(
          x: (Double(side) - width) / 2, y: (Double(side) - height) / 2, width: width,
          height: height))
    }
    let values = small.pixels.map(Double.init)
    let mean = values.reduce(0, +) / Double(values.count)
    let centered = values.map { $0 - mean }
    let length = centered.reduce(0) { $0 + $1 * $1 }.squareRoot()
    return length > 0 ? centered.map { $0 / length } : nil
  }
}
