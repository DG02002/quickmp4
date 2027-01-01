import CoreGraphics
import CoreText
import Foundation
import Testing

@testable import QuickMP4Core

enum SupFile {
  static func packets(_ bytes: [UInt8]) -> [(time: Int, bytes: [UInt8])] {
    var packets: [(time: Int, bytes: [UInt8])] = []
    var offset = 0
    func isMarker(_ position: Int) -> Bool {
      position + 1 < bytes.count && bytes[position] == 0x50 && bytes[position + 1] == 0x47
    }
    while offset + 13 <= bytes.count {
      guard isMarker(offset) else {
        offset += 1
        continue
      }
      let size = Int(bytes[offset + 11]) << 8 | Int(bytes[offset + 12])
      let end = offset + 13 + size
      guard end <= bytes.count else { break }
      if end != bytes.count, !isMarker(end),
        let marker = ((offset + 2)..<end).first(where: { isMarker($0) })
      {
        offset = marker
        continue
      }
      let ticks = bytes[(offset + 2)..<(offset + 6)].reduce(0) { $0 << 8 | Int($1) }
      packets.append(
        (Int((Double(ticks) / 90).rounded()), Array(bytes[(offset + 10)..<end])))
      offset = end
    }
    return packets
  }
}

struct PGSBuilder {
  struct Item {
    var image: GrayImage
    var x = 200
    var y = 900
    var isForced = false
    var crop: PGSCrop?
  }

  private(set) var packets: [(time: Int, bytes: [UInt8])] = []
  var pieces = 1
  var opacity: UInt8 = 255

  static func text(_ text: String, size: Double = 48) -> GrayImage {
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: text,
        attributes: [
          NSAttributedString.Key(kCTFontAttributeName as String):
            CTFontCreateWithName("Helvetica" as CFString, size, nil),
          NSAttributedString.Key(kCTForegroundColorAttributeName as String):
            CGColor(gray: 1, alpha: 1),
        ]))
    let width = Int(CTLineGetTypographicBounds(line, nil, nil, nil)) + 16
    return GrayImage(width: width, height: Int(size * 1.5)) { context in
      context.textPosition = CGPoint(x: 8, y: size * 0.4)
      CTLineDraw(line, context)
    }
  }

  static func runLengths(_ image: GrayImage) -> [UInt8] {
    var bytes: [UInt8] = []
    for row in 0..<image.height {
      var column = 0
      while column < image.width {
        let color: UInt8 = image.pixels[row * image.width + column] > 110 ? 1 : 0
        var end = column
        while end < image.width, end - column < 16_383,
          (image.pixels[row * image.width + end] > 110 ? 1 : 0) == color
        {
          end += 1
        }
        let count = end - column
        let flag: UInt8 = color == 0 ? 0 : 0x80
        if count < 64 {
          bytes += [0, flag | UInt8(count)]
        } else {
          bytes += [0, flag | 0x40 | UInt8(count >> 8), UInt8(count & 255)]
        }
        if color != 0 { bytes.append(color) }
        column = end
      }
      bytes += [0, 0]
    }
    return bytes
  }

  private static func segment(_ type: UInt8, _ body: [UInt8]) -> [UInt8] {
    [type, UInt8(body.count >> 8), UInt8(body.count & 255)] + body
  }

  private static func pair(_ value: Int) -> [UInt8] {
    [UInt8(value >> 8 & 255), UInt8(value & 255)]
  }

  mutating func show(_ items: [Item], at time: Int, isNew: Bool = true, sendsObjects: Bool = true) {
    var body = Self.pair(1920) + Self.pair(1080) + [0x10, 0, 0, isNew ? 0x80 : 0, 0, 0]
    body.append(UInt8(items.count))
    for (index, item) in items.enumerated() {
      let flags: UInt8 = (item.isForced ? 0x40 : 0) | (item.crop == nil ? 0 : 0x80)
      body += Self.pair(index) + [0, flags] + Self.pair(item.x) + Self.pair(item.y)
      if let crop = item.crop {
        body +=
          Self.pair(crop.x) + Self.pair(crop.y) + Self.pair(crop.width) + Self.pair(crop.height)
      }
    }
    var bytes = Self.segment(0x16, body)
    if !items.isEmpty {
      bytes += Self.segment(0x14, [0, 0, 1, 235, 128, 128, opacity])
    }
    for (index, item) in items.enumerated() where sendsObjects {
      let data = Self.runLengths(item.image)
      let header =
        [0] + Self.pair(data.count + 4) + Self.pair(item.image.width)
        + Self.pair(item.image.height)
      let step = data.count / pieces + 1
      for piece in 0..<pieces {
        let part = data.dropFirst(piece * step).prefix(step)
        let flags: UInt8 = (piece == 0 ? 0x80 : 0) | (piece == pieces - 1 ? 0x40 : 0)
        bytes += Self.segment(
          0x15, Self.pair(index) + [0, flags] + (piece == 0 ? header : []) + part)
      }
    }
    packets.append((time, bytes + Self.segment(0x80, [])))
  }

  func sup() -> [UInt8] {
    packets.flatMap { packet in
      var output: [UInt8] = []
      var offset = 0
      while offset < packet.bytes.count {
        let size = 3 + Int(packet.bytes[offset + 1]) << 8 + Int(packet.bytes[offset + 2])
        output += [0x50, 0x47]
        output.add32(packet.time * 90)
        output.add32(0)
        output += packet.bytes[offset..<(offset + size)]
        offset += size
      }
      return output
    }
  }
}

struct PictureTests {
  static let recordings = ProcessInfo.processInfo.environment["QUICKMP4_PGS"]

  @Test(arguments: [1, 3]) func decodesPictures(_ pieces: Int) throws {
    let image = PGSBuilder.text("Hello")
    var builder = PGSBuilder()
    builder.pieces = pieces
    builder.show([PGSBuilder.Item(image: image)], at: 1000)
    builder.show([], at: 3000)
    let pictures = PGSDecoder.pictures(builder.packets)
    #expect(pictures.map(\.start) == [1000])
    #expect(pictures.map(\.end) == [3000])
    let part = try #require(pictures.first?.parts.first)
    let expected = image.pixels.map { UInt8($0 > 110 ? 1 : 0) }
    #expect(part.object.pixels() == expected)
  }

  @Test func mergesFadesAndMovement() {
    let image = PGSBuilder.text("Moving")
    var builder = PGSBuilder()
    for step in 0..<5 {
      builder.opacity = UInt8(255 - step * 40)
      builder.show(
        [PGSBuilder.Item(image: image, y: 900 - step * 10)], at: 1000 + step * 40,
        isNew: step == 0, sendsObjects: step == 0)
    }
    builder.show([], at: 2000)
    let pictures = PGSDecoder.pictures(builder.packets)
    #expect(pictures.map(\.start) == [1000])
    #expect(pictures.map(\.end) == [2000])
  }

  @Test func ordersObjectsAndEndsTheLastPicture() {
    var builder = PGSBuilder()
    let left = PGSBuilder.text("Left")
    let right = PGSBuilder.text("Rightmost")
    builder.show(
      [PGSBuilder.Item(image: right, x: 900, isForced: true), PGSBuilder.Item(image: left)],
      at: 500)
    let pictures = PGSDecoder.pictures(builder.packets)
    #expect(pictures.first?.parts.map(\.object.width) == [left.width, right.width])
    #expect(pictures.first?.end == 5500)
    #expect(pictures.first?.isForced == true)
  }

  @Test func appliesCropping() throws {
    var builder = PGSBuilder()
    builder.show(
      [
        PGSBuilder.Item(
          image: PGSBuilder.text("Cropped"), crop: PGSCrop(x: 10, y: 0, width: 80, height: 60))
      ], at: 0)
    let images = try #require(PGSDecoder.pictures(builder.packets).first?.images())
    #expect(images.map(\.normal.width) == [128])
    #expect(images.map(\.normal.height) == [108])
  }

  @Test func survivesDamage() {
    var builder = PGSBuilder()
    for index in 0..<4 {
      builder.show(
        [PGSBuilder.Item(image: PGSBuilder.text("L\(index)", size: 12))], at: index * 2000)
      builder.show([], at: index * 2000 + 1000)
    }
    let original = builder.sup()
    var random = SplitMix(state: 3)
    for round in 0..<2000 {
      var bytes = original
      for _ in 0..<(1 + round % 40) {
        let position = Int.random(in: 0..<bytes.count, using: &random)
        switch round % 4 {
        case 0: bytes[position] = random.byte()
        case 1: bytes[position] ^= 1 << UInt8.random(in: 0..<8, using: &random)
        case 2: bytes.removeSubrange(position..<min(bytes.count, position + 7))
        default: bytes.removeSubrange(max(20, position)...)
        }
        if bytes.count < 40 { break }
      }
      #expect(PGSDecoder.pictures(SupFile.packets(bytes)).count <= 40)
    }
  }

  @Test func choosesLanguages() {
    func model(_ tag: String) -> String? {
      LanguageTag(tag).flatMap(PictureLanguage.find)?.model
    }
    #expect(model("eng") == "en-US")
    #expect(model("zh-TW") == "zh-Hant")
    #expect(model("chi") == "zh-Hans")
    #expect(model("hrv") == "cs-CZ")
    #expect(PictureLanguage.find(LanguageTag("gre")) == nil)
    #expect(PictureLanguage.find(LanguageTag("heb")) == nil)
    #expect(PictureLanguage.find(nil) == .automatic)
    let weak = PictureReader.Result(confidence: 0.5)
    let good = PictureReader.Result(confidence: 0.75)
    #expect(!PictureLanguage.automatic.canTrust(weak, detected: "pt"))
    #expect(PictureLanguage.automatic.canTrust(good, detected: nil))
    #expect(!PictureLanguage.automatic.canTrust(good, detected: "sk"))
  }

  @Test(.enabled(if: Fixture.isRealMac)) func turnsPicturesIntoText() async throws {
    let folder = try TestFolder()
    var builder = PGSBuilder()
    let lines = ["Where are you going?", "I'll be back tomorrow.", "..."]
    for (index, line) in lines.enumerated() {
      builder.show([PGSBuilder.Item(image: PGSBuilder.text(line))], at: index * 600 + 100)
      builder.show([], at: index * 600 + 500)
    }
    let sup = folder.file("a.sup")
    try Data(builder.sup()).write(to: sup)
    let source = folder.file("a.mkv")
    try await Fixture.make(
      source,
      ["-copyts"] + Fixture.video + [
        "-i", sup.path(percentEncoded: false), "-map", "0:v", "-map", "1:s",
      ]
        + Fixture.h264 + ["-c:s", "copy", "-metadata:s:s:0", "language=eng"])
    let result = try await convert(source)
    #expect(result.report.engine == .instant)
    let names = try result.labels("sbtl").map { track in
      let labels = try MP4Box.parse(track.require("udta").data)
      return String(decoding: labels.first { $0.type == "name" }?.data ?? [], as: UTF8.self)
    }
    #expect(names == ["English PGS"])
    let text = try await ToolProcess.run(
      try Tools.locate().ffmpeg,
      ["-v", "error", "-i", result.url.path(percentEncoded: false), "-f", "srt", "-"])
    let expected = lines.enumerated().map { index, line in
      let start = SubtitleTimeline.timestamp(index * 600 + 100)
      let end = SubtitleTimeline.timestamp(index * 600 + 500)
      return "\(index + 1)\n\(start) --> \(end)\n\(line)\n\n"
    }
    #expect(String(decoding: text.output, as: UTF8.self) == expected.joined())

    var options = ConversionOptions()
    options.skipPictureSubtitles = true
    options.overwrite = true
    let skipped = try await convert(source, options: options)
    #expect(skipped.plan.omitted.map(\.reason) == ["picture subtitles are turned off"])
    #expect(skipped.labels("sbtl").isEmpty)
  }

  @Test(.enabled(if: recordings != nil)) func readsRecordings() async throws {
    for entry in (Self.recordings ?? "").split(separator: " ") {
      let parts = entry.split(separator: "=").map(String.init)
      let bytes = try [UInt8](Data(contentsOf: URL(filePath: parts[1])))
      let pictures = PGSDecoder.pictures(SupFile.packets(bytes))
      let language = try #require(
        PictureLanguage.find(LanguageTag(parts[0] == "auto" ? nil : parts[0])))
      let clock = ContinuousClock()
      let start = clock.now
      let result = try await PictureReader.read(pictures, language: language) { _ in }
      print(
        "PGS", URL(filePath: parts[1]).lastPathComponent, pictures.count, result.cues.count,
        parts[0], "confidence", (result.confidence * 100).rounded() / 100, "detected",
        LanguageDetector.language(of: result.cues) ?? "?", "unsure", result.unsureCount, "none",
        result.unreadable.count, clock.now - start)
      try Data(SubtitleTimeline.srt(result.cues).utf8).write(to: URL(filePath: parts[2]))
    }
  }
}
