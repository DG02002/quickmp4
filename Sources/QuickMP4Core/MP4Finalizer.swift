import Foundation

struct IndexPlan: Sendable {
  var labels: [TrackLabel]
  var trackIDs: [Int]?
  var audioCodecs: [String]
  var chapterLanguage: LanguageTag?
  var locationMetadata: MP4Box?
}

enum MP4Finalizer {
  static func removeIndex(from url: URL) throws -> MP4Box {
    let file = try ReadableFile(url)
    guard let last = try TopLevelBox.list(file).last, last.type == "moov",
      let moov = try readIndex(file, last)
    else { throw QuickMP4Error("The new file has no index at its end.") }
    try WritableFile(existing: url).truncate(at: last.offset)
    return moov
  }

  static func addIndex(_ moov: MP4Box, to url: URL) throws -> Int {
    let bytes = moov.serialized()
    try WritableFile(existing: url).write(bytes, at: ReadableFile(url).size)
    return bytes.count
  }

  static func readIndex(_ file: ReadableFile) throws -> MP4Box? {
    guard let box = try TopLevelBox.list(file).first(where: { $0.type == "moov" }) else {
      return nil
    }
    return try readIndex(file, box)
  }

  private static func readIndex(_ file: ReadableFile, _ box: TopLevelBox) throws -> MP4Box? {
    guard box.size <= 1 << 30 else { throw QuickMP4Error("The MP4 index is too large.") }
    let bytes = try file.read(at: box.offset + box.headerSize, count: box.size - box.headerSize)
    return MP4Box("moov", children: try MP4Box.parse(bytes))
  }

  static func apply(_ plan: IndexPlan, to moov: inout MP4Box) throws {
    let positions = try trackPositions(plan, moov)
    let identifiers = try positions.map { try moov.children[$0].trackID() }
    var audioCodecs = plan.audioCodecs.makeIterator()
    let subtitles = plan.labels.indices.filter { plan.labels[$0].kind == .subtitle }
    for (index, position) in positions.enumerated() {
      let label = plan.labels[index]
      var track = moov.children[position]
      try setFlags(label, &track)
      try setLanguage(label.language, extended: label.extendedLanguage, &track)
      try setLabels(label, &track)
      switch label.kind {
      case .audio:
        if let codec = audioCodecs.next() { try fixSampleEntry(codec, &track) }
      case .subtitle:
        try setForcedDisplay(label.isForced, &track)
        if let partner = label.forcedPartner {
          try link(&track, to: identifiers[subtitles[partner]])
        }
      case .video:
        try nameDolbyBox(&track)
      }
      moov.children[position] = track
    }
    for position in moov.children.indices where moov.children[position].handler == "text" {
      try setLanguage(
        plan.chapterLanguage ?? LanguageTag(Locale.preferredLanguages.first), extended: nil,
        &moov.children[position])
    }
    try removeCoverArt(&moov)
    if let metadata = plan.locationMetadata {
      moov.removeAll(["meta"])
      moov.children.append(metadata)
    }
  }

  static func trackPositions(_ identifiers: [Int]?, _ moov: MP4Box) throws -> [Int] {
    let tracks = moov.children.indices.filter { moov.children[$0].type == "trak" }
    guard let identifiers else {
      return tracks.filter { moov.children[$0].handler != "text" }
    }
    return try identifiers.map { identifier in
      guard let match = try tracks.first(where: { try moov.children[$0].trackID() == identifier })
      else { throw QuickMP4Error("A track is missing from the MP4 index.") }
      return match
    }
  }

  private static func trackPositions(_ plan: IndexPlan, _ moov: MP4Box) throws -> [Int] {
    let positions = try trackPositions(plan.trackIDs, moov)
    let expected = plan.labels.map { label -> FourCC in
      switch label.kind {
      case .video: "vide"
      case .audio: "soun"
      case .subtitle: "sbtl"
      }
    }
    guard positions.map({ moov.children[$0].handler }) == expected else {
      throw QuickMP4Error("The tracks in the new file aren't the expected ones.")
    }
    return positions
  }

  private static func setFlags(_ label: TrackLabel, _ track: inout MP4Box) throws {
    try track.update("tkhd") { header in
      let layout = TimedHeader(header)
      guard header.data.count > 3 else { throw QuickMP4Error("The MP4 index is damaged.") }
      header.data[3] = header.data[3] & ~1 | (label.isEnabled ? 1 : 0)
      let group =
        switch label.kind {
        case .video: 0
        case .audio: 1
        case .subtitle: 2
        }
      try header.data.put(group, at: layout.alternateGroup, bytes: 2)
    }
  }

  private static func setLanguage(
    _ language: LanguageTag?, extended: String?, _ track: inout MP4Box
  ) throws {
    try track.update("mdia") { media in
      try media.update("mdhd") { header in
        let code = (language?.threeLetterCode ?? "und").utf8.reduce(0) {
          $0 << 5 | (Int($1) - 0x60) & 31
        }
        try header.data.put(code, at: TimedHeader(header).language, bytes: 2)
      }
      media.removeAll(["elng"])
      guard let extended, let index = media.children.firstIndex(where: { $0.type == "mdhd" })
      else { return }
      media.children.insert(
        MP4Box("elng", [0, 0, 0, 0] + Array(extended.utf8) + [0]), at: index + 1)
    }
  }

  private static func setLabels(_ label: TrackLabel, _ track: inout MP4Box) throws {
    var entries = track.first("udta").flatMap { try? MP4Box.parse($0.data) } ?? []
    entries.removeAll { ["name", "titl", "tagc"].contains($0.type) }
    if let name = label.name {
      entries.append(MP4Box("name", Array(name.utf8)))
      entries.append(MP4Box("titl", [0, 0, 0, 0, 0x15, 0xC7] + Array(name.utf8) + [0]))
    }
    var tags: [String] = []
    if label.isForced { tags.append("public.subtitles.forced-only") }
    if label.isHearingImpaired {
      tags.append("public.accessibility.transcribes-spoken-dialog")
      tags.append("public.accessibility.describes-music-and-sound")
    }
    if label.isAudioDescription { tags.append("public.accessibility.describes-video") }
    if label.isOriginal { tags.append("public.original-content") }
    entries += tags.map { MP4Box("tagc", Array($0.utf8)) }
    track.removeAll(["udta"])
    if !entries.isEmpty {
      track.children.append(MP4Box("udta", entries.flatMap { $0.serialized() }))
    }
  }

  private static func setForcedDisplay(_ isForced: Bool, _ track: inout MP4Box) throws {
    try updateSampleEntries(&track) { entry in
      guard entry.type == "tx3g" else { return }
      let flags = try entry.data.u32(8) & 0x3FFF_FFFF
      try entry.data.put(flags | (isForced ? 0xC000_0000 : 0), at: 8, bytes: 4)
    }
  }

  static func updateSampleEntries(
    _ track: inout MP4Box, _ change: (inout MP4Box) throws -> Void
  ) throws {
    try track.update("mdia", "minf", "stbl", "stsd") { table in
      var entries = try MP4Box.parse(Array(table.data.dropFirst(8)))
      for index in entries.indices { try change(&entries[index]) }
      table.data = Array(table.data.prefix(8)) + entries.flatMap { $0.serialized() }
    }
  }

  private static func link(_ track: inout MP4Box, to forced: Int) throws {
    var data: [UInt8] = []
    data.add32(forced)
    let link = MP4Box("forc", data)
    if track.first("tref") == nil {
      let header = track.children.firstIndex { $0.type == "tkhd" } ?? 0
      track.children.insert(MP4Box("tref", children: [link]), at: header + 1)
    } else {
      try track.update("tref") { references in
        references.removeAll(["forc"])
        references.children.append(link)
      }
    }
  }

  private static func fixSampleEntry(_ codec: String, _ track: inout MP4Box) throws {
    let type: FourCC
    switch codec {
    case "mp3": type = ".mp3"
    case "mp2": type = ".mp2"
    default: return
    }
    try updateSampleEntries(&track) { entry in
      guard entry.type == "mp4a", entry.data.count >= 28 else { return }
      entry.type = type
      var boxes = try MP4Box.parse(Array(entry.data[28...]))
      for index in boxes.indices where boxes[index].type == "esds" { boxes[index].type = "free" }
      entry.data = Array(entry.data[..<28]) + boxes.flatMap { $0.serialized() }
    }
  }

  private static func nameDolbyBox(_ track: inout MP4Box) throws {
    let header = 78
    try updateSampleEntries(&track) { entry in
      guard entry.type == "dvh1", entry.data.count > header else { return }
      var boxes = try MP4Box.parse(Array(entry.data[header...]))
      for index in boxes.indices where boxes[index].type == "dvwC" { boxes[index].type = "dvcC" }
      entry.data = Array(entry.data[..<header]) + boxes.flatMap { $0.serialized() }
    }
  }

  private static func removeCoverArt(_ moov: inout MP4Box) throws {
    guard let position = moov.children.firstIndex(where: { $0.type == "udta" }),
      var entries = try? MP4Box.parse(moov.children[position].data),
      let metadata = entries.firstIndex(where: { $0.type == "meta" })
    else { return }
    let data = entries[metadata].data
    let prefix = (try? data.fourCC(8)) == "hdlr" ? 4 : 0
    guard var items = try? MP4Box.parse(Array(data.dropFirst(prefix))),
      let list = items.firstIndex(where: { $0.type == "ilst" }),
      var values = try? MP4Box.parse(items[list].data),
      values.contains(where: { $0.type == "covr" })
    else { return }
    values.removeAll { $0.type == "covr" }
    items[list].data = values.flatMap { $0.serialized() }
    entries[metadata].data = Array(data.prefix(prefix)) + items.flatMap { $0.serialized() }
    moov.children[position].data = entries.flatMap { $0.serialized() }
  }
}
