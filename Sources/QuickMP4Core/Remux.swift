import Foundation
import VideoToolbox

struct ConversionOptions: Equatable, Sendable {
  var overwrite = false
  var allowDamaged = false
  var skipPictureSubtitles = false
  var usesOnlyFFmpeg = ProcessInfo.processInfo.environment["QUICKMP4_ENGINE"] == "ffmpeg"
}

struct ConversionContext: Sendable {
  var tools: Tools
  var options: ConversionOptions
  var log: RunLog
}

enum ConversionStage: Equatable, Sendable {
  case reading
  case readingSubtitles(track: Int, count: Int)
  case converting
  case checking
}

struct ConversionProgress: Equatable, Sendable {
  var stage: ConversionStage
  var fraction: Double
  var speed: Double?
}

struct ConversionReport: Equatable, Sendable {
  var destination: URL
  var engine: Engine
  var bytesWritten: Int
  var notes: [String]
}

enum Engine: Equatable, Sendable {
  case instant
  case ffmpeg(reason: String)
}

struct PlannedAudio: Sendable {
  var stream: AudioStream
  var action: AudioAction
  var role: AudioRole
}

struct PlannedSubtitle: Sendable {
  enum Method: Sendable {
    case copy
    case text([Cue]?)
    case pictures
  }

  var stream: SubtitleStream
  var method: Method
  var role: SubtitleRole
}

struct OmittedTrack: Equatable, Sendable {
  var name: String
  var reason: String
}

struct ConversionPlan: Sendable {
  var source: URL
  var destination: URL
  var info: MediaInfo
  var matroska: MatroskaFile?
  var matroskaTracks: [Int: MatroskaTrack] = [:]
  var video: VideoStream
  var videoTag: String?
  var videoFilter: String?
  var audio: [PlannedAudio] = []
  var subtitles: [PlannedSubtitle] = []
  var omitted: [OmittedTrack] = []
  var chapters = ChapterReader.Result()
  var engine: Engine
  var start = 0
  var bytesNeeded = 0
  var notes: [String] = []

  var sourceSize: Int { matroska?.actualSize ?? 0 }
}

enum ConversionPlanner {
  static func plan(
    _ source: URL, to destination: URL, _ context: ConversionContext
  ) async throws -> ConversionPlan {
    let isMatroska = try isMatroska(source)
    async let probed = Probe.read(source, tools: context.tools)
    async let scanned = isMatroska ? MatroskaScanner.scan(source) : nil
    let info = try await probed
    let matroska = try await scanned
    guard let video = info.video else { throw QuickMP4Error("This file has no video.") }
    let hasAV1 =
      video.codec != "av1" || VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
    guard case .copy(let tag, let filter) = CodecRules.video(video, hasAV1Decoder: hasAV1) else {
      if case .reject(let reason) = CodecRules.video(video, hasAV1Decoder: hasAV1) {
        throw QuickMP4Error(reason)
      }
      throw QuickMP4Error("This video can't be converted.")
    }
    var plan = ConversionPlan(
      source: source, destination: destination, info: info, matroska: matroska, video: video,
      videoTag: tag, videoFilter: filter, engine: .ffmpeg(reason: ""))
    if let matroska { plan.matroskaTracks = matchTracks(info, matroska) }
    try checkDamage(&plan, context.options)
    try planAudio(&plan)
    plan.engine = .ffmpeg(reason: "")
    plan.start = Int(
      (info.startOfMappedTracks(plan.audio.map(\.stream)) * 1000).rounded())
    try planSubtitles(&plan, context.options)
    plan.chapters = ChapterReader.read(info, matroska, start: plan.start)
    if plan.chapters.isOrdered {
      plan.notes.append("This file asks players to jump between chapters. It will play straight.")
    }
    if info.extraVideoCount > 0 {
      plan.notes.append("Only the first of \(info.extraVideoCount + 1) videos is kept.")
    }
    plan.bytesNeeded = try bytesNeeded(plan)
    return plan
  }

  private static func isMatroska(_ url: URL) throws -> Bool {
    let file = try ReadableFile(url)
    guard file.size > 0 else { throw QuickMP4Error("This file is empty.") }
    return try file.read(at: 0, upTo: 4) == [0x1A, 0x45, 0xDF, 0xA3]
  }

  private static func matchTracks(
    _ info: MediaInfo, _ matroska: MatroskaFile
  ) -> [Int: MatroskaTrack] {
    let tracks = matroska.tracks.filter { $0.streamKind != nil && !$0.codec.isEmpty }
    guard tracks.map(\.streamKind) == info.trackKinds.map(Optional.some) else { return [:] }
    return Dictionary(uniqueKeysWithValues: tracks.enumerated().map { ($0.offset, $0.element) })
  }

  private static func checkDamage(
    _ plan: inout ConversionPlan, _ options: ConversionOptions
  ) throws {
    guard let matroska = plan.matroska, let message = damage(plan, matroska) else { return }
    guard options.allowDamaged else { throw QuickMP4Error(message) }
    plan.notes.append(message)
  }

  private static func damage(_ plan: ConversionPlan, _ matroska: MatroskaFile) -> String? {
    if matroska.isIncomplete {
      let have = matroska.actualSize.formatted(.byteCount(style: .file))
      let total = matroska.declaredSize.formatted(.byteCount(style: .file))
      return "This file is incomplete. Only \(have) of \(total) is here."
    }
    let streams =
      [(plan.video.index, plan.video.tags, "video frames")]
      + plan.info.audio.map { ($0.index, $0.tags, "audio frames") }
      + plan.info.subtitles.map { ($0.index, $0.tags, "subtitles") }
    for (index, tags, name) in streams {
      guard let track = plan.matroskaTracks[index], let total = tags.frameCount,
        tags.statisticsApp == matroska.writingApp
      else { continue }
      let missing = total - (matroska.frames[track.number]?.count ?? 0)
      if missing > 0 {
        return "This file is damaged. \(missing.formatted()) of \(total.formatted()) \(name) "
          + "are missing."
      }
    }
    return matroska.hasBrokenStructure
      ? "This file is damaged. Parts of it can't be read." : nil
  }

  private static func planAudio(_ plan: inout ConversionPlan) throws {
    for stream in plan.info.audio {
      let name = Describe.audio(stream)
      if let matroska = plan.matroska, let track = plan.matroskaTracks[stream.index],
        matroska.frames[track.number]?.isEmpty ?? true
      {
        plan.omitted.append(OmittedTrack(name: name, reason: "it is empty"))
        continue
      }
      let action = CodecRules.audio(stream)
      if action == .unreadable || stream.channels == 0 {
        plan.omitted.append(OmittedTrack(name: name, reason: "FFmpeg can't read it"))
        continue
      }
      if case .flac = action,
        let objects = ["Atmos", "DTS:X"].first(where: { stream.profile.contains($0) })
      {
        plan.notes.append("\(name): every channel is kept, but not the \(objects) objects.")
      }
      let language = plan.matroskaTracks[stream.index]?.language ?? stream.tags.language
      plan.audio.append(
        PlannedAudio(
          stream: stream, action: action,
          role: AudioRole(stream, language: LanguageTag(language))))
    }
    if plan.audio.isEmpty, plan.omitted.contains(where: { $0.reason != "it is empty" }) {
      throw QuickMP4Error("FFmpeg can't read this file's audio.")
    }
  }

  private static func planSubtitles(
    _ plan: inout ConversionPlan, _ options: ConversionOptions
  ) throws {
    let file = try ReadableFile(plan.source)
    for stream in plan.info.subtitles {
      try Task.checkCancellation()
      let track = plan.matroskaTracks[stream.index]
      let language = LanguageTag(track?.language ?? stream.tags.language)
      let name = Describe.subtitle(stream, language: language)
      let isPicture = stream.codec == "hdmv_pgs_subtitle"
      var role = SubtitleRole(stream, language: language, isPicture: isPicture)
      func omit(_ reason: String) { plan.omitted.append(OmittedTrack(name: name, reason: reason)) }
      if let track, let matroska = plan.matroska, matroska.isIntact,
        matroska.frames[track.number]?.isEmpty ?? true
      {
        omit("it is empty")
        continue
      }
      if stream.codec == "mov_text" {
        plan.subtitles.append(PlannedSubtitle(stream: stream, method: .copy, role: role))
      } else if isPicture {
        if options.skipPictureSubtitles {
          omit("picture subtitles are turned off")
        } else {
          omit("picture subtitles aren't supported yet")
        }
      } else if CodecRules.isText(stream.codec) {
        var cues: [Cue]?
        if let track, let matroska = plan.matroska, matroska.isIntact {
          let read = SubtitleTimeline.flatten(
            try SubtitleReader.cues(track, matroska, file, start: plan.start))
          guard !read.isEmpty else {
            omit("it has no text")
            continue
          }
          role.detectLanguage(from: read)
          cues = read
        }
        plan.subtitles.append(PlannedSubtitle(stream: stream, method: .text(cues), role: role))
      } else {
        omit("\(CodecRules.subtitleName(stream.codec)) subtitles can't be converted to text")
      }
    }
  }

  private static func bytesNeeded(_ plan: ConversionPlan) throws -> Int {
    let size = try ReadableFile(plan.source).size
    let converted = plan.audio.reduce(0.0) { total, track in
      guard case .flac = track.action else { return total }
      let duration = track.stream.duration ?? plan.info.duration
      let channels = min(8, track.stream.channels)
      return total + duration * Double(track.stream.sampleRate * channels * 3) / 2
    }
    return size + Int(converted) + (1 << 20)
  }
}

extension SubtitleRole {
  mutating func detectLanguage(from cues: [Cue]) {
    if language == nil {
      language = LanguageTag(LanguageDetector.language(of: cues))
    } else if language?.identifier == "zh" {
      language = LanguageTag(LanguageDetector.chineseScript(of: cues)) ?? language
    }
  }
}

enum Describe {
  static func audio(_ stream: AudioStream) -> String {
    let parts = [
      LanguageTag(stream.tags.language)?.displayName,
      CodecRules.audioName(stream.codec, profile: stream.profile) + " "
        + CodecRules.channelName(stream),
    ]
    return parts.compactMap { $0 }.joined(separator: ", ")
  }

  static func subtitle(_ stream: SubtitleStream, language: LanguageTag?) -> String {
    [language?.displayName, CodecRules.subtitleName(stream.codec)].compactMap { $0 }
      .joined(separator: ", ")
  }
}

struct Workspace: Sendable {
  let folder: URL
  private static let prefix = ".quickmp4-"

  init(nextTo destination: URL) throws {
    let parent = destination.deletingLastPathComponent()
    Workspace.removeAbandoned(in: parent)
    let random = String(UInt32.random(in: .min ... .max), radix: 36)
    folder = parent.appending(
      path: "\(Workspace.prefix)\(getpid())-\(random)", directoryHint: .isDirectory)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    } catch {
      throw QuickMP4Error(
        "Can't save in \(parent.path(percentEncoded: false)). \(error.localizedDescription)")
    }
  }

  func file(_ name: String) -> URL { folder.appending(path: name) }

  func remove() { try? FileManager.default.removeItem(at: folder) }

  static func removeAbandoned(in parent: URL) {
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: parent.path(percentEncoded: false)))
      ?? []
    for name in names where name.hasPrefix(prefix) {
      let parts = name.dropFirst(prefix.count).split(separator: "-")
      guard parts.count == 2, let owner = Int32(parts[0]), owner > 0,
        !POSIX.processExists(owner)
      else { continue }
      try? FileManager.default.removeItem(at: parent.appending(path: name))
    }
  }
}

enum Converter {
  typealias ProgressHandler = @Sendable (ConversionProgress) -> Void

  static func convert(
    _ plan: ConversionPlan, _ context: ConversionContext, onProgress: @escaping ProgressHandler
  ) async throws -> ConversionReport {
    let folder = plan.destination.deletingLastPathComponent()
    let volume = try POSIX.volume(of: folder.path(percentEncoded: false))
    guard volume.freeBytes > plan.bytesNeeded else {
      let needed = plan.bytesNeeded.formatted(.byteCount(style: .file))
      let free = volume.freeBytes.formatted(.byteCount(style: .file))
      throw QuickMP4Error("Not enough space. This file needs \(needed), and \(free) is free.")
    }
    if volume.format == "msdos", plan.bytesNeeded >= 1 << 32 {
      throw QuickMP4Error("This disk uses FAT32, which can't hold files over 4 GB.")
    }
    var plan = plan
    let workspace = try Workspace(nextTo: plan.destination)
    defer { workspace.remove() }
    let output = workspace.file("output.mp4")
    onProgress(ConversionProgress(stage: .reading, fraction: 0))
    let subtitles = try await prepareSubtitles(&plan, workspace, context, onProgress)
    let chapters = try prepareChapters(plan, workspace)
    try await runFFmpeg(plan, subtitles, chapters, output, context, onProgress)
    onProgress(ConversionProgress(stage: .checking, fraction: 1))
    try await finalize(plan, output, workspace, context)
    try await Validator.check(
      output, audioNames: plan.audio.map { CodecRules.audioName($0.stream.codec) })
    try Task.checkCancellation()
    let source = plan.source.path(percentEncoded: false)
    try POSIX.resetAttributes(output.path(percentEncoded: false), quarantineFrom: source)
    let size = try ReadableFile(output).size
    try POSIX.publish(
      output.path(percentEncoded: false), to: plan.destination.path(percentEncoded: false),
      overwrite: context.options.overwrite)
    return ConversionReport(
      destination: plan.destination, engine: plan.engine, bytesWritten: size, notes: plan.notes)
  }

  private static func prepareSubtitles(
    _ plan: inout ConversionPlan, _ workspace: Workspace, _ context: ConversionContext,
    _ onProgress: @escaping ProgressHandler
  ) async throws -> [FFmpegJob.Subtitle] {
    let extracted = try await extractSubtitles(plan, workspace, context)
    var files: [FFmpegJob.Subtitle] = []
    var kept: [PlannedSubtitle] = []
    for (index, planned) in plan.subtitles.enumerated() {
      try Task.checkCancellation()
      var subtitle = planned
      var cues: [Cue] = []
      switch subtitle.method {
      case .copy:
        files.append(.copy(streamIndex: subtitle.stream.index))
        kept.append(subtitle)
        continue
      case .text(let known?):
        cues = known
      case .text(nil):
        if let (track, matroska, file) = extracted?.track(subtitle.stream.index) {
          cues = SubtitleTimeline.flatten(
            try SubtitleReader.cues(track, matroska, file, start: plan.start))
          subtitle.role.detectLanguage(from: cues)
        }
      case .pictures:
        break
      }
      guard !cues.isEmpty else {
        plan.omitted.append(
          OmittedTrack(
            name: Describe.subtitle(subtitle.stream, language: subtitle.role.language),
            reason: "it has no text"))
        continue
      }
      let url = workspace.file("subtitle-\(index).srt")
      try Data(SubtitleTimeline.srt(cues).utf8).write(to: url)
      files.append(.file(url))
      kept.append(subtitle)
    }
    plan.subtitles = kept
    return files
  }

  private struct ExtractedSubtitles {
    let file: ReadableFile
    let matroska: MatroskaFile
    let positions: [Int: Int]

    func track(_ stream: Int) -> (MatroskaTrack, MatroskaFile, ReadableFile)? {
      guard let position = positions[stream], matroska.tracks.indices.contains(position) else {
        return nil
      }
      return (matroska.tracks[position], matroska, file)
    }
  }

  private static func extractSubtitles(
    _ plan: ConversionPlan, _ workspace: Workspace, _ context: ConversionContext
  ) async throws -> ExtractedSubtitles? {
    if let matroska = plan.matroska, matroska.isIntact, !plan.matroskaTracks.isEmpty { return nil }
    let streams = plan.subtitles.filter { subtitle in
      if case .copy = subtitle.method { return false }
      return true
    }.map(\.stream.index)
    guard !streams.isEmpty else { return nil }
    let url = workspace.file("subtitles.mkv")
    let result = try await ToolProcess.run(
      context.tools.ffmpeg,
      ["-v", "error", "-nostdin", "-copyts", "-i", plan.source.path(percentEncoded: false)]
        + streams.flatMap { ["-map", "0:\($0)"] }
        + ["-c", "copy", "-f", "matroska", "-y", url.path(percentEncoded: false)])
    guard result.status == 0 else { throw FFmpegJob.failure(result.errors) }
    return ExtractedSubtitles(
      file: try ReadableFile(url), matroska: try await MatroskaScanner.scan(url),
      positions: Dictionary(uniqueKeysWithValues: streams.enumerated().map { ($1, $0) }))
  }

  private static func prepareChapters(
    _ plan: ConversionPlan, _ workspace: Workspace
  ) throws -> URL? {
    guard !plan.chapters.chapters.isEmpty else { return nil }
    let url = workspace.file("chapters.txt")
    let duration = Int((plan.info.duration * 1000).rounded()) - plan.start
    try Data(ChapterFile.text(plan.chapters.chapters, duration: duration).utf8).write(to: url)
    return url
  }

  private static func usesInlineSettings(_ plan: ConversionPlan) -> Bool {
    if case .other = plan.info.container { return ["hevc", "h264"].contains(plan.video.codec) }
    return false
  }

  private static func runFFmpeg(
    _ plan: ConversionPlan, _ subtitles: [FFmpegJob.Subtitle], _ chapters: URL?, _ output: URL,
    _ context: ConversionContext, _ onProgress: @escaping ProgressHandler
  ) async throws {
    let inline = ["hvc1": "hev1", "dvh1": "dvhe", "avc1": "avc3"]
    let tag = usesInlineSettings(plan) ? plan.videoTag.flatMap { inline[$0] } : plan.videoTag
    let job = FFmpegJob(
      source: plan.source, duration: nil, videoIndex: plan.video.index, videoTag: tag,
      videoFilter: plan.videoFilter,
      audio: plan.audio.map { FFmpegJob.Audio(stream: $0.stream, action: $0.action) },
      subtitles: subtitles, chapters: chapters, output: output)
    let messages = try await job.run(
      context.tools, log: context.log, totalDuration: plan.info.duration
    ) { progress in
      onProgress(
        ConversionProgress(
          stage: .converting, fraction: progress.fraction, speed: progress.speed))
    }
    if messages.contains("File ended prematurely"), !context.options.allowDamaged {
      throw QuickMP4Error("This file is incomplete. Its end is missing.")
    }
  }

  private static func finalize(
    _ plan: ConversionPlan, _ output: URL, _ workspace: Workspace, _ context: ConversionContext
  ) async throws {
    guard var moov = try MP4Finalizer.readIndex(ReadableFile(output)) else {
      throw QuickMP4Error("The new file has no index.")
    }
    try checkFrameCounts(plan, moov, context.options)
    if usesInlineSettings(plan), let tag = plan.videoTag,
      let position = moov.children.firstIndex(where: { $0.handler == "vide" })
    {
      try MP4Finalizer.updateSampleEntries(&moov.children[position]) { $0.type = FourCC(tag) }
    }
    if let codec = JoinedVideo.Codec(rawValue: plan.video.codec), let tag = plan.videoTag {
      let count = try await JoinedVideo(
        codec: codec, tag: tag, tools: context.tools, workspace: workspace.folder
      ).repair(output, &moov)
      if count > 1 { context.log.write("Joined video with \(count) different settings") }
    }
    let labels =
      [TrackLabel(kind: .video)] + Labeler.audio(plan.audio.map(\.role))
      + Labeler.subtitles(plan.subtitles.map(\.role))
    let index = IndexPlan(
      labels: labels, trackIDs: nil, audioCodecs: plan.audio.map { copiedCodec($0) },
      chapterLanguage: plan.chapters.language, locationMetadata: try locationMetadata(plan))
    try MP4Finalizer.apply(index, to: &moov)
    let finished = moov
    try MP4Finalizer.rewriteIndex(of: output) { $0 = finished }
  }

  private static func copiedCodec(_ track: PlannedAudio) -> String {
    track.action == .copy ? track.stream.codec : "flac"
  }

  private static func locationMetadata(_ plan: ConversionPlan) throws -> MP4Box? {
    guard plan.info.container == .mp4 else { return nil }
    return try MP4Finalizer.readIndex(ReadableFile(plan.source))?.first("meta")
  }

  private static func checkFrameCounts(
    _ plan: ConversionPlan, _ moov: MP4Box, _ options: ConversionOptions
  ) throws {
    guard let matroska = plan.matroska, !options.allowDamaged else { return }
    let tracks = moov.children.filter { $0.handler == "vide" || $0.handler == "soun" }
    let copied = [plan.video.index] + plan.audio.map(\.stream.index)
    for (position, (track, stream)) in zip(tracks, copied).enumerated() {
      if position > 0, plan.audio[position - 1].action != .copy { continue }
      if position > 0, CodecRules.isPCM(plan.audio[position - 1].stream.codec) { continue }
      guard let source = plan.matroskaTracks[stream] else { continue }
      let expected = matroska.frames[source.number]?.count ?? 0
      let written = try SampleTable.count(track)
      if written < expected {
        throw QuickMP4Error(
          "This file is damaged. FFmpeg couldn't read \((expected - written).formatted()) of "
            + "\(expected.formatted()) frames.")
      }
    }
  }
}
