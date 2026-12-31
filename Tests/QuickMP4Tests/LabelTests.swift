import Foundation
import Testing

@testable import QuickMP4Core

struct LabelTests {
  @Test(arguments: [
    ("ger", "de", "deu"), ("eng", "en", "eng"), ("chi", "zh", "zho"), ("may", "ms", "msa"),
    ("pt-BR", "pt-BR", "por"), ("nob", "nb", "nob"), ("fil", "fil", "fil"), ("jpn", "ja", "jpn"),
    ("mac", "mk", "mkd"), ("slo", "sk", "slk"),
  ])
  func readsLanguages(_ code: String, _ identifier: String, _ threeLetters: String) {
    let tag = LanguageTag(code)
    #expect(tag?.identifier == identifier)
    #expect(tag?.threeLetterCode == threeLetters)
  }

  @Test(arguments: ["und", "", "mul", "zxx", "x", "%%%"])
  func rejectsUnknownLanguages(_ code: String) {
    #expect(LanguageTag(code) == nil)
  }

  @Test(arguments: [
    ("spa", "EspañolLatin American (Forced)", "es-419"), ("spa", "EspañolEuropean", "es-ES"),
    ("spa", "Español (España)", "es-ES"), ("spa", "Español (Latinoamérica)", "es-419"),
    ("spa", "Spanish 419", "es-419"), ("spa", "México", "es-419"), ("spa", "Castilian", "es-ES"),
    ("fre", "European", "fr-FR"), ("fre", "Français (Canada)", "fr-CA"),
    ("fre", "Français (France)", "fr-FR"), ("fre", "Québec", "fr-CA"),
    ("por", "Brazilian (SDH)", "pt-BR"), ("por", "European", "pt-PT"),
    ("por", "Português (Brasil)", "pt-BR"), ("por", "Português (Portugal)", "pt-PT"),
    ("chi", "中文（繁體）", "zh-Hant"), ("chi", "中文（简体）", "zh-Hans"),
    ("chi", "Simplified", "zh-Hans"), ("chi", "Traditional", "zh-Hant"),
    ("hin", "Latin (Forced)", "hi-Latn"), ("hin", "Hinglish", "hi-Latn"), ("hin", "Forced", "hi"),
    ("eng", "UK", "en-GB"), ("eng", "British", "en-GB"), ("eng", "US", "en-US"),
    ("eng", "Join us", "en-US"), ("eng", "Trust", "en"), ("est", "Estonia", "et"),
    ("eng", "ENG BD DDP 5.1 - 384K", "en"), ("jpn", "American", "ja"),
  ])
  func readsRegions(_ language: String, _ title: String, _ expected: String) {
    #expect(LanguageTag(language)?.refined(by: title).identifier == expected)
  }

  @Test(arguments: [
    ("Forced", true), ("EspañolEuropean (Forced)", true), ("Non-Forced", false),
    ("not forced", false), ("English", false), ("Reinforced", false), ("FORCED signs", true),
  ])
  func readsForcedTitles(_ title: String, _ expected: Bool) {
    #expect(TitleReader.isForced(title) == expected)
  }

  @Test(arguments: [
    ("SDH", true), ("English (SDH)", true), ("no SDH", false), ("CC", true),
    ("Hearing Impaired", true), ("Account", false),
  ])
  func readsHearingImpairedTitles(_ title: String, _ expected: Bool) {
    #expect(TitleReader.isHearingImpaired(title) == expected)
  }

  @Test func readsOtherTitles() {
    #expect(TitleReader.isCommentary("Director's Commentary"))
    #expect(TitleReader.isSignsAndSongs("Signs & Songs"))
    #expect(TitleReader.isAudioDescription("English Audio Description"))
    #expect(!TitleReader.isAudioDescription("Adventure"))
  }

  @Test func givesEverySubtitleItsOwnTag() {
    let english = LanguageTag("eng")
    var roles = [SubtitleRole](repeating: SubtitleRole(), count: 5)
    for index in roles.indices { roles[index].language = english }
    roles[1].isHearingImpaired = true
    roles[2].pictureFormat = "PGS"
    roles[3].pictureFormat = "PGS"
    roles[3].isHearingImpaired = true
    roles[4].isForced = true
    let labels = Labeler.subtitles(roles)
    #expect(labels.map(\.extendedLanguage) == ["en", "en-Latn", "en-latn", "en-LATN", "en"])
    #expect(labels.map(\.name) == [nil, nil, "English PGS", "English PGS", nil])
    #expect(labels.map(\.forcedPartner) == [4, 4, 4, 4, nil])
    #expect(labels.allSatisfy { !$0.isEnabled })
  }

  @Test func givesManyTracksDifferentTags() {
    var role = SubtitleRole()
    role.language = LanguageTag("es-419")
    let tags = Labeler.subtitles(Array(repeating: role, count: 12)).compactMap(\.extendedLanguage)
    #expect(Array(tags.prefix(3)) == ["es-419", "es-Latn-419", "es-latn-419"])
    #expect(Set(tags).count == 12)
    #expect(LanguageTag("zh-Hans")?.alternatives.prefix(3) == ["zh-Hans", "zh-hans", "zh-HANS"])
  }

  @Test func enablesTextBeforePictures() {
    var picture = SubtitleRole()
    picture.isDefault = true
    picture.pictureFormat = "PGS"
    var text = SubtitleRole()
    text.isDefault = true
    #expect(Labeler.subtitles([picture, text]).map(\.isEnabled) == [false, true])
    #expect(Labeler.subtitles([picture]).map(\.isEnabled) == [true])
  }

  @Test func linksForcedTracksByRegion() {
    func role(_ language: String, forced: Bool) -> SubtitleRole {
      var role = SubtitleRole()
      role.language = LanguageTag(language)
      role.isForced = forced
      return role
    }
    let labels = Labeler.subtitles([
      role("es-419", forced: true), role("es-419", forced: false), role("es-ES", forced: true),
      role("es-ES", forced: false), role("hi", forced: false), role("hi-Latn", forced: true),
      role("fr", forced: false),
    ])
    #expect(labels.map(\.forcedPartner) == [nil, 0, nil, 2, 5, nil, nil])
  }

  @Test func namesAudio() {
    func role(_ language: String, _ channels: String) -> AudioRole {
      var role = AudioRole()
      role.language = LanguageTag(language)
      role.channels = channels
      return role
    }
    var commentary = role("eng", "Stereo")
    commentary.isCommentary = true
    var second = role("jpn", "5.1")
    second.isDefault = true
    let labels = Labeler.audio([
      role("eng", "5.1"), role("eng", "Stereo"), second, commentary, role("fre", "5.1"),
      role("fre", "5.1"),
    ])
    #expect(
      labels.map(\.name) == [
        "English 5.1", "English Stereo", nil, "English Commentary", nil, "French 2",
      ])
    #expect(labels.map(\.isEnabled) == [false, false, true, false, false, false])
  }
}
