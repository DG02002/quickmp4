import AVFoundation
import Foundation

final class BlockingExecutor: TaskExecutor {
  static let shared = BlockingExecutor()
  private let queue = DispatchQueue(label: "quickmp4.blocking", attributes: .concurrent)

  func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    queue.async {
      unsafe job.runSynchronously(on: self.asUnownedTaskExecutor())
    }
  }
}

actor DecoderLimit {
  static let shared = DecoderLimit(6)
  private var free: Int
  private var waiting: [CheckedContinuation<Void, Never>] = []

  init(_ count: Int) {
    free = count
  }

  func run<Value: Sendable>(
    _ body: @concurrent @Sendable () async throws -> Value
  ) async throws -> Value {
    await acquire()
    defer { release() }
    return try await withTaskExecutorPreference(BlockingExecutor.shared) { try await body() }
  }

  private func acquire() async {
    if free > 0 {
      free -= 1
    } else {
      await withCheckedContinuation { waiting.append($0) }
    }
  }

  private func release() {
    if waiting.isEmpty {
      free += 1
    } else {
      waiting.removeFirst().resume()
    }
  }
}

enum Validator {
  private static var audioSettings: [String: Any] {
    [
      AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
      AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
    ]
  }

  private static var videoSettings: [String: Any] {
    [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
    ]
  }

  private static let checkedFrames = 12

  static func check(
    _ url: URL, audioNames: [String], allowDamaged: Bool = false
  ) async throws -> Bool {
    try await DecoderLimit.shared.run {
      let isComplete = try await checkVideo(url, allowDamaged: allowDamaged)
      try await checkAudio(url, names: audioNames)
      return isComplete
    }
  }

  private static func checkVideo(_ url: URL, allowDamaged: Bool) async throws -> Bool {
    let file = try ReadableFile(url)
    guard let moov = try MP4Finalizer.readIndex(file),
      let video = moov.children.first(where: { $0.handler == "vide" })
    else { throw QuickMP4Error("The new file has no video.") }
    let ranges = try checkedRanges(video, movieTimescale: moov.movieTimescale())
    guard !ranges.isEmpty else { throw QuickMP4Error("The new file has no video.") }
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw QuickMP4Error("macOS can't open the video in the new file. Nothing was saved.")
    }
    var complete = 0
    var isPlayable = false
    for (range, frames) in ranges {
      let result = try await decode(asset, track, videoSettings, in: range, upTo: frames)
      if result.count > 0 { isPlayable = true }
      if !result.isBroken, result.count * 2 >= frames { complete += 1 }
    }
    guard complete * 2 >= ranges.count || allowDamaged && isPlayable else {
      throw QuickMP4Error("macOS can't decode the video in the new file. Nothing was saved.")
    }
    return complete == ranges.count
  }

  private static func checkAudio(_ url: URL, names: [String]) async throws {
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    guard tracks.count == names.count else {
      throw QuickMP4Error("macOS can't open every audio track in the new file. Nothing was saved.")
    }
    for (track, name) in zip(tracks, names) {
      let start = try await track.load(.timeRange).start
      let range = CMTimeRange(
        start: start, duration: CMTime(seconds: 10, preferredTimescale: 600))
      guard try await decode(asset, track, audioSettings, in: range, upTo: 1).count > 0
      else {
        throw QuickMP4Error("macOS can't decode the \(name) audio. Nothing was saved.")
      }
    }
  }

  private static func checkedRanges(
    _ track: MP4Box, movieTimescale: Int
  ) throws -> [(CMTimeRange, frames: Int)] {
    let table = try SampleTable(track)
    let timescale = CMTimeScale(try track.mediaTimescale())
    var edits = try TrackEdits(track).entries
    if edits.isEmpty { edits = [TrackEdits.Entry(duration: .max, start: 0)] }
    let keyframes = Set(table.keyframes ?? Array(table.sizes.indices))
    let samples = table.sizes.indices.map {
      (time: table.presentationTime($0), isKeyframe: keyframes.contains($0))
    }.sorted { $0.time < $1.time }

    var shown: [(time: CMTime, isKeyframe: Bool)] = []
    var begin = CMTime.zero
    for edit in edits {
      let duration =
        edit.duration == .max
        ? CMTime.positiveInfinity
        : CMTime(value: CMTimeValue(edit.duration), timescale: CMTimeScale(movieTimescale))
      let end = CMTimeAdd(begin, duration)
      if let start = edit.start {
        for sample in samples where sample.time >= start {
          let elapsed = CMTime(value: CMTimeValue(sample.time - start), timescale: timescale)
          let time = CMTimeAdd(begin, elapsed)
          if time >= end { break }
          shown.append((time, sample.isKeyframe))
        }
      }
      begin = end
    }
    let seekable = shown.indices.filter { shown[$0].isKeyframe }
    let picked =
      seekable.isEmpty ? [] : [1, 2, 3, 4].map { seekable[(seekable.count - 1) * $0 / 4] }
    return Set([0] + picked).sorted().filter { $0 < shown.count }.map { first in
      let end = min(first + checkedFrames, shown.count)
      let last =
        end < shown.count
        ? shown[end].time : CMTimeAdd(shown[end - 1].time, CMTime(value: 1, timescale: 10))
      return (CMTimeRange(start: shown[first].time, end: last), end - first)
    }
  }

  private static func decode(
    _ asset: AVAsset, _ track: AVAssetTrack, _ settings: [String: Any], in range: CMTimeRange,
    upTo limit: Int
  ) async throws -> (count: Int, isBroken: Bool) {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    reader.timeRange = range
    let provider = reader.outputProvider(for: output)
    var count = 0
    do {
      try reader.start()
      defer { reader.cancelReading() }
      while count < limit, let sample = try await provider.next() {
        switch sample.content {
        case .pixelBuffer: count += 1
        case .dataBuffer(let data) where !data.isEmpty: count += 1
        default: continue
        }
      }
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      return (count, true)
    }
    return (count, false)
  }
}
