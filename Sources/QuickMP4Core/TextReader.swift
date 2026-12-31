import AppKit
import CoreText
import Foundation
import Vision

struct ReadLine: Sendable {
  var text: String
  var confidence: Double
  var box: CGRect

  static func confidence(_ lines: [ReadLine]) -> Double {
    lines.isEmpty ? 0 : lines.map(\.confidence).reduce(0, +) / Double(lines.count)
  }
}

struct PictureLanguage: Equatable, Sendable {
  var model: String?
  var alphabet: String?

  static let automatic = PictureLanguage()

  private static let models = [
    "en": "en-US", "es": "es-ES", "fr": "fr-FR", "de": "de-DE", "it": "it-IT", "pt": "pt-BR",
    "nl": "nl-NL", "sv": "sv-SE", "da": "da-DK", "nb": "nb-NO", "no": "nb-NO", "nn": "nn-NO",
    "fi": "fi-FI", "pl": "pl-PL", "cs": "cs-CZ", "ro": "ro-RO", "tr": "tr-TR", "id": "id-ID",
    "ms": "ms-MY", "ja": "ja-JP", "ko": "ko-KR", "ar": "ar-SA", "hi": "hi-IN", "mr": "mr-IN",
    "th": "th-TH", "ru": "ru-RU", "uk": "uk-UA", "vi": "vi-VN", "sl": "cs-CZ", "hr": "cs-CZ",
    "bs": "cs-CZ", "bg": "ru-RU", "et": "fi-FI",
  ]

  private static let borrowed: Set<String> = ["sl", "hr", "bs", "bg", "et"]

  static func find(_ tag: LanguageTag?) -> PictureLanguage? {
    guard let tag else { return .automatic }
    switch tag.base {
    case "hu": return PictureLanguage(model: nil, alphabet: "hu")
    case "zh", "cmn", "yue":
      let isTraditional =
        tag.script?.lowercased() == "hant" || ["TW", "HK", "MO"].contains(tag.region)
      let model = isTraditional ? "zh-Hant" : "zh-Hans"
      return PictureLanguage(model: model, alphabet: model)
    case "hi" where tag.script?.lowercased() == "latn":
      return PictureLanguage(model: "en-US", alphabet: "en-US")
    default:
      return models[tag.base].map {
        PictureLanguage(model: $0, alphabet: borrowed.contains(tag.base) ? tag.base : $0)
      }
    }
  }

  func canTrust(_ result: PictureReader.Result, detected: String?) -> Bool {
    guard self == .automatic else { return true }
    guard let detected else { return result.confidence >= 0.7 }
    return PictureLanguage.find(LanguageTag(detected)) != nil && result.confidence >= 0.6
  }

  var isEnglish: Bool { model?.hasPrefix("en") ?? false }

  var isEastAsian: Bool { ["ja", "zh"].contains(model?.prefix(2) ?? "") }

  var isLatin: Bool {
    let others: Set<Substring> = ["ja", "zh", "ko", "ar", "hi", "th", "ru", "uk", "mr"]
    return !others.contains(model?.prefix(2) ?? "")
  }

  func foreignLetters(_ text: String) -> Int {
    guard let alphabet,
      let letters = NSLocale(localeIdentifier: alphabet)
        .object(forKey: .exemplarCharacterSet) as? CharacterSet
    else { return 0 }
    return text.lowercased().unicodeScalars.count {
      $0.properties.isAlphabetic && !letters.contains($0) && !$0.isASCII
    }
  }

  @MainActor func isWord(_ text: String) -> Bool {
    let word = text.trimmingCharacters(in: .letters.inverted)
    guard let model, word.count > 1 else { return false }
    let range = unsafe NSSpellChecker.shared.checkSpelling(
      of: word, startingAt: 0, language: model.replacing("-", with: "_"), wrap: false,
      inSpellDocumentWithTag: 0, wordCount: nil)
    return range.location == NSNotFound
  }
}

struct TextReader: Sendable {
  struct Result: Sendable {
    var text: String
    var confidence: Double
  }

  static let simultaneousPictures = 6

  let language: PictureLanguage

  @concurrent func read(
    _ pictures: [PictureSubtitle], onProgress: @Sendable (Int) -> Void
  ) async throws -> [Result] {
    try await withThrowingTaskGroup(of: (Int, Result).self) { group in
      var results = [Result](
        repeating: Result(text: "", confidence: 0), count: pictures.count)
      var next = 0
      var finished = 0
      func add() {
        guard next < pictures.count else { return }
        let index = next
        next += 1
        group.addTask { (index, try await read(pictures[index])) }
      }
      for _ in 0..<TextReader.simultaneousPictures { add() }
      while let (index, result) = try await group.next() {
        results[index] = result
        finished += 1
        onProgress(finished)
        add()
      }
      return results
    }
  }

  @concurrent private func read(_ picture: PictureSubtitle) async throws -> Result {
    var lines: [ReadLine] = []
    var output: [String] = []
    let base = max(1, 1080 / Double(max(picture.screenHeight, 1)))
    let scales = [base, base * 1.5, base * 0.8]
    for (original, inverted) in picture.images() {
      if let dots = LineShapes.dots(original, screenHeight: picture.screenHeight) {
        lines.append(ReadLine(text: dots, confidence: 1, box: .zero))
        output.append(dots)
        continue
      }
      var image = original
      if language.isEastAsian, image.height > image.width || image.rowRuns().count > 6,
        let straightened = LineShapes.columnsToLines(image)
      {
        image = straightened
      }
      var found = try await read(image, scales)
      if ReadLine.confidence(found) < 0.6 {
        let other = try await read(inverted, scales)
        if ReadLine.confidence(other) > ReadLine.confidence(found) { found = other }
      }
      if found.isEmpty, image.width < 260 {
        found = try await readSingleLetter(image, scale: base)
      }
      for line in found {
        let isItalic = LineShapes.isItalic(image, line.box)
        let text = await repair(line, image, isItalic: isItalic)
        var styled = StyledText()
        styled.append(text, isItalic ? .italic : [])
        lines.append(line)
        output.append(styled.markup)
      }
    }
    return Result(
      text: output.joined(separator: "\n"), confidence: lines.map(\.confidence).min() ?? 0)
  }

  private func read(_ image: GrayImage, _ scales: [Double]) async throws -> [ReadLine] {
    var readings: [[ReadLine]] = []
    for scale in scales { readings.append(try await recognize(image.scaled(by: scale))) }
    return vote(readings)
  }

  private func readSingleLetter(_ image: GrayImage, scale: Double) async throws -> [ReadLine] {
    let words = try await recognize(image.tripled().scaled(by: scale)).flatMap {
      $0.text.split(separator: " ").map { ["|", "l"].contains($0) ? "I" : String($0) }
    }
    guard words.count == 3, Set(words).count == 1 else { return [] }
    return [
      ReadLine(text: words[0], confidence: 0.5, box: CGRect(x: 0, y: 0, width: 1, height: 1))
    ]
  }

  private func recognize(_ image: GrayImage) async throws -> [ReadLine] {
    guard let picture = image.image else { return [] }
    var request = RecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.minimumTextHeightFraction = 0
    if let model = language.model {
      request.recognitionLanguages = [Locale.Language(identifier: model)]
    } else {
      request.automaticallyDetectsLanguage = true
    }
    var failure: (any Error)?
    for attempt in 1...4 {
      try Task.checkCancellation()
      do {
        let lines = try await request.perform(on: picture).compactMap { found in
          found.topCandidates(1).first.map {
            ReadLine(
              text: $0.string, confidence: Double($0.confidence), box: found.boundingBox.cgRect)
          }
        }
        return joinRows(lines)
      } catch {
        failure = error
        try await Task.sleep(for: .milliseconds(200 * attempt))
      }
    }
    let details = failure?.localizedDescription ?? ""
    throw QuickMP4Error("macOS couldn't read the picture subtitles. \(details)")
  }

  private func joinRows(_ lines: [ReadLine]) -> [ReadLine] {
    var rows: [[ReadLine]] = []
    for line in lines.sorted(by: { $0.box.midY > $1.box.midY }) {
      if let first = rows.last?.first,
        abs(first.box.midY - line.box.midY) < min(first.box.height, line.box.height) * 0.5
      {
        rows[rows.count - 1].append(line)
      } else {
        rows.append([line])
      }
    }
    return rows.map { row in
      let sorted = row.sorted { $0.box.minX < $1.box.minX }
      return ReadLine(
        text: sorted.map(\.text).joined(separator: " "),
        confidence: sorted.map(\.confidence).min() ?? 0,
        box: sorted.dropFirst().reduce(sorted[0].box) { $0.union($1.box) })
    }
  }
}

extension TextReader {
  private func vote(_ readings: [[ReadLine]]) -> [ReadLine] {
    let groups = Dictionary(grouping: readings.filter { !$0.isEmpty }, by: \.count)
    let agreeing =
      groups.max { ($0.value.count, $0.key) < ($1.value.count, $1.key) }?.value ?? []
    guard let first = agreeing.first, agreeing.count > 1 else {
      return readings.max { score($0) < score($1) } ?? []
    }
    return first.indices.map { index in
      let lines = agreeing.map { $0[index] }
      let words = lines.map { $0.text.split(separator: " ").map(String.init) }
      let confidences = lines.map(\.confidence)
      let text: String
      if Set(words.map(\.count)).count == 1, !words[0].isEmpty {
        text = words[0].indices.map { word in
          pick(words.map { $0[word] }, confidences)
        }.joined(separator: " ")
      } else {
        text = pick(lines.map(\.text), confidences)
      }
      return ReadLine(text: text, confidence: confidences.max() ?? 0, box: lines[0].box)
    }
  }

  private func score(_ lines: [ReadLine]) -> Double {
    guard !lines.isEmpty else { return -9 }
    return ReadLine.confidence(lines)
      - Double(lines.reduce(0) { $0 + language.foreignLetters($1.text) })
  }

  private func pick(_ choices: [String], _ confidences: [Double]) -> String {
    let isSameWithoutAccents = Set(choices.map(TextReader.withoutAccents)).count == 1
    if language.isLatin, Set(choices).count > 1, isSameWithoutAccents,
      let best = choices.filter({ language.foreignLetters($0) == 0 })
        .max(by: { TextReader.marks($0) < TextReader.marks($1) })
    {
      return best
    }
    var best = (text: choices[0], score: -99.0)
    for (index, choice) in choices.enumerated() {
      let score =
        Double(choices.count { $0 == choice }) + confidences[index] * 0.1
        - Double(language.foreignLetters(choice)) * 5 - Double(index) * 0.001
      if score > best.score { best = (choice, score) }
    }
    return best.text
  }

  private static func withoutAccents(_ text: String) -> String {
    text.folding(options: .diacriticInsensitive, locale: nil).replacing("ı", with: "i")
  }

  private static func marks(_ text: String) -> Int {
    text.decomposedStringWithCanonicalMapping.unicodeScalars.count + (text.contains("ı") ? 1 : 0)
  }
}

extension TextReader {
  private static let quotes = Set("'\"’‘“”´`")

  private func repair(_ line: ReadLine, _ image: GrayImage, isItalic: Bool) async -> String {
    var words = line.text.split(separator: " ").map(String.init)
    guard let shapes = WordShapes(image, line.box, isItalic: isItalic, words: &words) else {
      return line.text
    }
    for index in words.indices {
      if words[index].count <= 2, let note = shapes.note(index) {
        words[index] = note
        continue
      }
      guard shapes.words[index].count > 1, language.isLatin else { continue }
      let opening = shapes.openingMarks(index)
      let closing = shapes.closingMarks(index)
      if (1...2).contains(opening) {
        words[index] = await addOpening(words[index], opening == 1 ? "'" : "\"")
      }
      if (1...2).contains(closing) {
        words[index] = addClosing(words[index], closing == 1 ? "'" : "\"")
      }
    }
    return fixCommonMistakes(words.joined(separator: " "))
  }

  private func addOpening(_ word: String, _ quote: String) async -> String {
    let known = word.prefix { TextReader.quotes.contains($0) }.count
    guard known == 0 else { return quote + word.dropFirst(known) }
    guard let first = word.first, first.isLetter || first.isNumber else { return word }
    let rest = String(word.dropFirst())
    if "ilI1|ạíỉ".contains(first), word.count > 2, await language.isWord(rest),
      await !language.isWord(word)
    {
      return quote + rest
    }
    return quote + word
  }

  private func addClosing(_ word: String, _ quote: String) -> String {
    let known = word.reversed().prefix { TextReader.quotes.contains($0) }.count
    guard known == 0 else { return word.dropLast(known) + quote }
    guard let last = word.last, last.isLetter || ".,!?".contains(last) else { return word }
    return word + quote
  }

  private func fixCommonMistakes(_ line: String) -> String {
    var text = line
    if language.isEnglish {
      for (pattern, replacement) in [
        ("(?<=[A-Za-z])'(II|Il|lI)\\b", "'ll"), ("(?<![^\\s\"'])\\|(?![^\\s,.'?!])", "I"),
        ("(?<![A-Za-z'])l(?='(d|m|ll|ve|d've)\\b|\\s)", "I"),
      ] {
        text = text.replacingOccurrences(
          of: pattern, with: replacement, options: .regularExpression)
      }
    }
    if language.alphabet == "bg" {
      text = text.replacingOccurrences(of: "ь(?!о)", with: "ъ", options: .regularExpression)
      text = text.replacingOccurrences(of: "Ь(?![Оо])", with: "Ъ", options: .regularExpression)
    }
    while let range = text.range(of: "[.•·]*[•·][.•·]*$", options: .regularExpression),
      text[range].count > 1
    {
      text.replaceSubrange(range, with: String(repeating: ".", count: min(3, text[range].count)))
    }
    return text
  }
}

enum PictureReader {
  struct Result: Sendable {
    var cues: [Cue] = []
    var unreadable: [Int] = []
    var unsureCount = 0
    var confidence = 0.0
    var isForced = true
  }

  static func read(
    _ pictures: [PictureSubtitle], language: PictureLanguage,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws -> Result {
    guard !pictures.isEmpty else { return Result() }
    let lock = try FileLock(StandardPaths.support.appending(path: "vision.lock"))
    try await lock.lock()
    defer { lock.unlock() }
    let texts = try await TextReader(language: language).read(pictures) { finished in
      onProgress(Double(finished) / Double(pictures.count))
    }
    var result = Result()
    for (picture, text) in zip(pictures, texts) {
      guard !text.text.isEmpty else {
        result.unreadable.append(max(0, picture.start))
        continue
      }
      if text.confidence < 0.5 { result.unsureCount += 1 }
      result.confidence += text.confidence / Double(pictures.count)
      result.isForced = result.isForced && picture.isForced
      if let last = result.cues.last, last.text == text.text, picture.start - last.end < 100 {
        result.cues[result.cues.count - 1].end = picture.end
      } else {
        result.cues.append(Cue(start: picture.start, end: picture.end, text: text.text))
      }
    }
    return result
  }
}
