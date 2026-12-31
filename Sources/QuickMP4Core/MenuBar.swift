import AppKit
import Foundation

@MainActor
final class MenuLine: NSView {
  let label = NSTextField(labelWithString: "")

  func show(_ title: String, _ subtitle: String?, isHeading: Bool) {
    let size = NSFont.menuFont(ofSize: 0).pointSize
    let font = isHeading ? NSFont.boldSystemFont(ofSize: size) : .menuFont(ofSize: size)
    let color = isHeading ? NSColor.labelColor : .secondaryLabelColor
    let text = NSMutableAttributedString(
      string: title, attributes: [.font: font, .foregroundColor: color])
    if let subtitle {
      let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
      text.append(
        NSAttributedString(
          string: "\n\(subtitle)", attributes: [.font: small, .foregroundColor: color]))
    }
    label.attributedStringValue = text
    label.sizeToFit()
    let height: Double = subtitle == nil ? 24 : 36
    label.setFrameOrigin(NSPoint(x: 14, y: (height - label.frame.height) / 2))
    setFrameSize(NSSize(width: label.frame.width + 28, height: height))
    if subviews.isEmpty { addSubview(label) }
  }
}

@MainActor
final class MenuContent: NSObject {
  enum Icon: String {
    case busy = "film"
    case done = "checkmark.circle"
    case problem = "exclamationmark.triangle"
  }

  let menu = NSMenu()
  private let queue: ConversionQueue
  private let onClose: () -> Void
  private let logFile: () -> URL?
  private let fileItem = NSMenuItem()
  private let progressItem = NSMenuItem()

  init(_ queue: ConversionQueue, logFile: @escaping () -> URL?, onClose: @escaping () -> Void) {
    self.queue = queue
    self.logFile = logFile
    self.onClose = onClose
    super.init()
    menu.autoenablesItems = false
    for item in [fileItem, progressItem] {
      item.isEnabled = false
      item.view = MenuLine()
    }
  }

  var icon: Icon {
    if queue.isBusy { return .busy }
    let hasFailure = queue.entries.contains {
      if case .failed = $0.state { return true }
      return false
    }
    return hasFailure ? .problem : .done
  }

  var iconTitle: String {
    queue.isBusy ? "\(Int(queue.overall * 100))%" : ""
  }

  var iconLabel: String {
    switch icon {
    case .busy: "QuickMP4, \(Int(queue.overall * 100)) percent done"
    case .done: "QuickMP4, finished"
    case .problem: "QuickMP4, finished with problems"
    }
  }

  func rebuild() {
    menu.removeAllItems()
    menu.addItem(information("QuickMP4 \(QuickMP4.version)", isHeading: true))
    if queue.isBusy { addProgress() } else { addSummary() }
    addProblems()
    menu.addItem(.separator())
    if queue.isBusy {
      add("Cancel Current File", #selector(cancelCurrent), isEnabled: queue.current != nil)
      add("Cancel All Conversions", #selector(cancelAll))
      menu.addItem(.separator())
    }
    add("Show in Finder", #selector(showInFinder), isEnabled: !queue.savedFiles.isEmpty)
    add("Open Log", #selector(openLog), isEnabled: logFile() != nil)
    if !queue.isBusy {
      if queue.canRetry { add("Retry", #selector(retry)) }
      menu.addItem(.separator())
      add("Close", #selector(close))
    }
    update()
  }

  func update() {
    queue.refresh()
    guard let index = queue.current else { return }
    let entry = queue.entries[index]
    set(
      fileItem, entry.job.source.lastPathComponent,
      entry.details.isEmpty ? "Reading" : entry.details)
    let files = queue.roundEntries
    let number = files.count { $0.state.isFinished } + 1
    var parts = [queue.progress.title]
    let fraction = queue.currentFraction
    if fraction > 0 { parts.append("\(Int(fraction * 100))%") }
    if queue.progress.stage == .converting, let speed = queue.progress.speed, speed >= 1 {
      parts.append("\(Int(speed))x speed")
    }
    if let left = queue.timeLeft { parts.append("\(TimeText.clock(left)) left") }
    set(
      progressItem, "File \(number) of \(files.count), \(Int(queue.overall * 100))% overall",
      parts.joined(separator: ", "))
  }

  private func set(
    _ item: NSMenuItem, _ title: String, _ subtitle: String?, isHeading: Bool = false
  ) {
    guard item.title != title || item.subtitle != subtitle else { return }
    item.title = title
    item.subtitle = subtitle
    item.setAccessibilityLabel([title, subtitle].compactMap { $0 }.joined(separator: ", "))
    (item.view as? MenuLine)?.show(title, subtitle, isHeading: isHeading)
  }

  private func addProgress() {
    menu.addItem(fileItem)
    menu.addItem(progressItem)
    let waiting = queue.waiting
    guard !waiting.isEmpty else { return }
    let item = NSMenuItem(title: "Queue (\(waiting.count))", action: nil, keyEquivalent: "")
    let list = NSMenu()
    list.autoenablesItems = false
    for entry in waiting.prefix(50) {
      list.addItem(information(entry.job.source.lastPathComponent))
    }
    if waiting.count > 50 { list.addItem(information("and \(waiting.count - 50) more")) }
    item.submenu = list
    item.setAccessibilityLabel("Queue, \(waiting.count) files waiting")
    menu.addItem(item)
  }

  private func addSummary() {
    var saved = 0
    var skipped = 0
    var failed = 0
    var canceled = 0
    for entry in queue.entries {
      switch entry.state {
      case .saved: saved += 1
      case .skipped: skipped += 1
      case .failed: failed += 1
      case .canceled: canceled += 1
      case .waiting, .running: break
      }
    }
    let parts = [
      (saved, "saved"), (skipped, "skipped"), (failed, "failed"), (canceled, "canceled"),
    ].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
    menu.addItem(information(parts.isEmpty ? "No videos found" : parts.joined(separator: ", ")))
  }

  private func addProblems() {
    var items: [NSMenuItem] = []
    for entry in queue.entries {
      switch entry.state {
      case .failed(let reason):
        items.append(information(entry.job.source.lastPathComponent, reason))
      case .skipped:
        let name = entry.job.destination.lastPathComponent
        items.append(
          information(entry.job.source.lastPathComponent, "Skipped, \(name) already exists"))
      default: break
      }
    }
    guard !items.isEmpty else { return }
    menu.addItem(.separator())
    for item in items.prefix(12) { menu.addItem(item) }
    if items.count > 12 { menu.addItem(information("and \(items.count - 12) more in the log")) }
  }

  private func information(
    _ title: String, _ subtitle: String? = nil, isHeading: Bool = false
  ) -> NSMenuItem {
    let item = NSMenuItem()
    item.isEnabled = false
    item.view = MenuLine()
    set(item, title, subtitle, isHeading: isHeading)
    return item
  }

  private func add(_ title: String, _ action: Selector, isEnabled: Bool = true) {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    item.isEnabled = isEnabled
    item.setAccessibilityLabel(title)
    menu.addItem(item)
  }

  @objc private func cancelCurrent() { queue.cancelCurrent() }
  @objc private func cancelAll() { queue.cancelAll() }
  @objc private func retry() { queue.retry() }
  @objc private func close() { onClose() }

  @objc private func showInFinder() {
    NSWorkspace.shared.activateFileViewerSelecting(queue.savedFiles)
  }

  @objc private func openLog() {
    if let url = logFile() { NSWorkspace.shared.open(url) }
  }
}

@MainActor
final class MenuBarApp: NSObject, NSApplicationDelegate {
  private let lock: FileLock
  private let log = RunLog()
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private let queue: ConversionQueue
  private var content: MenuContent?
  private var server: QueueSocket.Server?
  private var timer: Timer?
  private var signals: [any DispatchSourceSignal] = []

  private init(_ lock: FileLock) {
    self.lock = lock
    let log = log
    queue = ConversionQueue { job, onPlan, onProgress in
      let context = ConversionContext(
        tools: try Tools.locate(), options: ConversionOptions(), log: log)
      do {
        _ = try await FileConversion.run(job, context, onPlan: onPlan, onProgress: onProgress)
      } catch {
        log.write(Task.isCancelled ? "Canceled" : "Failed: \(error.localizedDescription)")
        throw error
      }
    }
    super.init()
  }

  static func run(_ paths: [String]) -> Never {
    let full = paths.map { URL(filePath: $0).absoluteURL.path(percentEncoded: false) }
    for _ in 0..<100 {
      if QueueSocket.send(full, to: StandardPaths.queueSocket) { exit(0) }
      if let lock = try? FileLock(StandardPaths.queueLock), lock.tryLock() { start(full, lock) }
      usleep(100_000)
    }
    Terminal.error("quickmp4: The menu bar queue doesn't answer.")
    exit(1)
  }

  private static func start(_ paths: [String], _ lock: FileLock) -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = MenuBarApp(lock)
    app.delegate = delegate
    delegate.launch(paths)
    withExtendedLifetime(delegate) { app.run() }
    exit(0)
  }

  private func launch(_ paths: [String]) {
    let content = MenuContent(
      queue, logFile: { [log] in log.url }, onClose: { NSApplication.shared.terminate(nil) })
    self.content = content
    item.menu = content.menu
    queue.onChange = { [weak self] in
      self?.content?.rebuild()
      self?.updateIcon()
    }
    do {
      server = try QueueSocket.Server(StandardPaths.queueSocket) { [weak self] paths in
        Task { @MainActor in self?.queue.add(paths) }
      }
    } catch {
      log.write(error.localizedDescription)
    }
    let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.queue.isBusy else { return }
        self.content?.update()
        self.updateIcon()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    signals = [SIGINT, SIGTERM, SIGHUP].map { number in
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
      source.setEventHandler { [weak self] in
        Task { @MainActor in await self?.stop() }
      }
      source.resume()
      return source
    }
    content.rebuild()
    updateIcon()
    queue.add(paths)
  }

  private func updateIcon() {
    guard let content, let button = item.button else { return }
    let image = NSImage(
      systemSymbolName: content.icon.rawValue, accessibilityDescription: content.iconLabel)
    image?.isTemplate = true
    button.image = image
    button.imagePosition = .imageLeading
    button.font = .monospacedDigitSystemFont(ofSize: 0, weight: .regular)
    if button.title != content.iconTitle { button.title = content.iconTitle }
    button.setAccessibilityLabel(content.iconLabel)
  }

  private func stop() async {
    server?.stop()
    server = nil
    queue.cancelAll()
    await queue.finishWork()
    NSApplication.shared.terminate(nil)
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    server?.stop()
    server = nil
    guard queue.isBusy else { return .terminateNow }
    queue.cancelAll()
    Task {
      await queue.finishWork()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}
