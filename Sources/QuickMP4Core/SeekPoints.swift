import Foundation

struct SeekPoints: Equatable, Sendable {
  private enum Kind {
    case full
    case partial
    case unusable
  }

  private static let checkedFrames = 64

  var full = 0
  var partial = 0
  var unusable = 0
  var removedFrames = 0

  static func mark(_ moov: inout MP4Box, media: URL, codec: String) throws -> SeekPoints? {
    guard let position = moov.children.firstIndex(where: { $0.handler == "vide" }) else {
      return nil
    }
    if codec == "av1" {
      try moov.children[position].update("mdia", "minf", "stbl") { $0.removeAll(["sdtp"]) }
    }
    let file = try ReadableFile(media)
    var result = SeekPoints()
    var table = try SampleTable(moov.children[position])
    var removed = IndexSet()
    let kinds = try classify(table, moov.children[position], file, codec)
    if let first = kinds.first {
      var opening = IndexSet(integersIn: 0..<first.sample)
      if first.kind != .full, try startsOpen(table, first.sample, file, codec) {
        opening.insert(integersIn: leadingFrames(table, first.sample))
      }
      let movieTimescale = try moov.movieTimescale()
      if !opening.isEmpty,
        try FrameTrimmer.remove(
          opening, from: &moov.children[position], table, movieTimescale: movieTimescale)
      {
        result.removedFrames = opening.count
        removed = opening
        table = try SampleTable(moov.children[position])
      }
    }
    guard table.keyframes != nil, !kinds.isEmpty else { return result }
    var full: [Int] = []
    var partial: [Int] = []
    for (index, entry) in kinds.enumerated() {
      let sample = entry.sample - removed.count(in: 0..<entry.sample)
      switch entry.kind {
      case _ where index == 0: full.append(sample)
      case .full: full.append(sample)
      case .partial: partial.append(sample)
      case .unusable: result.unusable += 1
      }
    }
    try moov.children[position].update("mdia", "minf", "stbl") { box in
      box.removeAll(["stss", "stps"])
      box.children.append(MP4Table.samples("stss", full))
      if !partial.isEmpty { box.children.append(MP4Table.samples("stps", partial)) }
    }
    result.full = full.count
    result.partial = partial.count
    return result
  }

  private static func leadingFrames(_ table: SampleTable, _ keyframe: Int) -> Range<Int> {
    let shown = table.presentationTime(keyframe)
    var end = keyframe + 1
    while end < table.sizes.count, table.presentationTime(end) < shown { end += 1 }
    return keyframe + 1..<end
  }

  private static func classify(
    _ table: SampleTable, _ track: MP4Box, _ file: ReadableFile, _ codec: String
  ) throws -> [(sample: Int, kind: Kind)] {
    guard let keyframes = table.keyframes else { return [] }
    var references = H264References()
    var lengthSize = 4
    if codec == "h264" || codec == "hevc" {
      let stream = CodedVideo(try track.require("mdia", "minf", "stbl", "stsd"))
      lengthSize = stream.lengthSize
      for unit in stream.parameterSets { references.learn(unit) }
    }
    return try keyframes.enumerated().map { index, sample in
      try Task.checkCancellation()
      let hasLeading = !leadingFrames(table, sample).isEmpty
      switch codec {
      case "hevc":
        let units = try CodedVideo.units(
          file, offset: table.offsets[sample], size: table.sizes[sample], lengthSize: lengthSize,
          keeping: 2)
        let kind = units.lazy.map { Int($0[0] >> 1 & 63) }.first { $0 < 32 }
        switch kind {
        case .some(16...20): return (sample, .full)
        case 21: return (sample, hasLeading ? .partial : .full)
        default: return (sample, .unusable)
        }
      case "h264":
        let next = index + 1 < keyframes.count ? keyframes[index + 1] : table.sizes.count
        return (
          sample,
          try kind(of: sample, next: next, table, file, lengthSize: lengthSize, &references)
        )
      case "mpeg1video", "mpeg2video":
        return (sample, hasLeading ? .partial : .full)
      default:
        return (sample, .full)
      }
    }
  }

  private static func kind(
    of keyframe: Int, next: Int, _ table: SampleTable, _ file: ReadableFile, lengthSize: Int,
    _ references: inout H264References
  ) throws -> Kind {
    references.start()
    for sample in keyframe..<min(next, keyframe + checkedFrames) {
      let units = try CodedVideo.units(
        file, offset: table.offsets[sample], size: table.sizes[sample], lengthSize: lengthSize,
        keeping: 512)
      if sample == keyframe {
        if units.contains(where: { $0[0] & 31 == 5 }) { return .full }
        for unit in units { references.learn(unit[...]) }
      }
      let slices = units.filter { $0[0] & 31 == 1 }
      guard (try? references.decodes(slices)) == true else { return .unusable }
      if references.isFull { break }
    }
    return .partial
  }

  private static func startsOpen(
    _ table: SampleTable, _ keyframe: Int, _ file: ReadableFile, _ codec: String
  ) throws -> Bool {
    switch codec {
    case "h264":
      return true
    case "mpeg1video", "mpeg2video":
      let bytes = try file.read(
        at: table.offsets[keyframe], upTo: min(table.sizes[keyframe], 4096))
      for index in bytes.indices.dropLast(7)
      where bytes[index...].starts(with: [0, 0, 1, 0xB8]) {
        return bytes[index + 7] >> 6 & 1 == 0
      }
      return false
    default:
      return false
    }
  }
}

struct CodedVideo {
  private(set) var lengthSize = 4
  private(set) var parameterSets: [ArraySlice<UInt8>] = []

  init(_ descriptions: MP4Box) {
    let entries = (try? MP4Box.parse(Array(descriptions.data.dropFirst(8)))) ?? []
    for entry in entries where entry.data.count > 78 {
      let boxes = (try? MP4Box.parse(Array(entry.data[78...]))) ?? []
      if let data = boxes.first(where: { $0.type == "hvcC" })?.data, data.count > 21 {
        lengthSize = Int(data[21] & 3) + 1
      }
      guard let data = boxes.first(where: { $0.type == "avcC" })?.data, data.count > 6 else {
        continue
      }
      lengthSize = Int(data[4] & 3) + 1
      var offset = 5
      for mask: UInt8 in [31, 255] {
        guard offset < data.count else { break }
        let count = Int(data[offset] & mask)
        offset += 1
        for _ in 0..<count {
          guard let size = try? data.u16(offset), offset + 2 + size <= data.count else { break }
          parameterSets.append(data[(offset + 2)..<(offset + 2 + size)])
          offset += 2 + size
        }
      }
    }
  }

  static func units(
    _ file: ReadableFile, offset: Int, size: Int, lengthSize: Int, keeping: Int
  ) throws -> [[UInt8]] {
    var units: [[UInt8]] = []
    try visitUnits(
      file, offset: offset, size: size, lengthSize: lengthSize, keeping: keeping
    ) { unit in
      units.append(unit)
      return true
    }
    return units
  }

  static func visitUnits(
    _ file: ReadableFile, offset: Int, size: Int, lengthSize: Int, keeping: Int,
    window: Int = 4096, _ body: ([UInt8]) throws -> Bool
  ) throws {
    let start = try file.read(at: offset, upTo: min(size, window))
    func bytes(_ position: Int, _ count: Int) throws -> [UInt8] {
      position + count <= start.count
        ? Array(start[position..<position + count])
        : try file.read(at: offset + position, upTo: count)
    }
    var position = 0
    while position + lengthSize < size {
      let length = Int(try bytes(position, lengthSize).integer(at: 0, bytes: lengthSize))
      position += lengthSize
      guard length > 0, length <= size - position else { return }
      let unit = try bytes(position, min(length, keeping))
      guard !unit.isEmpty, try body(unit) else { return }
      position += length
    }
  }
}
