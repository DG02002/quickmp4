import Foundation

struct InstantUnavailable: Error, Equatable {
  let reason: String

  init(_ reason: String) {
    self.reason = reason
  }
}

struct TrackTables {
  var boxes: [MP4Box]
  var mediaDuration: Int
  var mediaStart: Int
  var shownDuration: Int
  var delay: Int

  private static let replaced: Set<FourCC> = [
    "stts", "ctts", "stss", "stsz", "stco", "co64", "stsc", "sdtp", "cslg",
  ]
  private static let tolerance = 2

  static func video(_ frames: [MatroskaFrame], timescale: Int, start: Int) throws -> TrackTables {
    guard timescale.isMultiple(of: 1000) else {
      throw InstantUnavailable("the video uses an unusual clock")
    }
    let scale = timescale / 1000
    let shown = frames.map(\.time).sorted()
    var durations = zip(shown, shown.dropFirst()).map { $1 - $0 }
    guard durations.allSatisfy({ $0 > 0 }) else {
      throw InstantUnavailable("two video frames have the same time")
    }
    durations.append(durations.last ?? 40)
    let delay = zip(shown, frames).map { $0 - $1.time }.max() ?? 0
    let keyframes = frames.indices.filter { frames[$0].isKeyframe }
    guard let first = shown.first, !keyframes.isEmpty else {
      throw InstantUnavailable("the video has no keyframes")
    }
    var boxes = [MP4Table.runs("stts", durations.map { $0 * scale })]
    if delay > 0 {
      boxes.append(
        MP4Table.runs("ctts", zip(frames, shown).map { ($0.time - $1 + delay) * scale }))
    }
    boxes.append(MP4Table.syncSamples(Array(keyframes)))
    return TrackTables(
      boxes: boxes, mediaDuration: durations.reduce(0, +) * scale, mediaStart: delay * scale,
      shownDuration: durations.reduce(0, +) * scale, delay: first - start)
  }

  static func audio(
    _ frames: [MatroskaFrame], timescale: Int, start: Int, codecDelay: Int, lengths: Set<Int>
  ) throws -> TrackTables {
    guard let first = frames.first, let last = frames.last else {
      throw InstantUnavailable("an audio track is empty")
    }
    let average = Double((last.time - first.time) * timescale) / 1000
    let guess = Int((average / Double(max(1, frames.count - 1))).rounded())
    let candidates = lengths.union([guess]).filter { $0 > 0 }.sorted()
    var best: (gaps: Int, length: Int, positions: [Int])?
    for length in candidates {
      let (gaps, positions) = place(frames, timescale: timescale, length: length)
      if best.map({ gaps < $0.gaps }) ?? true { best = (gaps, length, positions) }
    }
    guard let best, let end = best.positions.last else {
      throw InstantUnavailable("the length of an audio frame is unknown")
    }
    let durations = zip(best.positions, best.positions.dropFirst()).map { $1 - $0 } + [best.length]
    let skipped = Int((Double(codecDelay) * Double(timescale) / 1e9).rounded())
    return TrackTables(
      boxes: [MP4Table.runs("stts", durations)], mediaDuration: end + best.length,
      mediaStart: skipped, shownDuration: max(0, end + best.length - skipped),
      delay: first.time - start)
  }

  private static func place(
    _ frames: [MatroskaFrame], timescale: Int, length: Int
  ) -> (gaps: Int, positions: [Int]) {
    let limit = timescale * tolerance / 1000
    var positions = [0]
    positions.reserveCapacity(frames.count)
    var gaps = 0
    for index in frames.indices.dropFirst() {
      let previous = positions[index - 1]
      var position = previous + length
      if frames[index].time != frames[index - 1].time {
        let elapsed = Double(frames[index].time - frames[0].time)
        let stored = Int((elapsed * Double(timescale) / 1000).rounded())
        if abs(stored - position) > limit {
          position = max(stored, previous + 1)
          gaps += 1
        }
      }
      positions.append(position)
    }
    return (gaps, positions)
  }

  mutating func addLocations(_ frames: [MatroskaFrame]) {
    boxes.append(MP4Table.sizes(frames.map(\.size)))
    boxes.append(MP4Table.oneSamplePerChunk([(0, 1)]))
    boxes.append(MP4Table.offsets(frames.map(\.offset)))
  }

  func apply(to track: inout MP4Box, movieTimescale: Int, keepsLocations: Bool = false) throws
    -> Int
  {
    let timescale = try track.mediaTimescale()
    let shown = Int((Double(shownDuration) * Double(movieTimescale) / Double(timescale)).rounded())
    let wait = Int((Double(delay) * Double(movieTimescale) / 1000).rounded())
    let removed =
      keepsLocations ? ["stts", "ctts", "stss", "sdtp", "cslg"] : TrackTables.replaced
    try track.update("mdia", "minf", "stbl") { table in
      table.removeAll(removed)
      table.children += boxes
    }
    try track.update("mdia", "mdhd") { header in
      let layout = TimedHeader(header)
      guard layout.isLong || mediaDuration <= Int(UInt32.max) else {
        throw InstantUnavailable("the movie is too long")
      }
      try header.data.put(mediaDuration, at: layout.mediaDuration, bytes: layout.durationBytes)
    }
    try track.update("tkhd") { header in
      let layout = TimedHeader(header)
      try header.data.put(shown + wait, at: layout.trackDuration, bytes: layout.durationBytes)
    }
    var edits: [(duration: Int, start: Int)] = [(shown, mediaStart)]
    if wait > 0 { edits.insert((wait, -1), at: 0) }
    var list: [UInt8] = []
    list.add32(1 << 24)
    list.add32(edits.count)
    for edit in edits {
      list.add64(edit.duration)
      list.add64(edit.start)
      list.add32(1 << 16)
    }
    track.removeAll(["edts"])
    let position = track.children.firstIndex { $0.type == "tkhd" } ?? 0
    track.children.insert(MP4Box("edts", children: [MP4Box("elst", list)]), at: position + 1)
    return shown + wait
  }
}

struct InstantFile {
  struct Patch {
    var offset: Int
    var bytes: [UInt8]
  }

  var moov: MP4Box
  var patches: [Patch]
  var tail: [UInt8]
  var end: Int

  func write(source: URL, to output: URL) throws -> Int {
    let path = output.path(percentEncoded: false)
    let original = source.resolvingSymlinksInPath().path(percentEncoded: false)
    try POSIX.clone(original, to: path)
    try POSIX.resetAttributes(path, quarantineFrom: original)
    let index = moov.serialized()
    let file = try WritableFile(existing: output)
    for patch in patches { try file.write(patch.bytes, at: patch.offset) }
    try file.write(tail, at: end)
    try file.write(index, at: end + tail.count)
    try file.truncate(at: end + tail.count + index.count)
    return tail.count + index.count + patches.reduce(0) { $0 + $1.bytes.count }
  }
}

enum InstantMatroska {
  private static let latestStart = 60_000
  private static let headerBytes = 64

  private static let videoCodecs: Set<String> = [
    "V_MPEGH/ISO/HEVC", "V_MPEG4/ISO/AVC", "V_AV1", "V_MPEG1", "V_MPEG2",
  ]
  private static let audioCodecs: Set<String> = [
    "A_AC3", "A_EAC3", "A_FLAC", "A_OPUS", "A_ALAC", "A_MPEG/L3", "A_MPEG/L2",
  ]

  static func obstacle(
    _ video: VideoStream, _ audio: [PlannedAudio], _ matroska: MatroskaFile,
    _ tracks: [Int: MatroskaTrack]
  ) -> String? {
    guard matroska.isIntact else { return "the file is damaged" }
    guard let videoTrack = tracks[video.index] else {
      return "the file lists its tracks in an unusual way"
    }
    let used = [videoTrack] + audio.compactMap { tracks[$0.stream.index] }
    guard used.count == audio.count + 1 else {
      return "the file lists its tracks in an unusual way"
    }
    if used.contains(where: { !$0.encodings.isEmpty }) {
      return "the video or audio is compressed inside the MKV"
    }
    guard matroska.timestampScale == 1_000_000 else { return "the file uses an unusual clock" }
    guard videoCodecs.contains(videoTrack.codec) else {
      return "the video isn't stored the way MP4 needs"
    }
    let isAudioReady = used.dropFirst().allSatisfy {
      audioCodecs.contains($0.codec) || $0.codec.hasPrefix("A_AAC")
    }
    guard isAudioReady else { return "the audio isn't stored the way MP4 needs" }
    let frames = used.map { matroska.frames[$0.number] ?? [] }
    guard frames.allSatisfy({ !$0.isEmpty }) else { return "a track is empty" }
    let starts = frames.compactMap(\.first?.time)
    if (starts.max() ?? 0) - (starts.min() ?? 0) > latestStart {
      return "a track starts more than a minute late"
    }
    if (frames.compactMap { $0.map(\.offset).min() }.min() ?? 0) < headerBytes {
      return "there is no room for the MP4 header"
    }
    let times = frames[0].map(\.time)
    if Set(times).count != times.count { return "two video frames have the same time" }
    return nil
  }

  static func start(
    _ video: VideoStream, _ audio: [PlannedAudio], _ matroska: MatroskaFile,
    _ tracks: [Int: MatroskaTrack]
  ) -> Int {
    let used = [video.index] + audio.map(\.stream.index)
    return used.compactMap { index in
      tracks[index].flatMap { matroska.frames[$0.number]?.map(\.time).min() }
    }.min() ?? 0
  }

  static func templateDuration(_ plan: ConversionPlan) -> Double {
    guard let matroska = plan.matroska else { return 1 }
    let used = [plan.video.index] + plan.audio.map(\.stream.index)
    let latest = used.compactMap { index in
      plan.matroskaTracks[index].flatMap { matroska.frames[$0.number]?.first?.time }
    }.max()
    return Double(1 + ((latest ?? 0) - plan.start) / 1000)
  }

  static func build(_ plan: ConversionPlan, template: URL) throws -> InstantFile {
    guard let matroska = plan.matroska else { throw InstantUnavailable("this isn't an MKV") }
    let file = try ReadableFile(template)
    let boxes = try TopLevelBox.list(file)
    guard let brand = boxes.first, brand.type == "ftyp", brand.size + 16 <= headerBytes,
      var moov = try MP4Finalizer.readIndex(file)
    else { throw InstantUnavailable("FFmpeg's template can't be read") }
    let movieTimescale = try moov.movieTimescale()
    let media = [plan.video.index] + plan.audio.map(\.stream.index)
    let kinds = moov.children.filter { $0.type == "trak" }.prefix(media.count).map(\.handler)
    guard kinds == ["vide"] + plan.audio.map({ _ in "soun" }) else {
      throw InstantUnavailable("a track is missing from FFmpeg's template")
    }
    var tail: [UInt8] = []
    var duration = 0
    var next = 0
    for position in moov.children.indices where moov.children[position].type == "trak" {
      var track = moov.children[position]
      if next < media.count {
        guard let source = plan.matroskaTracks[media[next]],
          let frames = matroska.frames[source.number]
        else { throw InstantUnavailable("a track is missing from the MKV") }
        let shown = try fill(
          &track, source, frames, codec: next == 0 ? "" : plan.audio[next - 1].stream.codec,
          start: plan.start, movieTimescale: movieTimescale)
        duration = max(duration, shown)
      } else {
        try relocate(&track, from: file, to: &tail, base: matroska.actualSize)
        let header = try track.require("tkhd")
        let layout = TimedHeader(header)
        duration = max(
          duration,
          layout.isLong
            ? try header.data.u64(layout.trackDuration) : try header.data.u32(layout.trackDuration))
      }
      next += 1
      moov.children[position] = track
    }
    try moov.update("mvhd") { header in
      let layout = TimedHeader(header)
      try header.data.put(duration, at: layout.mediaDuration, bytes: layout.durationBytes)
    }
    var head = try file.read(at: 0, count: brand.size)
    let mediaSize = matroska.actualSize + tail.count - head.count
    head.add32(1)
    head.add("mdat")
    head.add64(mediaSize)
    return InstantFile(
      moov: moov, patches: [InstantFile.Patch(offset: 0, bytes: head)], tail: tail,
      end: matroska.actualSize)
  }

  private static func fill(
    _ track: inout MP4Box, _ source: MatroskaTrack, _ frames: [MatroskaFrame], codec: String,
    start: Int, movieTimescale: Int
  ) throws -> Int {
    let timescale = try track.mediaTimescale()
    var tables: TrackTables
    if source.isVideo {
      tables = try TrackTables.video(frames, timescale: timescale, start: start)
      try track.update("mdia", "minf", "stbl") { $0.removeAll(["sbgp", "sgpd"]) }
    } else {
      let lengths = try sampleLengths(track)
      if codec == "eac3", let longest = lengths.max(), longest * 48_000 < 1536 * timescale {
        throw InstantUnavailable("the E-AC-3 audio is split into short pieces")
      }
      tables = try TrackTables.audio(
        frames, timescale: timescale, start: start, codecDelay: source.codecDelay,
        lengths: lengths)
      try track.update("mdia", "minf", "stbl") { table in
        for index in table.children.indices where table.children[index].type == "sbgp" {
          var data = Array(table.children[index].data.prefix(8))
          data.add32(1)
          data.add32(frames.count)
          data.add32(1)
          table.children[index].data = data
        }
      }
    }
    tables.addLocations(frames)
    let shown = try tables.apply(to: &track, movieTimescale: movieTimescale)
    try setBitRate(
      &track, headerSize: source.isVideo ? 78 : 28,
      bytes: frames.reduce(0) { $0 + $1.size }, milliseconds: shown * 1000 / movieTimescale)
    return shown
  }

  private static func sampleLengths(_ track: MP4Box) throws -> Set<Int> {
    let data = try track.require("mdia", "minf", "stbl", "stts").data
    let count = try data.u32(4)
    guard count <= data.count / 8 else { throw InstantUnavailable("FFmpeg's template is broken") }
    return Set(try (0..<count).map { try data.u32(12 + 8 * $0) })
  }

  private static func setBitRate(
    _ track: inout MP4Box, headerSize: Int, bytes: Int, milliseconds: Int
  ) throws {
    guard milliseconds > 0 else { return }
    let average = bytes * 8000 / milliseconds
    try MP4Finalizer.updateSampleEntries(&track) { entry in
      guard entry.data.count > headerSize else { return }
      var boxes = try MP4Box.parse(Array(entry.data[headerSize...]))
      for index in boxes.indices where boxes[index].type == "btrt" {
        let highest = try boxes[index].data.u32(4)
        try boxes[index].data.put(max(highest, average), at: 4, bytes: 4)
        try boxes[index].data.put(average, at: 8, bytes: 4)
      }
      entry.data = Array(entry.data[..<headerSize]) + boxes.flatMap { $0.serialized() }
    }
  }

  private static func relocate(
    _ track: inout MP4Box, from file: ReadableFile, to tail: inout [UInt8], base: Int
  ) throws {
    let table = try SampleTable(track)
    var offsets: [Int] = []
    offsets.reserveCapacity(table.sizes.count)
    for (offset, size) in zip(table.offsets, table.sizes) {
      offsets.append(base + tail.count)
      tail += try file.read(at: offset, count: size)
    }
    try track.update("mdia", "minf", "stbl") { box in
      box.removeAll(["stsc", "stco", "co64"])
      box.children.append(MP4Table.oneSamplePerChunk([(0, 1)]))
      box.children.append(MP4Table.offsets(offsets))
    }
  }
}

enum InstantMP4 {
  private static let videoTypes: [FourCC: FourCC] = [
    "hvc1": "hvc1", "hev1": "hvc1", "dvh1": "hvc1", "dvhe": "hvc1", "avc1": "avc1",
    "avc3": "avc1", "dva1": "avc1", "dvav": "avc1", "av01": "av01", "mp4v": "mp4v",
  ]
  private static let audioTypes: Set<FourCC> = [
    "mp4a", "ac-3", "ec-3", "Opus", "fLaC", "alac", ".mp3", ".mp2",
  ]
  private static let visualHeader = 78

  static func obstacle(_ plan: ConversionPlan) throws -> String? {
    let file = try ReadableFile(plan.source)
    let boxes = try TopLevelBox.list(file)
    guard let brand = boxes.first, brand.type == "ftyp", brand.size >= 16 else {
      return "the file has an old header"
    }
    if boxes.contains(where: { $0.type == "moof" }) { return "the file is stored in fragments" }
    if boxes.contains(where: \.isOpenEnded) { return "the file has an open end" }
    guard let moov = try MP4Finalizer.readIndex(file) else { return "the file has no index" }
    let tracks = moov.children.filter { $0.type == "trak" }
    func track(_ identifier: Int?) throws -> MP4Box? {
      try tracks.first { try $0.trackID() == identifier }
    }
    guard let video = try track(plan.video.trackID), video.handler == "vide" else {
      return "the video track can't be found"
    }
    if try !isSelfContained(video) { return "the video is in another file" }
    guard let entry = try entries(video).first, videoTypes[entry.type] != nil else {
      return "the video isn't stored the way MP4 needs"
    }
    if ["hev1", "dvhe", "avc3", "dvav"].contains(entry.type), try !hasSettings(entry) {
      return "the video settings are missing from the index"
    }
    for planned in plan.audio {
      guard let audio = try track(planned.stream.trackID), audio.handler == "soun",
        let entry = try entries(audio).first, audioTypes.contains(entry.type),
        try isSelfContained(audio)
      else { return "the audio isn't stored the way MP4 needs" }
      if try entry.data.u16(8) != 0 { return "the QuickTime audio header must be rewritten" }
    }
    for planned in plan.subtitles {
      guard let subtitle = try track(planned.stream.trackID), subtitle.handler == "sbtl",
        try entries(subtitle).allSatisfy({ $0.type == "tx3g" })
      else { return "the subtitles must be rewritten" }
    }
    if !plan.info.chapters.isEmpty, video.descendant("tref", "chap") == nil,
      try !plan.audio.contains(where: {
        try track($0.stream.trackID)?.descendant("tref", "chap") != nil
      })
    {
      return "the chapters must be rewritten"
    }
    let table = try SampleTable(video)
    if zip(table.offsets, table.sizes).contains(where: { $0 + $1 > file.size }) {
      return "the index points past the end of the file"
    }
    return nil
  }

  private static func entries(_ track: MP4Box) throws -> [MP4Box] {
    let data = try track.require("mdia", "minf", "stbl", "stsd").data
    return try MP4Box.parse(Array(data.dropFirst(8)))
  }

  private static func isSelfContained(_ track: MP4Box) throws -> Bool {
    guard let data = track.descendant("mdia", "minf", "dinf")?.data,
      let references = try MP4Box.parse(data).first(where: { $0.type == "dref" })
    else { return true }
    return try MP4Box.parse(Array(references.data.dropFirst(8))).allSatisfy {
      $0.data.count >= 4 && $0.data[3] & 1 == 1
    }
  }

  private static func hasSettings(_ entry: MP4Box) throws -> Bool {
    guard entry.data.count > visualHeader else { return false }
    let boxes = try MP4Box.parse(Array(entry.data[visualHeader...]))
    if let data = boxes.first(where: { $0.type == "hvcC" })?.data {
      return data.count > 23 && data[22] > 0
    }
    if let data = boxes.first(where: { $0.type == "avcC" })?.data {
      return data.count > 8 && data[5] & 31 > 0
    }
    return false
  }

  static func build(_ plan: ConversionPlan) throws -> InstantFile {
    let file = try ReadableFile(plan.source)
    let boxes = try TopLevelBox.list(file)
    guard let brand = boxes.first, let index = boxes.first(where: { $0.type == "moov" }),
      var moov = try MP4Finalizer.readIndex(file)
    else { throw InstantUnavailable("the file has no index") }
    try keepPlannedTracks(plan, &moov)
    if let position = try moov.children.firstIndex(where: {
      $0.type == "trak" ? try $0.trackID() == plan.video.trackID : false
    }) {
      try MP4Finalizer.updateSampleEntries(&moov.children[position]) { entry in
        if let tag = plan.videoTag {
          entry.type = FourCC(tag)
        } else if let type = videoTypes[entry.type] {
          entry.type = type
        }
        try modernizeColor(&entry, isFullRange: plan.video.isFullRange)
      }
    }
    var patches = [InstantFile.Patch(offset: 0, bytes: header(size: brand.size))]
    let isLast = index == boxes.last
    if !isLast {
      patches.append(InstantFile.Patch(offset: index.offset + 4, bytes: Array("free".utf8)))
    }
    return InstantFile(
      moov: moov, patches: patches, tail: [], end: isLast ? index.offset : file.size)
  }

  private static func header(size: Int) -> [UInt8] {
    var bytes: [UInt8] = []
    bytes.add32(size)
    bytes.add("ftyp")
    bytes.add("mp42")
    bytes.add32(0)
    let brands: [FourCC] = ["mp42", "isom"]
    for index in 0..<(size - 16) / 4 { bytes.add(brands[index % brands.count]) }
    while bytes.count < size { bytes.append(0) }
    return bytes
  }

  private static func modernizeColor(_ entry: inout MP4Box, isFullRange: Bool) throws {
    guard entry.data.count > visualHeader else { return }
    var boxes = try MP4Box.parse(Array(entry.data[visualHeader...]))
    for index in boxes.indices where boxes[index].type == "colr" {
      guard boxes[index].data.count == 10, try boxes[index].data.fourCC(0) == "nclc" else {
        continue
      }
      boxes[index].data =
        Array("nclx".utf8) + boxes[index].data.dropFirst(4) + [isFullRange ? 0x80 : 0]
    }
    entry.data = Array(entry.data[..<visualHeader]) + boxes.flatMap { $0.serialized() }
  }

  private static func keepPlannedTracks(_ plan: ConversionPlan, _ moov: inout MP4Box) throws {
    let media = [plan.video.trackID] + plan.audio.map(\.stream.trackID)
    let planned = Set((media + plan.subtitles.map(\.stream.trackID)).compactMap { $0 })
    var chapters = Set<Int>()
    for track in moov.children where track.type == "trak" {
      guard planned.contains(try track.trackID()),
        let data = track.descendant("tref", "chap")?.data
      else { continue }
      for index in 0..<data.count / 4 { chapters.insert(try data.u32(4 * index)) }
    }
    try moov.children.removeAll { track in
      guard track.type == "trak" else { return false }
      let identifier = try track.trackID()
      return !planned.contains(identifier)
        && !(chapters.contains(identifier) && track.handler == "text")
    }
    let kept = Set(try moov.children.filter { $0.type == "trak" }.map { try $0.trackID() })
    for position in moov.children.indices
    where moov.children[position].first("tref") != nil {
      try moov.children[position].update("tref") { references in
        for index in references.children.indices {
          let data = references.children[index].data
          let targets = try (0..<data.count / 4).map { try data.u32(4 * $0) }
          references.children[index].data = targets.filter(kept.contains).reduce(into: []) {
            $0.add32($1)
          }
        }
        references.children.removeAll { $0.data.isEmpty }
      }
      if moov.children[position].first("tref")?.children.isEmpty == true {
        moov.children[position].removeAll(["tref"])
      }
    }
  }
}
