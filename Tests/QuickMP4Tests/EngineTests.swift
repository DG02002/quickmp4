import Foundation
import Testing

@testable import QuickMP4Core

struct EngineTests {
  static var reference: ConversionOptions {
    var options = ConversionOptions()
    options.usesOnlyFFmpeg = true
    return options
  }

  @Test(arguments: [
    ("2.1", 3, ["-c:a", "pcm_f64le"]), ("3.1", 4, ["-c:a", "pcm_f64le"]),
    ("quad", 4, ["-c:a", "pcm_f64le"]), ("5.1", 6, ["-c:a", "dca", "-strict", "-2"]),
    ("5.1", 6, ["-c:a", "truehd", "-strict", "-2"]), ("7.0", 7, ["-c:a", "pcm_f64le"]),
    ("7.1", 8, ["-c:a", "pcm_f64le"]), ("stereo", 2, ["-c:a", "vorbis", "-strict", "-2"]),
    ("stereo", 2, ["-c:a", "libopus"]), ("stereo", 2, ["-c:a", "libmp3lame"]),
    ("stereo", 2, ["-c:a", "mp2"]), ("5.1", 6, ["-c:a", "pcm_s24le"]),
    ("5.1", 6, ["-c:a", "eac3"]),
  ])
  func keepsEveryChannel(_ layout: String, _ count: Int, _ codec: [String]) async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    try await Fixture.make(
      source, Fixture.video + Fixture.tones(layout, count) + Fixture.h264 + codec)
    let result = try await convert(source, options: Self.reference)
    let decoded = try await decode(result.url)
    #expect(decoded.videoFrames == 48)
    #expect(decoded.channels == count)
    let heard = (0..<count).map(decoded.frequency)
    for channel in 0..<count {
      let wanted = 300 + 100 * channel
      let isBass = heard[channel] == 0 && layout.hasSuffix(".1")
      #expect(isBass || heard.contains { abs($0 - wanted) <= 6 }, "\(heard)")
    }
  }

  @Test func downmixesTwelveChannels() async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    try await Fixture.make(
      source,
      Fixture.video + Fixture.tones("7.1.4", 12) + Fixture.h264 + ["-c:a", "pcm_s16le"])
    #expect(try await decode(convert(source).url).channels == 8)
  }

  @Test func convertsBigEndianSound() async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mov")
    try await Fixture.make(
      source, Fixture.video + Fixture.tones("stereo", 2) + Fixture.h264 + ["-c:a", "pcm_s16be"])
    let decoded = try await decode(convert(source).url)
    #expect(abs(decoded.frequency(0) - 300) <= 6)
  }

  @Test(arguments: [
    ["-c:v", "mpeg4", "-bf", "2"], ["-c:v", "libvpx-vp9", "-cpu-used", "8"], ["-c:v", "ffv1"],
    ["-c:v", "prores_ks"], ["-c:v", "png"],
  ])
  func refusesVideoThatCannotPlay(_ codec: [String]) async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    try await Fixture.make(source, Fixture.video + codec)
    await #expect(throws: QuickMP4Error.self) { try await convert(source) }
    #expect(try folder.names() == ["a.mkv"])
  }

  @Test(arguments: [
    ("a.avi", ["-c:v", "mpeg4", "-c:a", "ac3"]), ("a.ts", ["-c:v", "libx264", "-c:a", "ac3"]),
    ("a.mpg", ["-c:v", "mpeg2video", "-c:a", "mp2"]),
    ("a.webm", ["-c:v", "libsvtav1", "-svtav1-params", "preset=12", "-c:a", "libopus"]),
    ("a.flv", ["-c:v", "libx264", "-c:a", "aac"]),
  ])
  func convertsOtherContainers(_ name: String, _ codecs: [String]) async throws {
    let folder = try TestFolder()
    let source = folder.file(name)
    try await Fixture.make(source, Fixture.video + Fixture.tone + codecs)
    guard Fixture.canPlay(codecs) else {
      await #expect(throws: QuickMP4Error.self) { try await convert(source) }
      return
    }
    let decoded = try await decode(convert(source).url)
    #expect((48...49).contains(decoded.videoFrames))
    #expect(abs(decoded.frequency(0) - 440) <= 6)
  }

  @Test func keepsSilentVideo() async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    try await Fixture.make(source, Fixture.video + Fixture.h264)
    let result = try await convert(source)
    #expect(result.plan.audio.isEmpty)
    #expect(try await decode(result.url).videoFrames == 48)
  }

  @Test func leavesNoWorkspaceAndNeverReplacesAFile() async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    try await Fixture.make(source, Fixture.video + Fixture.h264)
    let abandoned = folder.file(".quickmp4-99999999-x")
    try FileManager.default.createDirectory(at: abandoned, withIntermediateDirectories: true)
    try Data("mine".utf8).write(to: folder.file("a.out.mp4"))
    await #expect(throws: QuickMP4Error.self) { try await convert(source) }
    #expect(try folder.names() == ["a.mkv", "a.out.mp4"])
    #expect(try Data(contentsOf: folder.file("a.out.mp4")) == Data("mine".utf8))
  }

  @Test func parsesProgress() {
    var parser = FFmpegProgressParser(duration: 10)
    #expect(parser.consume("out_time_us=2500000\nspe") == nil)
    #expect(
      parser.consume("ed=12.5x\nprogress=continue\n") == FFmpegProgress(fraction: 0.25, speed: 12.5)
    )
    #expect(parser.consume("out_time_us=N/A\nprogress=continue\n")?.fraction == 0.25)
    #expect(parser.consume("progress=end\n")?.fraction == 1)
  }

  @Test func writesChapterFiles() {
    let text = ChapterFile.text(
      [Chapter(start: 0, title: "a=b;c#d\\e"), Chapter(start: 5, title: "x")], duration: 9)
    #expect(text.contains("title=a\\=b\\;c\\#d\\\\e\n"))
    #expect(text.contains("START=0\nEND=5\n") && text.contains("START=5\nEND=9\n"))
  }

  @Test(arguments: [("block_lr", true), ("mono", false)])
  func saysWhen3DIsLost(_ mode: String, _ isLost: Bool) async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    try await Fixture.make(
      source, Fixture.video + Fixture.h264 + ["-metadata:s:v:0", "stereo_mode=\(mode)"])
    let result = try await convert(source)
    #expect(result.report.notes.contains { $0.contains("3D") } == isLost)
  }
}
