import Testing

@testable import OneRPC

private let file = "Schema/A.swift"

private func structures(in source: String) throws(Refusal) -> [Structure] {
  let probe =
    "enum Probe: SignedOut { struct Input { var a: A }; struct Output {} }\nstruct ProbeError: Error { var code: String }"
  return try schema(
    declarations(sources: [(file, source), ("Schema/Probe.swift", probe)], notUTF8: []),
    schemaFolder: "Schema/", released: nil
  ).shared.filter { $0.name != .shared("ProbeError") }
}

private func schema(_ source: String) throws(Refusal) -> Schema {
  try schema(
    declarations(sources: [(file, source)], notUTF8: []), schemaFolder: "Schema/", released: nil)
}

private let errorBody = "struct E: Error { var code: String }"

private let topRule =
  "the schema's top level holds import lines, schema structs, struct Name { var field: Type }, enums of known values, enum Name: String { case a, b }, enums of structs, enum Name { case a(Struct), b(Other) }, and methods, enum Name: SignedIn (or : SignedOut, or : Get)"

struct StructuresTests {
  @Test func aStructIsFoundOnceAndBeforeItsHolderHoweverItIsHeld() throws {
    let found = try structures(
      in:
        "struct A { var kids: [B]; var c: C; var rows: [[D]?] }\nstruct B { var c: C }\nstruct C {}\nstruct D {}"
    )
    #expect(found.map(\.name.own) == ["C", "B", "D", "A"])
  }

  @Test func aStructThatHoldsItselfThroughALaterFieldIsRefused() {
    let source = "struct A { var b: B; var next: A? }\nstruct B {}"
    #expect(
      throws: Refusal([
        Fault(
          "A holds A with no list between, and a Swift struct cannot hold itself; hold it in a list",
          at: SchemaPlace(file: file, line: 1))
      ])
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func aCycleIsNamedWithoutTheStructsThatLeadToIt() {
    let source = "struct X { var a: A? }\nstruct A { var all: [X]; var next: A? }"
    #expect(
      throws: Refusal([
        Fault(
          "A holds A with no list between, and a Swift struct cannot hold itself; hold it in a list",
          at: SchemaPlace(file: file, line: 2))
      ])
    ) {
      _ = try structures(in: source)
    }
  }

  /// Each is told at once: with the first mended, the second is no new refusal.
  @Test func twoCyclesThroughOneStructAreBothRefused() {
    let source = "struct A { var b: B?; var c: C? }\nstruct B { var a: A? }\nstruct C { var a: A? }"
    let rule = "with no list between, and a Swift struct cannot hold itself; hold it in a list"
    #expect(
      throws: Refusal([
        Fault("B holds A holds B \(rule)", at: SchemaPlace(file: file, line: 2)),
        Fault("C holds A holds C \(rule)", at: SchemaPlace(file: file, line: 3)),
      ])
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func everyFaultOfAStructIsRefusedByItsLine() {
    let source = "struct A {\n  var a: Int = 1\n  func f() {}\n}"
    #expect(
      throws: Refusal([
        Fault(
          "A has the function f; a schema struct holds fields (var name: Type) and a CodingKeys enum, nothing else; take it out",
          at: SchemaPlace(file: file, line: 3)),
        Fault(
          "A.a has an initial value; take it out: a missing key is never read as a value, and a field that may be left out is T?",
          at: SchemaPlace(file: file, line: 2)),
      ])
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func faultsAreToldByTheirFilesPathThenTheirLineAsANumberThenAsTheyWereFound() {
    let faults = [
      Fault("of the schema"), Fault("b", at: SchemaPlace(file: "B.swift", line: 2)),
      Fault("ten", at: SchemaPlace(file: "A.swift", line: 10)),
      Fault("nine", at: SchemaPlace(file: "A.swift", line: 9)),
      Fault("ten again", at: SchemaPlace(file: "A.swift", line: 10)),
    ]
    #expect(
      Refusal(faults).description
        == "OneRPC: A.swift:9: nine\nOneRPC: A.swift:10: ten\nOneRPC: A.swift:10: ten again\nOneRPC: B.swift:2: b\nOneRPC: of the schema"
    )
  }

  @Test(arguments: [2, 3])
  func everyOtherDeclarationOfANameIsNamedInItsRefusal(count: Int) {
    let source = Array(repeating: "struct A {}", count: count).joined(separator: "\n")
    let others = (2...count).map { "\(file):\($0)" }.joined(separator: " and at ")
    #expect(
      throws: Refusal([
        Fault(
          "the schema struct A is declared here and at \(others); take one out",
          at: SchemaPlace(file: file, line: 1)
        )
      ])
    ) {
      _ = try structures(in: source)
    }
  }

  @Test(arguments: [
    (##"#"a"b"#"##, #"a"b"#), (#""""#, ""), (#""a$b""#, "a$b"),
    ("\"\"\"\n  a\tb\n  \"\"\"", "a\tb"), ("#\"5\"\u{302}\"#", "5\"\u{302}"),
    ("\"5$\u{302}\"", "5$\u{302}"), ("#\"\u{600}\"\"#", "\u{600}\""),
    ("\"\"\"\n  a\t\u{302}\n  \"\"\"", "a\t\u{302}"),
  ])
  func aJSONNameThatIsEmptyOrHoldsAQuoteADollarSignOrATabIsRefused(raw: String, jsonName: String) {
    let source =
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey { case a = \(raw) }\n}"
    #expect(
      throws: Refusal([
        Fault(
          "A.a's JSON name \"\(jsonName)\" \(jsonName.isEmpty ? "is empty" : "holds a quote, a dollar sign or a tab"), and no schema can keep it; write another, and the key on the wire changes with it",
          at: SchemaPlace(file: file, line: 3))
      ])
    ) {
      _ = try structures(in: source)
    }
  }

  /// To Swift each is one Character with the mark after it, and to a compiler that reads the generated file it is not.
  @Test(arguments: [
    ("#\"5\"\u{302}\"#", "5\"\u{302}"), ("\"5$\u{302}\"", "5$\u{302}"),
    ("\"\"\"\n  5\t\u{302}\n  \"\"\"", "5\t\u{302}"),
  ])
  func aKnownValueThatHoldsAQuoteADollarSignOrATabUnderAMarkIsRefused(raw: String, value: String) {
    let source =
      "\(errorBody)\nenum P: Get { struct Output { var k: Kind } }\nenum Kind: String { case a = \(raw) }"
    #expect(
      throws: Refusal([
        Fault(
          "Kind.a has the wire value \"\(value)\", which holds a quote, a dollar sign or a tab; take the case out: a value with no case is read and kept all the same",
          at: SchemaPlace(file: file, line: 3))
      ])
    ) {
      _ = try schema(source)
    }
  }

  /// The generated files refuse a body with such a key or such a known value, and count as this does: U+00E9 is a letter,
  /// whose own mark is not counted, and U+0344 and U+0F73 are two marks each.
  @Test(arguments: [
    ("", "\u{301}", 30), ("\u{E9}", "\u{301}", 30), ("", "\u{344}", 15), ("", "\u{F73}", 15),
  ])
  func aJSONNameAndAKnownValueOf30MarksInARowAreTakenAndThoseOfMoreAreRefused(
    before: String, mark: String, most: Int
  ) throws {
    func source(_ count: Int) -> String {
      let run = before + String(repeating: mark, count: count)
      return """
        \(errorBody)
        enum P: Get { struct Output { var a: A } }
        struct A { var b: Kind; enum CodingKeys: String, CodingKey { case b = "\(run)" } }
        enum Kind: String { case a = "a\(run)" }
        """
    }
    _ = try schema(source(most))
    let tooMany = before + String(repeating: mark, count: most + 1)
    #expect(
      throws: Refusal([
        Fault(
          "A.b's JSON name \"\(tooMany)\" has more than 30 combining marks in a row, with which no body is read, and no schema can keep it; write another, and the key on the wire changes with it",
          at: SchemaPlace(file: file, line: 3)),
        Fault(
          "Kind.a has the wire value \"a\(tooMany)\", which has more than 30 combining marks in a row, with which no body is read; take the case out",
          at: SchemaPlace(file: file, line: 4)),
      ])
    ) {
      _ = try schema(source(most + 1))
    }
  }

  @Test func aKnownValueThatHoldsABackslashUnderAMarkIsRefused() {
    let raw = "#\"5\\\u{302}\"#"
    let source =
      "\(errorBody)\nenum P: Get { struct Output { var k: Kind } }\nenum Kind: String { case a = \(raw) }"
    #expect(
      throws: Refusal([
        Fault(
          "Kind.a has the raw value \(raw); write one string literal on one line with no backslash and no interpolation",
          at: SchemaPlace(file: file, line: 3))
      ])
    ) {
      _ = try schema(source)
    }
  }

  /// A type is written in the generated files as its declaration is, however the field spells it: to a compiler the
  /// two spellings are two names.
  @Test func aFieldsTypeIsWrittenAsItsDeclarationIs() throws {
    let source = """
      \(errorBody)
      enum P: Get { struct Output { var a: A\u{212A}; var b: B\u{212A}; var c: C\u{212A} } }
      struct AK {}
      enum BK: String { case a }
      enum CK { case a(A\u{212A}) }
      """
    let found = try schema(source)
    let fields = try #require(found.methods.first?.output).fields
    #expect(
      fields.map { Array("\($0.type)".utf8) }
        == [Wire.structure("AK"), .known("BK"), .choice("CK")].map {
          Array("\(FieldType(value: .wire($0), isOptional: false))".utf8)
        })
    #expect(found.choices.first?.cases.first.map { Array($0.structure.utf8) } == Array("AK".utf8))
  }

  @Test func aFaultOfAParseIsPlacedByItsColumnToo() {
    #expect(
      Fault("expected ']'", at: SchemaPlace(file: "A.swift", line: 1), column: 31).text
        == "A.swift:1:31: expected ']'")
  }

  @Test func aMethodDeclaredTwiceIsRefusedAndTheLaterOnesFieldsReachTheirStructs() {
    let source =
      "\(errorBody)\nenum P: Get { struct Output {} }\nenum P: Get { struct Output { var a: A } }\nstruct A {}"
    #expect(
      throws: Refusal([
        Fault(
          "the method P is declared here and at \(file):3; take one out",
          at: SchemaPlace(file: file, line: 2))
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test func twoStructsWrittenErrorAreRefused() {
    let source =
      "struct E: Error { var code: String }\nstruct F: Error { var code: String }\nenum P: Get { struct Output {} }"
    #expect(
      throws: Refusal([
        Fault(
          "E is written : Error here and another schema struct at \(file):2; the schema has one error body, so take : Error off one",
          at: SchemaPlace(file: file, line: 1))
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test(arguments: [
    ("struct E: Error {}", "code"),
    ("struct E: Error { var code: String?; var tries: [Int]? }", "code2"),
  ])
  func anErrorBodyWithNoFieldThatIsAlwaysThereIsRefused(body: String, field: String) {
    #expect(
      throws: Refusal([
        Fault(
          "E is the schema's error body and has no field that is always there; give it one, var \(field): String, so the {} of a proxy is not read as it",
          at: SchemaPlace(file: file, line: 1))
      ])
    ) {
      _ = try schema(body + "\nenum P: Get { struct Output {} }")
    }
  }

  @Test func aSchemaWithNoErrorBodyIsRefused() {
    #expect(
      throws: Refusal([
        Fault(
          "no error body is declared under Schema/; declare the one schema struct written : Error, which a response of another status than 200 holds: struct ErrorBody: Error { var code: String }"
        )
      ])
    ) {
      _ = try schema("enum P: Get { struct Output {} }")
    }
  }

  @Test func aStructNothingReachesIsNotRefusedBesideADeclarationWhoseFieldsAreUnread() {
    let source = "\(errorBody)\nenum P: Get { struct Output {} }\nstruct A {}\nclass C {}"
    #expect(
      throws: Refusal([
        Fault(
          "C is a class; \(topRule); write it as a schema struct, struct C { var field: Type }, or take it out",
          at: SchemaPlace(file: file, line: 4))
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test func aMethodNamedAsATypeTheGeneratedFilesUseIsRefused() {
    #expect(
      throws: Refusal([
        Fault(
          "a method is named API, a name the generated files use; give it another name; its name is its path, so the path changes with it",
          at: SchemaPlace(file: file, line: 2))
      ])
    ) {
      _ = try schema("\(errorBody)\nenum API: Get { struct Output {} }")
    }
  }

  @Test func aMethodNamedWithALetterOutsideASCIIIsRefused() {
    #expect(
      throws: Refusal([
        Fault(
          "a method is named Pé; write it in ASCII letters, digits and _; its name is its path, so the path changes with it",
          at: SchemaPlace(file: file, line: 2))
      ])
    ) {
      _ = try schema("\(errorBody)\nenum Pé: Get { struct Output {} }")
    }
  }

  @Test func aFieldDeclaredTwiceIsRefusedAtTheFirst() {
    let source =
      "\(errorBody)\nenum P: Get {\n  struct Output {\n    var a: Int\n    var a: Int\n  }\n}"
    #expect(
      throws: Refusal([
        Fault(
          "P.Output.a is declared here and at \(file):5; take one out",
          at: SchemaPlace(file: file, line: 4))
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test func twoFieldsOfOneJSONNameAreRefusedAtTheLatersCase() {
    let source = """
      \(errorBody)
      enum P: Get {
        struct Output {
          var a: Int
          var b: Int
          enum CodingKeys: String, CodingKey {
            case a = "x"
            case b = "x"
          }
        }
      }
      """
    #expect(
      throws: Refusal([
        Fault(
          "P.Output.a and P.Output.b have one JSON name, \"x\"; give one another raw value in CodingKeys",
          at: SchemaPlace(file: file, line: 8))
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test func aFieldOfAMethodsTypeIsRefused() {
    let source =
      "\(errorBody)\nenum P: Get { struct Output {} }\nenum Q: Get { struct Output { var p: P } }"
    #expect(
      throws: Refusal([
        Fault(
          "Q.Output.p has type P, a method or a method's own Input or Output, which no field holds; declare what two methods hold as a schema struct at the top level",
          at: SchemaPlace(file: file, line: 3))
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test func aCodingKeysCaseOfNoFieldIsRefused() {
    let source =
      "\(errorBody)\nenum P: Get {\n  struct Output {\n    var a: Int\n    enum CodingKeys: String, CodingKey { case a, b }\n  }\n}"
    #expect(
      throws: Refusal([
        Fault(
          "P.Output's CodingKeys has a case b, and P.Output has no field b; if a field was renamed from it, write case <the field\'s new name> = \"b\" in its place, else take the case out",
          at: SchemaPlace(file: file, line: 5))
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test func aGetThatDeclaresAnInputIsRefusedAtTheInput() {
    let source = "\(errorBody)\nenum P: Get {\n  struct Input {}\n  struct Output {}\n}"
    #expect(
      throws: Refusal([
        Fault(
          "P is a Get, which is sent with no body, and declares struct Input; take the Input out, or write enum P: SignedOut",
          at: SchemaPlace(file: file, line: 3))
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test func aMethodAndAStructOfOneNameAreRefused() {
    let source = "\(errorBody)\nstruct P {}\nenum P: Get { struct Output { var p: P } }"
    #expect(
      throws: Refusal([
        Fault(
          "P is a method here and a schema struct at \(file):2; the generated files hold both under one name, so give the schema struct another name, as the method's is its path",
          at: SchemaPlace(file: file, line: 3))
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test func aStructThatInheritsAnythingButErrorOrDocumentAloneIsRefused() {
    let source =
      "\(errorBody)\nstruct A: Codable {}\nenum P: Get { struct Output: Hashable { var a: A } }"
    let already = "as the generated type is Codable, Hashable and Sendable already"
    #expect(
      throws: Refusal([
        Fault(
          "A is written : Codable; write : Error alone on the error body, : Document alone on a document and nothing on another struct, \(already)",
          at: SchemaPlace(file: file, line: 2)),
        Fault(
          "P.Output is written : Hashable; take it out, a method's own Input and Output inherit nothing, \(already)",
          at: SchemaPlace(file: file, line: 3)),
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test(arguments: [
    ("`2fa`", "2fa"), ("`a b`", "a b"), ("😀", "😀"), ("a😀", "a😀"), ("x²", "x²"),
    ("cafe\u{301}", "cafe\u{301}"), ("`a\u{1FEF}`", "a\u{1FEF}"), ("`\u{302}a`", "\u{302}a"),
  ])
  func aFieldWhoseNameKotlinDoesNotTakeIsRefused(written: String, name: String) {
    #expect(
      throws: Refusal([
        Fault(
          "P.Output.\(name) is no name in Kotlin; begin it with a small letter, then letters, digits and _; write it var name, and its JSON name in CodingKeys (enum CodingKeys: String, CodingKey { case name = \"\(name)\" })",
          at: SchemaPlace(file: file, line: 2))
      ])
    ) {
      _ = try schema("\(errorBody)\nenum P: Get { struct Output { var \(written): String } }")
    }
  }

  @Test(arguments: [("struct", "", "a schema struct"), ("enum", ": String", "an enum")])
  func aTypeWhoseNameKotlinDoesNotTakeIsRefused(keyword: String, inherited: String, what: String) {
    let member = keyword == "struct" ? "var a: Int" : "case a"
    #expect(
      throws: Refusal([
        Fault(
          "\(what) is named N², which is no name in Kotlin; write it in letters, digits and _",
          at: SchemaPlace(file: file, line: 3))
      ])
    ) {
      _ = try schema(
        "\(errorBody)\nenum P: Get { struct Output { var n: N² } }\n\(keyword) N²\(inherited) { \(member) }"
      )
    }
  }

  @Test(arguments: ["größe", "a1", "a_b", "a_", "x٣"])
  func aFieldWhoseNameBothLanguagesTakeIsRead(name: String) throws {
    _ = try schema("\(errorBody)\nenum P: Get { struct Output { var \(name): String } }")
  }

  @Test func aFieldThatBeginsWithACapitalLetterIsRefused() {
    #expect(
      throws: Refusal([
        Fault(
          "P.Output.Name begins with a capital letter, as the types the generated files name do; begin it with a small letter; write it var name, and its JSON name in CodingKeys (enum CodingKeys: String, CodingKey { case name = \"Name\" })",
          at: SchemaPlace(file: file, line: 2))
      ])
    ) {
      _ = try schema("\(errorBody)\nenum P: Get { struct Output { var Name: String } }")
    }
  }

  /// To Swift the letter U+0D4E and the ? after it are one Character.
  @Test(arguments: ["A", "A\u{D4E}"])
  func anOptionalOfAnOptionalIsRefusedWithTheOptionalToWrite(type: String) {
    #expect(
      throws: Refusal([
        Fault(
          "P.Output.a has type \(type)??, an optional of an optional, which JSON cannot tell from an optional; write \(type)?",
          at: SchemaPlace(file: file, line: 3))
      ])
    ) {
      _ = try schema(
        "\(errorBody)\nstruct \(type) {}\nenum P: Get { struct Output { var a: \(type)?? } }")
    }
  }

  @Test func aListOfTimesIsRefused() {
    let source = "\(errorBody)\nenum P: Get { struct Output { var t: Date; var ts: [Date] } }"
    #expect(
      throws: Refusal([
        Fault(
          "P.Output.ts has type [Date], a list of times, which the apps cannot read; write a list of a schema struct that holds the Date",
          at: SchemaPlace(file: file, line: 2))
      ])
    ) {
      _ = try schema(source)
    }
  }

  @Test func aTopLevelEnumNamedCodingKeysWithCommentsIsNotToldItsCommentsAreStray() {
    let source = """
      \(errorBody)
      enum P: Get { struct Output { var c: CodingKeys } }
      /// The keys.
      enum CodingKeys: String {
        /// One key.
        case a
      }
      """
    #expect(
      throws: Refusal([
        Fault(
          "an enum is named CodingKeys, a name the generated files use; give it another name",
          at: SchemaPlace(file: file, line: 4))
      ])
    ) {
      _ = try schema(source)
    }
  }
}
