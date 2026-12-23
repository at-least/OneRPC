import Foundation
import ProcessRunner
import Testing

@testable import readme_package

@Test func theReadmesCodeBlocksAreTheConsumersFiles() {
  let readme = """
    ```swift
    // Schema/v1/Notes.swift
    struct Note {}
    ```
    ```swift
    // swift-tools-version: 6.2
    // Package.swift: the manifest
    let package = 1
    ```
    ```sh
    swift run generate
    swift test
    ```
    ```sh
    swift build
    ```
    ```swift
    // not a path.swift
    ```
    """
  #expect(
    consumerFiles(readme: readme) == [
      "Schema/v1/Notes.swift": "// Schema/v1/Notes.swift\nstruct Note {}\n",
      "Package.swift":
        "// swift-tools-version: 6.2\n// Package.swift: the manifest\nlet package = 1\n",
      "commands.sh": "swift run generate\nswift test\n",
    ])
}

private let files = [
  "Schema/v1/Notes.swift": "", "Sources/generate/main.swift": "",
  "Tests/GenerateTests/GenerateTests.swift": "", "commands.sh": "",
  "Package.swift":
    #"[.package(url: "https://github.com/at-least/one-rpc.git", .upToNextMinor(from: "0.23.0"))]"#,
]

@Test func theManifestDependsOnTheCheckoutInPlaceOfAVersion() throws {
  #expect(
    try consumerFiles(files, dependingOn: "../one-rpc")["Package.swift"]
      == #"[.package(path: "../one-rpc")]"#)
}

@Test func aFileNoBlockMakesAndAManifestOfNoVersionAreRefused() {
  var lacking = files
  lacking["commands.sh"] = nil
  #expect(throws: Refused.self) { try consumerFiles(lacking, dependingOn: "../one-rpc") }
  var another = files
  another["Package.swift"] = #"[.package(path: "../one-rpc")]"#
  #expect(throws: Refused.self) { try consumerFiles(another, dependingOn: "../one-rpc") }
}
