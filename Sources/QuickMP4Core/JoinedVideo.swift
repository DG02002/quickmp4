import Foundation

struct JoinedVideo {
  enum Codec: String {
    case hevc
    case h264

    func isParameterSet(_ byte: UInt8) -> Bool {
      switch self {
      case .hevc: (byte >> 1) & 63 == 33
      case .h264: byte & 31 == 7
      }
    }

    func isPicture(_ byte: UInt8) -> Bool {
      switch self {
      case .hevc: (byte >> 1) & 63 < 32
      case .h264: (1...5).contains(byte & 31)
      }
    }

    var configuration: FourCC { self == .hevc ? "hvcC" : "avcC" }
  }

  private static let visualHeader = 78
  let codec: Codec
  let tag: String
  let tools: Tools
  let workspace: URL

  func repair(_ file: URL, _ moov: inout MP4Box) async throws -> Int? {
    guard let position = moov.children.firstIndex(where: { $0.handler == "vide" }) else {
      return nil
    }
    var track = moov.children[position]
    let table = try SampleTable(track)
    let source = try ReadableFile(file)
    let keyframes = table.keyframes ?? Array(table.sizes.indices)
    guard table.descriptionCount == 1, let first = keyframes.first else { return nil }
    let description = try track.require("mdia", "minf", "stbl", "stsd").data
    guard let original = try MP4Box.parse(Array(description.dropFirst(8))).first else { return nil }
    let header = parameterSet(inConfiguration: original)
    var current = header
    var changes: [(sample: Int, settings: [UInt8]?, keyframe: Int?)] = [(0, current, nil)]
    var isFirst = true
    for sample in keyframes {
      try Task.checkCancellation()
      let found = try parameterSet(
        source, offset: table.offsets[sample], size: table.sizes[sample])
      guard let found else { continue }
      if isFirst || found != current {
        if sample == first {
          changes = [(0, found, sample)]
        } else {
          changes.append((sample, found, sample))
        }
        current = found
      }
      isFirst = false
    }
    changes = changes.reduce(into: []) { list, change in
      if list.last?.settings != change.settings { list.append(change) }
    }
    guard changes.count > 1 || changes[0].settings != header else { return nil }

    var known: [[UInt8]?] = []
    var entries: [MP4Box] = []
    var ranges: [(firstSample: Int, description: Int)] = []
    for change in changes {
      if let index = known.firstIndex(of: change.settings) {
        ranges.append((change.sample, index + 1))
        continue
      }
      if let keyframe = change.keyframe {
        let bytes = try source.read(at: table.offsets[keyframe], count: table.sizes[keyframe])
        entries.append(try await sampleEntry(for: bytes, keeping: original))
      } else {
        entries.append(original)
      }
      known.append(change.settings)
      ranges.append((change.sample, entries.count))
    }
    try track.update("mdia", "minf", "stbl") { box in
      box.removeAll(["stsc", "stco", "co64"])
      try box.update("stsd") { list in
        var data: [UInt8] = []
        data.add32(0)
        data.add32(entries.count)
        list.data = data + entries.flatMap { $0.serialized() }
      }
      box.children.append(MP4Table.oneSamplePerChunk(ranges))
      box.children.append(MP4Table.offsets(table.offsets))
    }
    moov.children[position] = track
    return entries.count
  }

  private func units(_ bytes: [UInt8]) -> [ArraySlice<UInt8>] {
    var units: [ArraySlice<UInt8>] = []
    var offset = 0
    while let size = try? bytes.u32(offset), size > 0, size <= bytes.count - offset - 4 {
      units.append(bytes[(offset + 4)..<(offset + 4 + size)])
      offset += 4 + size
    }
    return units
  }

  private func parameterSet(
    _ file: ReadableFile, offset: Int, size: Int
  ) throws -> [UInt8]? {
    var position = 0
    while position + 5 <= size {
      let header = try file.read(at: offset + position, count: 5)
      let length = try header.u32(0)
      guard length > 0, length <= size - position - 4 else { return nil }
      if codec.isParameterSet(header[4]) {
        return try file.read(at: offset + position + 4, count: min(length, 1 << 16))
      }
      if codec.isPicture(header[4]) { return nil }
      position += 4 + length
    }
    return nil
  }

  private func parameterSet(inConfiguration entry: MP4Box) -> [UInt8]? {
    guard entry.data.count > JoinedVideo.visualHeader,
      let boxes = try? MP4Box.parse(Array(entry.data[JoinedVideo.visualHeader...])),
      let data = boxes.first(where: { $0.type == codec.configuration })?.data
    else { return nil }
    switch codec {
    case .h264:
      guard data.count > 8, data[5] & 31 > 0, let size = try? data.u16(6), size + 8 <= data.count
      else { return nil }
      return Array(data[8..<8 + size])
    case .hevc:
      guard data.count > 23 else { return nil }
      var offset = 23
      for _ in 0..<data[22] {
        guard offset + 3 <= data.count, let count = try? data.u16(offset + 1) else { return nil }
        let type = data[offset] & 63
        offset += 3
        for _ in 0..<count {
          guard let size = try? data.u16(offset), offset + 2 + size <= data.count else {
            return nil
          }
          if type == 33 { return Array(data[(offset + 2)..<(offset + 2 + size)]) }
          offset += 2 + size
        }
      }
      return nil
    }
  }

  private func sampleEntry(for keyframe: [UInt8], keeping original: MP4Box) async throws -> MP4Box {
    let input = workspace.appending(path: "keyframe.\(codec.rawValue)")
    let output = workspace.appending(path: "keyframe.mp4")
    defer {
      try? FileManager.default.removeItem(at: input)
      try? FileManager.default.removeItem(at: output)
    }
    var stream: [UInt8] = []
    for unit in units(keyframe) { stream += [0, 0, 0, 1] + unit }
    try Data(stream).write(to: input)
    let result = try await ToolProcess.run(
      tools.ffmpeg,
      [
        "-v", "error", "-nostdin", "-y", "-f", codec.rawValue, "-i",
        input.path(percentEncoded: false), "-c", "copy", "-tag:v", tag, "-strict", "unofficial",
        output.path(percentEncoded: false),
      ])
    guard result.status == 0,
      let moov = try MP4Finalizer.readIndex(ReadableFile(output)),
      let track = moov.children.first(where: { $0.handler == "vide" }),
      var entry = try MP4Box.parse(
        Array(track.require("mdia", "minf", "stbl", "stsd").data.dropFirst(8))
      ).first
    else { throw QuickMP4Error("The video changes its settings in a way that can't be saved.") }
    let header = JoinedVideo.visualHeader
    guard entry.data.count >= header, original.data.count >= header else { return entry }
    let present = Set(try MP4Box.parse(Array(entry.data[header...])).map(\.type))
    let missing = try MP4Box.parse(Array(original.data[header...])).filter {
      !present.contains($0.type) && $0.type != "btrt"
    }
    entry.data += missing.flatMap { $0.serialized() }
    return entry
  }
}
