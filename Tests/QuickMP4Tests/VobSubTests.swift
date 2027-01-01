import Foundation
import Testing

@testable import QuickMP4Core

struct VobSubTests {
  static let lines = ["Where are you going?", "I'll be back tomorrow."]

  static func makeSource(_ folder: TestFolder, _ name: String) async throws -> URL {
    var builder = PGSBuilder()
    for (index, line) in lines.enumerated() {
      builder.show([PGSBuilder.Item(image: PGSBuilder.text(line))], at: index * 900 + 100)
      builder.show([], at: index * 900 + 700)
    }
    let sup = folder.file("a.sup")
    try Data(builder.sup()).write(to: sup)
    let source = folder.file(name)
    let video =
      name.hasSuffix("vob") ? ["-c:v", "mpeg2video", "-f", "vob"] : Fixture.h264
    try await Fixture.make(
      source,
      ["-copyts"] + Fixture.video + [
        "-i", sup.path(percentEncoded: false), "-map", "0:v", "-map", "1:s", "-c:s", "dvd_subtitle",
        "-metadata:s:s:0", "language=eng",
      ] + video)
    return source
  }

  static func text(_ url: URL) async throws -> [String] {
    let result = try await ToolProcess.run(
      try Tools.locate().ffmpeg,
      ["-v", "error", "-i", url.path(percentEncoded: false), "-f", "srt", "-"])
    return String(decoding: result.output, as: UTF8.self).split(separator: "\n").map(String.init)
  }

  static func packets(_ source: URL) async throws -> (
    packets: [(time: Int, bytes: [UInt8])], settings: [UInt8]
  ) {
    let matroska = try await MatroskaScanner.scan(source)
    let track = try #require(matroska.tracks.first { $0.codec == "S_VOBSUB" })
    let file = try ReadableFile(source)
    let packets = try (matroska.frames[track.number] ?? []).map { frame in
      (
        time: matroska.milliseconds(frame.time),
        bytes: try SubtitleReader.payload(frame, track, file)
      )
    }
    return (packets, try SubtitleReader.settings(track))
  }

  @Test(.enabled(if: Fixture.isRealMac), arguments: [false, true])
  func turnsPicturesIntoText(_ usesOnlyFFmpeg: Bool) async throws {
    let folder = try TestFolder()
    let source = try await Self.makeSource(folder, "a.mkv")
    var options = ConversionOptions()
    options.usesOnlyFFmpeg = usesOnlyFFmpeg
    let result = try await convert(source, options: options)
    #expect((result.report.engine == .instant) == !usesOnlyFFmpeg)
    let track = try #require(result.labels("sbtl").first)
    let labels = try MP4Box.parse(track.require("udta").data)
    #expect(labels.first { $0.type == "name" }?.data == Array("English VobSub".utf8))
    let found = try await Self.text(result.url)
    #expect(found.filter { !$0.contains("-->") } == ["1", Self.lines[0], "2", Self.lines[1]])
    #expect(found[1].hasPrefix(SubtitleTimeline.timestamp(100)))
    #expect(found[4].hasPrefix(SubtitleTimeline.timestamp(1000)))
  }

  @Test(.enabled(if: Fixture.isRealMac)) func readsDVDFilesThatHaveNoColors() async throws {
    let folder = try TestFolder()
    let result = try await convert(try await Self.makeSource(folder, "a.vob"))
    let found = try await Self.text(result.url)
    #expect(Self.lines.allSatisfy(found.contains))
  }

  @Test func keepsTimesAndGuessesColors() async throws {
    let folder = try TestFolder()
    var (packets, settings) = try await Self.packets(Self.makeSource(folder, "a.mkv"))
    let endless = VobSubDecoder.pictures(packets, settings: settings, videoHeight: 1080)
    #expect(endless.map(\.end) == [1000, 6000])
    let timed = VobSubDecoder.pictures(
      packets, durations: [400, 4_294_967_295], settings: settings, videoHeight: 1080)
    #expect(timed.map(\.end) == [500, 6000])
    for index in packets.indices {
      let control = try packets[index].bytes.u16(2)
      let stop = try packets[index].bytes.u16(control + 2)
      try packets[index].bytes.put(53, at: stop, bytes: 2)
    }
    for known in [settings, [], Array("size: 1920x1080\npalette: junk".utf8)] {
      let pictures = VobSubDecoder.pictures(packets, settings: known, videoHeight: 1080)
      #expect(pictures.count == 2)
      for (index, picture) in pictures.enumerated() {
        #expect(abs(picture.start - (index * 900 + 100)) <= 2)
        #expect(abs(picture.end - (index * 900 + 703)) <= 2)
        #expect(!picture.isForced)
        let image = try #require(picture.images().first?.normal)
        #expect(image.pixels.max() == 255)
      }
    }
  }

  @Test func survivesDamagedPictures() async throws {
    let folder = try TestFolder()
    let (packets, settings) = try await Self.packets(Self.makeSource(folder, "a.mkv"))
    var generator = SystemRandomNumberGenerator()
    let whole = try #require(packets.first?.bytes)
    for round in 0..<400 {
      var bytes = whole
      for _ in 0..<(1 + round % 12) {
        let isControl = Bool.random(using: &generator)
        let start = isControl ? max(0, bytes.count - 40) : 0
        bytes[Int.random(in: start..<bytes.count, using: &generator)] = .random(in: 0...255)
      }
      if round % 3 == 0 { bytes.removeLast(Int.random(in: 1..<bytes.count)) }
      let pictures = VobSubDecoder.pictures(
        [(time: 0, bytes: bytes)], settings: settings, videoHeight: 480)
      #expect(pictures.count <= 1)
    }
    #expect(VobSubDecoder.pictures([(0, [])], settings: [], videoHeight: 480).isEmpty)
  }
}
