import Darwin
import Foundation
import Synchronization

struct ToolOutput: Sendable {
  let status: Int32
  let output: [UInt8]
  let errors: String
}

struct Tools: Sendable {
  let ffmpeg: URL
  let ffprobe: URL

  static func locate(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) throws -> Tools {
    guard let ffmpeg = find("ffmpeg", environment), let ffprobe = find("ffprobe", environment)
    else {
      throw QuickMP4Error("FFmpeg isn't installed. Install it with: brew install ffmpeg")
    }
    return Tools(ffmpeg: ffmpeg, ffprobe: ffprobe)
  }

  private static func find(_ name: String, _ environment: [String: String]) -> URL? {
    var folders: [String] = []
    if let custom = environment["QUICKMP4_FFMPEG_PATH"], !custom.isEmpty {
      folders += [custom, URL(filePath: custom).deletingLastPathComponent().path()]
    }
    folders += (environment["PATH"] ?? "").split(separator: ":").map(String.init)
    folders.append("/opt/homebrew/bin")
    return folders.lazy
      .map { URL(filePath: $0, directoryHint: .isDirectory).appending(path: name) }
      .first { url in
        let path = url.path(percentEncoded: false)
        var isFolder: ObjCBool = false
        return unsafe FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
          && !isFolder.boolValue && FileManager.default.isExecutableFile(atPath: path)
      }
  }
}

final class ToolProcess: Sendable {
  private struct State {
    var isRunning = false
    var isStopped = false
    var timedOut = false
  }

  private let process: Process
  private let state = Mutex(State())

  private init(_ tool: URL, _ arguments: [String]) {
    process = Process()
    process.executableURL = tool
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
  }

  static func run(
    _ tool: URL, _ arguments: [String], timeout: Double? = nil,
    onOutput: (@Sendable (String) -> Void)? = nil
  ) async throws -> ToolOutput {
    let runner = ToolProcess(tool, arguments)
    let result = try await withTaskCancellationHandler {
      try await runner.start(timeout: timeout, onOutput: onOutput)
    } onCancel: {
      runner.stop()
    }
    try Task.checkCancellation()
    if runner.state.withLock({ $0.timedOut }) {
      throw QuickMP4Error("\(tool.lastPathComponent) took too long to answer.")
    }
    return result
  }

  private func start(
    timeout: Double?, onOutput: (@Sendable (String) -> Void)?
  ) async throws -> ToolOutput {
    let output = Pipe()
    let errors = Pipe()
    process.standardOutput = output
    process.standardError = errors
    let collectedOutput = Mutex<[UInt8]>([])
    let collectedErrors = Mutex<[UInt8]>([])
    let status = Mutex<Int32>(0)
    let group = DispatchGroup()
    group.enter()
    process.terminationHandler = { finished in
      status.withLock { $0 = finished.terminationStatus }
      group.leave()
    }
    try state.withLock { state in
      if state.isStopped { throw CancellationError() }
      do {
        try process.run()
      } catch {
        throw QuickMP4Error(
          "Couldn't start \(process.executableURL?.lastPathComponent ?? "FFmpeg"): "
            + error.localizedDescription)
      }
      state.isRunning = true
    }
    drain(output, in: group) { data in
      if let onOutput {
        onOutput(String(decoding: data, as: UTF8.self))
      } else {
        collectedOutput.withLock { $0 += data }
      }
    }
    drain(errors, in: group) { data in collectedErrors.withLock { $0 += data } }
    if let timeout {
      DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
        self?.stop(becauseOfTimeout: true)
      }
    }
    await withCheckedContinuation { continuation in
      group.notify(queue: .global()) { continuation.resume() }
    }
    state.withLock { $0.isRunning = false }
    return ToolOutput(
      status: status.withLock { $0 },
      output: collectedOutput.withLock { $0 },
      errors: String(decoding: collectedErrors.withLock { $0 }, as: UTF8.self))
  }

  private func drain(
    _ pipe: Pipe, in group: DispatchGroup, _ body: @escaping @Sendable (Data) -> Void
  ) {
    group.enter()
    let handle = pipe.fileHandleForReading
    Thread.detachNewThread {
      while true {
        let data = handle.availableData
        if data.isEmpty { break }
        body(data)
      }
      group.leave()
    }
  }

  private func stop(becauseOfTimeout: Bool = false) {
    let identifier = state.withLock { state -> Int32? in
      state.isStopped = true
      guard state.isRunning else { return nil }
      if becauseOfTimeout { state.timedOut = true }
      return process.processIdentifier
    }
    guard let identifier else { return }
    kill(identifier, SIGTERM)
    DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in
      guard let self, self.state.withLock({ $0.isRunning }) else { return }
      kill(identifier, SIGKILL)
    }
  }
}

final class RunLog: Sendable {
  let url: URL?
  private let handle: Mutex<FileHandle?>

  init() {
    let manager = FileManager.default
    let folder = StandardPaths.logs
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let name = "\(formatter.string(from: Date())) \(getpid()).log"
    let file = folder.appending(path: name)
    try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
    RunLog.prune(folder)
    manager.createFile(atPath: file.path(percentEncoded: false), contents: nil)
    let opened = try? FileHandle(forWritingTo: file)
    url = opened == nil ? nil : file
    handle = Mutex(opened)
  }

  init(disabled: Void) {
    url = nil
    handle = Mutex(nil)
  }

  func write(_ text: String) {
    handle.withLock { handle in
      try? handle?.write(contentsOf: Data((text + "\n").utf8))
    }
  }

  private static func prune(_ folder: URL) {
    let manager = FileManager.default
    let files =
      (try? manager.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    let dated = files.filter { $0.pathExtension == "log" }.map { url in
      let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
      return (url, values?.contentModificationDate ?? .distantPast)
    }.sorted { $0.1 > $1.1 }
    let oldest = Date(timeIntervalSinceNow: -14 * 86_400)
    for (index, entry) in dated.enumerated() where index >= 49 || entry.1 < oldest {
      try? manager.removeItem(at: entry.0)
    }
  }
}
