import Foundation
import OneRPC
import ProcessRunner
import Testing

@testable import public_names

private func withFolder(_ files: [String: String], _ test: (String) throws -> Void) throws {
  let folder = FileManager.default.temporaryDirectory
    .appending(path: "public-names-\(UUID().uuidString)").standardizedFileURL
  defer { try? FileManager.default.removeItem(at: folder) }
  for (name, text) in files {
    let file = folder.appending(path: name)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: file, atomically: true, encoding: .utf8)
  }
  try test(folder.path)
}

@Test func theFilesAreWrittenOfTheSchemaInTheFolderAndNotOfThisCommits() throws {
  let schema =
    "struct Failure: Error { var code: String }\nstruct OnlyHere { var a: Int }\nenum Ping: Get { struct Output { var only: OnlyHere } }\n"
  try withFolder(["p/Schema/v1/A.swift": schema]) { folder in
    let config = Config(version: "v1", module: "M", kotlin: nil, typeScript: nil, server: nil)
    let paths = try write(config, ofPackage: "p", in: folder)
    #expect(paths == ["p/Sources/M/API.generated.swift"])
    let text = try String(contentsOfFile: "\(folder)/\(paths[0])", encoding: .utf8)
    #expect(text.contains("public struct OnlyHere"))
  }
}

@Test func aFileOfTheLastVersionThatIsNotComparedIsRefusedUnlessItIsLeftOut() throws {
  let files = [
    "a/API.generated.swift": "", "b/API.server.generated.swift": "", "b/Other.swift": "",
  ]
  try withFolder(files) { folder in
    func refusal(compared: Set<String>, leftOut: [String: String]) -> String? {
      do {
        try refuseAFileNotCompared(
          in: folder, version: "v1.2.0", compared: compared, leftOut: leftOut)
        return nil
      } catch { return "\(error)" }
    }
    let (a, b) = ("a/API.generated.swift", "b/API.server.generated.swift")
    #expect(refusal(compared: [a, b], leftOut: [:]) == nil)
    #expect(refusal(compared: [a], leftOut: [b: "why"]) == nil)
    #expect(
      refusal(compared: [a], leftOut: [:])?.hasPrefix("v1.2.0 has \(b), which this commit's module")
        == true)
    #expect(
      refusal(compared: [a, b, "c"], leftOut: [:])?.hasPrefix("v1.2.0 has no c to compare with")
        == true)
  }
}

@Test func eachFileLeftOutIsGeneratedByThisCommitAndHasItsReason() {
  let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  let missing = leftOut.filter { file, why in
    why.isEmpty || !FileManager.default.fileExists(atPath: root.appending(path: file).path)
  }
  #expect(missing == [:], "take what integration/ has no more out of leftOut")
}

@Test func aCloneWithoutNpmsPackagesIsRefusedWithTheCommandThatInstallsThem() throws {
  try withFolder(["last/a.ts": "export {};\n"]) { root in
    let refused = #expect(throws: (any Error).self) {
      try typeScriptDeclarations(of: ["a.ts"], in: ["\(root)/last"], root: root)
    }
    #expect(
      refused.map { "\($0)" }
        == "\(root)/integration/typescript/node_modules/.bin/tsc is not there, which reads the TypeScript files: npm's packages are not installed in this clone. Run npm ci --ignore-scripts in integration/typescript"
    )
  }
}
