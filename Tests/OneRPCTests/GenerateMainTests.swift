import Foundation
import Testing

@testable import OneRPC

private func config(version: String, module: String) -> Config {
  Config(
    version: version, module: module, kotlin: nil, typeScript: nil,
    server: Server(sourceRoot: "Sources/"))
}

/// A folder that holds one schema as v1 and as v2, gone when the test ends.
private final class Project {
  let root = FileManager.default.temporaryDirectory.appending(path: "OneRPC-\(UUID().uuidString)")

  init(second: String = schema) throws {
    try put(schema, at: "Schema/v1/Ping.swift")
    try put(second, at: "Schema/v2/Ping.swift")
  }

  deinit {
    try? FileManager.default.removeItem(at: root)
  }

  func put(_ text: String, at path: String) throws {
    let file = root.appending(path: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }

  func text(of path: String) throws -> String {
    try String(contentsOf: root.appending(path: path), encoding: .utf8)
  }

  /// What the program says it did.
  func says(_ words: [String], of configs: [Config]) throws -> [String] {
    var said: [String] = []
    try carryOut(words, of: configs, root: root) { said.append($0) }
    return said
  }

  /// What it is refused with, told apart from a refusal that came after a file was written.
  func refusal(_ words: [String], of configs: [Config]) throws -> String {
    let before = try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted()
    do {
      return "refused nothing: \(try says(words, of: configs))"
    } catch {
      let after = try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted()
      return after == before ? "\(error)" : "wrote \(after), then refused: \(error)"
    }
  }
}

private let schema = """
  enum Ping: SignedOut { struct Input {}; struct Output {} }
  struct E: Error { var code: String }
  """

private let both = [config(version: "v1", module: "One"), config(version: "v2", module: "Two")]

struct GenerateMainTests {
  @Test func noWordWritesTheFilesOfEveryConfigAndSaysEach() throws {
    let project = try Project()
    let paths = [
      "Sources/One/API.generated.swift", "Sources/OneServer/API.server.generated.swift",
      "Sources/Two/API.generated.swift", "Sources/TwoServer/API.server.generated.swift",
    ]
    #expect(try project.says([], of: both) == paths.map { "OneRPC: wrote \($0)" })
    for config in both {
      #expect(try staleFiles(config, root: project.root) == [])
    }
    #expect(try project.text(of: paths[2]).contains("pathPrefix = \"v2/\""))
  }

  @Test func theKotlinFileIsWrittenUnderItsPackagesFolders() throws {
    let project = try Project()
    var config = config(version: "v1", module: "One")
    config.server = nil
    config.kotlin = Kotlin(sourceRoot: "android/src/", package: "com.example.api")
    _ = try project.says([], of: [config])
    let kotlin = try project.text(of: "android/src/com/example/api/Api.generated.kt")
    #expect(kotlin.contains("\npackage com.example.api\n"))
  }

  @Test func aHandWrittenFileOfTheModulesFolderIsLeftAsItIs() throws {
    let project = try Project()
    try project.put("// written by hand\n", at: "Sources/One/Placeholder.swift")
    _ = try project.says([], of: both)
    #expect(try project.text(of: "Sources/One/Placeholder.swift") == "// written by hand\n")
  }

  @Test func aFileThatIsALinkStaysOneAndWhatItNamesIsWritten() throws {
    let project = try Project()
    try project.put("old", at: "shared/API.swift")
    try project.put("", at: "Sources/One/Placeholder.swift")
    let link = project.root.appending(path: "Sources/One/API.generated.swift")
    try FileManager.default.createSymbolicLink(
      at: link, withDestinationURL: project.root.appending(path: "shared/API.swift"))
    _ = try project.says([], of: both)
    #expect(try project.text(of: "shared/API.swift").contains("public enum API"))
    _ = try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
  }

  @Test func releaseWritesTheRecordOfEveryConfigAndNoOtherFile() throws {
    let project = try Project()
    #expect(
      try project.says(["release"], of: both) == [
        "OneRPC: wrote Schema/v1/API.released.txt", "OneRPC: wrote Schema/v2/API.released.txt",
      ])
    #expect(
      try project.text(of: "Schema/v2/API.released.txt")
        .hasSuffix("\nPing: SignedOut\npathPrefix: \"v2/\"\n"))
    #expect(
      !FileManager.default.fileExists(atPath: project.root.appending(path: "Sources").path))
  }

  /// A misspelt release that wrote the files would leave what ships free to change, and say nothing.
  @Test(arguments: [["relase"], ["Release"], ["--release"], ["release", "v1"], ["write"], [""]])
  func anyOtherWordIsRefusedWithTheWordsToWrite(words: [String]) throws {
    #expect(
      try Project().refusal(words, of: both)
        == "OneRPC: the generate program does not take \"\(words.joined(separator: " "))\", and wrote nothing; give it no word to write the files, or the one word release, before a build that ships, to write the schema's wire down as released"
    )
  }

  @Test(arguments: [[], ["release"]])
  func aFaultOfTheSecondConfigIsRefusedBeforeAFileOfTheFirstIsWritten(words: [String]) throws {
    let project = try Project(second: "struct E: Error { var code: Float }")
    #expect(try project.refusal(words, of: both).hasPrefix("OneRPC: Schema/v2/Ping.swift:1: "))
  }

  @Test func twoConfigsThatWriteOneFileAreRefused() throws {
    let same = [config(version: "v1", module: "One"), config(version: "v2", module: "One")]
    #expect(
      try Project().refusal([], of: same)
        == "OneRPC: two Configs write Sources/One/API.generated.swift, and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own"
    )
  }

  /// One version's files may be written for two modules. Its record is of the schema and the version alone, so the two
  /// write one text and nothing is lost.
  @Test func twoConfigsOfOneVersionWriteTheirFilesAndReleaseTheRecordOfOne() throws {
    let two = [config(version: "v1", module: "One"), config(version: "v1", module: "Two")]
    let record = "Schema/v1/API.released.txt"
    let alone = try Project()
    _ = try alone.says(["release"], of: [two[0]])
    let project = try Project()
    #expect(try project.says([], of: two).count == 4)
    _ = try project.says(["release"], of: two)
    #expect(try project.text(of: record) == alone.text(of: record))
  }

  /// The folder's own name is in no Config, so the path that leaves the root and comes back is a spelling of its own.
  @Test func twoConfigsThatWriteOneFileByAPathThatLeavesTheRootAreRefused() throws {
    let project = try Project()
    var two = both
    two[0].typeScript = TypeScript(folder: "web/")
    two[1].typeScript = TypeScript(folder: "../\(project.root.lastPathComponent)/web/")
    #expect(try project.refusal([], of: two).hasPrefix("OneRPC: two Configs write "))
  }

  /// What is refused of the Configs is refused before a release is written down too.
  @Test func twoConfigsThatWriteOneFileAreRefusedForTheWordRelease() throws {
    let same = [config(version: "v1", module: "One"), config(version: "v2", module: "One")]
    #expect(try Project().refusal(["release"], of: same).hasPrefix("OneRPC: two Configs write "))
  }

  @Test func noConfigIsRefused() throws {
    #expect(try Project().refusal([], of: []).contains("is given no Config"))
  }
}
