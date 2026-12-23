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

  /// Gives each file a date of long ago, which a write takes from it.
  func age(_ paths: [String]) throws {
    for path in paths {
      try FileManager.default.setAttributes(
        [.modificationDate: longAgo], ofItemAtPath: root.appending(path: path).path)
    }
  }

  /// Those of the files that have been written since age gave them their date.
  func written(of paths: [String]) throws -> [String] {
    try paths.filter {
      try FileManager.default.attributesOfItem(atPath: root.appending(path: $0).path)[
        .modificationDate] as? Date != longAgo
    }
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

private let longAgo = Date(timeIntervalSince1970: 1_000_000_000)

private let paths = [
  "Sources/One/API.generated.swift", "Sources/OneServer/API.server.generated.swift",
  "Sources/Two/API.generated.swift", "Sources/TwoServer/API.server.generated.swift",
]

private let records = ["Schema/v1/API.released.txt", "Schema/v2/API.released.txt"]

private let both = [config(version: "v1", module: "One"), config(version: "v2", module: "Two")]

/// Two Configs that each write every kind of file, with the paths of each in their order. The second's stand before the
/// first's, and no Config's files are in the order it declares them.
private let ofEveryKind: [(config: Config, paths: [String])] = [("v1", "Two"), ("v2", "One")].map {
  version, module in
  let config = Config(
    version: version, module: module,
    kotlin: Kotlin(sourceRoot: "Android/", package: "app.\(module)"),
    typeScript: TypeScript(folder: "Web/\(module)/"), server: Server(sourceRoot: "Sources/"))
  return (
    config,
    [
      "Android/app/\(module)/Api.generated.kt", "Sources/\(module)/API.generated.swift",
      "Sources/\(module)Server/API.server.generated.swift", "Web/\(module)/API.generated.ts",
    ]
  )
}

/// Two Configs that write one file of a kind, and its path. Two that write one server's file are of one module and
/// write one API file too: the server's is the one told, as its path stands first here.
private let ofOneFile: [(configs: [Config], path: String)] = {
  func two(_ modules: [String], _ change: (inout Config) -> Void = { _ in }) -> [Config] {
    zip(["v1", "v2"], modules).map { version, module in
      var config = Config(
        version: version, module: module, kotlin: nil, typeScript: nil, server: nil)
      change(&config)
      return config
    }
  }
  return [
    (two(["One", "One"]), "Sources/One/API.generated.swift"),
    (
      two(["One", "Two"]) { $0.kotlin = Kotlin(sourceRoot: "android/", package: "app.api") },
      "android/app/api/Api.generated.kt"
    ),
    (
      two(["One", "Two"]) { $0.typeScript = TypeScript(folder: "web/") },
      "web/API.generated.ts"
    ),
    (
      two(["One", "One"]) { $0.server = Server(sourceRoot: "Server/") },
      "Server/OneServer/API.server.generated.swift"
    ),
  ]
}()

struct GenerateMainTests {
  @Test func noWordWritesTheFilesOfEveryConfigAndSaysEach() throws {
    let project = try Project()
    #expect(try project.says([], of: both) == paths.map { "OneRPC: wrote \($0)" })
    for config in both {
      #expect(try staleFiles(config, root: project.root) == [])
    }
    #expect(try project.text(of: paths[2]).contains("pathPrefix = \"v2/\""))
  }

  @Test func theFilesOfEveryKindAreSaidInTheOrderOfTheConfigsThenOfTheirPaths() throws {
    let project = try Project()
    let configs = ofEveryKind.map(\.config)
    let paths = ofEveryKind.flatMap(\.paths)
    #expect(try project.says([], of: configs) == paths.map { "OneRPC: wrote \($0)" })
    #expect(try project.says([], of: configs) == paths.map { "OneRPC: unchanged \($0)" })
  }

  @Test func staleFilesNamesTheFilesOfEveryKindInTheOrderOfTheirPaths() throws {
    let project = try Project()
    for (config, paths) in ofEveryKind {
      #expect(try staleFiles(config, root: project.root) == paths)
    }
  }

  /// Its date stays, so a build does not take it for a change.
  @Test(arguments: [([], paths), (["release"], records)])
  func aFileThatHoldsWhatIsGeneratedIsNotWrittenAndIsSaidToBeUnchanged(
    words: [String], files: [String]
  ) throws {
    let project = try Project()
    #expect(try project.says(words, of: both) == files.map { "OneRPC: wrote \($0)" })
    try project.age(files)
    #expect(try project.says(words, of: both) == files.map { "OneRPC: unchanged \($0)" })
    #expect(try project.written(of: files) == [])
  }

  @Test(arguments: [([], paths), (["release"], records)])
  func aChangeOfOneVersionsSchemaWritesThatVersionsFilesAlone(words: [String], files: [String])
    throws
  {
    let project = try Project()
    _ = try project.says(words, of: both)
    try project.age(files)
    try project.put(
      schema + "\nenum Pong: SignedOut { struct Input {}; struct Output {} }",
      at: "Schema/v2/Ping.swift")
    let (first, second) = (files.prefix(files.count / 2), files.suffix(files.count / 2))
    #expect(
      try project.says(words, of: both)
        == first.map { "OneRPC: unchanged \($0)" } + second.map { "OneRPC: wrote \($0)" })
    #expect(try project.written(of: files) == Array(second))
  }

  /// Told by the read's error, as a file that is replaced unread gives the write's or none. A folder is in its place, as
  /// a file that no one may read is read by root all the same.
  @Test func aFileThatIsThereAndCannotBeReadEndsTheProgramWithFoundationsErrorOfTheRead() throws {
    let project = try Project()
    try project.put("by hand", at: paths[0] + "/Kept.swift")
    let error = #expect(throws: CocoaError.self) { try project.says([], of: both) }
    #expect(error?.code == .fileReadUnknown)
    #expect(try project.text(of: paths[0] + "/Kept.swift") == "by hand")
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

  /// é in its two spellings is one String and, on Linux, two files, which are both read, in one order whatever order the
  /// folder gives them in. A Mac's file system holds the two names as one file, so this test is Linux's.
  @Test func twoSchemaFilesWhoseNamesAreOneTextToSwiftAreBothRead() throws {
    let project = try Project()
    for (name, method) in [("\u{E9}", "Second"), ("e\u{301}", "First")] {
      try project.put(
        "enum \(method): SignedOut { struct Input {}; struct Output {} }",
        at: "Schema/v1/\(name).swift")
    }
    _ = try project.says([], of: [both[0]])
    let swift = try project.text(of: paths[0])
    let methods = swift.matches(of: /public enum (Ping|First|Second):/).map { String($0.1) }
    #expect(methods == ["Ping", "First", "Second"])
  }

  /// To Swift the letter U+0D4E and the . after it are one Character, and to a file system they are not.
  @Test func aSchemaFileWhoseNameEndsInALetterJoinedToTheDotIsRead() throws {
    let project = try Project()
    try project.put(
      "enum Login: SignedOut { struct Input {}; struct Output {} }",
      at: "Schema/v1/Login\u{D4E}.swift")
    _ = try project.says([], of: [both[0]])
    #expect(try project.text(of: paths[0]).contains("public enum Login:"))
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
    #expect(try project.says([], of: both).first == "OneRPC: wrote \(paths[0])")
    #expect(try project.text(of: "shared/API.swift").contains("public enum API"))
    try project.age(["shared/API.swift"])
    #expect(try project.says([], of: both).first == "OneRPC: unchanged \(paths[0])")
    #expect(try project.written(of: ["shared/API.swift"]) == [])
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

  @Test(arguments: ofOneFile)
  func twoConfigsThatWriteOneFileOfAKindAreRefusedByItsPath(configs: [Config], path: String) throws
  {
    #expect(
      try Project().refusal([], of: configs)
        == "OneRPC: two Configs write \(path), and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own"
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
