struct H264Sequence {
  var frameNumberBits = 4
  var hasSeparatePlanes = false
  var hasChroma = true
  var orderType = 0
  var orderBits = 4
  var hasOrderDeltas = false
  var referenceFrames = 1
  var isFrameOnly = true

  init(_ unit: some Collection<UInt8>) throws {
    var reader = BitReader(escaped: unit.dropFirst())
    let profile = try reader.bits(8)
    _ = try reader.bits(16)
    _ = try reader.unsigned()
    if [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].contains(profile) {
      let chroma = try reader.unsigned()
      if chroma == 3 { hasSeparatePlanes = try reader.flag() }
      hasChroma = chroma != 0 && !hasSeparatePlanes
      _ = try reader.unsigned()
      _ = try reader.unsigned()
      _ = try reader.flag()
      if try reader.flag() {
        for index in 0..<(chroma == 3 ? 12 : 8) where try reader.flag() {
          try H264Sequence.skipScalingList(&reader, count: index < 6 ? 16 : 64)
        }
      }
    }
    frameNumberBits = try reader.unsigned() + 4
    orderType = try reader.unsigned()
    if orderType == 0 {
      orderBits = try reader.unsigned() + 4
    } else if orderType == 1 {
      hasOrderDeltas = try !reader.flag()
      _ = try reader.signed()
      _ = try reader.signed()
      for _ in 0..<(try reader.unsigned()) { _ = try reader.signed() }
    }
    referenceFrames = try reader.unsigned()
    _ = try reader.flag()
    _ = try reader.unsigned()
    _ = try reader.unsigned()
    isFrameOnly = try reader.flag()
    guard frameNumberBits <= 16, orderBits <= 16 else {
      throw QuickMP4Error("The video data is damaged.")
    }
  }

  private static func skipScalingList(_ reader: inout BitReader, count: Int) throws {
    var last = 8
    var next = 8
    for _ in 0..<count {
      if next != 0 { next = (last + (try reader.signed()) + 256) % 256 }
      last = next == 0 ? last : next
    }
  }
}

struct H264Picture {
  let identifier: Int
  let sequence: Int
  let hasOrderDelta: Bool
  let activeReferences: (Int, Int)
  let isWeighted: Bool
  let bipredictiveWeights: Int
  let hasRedundantCount: Bool

  init(_ unit: some Collection<UInt8>) throws {
    var reader = BitReader(escaped: unit.dropFirst())
    identifier = try reader.unsigned()
    sequence = try reader.unsigned()
    _ = try reader.flag()
    hasOrderDelta = try reader.flag()
    guard try reader.unsigned() == 0 else {
      throw QuickMP4Error("The video uses slice groups.")
    }
    activeReferences = (try reader.unsigned() + 1, try reader.unsigned() + 1)
    isWeighted = try reader.flag()
    bipredictiveWeights = try reader.bits(2)
    _ = try reader.signed()
    _ = try reader.signed()
    _ = try reader.signed()
    _ = try reader.bits(2)
    hasRedundantCount = try reader.flag()
  }
}

struct H264References {
  struct Field {
    let frame: Int
    let isBottom: Bool
    let isReference: Bool
    let isRestart: Bool

    func isCompleted(by next: Field) -> Bool {
      frame == next.frame && isBottom != next.isBottom && !next.isRestart
        && (isReference || !next.isReference)
    }
  }

  private struct Reference {
    var frame: Int
    var fields: Int
  }

  private enum Marking {
    case sliding
    case explicit([Int])
    case reset
  }

  private struct Slice {
    var kind = 0
    var frame = 0
    var isBottom: Bool?
    var isReference = false
    var marking = Marking.sliding
    var limit = 1
    var range = 16
    var isDecodable = true

    var fields: Int { isBottom.map { $0 ? 2 : 1 } ?? 3 }
    var number: Int { isBottom == nil ? frame : 2 * frame + 1 }

    func wrapped(_ number: Int) -> Int {
      let total = isBottom == nil ? range : 2 * range
      return (number % total + total) % total
    }

    func target(_ number: Int) -> (frame: Int, fields: Int) {
      isBottom == nil
        ? (number, 3) : (number / 2, number.isMultiple(of: 2) ? 3 - fields : fields)
    }
  }

  private var sequences: [Int: H264Sequence] = [:]
  private var pictures: [Int: H264Picture] = [:]
  private var available: [Reference] = []
  private(set) var isFull = false

  mutating func learn(_ unit: ArraySlice<UInt8>) {
    guard let kind = unit.first.map({ $0 & 31 }) else { return }
    if kind == 7, let sequence = try? H264Sequence(unit) {
      var reader = BitReader(escaped: unit.dropFirst(4))
      if let identifier = try? reader.unsigned() { sequences[identifier] = sequence }
    } else if kind == 8, let picture = try? H264Picture(unit) {
      pictures[picture.identifier] = picture
    }
  }

  var hasOnlyFrames: Bool {
    !sequences.isEmpty && sequences.values.allSatisfy(\.isFrameOnly)
  }

  func field(_ unit: [UInt8]) -> Field? {
    guard let slice = try? parse(unit, after: nil, readsReferences: false),
      let isBottom = slice.isBottom
    else { return nil }
    return Field(
      frame: slice.frame, isBottom: isBottom, isReference: slice.isReference,
      isRestart: unit[0] & 31 == 5)
  }

  mutating func start() {
    available = []
    isFull = false
  }

  mutating func decodes(_ slices: [[UInt8]]) throws -> Bool {
    var current: Slice?
    for unit in slices {
      let slice = try parse(unit, after: current)
      guard slice.isDecodable else { return false }
      if let previous = current, previous.fields != slice.fields { store(previous) }
      current = slice
    }
    if let current { store(current) }
    return current != nil
  }

  private func parse(
    _ unit: [UInt8], after previous: Slice?, readsReferences: Bool = true
  ) throws -> Slice {
    guard let head = unit.first else { throw QuickMP4Error("The video data is damaged.") }
    var reader = BitReader(escaped: unit.dropFirst())
    var slice = Slice()
    slice.isReference = head >> 5 & 3 != 0
    _ = try reader.unsigned()
    slice.kind = try reader.unsigned() % 5
    guard let picture = pictures[try reader.unsigned()], let sequence = sequences[picture.sequence]
    else { throw QuickMP4Error("The video settings are missing.") }
    if sequence.hasSeparatePlanes { _ = try reader.bits(2) }
    slice.frame = try reader.bits(sequence.frameNumberBits)
    slice.range = 1 << sequence.frameNumberBits
    slice.limit = max(1, sequence.referenceFrames)
    if !sequence.isFrameOnly, try reader.flag() { slice.isBottom = try reader.flag() }
    guard readsReferences else { return slice }
    if head & 31 == 5 { _ = try reader.unsigned() }
    if sequence.orderType == 0 {
      _ = try reader.bits(sequence.orderBits)
      if picture.hasOrderDelta, slice.isBottom == nil { _ = try reader.signed() }
    } else if sequence.orderType == 1, sequence.hasOrderDeltas {
      _ = try reader.signed()
      if picture.hasOrderDelta, slice.isBottom == nil { _ = try reader.signed() }
    }
    if picture.hasRedundantCount { _ = try reader.unsigned() }

    let isSecondField = previous.map { $0.fields != slice.fields } ?? false
    let references = isSecondField ? stored(previous ?? slice, in: available) : available

    let isPredicted = slice.kind == 0 || slice.kind == 3
    let isBipredicted = slice.kind == 1
    if isBipredicted { _ = try reader.flag() }
    if isPredicted || isBipredicted {
      var active = picture.activeReferences
      if try reader.flag() {
        active.0 = try reader.unsigned() + 1
        if isBipredicted { active.1 = try reader.unsigned() + 1 }
      }
      let lists = isBipredicted ? [active.0, active.1] : [active.0]
      for count in lists {
        guard try hasReferences(count, &reader, slice, references) else {
          slice.isDecodable = false
          return slice
        }
      }
      if picture.isWeighted && isPredicted || picture.bipredictiveWeights == 1 && isBipredicted {
        try skipWeights(&reader, lists: lists, hasChroma: sequence.hasChroma)
      }
    }
    if slice.isReference { slice.marking = try marking(&reader) }
    return slice
  }

  private func hasReferences(
    _ count: Int, _ reader: inout BitReader, _ slice: Slice, _ references: [Reference]
  ) throws -> Bool {
    var length =
      slice.isBottom == nil
      ? references.count { $0.fields == 3 }
      : references.reduce(0) { $0 + $1.fields.nonzeroBitCount }
    var placed: Set<Int> = []
    if try reader.flag() {
      var number = slice.number
      while true {
        let operation = try reader.unsigned()
        if operation == 3 { break }
        guard operation < 2 else { return false }
        let difference = try reader.unsigned() + 1
        number = slice.wrapped(number + (operation == 0 ? -difference : difference))
        let (frame, fields) = slice.target(number)
        guard references.contains(where: { $0.frame == frame && $0.fields & fields == fields })
        else { return false }
        if !placed.insert(number).inserted { length += 1 }
      }
    }
    return length >= count
  }

  private func skipWeights(
    _ reader: inout BitReader, lists: [Int], hasChroma: Bool
  ) throws {
    _ = try reader.unsigned()
    if hasChroma { _ = try reader.unsigned() }
    for count in lists {
      for _ in 0..<count {
        for values in hasChroma ? [2, 4] : [2] where try reader.flag() {
          for _ in 0..<values { _ = try reader.signed() }
        }
      }
    }
  }

  private func marking(_ reader: inout BitReader) throws -> Marking {
    guard try reader.flag() else { return .sliding }
    var removed: [Int] = []
    while true {
      switch try reader.unsigned() {
      case 0: return .explicit(removed)
      case 1: removed.append(try reader.unsigned() + 1)
      case 2, 4, 6: _ = try reader.unsigned()
      case 3:
        _ = try reader.unsigned()
        _ = try reader.unsigned()
      case 5: return .reset
      default: throw QuickMP4Error("The video data is damaged.")
      }
    }
  }

  private mutating func store(_ slice: Slice) {
    available = stored(slice, in: available)
    if available.count >= slice.limit { isFull = true }
  }

  private func stored(_ slice: Slice, in references: [Reference]) -> [Reference] {
    guard slice.isReference else { return references }
    var references = references
    let last = references.last
    let isSecondField =
      slice.fields != 3 && last?.frame == slice.frame && last?.fields == 3 - slice.fields
    switch slice.marking {
    case .reset:
      references = []
    case .explicit(let differences):
      for difference in differences {
        let (frame, fields) = slice.target(slice.wrapped(slice.number - difference))
        for index in references.indices where references[index].frame == frame {
          references[index].fields &= ~fields
        }
      }
      references.removeAll { $0.fields == 0 }
    case .sliding:
      if !isSecondField, references.count >= slice.limit {
        references.removeFirst(references.count - slice.limit + 1)
      }
    }
    if isSecondField, references.last?.frame == slice.frame {
      references[references.count - 1].fields = 3
    } else {
      references.append(Reference(frame: slice.frame, fields: slice.fields))
    }
    return references
  }
}
