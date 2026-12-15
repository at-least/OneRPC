// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error), .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .strictMemorySafety(),
]

// a library says of each public type whether it is Sendable, as what uses it cannot write that for it
let library: [SwiftSetting] = strict + [.treatWarning("ExplicitSendable", as: .error)]

let package = Package(
  name: "OneRPC",
  platforms: [.macOS(.v13)],
  products: [
    .library(name: "OneRPC", targets: ["OneRPC"])
  ],
  dependencies: [
    .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0")
  ],
  targets: [
    .target(
      name: "OneRPC",
      dependencies: [
        .product(name: "SwiftDiagnostics", package: "swift-syntax"),
        .product(name: "SwiftParser", package: "swift-syntax"),
        .product(name: "SwiftParserDiagnostics", package: "swift-syntax"),
        .product(name: "SwiftSyntax", package: "swift-syntax"),
      ],
      swiftSettings: library),
    // what OneRPC writes into every API file and every server file, compiled here as code: Runtime.generated.swift
    // holds their text
    .target(name: "APIRuntime", path: "Sources/Runtime/API", swiftSettings: library),
    .target(
      name: "ServerRuntime", dependencies: ["APIRuntime"], path: "Sources/Runtime/Server",
      swiftSettings: library),
    .testTarget(
      name: "OneRPCTests",
      dependencies: [
        "OneRPC",
        .product(name: "SwiftSyntax", package: "swift-syntax"),
        .product(name: "SwiftParser", package: "swift-syntax"),
      ],
      swiftSettings: strict),
    .testTarget(
      name: "AcceptanceTests", dependencies: ["OneRPC"], swiftSettings: strict),
  ]
)
