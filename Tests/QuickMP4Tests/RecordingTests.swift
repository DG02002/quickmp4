import AVFoundation
import Foundation
import Testing

@testable import QuickMP4Core

struct RecordingTests {
  static func soundBox(_ result: Converted, _ type: FourCC) throws -> [UInt8] {
    var track = try #require(result.labels("soun").first)
    var found: [UInt8]?
    try MP4Finalizer.updateSampleEntries(&track) { entry in
      found = try MP4Box.parse(Array(entry.data[28...])).first { $0.type == type }?.data
    }
    return try #require(found)
  }

  @Test(arguments: ["mpeg1video", "mpeg2video"])
  func keepsFramesWithoutTheirOwnTime(_ codec: String) async throws {
    let folder = try TestFolder()
    let source = folder.file("a.vob")
    try await Fixture.make(
      source,
      Fixture.video + Fixture.tone
        + ["-c:v", codec, "-bf", "2", "-b:v", "300k", "-c:a", "mp2", "-f", "vob"])
    let decoded = try await decode(convert(source).url)
    #expect((48...49).contains(decoded.videoFrames))
    let times = decoded.frameTimes.suffix(48)
    let gaps = zip(times, times.dropFirst()).map { $1 - $0 }
    #expect(gaps.allSatisfy { abs($0 - 1.0 / 24) < 0.002 })
  }

  @Test func leavesOutTimecodeTracks() async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mov")
    try await Fixture.make(
      source,
      Fixture.video + Fixture.tone + Fixture.h264
        + ["-c:a", "pcm_s16le", "-timecode", "01:00:00:00"])
    let result = try await convert(source)
    #expect(result.labels("tmcd").isEmpty)
    #expect(try await decode(result.url).videoFrames == 48)
  }

  @Test func showsTheLastFrameWhenTheTrackLengthIsTooShort() async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mp4")
    try await Fixture.make(
      source,
      Fixture.video + Fixture.tone + Fixture.h264
        + ["-c:a", "aac", "-use_editlist", "0", "-avoid_negative_ts", "make_zero"])
    let before = try await decode(source)
    #expect(before.videoFrames < 48)
    let result = try await convert(source)
    #expect(result.report.engine == .instant)
    #expect(try await decode(result.url).videoFrames == 48)
  }

  @Test(arguments: ["ac3", "eac3"])
  func replacesDamagedSoundFrames(_ codec: String) async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mp4")
    try await Fixture.make(
      source, Fixture.video + Fixture.tone + Fixture.h264 + ["-c:a", codec])
    let file = try ReadableFile(source)
    let moov = try #require(try MP4Finalizer.readIndex(file))
    let table = try SampleTable(try #require(moov.children.first { $0.handler == "soun" }))
    var bytes = try file.read(at: 0, count: file.size)
    for frame in [0, 20, 21] { bytes[table.offsets[frame] + table.sizes[frame] / 2] ^= 0xFF }
    try Data(bytes).write(to: source)
    var options = ConversionOptions()
    options.usesOnlyFFmpeg = true
    let result = try await convert(source, options: options)
    let written = try SampleTable(try #require(result.labels("soun").first))
    #expect(written.offsets[0] == written.offsets[1])
    #expect(Set(written.offsets[19...21]).count == 1)
    #expect(written.offsets[22] != written.offsets[21])
    let decoded = try await decode(result.url)
    #expect(decoded.samples.count / decoded.channels >= 95_000)
    #expect(abs(decoded.frequency(0) - 440) <= 12)
  }

  @Test func replacesSoundFramesThatWereCutShort() async throws {
    let folder = try TestFolder()
    let whole = folder.file("whole.ac3")
    try await Fixture.make(whole, Fixture.tone + ["-c:a", "ac3", "-b:a", "192k"])
    var sound = try Data(contentsOf: whole)
    let frame = 768
    #expect(sound.count % frame == 0)
    sound.removeSubrange(30 * frame + 300..<31 * frame)
    let cut = folder.file("cut.mp4")
    try await Fixture.make(cut, Fixture.video + Fixture.tone + Fixture.h264 + ["-c:a", "ac3"])
    let file = try ReadableFile(cut)
    var moov = try #require(try MP4Finalizer.readIndex(file))
    let position = try #require(moov.children.firstIndex { $0.handler == "soun" })
    var sizes = [Int](repeating: frame, count: 62)
    sizes[30] = 300
    let offsets = sizes.indices.map { file.size + 8 + sizes[..<$0].reduce(0, +) }
    try moov.children[position].update("mdia", "minf", "stbl") { box in
      box.removeAll(["stts", "stsz", "stsc", "stco", "co64"])
      box.children += [
        MP4Table.runs("stts", sizes.map { _ in 1536 }), MP4Table.sizes(sizes),
        MP4Table.oneSamplePerChunk([(0, 1)]), MP4Table.offsets(offsets),
      ]
    }
    let old = try #require(try TopLevelBox.list(file).first { $0.type == "moov" })
    var bytes = try file.read(at: 0, count: file.size)
    bytes.replaceSubrange(old.offset + 4..<old.offset + 8, with: Array("free".utf8))
    bytes += MP4Box("mdat", Array(sound)).serialized() + moov.serialized()
    try Data(bytes).write(to: cut)
    let result = try await convert(cut)
    #expect(result.report.engine == .instant)
    let written = try SampleTable(try #require(result.labels("soun").first))
    #expect(written.offsets[30] == written.offsets[29] && written.sizes[30] == frame)
    #expect(try await decode(result.url).samples.count >= 94_000)
  }

  @Test(arguments: ["ts", "mkv"])
  func describesTheWidestSound(_ container: String) async throws {
    let folder = try TestFolder()
    let parts = [folder.file("stereo.ac3"), folder.file("surround.ac3")]
    for (part, layout) in zip(parts, [("stereo", 2), ("5.1", 6)]) {
      try await Fixture.make(part, Fixture.tones(layout.0, layout.1) + ["-c:a", "ac3"])
    }
    let sound = folder.file("both.ac3")
    try (Data(contentsOf: parts[0]) + Data(contentsOf: parts[1])).write(to: sound)
    let source = folder.file("a.\(container)")
    try await Fixture.make(
      source,
      [
        "-i", sound.path(percentEncoded: false), "-f", "lavfi", "-i",
        "testsrc2=s=320x180:r=24:d=4", "-c:v", "libx264", "-c:a", "copy",
      ])
    let result = try await convert(source)
    #expect((result.report.engine == .instant) == (container == "mkv"))
    #expect(try Self.soundBox(result, "dac3")[1] >> 2 & 15 == 15)
    #expect(try await decode(result.url).channels == 6)
  }

  @Test(arguments: [("4", 5), ("28", 7)])
  func describesHighEfficiencySound(_ profile: String, _ size: Int) async throws {
    let folder = try TestFolder()
    let source = folder.file("a.ts")
    try await Fixture.make(
      source,
      Fixture.video + Fixture.tones("stereo", 2) + Fixture.h264
        + ["-c:a", "aac_at", "-profile:a", profile, "-b:a", "32k"])
    let result = try await convert(source)
    #expect(try Self.soundBox(result, "esds").contains([0x05, 0x80, 0x80, 0x80, UInt8(size)]))
    let track = try await AVURLAsset(url: result.url).loadTracks(withMediaType: .audio).first
    let formats = try await track?.load(.formatDescriptions).first?.audioFormatList
    #expect(formats?.first?.mASBD.mSampleRate == 48_000)
    #expect(formats?.first?.mASBD.mChannelsPerFrame == 2)
  }

  @Test func writesHighEfficiencySettings() {
    #expect(
      SoundRepair.highEfficiency([0x14, 0x10], hasStereoData: false, sampleRate: 32_000)
        == [0x14, 0x10, 0x56, 0xE5, 0xA8])
    #expect(
      SoundRepair.highEfficiency([0x13, 0x08], hasStereoData: true, sampleRate: 48_000)
        == [0x13, 0x08, 0x56, 0xE5, 0x9D, 0x48, 0x80])
    #expect(
      SoundRepair.highEfficiency(
        [0x14, 0x10, 0x56, 0xE5, 0xA8], hasStereoData: false, sampleRate: 32_000) == nil)
    #expect(
      SoundRepair.highEfficiency([0x11, 0x90], hasStereoData: false, sampleRate: 48_000) == nil)
  }

  @Test func computesTheSoundChecksum() {
    #expect(DolbySoundFrame.checksum(Array("123456789".utf8)[...]) == 0xFEE8)
    #expect(!DolbySoundFrame.isIntact([0x0B, 0x77]))
    #expect(!DolbySoundFrame.isIntact([0x0B, 0x77, 0xFF, 0xFF, 0, 0x80, 0, 0]))
  }
}
