import Darwin
import Foundation
import Testing

@testable import QuickMP4Core

struct ProcessTests {
  final class Command: Sendable {
    let process = Process()
    let output = Pipe()

    init(_ arguments: [String], tools: URL? = nil, usesTerminal: Bool = false) throws {
      let products = Bundle(for: TestFolder.self).bundleURL.deletingLastPathComponent()
      let binary = products.appending(path: "quickmp4").path(percentEncoded: false)
      process.executableURL = URL(filePath: usesTerminal ? "/usr/bin/script" : binary)
      process.arguments = (usesTerminal ? ["-q", "/dev/null", binary] : []) + arguments
      var environment = ProcessInfo.processInfo.environment
      environment["TERM"] = "xterm-256color"
      environment["TERM_PROGRAM"] = "Apple_Terminal"
      if let tools {
        environment["QUICKMP4_FFMPEG_PATH"] = tools.path(percentEncoded: false)
      }
      process.environment = environment
      process.standardOutput = output
      process.standardError = output
      process.standardInput = FileHandle.nullDevice
      try process.run()
    }

    func finish() async throws -> (status: Int32, text: String) {
      let data = try await DecoderLimit.shared.run { [output] in
        try output.fileHandleForReading.readToEnd() ?? Data()
      }
      while process.isRunning { try await Task.sleep(for: .milliseconds(10)) }
      return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
  }

  private static func source(_ folder: TestFolder) async throws -> URL {
    let source = folder.file("a.mkv")
    try await Fixture.make(
      source, Fixture.video + Fixture.tone + Fixture.h264 + ["-c:a", "pcm_f64le"])
    return source
  }

  @Test func showsProgressInATerminal() async throws {
    let folder = try TestFolder()
    let source = try await Self.source(folder)
    let command = try Command([source.path(percentEncoded: false)], usesTerminal: true)
    let result = try await command.finish()
    #expect(result.status == 0)
    #expect(result.text.contains("\u{1B}]9;4;1;0\u{1B}\\"))
    #expect(result.text.contains("✓"))
    #expect(result.text.hasSuffix("\u{1B}]9;4;0;\u{1B}\\"))
    #expect(try folder.names() == ["a.mkv", "a.mp4"])
  }

  @Test func printsPlainTextToAPipe() async throws {
    let folder = try TestFolder()
    let source = try await Self.source(folder)
    let result = try await Command([source.path(percentEncoded: false)]).finish()
    #expect(result.status == 0)
    #expect(!result.text.contains("\u{1B}"))
    let again = try await Command([source.path(percentEncoded: false)]).finish()
    #expect(again.status == 0)
    #expect(again.text.contains("already exists"))
  }

  @Test func dryRunMatchesARealRun() async throws {
    let folder = try TestFolder()
    let source = try await Self.source(folder)
    let path = source.path(percentEncoded: false)
    let dry = try await Command(["--dry-run", path]).finish()
    #expect(dry.status == 0)
    #expect(try folder.names() == ["a.mkv"])
    let real = try await Command(["-v", path]).finish()
    let planned = dry.text.split(separator: "\n").dropFirst()
    #expect(planned.count >= 3)
    for line in planned { #expect(real.text.contains(line)) }
  }

  @Test(arguments: [SIGINT, SIGTERM]) func cancelsCleanly(_ signal: Int32) async throws {
    let folder = try TestFolder()
    let source = try await Self.source(folder)
    let real = try Tools.locate()
    let tools = folder.file("tools")
    try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: false)
    try FileManager.default.createSymbolicLink(
      at: tools.appending(path: "ffprobe"), withDestinationURL: real.ffprobe)
    let started = folder.file("tools/started")
    let script = """
      #!/bin/sh
      trap '' TERM
      echo $$ > '\(started.path(percentEncoded: false))'
      while true; do sleep 0.1; done
      """
    let ffmpeg = tools.appending(path: "ffmpeg")
    try Data(script.utf8).write(to: ffmpeg)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: ffmpeg.path(percentEncoded: false))
    let destination = folder.file("new/deep/out.mp4").path(percentEncoded: false)
    let command = try Command(
      [source.path(percentEncoded: false), "-o", destination], tools: tools)
    var identifier: Int32?
    for _ in 0..<100 where identifier == nil {
      try await Task.sleep(for: .milliseconds(50))
      identifier = (try? String(contentsOf: started, encoding: .utf8)).flatMap {
        Int32($0.trimmingCharacters(in: .whitespacesAndNewlines))
      }
    }
    let ffmpegProcess = try #require(identifier)
    kill(command.process.processIdentifier, signal)
    let result = try await command.finish()
    #expect(result.status == 130)
    #expect(!POSIX.processExists(ffmpegProcess))
    #expect(try folder.names() == ["a.mkv", "tools"])
  }

  @Test func removesWorkspacesOfDeadRuns() async throws {
    let folder = try TestFolder()
    let source = try await Self.source(folder)
    for name in [".quickmp4-999999-abc", ".quickmp4-\(getpid())-live"] {
      try FileManager.default.createDirectory(
        at: folder.file(name), withIntermediateDirectories: false)
    }
    _ = try await convert(source)
    #expect(try folder.names() == [".quickmp4-\(getpid())-live", "a.mkv", "a.out.mp4"])
  }
}
