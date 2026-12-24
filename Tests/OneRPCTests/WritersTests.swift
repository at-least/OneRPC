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
            name: "id", comment: [], isEscaped: false, jsonName: "id",
            type: FieldType(value: .wire(.string), isOptional: false))
        ])
      : nil)
}

private func swiftFile(fieldNamed name: String) -> String {
  let field = Field(
    name: name, comment: [], isEscaped: true, jsonName: name,
    type: FieldType(value: .wire(.int), isOptional: false))
  return swiftText(
    Schema(
      shared: [Structure(name: .shared("A"), comment: [], fields: [field])], knownValues: [],
      choices: [],
      methods: [],
      errorBody: "Refused",
      documents: []),
    pathPrefix: "v1/", schemaFolder: "Schema/", runtime: "")
}

struct WritersTests {
  @Test(arguments: [
    (" ends */ here", " ends *\\/ here"), (" opens /* here", " opens /\\* here"),
    (" /*/", " /\\*\\/"), (" */*", " *\\/\\*"), (" /**/", " /\\**\\/"),
    ("/ after the line's own *", " / after the line's own *"), ("text", " text"), ("", ""),
    (" /*\u{FE0F}\u{20E3}", " /\\*\u{FE0F}\u{20E3}"), (" */\u{301}", " *\\/\u{301}"),
    (" \u{301}a", " \u{301}a"),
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

  @Test func aServerWhoseOnePostTakingNothingIsSignedOutReadsItsBodyAsNothing() {
    let server = serverText(
      Schema(
        shared: [], knownValues: [], choices: [],
        methods: [method("Next", call: .signedOut(input: nil), answers: true)],
        errorBody: "Refused", documents: []), module: "API", schemaFolder: "Schema/", runtime: "")
    #expect(
      server.contains(
        """
              return try await Failed.answer("Next", .post, sent: verb, body) {
                (_: OneRPCWire.Nothing) throws(SignedOut.Failure) -> API.Next.Output in

        """),
      "the server's file is\n\(server)")
  }

  /// One shape whatever the schema holds: the runtime is the same text in every file.
  @Test func everyKotlinFileHoldsTheWholeRuntimeWhateverItsSchemaHolds() throws {
    let runtimes = try runtimesRead()
    let kotlin = kotlinText(
      Schema(
        shared: [], knownValues: [], choices: [], methods: [], errorBody: "Refused", documents: []),
      package: "app.api", visibility: .public, pathPrefix: "v1/", schemaFolder: "Schema/",
      runtimes: runtimes)
    #expect(
      kotlin.contains(
        runtimes.kotlinHead + "\n\npackage app.api\n\n" + runtimes.kotlin + "\n"),
      "the Kotlin file is\n\(kotlin)")
    #expect(kotlin.contains("OneRPCTimeSerializer"))
    #expect(kotlin.contains("OneRPCNothing"))
  }

  @Test func eachKotlinTransportSaysWhatItCarriesAsTheSwiftOneDoes() throws {
    let runtimes = try runtimesRead()
    func sentences(_ runtime: String, _ comment: String) -> Set<String> {
      let text = runtime.split(separator: "\n").map { $0.drop { $0 == " " } }
        .filter { $0.hasPrefix(comment) }.map { $0.dropFirst(comment.count).drop { $0 == " " } }
        .joined(separator: " ")
      return Set(
        text.split(separator: ". ").map(String.init).filter { $0.hasPrefix("Its requests are") })
    }
    let swift = sentences(runtimes.api, "///")
    #expect(
      swift.count == 2,
      "Sources/Runtime/API/Runtime.swift's transports say what they carry: \(swift)")
    #expect(
      sentences(runtimes.kotlin, "*") == swift,
      "Runtime.kt's transports say what they carry as Runtime.swift's do")
  }
}
