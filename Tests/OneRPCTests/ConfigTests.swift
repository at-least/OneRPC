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
  @Test(arguments: ["app..api", ".app", "app."])
  func aPackageWithNoNameBeforeOrAfterADotIsRefused(package: String) {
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

  @Test func theThreeFilesHaveFixedNamesInTheirFoldersAndTheKotlinFileIsUnderItsPackagesFolders()
    throws
  {
    var config = config()
    config.kotlin = Kotlin(sourceRoot: "../android/src/", package: "com.example.api")
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let checked = try checked(config)
    #expect(checked.apiPath == "Sources/API/API.generated.swift")
    #expect(checked.server?.path == "Sources/Server/API.server.generated.swift")
    #expect(checked.kotlin?.path == "../android/src/com/example/api/Api.generated.kt")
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
    ("schemaFolder", "Schema", "the schema's folder, \"Schema/\""),
    ("swiftFolder", "Sources/API", "the folder API.generated.swift goes to, \"Sources/API/\""),
    (
      "swiftFolder", "Sources/API/Placeholder.swift",
      "the folder API.generated.swift goes to, \"Sources/API/\""
    ),
    (
      "server.folder", "Sources/Server",
      "the folder API.server.generated.swift goes to, \"Sources/Server/\""
    ),
    (
      "kotlin.sourceRoot", "android/app/src/main/java/app/api/Api.generated.kt",
      "the Kotlin source root, \"android/app/src/main/java/\""
    ),
  ])
  func aFolderThatDoesNotEndInASlashIsRefusedWithWhatToWrite(
    name: String, folder: String, write: String
  ) {
    #expect(throws: Refusal("\(name) \"\(folder)\" does not end in /; write \(write)")) {
      _ = try checked(try config(setting: name, to: folder))
    }
  }

  @Test func aSwiftFolderThatComesBackIntoTheSchemaFolderThroughDotDotIsRefused() {
    var config = config()
    config.swiftFolder = "Sources/../Schema/"
    #expect(
      throws: Refusal(
        "swiftFolder \"Sources/../Schema/\" is inside schemaFolder \"Schema/\", where its file would be read as schema; write a folder the server and the apps compile"
      )
    ) {
      _ = try checked(config)
    }
  }

  @Test(arguments: [
    ("../shared/Schema/", "../shared/Schema/"),
    ("../Schema/", "../Schema/Sub/"),
    ("../", "Sources/API/"),
    ("../../", "../"),
    ("./", "./"),
  ])
  func aSwiftFolderInsideASchemaFolderThatDotDotPlacesIsRefused(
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
    ("../shared/Schema/", "Sources/API/"),
    ("../shared/Schema/", "shared/Schema/"),
    ("Schema/", "../Schema/"),
    ("../", "../../"),
    ("./", "../"),
  ])
  func aSwiftFolderOutsideASchemaFolderThatDotDotPlacesIsTaken(
    schemaFolder: String, swiftFolder: String
  )
    throws
  {
    var config = config()
    config.schemaFolder = schemaFolder
    config.swiftFolder = swiftFolder
    _ = try checked(config)
  }

  @Test(arguments: [
    (
      Server(folder: "Sources/Server/", apiModule: "Sources/API"),
      "OneRPC: server.apiModule \"Sources/API\" is not a module's name, a letter then letters, digits and _; write the module that compiles API.generated.swift, \"API\""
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
    ("ios/App/", "ios/App/"), ("./ios/App/", "ios/App/"), ("ios/Server/../App/", "ios/App/"),
    ("ios/App/../../", "./"), ("../API/", "../x/../API/"),
  ])
  func twoFoldersThatLeadToOnePlaceAreTheSame(one: String, other: String) throws {
    #expect(try folder(one).relation(to: try folder(other)) == .same)
  }

  @Test(arguments: [
    ("ios/App/Server/", "ios/App/"), ("ios/Other/../App/Server/", "./ios/App/"),
    ("ios/App/", "./"), ("ios/App/", "ios/App/../"), ("../API/", "../"), ("../", "../../"),
    ("Sources/API/", "../"),
  ])
  func aFolderUnderAnotherIsInsideItAndTheOtherIsAroundIt(inner: String, outer: String) throws {
    #expect(try folder(inner).relation(to: try folder(outer)) == .inside)
    #expect(try folder(outer).relation(to: try folder(inner)) == .around)
  }

  @Test(arguments: [
    ("ios/App/", "ios/AppServer/"), ("ios/App/", "ios/App/../Server/"), ("ios/App/", "ios/app/"),
    ("../shared/Schema/", "shared/Schema/"), ("../Schema/", "Schema/"),
  ])
  func twoFoldersOfWhichNeitherHoldsTheOtherAreApart(one: String, other: String) throws {
    #expect(try folder(one).relation(to: try folder(other)) == .apart)
    #expect(try folder(other).relation(to: try folder(one)) == .apart)
  }

  @Test func aFolderWithAFaultOfItsOwnIsJudgedByNoRuleOfPlace() {
    var config = config()
    config.swiftFolder = "Schema/Gen"
    config.server = Server(folder: "Schema/", apiModule: "API")
    #expect(
      faults(of: config) == [
        "swiftFolder \"Schema/Gen\" does not end in /; write the folder API.generated.swift goes to, \"Sources/API/\"",
        "server.folder \"Schema/\" is inside schemaFolder \"Schema/\", where its file would be read as schema; write a folder the server alone compiles",
      ])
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
