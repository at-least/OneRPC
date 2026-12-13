// swift-tools-version: 6.2
import PackageDescription

// no upcoming feature: a consumer that takes none compiles the generated files too; integration/swift takes them all
let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

func targets(of api: String) -> [Target] {
  [
    .target(name: api + "API", swiftSettings: strict),
    .target(
      name: api + "Server", dependencies: [.target(name: api + "API")], swiftSettings: strict),
  ]
}

let apis = [
  "GetsAlone", "SignedInAlone", "SignedOutAlone", "GetAndSignedIn", "SignedOutAndSignedIn",
]

let package = Package(
  name: "Reduced",
  platforms: [.macOS(.v14)],
  targets: apis.flatMap(targets) + [
    .target(
      name: "TwoVersions",
      dependencies: ["GetAndSignedIn", "SignedOutAndSignedIn"].flatMap { api in
        [.target(name: api + "API"), .target(name: api + "Server")]
      },
      swiftSettings: strict),
    .testTarget(name: "TwoVersionsTests", dependencies: ["TwoVersions"], swiftSettings: strict),
  ]
)
