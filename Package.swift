// swift-tools-version: 6.4
import PackageDescription

let sharedSwiftSettings: [SwiftSetting] = [
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .strictMemorySafety(),
  .treatAllWarnings(as: .error),
]

let package = Package(
  name: "quickmp4",
  platforms: [.macOS(.v27)],
  products: [
    .executable(name: "quickmp4", targets: ["quickmp4"])
  ],
  targets: [
    .target(
      name: "QuickMP4Core",
      swiftSettings: sharedSwiftSettings
    ),
    .executableTarget(
      name: "quickmp4",
      dependencies: ["QuickMP4Core"],
      swiftSettings: sharedSwiftSettings
    ),
    .testTarget(
      name: "QuickMP4Tests",
      dependencies: ["QuickMP4Core"],
      swiftSettings: sharedSwiftSettings
    ),
  ]
)
