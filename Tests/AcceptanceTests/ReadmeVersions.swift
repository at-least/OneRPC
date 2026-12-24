import Foundation
import OneRPC

/// README.md's block of a generate program of two versions, as it is there but for its indentation, compiled, and called
/// by nobody: Tests/OneRPCTests/ReadmeTests.swift compares the two. The program of one version is a file of the package that
/// the gate's step readme builds, which has room for no second.
func generatingTwoVersions(root: @escaping () -> URL) -> Never {
  // Schema/v1 and Schema/v2, each a Config
  func configs() -> [Config] {
    ["v1", "v2"].map { version in
      Config(
        version: version, module: "API" + version,
        kotlin: Kotlin(sourceRoot: "android/app/src/main/java/", package: "app.api." + version),
        typeScript: TypeScript(folder: "web/src/api/" + version + "/"),
        server: Server(sourceRoot: "Sources/"))
    }
  }

  generateMain(configs(), root: root())
}
