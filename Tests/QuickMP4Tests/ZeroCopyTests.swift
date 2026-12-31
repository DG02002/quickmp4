import AVFoundation
import Foundation
import Testing

@testable import QuickMP4Core

struct ZeroCopyTests {
  static let sound = Fixture.tones("stereo", 2)
  static let dolby = ["-c:a", "ac3", "-b:a", "192k"]

  struct Packet: Equatable {
    var time: Double
    var size: Int
    var checksum: String
  }

  static func packets(_ url: URL, _ stream: String) async throws -> [Packet] {
    let result = try await ToolProcess.run(
      try Tools.locate().ffprobe,
      [
        "-v", "error", "-select_streams", stream, "-show_data_hash", "crc32", "-show_entries",
        "packet=pts_time,size,data_hash", "-of", "csv=p=0", url.path(percentEncoded: false),
      ])
    let text = String(decoding: result.output, as: UTF8.self)
    let packets = text.split(separator: "\n").compactMap { line -> Packet? in
      let parts = line.split(separator: ",")
      guard parts.count >= 3, let time = Double(parts[0]), let size = Int(parts[1]) else {
        return nil
      }
      return Packet(time: time, size: size, checksum: String(parts[2]))
    }
    let first = packets.first?.time ?? 0
    return packets.map { Packet(time: $0.time - first, size: $0.size, checksum: $0.checksum) }
  }

  static func expectSame(_ source: URL, _ output: URL) async throws {
    for stream in ["v:0", "a:0"] {
      let expected = try await packets(source, stream)
      let found = try await packets(output, stream)
      #expect(!expected.isEmpty)
      #expect(expected.map(\.checksum) == found.map(\.checksum))
      let error = zip(expected, found).map { abs($0.time - $1.time) }.max() ?? 0
      #expect(error < 0.0021, "\(stream) is off by \(error)")
    }
  }

  @Test(arguments: [
    (["-c:v", "libx264", "-bf", "3"], ["-c:a", "aac"]),
    (["-c:v", "libx265", "-x265-params", "log-level=none"], ["-c:a", "eac3"]),
    (["-c:v", "libsvtav1", "-preset", "12"], ["-c:a", "libopus"]),
    (["-c:v", "mpeg2video", "-bf", "2"], ["-c:a", "libmp3lame"]),
    (["-c:v", "libx264", "-bf", "0"], ["-c:a", "flac"]),
    (["-c:v", "libx264"], ["-c:a", "alac"]),
  ])
  func matchesTheSource(_ video: [String], _ audio: [String]) async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    try await Fixture.make(source, Fixture.video + Self.sound + video + audio)
    guard Fixture.canPlay(video) else {
      await #expect(throws: QuickMP4Error.self) { try await convert(source) }
      return
    }
    let before = try Data(contentsOf: source)
    let result = try await convert(source)
    #expect(result.report.engine == .instant)
    #expect(result.report.bytesWritten < 65_536)
    try await Self.expectSame(source, result.url)
    let decoded = try await decode(result.url)
    #expect(decoded.videoFrames == 48, "\(decoded.frameTimes)")
    #expect(abs(decoded.frequency(0) - 300) <= 6)
    #expect(abs(decoded.frequency(1) - 400) <= 6)
    #expect(try Data(contentsOf: source) == before)
    #expect(try folder.names() == ["a.mkv", "a.out.mp4"])
  }

  @Test(arguments: [
    MatroskaBuilder(), MatroskaBuilder(hasUnknownSizes: true),
    MatroskaBuilder(usesBlockGroups: true), MatroskaBuilder(lacing: .xiph),
    MatroskaBuilder(lacing: .fixed), MatroskaBuilder(lacing: .ebml),
    MatroskaBuilder(hasUnknownSizes: true, usesBlockGroups: true, lacing: .ebml),
  ])
  func readsEveryKindOfBlock(_ builder: MatroskaBuilder) async throws {
    let folder = try TestFolder()
    let original = folder.file("a.mkv")
    let source = folder.file("b.mkv")
    try await Fixture.make(original, Fixture.video + Self.sound + Fixture.h264 + Self.dolby)
    try await builder.write(original, to: source)
    let result = try await convert(source)
    #expect(result.report.engine == .instant)
    try await Self.expectSame(original, result.url)
    let decoded = try await decode(result.url)
    #expect(decoded.videoFrames == 48, "\(decoded.frameTimes)")
    #expect(abs(decoded.frequency(1) - 400) <= 6)
  }

  @Test(arguments: ["libx264", "libx265"], [true, false])
  func findsSettingsInsideTheFrames(_ encoder: String, isEmpty: Bool) async throws {
    let folder = try TestFolder()
    let original = folder.file("a.mkv")
    let other = folder.file("o.mkv")
    let source = folder.file("b.mkv")
    let settings =
      encoder == "libx264"
      ? ["-x264-params", "repeat-headers=1"]
      : ["-x265-params", "repeat-headers=1:log-level=none"]
    let codec = ["-c:v", encoder, "-preset", "ultrafast"] + settings
    try await Fixture.make(original, Fixture.video + Self.sound + codec + Self.dolby)
    try await Fixture.make(other, Fixture.video + ["-vf", "scale=640:360"] + codec)
    let header = try #require(
      try await MatroskaScanner.scan(other).tracks.first { $0.isVideo }?.privateData)
    let empty = encoder == "libx264" ? header.prefix(5) + [0xE0, 0] : header.prefix(22) + [0]
    try await MatroskaBuilder(videoSettings: isEmpty ? Array(empty) : header)
      .write(original, to: source)
    for usesOnlyFFmpeg in [true, false] {
      let result = try await convert(
        source, options: ConversionOptions(overwrite: true, usesOnlyFFmpeg: usesOnlyFFmpeg))
      #expect((result.report.engine == .instant) != usesOnlyFFmpeg)
      try await Self.expectSame(original, result.url)
      #expect(try await decode(result.url).videoFrames == 48)
      let asset = AVURLAsset(url: result.url)
      let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
      let format = try #require(try await track.load(.formatDescriptions).first)
      #expect(CMVideoFormatDescriptionGetDimensions(format).width == 320)
    }
  }

  @Test func convertsStrippedHeadersWithFFmpeg() async throws {
    let folder = try TestFolder()
    let original = folder.file("a.mkv")
    let source = folder.file("b.mkv")
    try await Fixture.make(original, Fixture.video + Self.sound + Fixture.h264 + Self.dolby)
    try await MatroskaBuilder(strippedBytes: 2).write(original, to: source)
    let result = try await convert(source)
    #expect(
      result.report.engine
        == .ffmpeg(reason: "the video or audio is compressed inside the MKV"))
    try await Self.expectSame(original, result.url)
    #expect(abs(try await decode(result.url).frequency(1) - 400) <= 6)
  }

  @Test func keepsTimesAfterSeventyOneMinutes() async throws {
    let folder = try TestFolder()
    let original = folder.file("a.mkv")
    let source = folder.file("b.mkv")
    try await Fixture.make(
      original,
      Fixture.video + Self.sound + ["-c:v", "libx264", "-bf", "0", "-g", "24"] + Self.dolby)
    try await MatroskaBuilder(gap: 5_400_000).write(original, to: source)
    let result = try await convert(source)
    #expect(result.report.engine == .instant)
    let packets = try await Self.packets(result.url, "v:0")
    #expect(packets.count == 48)
    #expect(abs((packets.last?.time ?? 0) - 5401.958) < 0.002)
    let sound = try await Self.packets(result.url, "a:0")
    #expect(abs((sound.last?.time ?? 0) - 5402) < 0.1)
  }

  @Test(arguments: [("libx265", "hevc"), ("libx264", "h264")])
  func playsJoinedVideos(_ encoder: String, _ codec: String) async throws {
    let folder = try TestFolder()
    let parts = [folder.file("1.\(codec)"), folder.file("2.\(codec)")]
    let parameters = encoder == "libx265" ? "-x265-params" : "-x264-params"
    let quiet = encoder == "libx265" ? "log-level=none:" : ""
    try await Fixture.make(
      parts[0], Fixture.video + ["-c:v", encoder, parameters, "\(quiet)repeat-headers=1:ref=2"])
    try await Fixture.make(
      parts[1],
      ["-f", "lavfi", "-i", "testsrc=s=640x360:r=24:d=2", "-c:v", encoder, parameters]
        + ["\(quiet)repeat-headers=1:ref=4"])
    let joined = folder.file("j.\(codec)")
    try (Data(contentsOf: parts[0]) + Data(contentsOf: parts[1])).write(to: joined)
    let source = folder.file("a.mkv")
    try await Fixture.make(
      source,
      ["-fflags", "+genpts", "-r", "24", "-i", joined.path(percentEncoded: false)]
        + ["-c", "copy", "-bsf:v", "setts=pts=N/24/TB:dts=N/24/TB"])
    let result = try await convert(source)
    let entries = try result.labels("vide")[0].require("mdia", "minf", "stbl", "stsd").data.u32(4)
    #expect(entries == 2)
    let decoded = try await decode(result.url)
    #expect(decoded.videoFrames == 96, "\(decoded.frameTimes)")
  }

  @Test(arguments: [
    ("hev1", ["-c:v", "libx265", "-x265-params", "log-level=none", "-tag:v", "hev1"], "hvc1"),
    ("avc3", ["-c:v", "libx264", "-tag:v", "avc3"], "avc1"),
    ("fast", ["-c:v", "libx264", "-movflags", "+faststart"], "avc1"),
  ])
  func rewritesOnlyTheIndexOfAnMP4(
    _ name: String, _ arguments: [String], _ type: String
  ) async throws {
    let folder = try TestFolder()
    let source = folder.file("\(name).mp4")
    try await Fixture.make(source, Fixture.video + Self.sound + arguments + ["-c:a", "aac"])
    let result = try await convert(source)
    #expect(result.report.engine == .instant)
    try await Self.expectSame(source, result.url)
    let entries = try result.labels("vide")[0].require("mdia", "minf", "stbl", "stsd").data
    #expect(try entries.fourCC(12) == FourCC(type))
    let decoded = try await decode(result.url)
    #expect(decoded.videoFrames == 48, "\(decoded.frameTimes)")
  }

  @Test func convertsFragmentsWithFFmpeg() async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mp4")
    try await Fixture.make(
      source,
      Fixture.video + Self.sound + Fixture.h264
        + ["-c:a", "aac", "-movflags", "+frag_keyframe+delay_moov"])
    let result = try await convert(source)
    #expect(result.report.engine == .ffmpeg(reason: "the file is stored in fragments"))
    let decoded = try await decode(result.url)
    #expect(decoded.videoFrames == 48, "\(decoded.frameTimes)")
  }

  @Test func survivesRandomDamage() async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    try await Fixture.make(source, Fixture.video + Self.sound + Fixture.h264 + Self.dolby)
    let original = try [UInt8](Data(contentsOf: source))
    let whole = try await MatroskaScanner.scan(source)
    var random = SplitMix(state: 7)
    for round in 0..<300 {
      var bytes = original
      switch round % 3 {
      case 0:
        for _ in 0..<20 {
          bytes[Int.random(in: 0..<bytes.count, using: &random)] = random.byte()
        }
      case 1:
        bytes.removeLast(Int.random(in: 1..<bytes.count, using: &random))
      default:
        let start = Int.random(in: 0..<bytes.count, using: &random)
        bytes.removeSubrange(
          start..<min(bytes.count, start + Int.random(in: 1..<9000, using: &random)))
      }
      let file = folder.file("damaged.mkv")
      try Data(bytes).write(to: file)
      guard let scan = try? await MatroskaScanner.scan(file) else { continue }
      for (track, frames) in scan.frames {
        #expect(frames.allSatisfy { $0.offset >= 0 && $0.offset + $0.size <= bytes.count })
        #expect(frames.count <= (whole.frames[track]?.count ?? 0) + 200)
      }
    }
  }
}

struct SplitMix: RandomNumberGenerator {
  var state: UInt64

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var value = state
    value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
    value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
    return value ^ (value >> 31)
  }

  mutating func byte() -> UInt8 { UInt8.random(in: 0...255, using: &self) }
}
