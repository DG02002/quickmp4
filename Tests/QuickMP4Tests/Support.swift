import AVFoundation
import Foundation
import Testing
import VideoToolbox

@testable import QuickMP4Core

final class TestFolder: Sendable {
  let url: URL

  init() throws {
    url = FileManager.default.temporaryDirectory
      .appending(path: "quickmp4-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
      .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  deinit { try? FileManager.default.removeItem(at: url) }

  func file(_ name: String) -> URL { url.appending(path: name) }

  func names() throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false)).sorted()
  }
}

enum Fixture {
  static let video = ["-f", "lavfi", "-i", "testsrc2=s=320x180:r=24:d=2"]
  static let tone = ["-f", "lavfi", "-i", "sine=f=440:r=48000:d=2"]
  static let h264 = ["-c:v", "libx264", "-preset", "ultrafast", "-bf", "2"]

  static func tones(_ layout: String, _ count: Int) -> [String] {
    let sources = (0..<count).map { "0.3*sin(2*PI*\(300 + 100 * $0)*t)" }.joined(separator: "|")
    return ["-f", "lavfi", "-i", "aevalsrc=\(sources):c=\(layout):s=48000:d=2"]
  }

  static let isRealMac: Bool = {
    var isVirtual: Int32 = 0
    var size = MemoryLayout<Int32>.size
    let status = unsafe sysctlbyname("kern.hv_vmm_present", &isVirtual, &size, nil, 0)
    return status != 0 || isVirtual == 0
  }()

  static func canPlay(_ codecs: [String]) -> Bool {
    !codecs.contains("libsvtav1")
      || isRealMac && VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
  }

  static func make(_ url: URL, _ arguments: [String]) async throws {
    let result = try await ToolProcess.run(
      try Tools.locate().ffmpeg,
      ["-v", "error", "-nostdin", "-y"] + arguments + [url.path(percentEncoded: false)])
    try #require(result.status == 0, "\(result.errors)")
  }

  static func run(_ tool: String, _ arguments: [String]) async throws {
    let result = try await ToolProcess.run(URL(filePath: tool), arguments)
    try #require(result.status < 2, "\(result.errors)")
  }
}

struct Converted {
  let url: URL
  let plan: ConversionPlan
  let report: ConversionReport
  let moov: MP4Box

  func labels(_ kind: FourCC) -> [MP4Box] {
    moov.children.filter { $0.handler == kind }
  }
}

func convert(
  _ source: URL, options: ConversionOptions = ConversionOptions()
) async throws -> Converted {
  let context = ConversionContext(
    tools: try Tools.locate(), options: options, log: RunLog(disabled: ()))
  let destination = source.deletingPathExtension().appendingPathExtension("out.mp4")
  let plan = try await ConversionPlanner.plan(source, to: destination, context)
  let (finished, report) = try await Converter.convert(plan, context) { _ in }
  let moov = try #require(try MP4Finalizer.readIndex(ReadableFile(destination)))
  return Converted(url: destination, plan: finished, report: report, moov: moov)
}

struct Decoded {
  var frameTimes: [Double] = []
  var channels = 0
  var samples: [Float] = []

  var videoFrames: Int { frameTimes.count }

  func frequency(_ channel: Int) -> Int {
    var count = 0
    var isUp = false
    for index in stride(from: 24_000 * channels + channel, to: 72_000 * channels, by: channels) {
      guard index < samples.count else { return 0 }
      if samples[index] > 0.01, !isUp {
        isUp = true
        count += 1
      } else if samples[index] < -0.01 {
        isUp = false
      }
    }
    return count
  }

  var onset: Double {
    let first = samples.firstIndex { abs($0) > 0.05 } ?? 0
    return Double(first / max(1, channels)) / 48_000
  }
}

func decode(_ url: URL) async throws -> Decoded {
  try await DecoderLimit.shared.run { try await decodeAll(url) }
}

private func decodeAll(_ url: URL) async throws -> Decoded {
  let asset = AVURLAsset(url: url)
  var result = Decoded()
  if let track = try await asset.loadTracks(withMediaType: .video).first {
    let reader = try AVAssetReader(asset: asset)
    let provider = reader.outputProvider(
      for: AVAssetReaderTrackOutput(
        track: track,
        outputSettings: [
          kCVPixelBufferPixelFormatTypeKey as String:
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]))
    try reader.start()
    while let sample = try await provider.next() {
      if case .pixelBuffer = sample.content {
        result.frameTimes.append(sample.presentationTimeStamp.seconds)
      }
    }
  }
  if let track = try await asset.loadTracks(withMediaType: .audio).first {
    let reader = try AVAssetReader(asset: asset)
    let provider = reader.outputProvider(
      for: AVAssetReaderTrackOutput(
        track: track,
        outputSettings: [
          AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
          AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
          AVSampleRateKey: 48_000,
        ]))
    try reader.start()
    while let sample = try await provider.next() {
      if let format = sample.formatDescription?.audioStreamBasicDescription {
        result.channels = Int(format.mChannelsPerFrame)
      }
      try sample.withUnsafeSampleBuffer { buffer in
        guard let data = buffer.dataBuffer else { return }
        let bytes = try data.dataBytes()
        result.samples += unsafe bytes.withUnsafeBytes { raw in
          unsafe Array(raw.bindMemory(to: Float.self))
        }
      }
    }
  }
  return result
}
