import Foundation
public import OneGate

/// The steps of the part `apps`, in their order, by the name each prints (one word, as OneGate's record lists them):
/// README.md's Tests section names each.
public enum AppStep: String, CaseIterable, Sendable {
  case generated
  case swiftLinux = "swift-linux"
  case misusedTransports = "misused-transports"
  case missingConformances = "missing-conformances"
  case reducedLinux = "reduced-linux"
  case readme
  case kotlin
  case typescript
  case swiftDarwin = "swift-darwin"
  case reducedDarwin = "reduced-darwin"
}

let sshOptions = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5"]

/// Refused unless the Mac answers ssh: the gate checks it before any step, so a Mac that is off fails it in seconds.
public func refuseAMacNotReached(_ mac: String) throws {
  guard try attempt(["ssh"] + sshOptions + [mac, "true"]).end == .exited(0) else {
    throw Refused(
      "the Mac \"\(mac)\" is not reached by ssh: check that it is on, that \"\(mac)\" is its ssh host name, and "
        + "that its key needs no passphrase typed (ssh -o BatchMode=yes \(mac) true)")
  }
}

/// The files under integration/ each app step reads, beside the wire's samples; a step that reads the module's
/// sources (generated, readme) names no paths, so a changed run always runs it.
private func reads(_ step: AppStep) -> [String]? {
  switch step {
  case .generated, .readme: nil
  case .swiftLinux, .swiftDarwin, .misusedTransports, .missingConformances:
    ["integration/swift", "integration/wire.json"]
  case .reducedLinux, .reducedDarwin: ["integration/reduced", "integration/wire.json"]
  case .kotlin: ["integration/kotlin", "integration/wire.json"]
  case .typescript: ["integration/typescript"]
  }
}

/// A step of `apps` with the paths it reads; what held, and the seconds the Mac measured, is said before its line.
private func step(_ steps: Steps, _ step: AppStep, _ work: () throws -> String)
  throws(PartStopped)
{
  try steps.step(step.rawValue, reads: reads(step)) { steps.say("\(step.rawValue): \(try work())") }
}

extension Repository {
  /// A copy of what is named under integration/, with the wire's samples, in `folder`: tests that rewrite or plant
  /// files touch no checked-in one.
  func copy(_ paths: [String], to folder: String) throws {
    let archive = try archived(paths, as: "\(folder).tar")
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try run(["tar", "-C", folder, "-xf", archive])
  }

  /// What is named under integration/, with the wire's samples, as the tar file `archive`, and what `more` adds.
  func archived(_ paths: [String], as archive: String, adding more: [String] = []) throws -> String
  {
    try run(
      ["tar", "-C", root]
        + [".build", ".gradle", ".kotlin", "build"].flatMap { ["--exclude", $0] }
        + ["-cf", archive, "integration/wire.json"] + paths + more)
    return archive
  }

  /// Every app's tests, on Linux here and on the Mac given, which runs beside the steps here and is collected last.
  /// The Mac's counts are held to those `swift test list` gives on Linux: what the step on Linux counted, or, when that
  /// step did not run because it had passed for these files, what the Mac's step builds and counts itself.
  public func appsPart(mac: String) -> Part {
    Part("apps") { (steps) throws(PartStopped) in
      let folder = try steps.folder
      var darwin: DarwinLeg?
      // before OneGate removes the folder, which the Mac's leg writes in
      defer { darwin?.stop() }
      let linux = "\(folder)/linux"
      let app = "\(linux)/integration/swift"
      let reducedApp = "\(linux)/integration/reduced"
      try steps.check("copies") {
        darwin = try DarwinLeg(self, mac: mac, folder: folder)
        try copy(["integration/swift", "integration/reduced"], to: linux)
      }
      var swift: [String: Int]?
      var reduced: [String: Int]?

      try step(steps, .generated) {
        try passing(
          swiftTest(["--filter", "theIntegrationProjectsHoldWhatTheModuleWritesNow"]),
          fix:
            "integration/ is stale: the module's tests run with ONERPC_UPDATE=1 rewrite it; or mend the module's test above",
          passed: { swiftTestsPassed($0, counts: [1]) })
        return "integration/ holds what the module writes now"
      }
      try step(steps, .swiftLinux) {
        let counts = try builtTests(app)
        swift = counts
        let (end, output) = try attempt(swiftTest(["--package-path", app, "--skip-build"]))
        return try swiftAppsPassed(end: end, output: output, counts: counts)
      }
      try step(steps, .misusedTransports) { try misusedTransportsRefused(app: app) }
      try step(steps, .missingConformances) { try missingConformancesRefused(app: app) }
      try step(steps, .reducedLinux) {
        let counts = try builtTests(reducedApp)
        reduced = counts
        let (end, output) = try attempt(swiftTest(["--package-path", reducedApp, "--skip-build"]))
        return try reducedPassed(end: end, output: output, counts: counts)
      }
      try step(steps, .readme) { try readmePackagePasses() }
      try step(steps, .kotlin) { try kotlinPassed(folder: "\(folder)/kotlin") }
      try step(steps, .typescript) { try typeScriptPassed() }
      var results: Result<DarwinLeg.Results, Refused> = .failure(
        Refused("the Mac's leg did not start"))
      try steps.check("mac-results") {
        if let darwin { results = try darwin.collect() }
      }
      try step(steps, .swiftDarwin) {
        let run = try results.get().swift
        let counts = try swift ?? builtTests(app)
        return try onTheMac {
          try swiftAppsPassed(end: run.end, output: run.output, counts: counts)
        } + run.measured
      }
      try step(steps, .reducedDarwin) {
        let run = try results.get().reduced
        let counts = try reduced ?? builtTests(reducedApp)
        return try onTheMac { try reducedPassed(end: run.end, output: run.output, counts: counts) }
          + run.measured
      }
    }
  }

  /// A run on the Mac, held to the counts Linux built: a count that differs is a test the Mac ran or did not that
  /// Linux did, not a stale build.
  private func onTheMac(_ passed: () throws -> String) throws -> String {
    do {
      return try passed()
    } catch {
      throw Refused(
        "\(error)\non the Mac: where the counts differ from Linux's, a test is under an #if os or reads the Mac's "
          + "Foundation; make both systems run it")
    }
  }

  /// The tests each target of the package in `package` holds, as the compiler built them.
  func builtTests(_ package: String) throws -> [String: Int] {
    try passing(
      ["swift", "build", "--build-tests", "--package-path", package],
      fix: "mend the build's errors above in \(package)")
    return try swiftTests(package: package)
  }

  func swiftAppsPassed(end: End, output: String, counts: [String: Int]) throws -> String {
    try refuseSwiftTestsOtherThan(counts, end: end, output: output)
    return output.split(separator: "\n").filter { $0.contains("Test run with") }
      .map { String($0.drop { $0 != "T" }) }.joined(separator: "; ")
  }

  func reducedPassed(end: End, output: String, counts: [String: Int]) throws -> String {
    do {
      try refuseSwiftTestsOtherThan(counts, end: end, output: output)
    } catch {
      throw Refused(
        "\(error)\nintegration/reduced: an API that lacks a kind of method has a file its empty "
          + "handler, its call of oneRPCAnswer or its transport does not fit, or one module does not answer two versions"
      )
    }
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
    let written = try String(contentsOfFile: file, encoding: .utf8)
    // swift-darwin may build this copy after
    defer { try? written.write(toFile: file, atomically: true, encoding: .utf8) }
    var text = written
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
  /// this checkout, and its commands run as they are written. It stays in .build/readme/ with its build products.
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
      #/\.package\(url: "https://github\.com/newlix/OneRPC\.git", \.upToNextMinor\(from: "[0-9.]*"\)\)/#
    guard let manifest = blocks["Package.swift"], manifest.contains(dependency) else {
      throw Refused(
        "README.md's Package.swift has no line .package(url: \"https://github.com/newlix/OneRPC.git\", "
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
    return
      "the package of README.md's code blocks generates, and its test of the generated files passes"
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

/// `swift test` in integration/swift and integration/reduced on the Mac, which runs beside the steps on Linux: a
/// copy of what is checked in, in a folder of its own there, removed once collected or when the gate ends.
final class DarwinLeg {
  private let mac: String
  private let folder: String
  private let remote: String?
  private let reason: String?
  private var running: Running?
  /// Whether the Mac's runs ended and were waited for: until then the gate's way out ends them.
  private var ended = false

  /// A run on the Mac: how it ended, what it printed and the seconds the Mac measured.
  struct Run {
    let end: End
    let output: String
    let seconds: Int?

    var measured: String { seconds.map { " (\($0)s on the Mac)" } ?? "" }
  }

  struct Results {
    let swift: Run
    let reduced: Run
  }

  init(_ repository: Repository, mac: String, folder: String) throws {
    self.mac = mac
    self.folder = folder
    // what ssh prints alone, its errors the gate's own
    let printed = "\(folder)/mktemp"
    let end = try Running(
      ["ssh"] + sshOptions + [mac, "command -v swift >/dev/null || exit 3; mktemp -d"],
      output: printed
    ).wait()
    let path = (try? String(contentsOfFile: printed, encoding: .utf8))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    switch end {
    case .exited(0) where path?.hasPrefix("/") == true:
      (remote, reason) = (path, nil)
    case .exited(255):
      (remote, reason) = (
        nil,
        "\(mac) is not reached by ssh: check that it is on and that its key needs no passphrase typed"
      )
    case .exited(3):
      (remote, reason) = (nil, "\(mac) has no swift on the PATH of a command sent by ssh")
    default: (remote, reason) = (nil, "mktemp -d made no folder on \(mac): ssh ended with \(end)")
    }
    guard let remote else { return }
    do {
      try """
      cd "$(dirname "$0")/integration" || exit
      SECONDS=0
      (cd swift && env -u ONERPC_UPDATE swift test) >swift.out 2>&1
      echo "$? $SECONDS" >swift.status
      SECONDS=0
      (cd reduced && env -u ONERPC_UPDATE swift test) >reduced.out 2>&1
      echo "$? $SECONDS" >reduced.status
      tar -cf - swift.out swift.status reduced.out reduced.status

      """.write(toFile: "\(folder)/darwin.sh", atomically: true, encoding: .utf8)
      let archive = try repository.archived(
        ["integration/swift", "integration/reduced"], as: "\(folder)/darwin-copy.tar",
        adding: ["-C", folder, "darwin.sh"])
      running = try Running(
        ["ssh"] + sshOptions + [
          mac, "echo $$ >'\(remote)/pid'; tar -C '\(remote)' -xf - && bash '\(remote)/darwin.sh'",
        ], input: archive, output: "\(folder)/darwin.tar", errors: "\(folder)/darwin.err")
    } catch {
      stop()
      throw error
    }
  }

  /// What the Mac's runs printed, once they end, or why there is nothing; an interruption is thrown, so that the gate
  /// stops the Mac's runs on its way out.
  func collect() throws -> Result<Results, Refused> {
    guard let leg = running.take() else {
      return .failure(Refused(reason ?? "the Mac's leg did not start"))
    }
    do {
      if case .stopped(let seconds) = try leg.wait() {
        return .failure(Refused("the Mac's leg on \(mac) ran past \(seconds)s and was stopped"))
      }
    } catch {
      try refuseIfInterrupted()
      return .failure(Refused("\(error)"))
    }
    ended = true
    let back = "\(folder)/darwin"
    try FileManager.default.createDirectory(atPath: back, withIntermediateDirectories: true)
    func read(_ name: String) -> String? {
      try? String(contentsOfFile: "\(back)/\(name)", encoding: .utf8)
    }
    func run(_ name: String) -> Run? {
      guard let output = read("\(name).out"), let status = read("\(name).status") else {
        return nil
      }
      let words = status.split(whereSeparator: \.isWhitespace).compactMap { Int32($0) }
      guard let code = words.first else { return nil }
      return Run(end: .exited(code), output: output, seconds: words.dropFirst().first.map(Int.init))
    }
    guard try attempt(["tar", "-C", back, "-xf", "\(folder)/darwin.tar"]).end == .exited(0),
      let swift = run("swift"), let reduced = run("reduced")
    else {
      let errors = (try? String(contentsOfFile: "\(folder)/darwin.err", encoding: .utf8)) ?? ""
      return .failure(Refused("\(errors)the copy on \(mac) gave back no results"))
    }
    return .success(Results(swift: swift, reduced: reduced))
  }

  /// Ends the Mac's runs when they were not collected (its own process group there, led by the shell whose id it
  /// wrote), and removes the copy.
  func stop() {
    guard let remote else { return }
    // the group's programs end before the folder they write in is removed, or rm races with them
    let group = "-$(cat '\(remote)/pid')"
    let ending =
      ended
      ? ""
      : "kill -- \(group) 2>/dev/null; while kill -0 -- \(group) 2>/dev/null; do sleep 0.2; done; "
    let ended =
      (try? attempt(["ssh"] + sshOptions + [mac, "\(ending)rm -rf '\(remote)'"]))?.end == .exited(0)
    if ended, let leg = running.take() { _ = try? leg.wait() }
  }
}
