import Foundation

struct PictureSubtitle: Sendable {
  struct Part: Sendable {
    var object: PGSObject
    var colors: [UInt8: PGSColor]
    var crop: PGSCrop?
  }

  var start: Int
  var end: Int
  var screenHeight: Int
  var parts: [Part]
  var isForced: Bool

  func images() -> [(normal: GrayImage, inverted: GrayImage)] {
    parts.compactMap { PGSPainter.paint($0) }
  }
}

struct PGSObject: Equatable, Sendable {
  var width: Int
  var height: Int
  var data: [UInt8]
  var isComplete: Bool
  var coding = Coding.disc

  enum Coding: Equatable, Sendable {
    case disc
    case dvd(top: Int, bottom: Int)
  }

  func pixels() -> [UInt8] {
    if case .dvd(let top, let bottom) = coding { return dvdPixels([top, bottom]) }
    var pixels = [UInt8](repeating: 0, count: width * height)
    var x = 0
    var y = 0
    var index = 0
    func next() -> Int? {
      guard index < data.count else { return nil }
      index += 1
      return Int(data[index - 1])
    }
    while y < height, var color = next() {
      var count = 1
      if color == 0 {
        guard let flags = next() else { break }
        if flags == 0 {
          x = 0
          y += 1
          continue
        }
        count = flags & 63
        if flags & 64 != 0 {
          guard let low = next() else { break }
          count = count << 8 | low
        }
        if flags & 128 != 0 {
          guard let value = next() else { break }
          color = value
        }
      }
      let end = min(x + count, width)
      if x < end {
        for position in (y * width + x)..<(y * width + end) { pixels[position] = UInt8(color) }
      }
      x += count
    }
    return pixels
  }

  private func dvdPixels(_ starts: [Int]) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: width * height)
    for (field, start) in starts.enumerated() {
      var position = start * 2
      func next() -> Int? {
        guard position >> 1 < data.count else { return nil }
        defer { position += 1 }
        return Int(position & 1 == 0 ? data[position >> 1] >> 4 : data[position >> 1] & 15)
      }
      for row in stride(from: field, to: height, by: 2) {
        var x = 0
        while x < width {
          guard var code = next() else { return pixels }
          var limit = 4
          while code < limit, limit <= 64 {
            guard let low = next() else { return pixels }
            code = code << 4 | low
            limit *= 4
          }
          let count = code < 4 ? width - x : code >> 2
          let end = min(width, x + count)
          for column in x..<end { pixels[row * width + column] = UInt8(code & 3) }
          x = end
        }
        position += position & 1
      }
    }
    return pixels
  }
}

struct PGSColor: Equatable, Sendable {
  var luma: UInt8
  var blue: UInt8
  var red: UInt8
  var alpha: UInt8

  var isVisible: Bool { alpha > 12 }

  var brightness: Double {
    let light = 1.164 * Double(Int(luma) - 16)
    let blue = Double(Int(blue) - 128)
    let red = Double(Int(red) - 128)
    let channels = [
      light + 1.793 * red, light - 0.213 * blue - 0.533 * red, light + 2.112 * blue,
    ]
    return min(255, max(0, channels.max() ?? 0))
  }
}

extension PGSColor {
  init(rgb: Int) {
    let red = Double(rgb >> 16 & 255)
    let green = Double(rgb >> 8 & 255)
    let blue = Double(rgb & 255)
    let light = 0.2126 * red + 0.7152 * green + 0.0722 * blue
    self.init(
      luma: UInt8((16 + light * 219 / 255).rounded()),
      blue: UInt8((128 + (blue - light) / 1.8556 * 224 / 255).rounded()),
      red: UInt8((128 + (red - light) / 1.5748 * 224 / 255).rounded()), alpha: 255)
  }
}

struct PGSCrop: Equatable, Sendable {
  var x: Int
  var y: Int
  var width: Int
  var height: Int
}

enum PGSPainter {
  private static let margin = 24

  static func paint(
    _ part: PictureSubtitle.Part
  ) -> (normal: GrayImage, inverted: GrayImage)? {
    let object = part.object
    var x = 0
    var y = 0
    var width = object.width
    var height = object.height
    if let crop = part.crop {
      x = min(crop.x, width)
      y = min(crop.y, height)
      width = min(crop.width, width - x)
      height = min(crop.height, height - y)
    }
    guard object.isComplete, !part.colors.isEmpty, width > 1, height > 1 else { return nil }
    let pixels = object.pixels()
    var isUsed = [Bool](repeating: false, count: 256)
    for row in y..<(y + height) {
      for column in x..<(x + width) { isUsed[Int(pixels[row * object.width + column])] = true }
    }
    var light = [Double](repeating: 0, count: 256)
    var dark = light
    var isVisible = [Bool](repeating: false, count: 256)
    var brightest = 0.0
    for (index, color) in part.colors where isUsed[Int(index)] {
      let opacity = Double(color.alpha) / 255
      let value = color.brightness * opacity
      light[Int(index)] = value
      dark[Int(index)] = 255 - (value + 255 * (1 - opacity))
      isVisible[Int(index)] = color.isVisible
      if color.isVisible { brightest = max(brightest, value) }
    }
    let darkest = max(dark.max() ?? 0, 1)
    brightest = max(brightest, 1)
    let normalLevels = light.map { UInt8(min(255, $0 * 255 / brightest)) }
    let invertedLevels = dark.map { UInt8(min(255, $0 * 255 / darkest)) }
    var normal = GrayImage(width: width + 2 * margin, height: height + 2 * margin)
    var inverted = normal
    var seen = 0
    for row in 0..<height {
      for column in 0..<width {
        let color = Int(pixels[(row + y) * object.width + column + x])
        if isVisible[color] { seen += 1 }
        let target = (row + margin) * normal.width + column + margin
        normal.pixels[target] = normalLevels[color]
        inverted.pixels[target] = invertedLevels[color]
      }
    }
    return seen > 20 ? (normal, inverted) : nil
  }
}

struct PGSDecoder {
  private struct Placement {
    var object: Int
    var x: Int
    var y: Int
    var isForced: Bool
    var crop: PGSCrop?
  }

  private struct Key: Equatable {
    var object: PGSObject?
    var isForced: Bool
    var crop: PGSCrop?
  }

  private struct Fields {
    let bytes: ArraySlice<UInt8>
    var offset: Int

    init(_ bytes: ArraySlice<UInt8>) {
      self.bytes = bytes
      offset = bytes.startIndex
    }

    var rest: ArraySlice<UInt8> { bytes[offset...] }

    mutating func next(_ count: Int = 1) -> Int? {
      guard offset + count <= bytes.endIndex else { return nil }
      defer { offset += count }
      return bytes[offset..<(offset + count)].reduce(0) { $0 << 8 | Int($1) }
    }
  }

  private static let openEnd = 5000
  private static let largestSide = 4096
  private static let largestObject = 32 << 20

  private var objects: [Int: PGSObject] = [:]
  private var palettes: [Int: [UInt8: PGSColor]] = [:]
  private var placements: [Placement] = []
  private var palette = 0
  private var screenHeight = 1080
  private var time = 0
  private var current: (key: [Key], picture: PictureSubtitle)?
  private var finished: [PictureSubtitle] = []

  static func pictures(_ packets: [(time: Int, bytes: [UInt8])]) -> [PictureSubtitle] {
    var decoder = PGSDecoder()
    for packet in packets {
      var offset = 0
      while offset + 3 <= packet.bytes.count {
        let size = Int(packet.bytes[offset + 1]) << 8 | Int(packet.bytes[offset + 2])
        let start = offset + 3
        guard start + size <= packet.bytes.count else { break }
        decoder.add(
          packet.bytes[offset], packet.bytes[start..<(start + size)], time: packet.time)
        offset = start + size
      }
    }
    return decoder.finish()
  }

  mutating func add(_ type: UInt8, _ bytes: ArraySlice<UInt8>, time: Int) {
    var fields = Fields(bytes)
    switch type {
    case 0x16: readComposition(&fields, time)
    case 0x14: readPalette(&fields)
    case 0x15: readObject(&fields)
    case 0x80: show()
    default: break
    }
  }

  func finish() -> [PictureSubtitle] {
    finished + (current.map { [$0.picture] } ?? [])
  }

  private mutating func readComposition(_ fields: inout Fields, _ time: Int) {
    guard fields.next(2) != nil, let height = fields.next(2), fields.next(3) != nil,
      let state = fields.next(), fields.next() != nil, let palette = fields.next(),
      let count = fields.next()
    else { return }
    self.time = time
    screenHeight = height
    self.palette = palette
    if state & 0x80 != 0 {
      objects = [:]
      palettes = [:]
    }
    placements = []
    for _ in 0..<count {
      guard let object = fields.next(2), fields.next() != nil, let flags = fields.next(),
        let x = fields.next(2), let y = fields.next(2)
      else { return }
      var placement = Placement(
        object: object, x: x, y: y, isForced: flags & 0x40 != 0, crop: nil)
      if flags & 0x80 != 0, let x = fields.next(2), let y = fields.next(2),
        let width = fields.next(2), let height = fields.next(2)
      {
        placement.crop = PGSCrop(x: x, y: y, width: width, height: height)
      }
      placements.append(placement)
    }
  }

  private mutating func readPalette(_ fields: inout Fields) {
    guard let identifier = fields.next(), fields.next() != nil else { return }
    var colors = palettes[identifier] ?? [:]
    while let index = fields.next(), let luma = fields.next(), let red = fields.next(),
      let blue = fields.next(), let alpha = fields.next()
    {
      colors[UInt8(index)] = PGSColor(
        luma: UInt8(luma), blue: UInt8(blue), red: UInt8(red), alpha: UInt8(alpha))
    }
    palettes[identifier] = colors
  }

  private mutating func readObject(_ fields: inout Fields) {
    guard let identifier = fields.next(2), fields.next() != nil, let flags = fields.next() else {
      return
    }
    if flags & 0x80 != 0 {
      guard fields.next(3) != nil, let width = fields.next(2), let height = fields.next(2),
        (1...PGSDecoder.largestSide).contains(width),
        (1...PGSDecoder.largestSide).contains(height)
      else {
        objects[identifier] = nil
        return
      }
      objects[identifier] = PGSObject(
        width: width, height: height, data: Array(fields.rest), isComplete: false)
    } else {
      objects[identifier]?.data += fields.rest
      if let size = objects[identifier]?.data.count, size > PGSDecoder.largestObject {
        objects[identifier] = nil
      }
    }
    if flags & 0x40 != 0 { objects[identifier]?.isComplete = true }
  }

  private mutating func show() {
    let key = placements.map {
      Key(object: objects[$0.object], isForced: $0.isForced, crop: $0.crop)
    }
    let picture = compose()
    if var shown = current {
      if let picture, shown.key == key, shown.picture.parts.count == picture.parts.count {
        shown.picture.end = time + PGSDecoder.openEnd
        current = shown
        return
      }
      shown.picture.end = time
      finished.append(shown.picture)
    }
    current = picture.map { (key, $0) }
  }

  private func compose() -> PictureSubtitle? {
    guard let colors = palettes[palette], !colors.isEmpty else { return nil }
    var parts: [PictureSubtitle.Part] = []
    var isForced = false
    let ordered = placements.sorted {
      abs($0.y - $1.y) > 30 ? $0.y < $1.y : $0.x < $1.x
    }
    for placement in ordered {
      guard let object = objects[placement.object] else { continue }
      let part = PictureSubtitle.Part(object: object, colors: colors, crop: placement.crop)
      guard PGSPainter.paint(part) != nil else { continue }
      parts.append(part)
      isForced = isForced || placement.isForced
    }
    guard !parts.isEmpty else { return nil }
    return PictureSubtitle(
      start: time, end: time + PGSDecoder.openEnd, screenHeight: screenHeight, parts: parts,
      isForced: isForced)
  }
}
