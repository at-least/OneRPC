import Testing

@testable import OneRPC

/// What the writers hold beyond the integration projects, whose files the integration test compares whole.
private func method(_ name: String, call: Method.Call, answers: Bool) -> Method {
  Method(
    name: name, call: call,
    output: answers
      ? Structure(
        name: .part(.output, of: name),
        fields: [Field(name: "id", isEscaped: false, jsonName: "id", type: .value(.string))])
      : nil)
}

private func swiftFile(fieldNamed name: String) -> String {
  let field = Field(name: name, isEscaped: true, jsonName: name, type: .value(.int))
  return swiftText(
    Schema(
      shared: [Structure(name: .shared("A"), fields: [field])], methods: [], errorBody: "Refused"),
    pathPrefix: "", schemaFolder: "Schema/")
}

struct WritersTests {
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
        shared: [], methods: [method("ListShelves", call: .get, answers: true)],
        errorBody: "Refused"), package: "app.api", pathPrefix: "", schemaFolder: "Schema/")
    #expect(!kotlin.contains("ApiNothing"), "the Kotlin file is\n\(kotlin)")
  }

  @Test func aServerWhoseOnePostTakingNothingIsSignedOutReadsItsBodyAsNothing() {
    let server = serverText(
      Schema(
        shared: [], methods: [method("Next", call: .signedOut(input: nil), answers: true)],
        errorBody: "Refused"), apiModule: "API", schemaFolder: "Schema/")
    #expect(
      server.contains("private struct APINothing: Decodable {}\n"),
      "the server's file is\n\(server)")
  }
}
