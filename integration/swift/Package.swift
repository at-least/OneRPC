// swift-tools-version: 6.2
import PackageDescription

// the strictest a consumer compiles the generated files with; the package of README.md's code blocks, which the gate's
// step readme builds, is a consumer with none of these
let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error), .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .strictMemorySafety(),
]

// a library that holds the generated files says of each public type whether it is Sendable, and cannot edit them
let library: [SwiftSetting] = strict + [.treatWarning("ExplicitSendable", as: .error)]

let package = Package(
  name: "App",
  platforms: [.macOS(.v15)],
  // what integration/refused is built against
  products: [
    .library(name: "App", targets: ["App"]),
    .library(name: "AppServer", targets: ["AppServer"]),
  ],
  targets: [
    .target(name: "App", swiftSettings: library),
    .target(name: "AppServer", dependencies: ["App"], swiftSettings: library),
    // README.md's Swift blocks, and the API of its own schema that they are compiled with
    .target(name: "Readme", swiftSettings: library),
    .target(name: "ReadmeServer", dependencies: ["Readme"], swiftSettings: library),
    .target(
      name: "ReadmeBlocks", dependencies: ["Readme", "ReadmeServer"], swiftSettings: strict),
    .testTarget(name: "AppTests", dependencies: ["App"], swiftSettings: strict),
    .testTarget(name: "ServerTests", dependencies: ["App", "AppServer"], swiftSettings: strict),
    .testTarget(
      name: "ReadmeBlocksTests", dependencies: ["Readme", "ReadmeServer", "ReadmeBlocks"],
      swiftSettings: strict),
  ]
)
