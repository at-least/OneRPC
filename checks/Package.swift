// swift-tools-version: 6.2
// What the gate runs of this repository's own that one-gate.json cannot say. Its own package: an app that takes OneRPC
// does not resolve what this depends on.
import PackageDescription

let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error), .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .strictMemorySafety(),
]

let package = Package(
  name: "onerpc-checks",
  platforms: [.macOS(.v15)],
  dependencies: [
    .package(url: "https://github.com/at-least/process-runner.git", exact: "0.10.0"),
    .package(name: "OneRPC", path: ".."),
  ],
  targets: [
    .executableTarget(
      name: "public-names",
      dependencies: [
        .product(name: "OneRPC", package: "OneRPC"),
        .product(name: "ProcessRunner", package: "process-runner"),
      ],
      swiftSettings: strict),
    .executableTarget(
      name: "readme-package",
      dependencies: [.product(name: "ProcessRunner", package: "process-runner")],
      swiftSettings: strict),
    .testTarget(
      name: "PublicNamesTests",
      dependencies: [
        "public-names", .product(name: "OneRPC", package: "OneRPC"),
        .product(name: "ProcessRunner", package: "process-runner"),
      ],
      swiftSettings: strict),
    .testTarget(
      name: "ReadmePackageTests",
      dependencies: ["readme-package", .product(name: "ProcessRunner", package: "process-runner")],
      swiftSettings: strict),
  ]
)
