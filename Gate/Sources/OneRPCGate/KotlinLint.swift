import Foundation
import OneGate

private let keepImports = ["--do-not-remove-unused-imports"]

private let maven = "https://repo1.maven.org/maven2"
/// What build.gradle.kts must name for detekt's classpath to be the build's: each with the jars of that version.
private let classpath: [(build: String, jars: [Jar])] = [
  (
    #"kotlin("jvm") version "2.4.10""#,
    [
      Jar(
        url: "\(maven)/org/jetbrains/kotlin/kotlin-stdlib/2.4.10/kotlin-stdlib-2.4.10.jar",
        sha256: "4ec0293bc3751423b203f1d8493251c57c42e73eb6377a6b8560d0974ff0a6df")
    ]
  ),
  (
    #""org.jetbrains.kotlinx:kotlinx-serialization-json:1.11.0""#,
    [
      Jar(
        url:
          "\(maven)/org/jetbrains/kotlinx/kotlinx-serialization-core-jvm/1.11.0/kotlinx-serialization-core-jvm-1.11.0.jar",
        sha256: "f4a801c647d4351327cd9e1ac4113e2be9ea37a64ab0abae269c25a52e28f35d"),
      Jar(
        url:
          "\(maven)/org/jetbrains/kotlinx/kotlinx-serialization-json-jvm/1.11.0/kotlinx-serialization-json-jvm-1.11.0.jar",
        sha256: "563a25b4eb5c9128ae9c2479f3d1a5c44dcd176112b91cf03682e906eba5c935"),
    ]
  ),
  (
    #""junit:junit:4.13.2""#,
    [
      Jar(
        url: "\(maven)/junit/junit/4.13.2/junit-4.13.2.jar",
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

  /// ktfmt's check of the layout, then detekt with its planted findings. Runtime.kt's runtime is checked apart,
  /// keeping its imports: they are the schema's part's too, and detekt's UnusedImport reads them in the whole file.
  public func lintKotlin() throws {
    let fix = "make format rewrites them"
    try refuseFilesKtfmtWouldChange(try kotlinWrittenByHand, jarFolder: tools, fix: fix)
    try inFolder { folder in
      let (runtime, _) = try runtimeApart(in: folder)
      try refuseFilesKtfmtWouldChange(
        [runtime], jarFolder: tools, options: keepImports,
        fix: "\(runtime) is \(runtimeFile) above its schema's part: \(fix)")
    }
    try detektClean()
  }

  /// Rewrites the layout of the Kotlin written by hand and of Runtime.kt's runtime.
  public func formatKotlin() throws {
    try rewriteByKtfmt(try kotlinWrittenByHand, jarFolder: tools)
    try inFolder { folder in
      let (runtime, schema) = try runtimeApart(in: folder)
      try rewriteByKtfmt([runtime], jarFolder: tools, options: keepImports)
      let laidOut = try String(contentsOfFile: runtime, encoding: .utf8)
      try joinedRuntime(laidOut, schema).write(
        toFile: runtimeFile, atomically: true, encoding: .utf8)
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
    let cli = try Jar.detekt.fetched(into: tools)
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
            + "are silent: give detekt the build's classpath and JDK, and keep both rules on in detekt.yml"
        )
      }
    }
  }
}

/// The JDK of the java on PATH: the folder above its bin/.
private func javaHome() throws -> String {
  URL(fileURLWithPath: try programOnPath("java")).resolvingSymlinksInPath()
    .deletingLastPathComponent().deletingLastPathComponent().path
}
