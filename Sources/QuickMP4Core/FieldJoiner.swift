import Foundation

struct FieldJoiner {
  struct Result: Equatable, Sendable {
    var joined = 0
    var bytesMoved = 0
  }

  private struct Sample {
    var index: Int
    var first: Range<Int>
    var second: Range<Int>?
  }

  private static let largestGap = 4096
  private static let bufferSize = 4 << 20
  private static let headerSize = 16

  static func join(_ moov: inout MP4Box, media: URL) throws -> Result? {
    guard let position = moov.children.firstIndex(where: { $0.handler == "vide" }) else {
      return nil
    }
    let track = moov.children[position]
    let table = try SampleTable(track)
    let file = try ReadableFile(media)
    let video = CodedVideo(try track.require("mdia", "minf", "stbl", "stsd"))
    guard table.descriptionCount == 1,
      let samples = try pair(table, file, video)
    else { return nil }

    let output = try WritableFile(existing: media)
    let boxes = try TopLevelBox.list(file)
    let used = try otherOffsets(moov, except: position)
    var result = Result(joined: table.sizes.count - samples.count)
    var offsets: [Int] = []
    var sizes: [Int] = []
    var end = file.size + headerSize
    var buffer: [UInt8] = []
    for sample in samples {
      try Task.checkCancellation()
      guard let second = sample.second else {
        offsets.append(sample.first.lowerBound)
        sizes.append(sample.first.count)
        continue
      }
      let distance = second.lowerBound - sample.first.upperBound
      let isReady = distance == 0
      if isReady || canFill(sample.first.upperBound, distance, video, used: used, boxes: boxes) {
        if !isReady {
          try output.write(
            filler(distance, lengthSize: video.lengthSize), at: sample.first.upperBound)
        }
        offsets.append(sample.first.lowerBound)
        sizes.append(second.upperBound - sample.first.lowerBound)
      } else {
        offsets.append(end + buffer.count)
        sizes.append(sample.first.count + second.count)
        buffer += try file.read(at: sample.first.lowerBound, count: sample.first.count)
        buffer += try file.read(at: second.lowerBound, count: second.count)
        if buffer.count >= bufferSize {
          try output.write(buffer, at: end)
          end += buffer.count
          buffer.removeAll(keepingCapacity: true)
        }
      }
    }
    try output.write(buffer, at: end)
    end += buffer.count
    result.bytesMoved = end - file.size - headerSize
    if result.bytesMoved > 0 {
      var header: [UInt8] = []
      header.add32(1)
      header.add("mdat")
      header.add64(end - file.size)
      try output.write(header, at: file.size)
    }
    try rebuild(&moov.children[position], table, samples.map(\.index), sizes, offsets)
    return result
  }

  private static func pair(
    _ table: SampleTable, _ file: ReadableFile, _ video: CodedVideo
  ) throws -> [Sample]? {
    var references = H264References()
    for unit in video.parameterSets { references.learn(unit) }
    var samples: [Sample] = []
    var waiting: H264References.Field?
    var isJoined = false
    for index in table.sizes.indices {
      try Task.checkCancellation()
      let range = table.offsets[index]..<table.offsets[index] + table.sizes[index]
      let field = try field(range, file, video.lengthSize, &references)
      if references.hasOnlyFrames { return nil }
      if let first = waiting, let field, first.isCompleted(by: field) {
        samples[samples.count - 1].second = range
        waiting = nil
        isJoined = true
      } else {
        samples.append(Sample(index: index, first: range))
        waiting = field
      }
    }
    return isJoined ? samples : nil
  }

  private static func field(
    _ range: Range<Int>, _ file: ReadableFile, _ lengthSize: Int,
    _ references: inout H264References
  ) throws -> H264References.Field? {
    var result: H264References.Field?
    var isSingle = true
    try CodedVideo.visitUnits(
      file, offset: range.lowerBound, size: range.count, lengthSize: lengthSize, keeping: 256,
      window: 512
    ) { unit in
      switch unit[0] & 31 {
      case 7, 8: references.learn(unit[...])
      case 1, 5:
        let field = references.field(unit)
        isSingle = field != nil && (result == nil || result?.isBottom == field?.isBottom)
        result = result ?? field
      default: break
      }
      return isSingle
    }
    return isSingle ? result : nil
  }

  private static func otherOffsets(_ moov: MP4Box, except position: Int) throws -> [Int] {
    var offsets: [Int] = []
    for index in moov.children.indices where moov.children[index].type == "trak" {
      if index != position { offsets += try SampleTable(moov.children[index]).offsets }
    }
    return offsets.sorted()
  }

  private static func canFill(
    _ start: Int, _ distance: Int, _ video: CodedVideo, used: [Int], boxes: [TopLevelBox]
  ) -> Bool {
    guard distance > video.lengthSize, distance <= largestGap else { return false }
    let gap = start..<start + distance
    guard
      boxes.contains(where: {
        $0.offset + $0.headerSize <= gap.lowerBound && gap.upperBound <= $0.offset + $0.size
      })
    else { return false }
    var low = 0
    var high = used.count
    while low < high {
      let middle = (low + high) / 2
      if used[middle] < gap.lowerBound { low = middle + 1 } else { high = middle }
    }
    return low == used.count || used[low] >= gap.upperBound
  }

  private static func filler(_ count: Int, lengthSize: Int) -> [UInt8] {
    let length = count - lengthSize
    var bytes = (0..<lengthSize).map {
      UInt8(truncatingIfNeeded: length >> (8 * (lengthSize - 1 - $0)))
    }
    bytes.append(12)
    if length > 1 {
      bytes += [UInt8](repeating: 0xFF, count: length - 2)
      bytes.append(0x80)
    }
    return bytes
  }

  private static func rebuild(
    _ track: inout MP4Box, _ table: SampleTable, _ kept: [Int], _ sizes: [Int], _ offsets: [Int]
  ) throws {
    let total = try track.mediaDuration()
    let times = kept.map { table.decodeTimes[$0] }
    let ends = Array(times.dropFirst()) + [max(total, (times.last ?? 0) + 1)]
    let shown = kept.enumerated().map { index, sample in
      let next = index + 1 < kept.count ? kept[index + 1] : table.sizes.count
      return (sample..<next).map(table.presentationTime).min() ?? 0
    }
    try track.update("mdia", "minf", "stbl") { box in
      box.removeAll([
        "stts", "ctts", "stsz", "stz2", "stsc", "stco", "co64", "stss", "stps", "sdtp", "cslg",
        "sgpd", "sbgp",
      ])
      box.children.append(MP4Table.runs("stts", zip(times, ends).map { $1 - $0 }))
      let delays = zip(shown, times).map { $0 - $1 }
      if delays.contains(where: { $0 != 0 }) {
        box.children.append(MP4Table.runs("ctts", delays))
      }
      if let keyframes = table.keyframes.map(Set.init) {
        box.children.append(
          MP4Table.samples("stss", kept.indices.filter { keyframes.contains(kept[$0]) }))
      }
      box.children.append(MP4Table.sizes(sizes))
      box.children.append(MP4Table.oneSamplePerChunk([(0, 1)]))
      box.children.append(MP4Table.offsets(offsets))
    }
  }
}
