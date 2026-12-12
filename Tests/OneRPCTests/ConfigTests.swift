import Testing

@testable import OneRPC

private func config() -> Config {
  Config(
    pathPrefix: "v1/", schemaFolder: "Schema/", swiftFolder: "Sources/API/",
    kotlin: Kotlin(sourceRoot: "android/", package: "app.api"), server: nil)
}

private let packageRule =
  "is not names joined by dots, \"app.api\", each a letter then letters, digits and _, and no word Kotlin reserves"

struct ConfigTests {
  @Test(arguments: ["app..api", ".app", "app.", "app.fun", "2app.api", "app.my-api"])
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

  @Test func aPathPrefixFolderMayHoldAHyphenAndADot() throws {
    var config = config()
    config.pathPrefix = "my-api/v1.2/"
    _ = try checked(config)
  }

  @Test(arguments: [("v1/../", ".."), ("./v1/", "."), ("v1/a b/", "a b")])
  func aPathPrefixWithAFolderThatIsADotADotDotOrOtherCharactersIsRefused(
    prefix: String, folder: String
  ) {
    var config = config()
    config.pathPrefix = prefix
    #expect(
      faults(of: config) == [
        "pathPrefix \"\(prefix)\" has the folder \"\(folder)\"; a folder of it is letters, digits, - _ and ."
      ])
  }

  @Test(arguments: [("v1", "v1/"), ("/v1/", "v1/"), ("v1//api/", "v1/api/")])
  func aPathPrefixWhoseFoldersDoNotEachEndInOneSlashIsRefusedWithHowItIsWritten(
    prefix: String, written: String
  ) {
    var config = config()
    config.pathPrefix = prefix
    #expect(
      faults(of: config) == [
        "pathPrefix \"\(prefix)\" is written \"\(written)\": relative to the server's base URL, each folder ending in a slash"
      ])
  }

  @Test(arguments: [
    ("schemaFolder", "the schema's folder, \"Schema/\""),
    ("swiftFolder", "the folder API.generated.swift goes to, \"Sources/API/\""),
    ("server.folder", "the folder API.server.generated.swift goes to, \"Sources/Server/\""),
    ("server.apiModule", "the module that compiles API.generated.swift, \"API\""),
    ("kotlin.sourceRoot", "the Kotlin source root, \"android/app/src/main/java/\""),
    ("kotlin.package", "the package Api.generated.kt declares, \"app.api\""),
  ])
  func anEmptyValueIsRefusedWithWhatToWrite(name: String, write: String) {
    #expect(throws: Refusal("\(name) is \"\"; write \(write)")) {
      _ = try checked(try config(setting: name, to: ""))
    }
  }

  @Test(arguments: [
    ("Schema/", "Sources/../Schema/"),
    ("../shared/Schema/", "../shared/Schema/"),
    ("../Schema/", "../Schema/Sub/"),
    ("../", "Sources/API/"),
    ("../../", "../"),
    ("./", "./"),
  ])
  func aSwiftFolderThatLeadsIntoTheSchemaFolderIsRefused(
    schemaFolder: String, swiftFolder: String
  ) {
    var config = config()
    config.schemaFolder = schemaFolder
    config.swiftFolder = swiftFolder
    #expect(
      throws: Refusal(
        "swiftFolder \"\(swiftFolder)\" is inside schemaFolder \"\(schemaFolder)\", where its file would be read as schema; write a folder the server and the apps compile"
      )
    ) {
      _ = try checked(config)
    }
  }

  @Test(arguments: [
    (
      Server(folder: "Sources/Server/", apiModule: "Sources/API"),
      "OneRPC: server.apiModule \"Sources/API\" is not a module's name, a letter then letters, digits and _; write the module that compiles API.generated.swift, \"API\""
    ),
    (
      Server(folder: "Sources/Server/", apiModule: "2API"),
      "OneRPC: server.apiModule \"2API\" is not a module's name, a letter then letters, digits and _; write the module that compiles API.generated.swift, \"API\""
    ),
    (
      Server(folder: "Schema/Server/", apiModule: "API"),
      "OneRPC: server.folder \"Schema/Server/\" is inside schemaFolder \"Schema/\", where its file would be read as schema; write a folder the server alone compiles"
    ),
    (
      Server(folder: "./Sources/Server/../API/", apiModule: "API"),
      "OneRPC: server.folder \"./Sources/Server/../API/\" is swiftFolder, which the apps compile; write the folder of a server's module that imports API"
    ),
    (
      Server(folder: "Sources/API/", apiModule: "API"),
      "OneRPC: server.folder \"Sources/API/\" is swiftFolder, which the apps compile; write the folder of a server's module that imports API"
    ),
  ])
  func aServerThatCannotBeWrittenIsRefused(server: Server, refusal: String) {
    var config = config()
    config.server = server
    #expect(throws: Refusal(String(refusal.dropFirst("OneRPC: ".count)))) {
      try checked(config)
    }
  }

  @Test(arguments: [
    ("ios/App/", 0, ["ios", "App"]),
    ("./ios//App/", 0, ["ios", "App"]),
    ("ios/Server/../App/", 0, ["ios", "App"]),
    ("ios/App/../../", 0, []),
    ("./", 0, []),
    ("../android/", 1, ["android"]),
    ("ios/../../../android/", 2, ["android"]),
    ("../../", 2, []),
  ])
  func aFolderLeadsThroughItsNamesWithNoDotAndNoNameADotDotLeavesAndCountsTheDotDotThatLeaveRoot(
    written: String, ups: Int, names: [String]
  ) {
    let folder = parsedFolder(.swiftFolder, written).folder
    #expect(folder?.written == written)
    #expect(folder?.ups == ups)
    #expect(folder?.names == names)
  }

  @Test func aFolderThatIsEmptyOrEndsInNoSlashIsItsOneFaultAndNoFolder() {
    let empty = parsedFolder(.kotlinSourceRoot, "")
    #expect(empty.folder == nil)
    #expect(
      empty.fault
        == "kotlin.sourceRoot is \"\"; write the Kotlin source root, \"android/app/src/main/java/\""
    )
    let file = parsedFolder(.schemaFolder, "Schema/A.swift")
    #expect(file.folder == nil)
    #expect(
      file.fault
        == "schemaFolder \"Schema/A.swift\" does not end in /; write the schema's folder, \"Schema/\""
    )
  }

  @Test(arguments: [
    ("ios/App/", "ios/App/", Relation.same), ("./ios/App/", "ios/App/", .same),
    ("ios/Server/../App/", "ios/App/", .same), ("ios/App/../../", "./", .same),
    ("../API/", "../x/../API/", .same),
    ("ios/App/Server/", "ios/App/", .inside), ("ios/Other/../App/Server/", "./ios/App/", .inside),
    ("ios/App/", "./", .inside), ("ios/App/", "ios/App/../", .inside), ("../API/", "../", .inside),
    ("../", "../../", .inside), ("Sources/API/", "../", .inside),
    ("ios/App/", "ios/App/Server/", .around), ("./", "ios/App/", .around),
    ("../../", "../", .around), ("../", "Sources/API/", .around),
    ("ios/App/", "ios/AppServer/", .apart), ("ios/App/", "ios/App/../Server/", .apart),
    ("ios/App/", "ios/app/", .apart), ("../shared/Schema/", "shared/Schema/", .apart),
    ("shared/Schema/", "../shared/Schema/", .apart), ("../Schema/", "Schema/", .apart),
  ])
  func aFolderIsTheOtherInsideItAroundItOrApartByWhereEachLeads(
    one: String, other: String, want: Relation
  ) throws {
    #expect(try folder(one).relation(to: try folder(other)) == want)
  }

  @Test
  func aSwiftFolderAndAServerFolderThatAreNotApartAreOneFaultAndTheOtherMayBeInTheSchemaFolder() {
    var config = config()
    config.schemaFolder = "Sources/"
    config.swiftFolder = "Sources/Server/API/"
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    #expect(
      faults(of: config) == [
        "swiftFolder \"Sources/Server/API/\" is inside server.folder \"Sources/Server/\", whose module would compile API.generated.swift a second time; write the folder of the module API, which the server and the apps compile",
        "server.folder \"Sources/Server/\" is inside schemaFolder \"Sources/\", where its file would be read as schema; write a folder the server alone compiles",
      ])
  }
}

private func folder(_ written: String) throws -> Folder {
  try #require(parsedFolder(.swiftFolder, written).folder)
}

/// The name given to config(setting:to:) is no value of a Config.
private struct NoSuchValue: Error {
  let name: String
}

/// A Config with a server and a Kotlin file, and one of its values, named as a refusal names it, set.
private func config(setting name: String, to value: String) throws(NoSuchValue) -> Config {
  var config = config()
  config.server = Server(folder: "Sources/Server/", apiModule: "API")
  switch name {
  case "schemaFolder": config.schemaFolder = value
  case "swiftFolder": config.swiftFolder = value
  case "server.folder": config.server?.folder = value
  case "server.apiModule": config.server?.apiModule = value
  case "kotlin.sourceRoot": config.kotlin?.sourceRoot = value
  case "kotlin.package": config.kotlin?.package = value
  default: throw NoSuchValue(name: name)
  }
  return config
}
