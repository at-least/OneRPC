import Foundation
import GateRun

/// A jar run by java, fetched once at its pinned version and kept only when it is the file its sha256 names: a run
/// after the first needs no network, and build.gradle.kts gains no plugin.
struct Jar {
  let name: String
  let url: String
  let sha256: String

  /// Its path in `tools`, fetched there first when it is not yet.
  func fetched(into tools: String) throws -> String {
    let path = "\(tools)/\(name)"
    if FileManager.default.fileExists(atPath: path) { return path }
    try FileManager.default.createDirectory(atPath: tools, withIntermediateDirectories: true)
    let part = "\(path).\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: part) }
    let fetch = try attempt(["curl", "-fsSL", "-o", part, url])
    guard fetch.end == .exited(0) else { throw Refused("\(fetch.text)\n\(url) was not fetched") }
    let sum = try answer(["sha256sum", part]).prefix { $0 != " " }
    guard sum == sha256 else { throw Refused("\(url) is not the file its sha256 names") }
    try FileManager.default.moveItem(atPath: part, toPath: path)
    return path
  }
}

private let maven = "https://repo1.maven.org/maven2"
private let ktfmtJar = Jar(
  name: "ktfmt-0.65.1-with-dependencies.jar",
  url:
    "https://github.com/Kotlin/ktfmt/releases/download/v0.65.1/ktfmt-0.65.1-with-dependencies.jar",
  sha256: "97caf2a7f78fe4d129e96b53d6df238d00540c2fc35cb930a86548ebfeb36da1")
private let detekt = Jar(
  name: "detekt-cli-2.0.0-alpha.8-all.jar",
  url:
    "https://github.com/detekt/detekt/releases/download/v2.0.0-alpha.8/detekt-cli-2.0.0-alpha.8-all.jar",
  sha256: "ccd64e300167dea08270c51b67d5aee0cf1d5f89b1be9f03da8a9dfd4f7dcc4c")

/// What build.gradle.kts must name for detekt's classpath to be the build's: each with the jars of that version.
private let classpath: [(build: String, jars: [Jar])] = [
  (
    #"kotlin("jvm") version "2.4.10""#,
    [
      Jar(
        name: "kotlin-stdlib-2.4.10.jar",
        url: "\(maven)/org/jetbrains/kotlin/kotlin-stdlib/2.4.10/kotlin-stdlib-2.4.10.jar",
        sha256: "4ec0293bc3751423b203f1d8493251c57c42e73eb6377a6b8560d0974ff0a6df")
    ]
  ),
  (
    #""org.jetbrains.kotlinx:kotlinx-serialization-json:1.11.0""#,
    [
      Jar(
        name: "kotlinx-serialization-core-jvm-1.11.0.jar",
        url:
          "\(maven)/org/jetbrains/kotlinx/kotlinx-serialization-core-jvm/1.11.0/kotlinx-serialization-core-jvm-1.11.0.jar",
        sha256: "f4a801c647d4351327cd9e1ac4113e2be9ea37a64ab0abae269c25a52e28f35d"),
      Jar(
        name: "kotlinx-serialization-json-jvm-1.11.0.jar",
        url:
          "\(maven)/org/jetbrains/kotlinx/kotlinx-serialization-json-jvm/1.11.0/kotlinx-serialization-json-jvm-1.11.0.jar",
        sha256: "563a25b4eb5c9128ae9c2479f3d1a5c44dcd176112b91cf03682e906eba5c935"),
    ]
  ),
  (
    #""junit:junit:4.13.2""#,
    [
      Jar(
        name: "junit-4.13.2.jar", url: "\(maven)/junit/junit/4.13.2/junit-4.13.2.jar",
        sha256: "8e495b634469d64fb8acfa3495a065cbacc8a0fff55ce1e31007be4c16dc57d3")
    ]
  ),
]

extension Repository {
  var kotlin: String { path("integration/kotlin") }
  var runtimeFile: String { "\(kotlin)/src/runtime/kotlin/app/api/Runtime.kt" }

  /// The Kotlin written by hand: one layout, ktfmt's kotlinlang style, as every Kotlin project's. A generated file is
  /// the generator's, indented the same; Runtime.kt's runtime, which the generator copies, is checked apart.
  var kotlinWrittenByHand: [String] {
    get throws {
      try files(under: ["integration/kotlin/src"], endingIn: ".kt").filter {
        try !$0.hasPrefix("integration/kotlin/src/runtime/")
          && !text($0).hasPrefix("// Code generated ")
      }.map(path)
    }
  }

  /// Runtime.kt's runtime, in a file of its own in `folder` that ktfmt reads, and the part from its end on.
  private func runtimeApart(in folder: String) throws -> (file: String, schema: String) {
    guard
      let (runtime, schema) = splitRuntime(try String(contentsOfFile: runtimeFile, encoding: .utf8))
    else {
      throw Refused("\(runtimeFile) has no line that starts \"\(runtimeEnd)\"")
    }
    let file = "\(folder)/Runtime.kt"
    try runtime.write(toFile: file, atomically: true, encoding: .utf8)
    return (file, schema)
  }

  /// ktfmt with `options` on the Kotlin written by hand, then on Runtime.kt's runtime apart, whose imports are the
  /// schema's part's too (detekt's UnusedImport reads them in the whole file); the output of a run that did not end
  /// with 0, or nil.
  private func ktfmt(_ options: [String], runtime: String) throws -> String? {
    let style = ["java", "-jar", try ktfmtJar.fetched(into: tools), "--kotlinlang-style"] + options
    for words in [
      style + (try kotlinWrittenByHand), style + ["--do-not-remove-unused-imports", runtime],
    ] {
      let (end, output) = try attempt(words)
      if end != .exited(0) { return output.isEmpty ? "ktfmt changed \(words.last ?? "")" : output }
    }
    return nil
  }

  /// ktfmt's check of the layout, then detekt with its planted findings.
  public func lintKotlin() throws {
    try inFolder { folder in
      let (runtime, _) = try runtimeApart(in: folder)
      if let output = try ktfmt(["--dry-run", "--set-exit-if-changed"], runtime: runtime) {
        throw Refused(
          "\(output)\n(\(runtime) is \(runtimeFile) above its schema's part)\nktfmt would change these files: make "
            + "format rewrites them")
      }
    }
    try detektClean()
  }

  /// Rewrites the layout of the Kotlin written by hand and of Runtime.kt's runtime; one pass can leave a file the
  /// next pass changes again.
  public func formatKotlin() throws {
    try inFolder { folder in
      let (runtime, schema) = try runtimeApart(in: folder)
      var last = ""
      for _ in 1...4 {
        guard let output = try ktfmt(["--set-exit-if-changed"], runtime: runtime) else {
          let laidOut = try String(contentsOfFile: runtime, encoding: .utf8)
          try joinedRuntime(laidOut, schema).write(
            toFile: runtimeFile, atomically: true, encoding: .utf8)
          return
        }
        last = output
      }
      throw Refused("\(last)\nktfmt still changed a file on its fourth pass")
    }
  }

  /// detekt on the sources, then on a copy with a planted println and platform type, which it must report: without
  /// the build's classpath and a JDK its type-resolving rules are silent, with no error.
  func detektClean() throws {
    try refuseADetektConfigurationOtherThan(shared: sharedDetekt, project: "\(kotlin)/detekt.yml")
    let build = try text("integration/kotlin/build.gradle.kts")
    var jars: [String] = []
    for (line, its) in classpath {
      guard build.contains(line) else {
        throw Refused(
          "integration/kotlin/build.gradle.kts has no \(line): give Gate/Sources/OneRPCGate/KotlinLint.swift the "
            + "version it builds with and the sha256 of its jars")
      }
      jars += try its.map { try $0.fetched(into: tools) }
    }
    let cli = try detekt.fetched(into: tools)
    func detektOn(_ sources: String) throws -> (end: End, text: String) {
      try attempt([
        "java", "-jar", cli, "--input", sources, "--analysis-mode", "full",
        "--config", "\(kotlin)/detekt.yml:\(kotlin)/detekt-local.yml",
        "--build-upon-default-config",
        "--classpath", jars.joined(separator: ":"), "--jdk-home", try javaHome(), "--jvm-target",
        "21",
      ])
    }
    let (end, output) = try detektOn("\(kotlin)/src")
    guard end == .exited(0) else { throw Refused("\(output)\ndetekt reported the findings above") }
    try inFolder { folder in
      try run(["cp", "-R", "\(kotlin)/src", folder])
      try kotlinPlant.write(
        toFile: "\(folder)/src/main/kotlin/app/api/LintPlant.kt", atomically: true, encoding: .utf8)
      let planted = try detektOn("\(folder)/src")
      guard planted.end != .exited(0), detektReportsThePlants(planted.text) else {
        throw Refused(
          "\(planted.text)\ndetekt did not report the planted println and platform type: its type-resolving rules "
            + "are silent")
      }
    }
  }
}

/// The JDK of the java on PATH: the folder above its bin/.
private func javaHome() throws -> String {
  let found = try answer(["sh", "-c", "command -v java"])
  return URL(fileURLWithPath: found).resolvingSymlinksInPath()
    .deletingLastPathComponent().deletingLastPathComponent().path
}
