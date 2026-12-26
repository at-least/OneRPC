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

  /// A link at path that holds the words of what it names.
  func link(_ path: String, to named: String) throws {
    let link = root.appending(path: path)
    try FileManager.default.createDirectory(
      at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: named)
  }

  func setMode(_ mode: Int, of path: String) throws {
    try FileManager.default.setAttributes(
      [.posixPermissions: mode], ofItemAtPath: root.appending(path: path).path)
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
    try carryOut(
      words, of: configs, root: root, elapsed: { .milliseconds(41) }, say: { said.append($0) })
    return said
  }

  /// What it says of the files.
  func saysOfFiles(_ words: [String], of configs: [Config]) throws -> [String] {
    try says(words, of: configs)
      .filter { $0.hasPrefix("OneRPC: wrote ") || $0.hasPrefix("OneRPC: unchanged ") }
  }

  /// What it is refused with, where a folder cannot be read to tell whether a file was written.
  func refusalAlone(of configs: [Config]) -> String {
    do {
      return "refused nothing: \(try says([], of: configs))"
    } catch {
      return "\(error)"
    }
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

/// A run of the whole program that fails, in a process of its own.
private struct Failing: Sendable, CustomTestStringConvertible {
  let testDescription: String
  var words: [String] = []
  /// The version and the module of each Config.
  var configs = [["v1", "One"], ["v2", "Two"]]
  var prepare: @Sendable (Project) throws -> Void = { _ in }
  /// How the first line and the last name what was asked, and how the first names the versions.
  var asked = "generate"
  var versions = "v1, v2"
  /// What each line of the refusal begins with.
  let refused: [String]
}

private let failing = [
  Failing(
    testDescription: "a misspelt word", words: ["relase"], asked: "\"relase\"",
    refused: ["OneRPC: the generate program does not take \"relase\", "]),
  Failing(
    testDescription: "words of several lines", words: ["re\nlase", "now"],
    asked: "\"re lase now\"",
    refused: ["OneRPC: the generate program does not take \"re lase now\", "]),
  Failing(
    testDescription: "no Config", configs: [], versions: "no version",
    refused: ["OneRPC: generateMain is given no Config"]),
  Failing(
    testDescription: "faults of a Config",
    configs: [["v1", "One"], ["v2/", "2wo"], ["", "One"]],
    versions: "v1, v2/, \"\"",
    refused: ["OneRPC: version \"v2/\" is no folder's name", "OneRPC: module \"2wo\" is not"]),
  Failing(
    testDescription: "a version of two lines", configs: [["v\n1", "One"]], versions: "v 1",
    refused: ["OneRPC: version \"v 1\" is no folder's name"]),
  Failing(
    testDescription: "two versions in one folder of a Mac",
    configs: [["v1", "One"], ["V1", "Two"]], versions: "v1, V1",
    refused: ["OneRPC: two Configs have the versions v1 and V1"]),
  Failing(
    testDescription: "two Configs of one file", words: ["release"],
    configs: [["v1", "One"], ["v2", "One"]], asked: "release",
    refused: ["OneRPC: two Configs write "]),
  Failing(
    testDescription: "a schema with two faults",
    prepare: {
      try $0.put(
        schema.replacing("var code: String", with: "var a: Float\n var b: Float"),
        at: "Schema/v2/Ping.swift")
    },
    refused: ["OneRPC: Schema/v2/Ping.swift:2: ", "OneRPC: Schema/v2/Ping.swift:3: "]),
  Failing(
    testDescription: "a release of files that are not there", words: ["release"], asked: "release",
    refused: paths.map { "OneRPC: \($0) is not what" } + ["OneRPC: release wrote nothing"]),
  Failing(
    testDescription: "a file that cannot be read",
    prepare: { try $0.put("by hand", at: paths[0] + "/Kept.swift") },
    refused: ["OneRPC: \(paths[0]) cannot be read, "]),
  Failing(
    testDescription: "a write that fails", prepare: { try $0.put("in the way", at: "Sources/Two") },
    refused: ["OneRPC: \(paths[2]) cannot be written, "]),
]

private func lines(_ printed: [UInt8]) -> [String] {
  String(decoding: printed, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
    .map(String.init)
}

/// Of the process it is called in, one of a test's own.
private func giveStandardOutputNoReader() throws {
  let pipe = Pipe()
  try pipe.fileHandleForReading.close()
  try put(pipe.fileHandleForWriting, inPlaceOf: STDOUT_FILENO)
}

/// Of the process it is called in, one of a test's own. A handle that nothing holds closes its descriptor, so it is held
/// until the descriptor's copy is made.
private func put(_ handle: FileHandle, inPlaceOf descriptor: Int32) throws {
  try withExtendedLifetime(handle) {
    try #require(dup2(handle.fileDescriptor, descriptor) == descriptor)
  }
}

/// Has a write to this pipe that nobody reads send no signal, by F_SETNOSIGPIPE, whose number stands here as Linux has no
/// such name. Gives whether the system has the setting for a pipe, and throws where the call fails of anything else.
private func sendNoSignal(ofPipe descriptor: Int32) throws -> Bool {
  if fcntl(descriptor, 73, 1) != -1 { return true }
  let code = try #require(POSIXErrorCode(rawValue: errno))
  guard code == .EINVAL else { throw POSIXError(code) }
  return false
}

private func aPipeCanSendNoSignal() throws -> Bool {
  let pipe = Pipe()
  // a pipe that nothing holds closes its descriptors
  return try withExtendedLifetime(pipe) {
    try sendNoSignal(ofPipe: pipe.fileHandleForWriting.fileDescriptor)
  }
}

/// The letter ệ in its five spellings, each a name of its own on Linux and all one String, in the order of their bytes.
private let spellingsOfOneLetter = [
  "e\u{302}\u{323}", "e\u{323}\u{302}", "\u{EA}\u{323}", "\u{1EB9}\u{302}", "\u{1EC7}",
]

/// Whether the file system of the tests' folders holds é in its two spellings as two names.
private func holdsBothSpellings() throws -> Bool {
  let folder = FileManager.default.temporaryDirectory.appending(path: "OneRPC-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  for name in ["\u{E9}", "e\u{301}"] {
    try Data().write(to: folder.appending(path: name))
  }
  return try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2
}

/// What to do about a path of more links than are followed. The count begins at the root of the disk, so some may be on
/// the way to the project, as a Mac's /var is, which are not the project's to change.
private func wordsOfTooManyLinks(under root: URL) -> String {
  ", the most that are followed; leave those on the way to \(root.path) as they are and go by fewer of the rest: where a link names another link, have it name the file or the folder at the end of them instead, and where none does, put the file or the folder itself in the place of one; then run the same command again"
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

/// Two Configs that write one file on a Mac and two on Linux, and the two paths.
private let ofOneFileOnAMac: [(configs: [Config], first: String, second: String)] = {
  func two(_ modules: [String], _ change: (inout Config, Int) -> Void = { _, _ in }) -> [Config] {
    modules.enumerated().map { index, module in
      var config = Config(
        version: "v\(index + 1)", module: module, kotlin: nil, typeScript: nil, server: nil)
      change(&config, index)
      return config
    }
  }
  return [
    (two(["API", "Api"]), "Sources/API/API.generated.swift", "Sources/Api/API.generated.swift"),
    (
      two(["One", "Two"]) {
        $0.kotlin = Kotlin(sourceRoot: "android/", package: ["app.api", "app.API"][$1])
      },
      "android/app/api/Api.generated.kt", "android/app/API/Api.generated.kt"
    ),
    (
      two(["One", "Two"]) { $0.typeScript = TypeScript(folder: ["web/", "Web/"][$1]) },
      "web/API.generated.ts", "Web/API.generated.ts"
    ),
    (
      two(["One", "Two"]) {
        $0.typeScript = TypeScript(folder: ["caf\u{E9}/", "cafe\u{301}/"][$1])
      },
      "caf\u{E9}/API.generated.ts", "cafe\u{301}/API.generated.ts"
    ),
  ]
}()

struct GenerateMainTests {
  @Test func noWordWritesTheFilesOfEveryConfigAndSaysEach() throws {
    let project = try Project()
    let said = try project.saysOfFiles([], of: both)
    #expect(said == paths.map { "OneRPC: wrote \($0)" })
    for config in both {
      let stale = try staleFiles(config, root: project.root)
      #expect(stale == [])
    }
    let file = try project.text(of: paths[2])
    #expect(file.contains("pathPrefix = \"v2/\""))
  }

  @Test func theFilesOfEveryKindAreSaidInTheOrderOfTheConfigsThenOfTheirPaths() throws {
    let project = try Project()
    let configs = ofEveryKind.map(\.config)
    let paths = ofEveryKind.flatMap(\.paths)
    let said = try project.saysOfFiles([], of: configs)
    #expect(said == paths.map { "OneRPC: wrote \($0)" })
    let saidAgain = try project.saysOfFiles([], of: configs)
    #expect(saidAgain == paths.map { "OneRPC: unchanged \($0)" })
  }

  @Test func staleFilesNamesTheFilesOfEveryKindInTheOrderOfTheirPaths() throws {
    let project = try Project()
    for (config, paths) in ofEveryKind {
      let stale = try staleFiles(config, root: project.root)
      #expect(stale == paths)
    }
  }

  /// Its date stays, so a build does not take it for a change.
  @Test(arguments: [([], paths), (["release"], records)])
  func aFileThatHoldsWhatIsGeneratedIsNotWrittenAndIsSaidToBeUnchanged(
    words: [String], files: [String]
  ) throws {
    let project = try Project()
    if words == ["release"] {
      _ = try project.says([], of: both)
    }
    let said = try project.saysOfFiles(words, of: both)
    #expect(said == files.map { "OneRPC: wrote \($0)" })
    try project.age(files)
    let saidAgain = try project.saysOfFiles(words, of: both)
    #expect(saidAgain == files.map { "OneRPC: unchanged \($0)" })
    let written = try project.written(of: files)
    #expect(written == [])
  }

  @Test(arguments: [([], paths), (["release"], records)])
  func aChangeOfOneVersionsSchemaWritesThatVersionsFilesAlone(words: [String], files: [String])
    throws
  {
    let project = try Project()
    let isRelease = words == ["release"]
    _ = try project.says([], of: both)
    if isRelease {
      _ = try project.says(words, of: both)
    }
    try project.put(
      schema + "\nenum Pong: SignedOut { struct Input {}; struct Output {} }",
      at: "Schema/v2/Ping.swift")
    if isRelease {
      _ = try project.says([], of: both)
    }
    try project.age(files)
    let (first, second) = (files.prefix(files.count / 2), files.suffix(files.count / 2))
    let said = try project.saysOfFiles(words, of: both)
    #expect(
      said
        == first.map { "OneRPC: unchanged \($0)" } + second.map { "OneRPC: wrote \($0)" })
    let written = try project.written(of: files)
    #expect(written == Array(second))
  }

  /// The process ends by itself in each, and a last line says how. The first is on standard output, and says of which
  /// versions and under which root whatever is refused.
  @Test(arguments: failing)
  fileprivate func aRunThatFailsSaysWithWhatItBeganWhyItFailedAndHowItEnded(run: Failing)
    async throws
  {
    let project = try Project()
    try run.prepare(project)
    let (words, configs, root) = (run.words, run.configs, project.root.path)
    let result = await #expect(
      processExitsWith: .exitCode(1),
      observing: [\.standardOutputContent, \.standardErrorContent]
    ) { [words = words as [String], configs = configs as [[String]], root = root as String] in
      runGenerateProgram(
        words, of: configs.map { config(version: $0[0], module: $0[1]) }, root: URL(filePath: root))
    }
    let ended = try #require(result)
    let said = lines(ended.standardOutputContent)
    #expect(
      said.first == "OneRPC: \(run.asked) begins, of \(run.versions), under the root \(root)")
    let told = lines(ended.standardErrorContent)
    #expect(told.last == "", "the last line is ended: \(told)")
    let refused = told.dropLast(2)
    #expect(refused.count == run.refused.count, "\(refused)")
    for (line, start) in zip(refused, run.refused) {
      #expect(line.hasPrefix(start), "\(line)")
    }
    let last = try #require(told.dropLast().last)
    #expect(
      last.replacing(/after [0-9]+ ms/, with: "after 41 ms")
        == "OneRPC: \(run.asked) failed after 41 ms, exit status 1")
    for line in said.dropLast() + told.dropLast() {
      #expect(line.hasPrefix("OneRPC: "), "\(line)")
    }
  }

  @Test func aRunThatEndsWellSaysSoLastAndNothingOnStandardError() async throws {
    let project = try Project()
    let root = project.root.path
    let result = await #expect(
      processExitsWith: .exitCode(0),
      observing: [\.standardOutputContent, \.standardErrorContent]
    ) { [root = root as String] in
      runGenerateProgram([], of: both, root: URL(filePath: root))
    }
    let ended = try #require(result)
    let said = lines(ended.standardOutputContent)
    #expect(said.first == "OneRPC: generate begins, of v1, v2, under the root \(root)")
    #expect(
      said.suffix(2).map { $0.replacing(/in [0-9]+ ms/, with: "in 41 ms") }
        == ["OneRPC: generate is done in 41 ms: wrote 4, unchanged 0", ""])
    #expect(ended.standardErrorContent == [])
  }

  /// As on a disk that is full. The output is a file open to be read alone.
  @Test func aRunWhoseOutputCannotBeWrittenSaysSoAndHowItEnded() async throws {
    let project = try Project()
    let root = project.root.path
    let result = await #expect(
      processExitsWith: .exitCode(1), observing: [\.standardErrorContent]
    ) { [root = root as String] in
      let unwritable = try FileHandle(forReadingFrom: URL(filePath: "/dev/null"))
      try put(unwritable, inPlaceOf: STDOUT_FILENO)
      runGenerateProgram([], of: both, root: URL(filePath: root))
    }
    let told = lines(try #require(result).standardErrorContent)
    #expect(told.count == 3, "\(told)")
    #expect(
      told[0].hasPrefix(
        "OneRPC: standard output does not take the line \"OneRPC: generate begins, "),
      "\(told)")
    #expect(told[1].hasPrefix("OneRPC: generate failed after "), "\(told)")
  }

  /// Its reader has stopped. The process is given the signal's usual effect, which one started by another may lack.
  @Test func aRunWhoseReaderStopsIsKilledAndSaysNothingMore() async throws {
    let project = try Project()
    let root = project.root.path
    let result = await #expect(
      processExitsWith: .signal(SIGPIPE), observing: [\.standardErrorContent]
    ) { [root = root as String] in
      signal(SIGPIPE, SIG_DFL)
      try giveStandardOutputNoReader()
      runGenerateProgram([], of: both, root: URL(filePath: root))
    }
    #expect(try #require(result).standardErrorContent == [])
  }

  /// A Mac may send the signal of a write to the process, and the thread that writes comes back with the error before
  /// another has taken it. Here it always does, as the pipe is told to send none.
  @Test(
    .enabled(
      if: try aPipeCanSendNoSignal(),
      "a pipe of this system has no setting to send no signal, as Linux's, which sends it to the thread that writes"
    ))
  func aRunWhoseReaderStopsIsKilledWhereItsWriteFailsWithNoSignal() async throws {
    let project = try Project()
    let root = project.root.path
    let result = await #expect(
      processExitsWith: .signal(SIGPIPE), observing: [\.standardErrorContent]
    ) { [root = root as String] in
      signal(SIGPIPE, SIG_DFL)
      try giveStandardOutputNoReader()
      try #require(try sendNoSignal(ofPipe: STDOUT_FILENO))
      runGenerateProgram([], of: both, root: URL(filePath: root))
    }
    #expect(try #require(result).standardErrorContent == [])
  }

  /// So the test above is skipped where the system lacks the setting, and for no fault of the call.
  @Test func thatNoPipeIsAtADescriptorIsNotTakenForASystemWithoutTheSetting() {
    #expect(throws: POSIXError(.EBADF)) { try sendNoSignal(ofPipe: -1) }
  }

  @Test func aRunWhoseReaderStopsSaysSoAndHowItEndedWhereTheSignalIsIgnored() async throws {
    let project = try Project()
    let root = project.root.path
    let result = await #expect(
      processExitsWith: .exitCode(1), observing: [\.standardErrorContent]
    ) { [root = root as String] in
      signal(SIGPIPE, SIG_IGN)
      try giveStandardOutputNoReader()
      runGenerateProgram([], of: both, root: URL(filePath: root))
    }
    let told = lines(try #require(result).standardErrorContent)
    #expect(told.count == 3, "\(told)")
    #expect(
      told[0].hasPrefix(
        "OneRPC: standard output does not take the line \"OneRPC: generate begins, "),
      "\(told)")
    #expect(told[1].hasPrefix("OneRPC: generate failed after "), "\(told)")
  }

  @Test func aRunThatFailsAndCannotSayWhyTellsOfItByItsExitStatusAlone() async throws {
    let project = try Project()
    let root = project.root.path
    let result = await #expect(
      processExitsWith: .exitCode(1), observing: [\.standardOutputContent]
    ) { [root = root as String] in
      let unwritable = try FileHandle(forReadingFrom: URL(filePath: "/dev/null"))
      try put(unwritable, inPlaceOf: STDERR_FILENO)
      runGenerateProgram(["relase"], of: both, root: URL(filePath: root))
    }
    let said = lines(try #require(result).standardOutputContent)
    #expect(said == ["OneRPC: \"relase\" begins, of v1, v2, under the root \(root)", ""])
  }

  /// Told by the read's error, as a file that is replaced unread gives the write's or none. A folder is in its place, as
  /// a file that no one may read is read by root all the same.
  @Test func aFileThatIsThereAndCannotBeReadIsRefusedWithWhatToDo() throws {
    let project = try Project()
    try project.put("by hand", at: paths[0] + "/Kept.swift")
    let refusal = try project.refusal([], of: both)
    #expect(refusal.hasPrefix("OneRPC: \(paths[0]) cannot be read, "), "\(refusal)")
    #expect(
      refusal.hasSuffix(
        "; a file is written where what stands there is not what is generated, so let this user read it, chmod u+r \(paths[0]), or move it away"
      ), "\(refusal)")
    let file = try project.text(of: paths[0] + "/Kept.swift")
    #expect(file == "by hand")
  }

  @Test func aPathInACommandToRunIsQuotedWhereAShellWouldReadMoreInIt() {
    #expect(shellWord("/a/B-1_2/c.swift") == "/a/B-1_2/c.swift")
    #expect(shellWord("/My App/it's") == #"'/My App/it'\''s'"#)
    // a quote and the combining mark behind it are one Character, and to a shell the quote ends the word
    #expect(Array(shellWord("/it'\u{301}s").utf8) == Array("'/it'\\''\u{301}s'".utf8))
    // a command reads a word that begins with - as an option
    #expect(shellWord("-web/API.generated.ts") == "./-web/API.generated.ts")
    #expect(shellWord("-my web/API.generated.ts") == "'./-my web/API.generated.ts'")
  }

  @Test(.enabled(if: geteuid() != 0, "the user root reads a file of any mode"))
  func eachSchemaFileThatCannotBeReadIsRefusedByItsPathWithWhatToDo() throws {
    let project = try Project()
    let closed = ["Schema/v1/A.swift", "Schema/v1/Inner/B.swift"]
    for path in closed {
      try project.put("struct Held {}", at: path)
      try project.setMode(0, of: path)
    }
    let refusals = try project.refusal([], of: both).split(separator: "\n")
    #expect(refusals.count == 2, "\(refusals)")
    for (refusal, path) in zip(refusals, closed) {
      #expect(refusal.hasPrefix("OneRPC: \(path) cannot be read, "), "\(refusal)")
      #expect(
        refusal.hasSuffix(
          "; what stands in it is of the schema, so let this user read it, chmod u+r \(path), or take it out"
        ), "\(refusal)")
    }
  }

  /// A fault of what is declared may come of what was not read, and a link does not.
  @Test(.enabled(if: geteuid() != 0, "the user root reads a file of any mode"))
  func besideASchemaFileThatCannotBeReadALinkIsToldAndNoFaultOfWhatIsDeclared() throws {
    let project = try Project()
    try project.put("struct Held {}", at: "Schema/v1/A.swift")
    try project.setMode(0, of: "Schema/v1/A.swift")
    try project.put("struct Faulty { var a: Float }", at: "Schema/v1/B.swift")
    let ofTheFile = try project.refusal([], of: both)
    #expect(ofTheFile.hasPrefix("OneRPC: Schema/v1/A.swift cannot be read, "), "\(ofTheFile)")
    #expect(!ofTheFile.contains("\n"), "\(ofTheFile)")
    try project.link("Schema/v1/Linked", to: "../v2")
    let ofTheLink = try project.refusal([], of: both)
    #expect(ofTheLink.hasPrefix("OneRPC: Schema/v1/Linked is a link to ../v2, "), "\(ofTheLink)")
    #expect(!ofTheLink.contains("\n"), "\(ofTheLink)")
  }

  @Test(.enabled(if: geteuid() != 0, "the user root reads a file of any mode"))
  func aRecordThatCannotBeReadIsRefusedByItsPathWithWhatToDo() throws {
    let project = try Project()
    try project.put("", at: records[1])
    try project.setMode(0, of: records[1])
    let refusal = try project.refusal([], of: both)
    #expect(refusal.hasPrefix("OneRPC: \(records[1]) cannot be read, "), "\(refusal)")
    #expect(
      refusal.hasSuffix(
        "; the schema is held to what it says is released, so let this user read it, chmod u+r \(records[1]), or restore the file as it was committed"
      ), "\(refusal)")
  }

  /// It is there, and to say that it is no folder would have it written anew.
  @Test(.enabled(if: geteuid() != 0, "the user root looks into a folder of any mode"))
  func aVersionsFolderInOneThatCannotBeLookedIntoIsRefusedAsSuch() throws {
    let project = try Project()
    let folder = try fileWritten(at: "Schema", root: project.root).file.path
    try project.setMode(0, of: "Schema")
    defer { try? project.setMode(0o755, of: "Schema") }
    let refusal = project.refusalAlone(of: both)
    #expect(
      refusal.hasPrefix(
        "OneRPC: Schema/v1/ cannot be followed, as \(folder)/v1 cannot be looked at, "),
      "\(refusal)")
    #expect(refusal.contains("; mend what the error names, as with chmod u+x \(folder) where "))
  }

  /// Of twenty, the first in the order a folder gives its names in is seldom the first of the paths.
  @Test(.enabled(if: geteuid() != 0, "the user root reads a folder of any mode"))
  func ofTheFoldersThatCannotBeReadTheFirstOfTheirPathsIsRefused() throws {
    let project = try Project()
    let names = (10..<30).map { "Inner\($0)" }
    // the paths' order is not that of the folders with what is in each behind it: - comes before /
    let closed = names.map { "Schema/v1/\($0)-closed" } + names.map { "Schema/v1/\($0)/Closed" }
    for path in closed {
      try project.put("", at: path + "/A.swift")
      try project.setMode(0, of: path)
    }
    defer { for path in closed { try? project.setMode(0o755, of: path) } }
    for path in closed.sorted() {
      let refusal = project.refusalAlone(of: [both[0]])
      #expect(refusal.hasPrefix("OneRPC: \(path) cannot be read, "), "\(refusal)")
      try project.setMode(0o755, of: path)
    }
    _ = try project.says([], of: [both[0]])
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
  /// folder gives them in.
  @Test(
    .enabled(
      if: try holdsBothSpellings(), "this file system, as a Mac's, holds the two names as one file")
  )
  func twoSchemaFilesWhoseNamesAreOneTextToSwiftAreBothRead() throws {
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

  /// What is told of each file stands together, whatever order the folder gives them in.
  @Test(
    .enabled(
      if: try holdsBothSpellings(), "this file system, as a Mac's, holds the names as one file"))
  func whatIsToldOfPathsThatAreOneTextToSwiftStandsInTheOrderOfTheirBytes() throws {
    let names = spellingsOfOneLetter
    let faults = try notInOrder(
      names.flatMap { name in [1, 2].map { "Schema/v1/\(name).swift:\($0): " } }
    ) { try $0.put("func a() {}\nfunc b() {}", at: $1 + ".swift") }
    #expect(faults == nil)
    let notUTF8 = try notInOrder(
      names.map { "Schema/v1/\($0).swift:1: the file is not UTF-8 text" }
    ) { try Data([0xFF]).write(to: $0.root.appending(path: $1 + ".swift")) }
    #expect(notUTF8 == nil)
    let links = try notInOrder(names.map { "Schema/v1/\($0).swift is a link" }) {
      try $0.link($1 + ".swift", to: "../v2/Ping.swift")
    }
    #expect(links == nil)
    let versions = try notInOrder([
      "Schema/v1/ holds Schema/v1/\(names[0])/API.released.txt"
    ]) { try $0.put("", at: $1 + "/API.released.txt") }
    #expect(versions == nil)
  }

  @Test(
    .enabled(
      if: try holdsBothSpellings(), "this file system, as a Mac's, holds the names as one file"),
    .enabled(if: geteuid() != 0, "the user root reads a file of any mode"))
  func filesThatCannotBeReadAndAreOneTextToSwiftAreToldInTheOrderOfTheirBytes() throws {
    let unread = try notInOrder(
      spellingsOfOneLetter.map { "Schema/v1/\($0).swift cannot be read" }
    ) {
      try $0.put("", at: $1 + ".swift")
      try $0.setMode(0, of: $1 + ".swift")
    }
    #expect(unread == nil)
  }

  /// The refusal, where put has made something at the path of each spelling, with each letter that is not ASCII by its
  /// number; nil where its lines begin with those wanted, compared by bytes, as == takes the five for one.
  private func notInOrder(
    _ wanted: [String], where put: (Project, _ path: String) throws -> Void
  ) throws -> String? {
    let project = try Project()
    for name in spellingsOfOneLetter { try put(project, "Schema/v1/\(name)") }
    let refusal = project.refusalAlone(of: [both[0]])
    let told = refusal.split(separator: "\n")
    let isInOrder =
      told.count == wanted.count
      && zip(told, wanted).allSatisfy { $0.utf8.starts(with: "OneRPC: \($1)".utf8) }
    return isInOrder ? nil : refusal.unicodeScalars.map { $0.escaped(asASCII: true) }.joined()
  }

  /// To Swift the letter U+0D4E and the . after it are one Character, and to a file system they are not.
  @Test func aSchemaFileWhoseNameEndsInALetterJoinedToTheDotIsRead() throws {
    let project = try Project()
    try project.put(
      "enum Login: SignedOut { struct Input {}; struct Output {} }",
      at: "Schema/v1/Login\u{D4E}.swift")
    _ = try project.says([], of: [both[0]])
    let file = try project.text(of: paths[0])
    #expect(file.contains("public enum Login:"))
  }

  @Test func aHandWrittenFileOfTheModulesFolderIsLeftAsItIs() throws {
    let project = try Project()
    try project.put("// written by hand\n", at: "Sources/One/Placeholder.swift")
    _ = try project.says([], of: both)
    let file = try project.text(of: "Sources/One/Placeholder.swift")
    #expect(file == "// written by hand\n")
  }

  @Test func aFileThatIsALinkStaysOneAndWhatItNamesIsWritten() throws {
    let project = try Project()
    try project.put("old", at: "shared/API.swift")
    try project.put("", at: "Sources/One/Placeholder.swift")
    let link = project.root.appending(path: "Sources/One/API.generated.swift")
    try FileManager.default.createSymbolicLink(
      at: link, withDestinationURL: project.root.appending(path: "shared/API.swift"))
    let said = try project.saysOfFiles([], of: both)
    #expect(said.first == "OneRPC: wrote \(paths[0])")
    let file = try project.text(of: "shared/API.swift")
    #expect(file.contains("public enum API"))
    try project.age(["shared/API.swift"])
    let saidAgain = try project.saysOfFiles([], of: both)
    #expect(saidAgain.first == "OneRPC: unchanged \(paths[0])")
    let written = try project.written(of: ["shared/API.swift"])
    #expect(written == [])
    _ = try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
  }

  @Test func releaseWritesTheRecordOfEveryConfigAndNoOtherFile() throws {
    let project = try Project()
    _ = try project.says([], of: both)
    try project.age(paths)
    let said = try project.saysOfFiles(["release"], of: both)
    #expect(said == records.map { "OneRPC: wrote \($0)" })
    let released = try project.text(of: "Schema/v2/API.released.txt")
    #expect(
      released
        .hasSuffix("\nPing: SignedOut\npathPrefix: \"v2/\"\n"))
    let written = try project.written(of: paths)
    #expect(written == [])
  }

  /// A misspelt release that wrote the files would leave what ships free to change, and say nothing.
  @Test(arguments: [["relase"], ["Release"], ["--release"], ["release", "v1"], ["write"], [""]])
  func anyOtherWordIsRefusedWithTheWordsToWrite(words: [String]) throws {
    let refusal = try Project().refusal(words, of: both)
    #expect(
      refusal
        == "OneRPC: the generate program does not take \"\(words.joined(separator: " "))\", and wrote nothing; give it no word to write the files, or the one word release, before a build that ships, to write the schema's wire down as released"
    )
  }

  @Test(arguments: [[], ["release"]])
  func aFaultOfTheSecondConfigIsRefusedBeforeAFileOfTheFirstIsWritten(words: [String]) throws {
    let project = try Project(second: "struct E: Error { var code: Float }")
    let refusal = try project.refusal(words, of: both)
    #expect(refusal.hasPrefix("OneRPC: Schema/v2/Ping.swift:1: "))
  }

  @Test(arguments: ofOneFile)
  func twoConfigsThatWriteOneFileOfAKindAreRefusedByItsPath(configs: [Config], path: String) throws
  {
    let refusal = try Project().refusal([], of: configs)
    #expect(
      refusal
        == "OneRPC: two Configs write \(path), and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own"
    )
  }

  /// One version's files may be written for two modules. Its record is of the schema and the version alone, so the two
  /// write one text and nothing is lost.
  @Test func twoConfigsOfOneVersionWriteTheirFilesAndReleaseTheRecordOfOne() throws {
    let two = [config(version: "v1", module: "One"), config(version: "v1", module: "Two")]
    let record = "Schema/v1/API.released.txt"
    let alone = try Project()
    _ = try alone.says([], of: [two[0]])
    _ = try alone.says(["release"], of: [two[0]])
    let project = try Project()
    let said = try project.saysOfFiles([], of: two)
    #expect(said.count == 4)
    let saidOfRelease = try project.saysOfFiles(["release"], of: two)
    #expect(saidOfRelease == ["OneRPC: wrote \(record)"])
    let text = try project.text(of: record)
    let ofOneConfig = try alone.text(of: record)
    #expect(text == ofOneConfig)
  }

  /// The folder's own name is in no Config, so the path that leaves the root and comes back is a spelling of its own.
  @Test func twoConfigsThatWriteOneFileByAPathThatLeavesTheRootAreRefused() throws {
    let project = try Project()
    var two = both
    two[0].typeScript = TypeScript(folder: "web/")
    two[1].typeScript = TypeScript(folder: "../\(project.root.lastPathComponent)/web/")
    let refusal = try project.refusal([], of: two)
    #expect(refusal.hasPrefix("OneRPC: two Configs write "))
  }

  /// What is refused of the Configs is refused before a release is written down too.
  @Test func twoConfigsThatWriteOneFileAreRefusedForTheWordRelease() throws {
    let same = [config(version: "v1", module: "One"), config(version: "v2", module: "One")]
    let refusal = try Project().refusal(["release"], of: same)
    #expect(refusal.hasPrefix("OneRPC: two Configs write "))
  }

  /// Every line of a run, of versions with no record and then with one.
  @Test func aRunSaysWithWhatItBeganWhatEachVersionIsHeldToWhatItWroteAndHowItEnded() throws {
    let project = try Project()
    let held = zip(["v1", "v2"], records).map {
      "OneRPC: \($0) is held to its record \($1), and a change of what that has is refused"
    }
    let free = zip(["v1", "v2"], records).map {
      "OneRPC: \($0) has no record \($1), so nothing of it was released before, and any change of it passes until the word release writes one"
    }
    let ofBoth = "of v1, v2, under the root \(project.root.path)"
    let all = "released now and not before, which cannot be taken back: E: Error, Ping: SignedOut"
    let generated = try project.says([], of: both)
    #expect(
      generated == ["OneRPC: generate begins, \(ofBoth)"] + free
        + paths.map { "OneRPC: wrote \($0)" }
        + ["OneRPC: generate is done in 41 ms: wrote 4, unchanged 0"])
    let released = try project.says(["release"], of: both)
    #expect(
      released == ["OneRPC: release begins, \(ofBoth)"] + free + [
        "OneRPC: wrote \(records[0])", "OneRPC: v1: \(all)",
        "OneRPC: wrote \(records[1])", "OneRPC: v2: \(all)",
        "OneRPC: release is done in 41 ms: wrote 2, unchanged 0",
      ])
    let generatedAgain = try project.says([], of: both)
    #expect(
      generatedAgain == ["OneRPC: generate begins, \(ofBoth)"] + held
        + paths.map { "OneRPC: unchanged \($0)" }
        + ["OneRPC: generate is done in 41 ms: wrote 0, unchanged 4"])
    let releasedAgain = try project.says(["release"], of: both)
    #expect(
      releasedAgain == ["OneRPC: release begins, \(ofBoth)"] + held + [
        "OneRPC: unchanged \(records[0])", "OneRPC: v1: nothing is released that was not before",
        "OneRPC: unchanged \(records[1])", "OneRPC: v2: nothing is released that was not before",
        "OneRPC: release is done in 41 ms: wrote 0, unchanged 2",
      ])
  }

  @Test func theRootIsSaidAsAWholePath() throws {
    let project = try Project()
    let relative = URL(
      filePath: project.root.lastPathComponent,
      relativeTo: project.root.deletingLastPathComponent())
    var said: [String] = []
    try carryOut([], of: both, root: relative, elapsed: { .zero }, say: { said.append($0) })
    #expect(said.first?.hasSuffix(" under the root \(project.root.path)") == true, "\(said)")
  }

  /// A file stands where the folder of the third is to be, which the user root is refused too.
  @Test func aWriteThatFailsIsToldInOneLineWithWhatIsNewAndHowItIsCompleted() throws {
    let project = try Project()
    try project.put("in the way", at: "Sources/Two")
    var said: [String] = []
    let error = #expect(throws: Refusal.self) {
      try carryOut([], of: both, root: project.root, elapsed: { .zero }, say: { said.append($0) })
    }
    #expect(said.suffix(2) == paths.prefix(2).map { "OneRPC: wrote \($0)" })
    let told = try #require(error).description
    #expect(told.hasPrefix("OneRPC: \(paths[2]) cannot be written, "), "\(told)")
    #expect(
      told.hasSuffix(
        "; each file that a line wrote or unchanged names holds what is generated, and this one and those after it are as they were; mend what the error names and run the same command again, which writes the rest"
      ), "\(told)")
    #expect(!told.contains("\n"))
    try FileManager.default.removeItem(at: project.root.appending(path: "Sources/Two"))
    let saidAgain = try project.saysOfFiles([], of: both)
    #expect(
      saidAgain
        == paths.prefix(2).map { "OneRPC: unchanged \($0)" }
        + paths.suffix(2).map { "OneRPC: wrote \($0)" })
  }

  /// A line for each, of every Config, and what to do said once.
  @Test func releaseWritesNoRecordWhileAFileOfAnyConfigIsNotWhatItsSchemaGenerates() throws {
    let project = try Project()
    let isStale = { (paths: [String]) in
      paths.map { "OneRPC: \($0) is not what the schema generates\n" }.joined()
        + "OneRPC: release wrote nothing, as the apps and the server are built of the files as they are, and not of what would be released; run the generate program with no word (swift run generate), commit what it wrote, then run it with the word release again (swift run generate release)"
    }
    let ofAll = try project.refusal(["release"], of: both)
    #expect(ofAll == isStale(paths))
    _ = try project.says([], of: both)
    try project.put(
      schema + "\nenum Pong: SignedOut { struct Input {}; struct Output {} }",
      at: "Schema/v2/Ping.swift")
    let ofTheSecond = try project.refusal(["release"], of: both)
    #expect(ofTheSecond == isStale(Array(paths.suffix(2))))
    _ = try project.says([], of: both)
    try FileManager.default.removeItem(at: project.root.appending(path: paths[0]))
    let ofOne = try project.refusal(["release"], of: both)
    #expect(ofOne == isStale([paths[0]]))
    _ = try project.says([], of: both)
    let ofNone = try project.refusal(["release"], of: both)
    #expect(ofNone.hasPrefix("refused nothing"), "\(ofNone)")
  }

  /// The paths alone differ in the accent, or in capitals, and the two folders are one: on a Mac's usual file system
  /// they are so by their names, and where they are not, the second is a link to the first.
  @Test(arguments: [("caf\u{E9}/", "cafe\u{301}/"), ("web/", "Web/")])
  func twoPathsThatDifferInAnAccentOrCapitalsAloneAreToldSoWhereTheyAreOneFile(
    first: String, second: String
  ) throws {
    let project = try Project()
    try project.put("", at: first + "Kept.ts")
    if !FileManager.default.fileExists(atPath: project.root.appending(path: second).path) {
      try project.link(String(second.dropLast()), to: String(first.dropLast()))
    }
    var two = both
    two[0].typeScript = TypeScript(folder: first)
    two[1].typeScript = TypeScript(folder: second)
    let refusal = try project.refusal([], of: two)
    #expect(
      refusal
        == "OneRPC: two Configs write \(first)API.generated.ts and \(second)API.generated.ts, which differ in capitals or in the spelling of an accent alone, so a Mac holds them as one file, and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own, whose name differs in more"
    )
  }

  /// Whether the files are there already or not: Foundation's resolvingSymlinksInPath follows no link of a path whose
  /// last step is missing.
  @Test(arguments: [true, false])
  func twoConfigsThatWriteOneFileThroughALinkAreRefused(isThere: Bool) throws {
    let project = try Project()
    let first = "web/v1/API.generated.ts"
    try project.put("", at: isThere ? first : "web/v1/Kept.ts")
    try project.link("web/v2", to: "v1")
    var two = both
    two[0].typeScript = TypeScript(folder: "web/v1/")
    two[1].typeScript = TypeScript(folder: "web/v2/")
    let file = try fileWritten(at: first, root: project.root).file.path
    let refusal = try project.refusal([], of: two)
    #expect(
      refusal
        == "OneRPC: two Configs write \(first) and web/v2/API.generated.ts, which are one file, \(file), and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own"
    )
  }

  /// The paths differ in more, and what a link names does not.
  @Test func twoConfigsWhoseLinksLeadToOneFileOnAMacAreRefusedByTheFiles() throws {
    let project = try Project()
    try project.link("web/v2", to: "V1")
    var two = both
    two[0].typeScript = TypeScript(folder: "web/v1/")
    two[1].typeScript = TypeScript(folder: "web/v2/")
    let web = try fileWritten(at: "web", root: project.root).file.path
    let refusal = try project.refusal([], of: two)
    #expect(
      refusal
        == "OneRPC: two Configs write web/v1/API.generated.ts and web/v2/API.generated.ts, whose files, \(web)/v1/API.generated.ts and \(web)/V1/API.generated.ts, differ in capitals or in the spelling of an accent alone, so a Mac holds them as one file, and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own, whose name differs in more"
    )
  }

  @Test func aLinkThatLeadsToALinkIsFollowedToTheFile() throws {
    let project = try Project()
    try project.link("Sources/One", to: "../shared/One")
    try project.link("shared/One", to: "../kept")
    _ = try project.says([], of: [both[0]])
    let file = try project.text(of: "kept/API.generated.swift")
    #expect(file.contains("public enum API"))
    for link in ["Sources/One", "shared/One"] {
      _ = try FileManager.default.destinationOfSymbolicLink(
        atPath: project.root.appending(path: link).path)
    }
  }

  @Test func aFileOfAFolderWhoseLinkNamesNoneYetIsWrittenWhereTheLinkSays() throws {
    let project = try Project()
    try project.link("Sources/One", to: "../shared/One")
    try project.link(
      "Sources/OneServer/API.server.generated.swift", to: "../../shared/Server.swift")
    _ = try project.says([], of: [both[0]])
    let api = try project.text(of: "shared/One/API.generated.swift")
    #expect(api.contains("public enum API"))
    let server = try project.text(of: "shared/Server.swift")
    #expect(server.contains("oneRPCAnswer"))
    for link in ["Sources/One", paths[1]] {
      _ = try FileManager.default.destinationOfSymbolicLink(
        atPath: project.root.appending(path: link).path)
    }
    let stale = try staleFiles(both[0], root: project.root)
    #expect(stale == [])
  }

  /// The file's own link, and one of a folder on the way. Each is of the last file to be written, so one that the write
  /// alone met would come after the others.
  @Test(arguments: [("Sources/TwoServer", "TwoServer"), (paths[3], "API.server.generated.swift")])
  func aLinkThatNamesItselfIsRefusedBeforeAFileIsWritten(link: String, named: String) throws {
    let project = try Project()
    try project.link(link, to: named)
    let place =
      try fileWritten(at: "Sources", root: project.root).file.path
      + link.dropFirst("Sources".count)
    let refusal = try project.refusal([], of: both)
    #expect(
      refusal
        == "OneRPC: \(paths[3]) cannot be followed, as \(place) is a link that leads to itself; take that link away and run the same command again, which makes a generated file and the folders above it itself"
    )
    try FileManager.default.removeItem(atPath: place)
    let said = try project.saysOfFiles([], of: both)
    #expect(said == paths.map { "OneRPC: wrote \($0)" })
  }

  /// The links on the way that lead elsewhere are to stay, one above the root too, as a Mac's /var is.
  @Test(arguments: [true, false])
  func aLinkThatLeadsToItselfByOthersIsTheOneToBeTakenAway(isNamedFromTheTop: Bool) throws {
    let project = try Project()
    let above = project.root.appending(path: "above")
    try project.link("above", to: ".")
    try project.link("Sources", to: "shared/Sources")
    try project.link(
      "shared/Sources/One",
      to: isNamedFromTheTop ? above.appending(path: "Sources/One").path : "../../Sources/One")
    let shared = try fileWritten(at: "shared/Sources", root: project.root).file.path
    let refusal = #expect(throws: Refusal.self) {
      try fileWritten(at: paths[0], root: above)
    }
    #expect(
      refusal?.description.contains(", as \(shared)/One is a link that leads to itself; ") == true,
      "\(String(describing: refusal))")
    // one passed twice leads to itself in neither
    let twice = try fileWritten(at: "above/above/kept", root: above).file.path
    let once = try fileWritten(at: "kept", root: project.root).file.path
    #expect(twice == once)
  }

  /// The program makes no folder of a schema, so the run after the link is gone says the rest.
  @Test func aSchemasFolderThatIsALinkToItselfIsRefusedAndThenTheOneThatIsNotThere() throws {
    let project = try Project()
    let folder = project.root.appending(path: "Schema/v2")
    try FileManager.default.removeItem(at: folder)
    try project.link("Schema/v2", to: "v2")
    let ofTheLink = try project.refusal([], of: both)
    #expect(ofTheLink.contains("/Schema/v2 is a link that leads to itself; "), "\(ofTheLink)")
    try FileManager.default.removeItem(at: folder)
    let ofNone = try project.refusal([], of: both)
    #expect(
      ofNone
        == "OneRPC: version \"v2\": Schema/v2/ is no folder under root \(project.root.path); write the schema there, or the version of a folder under Schema/"
    )
  }

  /// Told as a link to a folder is: to say that no folder is there would hide the link that stands in its place.
  @Test(arguments: ["nowhere", "v1/Ping.swift"])
  func aVersionsFolderThatIsALinkToNoFolderIsRefusedAsALink(named: String) throws {
    let project = try Project()
    try FileManager.default.removeItem(at: project.root.appending(path: "Schema/v2"))
    try project.link("Schema/v2", to: named)
    let refusal = try project.refusal([], of: both)
    #expect(
      refusal
        == "OneRPC: Schema/v2 is a link to \(named), and a version's schema is files of its own, as one is released and changes no more while another does; put a copy of what it names in its place"
    )
  }

  /// To Swift the two names are one String, and on Linux each is a file's own.
  @Test(
    .enabled(
      if: try holdsBothSpellings(), "this file system, as a Mac's, holds the two names as one file")
  )
  func aLinkToTheOtherSpellingOfItsNameIsFollowed() throws {
    let project = try Project()
    try project.link("cafe\u{301}", to: "caf\u{E9}")
    try project.link("caf\u{E9}", to: "kept")
    let file = try fileWritten(at: "cafe\u{301}/a", root: project.root).file.path
    let kept = try fileWritten(at: "kept/a", root: project.root).file.path
    #expect(file == kept)
  }

  /// None of these links names another, so what mends the path is the folder itself in the place of some.
  @Test func linksOfMoreThanFortyStepsAreRefusedAndFollowedWithFoldersInThePlaceOfSome() throws {
    let project = try Project()
    for number in 1...45 {
      try project.link("steps/\(number)/next", to: "../\(number + 1)")
    }
    let path = "steps/1" + String(repeating: "/next", count: 45) + "/a"
    let refusal = #expect(throws: Refusal.self) { try fileWritten(at: path, root: project.root) }
    let told = try #require(refusal).description
    #expect(told.contains("/next is a link after 40 others, "), "\(told)")
    #expect(told.hasSuffix(wordsOfTooManyLinks(under: project.root)), "\(told)")
    for number in [1, 3, 5, 7, 9, 11] {
      try FileManager.default.removeItem(
        at: project.root.appending(path: "steps/\(number)/next"))
      try project.link("steps/\(number)/next/next", to: "../../\(number + 2)")
    }
    let mended = try fileWritten(at: path, root: project.root).file.path
    let last = try fileWritten(at: "steps/46/a", root: project.root).file.path
    #expect(mended == last)
  }

  /// A Mac's folder of temporary files is itself behind a link, and each of the root's counts too.
  @Test func aLinkIsFollowedAfterThirtyOthersAndRefusedAfterForty() throws {
    let project = try Project()
    for number in 1...50 {
      try project.link("links/\(number)", to: number == 1 ? "../kept" : "\(number - 1)")
    }
    let file = try fileWritten(at: "links/30/a", root: project.root).file.path
    let kept = try fileWritten(at: "kept/a", root: project.root).file.path
    #expect(file == kept)
    let refusal = #expect(throws: Refusal.self) {
      try fileWritten(at: "links/50/a", root: project.root)
    }
    let told = try #require(refusal).description
    #expect(told.contains(" is a link after 40 others, "), "\(told)")
    #expect(told.hasSuffix(wordsOfTooManyLinks(under: project.root)), "\(told)")
    try FileManager.default.removeItem(at: project.root.appending(path: "links/50"))
    try project.link("links/50", to: "../kept")
    let mended = try fileWritten(at: "links/50/a", root: project.root).file.path
    #expect(mended == kept)
  }

  /// A step that is not a link, or not there, is told from one that cannot be looked at: here as its name is longer than a
  /// file system takes, whatever user asks.
  @Test func aStepThatCannotBeLookedAtIsRefusedBeforeAFileIsWritten() throws {
    let project = try Project()
    let step = String(repeating: "a", count: 300)
    // below a folder that is not there yet nothing is, whatever its name
    try project.put("", at: "web/Kept.ts")
    var two = both
    two[1].typeScript = TypeScript(folder: "web/\(step)/")
    let web = try fileWritten(at: "web", root: project.root).file.path
    let refusal = try project.refusal([], of: two)
    #expect(
      refusal.hasPrefix(
        "OneRPC: web/\(step)/API.generated.ts cannot be followed, as \(web)/\(step) cannot be looked at, "
      ), "\(refusal)")
    #expect(
      refusal.hasSuffix(
        "; mend what the error names, as with chmod u+x \(web) where this user may not enter that folder, and run the same command again"
      ), "\(refusal)")
  }

  /// The step is found to be none before the first write, as the folder above it is not there yet, and that write makes
  /// the folder.
  @Test func aStepThatOnlyAnEarlierWriteBringsToLightIsRefusedWithWhatWasWritten() throws {
    let project = try Project()
    let step = String(repeating: "a", count: 300)
    var two = both
    two[0].typeScript = TypeScript(folder: "web/v1/")
    two[1].typeScript = TypeScript(folder: "web/\(step)/")
    var said: [String] = []
    let error = #expect(throws: Refusal.self) {
      try carryOut([], of: two, root: project.root, elapsed: { .zero }, say: { said.append($0) })
    }
    #expect(
      said.suffix(5)
        == (paths.prefix(2) + ["web/v1/API.generated.ts"] + paths.suffix(2))
        .map { "OneRPC: wrote \($0)" })
    let told = try #require(error).description
    #expect(told.hasPrefix("OneRPC: web/\(step)/API.generated.ts cannot be written, "), "\(told)")
    #expect(
      told.contains("; each file that a line wrote or unchanged names holds what is generated, "))
  }

  /// What the folder holds may be a link to the other Config's file.
  @Test(.enabled(if: geteuid() != 0, "the user root looks into a folder of any mode"))
  func aFileInAFolderThatCannotBeLookedIntoIsRefusedBeforeAFileIsWritten() throws {
    let project = try Project()
    try project.link("web/shut/in", to: "../../Sources/One")
    try project.setMode(0, of: "web/shut")
    defer { try? project.setMode(0o755, of: "web/shut") }
    var two = both
    two[1].typeScript = TypeScript(folder: "web/shut/in/")
    let refusal = project.refusalAlone(of: two)
    let web = try fileWritten(at: "web", root: project.root).file.path
    #expect(
      refusal.hasPrefix(
        "OneRPC: web/shut/in/API.generated.ts cannot be followed, as \(web)/shut/in cannot be looked at, "
      ), "\(refusal)")
    #expect(refusal.contains("; mend what the error names, as with chmod u+x \(web)/shut where "))
    let isWritten = FileManager.default.fileExists(
      atPath: project.root.appending(path: "Sources").path)
    #expect(!isWritten)
  }

  /// A Mac's usual file system holds the two as one, and a project is generated on Linux too.
  @Test(arguments: ofOneFileOnAMac)
  func twoConfigsThatWriteOneFileOnAMacAreRefusedOnEverySystem(
    configs: [Config], first: String, second: String
  ) throws {
    let refusal = try Project().refusal([], of: configs)
    #expect(
      refusal
        == "OneRPC: two Configs write \(first) and \(second), which differ in capitals or in the spelling of an accent alone, so a Mac holds them as one file, and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own, whose name differs in more"
    )
  }

  @Test(arguments: [[], ["release"]])
  func twoVersionsWhoseFoldersAreOneOnAMacAreRefused(words: [String]) throws {
    let project = try Project()
    try project.put(schema, at: "Schema/V1/Ping.swift")
    let two = [config(version: "v1", module: "One"), config(version: "V1", module: "Two")]
    let refusal = try project.refusal(words, of: two)
    #expect(
      refusal
        == "OneRPC: two Configs have the versions v1 and V1, which differ in capitals alone, so a Mac holds Schema/v1/ and Schema/V1/ as one folder; give one another version"
    )
  }

  /// Foundation's walk of a folder may pass over one below it that it cannot read.
  @Test(.enabled(if: geteuid() != 0, "the user root reads a folder of any mode"))
  func aFolderOfTheSchemaThatCannotBeReadIsRefusedByItsPath() throws {
    let project = try Project()
    try project.put("struct Held {}", at: "Schema/v1/Closed/Held.swift")
    try project.setMode(0, of: "Schema/v1/Closed")
    defer { try? project.setMode(0o755, of: "Schema/v1/Closed") }
    let refusal = project.refusalAlone(of: both)
    #expect(refusal.hasPrefix("OneRPC: Schema/v1/Closed cannot be read, "), "\(refusal)")
    #expect(
      refusal.hasSuffix(
        "; what stands in it may be of the schema, so let this user read it, chmod u+rx Schema/v1/Closed, or take it out"
      ), "\(refusal)")
  }

  /// The names in a folder of the mode 444 are read, and not what any of them is: a link there would be taken for none,
  /// and what it names left out.
  @Test(.enabled(if: geteuid() != 0, "the user root reads a folder of any mode"))
  func aLinkOfTheSchemaThatCannotBeToldForOneIsNotLeftOutWithNoWord() throws {
    let project = try Project()
    try project.put("struct Held {}", at: "elsewhere/Held.swift")
    try project.link("Schema/v1/Listed/Linked", to: "../../../elsewhere")
    try project.setMode(0o444, of: "Schema/v1/Listed")
    defer { try? project.setMode(0o755, of: "Schema/v1/Listed") }
    let refusal = project.refusalAlone(of: both)
    #expect(refusal.hasPrefix("OneRPC: Schema/v1/Listed cannot be read, "), "\(refusal)")
  }

  @Test func noConfigIsRefused() throws {
    let refusal = try Project().refusal([], of: [])
    #expect(refusal.contains("is given no Config"))
  }
}
