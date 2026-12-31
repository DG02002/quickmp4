import Foundation
import Testing

@testable import QuickMP4Core

struct DolbyVisionTests {
  enum Layer: CaseIterable {
    case minimal
    case full
  }

  enum Damage: CaseIterable {
    case checksum
    case missing
  }

  static let brightness: [UInt8] = [0x00, 0x71, 0xC3, 0x05, 0x40]

  static func metadata(_ layer: Layer?, slope: Int = 1) -> [UInt8] {
    var writer = BitWriter()
    writer.bits(0x19, 8)
    for (value, width) in [(2, 6), (18, 11), (1, 4), (0, 4), (1, 1), (0, 1), (0, 2)] {
      writer.bits(value, width)
    }
    writer.unsigned(23)
    writer.bits(1, 2)
    writer.bits(0, 1)
    for value in [2, 2, 4] { writer.unsigned(value) }
    writer.bits(0, 4)
    writer.bits(layer == nil ? 0b01 : 0b10, 2)
    writer.bits(0b10, 2)
    for _ in 0..<3 { writer.unsigned(0) }
    for _ in 0..<3 {
      writer.unsigned(0)
      writer.bits(0, 10)
      writer.bits(1023, 10)
    }
    if layer != nil {
      writer.bits(0, 3)
      writer.bits(0, 10)
      writer.bits(1023, 10)
    }
    for _ in 0..<2 { writer.unsigned(0) }
    for _ in 0..<3 {
      for _ in 0..<2 { writer.unsigned(0) }
      writer.bits(0, 1)
      writer.unsigned(0)
      writer.bits(0, 23)
      writer.unsigned(2 * slope - 1)
      writer.bits(0, 23)
    }
    if let layer {
      for _ in 0..<3 {
        writer.bits(layer == .full ? 512 : 0, 10)
        for whole in [1, 0, 0] {
          writer.unsigned(whole)
          writer.bits(0, 23)
        }
      }
    }
    for _ in 0..<3 { writer.unsigned(0) }
    let matrices =
      [9574, 0, 13802, 9574, -1540, -5348, 9574, 17610, 0].map { ($0, 16) }
      + [16_777_216, 134_217_728, 134_217_728].map { ($0, 32) }
      + [7222, 8771, 390, 2654, 12430, 1300, 0, 422, 15962].map { ($0, 16) }
    for (value, width) in matrices { writer.bits(value, width) }
    for (value, width) in [(65535, 16), (0, 16), (0, 16), (0, 32), (12, 5), (0, 2), (0, 2)] {
      writer.bits(value, width)
    }
    for (value, width) in [(1, 2), (7, 12), (3079, 12), (42, 10)] { writer.bits(value, width) }
    writer.unsigned(1)
    writer.align()
    writer.unsigned(brightness.count)
    writer.bits(1, 8)
    for byte in brightness { writer.bits(Int(byte), 8) }
    writer.align()
    writer.bits(Int(DolbyVisionMetadata.checksum(writer.bytes.dropFirst())), 32)
    writer.bits(0x80, 8)
    return [0x7C, 0x01]
      + writer.bytes.reduce(into: []) { result, byte in
        if byte <= 3, result.suffix(2) == [0, 0] { result.append(3) }
        result.append(byte)
      }
  }

  static func makeSource(
    _ folder: TestFolder, _ layer: Layer, damage: Damage? = nil
  ) async throws -> URL {
    let plain = folder.file("plain.mp4")
    try await Fixture.make(
      plain,
      Fixture.video + Fixture.tone + [
        "-c:v", "libx265", "-pix_fmt", "yuv420p10le", "-x265-params", "log-level=none:keyint=24",
        "-tag:v", "hvc1", "-c:a", "ac3", "-movflags", "+faststart",
      ])
    let file = try ReadableFile(plain)
    var moov = try #require(try MP4Finalizer.readIndex(file))
    let position = try #require(moov.children.firstIndex { $0.handler == "vide" })
    let table = try SampleTable(moov.children[position])
    var media: [UInt8] = []
    var offsets: [Int] = []
    var sizes: [Int] = []
    for sample in table.sizes.indices {
      var unit = metadata(layer)
      if sample == 30, damage == .checksum { unit[40] ^= 0x10 }
      var bytes = try file.read(at: table.offsets[sample], count: table.sizes[sample])
      let enhancement: [UInt8] = [0x7E, 0x01] + [UInt8](repeating: 0x55, count: 300)
      for extra in sample == 30 && damage == .missing ? [enhancement] : [enhancement, unit] {
        bytes.add32(extra.count)
        bytes += extra
      }
      offsets.append(file.size + 8 + media.count)
      sizes.append(bytes.count)
      media += bytes
    }
    try moov.children[position].update("mdia", "minf", "stbl") { box in
      box.removeAll(["stsz", "stsc", "stco", "co64"])
      box.children += [
        MP4Table.sizes(sizes), MP4Table.oneSamplePerChunk([(0, 1)]), MP4Table.offsets(offsets),
      ]
    }
    try MP4Finalizer.updateSampleEntries(&moov.children[position]) { entry in
      let configuration: [UInt8] = [1, 0, 7 << 1, 6 << 3 | 0b111, 6 << 4]
      let box = MP4Box("dvcC", configuration + [UInt8](repeating: 0, count: 19))
      entry.data += box.serialized()
    }
    let boxes = try TopLevelBox.list(file)
    let old = try #require(boxes.first { $0.type == "moov" })
    var bytes = try file.read(at: 0, count: file.size)
    bytes.replaceSubrange(old.offset + 4..<old.offset + 8, with: Array("free".utf8))
    bytes += MP4Box("mdat", media).serialized() + moov.serialized()
    let source = folder.file("source.mp4")
    try Data(bytes).write(to: source)
    return source
  }

  static func units(_ result: Converted) throws -> [[[UInt8]]] {
    let table = try SampleTable(try #require(result.labels("vide").first))
    let file = try ReadableFile(result.url)
    return try table.sizes.indices.map { sample in
      try CodedVideo.units(
        file, offset: table.offsets[sample], size: table.sizes[sample], lengthSize: 4,
        keeping: 1 << 20)
    }
  }

  @Test func computesTheStandardChecksum() {
    #expect(DolbyVisionMetadata.checksum(Array("123456789".utf8)) == 0x0376_E6E7)
  }

  @Test(arguments: Layer.allCases)
  func changesMetadataToProfile81(_ layer: Layer) throws {
    let result = try DolbyVisionMetadata.profile81(Self.metadata(layer)[...])
    #expect(result.hadFullLayer == (layer == .full))
    #expect(result.unit == Self.metadata(nil))
  }

  @Test func keepsCurvesUnlessTheFullLayerIsRemoved() throws {
    let minimal = try DolbyVisionMetadata.profile81(Self.metadata(.minimal, slope: 2)[...])
    #expect(minimal.unit == Self.metadata(nil, slope: 2))
    let full = try DolbyVisionMetadata.profile81(Self.metadata(.full, slope: 2)[...])
    #expect(full.unit == Self.metadata(nil))
  }

  @Test func refusesDamagedMetadata() {
    let unit = Self.metadata(.full)
    for index in unit.indices {
      var damaged = unit
      damaged[index] ^= 0x04
      #expect(throws: DolbyVisionUnavailable.self) {
        try DolbyVisionMetadata.profile81(damaged[...])
      }
      #expect(throws: DolbyVisionUnavailable.self) {
        try DolbyVisionMetadata.profile81(unit[..<index])
      }
    }
  }

  @Test(arguments: ["mp4", "mkv"], [false, true])
  func savesProfile7AsProfile81(_ container: String, _ usesOnlyFFmpeg: Bool) async throws {
    let folder = try TestFolder()
    var source = try await Self.makeSource(folder, .full)
    if container == "mkv" {
      let matroska = folder.file("source.mkv")
      try await Fixture.make(
        matroska, ["-i", source.path(percentEncoded: false), "-c", "copy", "-strict", "unofficial"])
      source = matroska
    }
    var options = ConversionOptions()
    options.usesOnlyFFmpeg = usesOnlyFFmpeg
    let result = try await convert(source, options: options)
    #expect((result.report.engine == .instant) == !usesOnlyFFmpeg)
    #expect(result.report.notes.isEmpty)
    let expected = Self.metadata(nil)
    let frames = try Self.units(result)
    #expect(frames.count == 48)
    for units in frames {
      #expect(units.last == expected)
      #expect(!units.contains { $0[0] >> 1 == 63 })
    }
    let info = try await Probe.read(result.url, tools: Tools.locate())
    #expect(info.video?.dolbyVisionProfile == 8 && info.video?.dolbyVisionLevel == 6)
    let decoded = try await decode(result.url)
    #expect(decoded.videoFrames == 48)
    #expect(abs(decoded.frequency(0) - 440) <= 6)
  }

  @Test(arguments: [("dvh1", "dvcC"), ("hvc1", "dvwC")] as [(FourCC, FourCC)])
  func namesTheDolbyBoxTheWayMacOSReadsIt(_ tag: FourCC, _ name: FourCC) async throws {
    let folder = try TestFolder()
    let file = folder.file("a.mp4")
    try await Fixture.make(
      file, Fixture.video + ["-c:v", "libx265", "-x265-params", "log-level=none"])
    var index = try MP4Finalizer.removeIndex(from: file)
    let position = try #require(index.children.firstIndex { $0.handler == "vide" })
    let settings: [UInt8] = [3, 0, 0x28, 0x35] + [UInt8](repeating: 0, count: 20)
    try MP4Finalizer.updateSampleEntries(&index.children[position]) { entry in
      entry.type = tag
      entry.data += MP4Box("dvwC", settings).serialized()
    }
    try MP4Finalizer.apply(
      IndexPlan(labels: [TrackLabel(kind: .video)], audioCodecs: []), to: &index)
    try MP4Finalizer.updateSampleEntries(&index.children[position]) { entry in
      let boxes = try MP4Box.parse(Array(entry.data[78...]))
      #expect(boxes.filter { ["dvcC", "dvwC"].contains($0.type) }.map(\.type) == [name])
      #expect(boxes.last?.data == settings)
    }
  }

  @Test(arguments: Damage.allCases)
  func fallsBackToHDR10(_ damage: Damage) async throws {
    let folder = try TestFolder()
    let result = try await convert(try await Self.makeSource(folder, .minimal, damage: damage))
    #expect(result.plan.dolbyVision == .remove)
    #expect(result.report.notes.contains { $0.contains("HDR10") })
    #expect(!(try Self.units(result).joined().contains { $0[0] >> 1 >= 62 }))
    #expect(
      try await Probe.read(result.url, tools: Tools.locate()).video?.dolbyVisionProfile == nil)
    #expect(try await decode(result.url).videoFrames == 48)
  }
}
