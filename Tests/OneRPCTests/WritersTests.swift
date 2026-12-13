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
            name: "id", comment: [], isEscaped: false, jsonName: "id", type: .value(.string),
            isAlways: false)
        ])
      : nil)
}

private func swiftFile(fieldNamed name: String) -> String {
  let field = Field(
    name: name, comment: [], isEscaped: true, jsonName: name, type: .value(.int), isAlways: false)
  return swiftText(
    Schema(
      shared: [Structure(name: .shared("A"), comment: [], fields: [field])], knownValues: [],
      methods: [],
      errorBody: "Refused",
      documents: []),
    pathPrefix: "", schemaFolder: "Schema/")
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

  @Test func aFieldNamedAsTheWordThatOpensAParameterIsALabelBetweenBackticks() {
    let swift = swiftFile(fieldNamed: "inout")
    #expect(
      swift.contains("            `inout`: c.decodeIfPresent(Int.self, forKey: .`inout`) ?? 0\n"),
      "the Swift file is\n\(swift)")
  }

  @Test func aKotlinFileWhoseEveryMethodAnswersHoldsNoTypeToReadNothingAs() {
    let kotlin = kotlinText(
      Schema(
        shared: [], knownValues: [], methods: [method("ListShelves", call: .get, answers: true)],
        errorBody: "Refused", documents: []), package: "app.api", visibility: .public,
      pathPrefix: "",
      schemaFolder: "Schema/")
    #expect(!kotlin.contains("ApiNothing"), "the Kotlin file is\n\(kotlin)")
  }

  @Test func aServerWhoseOnePostTakingNothingIsSignedOutReadsItsBodyAsNothing() {
    let server = serverText(
      Schema(
        shared: [], knownValues: [],
        methods: [method("Next", call: .signedOut(input: nil), answers: true)],
        errorBody: "Refused", documents: []), apiModule: "API", schemaFolder: "Schema/")
    #expect(
      server.contains("private struct APINothing: Decodable {\n"),
      "the server's file is\n\(server)")
  }
}
