// swift-tools-version: 6.2
import PackageDescription

// the strictest a consumer compiles the generated files with; integration/reduced is a consumer without these features
let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error), .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .strictMemorySafety(),
]

let package = Package(
  name: "App",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "App", swiftSettings: strict),
    .target(name: "AppServer", dependencies: ["App"], swiftSettings: strict),
    .testTarget(name: "AppTests", dependencies: ["App"], swiftSettings: strict),
    .testTarget(name: "ServerTests", dependencies: ["App", "AppServer"], swiftSettings: strict),
  ]
)
