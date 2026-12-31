import Foundation

struct Disposition: Equatable, Sendable {
  var isDefault = false
  var isForced = false
  var isHearingImpaired = false
  var isVisualImpaired = false
  var isCommentary = false
  var isOriginal = false
}

struct TrackTags: Equatable, Sendable {
  var language: String?
  var title: String?
  var frameCount: Int?
  var statisticsApp: String?
}

struct VideoStream: Equatable, Sendable {
  var index: Int
  var trackID: Int?
  var codec: String
  var codecTag: String
  var width: Int
  var height: Int
  var reorderedFrames: Int
  var usesQuarterPixelMotion: Bool
  var isFullRange: Bool
  var hidesSecondEye: Bool
  var dolbyVisionProfile: Int?
  var dolbyVisionLevel: Int?
  var hasOnlyDolbyColors = false
  var transfer: String?
  var startTime: Double?
  var tags: TrackTags
}

struct AudioStream: Equatable, Sendable {
  var index: Int
  var trackID: Int?
  var codec: String
  var codecTag: String
  var profile: String
  var channels: Int
  var layout: String?
  var sampleRate: Int
  var sampleFormat: String?
  var startTime: Double?
  var duration: Double?
  var disposition: Disposition
  var tags: TrackTags
}

struct SubtitleStream: Equatable, Sendable {
  var index: Int
  var trackID: Int?
  var codec: String
  var codecTag: String
  var disposition: Disposition
  var tags: TrackTags
}

struct Chapter: Equatable, Sendable {
  var start: Int
  var title: String
}

enum Container: Equatable, Sendable {
  case matroska
  case mp4
  case other(String)
}

struct MediaInfo: Sendable {
  var container: Container
  var majorBrand: String?
  var duration: Double
  var startTime: Double
  var isDiscontinuous: Bool
  var video: VideoStream?
  var extraVideoCount: Int
  var audio: [AudioStream]
  var subtitles: [SubtitleStream]
  var trackKinds: [String]
  var chapters: [Chapter]

  func startOfMappedTracks(_ audio: [AudioStream]) -> Double {
    guard isDiscontinuous else { return startTime }
    let starts = [video?.startTime].compactMap { $0 } + audio.compactMap(\.startTime)
    return starts.min() ?? startTime
  }
}

enum Probe {
  static func read(_ url: URL, tools: Tools) async throws -> MediaInfo {
    let path = url.path(percentEncoded: false)
    let result = try await ToolProcess.run(
      tools.ffprobe,
      ["-v", "error", "-show_format", "-show_streams", "-show_chapters", "-of", "json", path],
      timeout: 60)
    guard result.status == 0 else {
      throw QuickMP4Error("This file is empty, damaged, or not a video.")
    }
    return try decode(result.output)
  }

  static func decode(_ json: [UInt8]) throws -> MediaInfo {
    let raw: RawOutput
    do {
      raw = try JSONDecoder().decode(RawOutput.self, from: Data(json))
    } catch {
      throw QuickMP4Error("ffprobe gave an answer that QuickMP4 can't read.")
    }
    let streams = raw.streams ?? []
    let names = raw.format?.format_name ?? ""
    let container: Container =
      if names.contains("matroska") {
        .matroska
      } else if names.contains("mp4") {
        .mp4
      } else {
        .other(names)
      }
    let videos = streams.filter { $0.codec_type == "video" && !$0.isCoverArt }
    return MediaInfo(
      container: container,
      majorBrand: raw.format?.tags?["major_brand"],
      duration: raw.format?.duration.flatMap(Double.init) ?? 0,
      startTime: raw.format?.start_time.flatMap(Double.init) ?? 0,
      isDiscontinuous: ["mpegts", "mpeg"].contains(names),
      video: videos.first.map(video),
      extraVideoCount: max(0, videos.count - 1),
      audio: streams.filter { $0.codec_type == "audio" }.map(audio),
      subtitles: streams.filter { $0.codec_type == "subtitle" }.map(subtitle),
      trackKinds: streams.filter { !$0.isAttachment }.map { $0.codec_type ?? "" },
      chapters: (raw.chapters ?? []).map { chapter in
        Chapter(
          start: Int(((Double(chapter.start_time ?? "") ?? 0) * 1000).rounded()),
          title: chapter.tags?["title"] ?? "")
      })
  }

  private static func video(_ raw: RawStream) -> VideoStream {
    VideoStream(
      index: raw.index, trackID: raw.trackID, codec: raw.codec_name ?? "unknown",
      codecTag: raw.codec_tag_string ?? "", width: raw.width ?? 0, height: raw.height ?? 0,
      reorderedFrames: raw.has_b_frames ?? 0,
      usesQuarterPixelMotion: raw.quarter_sample == "true",
      isFullRange: raw.color_range == "pc",
      hidesSecondEye: raw.codec_name == "h264"
        && raw.side_data_list?.contains { $0.type == "frame alternate" } == true,
      dolbyVisionProfile: raw.side_data_list?.compactMap(\.dv_profile).first,
      dolbyVisionLevel: raw.side_data_list?.compactMap(\.dv_level).first,
      hasOnlyDolbyColors: raw.side_data_list?.contains { $0.dv_bl_signal_compatibility_id == 0 }
        == true,
      transfer: raw.color_transfer, startTime: raw.start_time.flatMap(Double.init),
      tags: raw.trackTags)
  }

  private static func audio(_ raw: RawStream) -> AudioStream {
    AudioStream(
      index: raw.index, trackID: raw.trackID, codec: raw.codec_name ?? "unknown",
      codecTag: raw.codec_tag_string ?? "", profile: raw.profile ?? "",
      channels: raw.channels ?? 0, layout: raw.channel_layout,
      sampleRate: raw.sample_rate.flatMap { Int($0) } ?? 0, sampleFormat: raw.sample_fmt,
      startTime: raw.start_time.flatMap(Double.init), duration: raw.duration.flatMap(Double.init),
      disposition: raw.trackDisposition, tags: raw.trackTags)
  }

  private static func subtitle(_ raw: RawStream) -> SubtitleStream {
    SubtitleStream(
      index: raw.index, trackID: raw.trackID, codec: raw.codec_name ?? "unknown",
      codecTag: raw.codec_tag_string ?? "", disposition: raw.trackDisposition,
      tags: raw.trackTags)
  }
}

private struct RawOutput: Decodable {
  var streams: [RawStream]?
  var format: RawFormat?
  var chapters: [RawChapter]?
}

private struct RawFormat: Decodable {
  var format_name: String?
  var start_time: String?
  var duration: String?
  var tags: [String: String]?
}

private struct RawChapter: Decodable {
  var start_time: String?
  var tags: [String: String]?
}

private struct RawSideData: Decodable {
  var type: String?
  var dv_profile: Int?
  var dv_level: Int?
  var dv_bl_signal_compatibility_id: Int?
}

private struct RawStream: Decodable {
  var index: Int
  var id: String?
  var codec_name: String?
  var codec_type: String?
  var codec_tag_string: String?
  var profile: String?
  var width: Int?
  var height: Int?
  var has_b_frames: Int?
  var quarter_sample: String?
  var color_range: String?
  var color_transfer: String?
  var channels: Int?
  var channel_layout: String?
  var sample_rate: String?
  var sample_fmt: String?
  var start_time: String?
  var duration: String?
  var nb_frames: String?
  var disposition: [String: Int]?
  var tags: [String: String]?
  var side_data_list: [RawSideData]?

  var isAttachment: Bool {
    codec_type == "attachment" || disposition?["attached_pic"] == 1
  }

  var isCoverArt: Bool {
    let codec = codec_name ?? ""
    if disposition?["attached_pic"] == 1 || CodecRules.isCoverArt(codec) { return true }
    return codec == "mjpeg" && (nb_frames == "1" || trackTags.frameCount == 1)
  }

  var trackID: Int? {
    guard let id, id.hasPrefix("0x") else { return nil }
    return Int(id.dropFirst(2), radix: 16)
  }

  var trackDisposition: Disposition {
    func flag(_ name: String) -> Bool { disposition?[name] == 1 }
    return Disposition(
      isDefault: flag("default"), isForced: flag("forced"),
      isHearingImpaired: flag("hearing_impaired") || flag("captions"),
      isVisualImpaired: flag("visual_impaired") || flag("descriptions"),
      isCommentary: flag("comment"), isOriginal: flag("original"))
  }

  var trackTags: TrackTags {
    let all = tags ?? [:]
    func statistic(_ name: String) -> String? {
      all[name] ?? all.first { $0.key.hasPrefix(name + "-") }?.value
    }
    let generic = ["VideoHandler", "SoundHandler", "SubtitleHandler", "Core Media"]
    let handler = all["handler_name"].flatMap { name in
      generic.contains { name.hasPrefix($0) } ? nil : name
    }
    return TrackTags(
      language: all["language"].flatMap { $0 == "und" ? nil : $0 },
      title: all["title"] ?? all["name"] ?? handler,
      frameCount: statistic("NUMBER_OF_FRAMES").flatMap { Int($0) },
      statisticsApp: statistic("_STATISTICS_WRITING_APP"))
  }
}
