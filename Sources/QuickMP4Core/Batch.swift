import Foundation
import Synchronization

enum FileConversion {
  struct Result: Sendable {
    var plan: ConversionPlan
    var report: ConversionReport
  }

  static func run(
    _ job: FileJob, _ context: ConversionContext,
    onPlan: @Sendable (ConversionPlan) -> Void,
    onProgress: @escaping @Sendable (ConversionProgress) -> Void
  ) async throws -> Result {
    context.log.write("\n\(job.source.path(percentEncoded: false))")
    onProgress(ConversionProgress(stage: .reading, fraction: 0))
    try await download(job.source, context.log)
    let plan = try await ConversionPlanner.plan(job.source, to: job.destination, context)
    onPlan(plan)
    context.log.write(([Summary.method(plan)] + Summary.lines(plan)).joined(separator: "\n"))
    var folders = OutputFolders()
    defer { folders.removeEmpty() }
    try folders.create(job.destination.deletingLastPathComponent())
    let (finished, report) = try await Converter.convert(plan, context, onProgress: onProgress)
    context.log.write("Saved \(report.destination.path(percentEncoded: false))")
    return Result(plan: finished, report: report)
  }

  private static func download(_ source: URL, _ log: RunLog) async throws {
    let path = source.resolvingSymlinksInPath().path(percentEncoded: false)
    guard POSIX.isInCloudOnly(path) else { return }
    log.write("Downloading from iCloud")
    try? FileManager.default.startDownloadingUbiquitousItem(at: source.resolvingSymlinksInPath())
    while POSIX.isInCloudOnly(path) { try await Task.sleep(for: .milliseconds(500)) }
  }
}

final class BatchMeter: Sendable {
  private struct State {
    var progress = BatchProgress()
    var fileStart: [Int: ContinuousClock.Instant] = [:]
  }

  private let jobs: [FileJob]
  private let terminal: Terminal
  private let start = ContinuousClock.now
  private let state = Mutex(State())

  init(_ jobs: [FileJob], _ terminal: Terminal) {
    self.jobs = jobs
    self.terminal = terminal
    state.withLock { state in
      for job in jobs { state.progress.add(size: job.action == .convert ? job.size : 0) }
    }
  }

  func plan(_ index: Int, _ plan: ConversionPlan) {
    state.withLock { $0.progress.plan(index, plan) }
  }

  func finish(_ index: Int) {
    state.withLock { $0.progress.finish(index) }
  }

  func update(_ index: Int, _ progress: ConversionProgress) {
    let (file, overall) = state.withLock { state in
      state.progress.update(index, progress)
      return (state.progress.fraction(index), state.progress.overall())
    }
    var parts = [progress.title]
    if file > 0 { parts.append("\(Int(file * 100))%") }
    if progress.stage == .converting, let speed = progress.speed, speed >= 1 {
      parts.append("\(Int(speed))x")
    }
    let elapsed = (ContinuousClock.now - start) / .seconds(1)
    if let left = TimeText.remaining(elapsed: elapsed, fraction: overall) {
      parts.append("\(TimeText.clock(left)) left")
    }
    let details = parts.joined(separator: "  ")
    let count = jobs.count > 1 ? "[\(index + 1)/\(jobs.count)] " : ""
    let room = max(12, POSIX.terminalWidth() - details.count - count.count - 4)
    let name = TerminalFeatures.shorten(jobs[index].source.lastPathComponent, to: room)
    terminal.status(
      "\(count)\(name)  \(details)", overall: overall, isUrgent: progress.fraction == 0)
  }
}
