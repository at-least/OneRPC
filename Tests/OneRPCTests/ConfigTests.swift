import Testing

@testable import OneRPC

private func config() -> Config {
  Config(
    version: "v1", module: "API", kotlin: Kotlin(sourceRoot: "android/", package: "app.api"),
    typeScript: TypeScript(folder: "web/src/api/"),
    server: Server(sourceRoot: "Sources/"))
}

private let packageRule =
  "is not names joined by dots, \"app.api\", each a letter then letters, digits and _, and no word Kotlin reserves"

private let versionRule =
  "is no folder's name of letters, digits, - _ and .; write the API's version, \"v1\", whose schema is Schema/v1/"

private let moduleWrite =
  "write the module that compiles API.generated.swift, \"API\", at Sources/API/"

/// The lines of checked's refusal, without the "OneRPC: " before each; none where it refuses nothing.
private func faults(of config: Config) -> [String] {
  do throws(Refusal) {
    _ = try checked(config)
    return []
  } catch {
    return error.description.split(separator: "\n").map { String($0.trimmingPrefix("OneRPC: ")) }
  }
}

private func paths(of config: Config) throws -> [String] {
  try checked(config).plannedFiles.map(\.path)
}

struct ConfigTests {
  @Test func theFilesPathsFollowFromTheVersionTheModuleAndTheSourceRoots() throws {
    let checked = try checked(config())
    #expect(checked.pathPrefix == "v1/")
    #expect(checked.schemaFolder == "Schema/v1/")
    #expect(
      checked.plannedFiles == [
        .api(path: "Sources/API/API.generated.swift"),
        .server(path: "Sources/APIServer/API.server.generated.swift", module: "API"),
        .kotlin(
          path: "android/app/api/Api.generated.kt", package: "app.api", visibility: .public),
        .typeScript(path: "web/src/api/API.generated.ts"),
      ])
  }

  @Test func noServerWritesNoServerFile() throws {
    var config = config()
    config.server = nil
    #expect(
      try paths(of: config) == [
        "Sources/API/API.generated.swift", "android/app/api/Api.generated.kt",
        "web/src/api/API.generated.ts",
      ])
  }

  @Test(arguments: [
    "app..api", ".app", "app.", "app.fun", "2app.api", "app.my-api", "app.\u{212A}api",
    "app.my\u{212A}",
  ])
  func aPackageThatIsNotNamesJoinedByDotsOrNamesAWordKotlinReservesIsRefused(package: String) {
    var config = config()
    config.kotlin?.package = package
    #expect(throws: Refusal("kotlin.package \"\(package)\" \(packageRule)")) {
      _ = try checked(config)
    }
  }

  @Test func aKotlinPackageNameIsALetterThenLettersDigitsAndUnderscores() throws {
    var config = config()
    config.kotlin?.package = "app.my_api2"
    _ = try checked(config)
  }

  @Test(arguments: ["v1", "v1.2", "my-api_2"])
  func aVersionIsAFolderNameOfLettersDigitsHyphensUnderscoresAndDots(version: String) throws {
    var config = config()
    config.version = version
    _ = try checked(config)
  }

  @Test(arguments: ["", ".", "..", "v1/", "v1/v2", "a b", "\u{212A}1", "v-\u{302}"])
  func aVersionThatIsNoFolderNameIsRefused(version: String) {
    var config = config()
    config.version = version
    #expect(faults(of: config) == ["version \"\(version)\" \(versionRule)"])
  }

  @Test(arguments: [
    ("", "is not a module's name, a letter then letters, digits and _"),
    ("Sources/API", "is not a module's name, a letter then letters, digits and _"),
    ("2API", "is not a module's name, a letter then letters, digits and _"),
    ("\u{212A}it", "is not a module's name, a letter then letters, digits and _"),
    ("Api\u{212A}it", "is not a module's name, a letter then letters, digits and _"),
    ("class", "is a word Swift reserves"),
  ])
  func aModuleThatIsNoModulesNameIsRefused(module: String, wrong: String) {
    var config = config()
    config.module = module
    #expect(faults(of: config) == ["module \"\(module)\" \(wrong); \(moduleWrite)"])
  }

  @Test(arguments: [
    ("", "kotlin.sourceRoot is \"\"; write the Kotlin source root, \"android/app/src/main/java/\""),
    (
      "android",
      "kotlin.sourceRoot \"android\" does not end in /; write the Kotlin source root, \"android/app/src/main/java/\""
    ),
  ])
  func aKotlinSourceRootThatIsNoFolderIsRefused(sourceRoot: String, fault: String) {
    var config = config()
    config.kotlin?.sourceRoot = sourceRoot
    #expect(faults(of: config) == [fault])
  }

  @Test func aKotlinSourceRootMayLeaveTheRoot() throws {
    var config = config()
    config.kotlin?.sourceRoot = "../android/app/src/main/java/"
    #expect(
      try paths(of: config).contains("../android/app/src/main/java/app/api/Api.generated.kt"))
  }

  @Test func aTypeScriptFolderMayLeaveTheRoot() throws {
    var config = config()
    config.typeScript = TypeScript(folder: "../web/src/")
    #expect(try paths(of: config).contains("../web/src/API.generated.ts"))
  }

  @Test func aTypeScriptFolderThatDoesNotEndInASlashIsRefused() {
    var config = config()
    config.typeScript = TypeScript(folder: "web/src/api")
    #expect(
      faults(of: config) == [
        "typeScript.folder \"web/src/api\" does not end in /; write the folder of the web app's source the file goes in, \"web/src/api/\""
      ])
  }

  @Test func theServersFileIsInAModuleOfThePackageItsSourceRootNames() throws {
    var config = config()
    config.server = Server(sourceRoot: "../../server/Sources/")
    #expect(
      try paths(of: config)
        .contains("../../server/Sources/APIServer/API.server.generated.swift"))
  }

  @Test func aServerSourceRootThatIsNoFolderIsRefused() {
    var config = config()
    config.server = Server(sourceRoot: "Sources")
    #expect(
      faults(of: config) == [
        "server.sourceRoot \"Sources\" does not end in /; write the folder of the server package's modules, \"Sources/\""
      ])
  }

  /// Foundation would append it to the root, and the files would go to a folder no one named.
  @Test func anAbsoluteFolderIsRefused() {
    let config = Config(
      version: "v1", module: "API", kotlin: Kotlin(sourceRoot: "/android/", package: "app.api"),
      typeScript: TypeScript(folder: "/web/src/api/"), server: Server(sourceRoot: "/Sources/"))
    let rule = "begins with /, and a folder is read from the root, which it may leave with ../"
    #expect(
      faults(of: config) == [
        "kotlin.sourceRoot \"/android/\" \(rule); write the Kotlin source root, \"android/app/src/main/java/\"",
        "typeScript.folder \"/web/src/api/\" \(rule); write the folder of the web app's source the file goes in, \"web/src/api/\"",
        "server.sourceRoot \"/Sources/\" \(rule); write the folder of the server package's modules, \"Sources/\"",
      ])
  }

  /// To a file system the / is a step's end, whatever mark stands after it.
  @Test func anAbsoluteFolderWhoseFirstNameBeginsWithAMarkIsRefused() {
    var config = config()
    config.typeScript = TypeScript(folder: "/\u{302}web/")
    #expect(
      faults(of: config) == [
        "typeScript.folder \"/\u{302}web/\" begins with /, and a folder is read from the root, which it may leave with ../; write the folder of the web app's source the file goes in, \"web/src/api/\""
      ])
  }

  /// A folder with several faults is refused by the first of them, in this order.
  @Test(arguments: [
    ("/./web", "begins with /, and a folder is read from the root, which it may leave with ../"),
    ("./web", "does not end in /"),
  ])
  func aFolderIsRefusedByItsFirstFaultAlone(written: String, fault: String) {
    var config = config()
    config.typeScript = TypeScript(folder: written)
    #expect(
      faults(of: config) == [
        "typeScript.folder \"\(written)\" \(fault); write the folder of the web app's source the file goes in, \"web/src/api/\""
      ])
  }

  /// Two spellings of one folder would be two files to what compares their paths, and one on the disk.
  @Test(arguments: [
    ("./web/", "web/"), ("web//", "web/"), ("src/../web/", "web/"), ("web/./api/", "web/api/"),
    (".././web/", "../web/"), ("../a/../../web/", "../../web/"), ("web/../", "./"), (".//", "./"),
    ("./\u{302}web/", "\u{302}web/"), ("web/\u{302}a/../", "web/"),
    ("./web/api\u{D4E}/", "web/api\u{D4E}/"),
  ])
  func aFolderOfAnotherSpellingIsRefusedWithTheOneToWrite(written: String, plain: String) {
    var config = config()
    config.typeScript = TypeScript(folder: written)
    #expect(
      faults(of: config) == [
        "typeScript.folder \"\(written)\" is another spelling of \"\(plain)\", and a folder is written one way; write \"\(plain)\""
      ])
    config.typeScript = TypeScript(folder: plain)
    #expect(faults(of: config) == [])
  }

  @Test func eachValuesFaultIsToldInTheOrderTheConfigDeclaresThem() {
    let config = Config(
      version: "", module: "", kotlin: Kotlin(sourceRoot: "", package: ""),
      typeScript: TypeScript(folder: ""), server: Server(sourceRoot: ""))
    #expect(
      faults(of: config) == [
        "version \"\" \(versionRule)",
        "module \"\" is not a module's name, a letter then letters, digits and _; \(moduleWrite)",
        "kotlin.sourceRoot is \"\"; write the Kotlin source root, \"android/app/src/main/java/\"",
        "kotlin.package is \"\"; write the package Api.generated.kt declares, \"app.api\"",
        "typeScript.folder is \"\"; write the folder of the web app's source the file goes in, \"web/src/api/\"",
        "server.sourceRoot is \"\"; write the folder of the server package's modules, \"Sources/\"",
      ])
  }
}
