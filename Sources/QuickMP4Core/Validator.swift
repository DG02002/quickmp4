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

  static func check(_ url: URL, audioNames: [String]) async throws {
    try await DecoderLimit.shared.run {
      try await decodeSamples(url, audioNames: audioNames)
    }
  }

  private static func decodeSamples(_ url: URL, audioNames: [String]) async throws {
    let file = try ReadableFile(url)
    guard let moov = try MP4Finalizer.readIndex(file),
      let video = moov.children.first(where: { $0.handler == "vide" })
    else { throw QuickMP4Error("The new file has no video.") }
    let tables = try SampleTable(video)
    guard !tables.sizes.isEmpty else { throw QuickMP4Error("The new file has no video.") }
    let last = tables.keyframes?.last ?? tables.sizes.count - 1
    let position = CMTime(
      value: CMTimeValue(tables.presentationTime(last)),
      timescale: CMTimeScale(try video.mediaTimescale()))
    let lastKeyframe = CMTimeSubtract(position, try editOffset(video))

    let asset = AVURLAsset(url: url)
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    guard let videoTrack = videoTracks.first else {
      throw QuickMP4Error("macOS can't open the video in the new file. Nothing was saved.")
    }
    guard audioTracks.count == audioNames.count else {
      throw QuickMP4Error("macOS can't open every audio track in the new file. Nothing was saved.")
    }
    for start in [CMTime.zero, lastKeyframe] {
      guard try await decodes(asset, videoTrack, videoSettings, from: start) else {
        throw QuickMP4Error("macOS can't decode the video in the new file. Nothing was saved.")
      }
    }
    for (track, name) in zip(audioTracks, audioNames) {
      let range = try await track.load(.timeRange)
      guard try await decodes(asset, track, audioSettings, from: range.start) else {
        throw QuickMP4Error("macOS can't decode the \(name) audio. Nothing was saved.")
      }
    }
  }

  private static func editOffset(_ track: MP4Box) throws -> CMTime {
    guard let list = track.descendant("edts", "elst")?.data, list.count >= 8 else { return .zero }
    let isLong = list[0] == 1
    let entrySize = isLong ? 20 : 12
    for index in 0..<(try list.u32(4)) {
      let offset = 8 + index * entrySize + (isLong ? 8 : 4)
      let start =
        isLong
        ? Int(Int64(bitPattern: try list.integer(at: offset, bytes: 8)))
        : Int(Int32(truncatingIfNeeded: try list.u32(offset)))
      if start >= 0 {
        return CMTime(
          value: CMTimeValue(start), timescale: CMTimeScale(try track.mediaTimescale()))
      }
    }
    return .zero
  }

  private static func decodes(
    _ asset: AVAsset, _ track: AVAssetTrack, _ settings: [String: Any], from start: CMTime
  ) async throws -> Bool {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    let from = CMTimeMaximum(.zero, start)
    reader.timeRange = CMTimeRange(
      start: from, duration: CMTime(seconds: 10, preferredTimescale: 600))
    let provider = reader.outputProvider(for: output)
    do {
      try reader.start()
      defer { reader.cancelReading() }
      while let sample = try await provider.next() {
        switch sample.content {
        case .pixelBuffer: return true
        case .dataBuffer(let data) where !data.isEmpty: return true
        default: continue
        }
      }
      return false
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      return false
    }
  }
}
