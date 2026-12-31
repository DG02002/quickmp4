struct BitWriter {
  private(set) var bytes: [UInt8] = []
  private var count = 0

  mutating func bits(_ value: Int, _ width: Int) {
    for shift in (0..<width).reversed() {
      if count & 7 == 0 { bytes.append(0) }
      bytes[count >> 3] |= UInt8(value >> shift & 1) << (7 - count & 7)
      count += 1
    }
  }

  mutating func unsigned(_ value: Int) {
    let width = Int.bitWidth - (value + 1).leadingZeroBitCount
    bits(0, width - 1)
    bits(value + 1, width)
  }

  mutating func append(_ other: BitWriter) {
    for index in 0..<other.count {
      bits(Int(other.bytes[index >> 3] >> (7 - index & 7) & 1), 1)
    }
  }

  mutating func align() { count = bytes.count * 8 }
}
