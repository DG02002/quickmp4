import CoreText
import Foundation
import Testing

@testable import QuickMP4Core

struct AccuracyTests {
  static let folder = ProcessInfo.processInfo.environment["QUICKMP4_ACCURACY"]
  static let unspaced: Set<String> = ["ja", "th", "zh"]

  static func picture(_ text: String, size: Double) -> GrayImage {
    let lines = text.split(separator: "\n").map { line in
      CTLineCreateWithAttributedString(
        NSAttributedString(
          string: String(line),
          attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String):
              CTFontCreateWithName("Helvetica" as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):
              CGColor(gray: 1, alpha: 1),
          ]))
    }
    let widths = lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }
    let width = Int(widths.max() ?? 0) + 24
    let step = size * 1.35
    return GrayImage(width: width, height: Int(step * Double(lines.count) + size * 0.5)) {
      context in
      for (index, line) in lines.enumerated() {
        context.textPosition = CGPoint(
          x: (Double(width) - widths[index]) / 2,
          y: size * 0.5 + step * Double(lines.count - 1 - index))
        CTLineDraw(line, context)
      }
    }
  }

  static func comparable(_ text: String, _ language: String) -> [Character] {
    var plain = SubtitleKinds.plain(text).precomposedStringWithCompatibilityMapping
      .replacingOccurrences(of: "\u{200D}", with: "", options: .literal)
      .replacingOccurrences(of: "\u{0905}\u{0945}", with: "\u{0972}", options: .literal)
    for (marks, mark) in [("‘’‚`´", "'"), ("“”„«»", "\""), ("‐‑–—", "-")] {
      plain = String(plain.map { marks.contains($0) ? Character(mark) : $0 })
    }
    let words = plain.split(whereSeparator: \.isWhitespace)
    let isUnspaced = unspaced.contains(String(language.prefix(2)))
    return Array(words.joined(separator: isUnspaced ? "" : " "))
  }

  static func mistakes(_ wanted: [Character], _ found: [Character]) -> Int {
    var row = Array(0...found.count)
    for (index, letter) in wanted.enumerated() {
      var corner = row[0]
      row[0] = index + 1
      for column in found.indices {
        let changed = corner + (letter == found[column] ? 0 : 1)
        corner = row[column + 1]
        row[column + 1] = min(changed, corner + 1, row[column] + 1)
      }
    }
    return row[found.count]
  }

  @Test func countsMistakes() {
    #expect(Self.mistakes(Array("kitten"), Array("sitting")) == 3)
    #expect(Self.mistakes(Array("abc"), []) == 3)
    #expect(Self.comparable("“A”\n<i>b</i>  c", "en") == Array("\"A\" b c"))
    #expect(Self.comparable("こ ん", "ja") == Array("こん"))
    #expect(Self.comparable("\u{0905}\u{200D}\u{0945}", "mr") == Array("\u{0972}"))
  }

  @Test(.enabled(if: folder != nil)) func measuresLanguages() async throws {
    let source = URL(filePath: Self.folder ?? "")
    let files = try FileManager.default.contentsOfDirectory(
      at: source, includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "json" }.sorted { $0.path() < $1.path() }
    for file in files {
      let code = file.deletingPathExtension().lastPathComponent
      let lines = try JSONDecoder().decode([String].self, from: Data(contentsOf: file))
      let language = try #require(PictureLanguage.find(LanguageTag(code)))
      for isDVD in [false, true] {
        let pictures = try await Self.pictures(lines, isDVD: isDVD)
        let result = try await PictureReader.read(pictures, language: language) { _ in }
        var letters = 0
        var wrong = 0
        var perfect = 0
        for (index, line) in lines.enumerated() {
          let start = index * 1000 + 100
          let found = result.cues.first { abs($0.start - start) < 20 }?.text ?? ""
          let wanted = Self.comparable(line, code)
          let count = Self.mistakes(wanted, Self.comparable(found, code))
          letters += wanted.count
          wrong += count
          perfect += count == 0 ? 1 : 0
          if count > 0 { print("MISTAKE", code, isDVD ? "DVD" : "Blu-ray", [line, found]) }
        }
        print(
          "ACCURACY", code, isDVD ? "DVD" : "Blu-ray", lines.count, letters, wrong, perfect,
          (1000 * Double(letters - wrong) / Double(letters)).rounded() / 10)
      }
    }
  }

  static func pictures(_ lines: [String], isDVD: Bool) async throws -> [PictureSubtitle] {
    var builder = PGSBuilder()
    for (index, line) in lines.enumerated() {
      let image = picture(line, size: isDVD ? 28 : 52)
      builder.show([PGSBuilder.Item(image: image, x: 20, y: 20)], at: index * 1000 + 100)
      builder.show([], at: index * 1000 + 900)
    }
    guard isDVD else { return PGSDecoder.pictures(builder.packets) }
    let folder = try TestFolder()
    let sup = folder.file("a.sup")
    try Data(builder.sup()).write(to: sup)
    let video = folder.file("a.mkv")
    try await Fixture.make(
      video,
      ["-copyts"] + Fixture.video + [
        "-i", sup.path(percentEncoded: false), "-map", "0:v", "-map", "1:s", "-c:s", "dvd_subtitle",
      ] + Fixture.h264)
    let (packets, settings) = try await VobSubTests.packets(video)
    return VobSubDecoder.pictures(packets, settings: settings, videoHeight: 576)
  }
}
