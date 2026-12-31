import Foundation
import Synchronization

@MainActor
final class ConversionQueue {
  enum State: Equatable {
    case waiting
    case running
    case saved
    case skipped
    case failed(String)
    case canceled

    var isFinished: Bool { self != .waiting && self != .running }
  }

  struct Entry {
    var job: FileJob
    var state: State
    var details = ""
    var round = 0
    var position = 0
  }

  typealias Convert =
    @Sendable (
      FileJob, @escaping @Sendable (ConversionPlan) -> Void,
      @escaping @Sendable (ConversionProgress) -> Void
    ) async throws -> Void

  private struct Updates {
    var plan: ConversionPlan?
    var progress: ConversionProgress?
  }

  private(set) var entries: [Entry] = []
  private(set) var progress = ConversionProgress(stage: .reading, fraction: 0)
  private(set) var overall = 0.0
  var onChange: () -> Void = {}

  private let convert: Convert
  private let updates = Mutex(Updates())
  private var meter = BatchProgress()
  private var round = 0
  private var roundStart = ContinuousClock.now
  private var worker: Task<Void, Never>?
  private var conversion: Task<Void, any Error>?
  private var additions: Task<Void, Never>?

  init(convert: @escaping Convert) {
    self.convert = convert
  }

  var current: Int? { entries.firstIndex { $0.state == .running } }
  var waiting: [Entry] { entries.filter { $0.state == .waiting } }
  var isBusy: Bool { entries.contains { !$0.state.isFinished } }
  var roundEntries: [Entry] { entries.filter { $0.round == round } }

  var savedFiles: [URL] {
    entries.filter { $0.state == .saved }.map(\.job.destination)
  }

  var canRetry: Bool {
    !isBusy
      && entries.contains {
        if case .failed = $0.state { return true }
        return $0.state == .canceled
      }
  }

  var timeLeft: Double? {
    TimeText.remaining(
      elapsed: (ContinuousClock.now - roundStart) / .seconds(1), fraction: overall)
  }

  func add(_ paths: [String]) {
    let previous = additions
    additions = Task {
      await previous?.value
      let reserved = entries.filter { !$0.state.isFinished }.map(\.job.destination)
      add(await ConversionQueue.plan(paths, reserved))
    }
  }

  @concurrent private static func plan(_ paths: [String], _ reserved: [URL]) async -> [FileJob] {
    (try? BatchPlanner.jobs(paths, output: nil, overwrite: false, reserved: reserved)) ?? []
  }

  func add(_ jobs: [FileJob]) {
    let active = Set(entries.filter { !$0.state.isFinished }.map(\.job.source))
    let fresh = jobs.filter { !active.contains($0.source) }
    startRoundIfIdle()
    let sources = Set(fresh.map(\.source))
    entries.removeAll { $0.state.isFinished && sources.contains($0.job.source) }
    for job in fresh {
      let state: State =
        switch job.action {
        case .convert: .waiting
        case .skip: .skipped
        case .fail(let reason): .failed(reason)
        }
      entries.append(Entry(job: job, state: state, round: round, position: meter.count))
      meter.add(size: job.action == .convert ? job.size : 0)
      if state.isFinished { meter.finish(meter.count - 1) }
    }
    onChange()
    work()
  }

  func retry() {
    guard canRetry else { return }
    startRoundIfIdle()
    for index in entries.indices {
      switch entries[index].state {
      case .failed, .canceled:
        entries[index].state = .waiting
        entries[index].job.action = .convert
        entries[index].details = ""
        entries[index].round = round
        entries[index].position = meter.count
        meter.add(size: entries[index].job.size)
      default: break
      }
    }
    onChange()
    work()
  }

  func cancelCurrent() { conversion?.cancel() }

  func cancelAll() {
    for index in entries.indices where entries[index].state == .waiting {
      entries[index].state = .canceled
      meter.finish(entries[index].position)
    }
    conversion?.cancel()
    onChange()
  }

  func finishWork() async {
    await additions?.value
    await worker?.value
  }

  func refresh() {
    let latest = updates.withLock { updates in
      defer { updates.plan = nil }
      return updates
    }
    guard let index = current else { return }
    if let plan = latest.plan {
      meter.plan(entries[index].position, plan)
      entries[index].details = Summary.short(plan)
    }
    if let progress = latest.progress {
      self.progress = progress
      meter.update(entries[index].position, progress)
    }
    overall = meter.overall()
  }

  var currentFraction: Double {
    current.map { meter.fraction(entries[$0].position) } ?? 0
  }

  private func startRoundIfIdle() {
    guard !isBusy else { return }
    round += 1
    meter = BatchProgress()
    overall = 0
    roundStart = .now
  }

  private func work() {
    guard worker == nil else { return }
    worker = Task {
      let activity = ProcessInfo.processInfo.beginActivity(
        options: [.idleSystemSleepDisabled, .userInitiated], reason: "Converting videos")
      while let index = entries.firstIndex(where: { $0.state == .waiting }) {
        await run(entries[index].job, at: index)
      }
      ProcessInfo.processInfo.endActivity(activity)
      worker = nil
      overall = meter.overall()
      onChange()
    }
  }

  private func run(_ job: FileJob, at index: Int) async {
    entries[index].state = .running
    progress = ConversionProgress(stage: .reading, fraction: 0)
    updates.withLock { $0 = Updates() }
    onChange()
    let task = Task.detached { [convert] in
      try await convert(
        job, { plan in self.updates.withLock { $0.plan = plan } },
        { progress in self.updates.withLock { $0.progress = progress } })
    }
    conversion = task
    let state: State
    do {
      try await task.value
      state = .saved
    } catch {
      state = task.isCancelled ? .canceled : .failed(error.localizedDescription)
    }
    conversion = nil
    refresh()
    if let index = current {
      entries[index].state = state
      meter.finish(entries[index].position)
    }
    overall = meter.overall()
    onChange()
  }
}
