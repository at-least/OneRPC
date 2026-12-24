import OneRPC

/// The APIs whose files are compared, each with the folder of its package. A file of the last version that none of them
/// writes is refused, so an API that a version has first is asked for here in the first change after its tag.
let apis: [(folder: String, config: Config)] =
  [
    (
      "integration/swift",
      Config(
        version: "v1", module: "App",
        kotlin: Kotlin(sourceRoot: "../kotlin/src/main/kotlin/", package: "app.api"),
        typeScript: TypeScript(folder: "../typescript/src/"), server: Server(sourceRoot: "Sources/")
      )
    )
  ]
  + [("SignedOutAlone", "v1"), ("SignedInAlone", "v2")].map { name, version in
    (
      "integration/reduced",
      Config(
        version: version, module: name, kotlin: nil,
        typeScript: TypeScript(folder: "../typescript/src/\(name)/"),
        server: Server(sourceRoot: "Sources/"))
    )
  }

/// The generated files that are not compared, each with why.
let leftOut = [
  "integration/kotlin/src/main/kotlin/app/library/Api.generated.kt":
    "the same API as app/api's, internal to a library, so no project's code calls it",
  "integration/kotlin/src/test/kotlin/app/readme/Api.generated.kt": sameWriters,
  "integration/swift/Sources/Readme/API.generated.swift": sameWriters,
  "integration/swift/Sources/ReadmeServer/API.server.generated.swift": sameWriters,
  "integration/typescript/src/readme/api/API.generated.ts": sameWriters,
]
private let sameWriters = "README.md's API, which has no declaration of OneRPC's that App has not"
