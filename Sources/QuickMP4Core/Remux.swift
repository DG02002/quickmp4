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
    case pictures(PictureLanguage)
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
  var dolbyVision = DolbyVisionAction.keep
  var audio: [PlannedAudio] = []
  var subtitles: [PlannedSubtitle] = []
  var omitted: [OmittedTrack] = []
  var chapters = ChapterReader.Result()
  var engine: Engine
  var start = 0
  var bytesNeeded = 0
  var notes: [String] = []

  var pictureCount: Int {
    subtitles.reduce(0) { total, subtitle in
      guard case .pictures = subtitle.method, let track = matroskaTracks[subtitle.stream.index]
      else { return total }
      let packets = matroska?.frames[track.number]?.count ?? 0
      return total + (subtitle.stream.codec == "dvd_subtitle" ? packets : packets / 2)
    }
  }
}

enum ConversionPlanner {
  static func plan(
    _ source: URL, to destination: URL, _ context: ConversionContext, obstacle: String? = nil,
    dolbyVisionObstacle: String? = nil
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
    if video.codec == "hevc", video.dolbyVisionProfile == 7 {
      if let dolbyVisionObstacle {
        plan.dolbyVision = .remove
        plan.videoFilter = CodecRules.hdr10Filter
        plan.notes.append("The video is saved as HDR10, because \(dolbyVisionObstacle).")
      } else {
        plan.dolbyVision = .convert(level: video.dolbyVisionLevel ?? 6)
      }
    }
    try checkDamage(&plan, context.options)
    try planAudio(&plan)
    let reason = try obstacle ?? instantObstacle(plan, context.options)
    plan.engine = reason.map { .ffmpeg(reason: $0) } ?? .instant
    if let matroska, plan.engine == .instant {
      plan.start = InstantMatroska.start(plan.video, plan.audio, matroska, plan.matroskaTracks)
    } else {
      plan.start = Int(
        (info.startOfMappedTracks(plan.audio.map(\.stream)) * 1000).rounded())
    }
    try planSubtitles(&plan, context.options)
    if matroska == nil, plan.engine == .instant, let reason = try InstantMP4.obstacle(plan) {
      plan.engine = .ffmpeg(reason: reason)
    }
    plan.chapters = ChapterReader.read(info, matroska, start: plan.start)
    if plan.chapters.isOrdered {
      plan.notes.append("This file asks players to jump between chapters. It will play straight.")
    }
    if video.hidesSecondEye {
      plan.notes.append("This 3D video plays in 2D, because macOS shows only one eye.")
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

  private static func instantObstacle(
    _ plan: ConversionPlan, _ options: ConversionOptions
  ) throws -> String? {
    if options.usesOnlyFFmpeg { return "it was asked for" }
    if case .other = plan.info.container { return "only MKV and MP4 files can be instant" }
    let converted = plan.audio.first { track in
      if case .flac = track.action { return true }
      return false
    }
    if let converted {
      let name = CodecRules.audioName(converted.stream.codec, profile: converted.stream.profile)
      return "the \(name) audio must be converted"
    }
    if plan.audio.contains(where: { CodecRules.isPCM($0.stream.codec) }) {
      return "the PCM audio must be rewritten"
    }
    if plan.dolbyVision == .remove { return "the Dolby Vision data must be removed" }
    let folder = plan.destination.deletingLastPathComponent().path(percentEncoded: false)
    let source = try POSIX.volume(of: plan.source.path(percentEncoded: false))
    let target = try POSIX.volume(of: folder)
    guard source.isAPFS, source.identifier == target.identifier else {
      return "the file is saved to another disk, or the disk isn't APFS"
    }
    guard let matroska = plan.matroska else { return nil }
    return InstantMatroska.obstacle(plan.video, plan.audio, matroska, plan.matroskaTracks)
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
    let message: String?
    if let matroska = plan.matroska {
      message = damage(plan, matroska)
    } else if plan.info.container == .mp4 {
      let boxes = try? TopLevelBox.list(ReadableFile(plan.source))
      message = boxes == nil ? "This file is incomplete. Its end is missing." : nil
    } else {
      message = nil
    }
    guard let message else { return }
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
      let isPicture = CodecRules.isPicture(stream.codec)
      var role = SubtitleRole(
        stream, language: language,
        pictureFormat: isPicture ? CodecRules.subtitleName(stream.codec) : nil)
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
        } else if let reader = PictureLanguage.find(role.language) {
          plan.subtitles.append(
            PlannedSubtitle(stream: stream, method: .pictures(reader), role: role))
        } else {
          let language = role.language?.displayName ?? "this language"
          omit("macOS can't read \(language) text in pictures")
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

  private static func bytesRewritten(_ plan: ConversionPlan) throws -> Int {
    guard case .convert = plan.dolbyVision else { return 0 }
    let blocksPerFrame = 2 * 4096
    if let matroska = plan.matroska, let track = plan.matroskaTracks[plan.video.index] {
      return blocksPerFrame * (matroska.frames[track.number]?.count ?? 0)
    }
    let video = try MP4Finalizer.readIndex(ReadableFile(plan.source))?.children.first {
      $0.handler == "vide"
    }
    return blocksPerFrame * (try video.map(SampleTable.count) ?? 0)
  }

  private static func bytesNeeded(_ plan: ConversionPlan) throws -> Int {
    if plan.engine == .instant {
      let frames = plan.matroska?.frames.values.reduce(0) { $0 + $1.count } ?? 0
      return (2 << 20) + 24 * frames + (try bytesRewritten(plan))
    }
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
  ) async throws -> (ConversionPlan, ConversionReport) {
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
    var bytesWritten: Int
    switch plan.engine {
    case .instant:
      do {
        bytesWritten = try await runInstant(plan, subtitles, chapters, output, workspace, context)
      } catch let failure as InstantUnavailable {
        context.log.write("Instant method not possible: \(failure.reason)")
        workspace.remove()
        let slower = try await ConversionPlanner.plan(
          plan.source, to: plan.destination, context, obstacle: failure.reason)
        return try await convert(slower, context, onProgress: onProgress)
      } catch let failure as DolbyVisionUnavailable {
        workspace.remove()
        return try await convertToHDR10(plan, failure, context, onProgress: onProgress)
      }
    case .ffmpeg(let reason):
      context.log.write("Using FFmpeg because \(reason)")
      let messages = try await job(plan, subtitles, chapters, output).run(
        context.tools, log: context.log, totalDuration: plan.info.duration
      ) { progress in
        onProgress(
          ConversionProgress(
            stage: .converting, fraction: progress.fraction, speed: progress.speed))
      }
      if messages.contains("File ended prematurely"), !context.options.allowDamaged {
        throw QuickMP4Error("This file is incomplete. Its end is missing.")
      }
      do {
        try await finalizeFFmpeg(plan, output, workspace, context)
      } catch let failure as DolbyVisionUnavailable {
        workspace.remove()
        return try await convertToHDR10(plan, failure, context, onProgress: onProgress)
      }
      bytesWritten = try ReadableFile(output).size
    }
    onProgress(ConversionProgress(stage: .checking, fraction: 1))
    do {
      let isComplete = try await Validator.check(
        output, audioNames: plan.audio.map { CodecRules.audioName($0.stream.codec) },
        allowDamaged: context.options.allowDamaged)
      if !isComplete { plan.notes.append("macOS can't play some parts of this video.") }
    } catch let failure as QuickMP4Error where plan.engine == .instant {
      context.log.write("The instant result doesn't play: \(failure.message)")
      workspace.remove()
      let slower = try await ConversionPlanner.plan(
        plan.source, to: plan.destination, context, obstacle: "the instant result didn't play")
      return try await convert(slower, context, onProgress: onProgress)
    } catch let failure as QuickMP4Error where plan.dolbyVision != .keep {
      guard case .convert = plan.dolbyVision else { throw failure }
      context.log.write("The Dolby Vision result doesn't play: \(failure.message)")
      workspace.remove()
      return try await convertToHDR10(
        plan, DolbyVisionUnavailable("macOS can't play its Dolby Vision data"), context,
        onProgress: onProgress)
    }
    try Task.checkCancellation()
    let source = plan.source.resolvingSymlinksInPath().path(percentEncoded: false)
    try POSIX.resetAttributes(output.path(percentEncoded: false), quarantineFrom: source)
    try POSIX.publish(
      output.path(percentEncoded: false), to: plan.destination.path(percentEncoded: false),
      overwrite: context.options.overwrite)
    let report = ConversionReport(
      destination: plan.destination, engine: plan.engine, bytesWritten: bytesWritten,
      notes: plan.notes)
    return (plan, report)
  }

  private static func convertToHDR10(
    _ plan: ConversionPlan, _ failure: DolbyVisionUnavailable, _ context: ConversionContext,
    onProgress: @escaping ProgressHandler
  ) async throws -> (ConversionPlan, ConversionReport) {
    context.log.write("Dolby Vision not possible: \(failure.reason)")
    let plain = try await ConversionPlanner.plan(
      plan.source, to: plan.destination, context, dolbyVisionObstacle: failure.reason)
    return try await convert(plain, context, onProgress: onProgress)
  }

  private static func prepareSubtitles(
    _ plan: inout ConversionPlan, _ workspace: Workspace, _ context: ConversionContext,
    _ onProgress: @escaping ProgressHandler
  ) async throws -> [FFmpegJob.Subtitle] {
    let extracted = try await extractSubtitles(plan, workspace, context)
    let pictureCount = plan.subtitles.count {
      if case .pictures = $0.method { return true }
      return false
    }
    var pictureTrack = 0
    var files: [FFmpegJob.Subtitle] = []
    var kept: [PlannedSubtitle] = []
    var texts: [[Cue]?] = []
    for (index, planned) in plan.subtitles.enumerated() {
      try Task.checkCancellation()
      var subtitle = planned
      var cues: [Cue] = []
      switch subtitle.method {
      case .copy:
        files.append(.copy(streamIndex: subtitle.stream.index))
        kept.append(subtitle)
        texts.append(nil)
        continue
      case .text(let known?):
        cues = known
      case .text(nil):
        if let (track, matroska, file) = extracted?.track(subtitle.stream.index) {
          cues = SubtitleTimeline.flatten(
            try SubtitleReader.cues(track, matroska, file, start: plan.start))
          subtitle.role.detectLanguage(from: cues)
        }
      case .pictures(let language):
        pictureTrack += 1
        let stage = ConversionStage.readingSubtitles(track: pictureTrack, count: pictureCount)
        onProgress(ConversionProgress(stage: stage, fraction: 0))
        let read = try await readPictures(
          &subtitle, language, plan, extracted, context.log
        ) { onProgress(ConversionProgress(stage: stage, fraction: $0)) }
        guard let read else {
          plan.omitted.append(
            OmittedTrack(
              name: Describe.subtitle(subtitle.stream, language: subtitle.role.language),
              reason: "macOS can't read its language in pictures"))
          continue
        }
        cues = read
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
      texts.append(cues)
    }
    var roles = kept.map(\.role)
    SubtitleKinds.describe(&roles, texts)
    for (index, role) in roles.enumerated() where role != kept[index].role {
      let name = Describe.subtitle(kept[index].stream, language: role.language)
      let kind =
        role.isForeignOnly ? "forced lines only" : role.isCommentary ? "commentary" : "SDH"
      context.log.write("\(name): recognised as \(kind)")
      kept[index].role = role
    }
    plan.subtitles = kept
    return files
  }

  private static func readPictures(
    _ subtitle: inout PlannedSubtitle, _ language: PictureLanguage, _ plan: ConversionPlan,
    _ extracted: ExtractedSubtitles?, _ log: RunLog,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws -> [Cue]? {
    let known: (MatroskaTrack, MatroskaFile, ReadableFile)?
    if let extracted {
      known = extracted.track(subtitle.stream.index)
    } else if let matroska = plan.matroska, let track = plan.matroskaTracks[subtitle.stream.index] {
      known = (track, matroska, try ReadableFile(plan.source))
    } else {
      known = nil
    }
    guard let (track, matroska, file) = known else { return [] }
    let packets = try (matroska.frames[track.number] ?? []).map { frame in
      (
        time: matroska.milliseconds(frame.time) - plan.start,
        bytes: try SubtitleReader.payload(frame, track, file)
      )
    }
    let pictures =
      subtitle.stream.codec == "dvd_subtitle"
      ? VobSubDecoder.pictures(
        packets,
        durations: (matroska.frames[track.number] ?? []).map {
          matroska.milliseconds($0.duration)
        }, settings: try SubtitleReader.settings(track), videoHeight: plan.video.height)
      : PGSDecoder.pictures(packets)
    let result = try await PictureReader.read(
      pictures, language: language, onProgress: onProgress)
    let name = Describe.subtitle(subtitle.stream, language: subtitle.role.language)
    log.write(
      "\(name): read \(pictures.count) pictures, \(result.unsureCount) with low confidence")
    if !result.unreadable.isEmpty {
      let times = result.unreadable.map(SubtitleTimeline.timestamp).joined(separator: ", ")
      log.write("\(name): no text found in the pictures at \(times)")
    }
    guard
      result.cues.isEmpty
        || language.canTrust(result, detected: LanguageDetector.language(of: result.cues))
    else { return nil }
    if !result.cues.isEmpty, result.isForced {
      subtitle.role.isForced = true
      subtitle.role.isNamedForced = true
    }
    subtitle.role.detectLanguage(from: result.cues)
    return SubtitleTimeline.flatten(result.cues)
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

  private static func hasMissingTimes(_ plan: ConversionPlan) -> Bool {
    guard case .other = plan.info.container else { return false }
    return ["mpeg1video", "mpeg2video", "mpeg4"].contains(plan.video.codec)
  }

  private static func job(
    _ plan: ConversionPlan, _ subtitles: [FFmpegJob.Subtitle], _ chapters: URL?, _ output: URL
  ) -> FFmpegJob {
    let inline = ["hvc1": "hev1", "dvh1": "dvhe", "avc1": "avc3"]
    let tag = usesInlineSettings(plan) ? plan.videoTag.flatMap { inline[$0] } : plan.videoTag
    return FFmpegJob(
      source: plan.source, duration: nil, videoIndex: plan.video.index,
      fillsMissingTimes: hasMissingTimes(plan), videoTag: tag,
      videoFilter: plan.videoFilter,
      audio: plan.audio.map { FFmpegJob.Audio(stream: $0.stream, action: $0.action) },
      subtitles: subtitles, chapters: chapters, output: output)
  }

  private static func runInstant(
    _ plan: ConversionPlan, _ subtitles: [FFmpegJob.Subtitle], _ chapters: URL?, _ output: URL,
    _ workspace: Workspace, _ context: ConversionContext
  ) async throws -> Int {
    let file: InstantFile
    if plan.matroska == nil {
      file = try InstantMP4.build(plan)
    } else {
      let template = workspace.file("template.mp4")
      var job = job(plan, subtitles, chapters, template)
      job.duration = InstantMatroska.templateDuration(plan)
      _ = try await job.run(context.tools, log: context.log, totalDuration: 1) { _ in }
      file = try InstantMatroska.build(plan, template: template)
      try FileManager.default.removeItem(at: template)
    }
    let identifiers =
      plan.matroska == nil
      ? ([plan.video.trackID] + plan.audio.map(\.stream.trackID)
        + plan.subtitles.map(\.stream.trackID)).compactMap { $0 } : nil
    try Task.checkCancellation()
    let changed = try file.write(source: plan.source, to: output)
    let added = try await finalize(
      plan, file.moov, output, trackIDs: identifiers, workspace, context)
    return changed + added
  }

  private static func finalizeFFmpeg(
    _ plan: ConversionPlan, _ output: URL, _ workspace: Workspace, _ context: ConversionContext
  ) async throws {
    var moov = try MP4Finalizer.removeIndex(from: output)
    try checkFrameCounts(plan, moov, context.options)
    try restoreTimes(plan, &moov)
    if usesInlineSettings(plan), let tag = plan.videoTag,
      let position = moov.children.firstIndex(where: { $0.handler == "vide" })
    {
      try MP4Finalizer.updateSampleEntries(&moov.children[position]) { $0.type = FourCC(tag) }
    }
    _ = try await finalize(plan, moov, output, trackIDs: nil, workspace, context)
  }

  private static func finalize(
    _ plan: ConversionPlan, _ index: MP4Box, _ output: URL, trackIDs: [Int]?,
    _ workspace: Workspace, _ context: ConversionContext
  ) async throws -> Int {
    var moov = index
    var bytesMoved = 0
    if case .convert(let level) = plan.dolbyVision {
      let result = try DolbyVisionConverter.convert(&moov, media: output, level: level)
      bytesMoved = result.bytesWritten
      context.log.write(
        "Dolby Vision changed to profile 8.1: \(result.frames) frames, "
          + "\(result.fullLayerFrames) with a full enhancement layer")
    }
    if plan.video.codec == "h264", let result = try FieldJoiner.join(&moov, media: output) {
      bytesMoved += result.bytesMoved
      context.log.write(
        "Half pictures joined: \(result.joined), \(result.bytesMoved) bytes moved")
    }
    if let codec = JoinedVideo.Codec(rawValue: plan.video.codec), let tag = plan.videoTag {
      let count = try await JoinedVideo(
        codec: codec, tag: tag, tools: context.tools, workspace: workspace.folder
      ).repair(output, &moov)
      if let count {
        context.log.write("Video settings read from the frames: \(count)")
      }
    }
    if let points = try SeekPoints.mark(&moov, media: output, codec: plan.video.codec) {
      context.log.write(
        "Seek points: \(points.full) full, \(points.partial) partial, "
          + "\(points.unusable) left out, \(points.removedFrames) opening frames removed")
    }
    if try TrackLength.repair(&moov) {
      context.log.write("Track length corrected to include the last frame")
    }
    try repairSound(plan, &moov, output, trackIDs: trackIDs, context.log)
    let labels =
      [TrackLabel(kind: .video)] + Labeler.audio(plan.audio.map(\.role))
      + Labeler.subtitles(plan.subtitles.map(\.role), audio: plan.audio.map(\.role))
    let labeling = IndexPlan(
      labels: labels, trackIDs: trackIDs, audioCodecs: plan.audio.map { copiedCodec($0) },
      chapterLanguage: plan.chapters.language, locationMetadata: try locationMetadata(plan))
    try MP4Finalizer.apply(labeling, to: &moov)
    return try MP4Finalizer.addIndex(moov, to: output) + bytesMoved
  }

  private static func repairSound(
    _ plan: ConversionPlan, _ moov: inout MP4Box, _ output: URL, trackIDs: [Int]?, _ log: RunLog
  ) throws {
    let positions = try MP4Finalizer.trackPositions(trackIDs, moov).dropFirst()
    let file = try ReadableFile(output)
    for (planned, position) in zip(plan.audio, positions) where planned.action == .copy {
      let stream = planned.stream
      switch stream.codec {
      case "ac3", "eac3":
        let result = try SoundRepair.repairDolby(
          &moov.children[position], media: file, checksEveryFrame: plan.engine != .instant)
        if result.replacedFrames > 0 {
          log.write(
            "Damaged sound frames replaced in track \(stream.index): \(result.replacedFrames)")
        }
        if let channels = result.channels {
          log.write("Track \(stream.index) described as \(channels) channels")
        }
      case "aac":
        if try SoundRepair.describeHighEfficiency(
          &moov.children[position], profile: stream.profile, sampleRate: stream.sampleRate)
        {
          log.write("Track \(stream.index) described as \(stream.profile)")
        }
      default: continue
      }
    }
  }

  private static func separated(_ frames: [MatroskaFrame]) -> [MatroskaFrame] {
    var frames = frames
    var previous = Int.min
    for index in frames.indices.sorted(by: { (frames[$0].time, $0) < (frames[$1].time, $1) }) {
      if frames[index].time <= previous { frames[index].time = previous + 1 }
      previous = frames[index].time
    }
    return frames
  }

  private static func restoreTimes(_ plan: ConversionPlan, _ moov: inout MP4Box) throws {
    guard let matroska = plan.matroska, matroska.timestampScale == 1_000_000,
      let source = plan.matroskaTracks[plan.video.index],
      let frames = matroska.frames[source.number],
      let position = moov.children.firstIndex(where: { $0.handler == "vide" }),
      try SampleTable.count(moov.children[position]) == frames.count,
      let tables = try? TrackTables.video(
        separated(frames), timescale: moov.children[position].mediaTimescale(),
        start: plan.start)
    else { return }
    let movieTimescale = try moov.movieTimescale()
    _ = try tables.apply(
      to: &moov.children[position], movieTimescale: movieTimescale, keepsLocations: true)
  }

  private static func copiedCodec(_ track: PlannedAudio) -> String {
    track.action == .copy ? track.stream.codec : "flac"
  }

  private static func locationMetadata(_ plan: ConversionPlan) throws -> MP4Box? {
    guard plan.info.container == .mp4, plan.engine != .instant else { return nil }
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
