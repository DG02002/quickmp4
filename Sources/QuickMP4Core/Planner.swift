import Foundation

struct UsageError: LocalizedError, Equatable {
  let message: String
  var errorDescription: String? { message }
}

struct FileJob: Equatable, Sendable {
  enum Action: Equatable, Sendable {
    case convert
    case skip
    case fail(String)
  }

  var source: URL
  var destination: URL
  var size: Int
  var action: Action
}

enum BatchPlanner {
  static let outputFolderSuffix = ".quickmp4"
  static let outputFileSuffix = ".quicktime.mp4"
  private static let nameLimit = 255

  private struct Item {
    var source: URL
    var folder: URL
    var fixedDestination: URL?
    var problem: String?
  }

  private enum Output {
    case automatic
    case file(URL)
    case folder(URL)
  }

  static func jobs(
    _ paths: [String], output: String?, overwrite: Bool, reserved: [URL] = []
  ) throws -> [FileJob] {
    let inputs = unique(paths.map { URL(filePath: $0).absoluteURL.standardizedFileURL })
    let target = try outputTarget(output, inputs)
    let items = inputs.flatMap { expand($0, target, isOnly: inputs.count == 1) }
    return assignNames(items, overwrite: overwrite, reserved: Set(reserved.map(key)))
  }

  private static func path(_ url: URL) -> String { url.path(percentEncoded: false) }

  private static func isFolder(_ url: URL) -> Bool {
    var isFolder: ObjCBool = false
    let exists = unsafe FileManager.default.fileExists(
      atPath: path(url), isDirectory: &isFolder)
    return exists && isFolder.boolValue
  }

  private static func key(_ url: URL) -> String {
    var existing = url
    var missing: [String] = []
    while !FileManager.default.fileExists(atPath: path(existing)), existing.pathComponents.count > 1
    {
      missing.insert(existing.lastPathComponent, at: 0)
      existing = existing.deletingLastPathComponent()
    }
    let resolved = missing.reduce(existing.resolvingSymlinksInPath()) { $0.appending(path: $1) }
    var text = path(resolved).precomposedStringWithCanonicalMapping.lowercased()
    while text.count > 1, text.hasSuffix("/") { text.removeLast() }
    return text
  }

  private static func unique(_ urls: [URL]) -> [URL] {
    var seen: Set<String> = []
    return urls.filter { seen.insert(path($0.resolvingSymlinksInPath())).inserted }
  }

  private static func outputTarget(_ output: String?, _ inputs: [URL]) throws -> Output {
    guard let output else { return .automatic }
    let url = URL(filePath: output).absoluteURL.standardizedFileURL
    if isFolder(url) || output.hasSuffix("/") {
      let target = key(url)
      for input in inputs where isFolder(input) {
        let folder = key(input)
        if target == folder || target.hasPrefix(folder == "/" ? "/" : folder + "/") {
          throw UsageError(message: "The output folder can't be inside the folder to convert.")
        }
      }
      return .folder(url)
    }
    guard url.pathExtension.lowercased() == "mp4" else {
      throw UsageError(
        message: "The -o path must end in .mp4 for a file, or in / for a new folder.")
    }
    guard inputs.count == 1, let input = inputs.first, !isFolder(input) else {
      throw UsageError(
        message: "-o names one file, but there is more to convert. Use a folder ending in /.")
    }
    return .file(url)
  }

  private static func expand(_ input: URL, _ target: Output, isOnly: Bool) -> [Item] {
    let parent = input.deletingLastPathComponent()
    guard FileManager.default.fileExists(atPath: path(input)) else {
      return [Item(source: input, folder: parent, problem: "This file doesn't exist.")]
    }
    guard isFolder(input) else {
      let isSupported = CodecRules.sourceExtensions.contains(input.pathExtension.lowercased())
      let problem = isSupported ? nil : "QuickMP4 can't convert this kind of file."
      switch target {
      case .automatic: return [Item(source: input, folder: parent, problem: problem)]
      case .folder(let folder): return [Item(source: input, folder: folder, problem: problem)]
      case .file(let file):
        return [
          Item(
            source: input, folder: file.deletingLastPathComponent(), fixedDestination: file,
            problem: problem)
        ]
      }
    }
    let root: URL
    if case .folder(let folder) = target {
      root = isOnly ? folder : folder.appending(path: input.lastPathComponent)
    } else {
      root = parent.appending(path: input.lastPathComponent + outputFolderSuffix)
    }
    let found = discover(input)
    guard !found.isEmpty else {
      return [Item(source: input, folder: root, problem: "There are no videos in this folder.")]
    }
    return found.map { relative in
      let folder = relative.dropLast().reduce(root) { $0.appending(path: $1) }
      return Item(source: relative.reduce(input) { $0.appending(path: $1) }, folder: folder)
    }
  }

  private static func discover(_ folder: URL) -> [[String]] {
    var found: [[String]] = []
    var pending: [[String]] = [[]]
    while let relative = pending.popLast() {
      let current = relative.reduce(folder) { $0.appending(path: $1) }
      let names = (try? FileManager.default.contentsOfDirectory(atPath: path(current))) ?? []
      for name in names where !name.hasPrefix(".") {
        let url = current.appending(path: name)
        if isFolder(url) {
          let isLink =
            (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false
          if !isLink, !name.hasSuffix(outputFolderSuffix) { pending.append(relative + [name]) }
        } else if CodecRules.sourceExtensions.contains(url.pathExtension.lowercased()),
          !name.lowercased().hasSuffix(outputFileSuffix)
        {
          found.append(relative + [name])
        }
      }
    }
    return found.sorted {
      $0.joined(separator: "/").localizedStandardCompare($1.joined(separator: "/"))
        == .orderedAscending
    }
  }

  private static func name(_ stem: String, _ suffix: String) -> String {
    var stem = stem
    while stem.utf8.count + suffix.utf8.count > nameLimit, !stem.isEmpty { stem.removeLast() }
    return stem + suffix
  }

  private static func assignNames(
    _ items: [Item], overwrite: Bool, reserved: Set<String>
  ) -> [FileJob] {
    let inputs = Set(items.compactMap { POSIX.identity(path($0.source)) })
    func isInput(_ url: URL) -> Bool {
      POSIX.identity(path(url)).map(inputs.contains) ?? false
    }
    let preferred = items.map { item in
      if let fixed = item.fixedDestination { return fixed }
      let stem = item.source.deletingPathExtension().lastPathComponent
      let isBeside = key(item.folder) == key(item.source.deletingLastPathComponent())
      let isMP4 = item.source.pathExtension.lowercased() == "mp4"
      return item.folder.appending(
        path: name(stem, isMP4 && isBeside ? outputFileSuffix : ".mp4"))
    }
    let counts = Dictionary(
      zip(items, preferred).filter { $0.0.problem == nil }.map { (key($0.1), 1) },
      uniquingKeysWith: +)
    var used = reserved
    return zip(items, preferred).map { item, preferred in
      let size = POSIX.status(path(item.source)).map { Int($0.st_size) } ?? 0
      var job = FileJob(
        source: item.source, destination: preferred, size: size, action: .convert)
      if let problem = item.problem {
        job.action = .fail(problem)
        return job
      }
      let isTaken =
        counts[key(preferred), default: 0] > 1 || isInput(preferred)
        || reserved.contains(key(preferred))
      if item.fixedDestination == nil, isTaken {
        let full = item.source.lastPathComponent
        job.destination = item.folder.appending(path: name(full, ".mp4"))
        var number = 2
        while used.contains(key(job.destination)) || isInput(job.destination) {
          job.destination = item.folder.appending(path: name(full, " \(number).mp4"))
          number += 1
        }
      }
      used.insert(key(job.destination))
      if isInput(job.destination) {
        job.action = .fail("The new file would replace a file that is being converted.")
      } else if isFolder(job.destination) {
        job.action = .fail("A folder already has the name \(job.destination.lastPathComponent).")
      } else if POSIX.linkExists(path(job.destination)), !overwrite {
        job.action = .skip
      }
      return job
    }
  }
}

struct OutputFolders {
  private var created: [URL] = []

  mutating func create(_ folder: URL) throws {
    var missing: [URL] = []
    var current = folder
    while !FileManager.default.fileExists(atPath: current.path(percentEncoded: false)),
      current.pathComponents.count > 1
    {
      missing.append(current)
      current = current.deletingLastPathComponent()
    }
    for url in missing.reversed() {
      do {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
      } catch {
        throw QuickMP4Error(
          "Can't make the folder \(url.path(percentEncoded: false)). \(error.localizedDescription)")
      }
      created.append(url)
    }
  }

  func removeEmpty() {
    for url in created.reversed() { POSIX.removeEmptyFolder(url.path(percentEncoded: false)) }
  }
}
