import Foundation

struct DolbySoundFrame: Equatable {
  private static let speakers = [2, 1, 2, 3, 3, 4, 4, 5]
  private static let checksums: [UInt16] = (0..<256).map { byte in
    (0..<8).reduce(UInt16(byte) << 8) { value, _ in
      value & 0x8000 == 0 ? value << 1 : value << 1 ^ 0x8005
    }
  }

  var rate: Int
  var mode: Int
  var hasBass: Bool
  var bitRate: Int
  var channels: Int { DolbySoundFrame.speakers[mode] + (hasBass ? 1 : 0) }

  init?(_ bytes: [UInt8]) {
    guard bytes.count >= 8, bytes[0] == 0x0B, bytes[1] == 0x77 else { return nil }
    let head = (0..<4).map { Int(bytes[2 * $0]) << 8 | Int(bytes[2 * $0 + 1]) }
    rate = head[2] >> 14
    let version = head[2] >> 3 & 31
    if version > 10 {
      mode = head[2] >> 9 & 7
      hasBass = head[2] >> 8 & 1 == 1
      bitRate = 0
    } else {
      mode = head[3] >> 13
      bitRate = head[2] >> 9 & 31
      var skipped = 3
      if mode & 1 == 1, mode != 1 { skipped += 2 }
      if mode & 4 != 0 { skipped += 2 }
      if mode == 2 { skipped += 2 }
      hasBass = head[3] >> (15 - skipped) & 1 == 1
    }
  }

  static func isIntact(_ bytes: [UInt8]) -> Bool {
    guard bytes.count >= 8, bytes[0] == 0x0B, bytes[1] == 0x77 else { return false }
    guard bytes[5] >> 3 > 10 else { return checksum(bytes[2...]) == 0 }
    var start = 0
    while start < bytes.count {
      guard bytes.count - start >= 8, bytes[start] == 0x0B, bytes[start + 1] == 0x77 else {
        return false
      }
      let size = 2 * ((Int(bytes[start + 2]) & 7) << 8 | Int(bytes[start + 3])) + 2
      guard size >= 8, size <= bytes.count - start,
        checksum(bytes[(start + 2)..<(start + size)]) == 0
      else { return false }
      start += size
    }
    return true
  }

  static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt16 {
    let table = checksums
    return bytes.reduce(0) { $0 << 8 ^ table[Int(UInt8($0 >> 8) ^ $1)] }
  }
}

enum SoundRepair {
  struct Result: Equatable {
    var replacedFrames = 0
    var channels: Int?
  }

  private static let entryHeader = 28
  private static let inspectedFrames = 64
  private static let rareShare = 100
  private static let fewestCommonFrames = 16
  private static let mostUnusualFrames = 4096

  static func repairDolby(
    _ track: inout MP4Box, media: ReadableFile, checksEveryFrame: Bool
  ) throws -> Result {
    let table = try SampleTable(track)
    guard table.descriptionCount == 1, !table.sizes.isEmpty else { return Result() }
    var result = Result()
    var frames: [DolbySoundFrame] = []
    if checksEveryFrame {
      var intact: [Bool] = []
      intact.reserveCapacity(table.sizes.count)
      for (offset, size) in zip(table.offsets, table.sizes) {
        let bytes = try media.read(at: offset, upTo: size)
        intact.append(bytes.count == size && DolbySoundFrame.isIntact(bytes))
        if intact.last == true, let frame = DolbySoundFrame(bytes), frames.last != frame {
          frames.append(frame)
        }
      }
      result.replacedFrames = try replaceDamaged(&track, table, intact)
    } else {
      let step = max(1, table.sizes.count / inspectedFrames)
      for index in stride(from: 0, to: table.sizes.count, by: step) {
        let bytes = try media.read(at: table.offsets[index], upTo: min(8, table.sizes[index]))
        if let frame = DolbySoundFrame(bytes) { frames.append(frame) }
      }
      let intact = try unusualFrames(table).reduce(
        into: [Bool](repeating: true, count: table.sizes.count)
      ) { intact, index in
        let bytes = try media.read(at: table.offsets[index], upTo: table.sizes[index])
        intact[index] = DolbySoundFrame.isIntact(bytes)
      }
      result.replacedFrames = try replaceDamaged(&track, table, intact)
    }
    if let widest = frames.max(by: { $0.channels < $1.channels }),
      try widen(&track, to: widest)
    {
      result.channels = widest.channels
    }
    return result
  }

  private static func unusualFrames(_ table: SampleTable) -> [Int] {
    var counts: [Int: Int] = [:]
    for size in table.sizes { counts[size, default: 0] += 1 }
    let fewest = max(fewestCommonFrames, table.sizes.count / rareShare)
    let common = Set(counts.filter { $0.value >= fewest }.keys)
    let unusual = table.sizes.indices.filter { $0 == 0 || !common.contains(table.sizes[$0]) }
    return unusual.count <= mostUnusualFrames ? unusual : [0]
  }

  private static func replaceDamaged(
    _ track: inout MP4Box, _ table: SampleTable, _ intact: [Bool]
  ) throws -> Int {
    let damaged = intact.count { !$0 }
    guard damaged > 0, damaged * 2 < intact.count, var good = intact.firstIndex(of: true) else {
      return 0
    }
    let used = intact.indices.map { index in
      if intact[index] { good = index }
      return good
    }
    try track.update("mdia", "minf", "stbl") { box in
      box.removeAll(["stsz", "stz2", "stsc", "stco", "co64"])
      box.children += [
        MP4Table.sizes(used.map { table.sizes[$0] }), MP4Table.oneSamplePerChunk([(0, 1)]),
        MP4Table.offsets(used.map { table.offsets[$0] }),
      ]
    }
    return damaged
  }

  private static func widen(_ track: inout MP4Box, to frame: DolbySoundFrame) throws -> Bool {
    var isChanged = false
    try updateBoxes(&track) { entry, boxes in
      for index in boxes.indices {
        var data = boxes[index].data
        let mode = frame.mode << 1 | (frame.hasBass ? 1 : 0)
        let old: Int
        switch boxes[index].type {
        case "dac3" where data.count >= 3:
          let settings = try Int(data.integer(at: 0, bytes: 3))
          guard settings >> 22 == frame.rate else { continue }
          old = settings >> 10 & 15
          let kept = settings & ~(0x1FF << 5)
          try data.put(kept | mode << 10 | frame.bitRate << 5, at: 0, bytes: 3)
        case "dec3" where data.count >= 5:
          guard Int(data[2] >> 6) == frame.rate, data[1] & 7 == 0, data[4] >> 1 & 15 == 0 else {
            continue
          }
          old = Int(data[3] & 15)
          data[3] = data[3] & 0xF0 | UInt8(mode)
        default: continue
        }
        var current = frame
        current.mode = old >> 1
        current.hasBass = old & 1 == 1
        guard current.channels < frame.channels else { continue }
        boxes[index].data = data
        try entry.data.put(frame.channels, at: 16, bytes: 2)
        isChanged = true
      }
    }
    return isChanged
  }

  static func describeHighEfficiency(
    _ track: inout MP4Box, profile: String, sampleRate: Int
  ) throws -> Bool {
    guard profile == "HE-AAC" || profile == "HE-AACv2" else { return false }
    var isChanged = false
    try updateBoxes(&track) { entry, boxes in
      guard entry.type == "mp4a" else { return }
      for index in boxes.indices where boxes[index].type == "esds" {
        let data = boxes[index].data
        guard data.count > 4,
          let updated = try updateSettings(
            Array(data[4...]),
            {
              highEfficiency($0, hasStereoData: profile == "HE-AACv2", sampleRate: sampleRate)
            })
        else { continue }
        boxes[index].data = Array(data[..<4]) + updated
        isChanged = true
      }
    }
    return isChanged
  }

  static func highEfficiency(
    _ settings: [UInt8], hasStereoData: Bool, sampleRate: Int
  ) -> [UInt8]? {
    let rates = [
      96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8000,
      7350,
    ]
    guard settings.count >= 2 else { return nil }
    let start = Int(settings[0]) << 8 | Int(settings[1])
    let channels = start >> 3 & 15
    guard start >> 11 == 2, start & 7 == 0, channels > 0, rates.indices.contains(start >> 7 & 15),
      let extended = rates.firstIndex(of: sampleRate),
      rates[start >> 7 & 15] * 2 == sampleRate
    else { return nil }
    if settings.count >= 5, settings[2] == 0x56, settings[3] == 0xE5, settings[4] & 0x80 != 0 {
      return nil
    }
    var writer = BitWriter()
    for (value, width) in [(start, 16), (0x2B7, 11), (5, 5), (1, 1), (extended, 4)] {
      writer.bits(value, width)
    }
    if hasStereoData, channels == 1 {
      writer.bits(0x548, 11)
      writer.bits(1, 1)
    }
    writer.align()
    return writer.bytes
  }

  private static func updateSettings(
    _ data: [UInt8], _ change: ([UInt8]) -> [UInt8]?
  ) throws -> [UInt8]? {
    var isChanged = false
    let result = try descriptors(data).map { tag, body in
      var body = body
      let header: Int
      switch tag {
      case 3:
        guard body.count >= 3 else { throw QuickMP4Error("The MP4 index is damaged.") }
        let flags = body[2]
        var length = 3 + (flags & 0x80 != 0 ? 2 : 0)
        if flags & 0x40 != 0, body.count > length { length += 1 + Int(body[length]) }
        header = length + (flags & 0x20 != 0 ? 2 : 0)
      case 4: header = 13
      case 5:
        if let settings = change(body) {
          body = settings
          isChanged = true
        }
        return serialize(tag, body)
      default: return serialize(tag, body)
      }
      if body.count > header, let inner = try updateSettings(Array(body[header...]), change) {
        body = Array(body[..<header]) + inner
        isChanged = true
      }
      return serialize(tag, body)
    }
    return isChanged ? result.flatMap { $0 } : nil
  }

  private static func descriptors(_ data: [UInt8]) throws -> [(UInt8, [UInt8])] {
    var result: [(UInt8, [UInt8])] = []
    var position = 0
    while position < data.count {
      let tag = data[position]
      position += 1
      var length = 0
      var isLast = false
      for _ in 0..<4 where !isLast {
        guard position < data.count else { throw QuickMP4Error("The MP4 index is damaged.") }
        length = length << 7 | Int(data[position] & 0x7F)
        isLast = data[position] & 0x80 == 0
        position += 1
      }
      guard length <= data.count - position else {
        throw QuickMP4Error("The MP4 index is damaged.")
      }
      result.append((tag, Array(data[position..<position + length])))
      position += length
    }
    return result
  }

  private static func serialize(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
    let length = body.count
    return [
      tag, UInt8(length >> 21 & 0x7F) | 0x80, UInt8(length >> 14 & 0x7F) | 0x80,
      UInt8(length >> 7 & 0x7F) | 0x80, UInt8(length & 0x7F),
    ] + body
  }

  private static func updateBoxes(
    _ track: inout MP4Box, _ change: (inout MP4Box, inout [MP4Box]) throws -> Void
  ) throws {
    try MP4Finalizer.updateSampleEntries(&track) { entry in
      guard entry.data.count > entryHeader, try entry.data.u16(8) == 0,
        var boxes = try? MP4Box.parse(Array(entry.data[entryHeader...]))
      else { return }
      let original = boxes
      try change(&entry, &boxes)
      guard boxes != original else { return }
      entry.data = Array(entry.data[..<entryHeader]) + boxes.flatMap { $0.serialized() }
    }
  }
}

enum TrackLength {
  static func repair(_ moov: inout MP4Box) throws -> Bool {
    guard let position = moov.children.firstIndex(where: { $0.handler == "vide" }),
      try TrackEdits(moov.children[position]).entries.isEmpty
    else { return false }
    var track = moov.children[position]
    let table = try SampleTable(track)
    guard
      let last = table.sizes.indices.max(by: {
        table.presentationTime($0) < table.presentationTime($1)
      })
    else { return false }
    let next =
      last + 1 < table.sizes.count ? table.decodeTimes[last + 1] : try track.mediaDuration()
    let end = table.presentationTime(last) + max(1, next - table.decodeTimes[last])
    let movieTimescale = try moov.movieTimescale()
    let scaled = Double(end) * Double(movieTimescale) / Double(try track.mediaTimescale())
    let duration = Int(scaled.rounded(.up))
    let header = try track.require("tkhd")
    let layout = TimedHeader(header)
    let stored = try Int(
      header.data.integer(at: layout.trackDuration, bytes: layout.durationBytes))
    guard try duration > stored || end > track.mediaDuration(), duration < Int(UInt32.max) else {
      return false
    }
    try track.update("tkhd") { header in
      try header.data.put(duration, at: layout.trackDuration, bytes: layout.durationBytes)
    }
    MP4Table.setEdits(&track, wait: 0, duration: duration, start: 0)
    moov.children[position] = track
    try moov.update("mvhd") { header in
      let layout = TimedHeader(header)
      let current = try Int(
        header.data.integer(at: layout.mediaDuration, bytes: layout.durationBytes))
      if duration > current {
        try header.data.put(duration, at: layout.mediaDuration, bytes: layout.durationBytes)
      }
    }
    return true
  }
}
