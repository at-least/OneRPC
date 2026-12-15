// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [
  .treatAllWarnings(as: .error), .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .strictMemorySafety(),
]

// a library that holds the generated files says of each public type whether it is Sendable, and cannot edit them
let library: [SwiftSetting] = strict + [.treatWarning("ExplicitSendable", as: .error)]

func targets(of api: String) -> [Target] {
  [
    .target(name: api, swiftSettings: library),
    .target(name: api + "Server", dependencies: [.target(name: api)], swiftSettings: library),
  ]
}

// each has no method of a kind the other has, and TwoVersions answers both as one server's two versions
let apis = ["SignedOutAlone", "SignedInAlone"]

let package = Package(
  name: "Reduced",
  platforms: [.macOS(.v15)],
  targets: apis.flatMap(targets) + [
    .target(
      name: "TwoVersions",
      dependencies: apis.flatMap { api in
        [.target(name: api), .target(name: api + "Server")]
      },
      swiftSettings: strict),
    .testTarget(
      name: "TwoVersionsTests", dependencies: ["TwoVersions"] + apis.map { .target(name: $0) },
      swiftSettings: strict),
  ]
)
