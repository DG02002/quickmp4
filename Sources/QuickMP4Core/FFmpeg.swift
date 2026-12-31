import Foundation
import Synchronization

struct FFmpegJob: Sendable {
  enum Subtitle: Sendable {
    case file(URL)
    case copy(streamIndex: Int)
  }

  struct Audio: Sendable {
    var stream: AudioStream
    var action: AudioAction
  }

  var source: URL
  var duration: Double?
  var videoIndex: Int
  var fillsMissingTimes: Bool
  var videoTag: String?
  var videoFilter: String?
  var audio: [Audio]
  var subtitles: [Subtitle]
  var chapters: URL?
  var output: URL

  var arguments: [String] {
    var list = [
      "-hide_banner", "-nostdin", "-loglevel", "info", "-nostats", "-progress", "pipe:1",
    ]
    if let duration { list += ["-t", String(duration)] }
    if fillsMissingTimes { list += ["-fflags", "+genpts"] }
    list += ["-i", source.path(percentEncoded: false)]
    var inputCount = 1
    var maps = ["-map", "0:\(videoIndex)"]
    for track in audio { maps += ["-map", "0:\(track.stream.index)"] }
    for subtitle in subtitles {
      switch subtitle {
      case .file(let url):
        list += ["-i", url.path(percentEncoded: false)]
        maps += ["-map", "\(inputCount):0"]
        inputCount += 1
      case .copy(let index):
        maps += ["-map", "0:\(index)"]
      }
    }
    if let chapters {
      list += ["-f", "ffmetadata", "-i", chapters.path(percentEncoded: false)]
      maps += ["-map_chapters", String(inputCount)]
    } else {
      maps += ["-map_chapters", "-1"]
    }
    list += maps + ["-map_metadata", "0", "-dn", "-c", "copy", "-copyinkf:v"]
    if let videoTag { list += ["-tag:v", videoTag] }
    if let videoFilter { list += ["-bsf:v", videoFilter] }
    for (index, track) in audio.enumerated() {
      guard case .flac(let downmix) = track.action else { continue }
      let isShallow = ["s16", "s16p", "u8", "u8p"].contains(track.stream.sampleFormat ?? "")
      list += ["-c:a:\(index)", "flac", "-sample_fmt:a:\(index)", isShallow ? "s16" : "s32"]
      list += ["-frame_size:a:\(index)", "4096"]
      if downmix { list += ["-filter:a:\(index)", "aformat=channel_layouts=7.1"] }
    }
    for (index, subtitle) in subtitles.enumerated() {
      if case .file = subtitle { list += ["-c:s:\(index)", "mov_text"] }
    }
    return list + [
      "-movie_timescale", "1000", "-write_tmcd", "0", "-brand", "mp42", "-strict", "unofficial",
      "-y",
      output.path(percentEncoded: false),
    ]
  }

  func run(
    _ tools: Tools, log: RunLog, totalDuration: Double,
    onProgress: @escaping @Sendable (FFmpegProgress) -> Void
  ) async throws -> String {
    log.write("ffmpeg " + arguments.map(FFmpegJob.quoted).joined(separator: " "))
    let parser = Mutex(FFmpegProgressParser(duration: totalDuration))
    let result = try await ToolProcess.run(tools.ffmpeg, arguments) { text in
      if let progress = parser.withLock({ $0.consume(text) }) { onProgress(progress) }
    }
    log.write(result.errors)
    guard result.status == 0 else { throw FFmpegJob.failure(result.errors) }
    return result.errors
  }

  static func failure(_ log: String) -> QuickMP4Error {
    if log.contains("No space left on device") {
      return QuickMP4Error("The disk filled up. Nothing was saved.")
    }
    let lines = log.split(separator: "\n").map(String.init)
    let noise = ["Conversion failed!", "Error opening output files", "Exiting"]
    let last = lines.last { line in
      line.localizedCaseInsensitiveContains("error")
        || line.localizedCaseInsensitiveContains("invalid")
        || line.localizedCaseInsensitiveContains("not supported")
    }
    let detail = last ?? lines.last { line in !noise.contains { line.hasPrefix($0) } } ?? ""
    return QuickMP4Error("FFmpeg couldn't convert this file. \(detail)")
  }

  private static func quoted(_ argument: String) -> String {
    let safe = argument.allSatisfy {
      $0.isLetter || $0.isNumber || "-_./:=,+".contains($0)
    }
    return safe && !argument.isEmpty ? argument : "'" + argument.replacing("'", with: "'\\''") + "'"
  }
}

struct FFmpegProgress: Equatable, Sendable {
  var fraction: Double
  var speed: Double?
}

struct FFmpegProgressParser {
  let duration: Double
  private var partial = ""
  private var fraction = 0.0
  private var speed: Double?

  init(duration: Double) {
    self.duration = duration
  }

  mutating func consume(_ text: String) -> FFmpegProgress? {
    partial += text
    var isUpdated = false
    while let end = partial.firstIndex(where: \.isNewline) {
      let line = partial[..<end]
      let parts = line.split(separator: "=", maxSplits: 1)
      if parts.count == 2 {
        let value = parts[1].trimmingCharacters(in: .whitespaces)
        switch parts[0] {
        case "out_time_us":
          if let time = Double(value), duration > 0 {
            fraction = max(fraction, min(1, time / 1_000_000 / duration))
          }
        case "speed":
          speed = Double(value.replacing("x", with: ""))
        case "progress":
          if value == "end" { fraction = 1 }
          isUpdated = true
        default:
          break
        }
      }
      partial.removeSubrange(...end)
    }
    return isUpdated ? FFmpegProgress(fraction: fraction, speed: speed) : nil
  }
}

enum ChapterFile {
  static func text(_ chapters: [Chapter], duration: Int) -> String {
    var output = ";FFMETADATA1\n"
    for (index, chapter) in chapters.enumerated() {
      let next = index + 1 < chapters.count ? chapters[index + 1].start : duration
      output += "[CHAPTER]\nTIMEBASE=1/1000\nSTART=\(chapter.start)\n"
      output += "END=\(max(chapter.start + 1, next))\ntitle=\(escaped(chapter.title))\n"
    }
    return output
  }

  private static func escaped(_ title: String) -> String {
    title.reduce(into: "") { result, character in
      if "=;#\\".contains(character) { result.append("\\") }
      result.append(character.isNewline ? " " : character)
    }
  }
}

enum ChapterReader {
  struct Result: Equatable, Sendable {
    var chapters: [Chapter] = []
    var language: LanguageTag?
    var isOrdered = false
  }

  static func read(_ info: MediaInfo, _ matroska: MatroskaFile?, start: Int) -> Result {
    let end = Int((info.duration * 1000).rounded())
    guard let matroska else {
      let chapters = info.chapters.filter { $0.start < end }
      return Result(chapters: named(chapters, start: start))
    }
    let preferred = LanguageTag(Locale.preferredLanguages.first)?.base ?? "en"
    var language: LanguageTag?
    let chapters = matroska.chapters.entries.filter { $0.start < end }.map { entry in
      let chosen =
        entry.names.first { LanguageTag($0.language)?.base == preferred } ?? entry.names.first
      if language == nil, let chosen { language = LanguageTag(chosen.language) }
      return Chapter(start: entry.start, title: chosen?.text ?? "")
    }
    return Result(
      chapters: named(chapters, start: start), language: language,
      isOrdered: matroska.chapters.isOrdered)
  }

  private static func named(_ chapters: [Chapter], start: Int) -> [Chapter] {
    var result: [Chapter] = []
    for chapter in chapters.sorted(by: { $0.start < $1.start }) {
      let time = max(0, chapter.start - start)
      if result.last?.start == time { continue }
      let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
      result.append(
        Chapter(start: time, title: title.isEmpty ? "Chapter \(result.count + 1)" : title))
    }
    return result
  }
}
