import Compression
import Foundation
import NaturalLanguage

struct Cue: Equatable, Sendable {
  var start: Int
  var end: Int
  var text: String
}

struct TextStyle: OptionSet, Hashable, Sendable {
  let rawValue: Int
  static let italic = TextStyle(rawValue: 1)
  static let bold = TextStyle(rawValue: 2)
  static let underline = TextStyle(rawValue: 4)

  static let tags: [(style: TextStyle, name: String)] = [
    (.italic, "i"), (.bold, "b"), (.underline, "u"),
  ]
}

struct StyledText {
  private static let wordJoiner: Unicode.Scalar = "\u{2060}"

  private var lines: [[(scalar: Unicode.Scalar, style: TextStyle)]] = [[]]

  mutating func append(_ scalar: Unicode.Scalar, _ style: TextStyle) {
    switch scalar {
    case "\n": lines.append([])
    case "\r", "\0": break
    default: lines[lines.count - 1].append((scalar, style))
    }
  }

  mutating func append(_ text: String, _ style: TextStyle) {
    for scalar in text.unicodeScalars { append(scalar, style) }
  }

  var markup: String {
    lines.compactMap { line in
      guard let first = line.firstIndex(where: { !$0.scalar.properties.isWhitespace }),
        let last = line.lastIndex(where: { !$0.scalar.properties.isWhitespace })
      else { return nil }
      return StyledText.markup(line[first...last])
    }.joined(separator: "\n")
  }

  private static func markup(
    _ line: ArraySlice<(scalar: Unicode.Scalar, style: TextStyle)>
  ) -> String {
    var output = String.UnicodeScalarView()
    var open: TextStyle = []
    var previous: Unicode.Scalar?
    func change(from old: TextStyle, to new: TextStyle) {
      for tag in TextStyle.tags.reversed() where old.contains(tag.style) {
        output.append(contentsOf: "</\(tag.name)>".unicodeScalars)
      }
      for tag in TextStyle.tags where new.contains(tag.style) {
        output.append(contentsOf: "<\(tag.name)>".unicodeScalars)
      }
    }
    for (scalar, style) in line {
      if style != open {
        change(from: open, to: style)
        open = style
      }
      if previous == "\\", scalar == "n" || scalar == "N" || scalar == "h" {
        output.append(wordJoiner)
      }
      output.append(scalar)
      if scalar == "<" { output.append(wordJoiner) }
      previous = scalar
    }
    change(from: open, to: [])
    return String(output)
  }
}

enum SubtitleCleaner {
  static func markup(_ text: String) -> String {
    let source = Array(text.unicodeScalars)
    var result = StyledText()
    var style: TextStyle = []
    var index = 0
    while index < source.count {
      let scalar = source[index]
      switch scalar {
      case "\\" where index + 1 < source.count && "Nh".unicodeScalars.contains(source[index + 1]):
        result.append(source[index + 1] == "N" ? "\n" : "\u{A0}", style)
        index += 2
      case "{" where index + 1 < source.count && source[index + 1] == "\\":
        if let end = source[index...].firstIndex(of: "}") {
          index = end + 1
        } else {
          result.append(scalar, style)
          index += 1
        }
      case "<":
        if let tag = Tag(source, at: index) {
          tag.apply(to: &style, &result)
          index = tag.end
        } else {
          result.append(scalar, style)
          index += 1
        }
      case "&":
        if let (text, end) = Entity.decode(source, at: index) {
          result.append(text, style)
          index = end
        } else {
          result.append(scalar, style)
          index += 1
        }
      default:
        result.append(scalar, style)
        index += 1
      }
    }
    return result.markup
  }

  private struct Tag {
    let name: String
    let isClosing: Bool
    let end: Int

    private static let known: Set<String> = [
      "i", "b", "u", "font", "ruby", "rt", "rb", "rp", "c", "v", "lang", "span", "br", "s", "p",
      "em", "strong",
    ]

    init?(_ source: [Unicode.Scalar], at start: Int) {
      guard let close = source[start...].firstIndex(of: ">"), close - start < 512 else {
        return nil
      }
      var body = source[(start + 1)..<close]
      end = close + 1
      isClosing = body.first == "/"
      if isClosing { body = body.dropFirst() }
      guard let first = body.first else { return nil }
      if first.properties.numericType != nil, body.contains(":"),
        body.allSatisfy({ $0.properties.numericType != nil || ":.,".unicodeScalars.contains($0) })
      {
        name = "time"
        return
      }
      let letters = body.prefix { $0.isASCII && $0.properties.isAlphabetic }
      let next = body.dropFirst(letters.count).first
      name = String(String.UnicodeScalarView(letters)).lowercased()
      guard Tag.known.contains(name),
        next == nil || next == " " || next == "." || next == "/" || next == "\t"
      else { return nil }
    }

    func apply(to style: inout TextStyle, _ result: inout StyledText) {
      let change: TextStyle
      switch name {
      case "i", "em": change = .italic
      case "b", "strong": change = .bold
      case "u": change = .underline
      case "br":
        result.append("\n", style)
        return
      default: return
      }
      if isClosing { style.remove(change) } else { style.insert(change) }
    }
  }

  private enum Entity {
    private static let names: [String: String] = [
      "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
      "lrm": "\u{200E}", "rlm": "\u{200F}", "hellip": "…", "mdash": "—", "ndash": "–",
      "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»",
      "iexcl": "¡", "iquest": "¿", "copy": "©", "reg": "®", "trade": "™", "deg": "°",
      "middot": "·", "bull": "•", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢",
      "times": "×", "frac12": "½", "szlig": "ß", "ntilde": "ñ", "Ntilde": "Ñ", "ccedil": "ç",
      "Ccedil": "Ç", "aelig": "æ", "AElig": "Æ", "oslash": "ø", "Oslash": "Ø", "aring": "å",
      "Aring": "Å", "oelig": "œ", "OElig": "Œ", "sung": "♪",
    ]

    private static let accents: [String: String] = [
      "grave": "\u{300}", "acute": "\u{301}", "circ": "\u{302}", "tilde": "\u{303}",
      "uml": "\u{308}",
    ]

    static func decode(_ source: [Unicode.Scalar], at start: Int) -> (String, Int)? {
      let window = source[(start + 1)..<min(source.count, start + 12)]
      guard let end = window.firstIndex(of: ";"), end > start + 1 else { return nil }
      let name = String(String.UnicodeScalarView(source[(start + 1)..<end]))
      guard let text = text(name) else { return nil }
      return (text, end + 1)
    }

    private static func text(_ name: String) -> String? {
      if name.hasPrefix("#") {
        let digits = name.dropFirst()
        let isHex = digits.first == "x" || digits.first == "X"
        let value = isHex ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
        return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
      }
      if let text = names[name] { return text }
      guard let letter = name.first, letter.isASCII, letter.isLetter,
        let accent = accents[String(name.dropFirst())]
      else { return nil }
      return (String(letter) + accent).precomposedStringWithCanonicalMapping
    }
  }
}

struct ASSStyles {
  private var italics: [String: Bool] = [:]

  init(header: String) {
    var fields: [String] = []
    for line in header.split(whereSeparator: \.isNewline) {
      if line.hasPrefix("Format:"), line.contains("Fontname") {
        fields = ASSStyles.values(line.dropFirst(7)).map { $0.lowercased() }
      } else if line.hasPrefix("Style:") {
        let values = ASSStyles.values(line.dropFirst(6))
        guard let name = fields.firstIndex(of: "name"),
          let italic = fields.firstIndex(of: "italic"),
          values.indices.contains(name), values.indices.contains(italic)
        else { continue }
        italics[values[name]] = values[italic] != "0" && !values[italic].isEmpty
      }
    }
  }

  private static func values(_ line: Substring) -> [String] {
    line.split(separator: ",", omittingEmptySubsequences: false).map {
      $0.trimmingCharacters(in: .whitespaces)
    }
  }

  func contains(_ name: String) -> Bool { italics[name] != nil }

  func isItalic(_ name: String) -> Bool { italics[name] ?? false }

  func clean(event: String) -> String {
    let fields = event.split(separator: ",", maxSplits: 8, omittingEmptySubsequences: false)
    guard fields.count == 9 else { return "" }
    return clean(String(fields[8]), style: String(fields[2]))
  }

  func clean(_ text: String, style name: String) -> String {
    let source = Array(text.unicodeScalars)
    var state = State(style: isItalic(name) ? .italic : [], name: name)
    var result = StyledText()
    var index = 0
    while index < source.count {
      let scalar = source[index]
      if scalar == "{", let end = source[index...].firstIndex(of: "}") {
        apply(source[(index + 1)..<end], to: &state)
        index = end + 1
        continue
      }
      let next = index + 1 < source.count ? source[index + 1] : nil
      var output = scalar
      var length = 1
      if scalar == "\\", let next, "Nnh".unicodeScalars.contains(next) {
        output = next == "h" ? "\u{A0}" : "\n"
        length = 2
      }
      if !state.isDrawing { result.append(output, state.style) }
      index += length
    }
    return result.markup
  }

  private struct State {
    var style: TextStyle
    var name: String
    var isDrawing = false
  }

  private func apply(_ block: ArraySlice<Unicode.Scalar>, to state: inout State) {
    var index = block.startIndex
    while let slash = block[index...].firstIndex(of: "\\") {
      var end = slash + 1
      var depth = 0
      while end < block.endIndex, depth > 0 || block[end] != "\\" {
        if block[end] == "(" { depth += 1 }
        if block[end] == ")" { depth -= 1 }
        end += 1
      }
      let command = String(String.UnicodeScalarView(block[(slash + 1)..<end]))
        .trimmingCharacters(in: .whitespaces)
      apply(command, to: &state)
      index = end
    }
  }

  private func apply(_ command: String, to state: inout State) {
    guard let letter = command.first else { return }
    let value = command.dropFirst()
    if letter == "r" {
      let name = contains(String(value)) ? String(value) : state.name
      state.style = isItalic(name) ? .italic : []
      return
    }
    guard value.allSatisfy({ $0.isASCII && $0.isNumber }) else { return }
    let number = Int(value) ?? 0
    func set(_ style: TextStyle, _ isOn: Bool) {
      if isOn { state.style.insert(style) } else { state.style.remove(style) }
    }
    switch letter {
    case "p": state.isDrawing = number > 0
    case "i":
      set(.italic, value.isEmpty ? isItalic(state.name) : number > 0)
    case "u": set(.underline, number > 0)
    case "b": set(.bold, number == 1 || number >= 600)
    default: break
    }
  }
}

enum SubtitleTimeline {
  static func flatten(_ cues: [Cue]) -> [Cue] {
    let sorted = cues.enumerated()
      .filter { $0.element.end > $0.element.start && !$0.element.text.isEmpty }
      .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
      .map(\.element)
    let edges = Set(sorted.flatMap { [$0.start, $0.end] }).sorted()
    var result: [Cue] = []
    var active: [Cue] = []
    var next = 0
    for (start, end) in zip(edges, edges.dropFirst()) {
      active.removeAll { $0.end <= start }
      while next < sorted.count, sorted[next].start <= start {
        active.append(sorted[next])
        next += 1
      }
      guard !active.isEmpty else { continue }
      var seen = Set<String>()
      let text = active.map(\.text).filter { seen.insert($0).inserted }.joined(separator: "\n")
      if active.count > 1, let last = result.last, last.end == start, last.text == text {
        result[result.count - 1].end = end
      } else {
        result.append(Cue(start: start, end: end, text: text))
      }
    }
    return result
  }

  static func srt(_ cues: [Cue]) -> String {
    var output = ""
    for (index, cue) in cues.enumerated() {
      output += "\(index + 1)\n\(timestamp(cue.start)) --> \(timestamp(cue.end))\n\(cue.text)\n\n"
    }
    return output
  }

  static func timestamp(_ milliseconds: Int) -> String {
    func pad(_ value: Int, _ width: Int) -> String {
      let digits = String(value)
      return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
    let seconds = milliseconds / 1000
    return pad(seconds / 3600, 2) + ":" + pad(seconds / 60 % 60, 2) + ":" + pad(seconds % 60, 2)
      + "," + pad(milliseconds % 1000, 3)
  }
}

enum SubtitleReader {
  private static let payloadLimit = 32 << 20

  static func payload(
    _ frame: MatroskaFrame, _ track: MatroskaTrack, _ file: ReadableFile
  ) throws -> [UInt8] {
    guard frame.size <= payloadLimit else { throw QuickMP4Error("A subtitle is too large.") }
    var bytes = try file.read(at: frame.offset, count: frame.size)
    for encoding in track.encodings {
      switch encoding {
      case .strippedHeader(let header): bytes = header + bytes
      case .zlib: bytes = try inflate(bytes)
      case .unsupported: throw QuickMP4Error("A subtitle is encrypted or packed.")
      }
    }
    return bytes
  }

  static func settings(_ track: MatroskaTrack) throws -> [UInt8] {
    let isPacked = track.privateData.first == 0x78 && track.encodings.contains(.zlib)
    return isPacked ? try inflate(track.privateData) : track.privateData
  }

  private static func inflate(_ bytes: [UInt8]) throws -> [UInt8] {
    guard bytes.count > 2 else { return [] }
    var output: [UInt8] = []
    let filter = try OutputFilter(.decompress, using: .zlib) { data in
      guard let data else { return }
      output += data
      if output.count > payloadLimit { throw QuickMP4Error("A subtitle is too large.") }
    }
    try filter.write(bytes.dropFirst(2))
    try filter.finalize()
    return output
  }

  static func cues(
    _ track: MatroskaTrack, _ matroska: MatroskaFile, _ file: ReadableFile, start: Int
  ) throws -> [Cue] {
    let frames = (matroska.frames[track.number] ?? []).filter { $0.duration > 0 }
    let texts = decode(try frames.map { try payload($0, track, file) })
    let isASS = track.codec.hasPrefix("S_TEXT/ASS") || track.codec.hasPrefix("S_TEXT/SSA")
    let isOldWebVTT = track.codec.hasPrefix("D_WEBVTT")
    let styles = ASSStyles(header: isASS ? String(decoding: track.privateData, as: UTF8.self) : "")
    return zip(frames, texts).compactMap { frame, text in
      let begin = matroska.milliseconds(frame.time) - start
      let end = matroska.milliseconds(frame.time + frame.duration) - start
      let clean: String
      if isASS {
        clean = styles.clean(event: text)
      } else if isOldWebVTT {
        let lines = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
        clean = SubtitleCleaner.markup(lines.count == 3 ? String(lines[2]) : text)
      } else {
        clean = SubtitleCleaner.markup(text)
      }
      guard !clean.isEmpty, end > max(0, begin) else { return nil }
      return Cue(start: max(0, begin), end: end, text: clean)
    }
  }

  static func decode(_ payloads: [[UInt8]]) -> [String] {
    if let encoding = utf16Encoding(payloads) {
      return payloads.map { bytes in
        let text = String(bytes: bytes, encoding: encoding) ?? ""
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
      }
    }
    let unicode = payloads.map { String(validating: $0, as: UTF8.self) }
    if unicode.allSatisfy({ $0 != nil }) { return unicode.compactMap { $0 } }
    return payloads.map { bytes in
      String(bytes: bytes, encoding: .windowsCP1252)
        ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }
  }

  private static func utf16Encoding(_ payloads: [[UInt8]]) -> String.Encoding? {
    var even = 0
    var odd = 0
    var total = 0
    for bytes in payloads.prefix(200) {
      let body = bytes.reversed().drop { $0 == 0 }
      total += body.count
      for (index, byte) in bytes.prefix(body.count).enumerated() where byte == 0 {
        if index.isMultiple(of: 2) { even += 1 } else { odd += 1 }
      }
    }
    guard (even + odd) * 4 > total else {
      switch payloads.first?.prefix(2) {
      case [0xFF, 0xFE]: return .utf16LittleEndian
      case [0xFE, 0xFF]: return .utf16BigEndian
      default: return nil
      }
    }
    return odd >= even ? .utf16LittleEndian : .utf16BigEndian
  }
}

enum LanguageDetector {
  private static let unreliable: Set<NLLanguage> = [
    .indonesian, .croatian, .bulgarian, .finnish, .czech,
  ]

  static func language(of cues: [Cue]) -> String? {
    guard let found = recognize(cues, constraints: []), !unreliable.contains(found) else {
      return nil
    }
    return found.rawValue
  }

  static func chineseScript(of cues: [Cue]) -> String? {
    recognize(cues, constraints: [.simplifiedChinese, .traditionalChinese])?.rawValue
  }

  private static func recognize(_ cues: [Cue], constraints: [NLLanguage]) -> NLLanguage? {
    let recognizer = NLLanguageRecognizer()
    recognizer.languageConstraints = constraints
    let step = max(1, cues.count / 300)
    let sample = stride(from: 0, to: cues.count, by: step).map { cues[$0].text }
    let plain = sample.joined(separator: "\n")
      .replacing("<i>", with: "").replacing("</i>", with: "")
      .replacing("<b>", with: "").replacing("</b>", with: "")
    guard plain.contains(where: \.isLetter) else { return nil }
    recognizer.processString(plain)
    let language = recognizer.dominantLanguage
    return language == .undetermined ? nil : language
  }
}
