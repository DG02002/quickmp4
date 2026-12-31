import Foundation

@testable import QuickMP4Core

struct MatroskaBuilder {
  enum Lacing: Int {
    case none = 0
    case xiph = 1
    case fixed = 2
    case ebml = 3
  }

  var hasUnknownSizes = false
  var usesBlockGroups = false
  var lacing = Lacing.none
  var strippedBytes = 0
  var gap = 0
  var videoSettings: [UInt8]?
  var skippedFrames = 0
  var damagedFrames = 0..<0

  static func element(_ id: Int, _ body: [UInt8], isUnknown: Bool = false) -> [UInt8] {
    var bytes: [UInt8] = []
    for shift in stride(from: 24, through: 0, by: -8) where id >> shift > 0 {
      bytes.append(UInt8(id >> shift & 255))
    }
    if isUnknown { return bytes + [0x01] + [UInt8](repeating: 0xFF, count: 7) + body }
    bytes.append(0x01)
    for shift in stride(from: 48, through: 0, by: -8) {
      bytes.append(UInt8(body.count >> shift & 255))
    }
    return bytes + body
  }

  static func number(_ id: Int, _ value: Int) -> [UInt8] {
    element(id, (0..<8).reversed().map { UInt8(value >> (8 * $0) & 255) })
  }

  func write(_ source: URL, to output: URL) async throws {
    let original = try await MatroskaScanner.scan(source)
    let file = try ReadableFile(source)
    var tracks: [UInt8] = []
    for track in original.tracks where track.isVideo || track.isAudio {
      var entry =
        Self.number(0xD7, track.number) + Self.number(0x73C5, track.number + 100)
        + Self.number(0x83, track.type) + Self.element(0x86, Array(track.codec.utf8))
      let settings = track.isVideo ? videoSettings ?? track.privateData : track.privateData
      if !settings.isEmpty { entry += Self.element(0x63A2, settings) }
      if track.isVideo {
        entry += Self.element(0xE0, Self.number(0xB0, 320) + Self.number(0xBA, 180))
      } else {
        let rate = (0..<8).reversed().map { UInt8(48_000.0.bitPattern >> (8 * UInt64($0)) & 255) }
        entry += Self.number(0x23E383, 32_000_000)
        entry += Self.element(0xE1, Self.element(0xB5, rate) + Self.number(0x9F, 2))
      }
      if track.isAudio, strippedBytes > 0, let first = original.frames[track.number]?.first {
        let header = try file.read(at: first.offset, count: strippedBytes)
        let compression = Self.number(0x4254, 3) + Self.element(0x4255, header)
        entry += Self.element(
          0x6D80,
          Self.element(0x6240, Self.number(0x5033, 0) + Self.element(0x5034, compression)))
      }
      tracks += Self.element(0xAE, entry)
    }
    var clusters: [Int: [UInt8]] = [:]
    for track in original.tracks where track.isVideo || track.isAudio {
      let group = track.isAudio && lacing != .none ? 4 : 1
      let frames = Array(
        (original.frames[track.number] ?? []).dropFirst(track.isVideo ? skippedFrames : 0))
      var second = 0
      for start in stride(from: 0, to: frames.count, by: group) {
        let part = frames[start..<min(start + group, frames.count)]
        guard let first = part.first else { continue }
        let time = first.time + (first.time >= 1000 ? gap : 0)
        second = max(second, time / 1000)
        let payloads = try part.map { frame in
          let bytes = try file.read(at: frame.offset, count: frame.size)
          if track.isAudio { return Array(bytes.dropFirst(strippedBytes)) }
          guard damagedFrames.contains(start) else { return bytes }
          return bytes.prefix(5) + [UInt8](repeating: 0xFF, count: bytes.count - 5)
        }
        let block = block(
          payloads, track: track.number, time: time - second * 1000, isKeyframe: first.isKeyframe)
        clusters[second, default: []] += block
      }
    }
    let info = Self.number(0x2AD7B1, 1_000_000) + Self.element(0x5741, Array("tests".utf8))
    var segment = Self.element(0x1549A966, info) + Self.element(0x1654AE6B, tracks)
    for (second, blocks) in clusters.sorted(by: { $0.key < $1.key }) {
      segment += Self.element(
        0x1F43B675, Self.number(0xE7, second * 1000) + blocks, isUnknown: hasUnknownSizes)
    }
    let header = Self.element(
      0x1A45DFA3, Self.element(0x4282, Array("matroska".utf8)) + Self.number(0x4287, 4))
    let bytes = header + Self.element(0x18538067, segment, isUnknown: hasUnknownSizes)
    try Data(bytes).write(to: output)
  }

  private func block(
    _ payloads: [[UInt8]], track: Int, time: Int, isKeyframe: Bool
  ) -> [UInt8] {
    let isLaced = payloads.count > 1
    let lace = isLaced ? lacing : .none
    var body: [UInt8] = [0x80 | UInt8(track), UInt8(time >> 8 & 255), UInt8(time & 255)]
    body.append(UInt8(lace.rawValue << 1) | (isKeyframe && !usesBlockGroups ? 0x80 : 0))
    if lace != .none { body.append(UInt8(payloads.count - 1)) }
    let sizes = payloads.map(\.count)
    switch lace {
    case .none, .fixed: break
    case .xiph:
      for size in sizes.dropLast() {
        body += [UInt8](repeating: 255, count: size / 255) + [UInt8(size % 255)]
      }
    case .ebml:
      body += [0x40 | UInt8(sizes[0] >> 8), UInt8(sizes[0] & 255)]
      for (previous, size) in zip(sizes, sizes.dropFirst().dropLast()) {
        let value = size - previous + 8191
        body += [0x40 | UInt8(value >> 8), UInt8(value & 255)]
      }
    }
    body += payloads.flatMap { $0 }
    guard usesBlockGroups else { return Self.element(0xA3, body) }
    let reference = isKeyframe ? [] : Self.element(0xFB, [0xFF])
    return Self.element(0xA0, Self.element(0xA1, body) + reference)
  }
}
