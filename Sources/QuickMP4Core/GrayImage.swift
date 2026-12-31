import CoreGraphics
import Foundation

struct GrayImage: Sendable {
  var width: Int
  var height: Int
  var pixels: [UInt8]

  init(width: Int, height: Int) {
    self.width = width
    self.height = height
    pixels = [UInt8](repeating: 0, count: width * height)
  }

  init(width: Int, height: Int, draw: (CGContext) -> Void) {
    self.init(width: width, height: height)
    pixels.withUnsafeMutableBytes { bytes in
      let context = unsafe CGContext(
        data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue)
      if let context { draw(context) }
    }
  }

  var image: CGImage? {
    guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
    return unsafe CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
      space: CGColorSpaceCreateDeviceGray(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
      decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }

  func scaled(by factor: Double) -> GrayImage {
    guard abs(factor - 1) >= 0.01, let image else { return self }
    let width = max(8, Int(Double(width) * factor))
    let height = max(8, Int(Double(height) * factor))
    return GrayImage(width: width, height: height) { context in
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
  }

  func part(_ columns: Range<Int>, _ rows: Range<Int>) -> GrayImage {
    var part = GrayImage(width: columns.count, height: rows.count)
    for (target, row) in rows.enumerated() where row >= 0 && row < height {
      for (offset, column) in columns.enumerated() where column >= 0 && column < width {
        part.pixels[target * part.width + offset] = pixels[row * width + column]
      }
    }
    return part
  }

  func sheared(_ degrees: Double) -> GrayImage {
    let slope = tan(degrees * .pi / 180)
    var sheared = GrayImage(width: width + Int(Double(height) * slope) + 1, height: height)
    for row in 0..<height {
      let shift = Int(Double(row) * slope)
      for column in 0..<width {
        sheared.pixels[row * sheared.width + column + shift] = pixels[row * width + column]
      }
    }
    return sheared
  }

  func tripled() -> GrayImage {
    var tripled = GrayImage(width: width * 3, height: height)
    for row in 0..<height {
      for column in 0..<(width * 3) {
        tripled.pixels[row * tripled.width + column] = pixels[row * width + column % width]
      }
    }
    return tripled
  }

  func columnRuns() -> [Range<Int>] {
    GrayImage.runs(width) { column in
      stride(from: column, to: pixels.count, by: width).contains { pixels[$0] > 110 }
    }
  }

  func rowRuns() -> [Range<Int>] {
    GrayImage.runs(height) { row in
      pixels[(row * width)..<((row + 1) * width)].contains { $0 > 110 }
    }
  }

  private static func runs(_ count: Int, _ isInked: (Int) -> Bool) -> [Range<Int>] {
    var runs: [Range<Int>] = []
    var start: Int?
    for position in 0..<count {
      if isInked(position) {
        start = start ?? position
      } else if let begin = start {
        runs.append(begin..<position)
        start = nil
      }
    }
    if let start { runs.append(start..<count) }
    return runs
  }

  func trimmed() -> GrayImage? {
    let columns = columnRuns()
    let rows = rowRuns()
    guard let left = columns.first?.lowerBound, let right = columns.last?.upperBound,
      let top = rows.first?.lowerBound, let bottom = rows.last?.upperBound
    else { return nil }
    return part(left..<right, top..<bottom)
  }
}
