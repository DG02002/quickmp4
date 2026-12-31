import Foundation
import Testing

@testable import QuickMP4Core

struct PlannerTests {
  let folder: TestFolder

  init() throws {
    folder = try TestFolder()
  }

  private func add(_ names: String...) throws {
    for name in names {
      let url = folder.file(name)
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(name.utf8).write(to: url)
    }
  }

  private func path(_ name: String) -> String { folder.file(name).path(percentEncoded: false) }

  private func plan(
    _ names: [String], output: String? = nil, overwrite: Bool = false
  ) throws -> [FileJob] {
    try BatchPlanner.jobs(names.map(path), output: output, overwrite: overwrite)
  }

  private func destinations(_ jobs: [FileJob]) -> [String] {
    let root = folder.url.path(percentEncoded: false)
    return jobs.map {
      $0.destination.path(percentEncoded: false).replacing(root, with: "")
        .trimmingCharacters(in: ["/"])
    }
  }

  @Test func namesOutputs() throws {
    try add("Movie.mkv", "Clip.MP4", "S01:E01 ‘é’ 100%.mov")
    let jobs = try plan(["Movie.mkv", "Clip.MP4", "S01:E01 ‘é’ 100%.mov"])
    #expect(
      destinations(jobs) == ["Movie.mp4", "Clip.quicktime.mp4", "S01:E01 ‘é’ 100%.mp4"])
    #expect(jobs.allSatisfy { $0.action == .convert })
  }

  @Test func mirrorsFolders() throws {
    try add(
      "Season 1/E10.mkv", "Season 1/E2.mkv", "Season 1/Extras/Cut.mp4", "Season 1/._E2.mkv",
      "Season 1/.hidden.mkv", "Season 1/notes.txt", "Season 1/E2.quicktime.mp4",
      "Season 1/Old.quickmp4/E1.mkv")
    let expected = [
      "Season 1.quickmp4/E2.mp4", "Season 1.quickmp4/E10.mp4",
      "Season 1.quickmp4/Extras/Cut.mp4",
    ]
    #expect(destinations(try plan(["Season 1"])) == expected)
    #expect(destinations(try plan(["Season 1/"])) == expected)
    let chosen = try plan(["Season 1"], output: path("out") + "/")
    #expect(destinations(chosen) == ["out/E2.mp4", "out/E10.mp4", "out/Extras/Cut.mp4"])
    #expect(try folder.names() == ["Season 1"])
  }

  @Test func keepsExtensionsWhenNamesCollide() throws {
    try add("Film.mkv", "Film.avi", "Other.mkv")
    #expect(
      destinations(try plan(["Film.mkv", "Film.avi", "Other.mkv"]))
        == ["Film.mkv.mp4", "Film.avi.mp4", "Other.mp4"])
  }

  @Test func neverReplacesAnInput() throws {
    try add("Film.mkv", "Film.mp4")
    let both = try plan(["Film.mkv", "Film.mp4"], overwrite: true)
    #expect(destinations(both) == ["Film.mkv.mp4", "Film.quicktime.mp4"])
    let same = try plan(["Film.mp4"], output: path("film.mp4"), overwrite: true)
    #expect(same.map(\.action) != [.convert])
    try FileManager.default.linkItem(at: folder.file("Film.mkv"), to: folder.file("Link.mp4"))
    let linked = try plan(["Film.mkv"], output: path("Link.mp4"), overwrite: true)
    #expect(linked.map(\.action) != [.convert])
    try FileManager.default.createSymbolicLink(
      at: folder.file("Soft.mp4"), withDestinationURL: folder.file("Film.mkv"))
    let soft = try plan(["Film.mkv"], output: path("Soft.mp4"), overwrite: true)
    #expect(soft.map(\.action) != [.convert])
  }

  @Test func ignoresRepeatedInputs() throws {
    try add("Film.mkv")
    try FileManager.default.createSymbolicLink(
      at: folder.file("Alias.mkv"), withDestinationURL: folder.file("Film.mkv"))
    #expect(try plan(["Film.mkv", "Film.mkv", "Alias.mkv"]).count == 1)
  }

  @Test func skipsExistingFiles() throws {
    try add("Film.mkv", "Film.mp4")
    #expect(try plan(["Film.mkv"]).map(\.action) == [.skip])
    #expect(try plan(["Film.mkv"], overwrite: true).map(\.action) == [.convert])
  }

  @Test func shortensLongNames() throws {
    let long = String(repeating: "é", count: 125)
    try add("\(long).mkv", "\(long).mp4")
    let jobs = try plan(["\(long).mkv", "\(long).mp4"])
    #expect(jobs.allSatisfy { $0.destination.lastPathComponent.utf8.count <= 255 })
    #expect(jobs.allSatisfy { $0.destination.lastPathComponent.hasSuffix(".mp4") })
    #expect(Set(jobs.map(\.destination)).count == 2)
  }

  @Test func explainsWrongOutputs() throws {
    try add("Season/E1.mkv", "Film.mkv")
    #expect(throws: UsageError.self) { try plan(["Season"], output: path("Season/out") + "/") }
    #expect(throws: UsageError.self) { try plan(["Season"], output: path("a.mp4")) }
    #expect(throws: UsageError.self) { try plan(["Film.mkv"], output: path("a")) }
    #expect(throws: UsageError.self) {
      try plan(["Film.mkv", "Season"], output: path("a.mp4"))
    }
    let missing = try plan(["Nothing.mkv"])
    #expect(missing.map(\.action) == [.fail("This file doesn't exist.")])
  }

  @Test func readsArguments() throws {
    let arguments = try Arguments(["-n", "a.mkv", "-o", "b/", "--overwrite", "--", "-c.mkv"])
    #expect(arguments.paths == ["a.mkv", "-c.mkv"])
    #expect(arguments.output == "b/")
    #expect(arguments.isDryRun && arguments.options.overwrite)
    for wrong in [[], ["--nope", "a"], ["a", "-o"], ["--completions", "fish"]] {
      #expect(throws: UsageError.self) { try Arguments(wrong) }
    }
    #expect(try Arguments(["--help"]).command == .help)
  }

  @Test func overallProgressNeverFalls() {
    var progress = BatchProgress()
    progress.add(size: 1_000_000_000)
    progress.update(0, ConversionProgress(stage: .converting, fraction: 0.5))
    let first = progress.overall()
    #expect(first > 0.4)
    progress.add(size: 9_000_000_000)
    #expect(progress.overall() == first)
    progress.update(0, ConversionProgress(stage: .converting, fraction: 0.2))
    #expect(progress.overall() == first)
    progress.finish(0)
    progress.finish(1)
    #expect(progress.overall() == 1)
  }

  @Test(arguments: [(1000, true), (0, true), (0, false)])
  func waitingFilesCountLikeOpenedOnes(_ pictures: Int, _ isInstant: Bool) {
    var progress = BatchProgress()
    for _ in 0..<24 { progress.add(size: 1_000_000_000) }
    for index in 0..<3 {
      progress.plan(index, pictures: pictures, isInstant: isInstant)
      progress.finish(index)
    }
    #expect(abs(progress.overall() - 3.0 / 24) < 0.001)
    for index in 3..<24 { progress.finish(index) }
    #expect(progress.overall() == 1)
  }

  @Test func detectsTabProgress() {
    #expect(TerminalFeatures.supportsProgress(["TERM_PROGRAM": "Apple_Terminal"]))
    #expect(TerminalFeatures.supportsProgress(["TERM_PROGRAM": "ghostty"]))
    #expect(TerminalFeatures.supportsProgress(["TERM_FEATURES": "T3CwLrMSc7UUw9Ts3BFGsSyHNoSxFP"]))
    #expect(!TerminalFeatures.supportsProgress(["TERM_PROGRAM": "iTerm.app"]))
    #expect(!TerminalFeatures.supportsProgress(["TERM_PROGRAM": "vscode"]))
    #expect(TerminalFeatures.shorten("東京タワー.mkv", to: 8) == "東京タ…")
  }
}
