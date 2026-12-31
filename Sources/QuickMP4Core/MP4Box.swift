import Foundation

struct FourCC: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
  let value: UInt32

  init(_ value: UInt32) {
    self.value = value
  }

  init(stringLiteral text: StaticString) {
    self.init(String(describing: text))
  }

  init(_ text: String) {
    value = text.unicodeScalars.reduce(0) { $0 << 8 | ($1.value & 0xFF) }
  }

  var description: String {
    String(
      String.UnicodeScalarView(
        [24, 16, 8, 0].compactMap { Unicode.Scalar((value >> $0) & 0xFF) }))
  }
}

extension [UInt8] {
  func integer(at offset: Int, bytes: Int) throws -> UInt64 {
    guard offset >= 0, bytes <= count, offset <= count - bytes else {
      throw QuickMP4Error("The MP4 index is damaged.")
    }
    var value: UInt64 = 0
    for index in offset..<offset + bytes { value = value << 8 | UInt64(self[index]) }
    return value
  }

  func u16(_ offset: Int) throws -> Int { Int(try integer(at: offset, bytes: 2)) }
  func u32(_ offset: Int) throws -> Int { Int(try integer(at: offset, bytes: 4)) }

  func u64(_ offset: Int) throws -> Int {
    guard let value = Int(exactly: try integer(at: offset, bytes: 8)) else {
      throw QuickMP4Error("The MP4 index is damaged.")
    }
    return value
  }

  func fourCC(_ offset: Int) throws -> FourCC {
    FourCC(UInt32(try integer(at: offset, bytes: 4)))
  }

  mutating func put(_ value: Int, at offset: Int, bytes: Int) throws {
    guard offset >= 0, bytes <= count, offset <= count - bytes else {
      throw QuickMP4Error("The MP4 index is damaged.")
    }
    for index in 0..<bytes {
      self[offset + index] = UInt8(truncatingIfNeeded: value >> (8 * (bytes - 1 - index)))
    }
  }

  mutating func add16(_ value: Int) { addInteger(value, bytes: 2) }
  mutating func add32(_ value: Int) { addInteger(value, bytes: 4) }
  mutating func add64(_ value: Int) { addInteger(value, bytes: 8) }
  mutating func add(_ code: FourCC) { addInteger(Int(code.value), bytes: 4) }

  private mutating func addInteger(_ value: Int, bytes: Int) {
    for shift in (0..<bytes).reversed() {
      append(UInt8(truncatingIfNeeded: value >> (8 * shift)))
    }
  }
}

struct MP4Box: Equatable, Sendable {
  enum Content: Equatable, Sendable {
    case data([UInt8])
    case children([MP4Box])
  }

  static let containers: Set<FourCC> = ["moov", "trak", "mdia", "minf", "stbl", "edts", "tref"]

  var type: FourCC
  var content: Content

  init(_ type: FourCC, _ data: [UInt8]) {
    self.type = type
    content = .data(data)
  }

  init(_ type: FourCC, children: [MP4Box]) {
    self.type = type
    content = .children(children)
  }

  static func parse(_ bytes: [UInt8]) throws -> [MP4Box] {
    try parse(bytes, 0..<bytes.count, depth: 0)
  }

  private static func parse(_ bytes: [UInt8], _ range: Range<Int>, depth: Int) throws -> [MP4Box] {
    var boxes: [MP4Box] = []
    var offset = range.lowerBound
    while range.upperBound - offset >= 8 {
      var header = 8
      var size = try bytes.u32(offset)
      let type = try bytes.fourCC(offset + 4)
      if size == 0 && type.value == 0 { break }
      if size == 1 {
        size = try bytes.u64(offset + 8)
        header = 16
      } else if size == 0 {
        size = range.upperBound - offset
      }
      guard size >= header, size <= range.upperBound - offset else {
        throw QuickMP4Error("The MP4 index is damaged.")
      }
      let body = offset + header..<offset + size
      if containers.contains(type), depth < 8 {
        boxes.append(MP4Box(type, children: try parse(bytes, body, depth: depth + 1)))
      } else {
        boxes.append(MP4Box(type, Array(bytes[body])))
      }
      offset += size
    }
    return boxes
  }

  func serialized() -> [UInt8] {
    var bytes: [UInt8] = []
    append(to: &bytes)
    return bytes
  }

  private func append(to bytes: inout [UInt8]) {
    let start = bytes.count
    bytes.add32(0)
    bytes.add(type)
    switch content {
    case .data(let data): bytes += data
    case .children(let children): for child in children { child.append(to: &bytes) }
    }
    let size = bytes.count - start
    for index in 0..<4 {
      bytes[start + index] = UInt8(truncatingIfNeeded: size >> (8 * (3 - index)))
    }
  }

  var children: [MP4Box] {
    get {
      if case .children(let children) = content { return children }
      return []
    }
    set { content = .children(newValue) }
  }

  var data: [UInt8] {
    get {
      if case .data(let data) = content { return data }
      return []
    }
    set { content = .data(newValue) }
  }

  func first(_ type: FourCC) -> MP4Box? {
    children.first { $0.type == type }
  }

  func descendant(_ path: FourCC...) -> MP4Box? {
    var box: MP4Box? = self
    for type in path { box = box?.first(type) }
    return box
  }

  func require(_ path: FourCC...) throws -> MP4Box {
    var box = self
    for type in path {
      guard let next = box.first(type) else {
        throw QuickMP4Error("The MP4 index has no \(type) entry.")
      }
      box = next
    }
    return box
  }

  mutating func update<Result>(
    _ path: FourCC..., body: (inout MP4Box) throws -> Result
  ) throws -> Result {
    try update(path[...], body)
  }

  private mutating func update<Result>(
    _ path: ArraySlice<FourCC>, _ body: (inout MP4Box) throws -> Result
  ) throws -> Result {
    guard let type = path.first else { return try body(&self) }
    guard case .children(var list) = content,
      let index = list.firstIndex(where: { $0.type == type })
    else {
      throw QuickMP4Error("The MP4 index has no \(type) entry.")
    }
    content = .children([])
    defer { content = .children(list) }
    return try list[index].update(path.dropFirst(), body)
  }

  mutating func removeAll(_ types: Set<FourCC>) {
    children.removeAll { types.contains($0.type) }
  }

  var handler: FourCC? {
    guard let data = descendant("mdia", "hdlr")?.data else { return nil }
    return try? data.fourCC(8)
  }
}

struct TimedHeader {
  let isLong: Bool

  init(_ box: MP4Box) {
    isLong = box.data.first == 1
  }

  var timescale: Int { isLong ? 20 : 12 }
  var mediaDuration: Int { isLong ? 24 : 16 }
  var language: Int { isLong ? 32 : 20 }
  var trackID: Int { isLong ? 20 : 12 }
  var trackDuration: Int { isLong ? 28 : 20 }
  var alternateGroup: Int { isLong ? 46 : 34 }
  var durationBytes: Int { isLong ? 8 : 4 }
}

extension MP4Box {
  func trackID() throws -> Int {
    let header = try require("tkhd")
    return try header.data.u32(TimedHeader(header).trackID)
  }

  func mediaTimescale() throws -> Int {
    let header = try require("mdia", "mdhd")
    return max(1, try header.data.u32(TimedHeader(header).timescale))
  }

  func mediaDuration() throws -> Int {
    let header = try require("mdia", "mdhd")
    let layout = TimedHeader(header)
    return try layout.isLong
      ? header.data.u64(layout.mediaDuration) : header.data.u32(layout.mediaDuration)
  }

  func movieTimescale() throws -> Int {
    let header = try require("mvhd")
    return max(1, try header.data.u32(TimedHeader(header).timescale))
  }
}

struct TopLevelBox: Equatable, Sendable {
  let type: FourCC
  let offset: Int
  let size: Int
  let headerSize: Int
  let isOpenEnded: Bool

  static func list(_ file: ReadableFile) throws -> [TopLevelBox] {
    var boxes: [TopLevelBox] = []
    var offset = 0
    while offset < file.size {
      let head = try file.read(at: offset, upTo: 16)
      guard head.count >= 8 else { break }
      var size = try head.u32(0)
      var headerSize = 8
      let isOpenEnded = size == 0
      if isOpenEnded, try head.fourCC(4).value == 0 { break }
      if size == 1 {
        size = try head.u64(8)
        headerSize = 16
      } else if size == 0 {
        size = file.size - offset
      }
      guard size >= headerSize, size <= file.size - offset else {
        throw QuickMP4Error("The MP4 file ends too early.")
      }
      boxes.append(
        TopLevelBox(
          type: try head.fourCC(4), offset: offset, size: size, headerSize: headerSize,
          isOpenEnded: isOpenEnded))
      offset += size
    }
    return boxes
  }
}

struct SampleTable {
  let sizes: [Int]
  let offsets: [Int]
  let keyframes: [Int]?
  let decodeTimes: [Int]
  let timeOffsets: [Int]
  let descriptionCount: Int

  static func count(_ track: MP4Box) throws -> Int {
    try track.require("mdia", "minf", "stbl", "stsz").data.u32(8)
  }

  init(_ track: MP4Box) throws {
    let table = try track.require("mdia", "minf", "stbl")
    sizes = try SampleTable.sizes(table.require("stsz").data)
    offsets = try SampleTable.offsets(table, sizes: sizes)
    descriptionCount = try table.require("stsd").data.u32(4)
    if table.first("stss") == nil {
      keyframes = nil
    } else {
      var samples: Set<Int> = []
      for data in [table.first("stss"), table.first("stps")].compactMap({ $0?.data }) {
        let count = try data.u32(4)
        try SampleTable.check(data, entries: count, bytes: 4)
        for index in 0..<count { samples.insert(try data.u32(8 + 4 * index) - 1) }
      }
      keyframes = samples.filter { [sizes] in sizes.indices.contains($0) }.sorted()
    }
    let runs = try SampleTable.runs(table.require("stts").data)
    var time = 0
    var times: [Int] = []
    times.reserveCapacity(sizes.count)
    for (count, duration) in runs {
      for _ in 0..<min(count, sizes.count - times.count) {
        times.append(time)
        time += duration
      }
    }
    while times.count < sizes.count { times.append(time) }
    decodeTimes = times
    var shifts: [Int] = []
    if let composition = table.first("ctts")?.data {
      for (count, shift) in try SampleTable.runs(composition) {
        let signed = Int(Int32(truncatingIfNeeded: shift))
        shifts += repeatElement(signed, count: min(count, sizes.count - shifts.count))
      }
    }
    shifts += repeatElement(0, count: sizes.count - shifts.count)
    timeOffsets = shifts
  }

  func presentationTime(_ sample: Int) -> Int {
    decodeTimes[sample] + timeOffsets[sample]
  }

  private static func check(_ data: [UInt8], entries: Int, bytes: Int) throws {
    guard data.count >= 8, entries <= (data.count - 8) / bytes else {
      throw QuickMP4Error("The MP4 index is damaged.")
    }
  }

  private static func runs(_ data: [UInt8]) throws -> [(Int, Int)] {
    let count = try data.u32(4)
    try check(data, entries: count, bytes: 8)
    return try (0..<count).map { (try data.u32(8 + 8 * $0), try data.u32(12 + 8 * $0)) }
  }

  private static func sizes(_ data: [UInt8]) throws -> [Int] {
    let fixed = try data.u32(4)
    let count = try data.u32(8)
    if fixed > 0 {
      guard count <= 1 << 31 else { throw QuickMP4Error("The MP4 index is damaged.") }
      return [Int](repeating: fixed, count: count)
    }
    guard count <= (data.count - 12) / 4 else { throw QuickMP4Error("The MP4 index is damaged.") }
    return try (0..<count).map { try data.u32(12 + 4 * $0) }
  }

  private static func offsets(_ table: MP4Box, sizes: [Int]) throws -> [Int] {
    let chunks: [Int]
    if let short = table.first("stco")?.data {
      let count = try short.u32(4)
      try check(short, entries: count, bytes: 4)
      chunks = try (0..<count).map { try short.u32(8 + 4 * $0) }
    } else {
      let long = try table.require("co64").data
      let count = try long.u32(4)
      try check(long, entries: count, bytes: 8)
      chunks = try (0..<count).map { try long.u64(8 + 8 * $0) }
    }
    let map = try table.require("stsc").data
    let count = try map.u32(4)
    try check(map, entries: count, bytes: 12)
    var result: [Int] = []
    result.reserveCapacity(sizes.count)
    for entry in 0..<count {
      let first = try map.u32(8 + 12 * entry) - 1
      let perChunk = try map.u32(12 + 12 * entry)
      let end = entry + 1 < count ? try map.u32(20 + 12 * entry) - 1 : chunks.count
      guard first >= 0, first <= end, end <= chunks.count else {
        throw QuickMP4Error("The MP4 index is damaged.")
      }
      for chunk in first..<end {
        var offset = chunks[chunk]
        for _ in 0..<perChunk where result.count < sizes.count {
          result.append(offset)
          offset += sizes[result.count - 1]
        }
      }
    }
    guard result.count == sizes.count else { throw QuickMP4Error("The MP4 index is damaged.") }
    return result
  }
}

struct TrackEdits {
  struct Entry {
    var duration: Int
    var start: Int?
  }

  private(set) var entries: [Entry] = []

  init(_ track: MP4Box) throws {
    guard let list = track.descendant("edts", "elst")?.data else { return }
    let isLong = list.first == 1
    let size = isLong ? 20 : 12
    let count = try list.u32(4)
    guard list.count >= 8, count <= (list.count - 8) / size else {
      throw QuickMP4Error("The MP4 index is damaged.")
    }
    entries = try (0..<count).map { index in
      let offset = 8 + index * size
      let duration = try isLong ? list.u64(offset) : list.u32(offset)
      let time =
        isLong
        ? Int(Int64(bitPattern: try list.integer(at: offset + 8, bytes: 8)))
        : Int(Int32(truncatingIfNeeded: try list.u32(offset + 4)))
      return Entry(duration: duration, start: time < 0 ? nil : time)
    }
  }

  var simple: (wait: Int, duration: Int, start: Int)? {
    let isWaiting = entries.count == 2 && entries[0].start == nil
    guard entries.count == 1 || isWaiting, let last = entries.last, let start = last.start,
      last.duration > 0
    else { return nil }
    return (isWaiting ? entries[0].duration : 0, last.duration, start)
  }
}

enum MP4Table {
  static func runs(_ type: FourCC, _ values: [Int]) -> MP4Box {
    var runs: [(count: Int, value: Int)] = []
    for value in values {
      if let last = runs.last, last.value == value {
        runs[runs.count - 1].count += 1
      } else {
        runs.append((1, value))
      }
    }
    var data: [UInt8] = []
    data.reserveCapacity(8 + 8 * runs.count)
    data.add32(0)
    data.add32(runs.count)
    for run in runs {
      data.add32(run.count)
      data.add32(run.value)
    }
    return MP4Box(type, data)
  }

  static func setEdits(_ track: inout MP4Box, wait: Int, duration: Int, start: Int) {
    var edits = [(duration: duration, start: start)]
    if wait > 0 { edits.insert((wait, -1), at: 0) }
    var list: [UInt8] = []
    list.add32(1 << 24)
    list.add32(edits.count)
    for edit in edits {
      list.add64(edit.duration)
      list.add64(edit.start)
      list.add32(1 << 16)
    }
    track.removeAll(["edts"])
    let position = track.children.firstIndex { $0.type == "tkhd" } ?? 0
    track.children.insert(MP4Box("edts", children: [MP4Box("elst", list)]), at: position + 1)
  }

  static func samples(_ type: FourCC, _ samples: [Int]) -> MP4Box {
    var data: [UInt8] = []
    data.add32(0)
    data.add32(samples.count)
    for sample in samples { data.add32(sample + 1) }
    return MP4Box(type, data)
  }

  static func sizes(_ sizes: [Int]) -> MP4Box {
    var data: [UInt8] = []
    data.reserveCapacity(12 + 4 * sizes.count)
    data.add32(0)
    data.add32(0)
    data.add32(sizes.count)
    for size in sizes { data.add32(size) }
    return MP4Box("stsz", data)
  }

  static func offsets(_ offsets: [Int]) -> MP4Box {
    var data: [UInt8] = []
    data.reserveCapacity(8 + 8 * offsets.count)
    data.add32(0)
    data.add32(offsets.count)
    for offset in offsets { data.add64(offset) }
    return MP4Box("co64", data)
  }

  static func oneSamplePerChunk(_ descriptions: [(firstSample: Int, description: Int)]) -> MP4Box {
    var data: [UInt8] = []
    data.add32(0)
    data.add32(descriptions.count)
    for entry in descriptions {
      data.add32(entry.firstSample + 1)
      data.add32(1)
      data.add32(entry.description)
    }
    return MP4Box("stsc", data)
  }
}
