// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error), .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .strictMemorySafety(),
]

// what the files generated in integration/swift have the compiler refuse: no target here builds, and the gate holds
// each to the errors it fails with
let package = Package(
  name: "Refused",
  platforms: [.macOS(.v15)],
  dependencies: [.package(name: "App", path: "../swift")],
  targets: [
    .target(
      name: "MisusedTransports", dependencies: [.product(name: "App", package: "App")],
      swiftSettings: strict),
    .target(
      name: "MissingConformances",
      dependencies: [
        .product(name: "App", package: "App"), .product(name: "AppServer", package: "App"),
      ],
      swiftSettings: strict),
    .target(
      name: "RemovedNames", dependencies: [.product(name: "App", package: "App")],
      swiftSettings: strict),
  ]
)
