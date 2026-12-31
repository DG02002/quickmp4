import AppKit
import Foundation
import Synchronization
import Testing

@testable import QuickMP4Core

@MainActor
struct FinderTests {
  final class Fake: Sendable {
    let started = Mutex<[String]>([])
    let failing = Mutex<Set<String>>([])
    let isPaused = Mutex(false)

    func convert(_ job: FileJob, _ onProgress: @Sendable (ConversionProgress) -> Void) async throws
    {
      let name = job.source.lastPathComponent
      started.withLock { $0.append(name) }
      onProgress(ConversionProgress(stage: .converting, fraction: 0.5, speed: 40))
      while isPaused.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
      if failing.withLock({ $0.contains(name) }) { throw QuickMP4Error("It broke.") }
      onProgress(ConversionProgress(stage: .checking, fraction: 1))
    }
  }

  private let fake = Fake()
  private let queue: ConversionQueue

  init() {
    let fake = fake
    queue = ConversionQueue { job, _, onProgress in try await fake.convert(job, onProgress) }
  }

  private func job(_ name: String, _ action: FileJob.Action = .convert) -> FileJob {
    FileJob(
      source: URL(filePath: "/v/\(name).mkv"), destination: URL(filePath: "/v/\(name).mp4"),
      size: 1_000_000_000, action: action)
  }

  private func wait(_ condition: () -> Bool) async throws {
    for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    #expect(condition())
  }

  private func content() -> MenuContent {
    MenuContent(queue, logFile: { nil }, onClose: {})
  }

  private func titles(_ content: MenuContent) -> [String] {
    content.rebuild()
    return content.menu.items.filter { !$0.isSeparatorItem }.map(\.title)
  }

  @Test func showsWorkAndResults() async throws {
    fake.isPaused.withLock { $0 = true }
    fake.failing.withLock { $0 = ["b.mkv"] }
    queue.add([job("a"), job("b"), job("c"), job("d", .skip)])
    try await wait { queue.current != nil && queue.progress.stage == .reading }
    let content = content()
    try await wait {
      queue.refresh()
      return queue.progress.stage == .converting
    }
    let busy = titles(content)
    #expect(busy.contains("a.mkv"))
    #expect(busy.contains { $0.hasPrefix("File 2 of 4, ") })
    #expect(busy.contains("Queue (2)"))
    #expect(busy.contains("Cancel Current File") && busy.contains("Cancel All Conversions"))
    #expect(!busy.contains("Close"))
    #expect(content.icon == .busy)
    #expect(content.menu.items.allSatisfy { $0.isSeparatorItem || $0.accessibilityLabel() != "" })
    fake.isPaused.withLock { $0 = false }
    try await wait { !queue.isBusy }
    #expect(queue.entries.map(\.state) == [.saved, .failed("It broke."), .saved, .skipped])
    let done = titles(content)
    #expect(done.contains("2 saved, 1 skipped, 1 failed"))
    #expect(done.contains("Retry") && done.contains("Close"))
    #expect(content.icon == .problem)
    #expect(content.menu.items.contains { $0.subtitle == "It broke." })

    fake.failing.withLock { $0 = [] }
    queue.retry()
    try await wait { !queue.isBusy }
    #expect(titles(content).contains("3 saved, 1 skipped"))
    #expect(fake.started.withLock { $0 } == ["a.mkv", "b.mkv", "c.mkv", "b.mkv"])
  }

  @Test func linesAreEasyToRead() async throws {
    fake.failing.withLock { $0 = ["a.mkv"] }
    queue.add([job("a")])
    try await wait { !queue.isBusy }
    let content = content()
    content.rebuild()
    let lines = content.menu.items.filter { !$0.isSeparatorItem && !$0.isEnabled }
      .compactMap { $0.view as? MenuLine }.map(\.label.attributedStringValue)
    #expect(
      lines.map(\.string) == ["QuickMP4 \(QuickMP4.version)", "1 failed", "a.mkv\nIt broke."])
    let styles = lines.map { $0.fontAttributes(in: NSRange(location: $0.length - 1, length: 1)) }
    let colors = styles.map { $0[.foregroundColor] as? NSColor }
    #expect(colors == [.labelColor, .secondaryLabelColor, .secondaryLabelColor])
    let font = styles.first?[.font] as? NSFont
    #expect(font?.fontDescriptor.symbolicTraits.contains(.bold) == true)
  }

  @Test func progressGrowsWhileFilesJoin() async throws {
    fake.isPaused.withLock { $0 = true }
    queue.add([job("a")])
    try await wait {
      queue.refresh()
      return queue.overall > 0.4
    }
    let before = queue.overall
    queue.add([job("b"), job("a"), job("c")])
    queue.refresh()
    #expect(queue.overall == before)
    #expect(queue.entries.count == 3)
    fake.isPaused.withLock { $0 = false }
    try await wait { !queue.isBusy }
    #expect(queue.overall == 1)
  }

  @Test func cancelsOneOrAll() async throws {
    fake.isPaused.withLock { $0 = true }
    queue.add([job("a"), job("b"), job("c")])
    try await wait { fake.started.withLock { $0.count } == 1 }
    queue.cancelCurrent()
    try await wait { fake.started.withLock { $0.count } == 2 }
    #expect(queue.entries.map(\.state) == [.canceled, .running, .waiting])
    queue.cancelAll()
    await queue.finishWork()
    #expect(queue.entries.map(\.state) == [.canceled, .canceled, .canceled])
    #expect(queue.canRetry)
  }

  @Test func sendsPathsThroughTheSocket() async throws {
    let folder = try TestFolder()
    let short = URL(filePath: "/tmp/quickmp4-\(UInt32.random(in: .min ... .max)).sock")
    let received = Mutex<[[String]]>([])
    #expect(!QueueSocket.send(["/a"], to: short))
    let server = try QueueSocket.Server(short) { paths in received.withLock { $0.append(paths) } }
    let paths = (0..<3000).map { "/Volumes/Ünï 'x' \"y\"/日本 \($0).mkv" }
    let isSent = await Task.detached { QueueSocket.send(paths, to: short) }.value
    #expect(isSent)
    #expect(received.withLock { $0 } == [paths])
    server.stop()
    #expect(!QueueSocket.send(["/a"], to: short))
    #expect(!POSIX.linkExists(short.path(percentEncoded: false)))
    let long = folder.file(String(repeating: "x", count: 120))
    #expect(throws: POSIXFailure.self) { try QueueSocket.Server(long) { _ in } }
  }

  @Test func installsAndRemovesTheQuickAction() throws {
    let folder = try TestFolder()
    let trash = Mutex<[String]>([])
    var action = QuickAction()
    action.workflow = folder.file("Library/Services/QuickMP4.workflow")
    action.folders = [folder.file("Support"), folder.file("Logs")]
    action.queueLock = folder.file("Support/menubar.lock")
    action.discard = { url in
      trash.withLock { $0.append(url.lastPathComponent) }
      try FileManager.default.removeItem(at: url)
    }
    #expect(try action.uninstall() == ["There was nothing to remove."])
    #expect(action.status == .missing)
    _ = try action.install()
    #expect(action.status == .current)
    _ = try action.install()
    #expect(trash.withLock { $0 }.isEmpty)
    try Data("old".utf8).write(to: action.workflow.appending(path: "Contents/document.wflow"))
    #expect(action.status == .different)
    _ = try action.install()
    #expect(action.status == .current)
    #expect(trash.withLock { $0 } == ["QuickMP4.workflow"])
    #expect(
      try FileManager.default.contentsOfDirectory(
        atPath: folder.file("Library/Services").path(percentEncoded: false))
        == ["QuickMP4.workflow"])

    let running = try FileLock(action.queueLock)
    #expect(running.tryLock())
    #expect(throws: QuickMP4Error.self) { try action.uninstall() }
    running.unlock()
    let removed = try action.uninstall()
    #expect(removed.count == 2)
    #expect(action.status == .missing)
    #expect(trash.withLock { $0 } == ["QuickMP4.workflow", "QuickMP4.workflow", "Support"])
  }

  @Test func runsTheQuickAction() async throws {
    let folder = try TestFolder()
    let output = folder.file("arguments")
    let binary = folder.file("quickmp4")
    let script = """
      #!/bin/sh
      sleep 0.3
      printf '%s\\n' "$@" > '\(output.path(percentEncoded: false)).part'
      mv '\(output.path(percentEncoded: false)).part' '\(output.path(percentEncoded: false))'
      """
    try Data(script.utf8).write(to: binary)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: binary.path(percentEncoded: false))
    var action = QuickAction()
    action.workflow = folder.file("QuickMP4.workflow")
    action.binary = binary.path(percentEncoded: false)
    _ = try action.install()
    let files = ["a b.mkv", "It's \"é\" 100%.mkv"].map(folder.file)
    for file in files { try Data().write(to: file) }
    let paths = files.map { $0.path(percentEncoded: false) }
    let input = paths.joined(separator: "\n")
    let result = try await ToolProcess.run(
      URL(filePath: "/usr/bin/automator"),
      ["-i", input, action.workflow.path(percentEncoded: false)])
    #expect(result.status == 0, "\(result.errors)")
    try await wait { POSIX.linkExists(output.path(percentEncoded: false)) }
    let text = try String(contentsOf: output, encoding: .utf8)
    #expect(text.split(separator: "\n").map(String.init) == ["--finder"] + paths)
  }
}
