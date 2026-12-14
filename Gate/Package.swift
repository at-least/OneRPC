// swift-tools-version: 6.2
// The gate `make test` runs, and the rewrite `make format` makes. Its own package: an app that takes OneRPC resolves
// neither OneGate nor this.
import PackageDescription

let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error),
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .strictMemorySafety(),
]

let package = Package(
  name: "onerpc-gate",
  platforms: [.macOS(.v26)],
  dependencies: [
    .package(url: "https://github.com/newlix/OneGate.git", exact: "0.10.0")
  ],
  targets: [
    .target(
      name: "OneRPCGate", dependencies: [.product(name: "OneGate", package: "OneGate")],
      swiftSettings: strict),
    .executableTarget(
      name: "gate", dependencies: ["OneRPCGate", .product(name: "OneGate", package: "OneGate")],
      swiftSettings: strict),
    .testTarget(name: "OneRPCGateTests", dependencies: ["OneRPCGate"], swiftSettings: strict),
  ]
)
