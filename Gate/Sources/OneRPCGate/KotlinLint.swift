import Foundation
import OneGate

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
  /// detekt, with its planted findings: the layout is the standard's, which gate test holds.
  public func lintKotlin() throws {
    try detektClean()
  }

  /// detekt on the sources, by OneGate's configuration, then on a copy with OneGate's planted println and platform type,
  /// which it must report: without the build's classpath and a JDK its type-resolving rules are silent, with no error.
  func detektClean() throws {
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
    func detektOn(_ sources: String) throws -> (end: End, text: String) {
      try attempt(
        detekt(
          reading: sources, classpath: jars.joined(separator: ":"), jdkHome: try javaHome(),
          jvmTarget: "21"))
    }
    // each source set as Gradle compiles it: runtime and main both declare the runtime in app.api,
    // and read together each declaration is a second one, which leaves detekt's types unresolved
    for sources in ["\(kotlin)/src/runtime", "\(kotlin)/src/main:\(kotlin)/src/test"] {
      let (end, output) = try detektOn(sources)
      guard end == .exited(0) else {
        throw Refused("\(output)\ndetekt reported the findings above")
      }
      // a rule that needs a type finds nothing where one is unresolved, and this line alone says so
      if output.contains("compiler errors found during analysis") {
        throw Refused(
          "\(output)\ndetekt could not resolve every type in \(sources), so its type-resolving "
            + "rules ran blind: run it with --debug to see the errors, and mend what it reads")
      }
    }
    try inFolder { folder in
      try run(["cp", "-R", "\(kotlin)/src", folder])
      // in a copy, so that a run that ends early leaves no plant among the sources
      try refuseADetektThatMissesThePlant(
        package: "app.api", in: "\(folder)/src/main/kotlin/app/api"
      ) { _ in
        try detektOn("\(folder)/src/main:\(folder)/src/test")
      }
    }
  }
}

/// The JDK of the java on PATH: the folder above its bin/.
private func javaHome() throws -> String {
  URL(fileURLWithPath: try programOnPath("java")).resolvingSymlinksInPath()
    .deletingLastPathComponent().deletingLastPathComponent().path
}
