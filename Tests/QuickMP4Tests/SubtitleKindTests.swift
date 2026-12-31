import Foundation
import Testing

@testable import QuickMP4Core

struct SubtitleKindTests {
  static let film = [
    "Come out of there, Solo!", "Right here, waiting for you.", "Have you now?",
    "You disappoint me, my boy.", "Why did you fry poor Greedo?", "Come see me yourself.",
    "I can't make exceptions.", "What if everyone dropped their cargo?",
  ]
  static let foreign = [0, 2, 3, 6]
  static let talk = [
    "Lucas: We shot this scene first", "and then we had no time left.",
    "Lucas: The studio was running late", "so I cut the whole thing.",
  ]

  static func cues(_ lines: [String], every step: Int = 3000, from start: Int = 1000) -> [Cue] {
    lines.enumerated().map { index, line in
      Cue(start: start + index * step, end: start + index * step + 2000, text: line)
    }
  }

  static func kinds(_ tracks: [(language: String, title: String?, cues: [Cue])]) -> [String] {
    var roles = tracks.map { track in
      var stream = SubtitleRole()
      stream.language = LanguageTag(track.language)
      stream.isForced = TitleReader.isForced(track.title)
      stream.isHearingImpaired = TitleReader.isHearingImpaired(track.title)
      stream.isCommentary = TitleReader.isCommentary(track.title)
      return stream
    }
    SubtitleKinds.describe(&roles, tracks.map(\.cues))
    return roles.map { role in
      if role.isCommentary { return "commentary" }
      if role.isHearingImpaired { return "SDH" }
      if role.isForeignOnly { return "foreign" }
      return role.isForced ? "forced" : ""
    }
  }

  static var foreignOnly: [Cue] { foreign.map { cues(film)[$0] } }

  static var deaf: [Cue] {
    cues(
      film.enumerated().map { index, line in
        index % 2 == 0 ? "[SPEAKING HUTTESE]\n\(line)" : line
      })
  }

  @Test func recognisesEveryKind() {
    let kinds = Self.kinds([
      ("eng", nil, Self.cues(Self.film)), ("eng", nil, Self.deaf),
      ("eng", nil, Self.foreignOnly), ("eng", nil, Self.cues(Self.talk, every: 5000)),
      ("eng", nil, Self.cues(Self.film)),
    ])
    #expect(kinds == ["", "SDH", "foreign", "commentary", ""])
  }

  @Test func trustsTitlesFirst() {
    let kinds = Self.kinds([
      ("eng", nil, Self.cues(Self.film)), ("eng", "Forced", Self.deaf),
      ("eng", "SDH", Self.foreignOnly), ("eng", "Commentary", Self.foreignOnly),
    ])
    #expect(kinds == ["", "forced", "SDH", "commentary"])
  }

  @Test func ignoresCredits() {
    let credit = Cue(start: 60_000, end: 62_000, text: "Subtitles: Mario Perez")
    let kinds = Self.kinds([
      ("spa", nil, Self.cues(Self.film)), ("spa", nil, [credit]),
      ("spa", nil, Self.cues(["Something else", "entirely new here"]) + [credit]),
    ])
    #expect(kinds == ["", "", ""])
  }

  @Test func needsAnotherTrackToCompare() {
    #expect(Self.kinds([("eng", nil, Self.cues(Self.talk))]) == [""])
    #expect(Self.kinds([("eng", nil, Self.foreignOnly)]) == [""])
    #expect(
      Self.kinds([("eng", nil, Self.cues(Self.film)), ("deu", nil, Self.foreignOnly)])
        == ["", ""])
    #expect(Self.kinds([("eng", nil, Self.cues(Self.film)), ("eng", nil, [])]) == ["", ""])
  }

  @Test func usesSpeakersFromOtherLanguages() {
    var lines = Self.foreignOnly
    lines.insert(Cue(start: 1100, end: 3000, text: "Lucas"), at: 1)
    let kinds = Self.kinds([
      ("deu", nil, Self.cues(Self.film.map { "Wort " + $0 })),
      ("deu", nil, Self.cues(Self.talk, every: 5000)), ("eng", nil, Self.cues(Self.film)),
      ("eng", nil, lines), ("eng", nil, Self.foreignOnly),
    ])
    #expect(kinds == ["", "commentary", "", "commentary", "foreign"])
  }

  @Test func writesTheKindInTheLabel() async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    var inputs: [String] = []
    for (index, cues) in [Self.cues(Self.film), Self.foreignOnly, Self.deaf].enumerated() {
      let url = folder.file("\(index).srt")
      try Data(SubtitleTimeline.srt(cues).utf8).write(to: url)
      inputs += ["-i", url.path(percentEncoded: false)]
    }
    try await Fixture.make(
      source,
      Fixture.video + inputs + [
        "-map", "0:v", "-map", "1", "-map", "2", "-map", "3", "-metadata:s:s", "language=eng",
        "-c:s", "srt",
      ] + Fixture.h264)
    let result = try await convert(source)
    let tracks = result.labels("sbtl")
    #expect(tracks.count == 3)
    let label = try MP4Box.parse(tracks[1].require("udta").data)
    #expect(label.first { $0.type == "name" }?.data == Array("English Forced".utf8))
  }
}
