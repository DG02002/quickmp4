import Foundation

struct VobSubDecoder {
  private struct Style {
    var colors = [0, 0, 0, 0]
    var opacity = [0, 0, 0, 0]
  }

  private static let openEnd = 5000
  private static let endless = 0xFFFF
  private static let longestDuration = 600_000
  private static let largestSide = 4096
  private static let leastContrast = 40.0

  private var palette: [PGSColor] = []
  private var screenHeight: Int

  init(settings: [UInt8], videoHeight: Int) {
    screenHeight = videoHeight
    for line in String(decoding: settings, as: UTF8.self).split(whereSeparator: \.isNewline) {
      let parts = line.split(separator: ":", maxSplits: 1).map {
        $0.trimmingCharacters(in: .whitespaces)
      }
      guard parts.count == 2 else { continue }
      switch parts[0].lowercased() {
      case "size":
        if let height = parts[1].split(separator: "x").last.flatMap({ Int($0) }), height > 0 {
          screenHeight = height
        }
      case "palette":
        let colors = parts[1].split(separator: ",").compactMap {
          Int($0.trimmingCharacters(in: .whitespaces), radix: 16)
        }
        if colors.count == 16 { palette = colors.map(PGSColor.init(rgb:)) }
      default: continue
      }
    }
  }

  static func pictures(
    _ packets: [(time: Int, bytes: [UInt8])], durations: [Int] = [], settings: [UInt8],
    videoHeight: Int
  ) -> [PictureSubtitle] {
    let decoder = VobSubDecoder(settings: settings, videoHeight: videoHeight)
    var pictures = packets.enumerated().compactMap { index, packet in
      decoder.picture(
        packet.bytes, time: packet.time,
        duration: durations.indices.contains(index) ? durations[index] : 0)
    }.sorted { $0.start < $1.start }
    for index in pictures.indices.dropLast() {
      pictures[index].end = min(pictures[index].end, pictures[index + 1].start)
    }
    return pictures.filter { $0.end > $0.start }
  }

  func picture(_ bytes: [UInt8], time: Int, duration: Int = 0) -> PictureSubtitle? {
    func short(_ offset: Int) -> Int? {
      guard offset >= 0, offset + 2 <= bytes.count else { return nil }
      return Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
    }
    func nibbles(_ offset: Int) -> [Int]? {
      short(offset).map { value in (0..<4).map { value >> (4 * $0) & 15 } }
    }
    guard var sequence = short(2), sequence >= 4 else { return nil }
    var style = Style()
    var best = Style()
    var start: Int?
    var end: Int?
    var isForced = false
    var area: (left: Int, right: Int, top: Int, bottom: Int)?
    var fields: (Int, Int)?
    while let delay = short(sequence), let next = short(sequence + 2) {
      let moment = time + (delay * 1024 + 45) / 90
      var offset = sequence + 4
      commands: while offset < bytes.count {
        let command = bytes[offset]
        offset += 1
        switch command {
        case 0, 1:
          if start == nil { start = moment }
          isForced = isForced || command == 0
        case 2: end = delay == VobSubDecoder.endless ? nil : moment
        case 3:
          guard let values = nibbles(offset) else { return nil }
          style.colors = values
          offset += 2
        case 4:
          guard let values = nibbles(offset) else { return nil }
          style.opacity = values
          offset += 2
        case 5:
          guard offset + 6 <= bytes.count else { return nil }
          let packed = bytes[offset..<(offset + 6)].reduce(0) { $0 << 8 | Int($1) }
          area = (packed >> 36, packed >> 24 & 4095, packed >> 12 & 4095, packed & 4095)
          offset += 6
        case 6:
          guard let top = short(offset), let bottom = short(offset + 2) else { return nil }
          fields = (top, bottom)
          offset += 4
        case 7:
          guard let size = short(offset), size >= 2 else { return nil }
          offset += size
        default: break commands
        }
      }
      if style.opacity.reduce(0, +) > best.opacity.reduce(0, +) || best.colors == [0, 0, 0, 0] {
        best = style
      }
      guard next > sequence else { break }
      sequence = next
    }
    guard let start, let area, let fields, area.right > area.left, area.bottom > area.top,
      best.opacity.contains(where: { $0 > 0 })
    else { return nil }
    let object = PGSObject(
      width: area.right - area.left + 1, height: area.bottom - area.top + 1, data: bytes,
      isComplete: true, coding: .dvd(top: fields.0, bottom: fields.1))
    guard object.width <= VobSubDecoder.largestSide, object.height <= VobSubDecoder.largestSide
    else { return nil }
    let pixels = object.pixels()
    guard let crop = visiblePart(pixels, object, best.opacity) else { return nil }
    let part = PictureSubtitle.Part(
      object: object, colors: colors(best, pixels, object), crop: crop)
    guard PGSPainter.paint(part) != nil else { return nil }
    let isKnown = (1...VobSubDecoder.longestDuration).contains(duration)
    let fallback = isKnown ? time + duration : start + VobSubDecoder.openEnd
    return PictureSubtitle(
      start: start, end: end.flatMap { $0 > start ? $0 : nil } ?? fallback,
      screenHeight: max(screenHeight, area.bottom + 1), parts: [part], isForced: isForced)
  }

  private func visiblePart(
    _ pixels: [UInt8], _ object: PGSObject, _ opacity: [Int]
  ) -> PGSCrop? {
    var columns = (first: Int.max, last: -1)
    var rows = columns
    for row in 0..<object.height {
      for column in 0..<object.width
      where opacity[Int(pixels[row * object.width + column])] > 0 {
        columns = (min(columns.first, column), max(columns.last, column))
        rows = (min(rows.first, row), row)
      }
    }
    guard columns.last > columns.first, rows.last > rows.first else { return nil }
    return PGSCrop(
      x: columns.first, y: rows.first, width: columns.last - columns.first + 1,
      height: rows.last - rows.first + 1)
  }

  private func colors(
    _ style: Style, _ pixels: [UInt8], _ object: PGSObject
  ) -> [UInt8: PGSColor] {
    let visible = (0..<4).filter { style.opacity[$0] > 0 }
    if !palette.isEmpty {
      let used = Set(pixels)
      let known = visible.map { index in
        var color = palette[style.colors[index]]
        color.alpha = UInt8(style.opacity[index] * 17)
        return (UInt8(index), color)
      }
      let levels = known.filter { used.contains($0.0) }.map(\.1.brightness)
      if let least = levels.min(), let most = levels.max(),
        most - least >= VobSubDecoder.leastContrast || levels.count == 1 && most > 0
      {
        return Dictionary(uniqueKeysWithValues: known)
      }
    }
    return guessedColors(visible, style, pixels, object)
  }

  private func guessedColors(
    _ visible: [Int], _ style: Style, _ pixels: [UInt8], _ object: PGSObject
  ) -> [UInt8: PGSColor] {
    var counts = [0, 0, 0, 0]
    var edges = [0, 0, 0, 0]
    func isClear(_ row: Int, _ column: Int) -> Bool {
      guard (0..<object.height).contains(row), (0..<object.width).contains(column) else {
        return true
      }
      return style.opacity[Int(pixels[row * object.width + column])] == 0
    }
    for row in 0..<object.height {
      for column in 0..<object.width {
        let color = Int(pixels[row * object.width + column])
        counts[color] += 1
        if isClear(row - 1, column) || isClear(row + 1, column) || isClear(row, column - 1)
          || isClear(row, column + 1)
        {
          edges[color] += 1
        }
      }
    }
    let inside = visible.filter { counts[$0] > 0 }.sorted {
      Double(edges[$0]) / Double(counts[$0]) < Double(edges[$1]) / Double(counts[$1])
    }
    let steps = max(1, inside.count - 1)
    return Dictionary(
      uniqueKeysWithValues: inside.enumerated().map { rank, index in
        let gray = 255 * (steps - rank) / steps
        return (UInt8(index), PGSColor(rgb: gray << 16 | gray << 8 | gray))
      })
  }
}
