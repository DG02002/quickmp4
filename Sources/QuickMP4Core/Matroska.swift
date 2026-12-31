import Foundation
import Synchronization

struct MatroskaFrame: Equatable, Sendable {
  var offset: Int
  var size: Int
  var time: Int
  var duration: Int
  var isKeyframe: Bool
}

struct MatroskaTrack: Equatable, Sendable {
  enum Encoding: Equatable, Sendable {
    case zlib
    case strippedHeader([UInt8])
    case unsupported
  }

  var number = 0
  var type = 0
  var codec = ""
  var privateData: [UInt8] = []
  var codecDelay = 0
  var language: String?
  var title: String?
  var encodings: [Encoding] = []

  var isVideo: Bool { type == 1 }
  var isAudio: Bool { type == 2 }
  var isSubtitle: Bool { type == 17 }

  var streamKind: String? {
    switch type {
    case 1: "video"
    case 2: "audio"
    case 17: "subtitle"
    case 33: "data"
    default: nil
    }
  }
}

struct MatroskaChapterList: Equatable, Sendable {
  struct Entry: Equatable, Sendable {
    var start: Int
    var names: [(language: String, text: String)]

    static func == (left: Entry, right: Entry) -> Bool {
      left.start == right.start
        && left.names.elementsEqual(right.names) {
          $0.language == $1.language && $0.text == $1.text
        }
    }
  }

  var entries: [Entry] = []
  var isOrdered = false
}

struct MatroskaFile: Sendable {
  var timestampScale = 1_000_000
  var writingApp = ""
  var tracks: [MatroskaTrack] = []
  var chapters = MatroskaChapterList()
  var frames: [Int: [MatroskaFrame]] = [:]
  var declaredSize = 0
  var actualSize = 0
  var hasBrokenStructure = false

  var isIncomplete: Bool { declaredSize > actualSize }
  var isIntact: Bool { !isIncomplete && !hasBrokenStructure }

  func milliseconds(_ ticks: Int) -> Int {
    timestampScale == 1_000_000
      ? ticks : Int((Double(ticks) * Double(timestampScale) / 1_000_000).rounded())
  }
}

private struct Element {
  let id: Int
  let start: Int
  let size: Int?
}

private struct EBMLError: Error {}

private struct FileWindow {
  let file: ReadableFile
  private var start = 0
  private var bytes: [UInt8] = []

  init(_ file: ReadableFile) {
    self.file = file
  }

  mutating func byte(_ offset: Int) throws -> UInt8 {
    if offset < start || offset - start >= bytes.count {
      bytes = try file.read(at: offset, upTo: 4096)
      start = offset
      if bytes.isEmpty { throw EBMLError() }
    }
    return bytes[offset - start]
  }

  mutating func unsigned(_ offset: Int, _ count: Int) throws -> Int {
    guard count <= 8 else { throw EBMLError() }
    var value: UInt64 = 0
    for index in 0..<count { value = value << 8 | UInt64(try byte(offset + index)) }
    guard let result = Int(exactly: value) else { throw EBMLError() }
    return result
  }

  mutating func element(_ offset: Int, end: Int) throws -> Element {
    let (id, idLength) = try number(offset, keepsMarker: true, limit: 4)
    let (size, sizeLength) = try number(offset + idLength, keepsMarker: false, limit: 8)
    let start = offset + idLength + sizeLength
    guard let id, start <= end else { throw EBMLError() }
    return Element(id: id, start: start, size: size)
  }

  mutating func number(
    _ offset: Int, keepsMarker: Bool, limit: Int
  ) throws -> (value: Int?, length: Int) {
    let first = try byte(offset)
    let length = first.leadingZeroBitCount + 1
    guard length <= limit else { throw EBMLError() }
    var value = keepsMarker ? Int(first) : Int(first) & ((1 << (8 - length)) - 1)
    for index in 1..<max(length, 1) { value = value << 8 | Int(try byte(offset + index)) }
    let isUnknown = !keepsMarker && value == (1 << (7 * length)) - 1
    return (isUnknown ? nil : value, length)
  }
}

struct EBMLNode {
  let id: Int
  let bytes: ArraySlice<UInt8>

  func children() -> [EBMLNode] {
    var nodes: [EBMLNode] = []
    var offset = bytes.startIndex
    while offset < bytes.endIndex {
      guard let (id, idLength) = EBMLNode.number(bytes, offset, keepsMarker: true),
        let (size, sizeLength) = EBMLNode.number(bytes, offset + idLength, keepsMarker: false)
      else { break }
      let start = offset + idLength + sizeLength
      guard size <= bytes.endIndex - start else { break }
      nodes.append(EBMLNode(id: id, bytes: bytes[start..<start + size]))
      offset = start + size
    }
    return nodes
  }

  var unsigned: Int {
    guard bytes.count <= 8 else { return 0 }
    return Int(truncatingIfNeeded: bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
  }

  var text: String {
    String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
  }

  private static func number(
    _ bytes: ArraySlice<UInt8>, _ offset: Int, keepsMarker: Bool
  ) -> (Int, Int)? {
    guard bytes.indices.contains(offset) else { return nil }
    let first = bytes[offset]
    let length = first.leadingZeroBitCount + 1
    guard length <= 8, length <= bytes.endIndex - offset else { return nil }
    var value = keepsMarker ? Int(first) : Int(first) & ((1 << (8 - length)) - 1)
    for index in 1..<length { value = value << 8 | Int(bytes[offset + index]) }
    return (value, length)
  }
}

private enum ElementID {
  static let segment = 0x1853_8067
  static let cluster = 0x1F43_B675
  static let info = 0x1549_A966
  static let tracks = 0x1654_AE6B
  static let chapters = 0x1043_A770
  static let timestamp = 0xE7
  static let simpleBlock = 0xA3
  static let blockGroup = 0xA0
  static let block = 0xA1
  static let topLevel: Set<Int> = [
    cluster, info, tracks, chapters, 0x114D_9B74, 0x1254_C367, 0x1C53_BB6B, 0x1941_A469,
  ]
  static let filler: Set<Int> = [0xEC, 0xBF]
  static let insideCluster: Set<Int> = [
    timestamp, simpleBlock, blockGroup, 0x5854, 0xA7, 0xAB, 0xAF,
  ]
  static let insideGroup: Set<Int> = [
    block, 0x75A1, 0x9B, 0xFA, 0xFB, 0xFD, 0xA4, 0x75A2, 0x8E, 0xA2, 0xC8,
  ]
}

enum MatroskaScanner {
  private struct Cluster {
    let start: Int
    let end: Int
  }

  private struct ClusterFrames {
    var frames: [(track: Int, frame: MatroskaFrame)] = []
    var isBroken = false
  }

  private static let threadCount = 16
  private static let headerLimit = 64 << 20

  static func scan(_ url: URL) async throws -> MatroskaFile {
    let file = try ReadableFile(url)
    var result = MatroskaFile()
    result.actualSize = file.size
    let clusters = try hop(file, into: &result)
    let known = Set(result.tracks.map(\.number))
    let parsed = try await parse(clusters, file, tracks: known)
    for cluster in parsed {
      if cluster.isBroken { result.hasBrokenStructure = true }
      for (track, frame) in cluster.frames { result.frames[track, default: []].append(frame) }
    }
    return result
  }

  private static func hop(
    _ file: ReadableFile, into result: inout MatroskaFile
  ) throws -> [Cluster] {
    var window = FileWindow(file)
    guard let header = try? window.element(0, end: file.size), header.id == 0x1A45_DFA3,
      let headerSize = header.size,
      let segment = try? window.element(header.start + headerSize, end: file.size),
      segment.id == ElementID.segment
    else {
      result.hasBrokenStructure = true
      return []
    }
    result.declaredSize = segment.size.map { segment.start + $0 } ?? 0
    let end = min(segment.size.map { segment.start + $0 } ?? file.size, file.size)
    var clusters: [Cluster] = []
    var offset = segment.start
    while offset < end {
      try Task.checkCancellation()
      let element = try? window.element(offset, end: end)
      guard let element,
        ElementID.topLevel.contains(element.id) || ElementID.filler.contains(element.id),
        element.size != nil || element.id == ElementID.cluster
      else {
        result.hasBrokenStructure = true
        guard let next = try findCluster(file, from: offset + 1, end: end) else { break }
        offset = next
        continue
      }
      let next: Int
      if let size = element.size {
        next = element.start + size
      } else {
        next = endOfUnsizedCluster(&window, element.start, end: end)
      }
      if element.id == ElementID.cluster {
        clusters.append(Cluster(start: element.start, end: min(next, end)))
        if next > end {
          result.hasBrokenStructure = true
          guard let found = try findCluster(file, from: element.start, end: end) else { break }
          clusters[clusters.count - 1] = Cluster(start: element.start, end: found)
          offset = found
          continue
        }
      } else if next <= end {
        try readHeader(element.id, element.start..<next, file, into: &result)
      } else {
        result.hasBrokenStructure = true
      }
      offset = next
    }
    return clusters
  }

  private static func endOfUnsizedCluster(
    _ window: inout FileWindow, _ start: Int, end: Int
  ) -> Int {
    var offset = start
    while offset < end {
      guard let child = try? window.element(offset, end: end), let size = child.size,
        !ElementID.topLevel.contains(child.id)
      else { return offset }
      offset = child.start + size
    }
    return end
  }

  private static func findCluster(
    _ file: ReadableFile, from start: Int, end: Int
  ) throws -> Int? {
    let step = 1 << 20
    var offset = start
    while offset < end {
      try Task.checkCancellation()
      let bytes = try file.read(at: offset, upTo: min(step + 16, end - offset))
      guard bytes.count >= 12 else { return nil }
      for index in 0..<min(step, bytes.count - 11)
      where bytes[index] == 0x1F && bytes[index + 1] == 0x43 && bytes[index + 2] == 0xB6
        && bytes[index + 3] == 0x75
      {
        var window = FileWindow(file)
        if let cluster = try? window.element(offset + index, end: end),
          let child = try? window.element(cluster.start, end: end),
          child.id == ElementID.timestamp || ElementID.filler.contains(child.id)
        {
          return offset + index
        }
      }
      offset += step
    }
    return nil
  }

  private static func readHeader(
    _ id: Int, _ range: Range<Int>, _ file: ReadableFile, into result: inout MatroskaFile
  ) throws {
    guard [ElementID.info, ElementID.tracks, ElementID.chapters].contains(id),
      range.count <= headerLimit
    else { return }
    let bytes = try file.read(at: range.lowerBound, count: range.count)
    let nodes = EBMLNode(id: id, bytes: bytes[...]).children()
    switch id {
    case ElementID.info:
      for node in nodes {
        if node.id == 0x2AD7B1, node.unsigned > 0 { result.timestampScale = node.unsigned }
        if node.id == 0x5741 { result.writingApp = node.text }
      }
    case ElementID.tracks where result.tracks.isEmpty:
      result.tracks = nodes.filter { $0.id == 0xAE }.map(track)
    case ElementID.chapters where result.chapters.entries.isEmpty:
      result.chapters = chapters(nodes.filter { $0.id == 0x45B9 })
    default:
      break
    }
  }

  private static func track(_ entry: EBMLNode) -> MatroskaTrack {
    var track = MatroskaTrack()
    var oldLanguage = "eng"
    var newLanguage: String?
    for node in entry.children() {
      switch node.id {
      case 0xD7: track.number = node.unsigned
      case 0x83: track.type = node.unsigned
      case 0x86: track.codec = node.text
      case 0x63A2: track.privateData = Array(node.bytes)
      case 0x56AA: track.codecDelay = node.unsigned
      case 0x22B59C: oldLanguage = node.text
      case 0x22B59D: newLanguage = node.text
      case 0x536E: track.title = node.text
      case 0x6D80:
        let all = node.children().filter { $0.id == 0x6240 }
        track.encodings = all.map(encoding).sorted { $0.order > $1.order }.map(\.kind)
      default: break
      }
    }
    let language = newLanguage ?? oldLanguage
    track.language = language == "und" || language.isEmpty ? nil : language
    return track
  }

  private static func encoding(_ entry: EBMLNode) -> (order: Int, kind: MatroskaTrack.Encoding) {
    var order = 0
    var type = 0
    var algorithm = 0
    var settings: [UInt8] = []
    for node in entry.children() {
      switch node.id {
      case 0x5031: order = node.unsigned
      case 0x5033: type = node.unsigned
      case 0x5034:
        for child in node.children() {
          if child.id == 0x4254 { algorithm = child.unsigned }
          if child.id == 0x4255 { settings = Array(child.bytes) }
        }
      default: break
      }
    }
    guard type == 0 else { return (order, .unsupported) }
    switch algorithm {
    case 0: return (order, .zlib)
    case 3: return (order, .strippedHeader(settings))
    default: return (order, .unsupported)
    }
  }

  private static func chapters(_ editions: [EBMLNode]) -> MatroskaChapterList {
    let parsed = editions.map { $0.children() }
    func flag(_ nodes: [EBMLNode], _ id: Int, _ fallback: Int) -> Bool {
      (nodes.first { $0.id == id }?.unsigned ?? fallback) != 0
    }
    guard let edition = parsed.first(where: { flag($0, 0x45DB, 0) }) ?? parsed.first else {
      return MatroskaChapterList()
    }
    var list = MatroskaChapterList()
    list.isOrdered = flag(edition, 0x45DD, 0)
    for atom in edition where atom.id == 0xB6 {
      let nodes = atom.children()
      if flag(nodes, 0x98, 0) || !flag(nodes, 0x4598, 1) { continue }
      if nodes.contains(where: { $0.id == 0x6E67 }) { continue }
      let names = nodes.filter { $0.id == 0x80 }.map { display in
        let parts = display.children()
        let language =
          parts.first { $0.id == 0x437D } ?? parts.first { $0.id == 0x437C }
        return (
          language: language?.text ?? "eng", text: parts.first { $0.id == 0x85 }?.text ?? ""
        )
      }
      let start = nodes.first { $0.id == 0x91 }?.unsigned ?? 0
      list.entries.append(MatroskaChapterList.Entry(start: start / 1_000_000, names: names))
    }
    list.entries.sort { $0.start < $1.start }
    return list
  }

  private static func parse(
    _ clusters: [Cluster], _ file: ReadableFile, tracks: Set<Int>
  ) async throws -> [ClusterFrames] {
    let work = ClusterWork(count: clusters.count)
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let group = DispatchGroup()
        for _ in 0..<min(threadCount, max(1, clusters.count)) {
          group.enter()
          Thread.detachNewThread {
            var window = FileWindow(file)
            var finished: [(Int, ClusterFrames)] = []
            while let index = work.next() {
              finished.append((index, frames(clusters[index], &window, tracks)))
            }
            work.finish(finished)
            group.leave()
          }
        }
        group.notify(queue: .global()) { continuation.resume() }
      }
    } onCancel: {
      work.cancel()
    }
    try Task.checkCancellation()
    return work.results()
  }

  private final class ClusterWork: Sendable {
    private struct State {
      var position = 0
      var results: [ClusterFrames]
    }

    private let count: Int
    private let state: Mutex<State>

    init(count: Int) {
      self.count = count
      state = Mutex(State(results: Array(repeating: ClusterFrames(), count: count)))
    }

    func next() -> Int? {
      state.withLock { state in
        guard state.position < count else { return nil }
        state.position += 1
        return state.position - 1
      }
    }

    func finish(_ finished: [(Int, ClusterFrames)]) {
      state.withLock { state in
        for (index, frames) in finished { state.results[index] = frames }
      }
    }

    func cancel() {
      state.withLock { $0.position = count }
    }

    func results() -> [ClusterFrames] {
      state.withLock { $0.results }
    }
  }

  private static func frames(
    _ cluster: Cluster, _ window: inout FileWindow, _ tracks: Set<Int>
  ) -> ClusterFrames {
    var result = ClusterFrames()
    var clusterTime = 0
    var offset = cluster.start
    do {
      while offset < cluster.end {
        let element = try window.element(offset, end: cluster.end)
        guard let size = element.size, size <= cluster.end - element.start,
          ElementID.insideCluster.contains(element.id) || ElementID.filler.contains(element.id)
        else { throw EBMLError() }
        let end = element.start + size
        switch element.id {
        case ElementID.timestamp:
          clusterTime = try window.unsigned(element.start, size)
        case ElementID.simpleBlock:
          try block(
            element.start, end, clusterTime, isKeyframe: nil, duration: -1, &window, tracks,
            &result)
        case ElementID.blockGroup:
          try group(element.start, end, clusterTime, &window, tracks, &result)
        default:
          break
        }
        offset = end
      }
    } catch {
      result.isBroken = true
    }
    return result
  }

  private static func group(
    _ start: Int, _ end: Int, _ clusterTime: Int, _ window: inout FileWindow, _ tracks: Set<Int>,
    _ result: inout ClusterFrames
  ) throws {
    var offset = start
    var body: Range<Int>?
    var duration = -1
    var isKeyframe = true
    while offset < end {
      let element = try window.element(offset, end: end)
      guard let size = element.size, size <= end - element.start,
        ElementID.insideGroup.contains(element.id) || ElementID.filler.contains(element.id)
      else { throw EBMLError() }
      switch element.id {
      case ElementID.block: body = element.start..<element.start + size
      case 0x9B: duration = try window.unsigned(element.start, size)
      case 0xFB: isKeyframe = false
      default: break
      }
      offset = element.start + size
    }
    guard let body else { return }
    try block(
      body.lowerBound, body.upperBound, clusterTime, isKeyframe: isKeyframe, duration: duration,
      &window, tracks, &result)
  }

  private static func block(
    _ start: Int, _ end: Int, _ clusterTime: Int, isKeyframe: Bool?, duration: Int,
    _ window: inout FileWindow, _ tracks: Set<Int>, _ result: inout ClusterFrames
  ) throws {
    let (number, length) = try window.number(start, keepsMarker: false, limit: 8)
    guard let number, tracks.contains(number), start + length + 3 <= end else { throw EBMLError() }
    var offset = start + length
    let relative = Int16(truncatingIfNeeded: try window.unsigned(offset, 2))
    let flags = try window.byte(offset + 2)
    offset += 3
    let time = clusterTime + Int(relative)
    let isKey = isKeyframe ?? (flags & 0x80 != 0)
    let sizes = try laceSizes(&offset, end, lacing: Int(flags >> 1) & 3, &window)
    for size in sizes {
      result.frames.append(
        (
          number,
          MatroskaFrame(
            offset: offset, size: size, time: time, duration: duration, isKeyframe: isKey)
        ))
      offset += size
    }
  }

  private static func laceSizes(
    _ offset: inout Int, _ end: Int, lacing: Int, _ window: inout FileWindow
  ) throws -> [Int] {
    guard lacing != 0 else { return [end - offset] }
    let count = Int(try window.byte(offset)) + 1
    offset += 1
    var sizes: [Int] = []
    switch lacing {
    case 1:
      for _ in 0..<count - 1 {
        var size = 0
        var part: UInt8
        repeat {
          part = try window.byte(offset)
          offset += 1
          size += Int(part)
        } while part == 255 && offset < end
        sizes.append(size)
      }
    case 2:
      guard (end - offset).isMultiple(of: count) else { throw EBMLError() }
      return Array(repeating: (end - offset) / count, count: count)
    default:
      for index in 0..<count - 1 {
        let (value, length) = try window.number(offset, keepsMarker: false, limit: 8)
        guard let value else { throw EBMLError() }
        offset += length
        let previous = sizes.last ?? 0
        sizes.append(index == 0 ? value : previous + value - ((1 << (7 * length - 1)) - 1))
      }
    }
    var used = 0
    for size in sizes {
      guard size >= 0, size <= end - offset - used else { throw EBMLError() }
      used += size
    }
    guard used <= end - offset else { throw EBMLError() }
    sizes.append(end - offset - used)
    return sizes
  }
}
