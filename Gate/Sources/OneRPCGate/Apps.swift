import Foundation
public import OneGate

/// The steps of the part `apps`, in their order, by the name each prints (one word, as OneGate's record lists them).
/// What each checks is said at the function `appsPart` calls for it, and for `generated` in `appsPart` itself.
private enum AppStep: String {
  case generated
  case swift
  case misusedTransports = "misused-transports"
  case missingConformances = "missing-conformances"
  case reduced
  case readme
  case kotlin
  case typescript
}

/// The steps whose Foundation is the system's run on each; the others' programs answer the same on both.
private func system(_ step: AppStep) -> GateSystem? {
  switch step {
  case .swift, .reduced: nil
  case .generated, .misusedTransports, .missingConformances, .readme, .kotlin, .typescript: .linux
  }
}

/// The files under integration/ each app step reads, beside the wire's samples; a step that reads the module's
/// sources (generated, readme) names no paths, so a changed run always runs it.
private func reads(_ step: AppStep) -> [String]? {
  switch step {
  case .generated, .readme: nil
  case .swift, .misusedTransports, .missingConformances:
    ["integration/swift", "integration/wire.json"]
  case .reduced: ["integration/reduced", "integration/wire.json"]
  case .kotlin: ["integration/kotlin", "integration/wire.json"]
  case .typescript: ["integration/typescript"]
  }
}

/// A step of `apps` with the system that runs it and the paths it reads; what held is said before its line.
private func step(_ steps: Steps, _ step: AppStep, _ work: () throws -> String)
  throws(PartStopped)
{
  try steps.step(step.rawValue, on: system(step), reads: reads(step)) {
    steps.say("\(step.rawValue): \(try work())")
  }
}

extension Repository {
  /// A copy of what is named under integration/, with the wire's samples, in `folder`: tests that rewrite or plant
  /// files touch no checked-in one.
  func copy(_ paths: [String], to folder: String) throws {
    let archive = "\(folder).tar"
    try run(
      ["tar", "-C", root]
        + [".build", ".gradle", ".kotlin", "build"].flatMap { ["--exclude", $0] }
        + ["-cf", archive, "integration/wire.json"] + paths)
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try run(["tar", "-C", folder, "-xf", archive])
  }

  /// Every app's tests: the Swift apps' on each system, as their Foundation is its own, the rest on Linux.
  public func appsPart() -> Part {
    Part("apps") { (steps) throws(PartStopped) in
      let copies = "\(try steps.folder)/copies"
      let app = "\(copies)/integration/swift"
      try steps.check("copies") {
        try copy(["integration/swift", "integration/reduced"], to: copies)
      }

      try step(steps, .generated) {
        try passing(
          swiftTest(["--filter", "theIntegrationProjectsHoldWhatTheModuleWritesNow"]),
          fix:
            "integration/ is stale: the module's tests run with ONERPC_UPDATE=1 rewrite it; or mend the module's test above",
          passed: { swiftTestsPassed($0, counts: [1]) })
        return "integration/ holds what the module writes now"
      }
      try step(steps, .swift) { try swiftAppsPassed(in: copies) }
      try step(steps, .misusedTransports) { try misusedTransportsRefused(app: app) }
      try step(steps, .missingConformances) { try missingConformancesRefused(app: app) }
      try step(steps, .reduced) { try reducedPassed(in: copies) }
      try step(steps, .readme) { try readmePackagePasses() }
      try step(steps, .kotlin) { try kotlinPassed(folder: "\(copies)-kotlin") }
      try step(steps, .typescript) { try typeScriptPassed() }
    }
  }

  /// `swift test` in the copy, in `copies`, of the package `source` under integration/: every test its files declare
  /// ran, and none failed. `fix` is what to do when the package does not build.
  func ranSwiftTests(of source: String, in copies: String, fix: String) throws -> String {
    let package = "\(copies)/\(source)"
    try passing(["swift", "build", "--build-tests", "--package-path", package], fix: fix)
    let built = try swiftTests(package: package)
    for (target, tests) in built.sorted(by: { $0.key < $1.key }) {
      let folder = "\(source)/Tests/\(target)"
      let declared = try files(under: [folder], endingIn: ".swift", repository: root)
        .reduce(0) { $0 + swiftTestsDeclared(in: try text($1)) }
      try refuseTestsBuiltOtherThanDeclared(tests, declared: declared, in: folder)
    }
    let (end, output) = try attempt(swiftTest(["--package-path", package, "--skip-build"]))
    try refuseSwiftTestsOtherThan(built, end: end, output: output)
    return output
  }

  /// The wire, client and server tests of the files the module writes from integration/swift/Schema.
  func swiftAppsPassed(in copies: String) throws -> String {
    try ranSwiftTests(
      of: "integration/swift", in: copies, fix: "mend integration/swift's errors above"
    ).split(separator: "\n").filter { $0.contains("Test run with") }
      .map { String($0.drop { $0 != "T" }) }.joined(separator: "; ")
  }

  /// The files of two APIs, each with no method of one kind, and a server that answers both as two versions.
  func reducedPassed(in copies: String) throws -> String {
    _ = try ranSwiftTests(
      of: "integration/reduced", in: copies,
      fix:
        "mend integration/reduced's errors above: an API that lacks a kind of method has a file its empty handler, its "
        + "call of oneRPCAnswer or its transport does not fit")
    return
      "each API that lacks a kind of method builds with an empty handler and transport of it, and one module "
      + "answers two versions"
  }

  /// A signed-in method called on a signed-out transport, and a signed-out one on a signed-in transport, compile
  /// to no call.
  func misusedTransportsRefused(app: String) throws -> String {
    let misused = "\(app)/Tests/AppTests/Misused.swift"
    try """
    import App
    import Foundation

    private struct Guest: OneRPCSignedOutTransport {
      func send(_ request: OneRPCRequest) async -> OneRPCResponse { OneRPCResponse(status: 200, body: Data()) }
    }

    private struct Session: OneRPCSignedInTransport {
      func send(_ request: OneRPCRequest) async -> OneRPCResponse { OneRPCResponse(status: 200, body: Data()) }
    }

    func misused() async throws {
      _ = try await Guest().whoAmI()
      _ = try await Session().listShelves()
    }

    """.write(toFile: misused, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: misused) }
    try refusedBuild(
      app,
      saying: [
        "value of type 'Guest' has no member 'whoAmI'",
        "value of type 'Session' has no member 'listShelves'",
      ],
      compiled:
        "a signed-in method called on a signed-out transport, and a signed-out one on a signed-in transport, "
        + "compiled")
    return
      "a signed-out transport has no signed-in method's function, and a signed-in transport no signed-out one's"
  }

  /// The tests' handlers without one method's function, and their failure without its body of an unanswered
  /// request, do not compile.
  func missingConformancesRefused(app: String) throws -> String {
    let file = "\(app)/Tests/ServerTests/APIServerTests.swift"
    var text = try String(contentsOfFile: file, encoding: .utf8)
    for (from, to) in [
      ("\n  func putDraft(", "\n  func putDraftOfAnotherName("),
      ("\n  func putNote(", "\n  func putNoteOfAnotherName("),
      ("\n  static func body(of unanswered", "\n  static func bodyOfAnotherName(of unanswered"),
    ] {
      guard text.contains(from) else {
        throw Refused(
          "\(file) has no line that starts \"\(from.dropFirst())\": rename another function")
      }
      text = text.replacingOccurrences(of: from, with: to)
    }
    try text.write(toFile: file, atomically: true, encoding: .utf8)
    try refusedBuild(
      app,
      saying: [
        "does not conform to protocol 'OneRPCSignedOutHandler'",
        "does not conform to protocol 'OneRPCSignedInHandler'",
        "does not conform to protocol 'OneRPCFailure'",
      ],
      compiled: "handlers with no function for a method, and a failure with no body(of:), compiled")
    return
      "a handler with no function for a method, or a failure with no body for an unanswered request, does not "
      + "compile"
  }

  private func refusedBuild(_ package: String, saying messages: [String], compiled: String) throws {
    let (end, output) = try attempt(["swift", "build", "--package-path", package, "--build-tests"])
    guard end != .exited(0) else { throw Refused(compiled) }
    guard messages.allSatisfy(output.contains) else {
      throw Refused(
        "\(why(output))\nthe build failed, and not with each of: \(messages.joined(separator: "; "))"
      )
    }
  }

  /// The package README.md tells a consumer to write, made of its own code blocks with its dependency pointed at
  /// this checkout, and its commands run as they are written; then its program is given
  /// a misspelt release, to be refused, and release. It stays in .build/readme/ with its build products.
  func readmePackagePasses() throws -> String {
    let files = FileManager.default
    let consumer = path(".build/readme/server")
    try files.createDirectory(atPath: consumer, withIntermediateDirectories: true)
    for name in try files.contentsOfDirectory(atPath: consumer) where name != ".build" {
      try files.removeItem(atPath: "\(consumer)/\(name)")
    }
    // a package is known by its folder's name
    let link = path(".build/readme/OneRPC")
    try? files.removeItem(atPath: link)
    try files.createSymbolicLink(atPath: link, withDestinationPath: root)
    var blocks = consumerFiles(readme: try text("README.md"))
    let missing = [
      "Schema/v1/Notes.swift", "Package.swift", "Sources/generate/main.swift",
      "Tests/GenerateTests/GenerateTests.swift", "commands.sh",
    ].filter { blocks[$0] == nil }
    guard missing.isEmpty else {
      throw Refused("README.md has no code block of: \(missing.joined(separator: ", "))")
    }
    let dependency =
      #/\.package\(url: "https://github\.com/at-least/OneRPC\.git", \.upToNextMinor\(from: "[0-9.]*"\)\)/#
    guard let manifest = blocks["Package.swift"], manifest.contains(dependency) else {
      throw Refused(
        "README.md's Package.swift has no line .package(url: \"https://github.com/at-least/OneRPC.git\", "
          + ".upToNextMinor(from: \"<version>\")) to point at this checkout")
    }
    blocks["Package.swift"] = manifest.replacing(dependency, with: #".package(path: "../OneRPC")"#)
    for (name, text) in blocks {
      let file = "\(consumer)/\(name)"
      try files.createDirectory(
        atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
      try text.write(toFile: file, atomically: true, encoding: .utf8)
    }
    try passing(
      ["env", "-u", "ONERPC_UPDATE", "sh", "-e", "commands.sh"], in: consumer,
      fix:
        "mend README.md's code blocks, whose package (in .build/readme/server) is to build, generate and pass its "
        + "one test",
      passed: { swiftTestsPassed($0, counts: [1]) })
    let record = "\(consumer)/Schema/v1/API.released.txt"
    let (misspelt, said) = try attempt(["swift", "run", "generate", "relase"], in: consumer)
    guard misspelt == .exited(1), said.contains("does not take \"relase\"") else {
      throw Refused(
        "swift run generate relase in .build/readme/server is to be refused, and ended \(misspelt); it said:\n\(said)"
      )
    }
    try passing(
      ["swift", "run", "generate", "release"], in: consumer,
      fix: "mend generateMain, whose word release is to write Schema/v1/API.released.txt")
    guard files.fileExists(atPath: record) else {
      throw Refused(
        "swift run generate release in .build/readme/server passed and wrote no \(record)")
    }
    return
      "the package of README.md's code blocks generates, its test of the generated files passes, and its program "
      + "refuses a misspelt release and writes the record for release"
  }

  /// `./gradlew test` in a copy of integration/kotlin: every test its files declare ran, and none failed.
  func kotlinPassed(folder: String) throws -> String {
    try copy(["integration/kotlin"], to: folder)
    let project = "\(folder)/integration/kotlin"
    let tests = try files(under: ["integration/kotlin/src/test"], endingIn: ".kt", repository: root)
      .reduce(0) {
        $0 + kotlinTestsDeclared(in: try text($1))
      }
    let (end, output) = try attempt(gradle(["test", "--console=plain"]), in: project)
    let reportsFolder = "\(project)/build/test-results/test"
    let reports = ((try? FileManager.default.contentsOfDirectory(atPath: reportsFolder)) ?? [])
      .filter { $0.hasSuffix(".xml") }.sorted()
      .compactMap { try? String(contentsOfFile: "\(reportsFolder)/\($0)", encoding: .utf8) }
    try refuseKotlinTestsOtherThan(tests, end: end, output: output, reports: reports)
    return "\(tests) tests ran, 0 failed"
  }

  /// The tests in integration/typescript, which node runs with the types stripped and no package: every one its files
  /// declare ran, and none failed.
  func typeScriptPassed() throws -> String {
    let folder = "integration/typescript"
    let tests = try files(under: ["\(folder)/test"], endingIn: ".test.ts", repository: root)
      .reduce(0) { $0 + typeScriptTestsDeclared(in: try text($1)) }
    let (end, output) = try attempt(
      ["node", "--test", "--test-reporter=tap", "test/*.test.ts"], in: "\(root)/\(folder)")
    guard end == .exited(0), tests > 0, output.contains("\n# pass \(tests)\n"),
      output.contains("\n# tests \(tests)\n")
    else {
      throw Refused("\(why(output))\nnode --test ended with \(end), and \(tests) tests are to pass")
    }
    return "\(tests) tests ran, 0 failed"
  }
}
