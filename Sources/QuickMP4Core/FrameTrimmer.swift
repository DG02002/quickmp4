import Foundation

enum FrameTrimmer {
  static func remove(
    _ removed: IndexSet, from track: inout MP4Box, _ table: SampleTable, movieTimescale: Int
  ) throws -> Bool {
    guard table.descriptionCount == 1, let edits = try TrackEdits(track).simple else {
      return false
    }
    let kept = table.sizes.indices.filter { !removed.contains($0) }
    let times = kept.map { table.presentationTime($0) }
    let shown = times.sorted()
    guard let first = shown.first, zip(shown, shown.dropFirst()).allSatisfy({ $0 < $1 }) else {
      return false
    }
    let total = max(try track.mediaDuration(), (shown.last ?? 0) - first)
    let delay = zip(shown, times).map { $0 - $1 }.max() ?? 0
    let durations = zip(shown, shown.dropFirst()).map { $1 - $0 }
    let last = durations.last ?? max(1, total)
    let skipped = max(0, first - edits.start)
    let timescale = try track.mediaTimescale()
    let wait = Int((Double(skipped) * Double(movieTimescale) / Double(timescale)).rounded())
    guard wait < edits.duration else { return false }
    let start = max(edits.start, first) - first + delay

    try track.update("mdia", "minf", "stbl") { box in
      box.removeAll([
        "stts", "ctts", "stsz", "stz2", "stsc", "stco", "co64", "stss", "stps", "sdtp", "cslg",
        "sgpd", "sbgp",
      ])
      box.children.append(MP4Table.runs("stts", durations + [last]))
      if delay > 0 {
        box.children.append(
          MP4Table.runs("ctts", zip(times, shown).map { $0 - $1 + delay }))
      }
      let keyframes = (table.keyframes ?? []).filter { !removed.contains($0) }
      box.children.append(
        MP4Table.samples(
          "stss", keyframes.map { $0 - removed.count(in: 0..<$0) }))
      box.children.append(MP4Table.sizes(kept.map { table.sizes[$0] }))
      box.children.append(MP4Table.oneSamplePerChunk([(0, 1)]))
      box.children.append(MP4Table.offsets(kept.map { table.offsets[$0] }))
    }
    try track.update("mdia", "mdhd") { header in
      let layout = TimedHeader(header)
      try header.data.put(
        durations.reduce(0, +) + last, at: layout.mediaDuration, bytes: layout.durationBytes)
    }
    MP4Table.setEdits(
      &track, wait: edits.wait + wait, duration: edits.duration - wait, start: start)
    return true
  }
}
