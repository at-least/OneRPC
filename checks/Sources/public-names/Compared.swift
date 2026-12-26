import Foundation
import ProcessRunner

/// The refusals of the files that both folders hold at the same paths, those of each API together: each public name that
/// last's file has and now's neither has nor tells of. The three languages are read at once.
func refusals(of modules: [[String]], last: String, now: String, version: String, root: String)
  async throws -> [String]
{
  let swift = modules.map { $0.filter { $0.hasSuffix(".swift") } }
  let kotlin = modules.joined().filter { $0.hasSuffix(".kt") }
  let typeScript = modules.joined().filter { $0.hasSuffix(".ts") }
  // each waits for programs, which a thread of its own is for
  async let ofSwift = onAThread {
    (
      last: try swiftDeclarations(of: swift, in: last, isLast: true),
      now: try swiftDeclarations(of: swift, in: now, isLast: false)
    )
  }
  async let ofKotlin = onAThread {
    try kotlinDeclarations(of: kotlin, in: [last, now], root: root)
  }
  async let ofTypeScript = onAThread {
    try typeScriptDeclarations(of: typeScript, in: [last, now], root: root)
  }
  let read = try await [
    (ofSwift.last, ofSwift.now), (ofKotlin[0], ofKotlin[1]), (ofTypeScript[0], ofTypeScript[1]),
  ]
  var refused: [(language: Language, gone: Gone, scope: Declaration?, files: [String])] = []
  for (had, has) in read {
    for (file, declarations) in had.sorted(by: { $0.key < $1.key }) {
      guard let language = Language(ofFile: file) else { continue }
      let gone = gone(from: declarations, to: has[file] ?? [], in: language)
      print(
        "public-names: \(file): \(declarations.count { !$0.isTold }) public declarations of \(version), \(gone.count) of them gone with no word"
      )
      for one in gone {
        // what every file holds is one declaration to write, however many files lost it
        if let same = refused.firstIndex(where: { $0.language == language && $0.gone == one }) {
          refused[same].files.append(file)
        } else {
          let scope = declarations.first { $0.path == one.old.path.dropLast() }
          refused.append((language, one, scope, [file]))
        }
      }
    }
  }
  return refused.map { language, gone, scope, files in
    language.refusal(
      of: gone, in: files.joined(separator: ", "), scope: scope, since: version)
  }
}

private func onAThread<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value)
  async throws -> Value
{
  try await withCheckedThrowingContinuation { waiting in
    Thread { waiting.resume(with: Result(catching: work)) }.start()
  }
}

/// Runs a compiler, and gives what it says where it refuses.
private func compile(_ words: [String], in folder: String) throws {
  let (end, log) = try attemptInOneLog(words, in: folder, stoppingAfter: .seconds(30 * 60))
  guard end == .exited(0) else {
    throw Refused("\(words.joined(separator: " ")) in \(folder) ended with \(end):\n\(log)")
  }
}

private func text(_ path: String) throws -> String {
  try String(contentsOfFile: path, encoding: .utf8)
}

/// Each API's module is compiled before its server's, which imports it.
func swiftDeclarations(of apis: [[String]], in folder: String, isLast: Bool) throws
  -> [String: [Declaration]]
{
  let made = "\(folder)/swift-modules"
  try FileManager.default.createDirectory(atPath: made, withIntermediateDirectories: true)
  var found: [String: [Declaration]] = [:]
  for file in apis.flatMap({
    $0.sorted {
      !$0.hasSuffix(".server.generated.swift") && $1.hasSuffix(".server.generated.swift")
    }
  }) {
    let module =
      (file as NSString).deletingLastPathComponent.split(separator: "/").last.map(String.init) ?? ""
    let source = "\(made)/\(module).swift"
    let written = try text("\(folder)/\(file)")
    try (isLast ? written : swiftWithTheUnavailableTold(written))
      .write(toFile: source, atomically: true, encoding: .utf8)
    let graphs = "\(made)/\(module)"
    try compile(
      [
        "swiftc", "-swift-version", "6", "-parse-as-library", "-module-name", module, "-I", ".",
        "-emit-module", "-emit-module-path", "\(module).swiftmodule", "-emit-symbol-graph",
        "-emit-symbol-graph-dir", graphs, source,
      ], in: made)
    found[file] = try swiftDeclarations(
      graphs: try FileManager.default.contentsOfDirectory(atPath: graphs)
        .filter { $0.hasSuffix(".symbols.json") }
        .map { try Data(contentsOf: URL(fileURLWithPath: "\(graphs)/\($0)")) })
  }
  return found
}

/// By folder, as Gradle takes a time of its own to start.
func kotlinDeclarations(of files: [String], in folders: [String], root: String) throws
  -> [[String: [Declaration]]]
{
  if files.isEmpty { return folders.map { _ in [:] } }
  let asked = folders.flatMap { folder in
    files.flatMap { ["\(folder)/\($0)", "\(folder)/\($0).names"] }
  }
  try compile(
    [
      "one-gate", "gradle", "integration/kotlin", "listPublicNames",
      "-PpublicNames=\(asked.joined(separator: ","))",
    ], in: root)
  return try folders.map { folder in
    Dictionary(
      uniqueKeysWithValues: try files.map {
        ($0, kotlinDeclarations(list: try text("\(folder)/\($0).names")))
      })
  }
}

func typeScriptDeclarations(of files: [String], in folders: [String], root: String) throws
  -> [[String: [Declaration]]]
{
  if files.isEmpty { return folders.map { _ in [:] } }
  let compiler = "\(root)/integration/typescript/node_modules/.bin/tsc"
  guard FileManager.default.fileExists(atPath: compiler) else {
    throw Refused(
      "\(compiler) is not there, which reads the TypeScript files: npm's packages are not installed in this clone. Run npm ci --ignore-scripts in integration/typescript"
    )
  }
  return try folders.map { folder in
    let made = "\(folder)/typescript-declarations"
    try compile(
      [
        compiler, "--ignoreConfig", "--declaration",
        "--emitDeclarationOnly", "--removeComments", "--outDir", made, "--rootDir", folder,
        "--target",
        "es2022", "--lib", "es2022,dom", "--module", "preserve", "--types", "", "--strict",
        "--exactOptionalPropertyTypes",
      ] + files, in: folder)
    return Dictionary(
      uniqueKeysWithValues: try files.map {
        ($0, typeScriptDeclarations(try text("\(made)/\($0.dropLast(3)).d.ts")))
      })
  }
}
