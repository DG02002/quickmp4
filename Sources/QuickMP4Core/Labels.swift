import Foundation

struct LanguageTag: Hashable, Sendable {
  let identifier: String

  private static let bibliographic = [
    "alb": "sq", "arm": "hy", "baq": "eu", "bur": "my", "chi": "zh", "cze": "cs", "dut": "nl",
    "fre": "fr", "geo": "ka", "ger": "de", "gre": "el", "ice": "is", "mac": "mk", "mao": "mi",
    "may": "ms", "per": "fa", "rum": "ro", "slo": "sk", "tib": "bo", "wel": "cy", "scr": "hr",
    "scc": "sr", "iw": "he", "in": "id", "ji": "yi",
  ]

  init?(_ source: String?) {
    guard let source else { return nil }
    let cleaned = source.replacing("_", with: "-").trimmingCharacters(in: .whitespaces)
    var parts = cleaned.split(separator: "-").map(String.init)
    guard let first = parts.first?.lowercased(), first.count >= 2, first.count <= 8,
      cleaned.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
      !["und", "mul", "mis", "zxx"].contains(first)
    else { return nil }
    let code = LanguageTag.bibliographic[first] ?? first
    parts[0] =
      Locale.LanguageCode(code).identifier(.alpha2)
      ?? Locale.Language(identifier: code)
      .minimalIdentifier
    identifier = parts.joined(separator: "-")
  }

  private var components: Locale.Language.Components {
    Locale.Language.Components(identifier: identifier)
  }

  var base: String { String(identifier.prefix { $0 != "-" }) }
  var script: String? { components.script?.identifier }
  var region: String? { components.region?.identifier }
  var isPlain: Bool { !identifier.contains("-") }

  var threeLetterCode: String {
    Locale.LanguageCode(base).identifier(.alpha3) ?? "und"
  }

  static var systemLocale: Locale {
    Locale(identifier: Locale.preferredLanguages.first ?? "en")
  }

  var displayName: String {
    LanguageTag.systemLocale.localizedString(forIdentifier: identifier) ?? identifier
  }

  var alternatives: [String] {
    let full = Locale.Language(identifier: identifier).maximalIdentifier
    let script = script ?? Locale.Language.Components(identifier: full).script?.identifier
    guard let script, script.count == 4 else { return [identifier] }
    let rest = region.map { "-" + $0 } ?? ""
    let title = script.prefix(1).uppercased() + script.dropFirst().lowercased()
    var spellings = [title, title.lowercased(), title.uppercased()]
    for mask in 1..<15 {
      let letters = title.lowercased().enumerated().map { index, letter in
        mask & (1 << index) == 0 ? String(letter) : letter.uppercased()
      }
      spellings.append(letters.joined())
    }
    var seen: Set<String> = [identifier]
    return [identifier]
      + spellings.map { "\(base)-\($0)\(rest)" }.filter { seen.insert($0).inserted }
  }

  func refined(by title: String?) -> LanguageTag {
    guard let title, isPlain else { return self }
    return RegionRules.tag(for: base, title: title).flatMap(LanguageTag.init) ?? self
  }
}

private struct RegionRules {
  let tag: String
  let words: [String]
  let codes: [String]

  static let all: [String: [RegionRules]] = [
    "hi": [RegionRules("hi-Latn", ["latin", "hinglish", "roman"])],
    "es": [
      RegionRules("es-419", ["latin", "latam", "latinoamerica", "mexic"], ["419"]),
      RegionRules(
        "es-ES", ["spain", "espana", "european", "castilian", "castellano", "iberian"]),
    ],
    "pt": [
      RegionRules("pt-BR", ["brazil", "brasil"]),
      RegionRules("pt-PT", ["portugal", "european"]),
    ],
    "zh": [
      RegionRules("zh-Hans", ["simplified", "hans", "简体", "简中", "簡體"]),
      RegionRules("zh-Hant", ["traditional", "hant", "繁體", "繁体", "繁中"]),
    ],
    "fr": [
      RegionRules("fr-CA", ["canad", "quebec"]),
      RegionRules("fr-FR", ["france", "european"]),
    ],
    "en": [
      RegionRules("en-GB", ["british"], ["uk"]),
      RegionRules("en-US", ["american"], ["us", "usa"]),
    ],
  ]

  init(_ tag: String, _ words: [String], _ codes: [String] = []) {
    self.tag = tag
    self.words = words
    self.codes = codes
  }

  static func tag(for language: String, title: String) -> String? {
    let folded = TitleReader.fold(title)
    let words = TitleReader.words(title)
    return all[language]?.first { rule in
      rule.words.contains { folded.contains($0) } || rule.codes.contains { words.contains($0) }
    }?.tag
  }
}

enum TitleReader {
  private static let negations: Set<String> = ["non", "not", "no", "without"]

  static func fold(_ title: String) -> String {
    title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
  }

  static func words(_ title: String) -> [String] {
    fold(title).split { !$0.isLetter && !$0.isNumber }.map(String.init)
  }

  static func mentions(_ title: String?, _ phrases: [String]) -> Bool {
    guard let title else { return false }
    let words = words(title)
    return phrases.contains { phrase in
      let wanted = phrase.split(separator: " ").map(String.init)
      return words.indices.contains { start in
        guard words[start...].starts(with: wanted) else { return false }
        return start == 0 || !negations.contains(words[start - 1])
      }
    }
  }

  static func isForced(_ title: String?) -> Bool {
    mentions(title, ["forced"])
  }

  static func isHearingImpaired(_ title: String?) -> Bool {
    mentions(
      title,
      ["sdh", "cc", "hearing impaired", "hard of hearing", "closed captions", "closed caption"])
  }

  static func isAudioDescription(_ title: String?) -> Bool {
    mentions(
      title,
      [
        "audio description", "audio descriptive", "descriptive audio", "descriptive",
        "described video", "visually impaired", "visual impaired", "ad", "dvs",
      ])
  }

  static func isCommentary(_ title: String?) -> Bool {
    mentions(title, ["commentary", "commentaries", "comentario", "comentarios", "commentaire"])
  }

  static func isSignsAndSongs(_ title: String?) -> Bool {
    mentions(title, ["signs", "songs", "signs songs"])
  }
}

struct TrackLabel: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case video
    case audio
    case subtitle
  }

  var kind: Kind
  var language: LanguageTag?
  var extendedLanguage: String?
  var name: String?
  var isEnabled = true
  var isForced = false
  var isHearingImpaired = false
  var isAudioDescription = false
  var isOriginal = false
  var forcedPartner: Int?
}

struct SubtitleRole: Equatable, Sendable {
  var language: LanguageTag?
  var isDefault = false
  var isForced = false
  var isNamedForced = false
  var isHearingImpaired = false
  var isCommentary = false
  var isSigns = false
  var isForeignOnly = false
  var pictureFormat: String?

  init() {}

  init(_ stream: SubtitleStream, language: LanguageTag?, pictureFormat: String?) {
    let title = stream.tags.title
    self.language = language?.refined(by: title)
    self.pictureFormat = pictureFormat
    isDefault = stream.disposition.isDefault
    isNamedForced = TitleReader.isForced(title)
    isForced = stream.disposition.isForced || isNamedForced
    isHearingImpaired =
      stream.disposition.isHearingImpaired || TitleReader.isHearingImpaired(title)
    isCommentary = stream.disposition.isCommentary || TitleReader.isCommentary(title)
    isSigns = !isForced && TitleReader.isSignsAndSongs(title)
  }
}

struct AudioRole: Equatable, Sendable {
  var language: LanguageTag?
  var isDefault = false
  var isCommentary = false
  var isAudioDescription = false
  var isOriginal = false
  var channels = ""

  init() {}

  init(_ stream: AudioStream, language: LanguageTag?) {
    let title = stream.tags.title
    self.language = language?.refined(by: title)
    isDefault = stream.disposition.isDefault
    isCommentary = stream.disposition.isCommentary || TitleReader.isCommentary(title)
    isAudioDescription =
      stream.disposition.isVisualImpaired || TitleReader.isAudioDescription(title)
    isOriginal = stream.disposition.isOriginal
    channels = CodecRules.channelName(stream)
  }
}

enum Labeler {
  static func audio(_ roles: [AudioRole]) -> [TrackLabel] {
    let enabled = roles.firstIndex { $0.isDefault } ?? 0
    let details = roles.map { role -> String? in
      if role.isCommentary { return "Commentary" }
      if role.isAudioDescription { return nil }
      let rivals = roles.filter {
        $0.language == role.language && !$0.isCommentary && !$0.isAudioDescription
      }
      return Set(rivals.map(\.channels)).count > 1 ? role.channels : nil
    }
    let names = numbered(
      zip(roles, details).map { role, detail in
        Entry(
          language: role.language, detail: detail,
          key: role.isAudioDescription && !role.isCommentary ? "AD" : "",
          isMenuItem: true)
      })
    return roles.indices.map { index in
      let role = roles[index]
      return TrackLabel(
        kind: .audio, language: role.language, extendedLanguage: role.language?.identifier,
        name: names[index], isEnabled: index == enabled,
        isAudioDescription: role.isAudioDescription, isOriginal: role.isOriginal)
    }
  }

  static func subtitles(_ planned: [SubtitleRole], audio: [AudioRole]) -> [TrackLabel] {
    let roles = planned.map { reachable($0, planned, audio) }
    let ordered = roles.indices.filter { roles[$0].isDefault && !roles[$0].isForced }
    let enabled =
      ordered.first { roles[$0].pictureFormat == nil } ?? ordered.first
      ?? roles.indices.first { roles[$0].isDefault }
    let names = numbered(
      roles.map { role in
        var parts: [String] = []
        if role.isSigns { parts.append("Signs & Songs") }
        if role.isCommentary { parts.append("Commentary") }
        if role.isForeignOnly { parts.append("Forced") }
        if let format = role.pictureFormat { parts.append(format) }
        return Entry(
          language: role.language, detail: parts.isEmpty ? nil : parts.joined(separator: " "),
          key: role.isHearingImpaired ? "SDH" : "", isMenuItem: !role.isForced)
      })
    var used = Set<String>()
    return roles.indices.map { index in
      let role = roles[index]
      var tag = role.language?.identifier
      if !role.isForced, let language = role.language {
        tag = language.alternatives.first { !used.contains($0) } ?? language.identifier
        tag.map { _ = used.insert($0) }
      }
      return TrackLabel(
        kind: .subtitle, language: role.language, extendedLanguage: tag, name: names[index],
        isEnabled: index == enabled, isForced: role.isForced,
        isHearingImpaired: role.isHearingImpaired,
        forcedPartner: role.isForced ? nil : partner(of: role, in: roles))
    }
  }

  private static func reachable(
    _ role: SubtitleRole, _ roles: [SubtitleRole], _ audio: [AudioRole]
  ) -> SubtitleRole {
    let language = role.language?.base
    let isShownByMacOS =
      language != nil && !audio.isEmpty
      && audio.allSatisfy { $0.isCommentary || $0.language?.base == language }
    let hasMenuItem = roles.contains {
      !$0.isForced && !$0.isCommentary && !$0.isSigns && $0.language?.base == language
    }
    guard role.isForced, !isShownByMacOS, !hasMenuItem else { return role }
    var role = role
    role.isForced = false
    role.isForeignOnly = role.isNamedForced
    return role
  }

  private static func partner(of role: SubtitleRole, in roles: [SubtitleRole]) -> Int? {
    let forced = roles.indices.filter { roles[$0].isForced && roles[$0].language != nil }
    return forced.first { roles[$0].language == role.language }
      ?? forced.first { index in
        guard let candidate = roles[index].language, let language = role.language else {
          return false
        }
        return candidate.base == language.base && (candidate.isPlain || language.isPlain)
      }
  }

  private struct Entry {
    var language: LanguageTag?
    var detail: String?
    var key: String
    var isMenuItem: Bool
  }

  private static func numbered(_ entries: [Entry]) -> [String?] {
    var seen: [String: Int] = [:]
    return entries.map { entry in
      guard entry.isMenuItem else { return nil }
      let language = entry.language?.displayName
      let identity = "\(language ?? "")|\(entry.detail ?? "")|\(entry.key)"
      let position = seen[identity, default: 0] + 1
      seen[identity] = position
      guard entry.detail != nil || position > 1 else { return nil }
      let number = position > 1 ? String(position) : nil
      return [language, entry.detail, number].compactMap { $0 }.joined(separator: " ")
    }
  }
}
