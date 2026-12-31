import Foundation

struct SubtitleKinds {
  private struct Mention {
    var name: String
    var time: Int
  }

  private struct Line {
    var start: Int
    var end: Int
    var words: [String]
  }

  private struct Track {
    var lines: [Line] = []
    var soundNotes = 0
    var speakers: [Mention] = []
    var loneWords: [Mention] = []
    var wordCount = 0

    init(_ cues: [Cue]) {
      for cue in cues {
        var words: [String] = []
        var hasNote = false
        for row in SubtitleKinds.plain(cue.text).split(whereSeparator: \.isNewline) {
          let text = String(row)
          hasNote = hasNote || text.contains(SubtitleKinds.soundNote)
          if let name = text.firstMatch(of: SubtitleKinds.speaker)?.output.1 {
            speakers.append(
              Mention(name: TitleReader.words(String(name)).joined(separator: " "), time: cue.start)
            )
          }
          let spoken = TitleReader.words(text.replacing(SubtitleKinds.soundNote, with: " "))
          if spoken.count == 1 { loneWords.append(Mention(name: spoken[0], time: cue.start)) }
          words += spoken
        }
        if hasNote { soundNotes += 1 }
        guard !words.isEmpty else { continue }
        lines.append(Line(start: cue.start, end: cue.end, words: words))
        wordCount += words.count
      }
    }

    var hasSoundNotes: Bool {
      soundNotes >= SubtitleKinds.fewestNotes
        && Double(soundNotes) >= SubtitleKinds.leastNotes * Double(max(lines.count, soundNotes))
    }

    var namesSpeakers: Bool {
      Dictionary(grouping: speakers, by: \.name).values.contains { $0.count > 1 }
    }

    func isPart(of other: Track) -> Bool {
      share(in: other) >= SubtitleKinds.sameText
    }

    func names(_ people: [Mention]) -> Bool {
      loneWords.contains { word in
        people.contains {
          $0.name == word.name && abs($0.time - word.time) <= SubtitleKinds.slack
        }
      }
    }

    func share(in other: Track) -> Double {
      guard wordCount > 0 else { return 0 }
      var found = 0
      var first = 0
      for line in lines {
        while first < other.lines.count,
          other.lines[first].end + SubtitleKinds.slack < line.start
        {
          first += 1
        }
        var nearby: Set<String> = []
        var index = first
        while index < other.lines.count,
          other.lines[index].start <= line.end + SubtitleKinds.slack
        {
          nearby.formUnion(other.lines[index].words)
          index += 1
        }
        found += line.words.count { nearby.contains($0) }
      }
      return Double(found) / Double(wordCount)
    }

    func count(in span: ClosedRange<Int>) -> Int {
      lines.count { span.contains($0.start) }
    }
  }

  private static var soundNote: Regex<Substring> {
    /\[[^\[\]|]*\p{L}[^\[\]|]*[\]|]|^[\s\-–]*\([^()]*\p{L}[^()]*\)/
  }
  private static var speaker: Regex<(Substring, Substring)> {
    /^[\s\-–]*(\p{Lu}\p{Ll}+(?: \p{Lu}[\p{L}.]*){0,2}):(?:\s|$)/
  }
  private static let slack = 500
  private static let sameText = 0.9
  private static let otherText = 0.65
  private static let fewestNotes = 3
  private static let leastNotes = 0.04
  private static let mostForced = 0.75

  static func plain(_ text: String) -> String {
    text.replacing(/<[^>]*>/, with: "")
  }

  static func describe(_ roles: inout [SubtitleRole], _ cues: [[Cue]?]) {
    let tracks = cues.map { $0.map(Track.init) }
    let open = roles.indices.filter { index in
      let role = roles[index]
      return tracks[index] != nil && !role.isForced && !role.isCommentary && !role.isSigns
        && !role.isHearingImpaired
    }
    func rivals(_ index: Int) -> [Int] {
      roles.indices.filter {
        $0 != index && tracks[$0] != nil && roles[$0].language != nil
          && roles[$0].language?.base == roles[index].language?.base
      }
    }
    var speakers: [Mention] = []
    for index in open {
      guard let track = tracks[index] else { continue }
      if track.hasSoundNotes {
        roles[index].isHearingImpaired = true
        continue
      }
      let films = rivals(index).filter { !roles[$0].isForced && !roles[$0].isCommentary }
        .compactMap { tracks[$0] }.filter { !$0.namesSpeakers && !$0.isPart(of: track) }
      if track.namesSpeakers, !films.isEmpty,
        films.allSatisfy({ track.share(in: $0) <= otherText })
      {
        roles[index].isCommentary = true
        speakers += track.speakers
      }
    }
    for index in open where !roles[index].isCommentary && !roles[index].isHearingImpaired {
      guard let track = tracks[index], track.names(speakers) else { continue }
      let films = rivals(index).filter { !roles[$0].isForced && !roles[$0].isCommentary }
        .compactMap { tracks[$0] }.filter { !$0.isPart(of: track) }
      if !films.isEmpty, films.allSatisfy({ !$0.names(speakers) }) {
        roles[index].isCommentary = true
      }
    }
    for index in open where !roles[index].isCommentary && !roles[index].isHearingImpaired {
      guard let track = tracks[index], track.lines.count > 1, let first = track.lines.first,
        let last = track.lines.last, first.start < last.start
      else { continue }
      roles[index].isForeignOnly = rivals(index).contains { other in
        guard let whole = tracks[other], !roles[other].isCommentary, !roles[other].isForced else {
          return false
        }
        let part = Double(track.lines.count)
        return part <= mostForced * Double(whole.count(in: first.start...last.start))
          && track.share(in: whole) >= sameText
      }
    }
  }
}
