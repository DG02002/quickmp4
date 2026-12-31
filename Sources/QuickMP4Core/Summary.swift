import Foundation

enum Summary {
  static func text(_ plan: ConversionPlan) -> String {
    let details = ([method(plan)] + lines(plan)).map { "  " + $0 }
    let heading = "\(plan.source.lastPathComponent) → \(target(plan.source, plan.destination))"
    return ([heading] + details).joined(separator: "\n")
  }

  static func target(_ source: URL, _ destination: URL) -> String {
    destination.deletingLastPathComponent() == source.deletingLastPathComponent()
      ? destination.lastPathComponent : destination.path(percentEncoded: false)
  }

  static func method(_ plan: ConversionPlan) -> String {
    let space = plan.bytesNeeded.formatted(.byteCount(style: .file))
    switch plan.engine {
    case .instant: return "Instant, needs \(space)"
    case .ffmpeg(let reason):
      return "FFmpeg, because \(reason). Needs \(space)"
    }
  }

  static func short(_ plan: ConversionPlan) -> String {
    var parts = [video(plan.video)]
    if !plan.audio.isEmpty { parts.append("\(plan.audio.count) audio") }
    if !plan.subtitles.isEmpty {
      parts.append(plan.subtitles.count == 1 ? "1 subtitle" : "\(plan.subtitles.count) subtitles")
    }
    return parts.joined(separator: ", ")
  }

  static func lines(_ plan: ConversionPlan) -> [String] {
    var rows: [(kind: String, name: String, action: String)] = []
    rows.append(
      (
        "Video", video(plan.video),
        videoAction(plan)
      ))
    for track in plan.audio {
      let action =
        switch track.action {
        case .copy: "copy"
        case .flac(let isDownmixed): isDownmixed ? "convert to FLAC 7.1" : "convert to FLAC"
        case .unreadable: "leave out"
        }
      var name = Describe.audio(track.stream)
      if track.role.isCommentary { name += ", commentary" }
      if track.role.isAudioDescription { name += ", audio description" }
      rows.append(("Audio", name, action))
    }
    let labels = Labeler.subtitles(plan.subtitles.map(\.role), audio: plan.audio.map(\.role))
    for (track, label) in zip(plan.subtitles, labels) {
      let action =
        switch track.method {
        case .copy: "copy"
        case .text: "convert to text"
        case .pictures: "read pictures as text"
        }
      rows.append(("Subtitles", subtitle(track, label), action))
    }
    for track in plan.omitted { rows.append(("", track.name, "leave out, \(track.reason)")) }
    if !plan.chapters.chapters.isEmpty {
      rows.append(("Chapters", "\(plan.chapters.chapters.count)", "copy"))
    }
    let width = min(40, rows.map(\.name.count).max() ?? 0)
    return rows.map { row in
      pad(row.kind, 11) + pad(row.name, width + 2) + row.action
    } + plan.notes.map { "Note: \($0)" }
  }

  private static func videoAction(_ plan: ConversionPlan) -> String {
    switch plan.dolbyVision {
    case .keep: "copy"
    case .convert: "copy, change Dolby Vision to profile 8.1"
    case .remove: "copy as HDR10, without Dolby Vision"
    }
  }

  private static func pad(_ text: String, _ width: Int) -> String {
    text + String(repeating: " ", count: max(1, width - text.count))
  }

  private static func subtitle(_ track: PlannedSubtitle, _ label: TrackLabel) -> String {
    var name = label.name ?? label.language?.displayName ?? "Unknown language"
    if label.isHearingImpaired, !name.contains("SDH") { name += " SDH" }
    if label.isForced, !name.localizedCaseInsensitiveContains("forced") { name += " forced" }
    let codec = CodecRules.subtitleName(track.stream.codec)
    return name.replacing(" PGS", with: "") + ", " + codec
  }

  private static func video(_ stream: VideoStream) -> String {
    let size =
      switch max(stream.width, stream.height * 16 / 9) {
      case 3200...: "4K"
      case 2200...: "1440p"
      case 1800...: "1080p"
      case 1200...: "720p"
      default: "\(stream.height)p"
      }
    var parts = [CodecRules.videoName(stream.codec), size]
    if let profile = stream.dolbyVisionProfile {
      parts.append("Dolby Vision \(profile)")
    } else if stream.transfer == "smpte2084" {
      parts.append("HDR10")
    } else if stream.transfer == "arib-std-b67" {
      parts.append("HLG")
    }
    return parts.joined(separator: " ")
  }
}
