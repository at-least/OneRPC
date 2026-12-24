import Testing

@testable import OneRPC

private let topRule =
  "the schema's top level holds import lines, schema structs, struct Name { var field: Type }, enums of known values, enum Name: String { case a, b }, enums of structs, enum Name { case a(Struct), b(Other) }, and methods, enum Name: SignedIn (or : SignedOut, or : Get)"

struct DeclarationsTests {
  @Test func aStructDeclaredInsideAStructIsRefusedAndAFieldMayNameIt() {
    let source = "struct Outer {\n  var inner: Inner\n  struct Inner { var count: Int }\n}"
    let found = declarations(in: source, file: "A.swift")
    #expect(found.structs.map(\.name) == [.shared("Outer")])
    #expect(found.unread.map(\.name) == [.one("Inner")])
    #expect(found.unread.map(\.could) == [[.holdFields]])
    #expect(
      found.faults == [
        Fault(
          "Inner is declared inside Outer; declare it at the top level",
          at: SchemaPlace(file: "A.swift", line: 3))
      ])
  }

  @Test func anExtensionIsRefusedByTheTypeItExtendsAsItIsWrittenAndItsInsideIsNotRead() {
    let found = declarations(
      sources: [("A.swift", "\nextension Scope.Note { struct Note {} }")], notUTF8: [])
    #expect(found.faults == [])
    #expect(
      found.extensionFaults == [
        Fault(
          "the extension of Scope.Note is at the schema's top level, where nothing reads it; \(topRule); take it out",
          at: SchemaPlace(file: "A.swift", line: 2))
      ])
    #expect(found.structs.map(\.name) == [])
  }

  @Test func aFileThatDoesNotParseIsRefusedByItsFirstDiagnosticAndMayHoldAnything() {
    let found = declarations(
      in: "struct A { var a: [String: Int }\nstruct B { var b: [Int }", file: "A.swift")
    #expect(
      found.faults == [
        Fault(
          "expected ']' to end dictionary type", at: SchemaPlace(file: "A.swift", line: 1),
          column: 31)
      ])
    #expect(found.unread.map(\.name) == [.any])
    #expect(found.unread.map(\.could) == [[.beMethod, .beErrorBody, .holdFields]])
  }

  /// The parser offers the file and the line the directive names beside the file's own.
  @Test func aSourceLocationIsRefusedAndAFaultAfterItIsToldAtTheLineOfTheFileItself() {
    let directive = "#sourceLocation(file: \"Other.swift\", line: 90)"
    #expect(
      declarations(
        in: "\(directive)\nstruct A {\n  let a: Int\n}\n/** Of B. */\nstruct B {}", file: "A.swift"
      ).faults == [
        Fault(
          "the code `\(directive)` is at the schema's top level, where nothing reads it; \(topRule); take it out",
          at: SchemaPlace(file: "A.swift", line: 1)),
        Fault(
          "A.a is written with let; a field is written var a: Type",
          at: SchemaPlace(file: "A.swift", line: 3)),
        Fault(
          "a comment is written /** */; write each line of it with ///, or with // for a note the schema alone holds",
          at: SchemaPlace(file: "A.swift", line: 5)),
      ])
    #expect(
      declarations(in: "\(directive)\nstruct A { var a: [String: Int }", file: "A.swift").faults
        == [
          Fault(
            "expected ']' to end dictionary type", at: SchemaPlace(file: "A.swift", line: 2),
            column: 31)
        ])
  }

  @Test func aPropertyWithAGetterIsComputedWhateverObserverStandsBesideIt() {
    let source = "struct A { var a: Int { get { 1 } didSet {} } }"
    #expect(
      declarations(in: source, file: "A.swift").faults == [
        Fault(
          "A has the computed property a; a schema struct holds fields (var name: Type) and a CodingKeys enum, nothing else; take it out",
          at: SchemaPlace(file: "A.swift", line: 1))
      ])
  }

  @Test func aCodingKeysCaseBetweenBackticksIsNamedWithoutThem() throws {
    let source =
      "struct A {\n  var `default`: String\n  enum CodingKeys: String, CodingKey { case `default` = \"d\" }\n}"
    let declared = try #require(declarations(in: source, file: "A.swift").structs.first)
    #expect(declared.properties.map(\.name) == ["default"])
    #expect(declared.codingKeys?.map(\.name) == ["default"])
    #expect(declared.codingKeys?.map { try? $0.wireValue() } == ["d"])
  }

  @Test func aClassWrittenErrorIsRefusedAndCouldBeTheErrorBody() {
    let found = declarations(in: "class Failure: Error {}", file: "A.swift")
    #expect(
      found.faults == [
        Fault(
          "Failure is a class written : Error; the schema's error body is a struct, struct Failure: Error { var code: String }",
          at: SchemaPlace(file: "A.swift", line: 1))
      ])
    #expect(found.unread.map(\.could) == [[.holdFields, .beErrorBody]])
    #expect(found.lacks(.errorBody) == false)
  }

  @Test func aMethodDeclaredInsideAnEnumIsRefusedAndCouldBeAMethod() {
    let found = declarations(in: "enum Scope {\n  enum Put: SignedIn {}\n}", file: "A.swift")
    #expect(found.unread.map(\.name) == [.one("Scope"), .one("Put")])
    #expect(found.unread.map(\.could) == [[], [.holdFields, .beMethod]])
    #expect(found.lacks(.method) == false)
  }

  @Test func aMethodWrittenWithTwoMarkersIsReadWithNoMarkerAndRefused() {
    let source = "enum Put: SignedIn, SignedOut { struct Input {}; struct Output {} }"
    let found = declarations(in: source, file: "A.swift")
    #expect(found.methods.map(\.marker) == [nil])
    #expect(
      found.faults == [
        Fault(
          "Put is written enum Put: SignedIn, SignedOut; a method says who calls it, enum Put: SignedIn (or : SignedOut, or : Get)",
          at: SchemaPlace(file: "A.swift", line: 1))
      ])
  }

  @Test func aMethodThatDeclaresItsInputTwiceIsRefusedAtTheFirst() {
    let source = "enum Put: SignedIn {\n  struct Input {}\n  struct Input {}\n  struct Output {}\n}"
    #expect(
      declarations(in: source, file: "A.swift").faults == [
        Fault(
          "Put declares struct Input here and at A.swift:3; take one out",
          at: SchemaPlace(file: "A.swift", line: 2))
      ])
  }

  @Test func anEnumOfStringsAloneIsReadWithItsCasesAsTheyAreWritten() throws {
    let source =
      "/// Of K.\nenum K: String {\n  /// Of both.\n  case a, `in` = \"x y\"\n  case b = \"\\(1)\"\n}"
    let found = declarations(in: source, file: "A.swift")
    #expect(found.faults == [])
    let declared = try #require(found.structs.first)
    #expect(declared.name == .shared("K"))
    #expect(declared.comment == [" Of K."])
    guard case .knownValues(let cases) = declared.kind else {
      Issue.record("\(source) is read as \(declared.kind), and is to be .knownValues")
      return
    }
    #expect(cases.map(\.name) == ["a", "in", "b"])
    #expect(cases.map(\.isEscaped) == [false, true, false])
    #expect(cases.map { try? $0.wireValue() } == ["a", "x y", nil])
    #expect(cases.map(\.comment) == [[" Of both."], [" Of both."], []])
    #expect(cases.map(\.place.line) == [4, 4, 5])
  }

  @Test func anEnumOfKnownValuesThatIsRefusedIsDeclaredAllTheSame() {
    for source in [
      "enum K: String { var a: Int }", "enum K: Int { case a }", "struct A { enum K {} }",
    ] {
      let found = declarations(in: source, file: "A.swift")
      #expect(found.faults.count == 1, "\(source)")
      #expect(found.lacks(.structure("K")) == false, "\(source)")
      #expect(found.lacks(.holder), "\(source)")
    }
  }

  @Test func anEnumWithAStructInACaseThatIsRefusedMayHoldItAllTheSame() {
    for source in [
      "enum K: String { case a(A) }", "enum K: Int { case a(A) }",
      "struct B { enum K { case a(A) } }",
    ] {
      let found = declarations(in: source, file: "A.swift")
      #expect(found.faults.count == 1, "\(source)")
      #expect(found.lacks(.structure("K")) == false, "\(source)")
      #expect(found.lacks(.holder) == false, "\(source)")
    }
  }

  @Test func aCodingKeysEnumOfNoStringRawValuesIsRefusedAndItsCasesAreNotRead() throws {
    let source = "struct A {\n  var a: Int\n  enum CodingKeys: CodingKey { case a }\n}"
    let found = declarations(in: source, file: "A.swift")
    #expect(
      found.faults == [
        Fault(
          "A's CodingKeys is not an enum of String raw values; write enum CodingKeys: String, CodingKey in its place, each case written case name, or case name = \"json_name\" where its stringValue is another string than its name; a case with a number, case a = 1, is written case a, as its JSON name is a",
          at: SchemaPlace(file: "A.swift", line: 3))
      ])
    let declared = try #require(found.structs.first)
    #expect(declared.codingKeys == nil)
  }

  @Test(arguments: [#""a\u{62}""#, #""a\(1)""#, "1", "#\"5\\\u{302}\"#"])
  func aCodingKeysRawValueThatIsNoPlainStringHasNoJSONName(raw: String) throws {
    let source =
      "struct A {\n  var a: Int\n  enum CodingKeys: String, CodingKey { case a = \(raw) }\n}"
    let declared = try #require(declarations(in: source, file: "A.swift").structs.first)
    #expect(declared.codingKeys?.map { try? $0.wireValue() } == [nil])
    #expect(declared.codingKeys?.map(\.rawValue) == [.other(written: raw)])
  }

  @Test(arguments: [
    ("struct E: Error {}", Inheritance.errorBody),
    ("struct E: Error, Codable {}", .other(["Error", "Codable"])),
    ("struct E: Swift.Error {}", .other(["Swift.Error"])), ("struct E {}", .nothing),
    ("struct E: Document {}", .document),
    ("struct E: Document, Error {}", .other(["Document", "Error"])),
  ])
  func aStructIsTheErrorBodyOrADocumentWhenItInheritsThatAlone(source: String, want: Inheritance) {
    #expect(declarations(in: source, file: "A.swift").structs.map(\.inheritance) == [want])
  }

  @Test(arguments: [
    "struct E: Error {}", "struct E: Error, Codable {}", "struct E: Swift.Error {}",
    "struct E: Module\u{D4E}.Error {}",
  ])
  func aStructThatInheritsErrorInAnyWayIsNoLackOfAnErrorBody(source: String) {
    #expect(declarations(in: source, file: "A.swift").lacks(.errorBody) == false)
  }

  @Test func aFileThatIsNotReadMayDeclareAnyStruct() {
    let found = unreadable(
      "A.swift",
      Fault("the file is not UTF-8 text", at: SchemaPlace(file: "A.swift", line: 1)))
    #expect(found.lacks(.structure("Note")) == false)
    #expect(Declarations().lacks(.structure("Note")) == true)
  }
}
