import Darwin
import Foundation

struct Arguments: Equatable {
  enum Command: Equatable {
    case convert
    case doctor
    case completions
    case version
    case help
    case finder
    case installFinder
    case uninstallFinder
  }

  var command = Command.convert
  var paths: [String] = []
  var output: String?
  var isDryRun = false
  var isVerbose = false
  var overwrite = false
  var allowDamaged = false
  var skipPictureSubtitles = false

  init(_ arguments: [String]) throws {
    var remaining = arguments[...]
    var acceptsOptions = true
    func value(of option: String) throws -> String {
      guard let value = remaining.popFirst(), !value.isEmpty else {
        throw UsageError(message: "\(option) needs a value.")
      }
      return value
    }
    while let argument = remaining.popFirst() {
      guard acceptsOptions, argument.hasPrefix("-"), argument != "-" else {
        guard !argument.isEmpty else { throw UsageError(message: "A path is empty.") }
        paths.append(argument)
        continue
      }
      switch argument {
      case "--": acceptsOptions = false
      case "-o", "--output": output = try value(of: argument)
      case "-n", "--dry-run": isDryRun = true
      case "-v", "--verbose": isVerbose = true
      case "--overwrite": overwrite = true
      case "--allow-damaged": allowDamaged = true
      case "--skip-picture-subtitles": skipPictureSubtitles = true
      case "--doctor": command = .doctor
      case "--finder": command = .finder
      case "--install-finder": command = .installFinder
      case "--uninstall-finder": command = .uninstallFinder
      case "--version": command = .version
      case "-h", "--help": command = .help
      case "--completions":
        guard try value(of: argument) == "zsh" else {
          throw UsageError(message: "Completions are only available for zsh.")
        }
        command = .completions
      default:
        if argument.hasPrefix("--output=") {
          output = String(argument.dropFirst("--output=".count))
        } else {
          throw UsageError(message: "Unknown option \(argument).")
        }
      }
    }
    if command == .convert || command == .finder, paths.isEmpty {
      throw UsageError(message: "No files to convert.")
    }
  }

  var options: ConversionOptions {
    var options = ConversionOptions()
    options.overwrite = overwrite
    options.allowDamaged = allowDamaged
    options.skipPictureSubtitles = skipPictureSubtitles
    return options
  }
}

public enum QuickMP4Command {
  private static let canceledStatus: Int32 = 130

  static let help = """
    QuickMP4 \(QuickMP4.version) turns videos into MP4 files that QuickTime Player can play.

    Usage: quickmp4 <files or folders>… [options]

      -o, --output <path>        Save as this .mp4 file, or into this folder/
      -n, --dry-run              Show what would happen, and write nothing
          --overwrite            Replace files that already exist
          --allow-damaged        Save what can be saved from a damaged file
          --skip-picture-subtitles
                                 Don't read picture subtitles (PGS) as text
      -v, --verbose              Show every track

          --install-finder       Add QuickMP4 to Finder's Quick Actions
          --uninstall-finder     Remove the Quick Action, settings and logs
          --finder               Convert in the menu bar instead of the terminal
          --doctor               Check that everything QuickMP4 needs is installed
          --completions zsh      Print completions for zsh
          --version              Print the version
      -h, --help                 Show this help

    Movie.mkv becomes Movie.mp4, and Movie.mp4 becomes Movie.quicktime.mp4.
    A folder named Season 1 is saved to a new folder, Season 1.quickmp4.
    The original files are never changed.
    """

  public static func run(_ arguments: [String]) -> Never {
    signal(SIGPIPE, SIG_IGN)
    let parsed: Arguments
    do {
      parsed = try Arguments(Array(arguments.dropFirst()))
    } catch {
      Terminal.error("quickmp4: \(error.localizedDescription)\nTry: quickmp4 --help")
      exit(2)
    }
    if parsed.command == .finder { MainActor.assumeIsolated { MenuBarApp.run(parsed.paths) } }
    let terminal = Terminal()
    let work = Task.detached { await perform(parsed, terminal) }
    let sources = [SIGINT, SIGTERM, SIGHUP].map { number in
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
      source.setEventHandler { work.cancel() }
      source.resume()
      return source
    }
    Task.detached {
      let status = await work.value
      terminal.clear()
      withExtendedLifetime(sources) { exit(status) }
    }
    dispatchMain()
  }

  private static func perform(_ arguments: Arguments, _ terminal: Terminal) async -> Int32 {
    switch arguments.command {
    case .help:
      terminal.line(help)
      return 0
    case .version:
      terminal.line("quickmp4 v\(QuickMP4.version)")
      return 0
    case .completions:
      terminal.line(Completions.zsh)
      return 0
    case .doctor: return await Doctor.run(terminal)
    case .installFinder, .uninstallFinder:
      return changeFinder(arguments.command, terminal)
    case .convert, .finder: break
    }
    do {
      let jobs = try BatchPlanner.jobs(
        arguments.paths, output: arguments.output, overwrite: arguments.overwrite)
      let tools = try Tools.locate()
      if arguments.isDryRun {
        let context = ConversionContext(
          tools: tools, options: arguments.options, log: RunLog(disabled: ()))
        return try await DryRun.run(jobs, context, terminal)
      }
      let context = ConversionContext(tools: tools, options: arguments.options, log: RunLog())
      return try await BatchConversion(
        jobs: jobs, context: context, terminal: terminal, isVerbose: arguments.isVerbose
      ).run()
    } catch is CancellationError {
      return canceled(terminal)
    } catch let error as UsageError {
      Terminal.error("quickmp4: \(error.message)")
      return 2
    } catch {
      Terminal.error("quickmp4: \(error.localizedDescription)")
      return 1
    }
  }

  private static func changeFinder(
    _ command: Arguments.Command, _ terminal: Terminal
  ) -> Int32 {
    do {
      let action = QuickAction()
      let messages = try command == .installFinder ? action.install() : action.uninstall()
      for message in messages { terminal.line(message) }
      QuickAction.refreshServices()
      return 0
    } catch {
      Terminal.error("quickmp4: \(error.localizedDescription)")
      return 1
    }
  }

  private static func canceled(_ terminal: Terminal) -> Int32 {
    terminal.clear()
    Terminal.error("Canceled.")
    return canceledStatus
  }
}

private enum DryRun {
  static func run(
    _ jobs: [FileJob], _ context: ConversionContext, _ terminal: Terminal
  ) async throws -> Int32 {
    var hasFailure = false
    var needed = 0
    for (index, job) in jobs.enumerated() {
      try Task.checkCancellation()
      if index > 0 { terminal.line("") }
      let source = job.source.lastPathComponent
      let folder = job.destination.deletingLastPathComponent()
      let isBeside = folder == job.source.deletingLastPathComponent()
      let target =
        isBeside ? job.destination.lastPathComponent : job.destination.path(percentEncoded: false)
      switch job.action {
      case .skip: terminal.line("\(source)\n  Skip, \(target) already exists")
      case .fail(let reason):
        hasFailure = true
        terminal.line("\(source)\n  \(terminal.styled("Can't convert.", .red)) \(reason)")
      case .convert:
        do {
          let plan = try await ConversionPlanner.plan(job.source, to: job.destination, context)
          needed += plan.bytesNeeded
          let lines = [Summary.method(plan)] + Summary.lines(plan)
          terminal.line(
            "\(source) → \(target)\n" + lines.map { "  " + $0 }.joined(separator: "\n"))
        } catch let error as CancellationError {
          throw error
        } catch {
          hasFailure = true
          terminal.line(
            "\(source)\n  \(terminal.styled("Can't convert.", .red)) \(error.localizedDescription)")
        }
      }
    }
    if jobs.count > 1 {
      terminal.line(
        "\n\(jobs.count) files, \(needed.formatted(.byteCount(style: .file))) needed")
    }
    return hasFailure ? 1 : 0
  }
}

private struct BatchConversion {
  let jobs: [FileJob]
  let context: ConversionContext
  let terminal: Terminal
  let isVerbose: Bool

  func run() async throws -> Int32 {
    let activity = ProcessInfo.processInfo.beginActivity(
      options: [.idleSystemSleepDisabled, .userInitiated], reason: "Converting videos")
    defer { ProcessInfo.processInfo.endActivity(activity) }
    let meter = BatchMeter(jobs, terminal)
    var saved = 0
    var skipped = 0
    var failed = 0
    for (index, job) in jobs.enumerated() {
      try Task.checkCancellation()
      let name = job.source.lastPathComponent
      switch job.action {
      case .skip:
        skipped += 1
        terminal.line(
          "\(terminal.styled("–", .yellow)) \(name): skipped, "
            + "\(job.destination.lastPathComponent) already exists")
      case .fail(let reason):
        failed += 1
        report(name, reason)
      case .convert:
        do {
          let clock = ContinuousClock()
          let start = clock.now
          let result = try await FileConversion.run(
            job, context,
            onPlan: { plan in
              meter.plan(index, plan)
              if isVerbose {
                terminal.line(name)
                for line in [Summary.method(plan)] + Summary.lines(plan) {
                  terminal.line("  " + line)
                }
              }
            }, onProgress: { meter.update(index, $0) })
          saved += 1
          let seconds = (clock.now - start) / .seconds(1)
          let method = result.report.engine == .instant ? "instant, " : ""
          terminal.line(
            "\(terminal.styled("✓", .green)) \(job.destination.lastPathComponent)"
              + terminal.styled("  \(method)\(TimeText.elapsed(seconds))", .dim))
          for track in result.plan.omitted {
            terminal.line("  Left out: \(track.name), \(track.reason)")
          }
          for note in result.plan.notes { terminal.line("  \(note)") }
        } catch let error as CancellationError {
          throw error
        } catch {
          try Task.checkCancellation()
          failed += 1
          context.log.write("Failed: \(error.localizedDescription)")
          report(name, error.localizedDescription)
        }
      }
      meter.finish(index)
    }
    terminal.clear()
    if jobs.count > 1 {
      let parts = [(saved, "saved"), (skipped, "skipped"), (failed, "failed")]
      terminal.line(
        parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", "))
    }
    if failed > 0 || isVerbose, let log = context.log.url {
      terminal.line(terminal.styled("Log: \(log.path(percentEncoded: false))", .dim))
    }
    return failed > 0 ? 1 : 0
  }

  private func report(_ name: String, _ reason: String) {
    terminal.clear()
    Terminal.error("\(terminal.styled("✗", .red)) \(name): \(reason)")
  }
}
