import Darwin
import Foundation

public enum QuickMP4Command {
  public static func run(_ arguments: [String]) -> Never {
    Task.detached {
      do {
        let source = URL(filePath: arguments[1]).absoluteURL
        let destination = URL(filePath: arguments[2]).absoluteURL
        let context = ConversionContext(
          tools: try Tools.locate(), options: ConversionOptions(overwrite: true), log: RunLog())
        let clock = ContinuousClock()
        let begin = clock.now
        let plan = try await ConversionPlanner.plan(source, to: destination, context)
        let planned = clock.now
        let report = try await Converter.convert(plan, context) { _ in }
        print(
          source.lastPathComponent, report.engine, report.bytesWritten, "plan", planned - begin,
          "convert", clock.now - planned,
          report.notes, plan.omitted.map { "\($0.name): \($0.reason)" })
        exit(0)
      } catch {
        print("FAILED", arguments[1], error.localizedDescription)
        exit(1)
      }
    }
    dispatchMain()
  }
}
