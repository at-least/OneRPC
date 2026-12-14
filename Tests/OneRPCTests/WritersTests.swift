import Testing

@testable import OneRPC

private func method(_ name: String, call: Method.Call, answers: Bool) -> Method {
  Method(
    name: name, comment: [], call: call,
    output: answers
      ? Structure(
        name: .part(.output, of: name), comment: [],
        fields: [
          Field(
            name: "id", comment: [], isEscaped: false, jsonName: "id", type: .value(.string))
        ])
      : nil)
}

private func swiftFile(fieldNamed name: String) -> String {
  let field = Field(
    name: name, comment: [], isEscaped: true, jsonName: name, type: .value(.int))
  return swiftText(
    Schema(
      shared: [Structure(name: .shared("A"), comment: [], fields: [field])], knownValues: [],
      choices: [],
      methods: [],
      errorBody: "Refused",
      documents: []),
    pathPrefix: "v1/", schemaFolder: "Schema/")
}

struct WritersTests {
  @Test(arguments: [
    (" ends */ here", " ends *\\/ here"), (" opens /* here", " opens /\\* here"),
    (" /*/", " /\\*\\/"), (" */*", " *\\/\\*"), (" /**/", " /\\**\\/"),
    ("/ after the line's own *", " / after the line's own *"), ("text", " text"), ("", ""),
    (" /*\u{FE0F}\u{20E3}", " /\\*\u{FE0F}\u{20E3}"), (" */\u{301}", " *\\/\u{301}"),
    (#" @param [id] $a ${b} \ 筆記"#, #" @param [id] $a ${b} \ 筆記"#),
  ])
  func aCommentsTextNeitherEndsTheKotlinCommentNorOpensOneInsideIt(line: String, want: String) {
    #expect(kotlinComment([line], indent: "  ") == "  /**\(want) */\n")
    #expect(kotlinComment([line, " b"], indent: "  ") == "  /**\n   *\(want)\n   * b\n   */\n")
  }

  @Test func aFieldTheSchemaWritesBetweenBackticksIsDeclaredBetweenThem() {
    let swift = swiftFile(fieldNamed: "async")
    #expect(swift.contains("    public var `async`: Int\n"), "the Swift file is\n\(swift)")
  }

  @Test func aKotlinFileWhoseEveryMethodAnswersHoldsNoTypeToReadNothingAs() {
    let kotlin = kotlinText(
      Schema(
        shared: [], knownValues: [], choices: [],
        methods: [method("ListShelves", call: .get, answers: true)],
        errorBody: "Refused", documents: []), package: "app.api", visibility: .public,
      pathPrefix: "v1/",
      schemaFolder: "Schema/")
    #expect(!kotlin.contains("ApiNothing"), "the Kotlin file is\n\(kotlin)")
  }

  @Test func aServerWhoseOnePostTakingNothingIsSignedOutReadsItsBodyAsNothing() {
    let server = serverText(
      Schema(
        shared: [], knownValues: [], choices: [],
        methods: [method("Next", call: .signedOut(input: nil), answers: true)],
        errorBody: "Refused", documents: []), module: "API", schemaFolder: "Schema/")
    #expect(
      server.contains("let _: APIWire.Nothing = try Failed.input(body, of: \"Next\")\n"),
      "the server's file is\n\(server)")
  }

  @Test func eachKotlinTransportSaysWhatItCarriesAsTheSwiftOneDoes() {
    let comments = apiRuntime.split(separator: "\n").map { $0.drop { $0 == " " } }
      .filter { $0.hasPrefix("///") }.map { $0.dropFirst(4) }.joined(separator: " ")
    for sentence in [signedOutRequests, signedInRequests] {
      #expect(
        comments.contains(sentence),
        "Sources/Runtime/API/Runtime.swift's transports do not say: \(sentence)")
    }
  }
}
