import Foundation
import Synchronization

struct BatchProgress: Sendable {
  private struct Item {
    var size: Int
    var isPlanned = false
    var pictureWork = 0.0
    var conversionWork: Double
    var fraction = 0.0

    var total: Double { pictureWork + conversionWork }
  }

  private static let secondsPerPicture = 0.03
  private static let instantSeconds = 0.3
  private static let bytesPerSecond = 500e6

  private var items: [Item] = []
  private var highest = 0.0

  var count: Int { items.count }

  mutating func add(size: Int) {
    items.append(
      Item(size: size, conversionWork: 0.1 + Double(size) / BatchProgress.bytesPerSecond))
  }

  mutating func plan(_ index: Int, _ plan: ConversionPlan) {
    self.plan(index, pictures: plan.pictureCount, isInstant: plan.engine == .instant)
  }

  mutating func plan(_ index: Int, pictures: Int, isInstant: Bool) {
    guard items.indices.contains(index) else { return }
    items[index].isPlanned = true
    items[index].pictureWork = Double(pictures) * BatchProgress.secondsPerPicture
    if isInstant { items[index].conversionWork = BatchProgress.instantSeconds }
  }

  mutating func update(_ index: Int, _ progress: ConversionProgress) {
    guard items.indices.contains(index) else { return }
    let item = items[index]
    let done: Double
    switch progress.stage {
    case .reading: done = 0
    case .readingSubtitles(let track, let count):
      done = item.pictureWork * (Double(track - 1) + progress.fraction) / Double(max(1, count))
    case .converting: done = item.pictureWork + item.conversionWork * progress.fraction
    case .checking: done = item.total
    }
    let fraction = item.total > 0 ? min(0.99, max(0, done / item.total)) : 0
    items[index].fraction = max(item.fraction, fraction)
  }

  mutating func finish(_ index: Int) {
    guard items.indices.contains(index) else { return }
    items[index].fraction = 1
  }

  func fraction(_ index: Int) -> Double {
    items.indices.contains(index) ? items[index].fraction : 0
  }

  mutating func overall() -> Double {
    let planned = items.filter(\.isPlanned)
    let plannedSize = planned.reduce(0) { $0 + $1.size }
    let workPerByte = planned.reduce(0) { $0 + $1.total } / Double(max(1, plannedSize))
    var total = 0.0
    var done = 0.0
    for item in items {
      let isGuessed = !item.isPlanned && plannedSize > 0
      let work = isGuessed ? Double(item.size) * workPerByte : item.total
      total += work
      done += work * item.fraction
    }
    highest = max(highest, total > 0 ? done / total : 0)
    return highest
  }
}

enum TimeText {
  static func clock(_ seconds: Double) -> String {
    let whole = max(0, Int(seconds.rounded()))
    let pattern: Duration.TimeFormatStyle.Pattern =
      whole >= 3600 ? .hourMinuteSecond : .minuteSecond
    return Duration.seconds(whole).formatted(.time(pattern: pattern))
  }

  static func elapsed(_ seconds: Double) -> String {
    seconds < 60
      ? seconds.formatted(
        .number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US"))) + " s"
      : clock(seconds)
  }

  static func remaining(elapsed: Double, fraction: Double) -> Double? {
    guard elapsed > 3, fraction > 0.02, fraction < 1 else { return nil }
    return elapsed / fraction * (1 - fraction)
  }
}

extension ConversionProgress {
  var title: String {
    switch stage {
    case .reading: "Reading"
    case .readingSubtitles(let track, let count):
      if fraction == 0 {
        "Preparing to read picture subtitles"
      } else if count > 1 {
        "Reading picture subtitles, \(track) of \(count)"
      } else {
        "Reading picture subtitles"
      }
    case .converting: "Converting"
    case .checking: "Checking"
    }
  }
}

enum TerminalFeatures {
  static func supportsProgress(_ environment: [String: String]) -> Bool {
    if environment["TMUX"] != nil || environment["STY"] != nil { return false }
    if ["Apple_Terminal", "ghostty"].contains(environment["TERM_PROGRAM"]) { return true }
    return environment["TERM_FEATURES"]?.contains("P") ?? false
  }

  static func usesColor(_ environment: [String: String]) -> Bool {
    environment["NO_COLOR", default: ""].isEmpty && environment["TERM"] != "dumb"
  }

  static func width(_ scalar: Unicode.Scalar) -> Int {
    switch scalar.value {
    case 0x300...0x36F, 0x200B...0x200F, 0xFE00...0xFE0F: 0
    case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F,
      0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F300...0x1FAFF, 0x20000...0x3FFFD:
      2
    default: 1
    }
  }

  static func shorten(_ text: String, to limit: Int) -> String {
    let width = text.unicodeScalars.reduce(0) { $0 + TerminalFeatures.width($1) }
    guard width > limit else { return text }
    var output = ""
    var used = 1
    for character in text {
      used += character.unicodeScalars.reduce(0) { $0 + TerminalFeatures.width($1) }
      if used > limit { break }
      output.append(character)
    }
    return output + "…"
  }
}

final class Terminal: Sendable {
  enum Style: String {
    case green = "32"
    case yellow = "33"
    case red = "31"
    case dim = "2"
  }

  private struct State {
    var hasStatus = false
    var lastStatus = ""
    var lastPercent: Int?
    var lastDraw = ContinuousClock.now - .seconds(1)
  }

  let isInteractive: Bool
  private let usesColor: Bool
  private let showsTabProgress: Bool
  private let state = Mutex(State())

  init(environment: [String: String] = ProcessInfo.processInfo.environment) {
    isInteractive = POSIX.isTerminal(1) && environment["TERM"] != "dumb"
    usesColor = isInteractive && TerminalFeatures.usesColor(environment)
    showsTabProgress = isInteractive && TerminalFeatures.supportsProgress(environment)
  }

  func styled(_ text: String, _ style: Style) -> String {
    usesColor ? "\u{1B}[\(style.rawValue)m\(text)\u{1B}[0m" : text
  }

  func line(_ text: String) {
    state.withLock { state in
      write((state.hasStatus ? "\r\u{1B}[2K" : "") + text + "\n")
      state.hasStatus = false
      state.lastStatus = ""
    }
  }

  func status(_ text: String, overall: Double, isUrgent: Bool = false) {
    guard isInteractive else { return }
    state.withLock { state in
      let now = ContinuousClock.now
      guard isUrgent || now - state.lastDraw > .milliseconds(80) else { return }
      let shortened = TerminalFeatures.shorten(text, to: max(20, POSIX.terminalWidth() - 1))
      let percent = Int((overall * 100).rounded(.down))
      var output = ""
      if shortened != state.lastStatus { output += "\r\u{1B}[2K" + shortened }
      if showsTabProgress, percent != state.lastPercent {
        output += "\u{1B}]9;4;1;\(percent)\u{1B}\\"
        state.lastPercent = percent
      }
      state.hasStatus = true
      state.lastStatus = shortened
      state.lastDraw = now
      if !output.isEmpty { write(output) }
    }
  }

  func clear() {
    guard isInteractive else { return }
    state.withLock { state in
      var output = state.hasStatus ? "\r\u{1B}[2K" : ""
      if showsTabProgress, state.lastPercent != nil { output += "\u{1B}]9;4;0;\u{1B}\\" }
      state = State()
      if !output.isEmpty { write(output) }
    }
  }

  private func write(_ text: String) {
    try? FileHandle.standardOutput.write(contentsOf: Data(text.utf8))
  }

  static func error(_ text: String) {
    try? FileHandle.standardError.write(contentsOf: Data((text + "\n").utf8))
  }
}
