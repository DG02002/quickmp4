import Foundation
import Vision

enum Doctor {
  private struct Check {
    var name: String
    var isGood: Bool
    var detail: String
  }

  static func run(_ terminal: Terminal) async -> Int32 {
    var checks = [system()]
    checks += await tools()
    checks.append(textReader())
    checks.append(quickAction())
    checks.append(logs())
    for check in checks {
      let mark = check.isGood ? terminal.styled("✓", .green) : terminal.styled("✗", .red)
      terminal.line("\(mark) \(check.name): \(check.detail)")
    }
    return checks.allSatisfy(\.isGood) ? 0 : 1
  }

  private static func system() -> Check {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    let text = "\(version.majorVersion).\(version.minorVersion)"
    return Check(name: "macOS", isGood: version.majorVersion >= 27, detail: text)
  }

  private static func tools() async -> [Check] {
    let tools: Tools
    do {
      tools = try Tools.locate()
    } catch {
      return [Check(name: "FFmpeg", isGood: false, detail: error.localizedDescription)]
    }
    let version = try? await ToolProcess.run(tools.ffmpeg, ["-version"])
    let words = String(decoding: version?.output ?? [], as: UTF8.self).split(separator: " ")
    let number = words.count > 2 ? String(words[2]) : "unknown version"
    let parts = number.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    let isRecent =
      parts.lexicographicallyPrecedes([9, 1]) == false || !(number.first?.isNumber ?? false)
    let path = tools.ffmpeg.path(percentEncoded: false)
    let advice = isRecent ? "" : ". QuickMP4 needs 9.1 or later. Run: brew upgrade ffmpeg"
    var checks = [
      Check(
        name: "FFmpeg", isGood: isRecent && version != nil, detail: "\(number), \(path)\(advice)")
    ]
    let encoders = try? await ToolProcess.run(tools.ffmpeg, ["-hide_banner", "-encoders"])
    let list = String(decoding: encoders?.output ?? [], as: UTF8.self)
    let missing = ["flac", "mov_text"].filter { !list.contains(" \($0) ") }
    checks.append(
      Check(
        name: "FFmpeg parts", isGood: missing.isEmpty,
        detail: missing.isEmpty
          ? "FLAC and MP4 text are included"
          : "missing \(missing.joined(separator: ", ")). Run: brew reinstall ffmpeg"))
    return checks
  }

  private static func textReader() -> Check {
    let isReady = !RecognizeTextRequest().supportedRecognitionLanguages.isEmpty
    return Check(
      name: "Text reader", isGood: isReady,
      detail: isReady ? "ready for picture subtitles" : "macOS can't read text in pictures")
  }

  private static func quickAction() -> Check {
    switch QuickAction().status {
    case .missing:
      return Check(
        name: "Finder", isGood: true,
        detail: "not added. To add it, run: quickmp4 --install-finder")
    case .current:
      let binary = StandardPaths.homebrewBinary
      let isReady = FileManager.default.isExecutableFile(atPath: binary)
      return Check(
        name: "Finder", isGood: isReady,
        detail: isReady ? "the Quick Action is ready" : "the Quick Action needs \(binary)")
    case .different:
      return Check(
        name: "Finder", isGood: false,
        detail: "an older Quick Action is installed. Run: quickmp4 --install-finder")
    }
  }

  private static func logs() -> Check {
    let folder = StandardPaths.logs
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let path = folder.path(percentEncoded: false)
    let isWritable = FileManager.default.isWritableFile(atPath: path)
    return Check(
      name: "Logs", isGood: isWritable, detail: isWritable ? path : "can't write to \(path)")
  }
}
