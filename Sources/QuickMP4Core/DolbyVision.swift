import Foundation

struct DolbyVisionUnavailable: Error, Equatable {
  let reason: String

  init(_ reason: String) {
    self.reason = reason
  }
}

enum DolbyVisionAction: Equatable, Sendable {
  case keep
  case convert(level: Int)
  case remove
}

struct DolbyVisionMetadata {
  struct Result: Equatable {
    var unit: [UInt8]
    var hadFullLayer: Bool
  }

  private static let unitHeader: [UInt8] = [0x7C, 0x01]
  private static let prefix: UInt8 = 0x19
  private static let terminator: UInt8 = 0x80
  private static let trailerSize = 5
  private static let mostPieces = 8
  private static let mostBlocks = 64
  private static let smallestExtension = 16
  private static let colorMatrices: [(value: Int, width: Int)] =
    [9574, 0, 13802, 9574, -1540, -5348, 9574, 17610, 0].map { ($0, 16) }
    + [16_777_216, 134_217_728, 134_217_728].map { ($0, 32) }
    + [7222, 8771, 390, 2654, 12430, 1300, 0, 422, 15962].map { ($0, 16) }

  private static let checksums: [UInt32] = (0..<256).map { index in
    (0..<8).reduce(UInt32(index) << 24) { value, _ in
      value << 1 ^ (value >> 31 == 1 ? 0x04C1_1DB7 : 0)
    }
  }

  private var reader: BitReader
  private var writer = BitWriter()
  private let end: Int
  private var baseDepth = 0
  private var layerDepth = 0
  private var hasIntegerParts = true
  private var fractionBits = 0

  static func profile81(_ unit: ArraySlice<UInt8>) throws -> Result {
    guard unit.starts(with: unitHeader) else { throw damaged }
    do {
      var metadata = try DolbyVisionMetadata(unit.dropFirst(unitHeader.count))
      return try metadata.convert()
    } catch is QuickMP4Error {
      throw damaged
    }
  }

  static func checksum(_ bytes: some Sequence<UInt8>) -> UInt32 {
    bytes.reduce(.max) { $0 << 8 ^ checksums[Int($0 >> 24 ^ UInt32($1))] }
  }

  private static var damaged: DolbyVisionUnavailable {
    DolbyVisionUnavailable("its Dolby Vision data is damaged")
  }

  private static var unknown: DolbyVisionUnavailable {
    DolbyVisionUnavailable("its Dolby Vision data is an unknown kind")
  }

  private init(_ escaped: ArraySlice<UInt8>) throws {
    reader = BitReader(escaped: escaped)
    let bytes = reader.bytes
    let size = (bytes.lastIndex { $0 != 0 } ?? -1) + 1
    guard size > DolbyVisionMetadata.trailerSize + 1, bytes[0] == DolbyVisionMetadata.prefix,
      bytes[size - 1] == DolbyVisionMetadata.terminator
    else { throw DolbyVisionMetadata.damaged }
    end = size - DolbyVisionMetadata.trailerSize
    let stored = UInt32(try bytes.integer(at: end, bytes: 4))
    guard DolbyVisionMetadata.checksum(bytes[1..<end]) == stored else {
      throw DolbyVisionMetadata.damaged
    }
  }

  private mutating func convert() throws -> Result {
    try copy(8)
    guard try copy(6) == 2, try copy(11) & 0x700 == 0, try copy(4) == 1, try copy(4) == 0,
      try copy(1) == 1
    else { throw DolbyVisionMetadata.unknown }
    try copy(1)
    let coefficientType = try copy(2)
    guard coefficientType < 2 else { throw DolbyVisionMetadata.unknown }
    hasIntegerParts = coefficientType == 0
    fractionBits = hasIntegerParts ? try copyUnsigned() : 32
    try copy(3)
    baseDepth = try copyUnsigned() + 8
    layerDepth = try copyUnsigned() & 0xFF + 8
    try copyUnsigned()
    guard fractionBits <= 32, baseDepth == 10, layerDepth == 10 else {
      throw DolbyVisionMetadata.unknown
    }
    try copy(1)
    let isCompressed = try copy(3) == 1
    _ = try reader.bits(1)
    let hasLayer = try !reader.flag()
    writer.bits(0b01, 2)
    let hasColors = try copy(1) == 1
    var hadFullLayer = false
    if try copy(1) == 1 {
      try copyUnsigned()
    } else {
      hadFullLayer = try convertMapping(hasLayer: hasLayer)
    }
    if hasColors { try convertColors(isCompressed: isCompressed) }
    try reader.align()
    while reader.position < end * 8 { try copy(8) }
    guard reader.position == end * 8 else { throw DolbyVisionMetadata.damaged }
    writer.align()
    writer.bits(Int(DolbyVisionMetadata.checksum(writer.bytes.dropFirst())), 32)
    writer.bits(Int(DolbyVisionMetadata.terminator), 8)
    return Result(
      unit: DolbyVisionMetadata.unitHeader + DolbyVisionMetadata.escaped(writer.bytes),
      hadFullLayer: hadFullLayer)
  }

  private mutating func convertMapping(hasLayer: Bool) throws -> Bool {
    for _ in 0..<3 { try copyUnsigned() }
    let start = writer
    var pieces: [Int] = []
    for _ in 0..<3 {
      let count = try copyUnsigned() + 1
      guard count <= DolbyVisionMetadata.mostPieces else { throw DolbyVisionMetadata.damaged }
      pieces.append(count)
      for _ in 0...count { try copy(baseDepth) }
    }
    if hasLayer {
      guard try reader.bits(3) == 0 else { throw DolbyVisionMetadata.unknown }
      _ = try reader.bits(2 * baseDepth)
    }
    for _ in 0..<2 {
      _ = try reader.unsigned()
      writer.unsigned(0)
    }
    for count in pieces {
      for _ in 0..<count { try copyCurve() }
    }
    guard hasLayer, try skipLayer() else { return false }
    writer = start
    writeStraightCurves()
    return true
  }

  private mutating func copyCurve() throws {
    let coefficients: Int
    switch try copyUnsigned() {
    case 0:
      let order = try copyUnsigned() + 1
      guard order <= 2 else { throw DolbyVisionMetadata.damaged }
      if order == 1, try copy(1) == 1 { throw DolbyVisionMetadata.unknown }
      coefficients = order + 1
    case 1:
      let order = try copy(2) + 1
      guard order <= 3 else { throw DolbyVisionMetadata.damaged }
      coefficients = 1 + 7 * order
    default:
      throw DolbyVisionMetadata.damaged
    }
    for _ in 0..<coefficients {
      if hasIntegerParts { try copyUnsigned() }
      try copy(fractionBits)
    }
  }

  private mutating func writeStraightCurves() {
    for _ in 0..<3 {
      writer.unsigned(0)
      writer.bits(0, baseDepth)
      writer.bits(1 << baseDepth - 1, baseDepth)
    }
    for _ in 0..<2 { writer.unsigned(0) }
    for _ in 0..<3 {
      writer.unsigned(0)
      writer.unsigned(0)
      writer.bits(0, 1)
      if hasIntegerParts {
        writer.unsigned(0)
        writer.bits(0, fractionBits)
        writer.unsigned(1)
        writer.bits(0, fractionBits)
      } else {
        writer.bits(0, 32)
        writer.bits(Int(Float(1).bitPattern), 32)
      }
    }
  }

  private mutating func skipLayer() throws -> Bool {
    let one = hasIntegerParts ? 1 << fractionBits : Int(Float(1).bitPattern)
    var isFull = false
    for _ in 0..<3 {
      if try reader.bits(layerDepth) != 0 { isFull = true }
      for expected in [one, 0, 0] {
        let whole = hasIntegerParts ? try reader.unsigned() : 0
        let value = whole << fractionBits | (try reader.bits(fractionBits))
        if value != expected { isFull = true }
      }
    }
    return isFull
  }

  private mutating func convertColors(isCompressed: Bool) throws {
    for _ in 0..<3 { try copyUnsigned() }
    if !isCompressed {
      for (value, width) in DolbyVisionMetadata.colorMatrices {
        _ = try reader.bits(width)
        writer.bits(value, width)
      }
      for width in [16, 16, 16, 32, 5] { try copy(width) }
      _ = try reader.bits(2)
      writer.bits(0, 2)
      for width in [2, 2, 12, 12, 10] { try copy(width) }
    }
    try copyBlocks()
    if end * 8 - reader.position >= DolbyVisionMetadata.smallestExtension { try copyBlocks() }
  }

  private mutating func copyBlocks() throws {
    let count = try copyUnsigned()
    guard count <= DolbyVisionMetadata.mostBlocks else { throw DolbyVisionMetadata.damaged }
    try reader.align()
    writer.align()
    for _ in 0..<count {
      let size = try copyUnsigned()
      try copy(8)
      guard size * 8 <= end * 8 - reader.position else { throw DolbyVisionMetadata.damaged }
      for _ in 0..<size { try copy(8) }
    }
  }

  @discardableResult
  private mutating func copy(_ width: Int) throws -> Int {
    let value = try reader.bits(width)
    writer.bits(value, width)
    return value
  }

  @discardableResult
  private mutating func copyUnsigned() throws -> Int {
    let value = try reader.unsigned()
    writer.unsigned(value)
    return value
  }

  private static func escaped(_ bytes: [UInt8]) -> [UInt8] {
    var result: [UInt8] = []
    result.reserveCapacity(bytes.count + 16)
    var zeros = 0
    for byte in bytes {
      if zeros == 2, byte <= 3 {
        result.append(3)
        zeros = 0
      }
      zeros = byte == 0 ? zeros + 1 : 0
      result.append(byte)
    }
    return result
  }
}

struct DolbyVisionConverter {
  struct Result: Equatable, Sendable {
    var frames = 0
    var fullLayerFrames = 0
    var bytesWritten = 0
  }

  private static let metadataUnit: UInt8 = 62
  private static let layerUnit: UInt8 = 63
  private static let visualHeader = 78

  static func convert(_ moov: inout MP4Box, media: URL, level: Int) throws -> Result {
    guard let position = moov.children.firstIndex(where: { $0.handler == "vide" }) else {
      throw DolbyVisionUnavailable("its video can't be found")
    }
    let table = try SampleTable(moov.children[position])
    guard table.descriptionCount == 1 else {
      throw DolbyVisionUnavailable("its video settings change")
    }
    let lengthSize = CodedVideo(
      try moov.children[position].require("mdia", "minf", "stbl", "stsd")
    ).lengthSize
    let source = try ReadableFile(media)
    let output = try WritableFile(existing: media)
    var result = Result()
    var sizes = table.sizes
    for sample in sizes.indices {
      try Task.checkCancellation()
      let offset = table.offsets[sample]
      let (kept, tail, hadFullLayer) = try rewrite(
        source, offset: offset, size: sizes[sample], lengthSize: lengthSize)
      try output.write(tail, at: offset + kept)
      sizes[sample] = kept + tail.count
      result.frames += 1
      result.fullLayerFrames += hadFullLayer ? 1 : 0
      result.bytesWritten += tail.count
    }
    try moov.children[position].update("mdia", "minf", "stbl") { box in
      box.removeAll(["stsz", "stz2", "stsc", "stco", "co64"])
      box.children.append(MP4Table.sizes(sizes))
      box.children.append(MP4Table.oneSamplePerChunk([(0, 1)]))
      box.children.append(MP4Table.offsets(table.offsets))
    }
    try MP4Finalizer.updateSampleEntries(&moov.children[position]) { entry in
      guard entry.data.count >= visualHeader else { return }
      var boxes = try MP4Box.parse(Array(entry.data[visualHeader...]))
      boxes.removeAll { ["dvcC", "dvvC", "dvwC", "hvcE"].contains($0.type) }
      boxes.append(configuration(level: level))
      entry.data = Array(entry.data[..<visualHeader]) + boxes.flatMap { $0.serialized() }
    }
    return result
  }

  private static func configuration(level: Int) -> MP4Box {
    let profile = 8
    let compatibility = 1
    let hasMetadataAndBase = 0b101
    var data: [UInt8] = [1, 0]
    data.add16(profile << 9 | level << 3 | hasMetadataAndBase)
    data.append(UInt8(compatibility << 4))
    data += [UInt8](repeating: 0, count: 19)
    return MP4Box("dvvC", data)
  }

  private static func rewrite(
    _ file: ReadableFile, offset: Int, size: Int, lengthSize: Int
  ) throws -> (kept: Int, tail: [UInt8], hadFullLayer: Bool) {
    var position = 0
    var kept: Int?
    var tail: [UInt8] = []
    var hadFullLayer = false
    var hasMetadata = false
    while position < size {
      let head = try file.read(at: offset + position, count: min(lengthSize + 1, size - position))
      let length = try Int(head.integer(at: 0, bytes: lengthSize))
      let next = position + lengthSize + length
      guard length > 0, next <= size else {
        throw DolbyVisionUnavailable("one of its frames is damaged")
      }
      let type = head[lengthSize] >> 1 & 63
      if type == metadataUnit || type == layerUnit { kept = kept ?? position }
      if type == metadataUnit {
        let unit = try file.read(at: offset + position + lengthSize, count: length)
        let converted = try DolbyVisionMetadata.profile81(unit[...])
        for shift in (0..<lengthSize).reversed() {
          tail.append(UInt8(truncatingIfNeeded: converted.unit.count >> (8 * shift)))
        }
        tail += converted.unit
        hasMetadata = true
        hadFullLayer = converted.hadFullLayer
      } else if type != layerUnit, kept != nil {
        tail += try file.read(at: offset + position, count: next - position)
      }
      position = next
    }
    guard hasMetadata, let kept else {
      throw DolbyVisionUnavailable("some frames have no Dolby Vision data")
    }
    guard kept + tail.count <= size else {
      throw DolbyVisionUnavailable("its Dolby Vision data doesn't fit")
    }
    return (kept, tail, hadFullLayer)
  }
}
