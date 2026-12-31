struct BitReader {
  let bytes: [UInt8]
  private(set) var position = 0

  init(escaped source: some Sequence<UInt8>) {
    var clean: [UInt8] = []
    var zeros = 0
    for byte in source {
      if zeros >= 2, byte == 3 {
        zeros = 0
        continue
      }
      zeros = byte == 0 ? zeros + 1 : 0
      clean.append(byte)
    }
    bytes = clean
  }

  mutating func bits(_ count: Int) throws -> Int {
    guard count <= 32, position + count <= bytes.count * 8 else {
      throw QuickMP4Error("The video data ends too early.")
    }
    var value = 0
    for _ in 0..<count {
      value = value << 1 | Int(bytes[position >> 3] >> (7 - position & 7) & 1)
      position += 1
    }
    return value
  }

  mutating func flag() throws -> Bool { try bits(1) == 1 }

  mutating func align() throws {
    guard try bits(-position & 7) == 0 else {
      throw QuickMP4Error("The video data is damaged.")
    }
  }

  mutating func unsigned() throws -> Int {
    var zeros = 0
    while try !flag() {
      zeros += 1
      guard zeros <= 32 else { throw QuickMP4Error("The video data is damaged.") }
    }
    return (1 << zeros) - 1 + (try bits(zeros))
  }

  mutating func signed() throws -> Int {
    let value = try unsigned()
    return value & 1 == 1 ? (value + 1) / 2 : -(value / 2)
  }
}
