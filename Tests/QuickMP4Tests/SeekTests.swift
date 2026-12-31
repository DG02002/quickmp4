import AVFoundation
import Foundation
import Testing

@testable import QuickMP4Core

struct FieldVideo {
  private struct Bits {
    private var bytes: [UInt8] = []
    private var used = 0

    mutating func add(_ value: Int, _ count: Int) {
      for shift in (0..<count).reversed() {
        if used.isMultiple(of: 8) { bytes.append(0) }
        bytes[bytes.count - 1] |= UInt8(value >> shift & 1) << (7 - used % 8)
        used += 1
      }
    }

    mutating func code(_ values: Int...) {
      for value in values {
        let size = Int.bitWidth - (value + 1).leadingZeroBitCount
        add(value + 1, 2 * size - 1)
      }
    }

    mutating func align() { while !used.isMultiple(of: 8) { add(0, 1) } }

    mutating func add(sample: UInt8, count: Int) {
      bytes += [UInt8](repeating: sample, count: count)
      used += 8 * count
    }

    mutating func unit(_ header: UInt8) -> [UInt8] {
      add(1, 1)
      align()
      var result: [UInt8] = [0, 0, 0, 1, header]
      var zeros = 0
      for byte in bytes {
        if zeros >= 2, byte <= 3 {
          result.append(3)
          zeros = 0
        }
        result.append(byte)
        zeros = byte == 0 ? zeros + 1 : 0
      }
      return result
    }
  }

  static func stream(frames: Int) -> [UInt8] {
    (0..<frames).flatMap { frame in
      settings + field(frame, isBottom: false) + field(frame, isBottom: true)
    }
  }

  private static var settings: [UInt8] {
    var sequence = Bits()
    sequence.add(77, 8)
    sequence.add(0, 8)
    sequence.add(30, 8)
    sequence.code(0, 0, 0, 0, 1)
    sequence.add(0, 1)
    sequence.code(7, 3)
    sequence.add(0b00100, 5)
    var picture = Bits()
    picture.code(0, 0)
    picture.add(0, 2)
    picture.code(0, 0, 0)
    picture.add(0, 3)
    picture.code(0, 0, 0)
    picture.add(0b100, 3)
    return sequence.unit(0x67) + picture.unit(0x68)
  }

  private static func field(_ frame: Int, isBottom: Bool) -> [UInt8] {
    var slice = Bits()
    slice.code(0, 7, 0)
    slice.add(0, 4)
    slice.add(isBottom ? 0b11 : 0b10, 2)
    if !isBottom { slice.code(frame & 1) }
    slice.add(isBottom ? 1 : 0, 4)
    slice.add(0, isBottom ? 1 : 2)
    slice.code(0, 1)
    for _ in 0..<32 {
      slice.code(25)
      slice.align()
      slice.add(sample: UInt8(40 + 8 * frame), count: 256)
      slice.add(sample: 128, count: 128)
    }
    return slice.unit(isBottom ? 0x61 : 0x65)
  }
}

struct SeekTests {
  private struct Picture: Equatable {
    var time: Double
    var cells: [Int]

    func isClose(to other: Picture) -> Bool {
      abs(time - other.time) < 0.001 && zip(cells, other.cells).allSatisfy { abs($0 - $1) <= 1 }
    }
  }

  private static let sound = ["-f", "lavfi", "-i", "sine=f=440:r=48000:d=4", "-c:a", "ac3"]
  private static let video = ["-f", "lavfi", "-i", "testsrc2=s=320x180:r=24:d=4"]
  private static let openHEVC = [
    "-c:v", "libx265", "-x265-params", "log-level=none:open-gop=1:keyint=12:min-keyint=12",
  ]
  private static let openH264 = [
    "-c:v", "libx264", "-x264-params", "open-gop=1:keyint=12:min-keyint=12:bframes=3:scenecut=0",
  ]

  private static func pictures(
    _ url: URL, from start: Double = 0, limit: Int = .max
  ) async throws -> [Picture] {
    try await DecoderLimit.shared.run {
      let asset = AVURLAsset(url: url)
      let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
      let reader = try AVAssetReader(asset: asset)
      reader.timeRange = CMTimeRange(
        start: CMTime(seconds: start, preferredTimescale: 90_000), end: .positiveInfinity)
      let provider = reader.outputProvider(
        for: AVAssetReaderTrackOutput(
          track: track,
          outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String:
              kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
          ]))
      try reader.start()
      defer { reader.cancelReading() }
      var result: [Picture] = []
      while result.count < limit, let sample = try await provider.next() {
        guard case .pixelBuffer(let buffer) = sample.content else { continue }
        result.append(
          Picture(
            time: sample.presentationTimeStamp.seconds,
            cells: buffer.withUnsafeBuffer { cells($0) }))
      }
      return result
    }
  }

  private static func cells(_ buffer: CVPixelBuffer) -> [Int] {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = unsafe CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return [] }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    let width = CVPixelBufferGetWidth(buffer) / 8
    let height = CVPixelBufferGetHeight(buffer) / 8
    return (0..<64).map { cell in
      var sum = 0
      for row in cell / 8 * height..<(cell / 8 + 1) * height {
        for column in cell % 8 * width..<(cell % 8 + 1) * width {
          sum += Int(unsafe base.load(fromByteOffset: row * stride + column, as: UInt8.self))
        }
      }
      return sum / (width * height)
    }
  }

  @Test(arguments: [
    openH264, openHEVC, ["-c:v", "mpeg2video", "-q:v", "3", "-g", "12", "-bf", "2"],
  ])
  func showsTheRightPictureAfterASeek(_ codec: [String]) async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    try await Fixture.make(source, Self.video + Self.sound + codec)
    for usesOnlyFFmpeg in [true, false] {
      let result = try await convert(
        source, options: ConversionOptions(overwrite: true, usesOnlyFFmpeg: usesOnlyFFmpeg))
      let table = try result.labels("vide")[0].require("mdia", "minf", "stbl")
      #expect(try table.require("stps").data.u32(4) >= 2)
      let all = try await Self.pictures(result.url)
      #expect(all.count == 96)
      for index in stride(from: 3, to: 96, by: 7) {
        let time = all[index].time + 0.005
        let found = try await Self.pictures(result.url, from: time, limit: 1)
        let expected = Picture(time: time, cells: all[index].cells)
        #expect(try #require(found.first).isClose(to: expected), "frame \(index)")
      }
    }
  }

  @Test(arguments: [openH264, openHEVC], [5, 12])
  func startsAtTheFirstPictureThatCanBeShown(_ codec: [String], skipped: Int) async throws {
    let folder = try TestFolder()
    let original = folder.file("a.mkv")
    let source = folder.file("b.mkv")
    try await Fixture.make(original, Self.video + Self.sound + codec)
    try await MatroskaBuilder(skippedFrames: skipped).write(original, to: source)
    let whole = try await Self.pictures(try await convert(original).url)
    for usesOnlyFFmpeg in [true, false] {
      let result = try await convert(
        source, options: ConversionOptions(overwrite: true, usesOnlyFFmpeg: usesOnlyFFmpeg))
      let last = try await Self.pictures(result.url).suffix(60)
      #expect(last.count == 60)
      #expect(zip(last, whole.suffix(60)).allSatisfy { $0.isClose(to: $1) })
    }
  }

  @Test(arguments: [true, false])
  func joinsHalfPictures(hasSound: Bool) async throws {
    let folder = try TestFolder()
    let stream = folder.file("a.h264")
    let source = folder.file("a.mkv")
    try Data(FieldVideo.stream(frames: 20)).write(to: stream)
    let sound = hasSound ? ["-f", "lavfi", "-i", "sine=f=440:r=48000:d=0.8", "-c:a", "ac3"] : []
    try await Fixture.make(
      source,
      ["-r", "50", "-i", stream.path(percentEncoded: false)] + sound
        + ["-c:v", "copy", "-bsf:v", "setts=pts=N/50/TB:dts=N/50/TB"])
    let packets = try await ZeroCopyTests.packets(source, "v:0")
    #expect(packets.count == 40)
    for usesOnlyFFmpeg in [true, false] {
      let result = try await convert(
        source, options: ConversionOptions(overwrite: true, usesOnlyFFmpeg: usesOnlyFFmpeg))
      #expect((result.report.engine == .instant) != usesOnlyFFmpeg)
      let pictures = try await Self.pictures(result.url)
      #expect(pictures.count == 20)
      for (index, picture) in pictures.enumerated() {
        let expected = Picture(
          time: Double(index) / 25, cells: [Int](repeating: 40 + 8 * index, count: 64))
        #expect(picture.isClose(to: expected), "\(index): \(picture)")
      }
    }
  }

  @Test func refusesVideoThatStopsAfterItsFirstPictures() async throws {
    let folder = try TestFolder()
    let original = folder.file("a.mkv")
    let source = folder.file("b.mkv")
    try await Fixture.make(original, Fixture.video + Fixture.h264 + ["-g", "250"])
    try await MatroskaBuilder(damagedFrames: 2..<48).write(original, to: source)
    await #expect(throws: QuickMP4Error.self) { _ = try await convert(source) }
    #expect(try folder.names() == ["a.mkv", "b.mkv"])
  }

  @Test func warnsAboutADamagedPart() async throws {
    let folder = try TestFolder()
    let original = folder.file("a.mkv")
    let source = folder.file("b.mkv")
    try await Fixture.make(original, Fixture.video + Fixture.h264 + ["-g", "12"])
    try await MatroskaBuilder(damagedFrames: 12..<24).write(original, to: source)
    let result = try await convert(source)
    #expect(result.report.notes == ["macOS can't play some parts of this video."])
  }

  @Test(.enabled(if: Fixture.canPlay(["libsvtav1"])))
  func dropsTheWrongAV1FrameTable() async throws {
    let folder = try TestFolder()
    let source = folder.file("a.mkv")
    try await Fixture.make(source, Self.video + ["-c:v", "libsvtav1", "-preset", "12"])
    let result = try await convert(source, options: ConversionOptions(usesOnlyFFmpeg: true))
    let table = try result.labels("vide")[0].require("mdia", "minf", "stbl")
    #expect(table.first("sdtp") == nil)
  }
}
