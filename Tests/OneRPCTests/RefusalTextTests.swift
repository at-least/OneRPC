import Foundation
import SwiftParser
import SwiftSyntax
import Testing

@testable import OneRPC

/// A schema with a fault, and the same schema once what its refusal says to write is written.
private struct Told: Sendable, CustomTestStringConvertible {
  let schema: String
  /// A part of each refusal, in their order. What it gives to write stands between ⟦ and ⟧.
  let refusals: [String]
  /// The schema that follows them: ⟦0⟧ stands for the first text they give to write, ⟦1⟧ for the next.
  let followed: String
  /// What the first schema has on the wire, as a release records it: the names and the values its Swift gives.
  let wire: [String]
  /// What the refusals say to add to that.
  let added: [String]

  init(
    _ schema: String, _ refusals: [String], _ followed: String, wire: [String],
    added: [String] = []
  ) {
    self.schema = schema
    self.refusals = refusals
    self.followed = followed
    self.wire = wire
    self.added = added
  }

  var testDescription: String { schema }

  /// The texts to write, each with a type and a struct of the schema where it names none.
  var texts: [String] {
    refusals.flatMap { $0.split(separator: "⟦", omittingEmptySubsequences: false).dropFirst() }
      .map { String($0.prefix { $0 != "⟧" }) }
      .map {
        $0.replacing(": Type", with: ": String").replacing("(Struct)", with: "(Held)")
          .replacing("(Other)", with: "(Held)")
          .replacing("{ … }", with: "{}")
      }
  }

  var schemaThatFollows: String {
    texts.enumerated().reduce(followed) {
      $0.replacing("⟦\($1.offset)⟧", with: $1.element)
    }
  }
}

private func unmarked(_ text: String) -> String {
  text.filter { !"⟦⟧".contains($0) }
}

private func config() -> Config {
  Config(
    version: "v1", module: "API", kotlin: Kotlin(sourceRoot: "android/", package: "app.api"),
    typeScript: TypeScript(folder: "web/"), server: Server(sourceRoot: "Sources/"))
}

/// The wire of a schema as a release records it, a line for each name; with no line of what holding(_:) adds.
private func wire(of schema: String) throws -> [String] {
  let root = FileManager.default.temporaryDirectory.appending(path: "OneRPC-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: root) }
  let folder = root.appending(path: "Schema/v1/")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  try Data(schema.utf8).write(to: folder.appending(path: "A.swift"))
  _ = try generate(config(), root: root)
  return try record(of: checked(config()), root: root).text.split(separator: "\n").map(String.init)
    .filter { !$0.hasPrefix("//") && !$0.hasPrefix("pathPrefix") && !$0.hasPrefix("Reach") }
}

private func refusals(of schema: String) -> [String] {
  do {
    _ = try wire(of: schema)
    return []
  } catch {
    return "\(error)".split(separator: "\n").map(String.init)
  }
}

/// What a schema needs beside a declaration under test: a method that holds each of these types, and an error body.
private func holding(_ types: String...) -> String {
  let fields = types.enumerated().map { "var r\($0): [\($1)]" }.joined(separator: "; ")
  return
    "\nenum Reach: SignedOut { struct Input { \(fields) }; struct Output {} }\nstruct ReachError: Error { var code: String }"
}

private let keys = "enum CodingKeys: String, CodingKey"

private let fieldNames: [Told] = [
  Told(
    "struct A { var URL: String; \(keys) { case URL = \"link\" } }" + holding("A"),
    [
      "A.URL begins with a capital letter, as the types the generated files name do; begin it with a small letter, ⟦var uRL⟧, and write its JSON name in CodingKeys (⟦case uRL = \"link\"⟧), in place of its case there"
    ],
    "struct A { ⟦0⟧: String; \(keys) { ⟦1⟧ } }" + holding("A"),
    wire: ["A: struct", "A.link: String"]),
  Told(
    "struct A { var URL: String; var b: Int?; \(keys) { case b, URL } }" + holding("A"),
    [
      "small letter, ⟦var uRL⟧, and write its JSON name in CodingKeys (⟦case uRL = \"URL\"⟧), in place"
    ],
    "struct A { ⟦0⟧: String; var b: Int?; \(keys) { case b; ⟦1⟧ } }" + holding("A"),
    wire: ["A: struct", "A.URL: String", "A.b: Int?"]),
  Told(
    "struct A { var b: Int; var URL: String; var `in`: Int }" + holding("A"),
    [
      "small letter, ⟦var uRL⟧, and write its JSON name in CodingKeys (⟦\(keys) { case b, uRL = \"URL\", `in` }⟧)"
    ],
    "struct A { var b: Int; ⟦0⟧: String; var `in`: Int; ⟦1⟧ }" + holding("A"),
    wire: ["A: struct", "A.URL: String", "A.b: Int", "A.in: Int"]),
  // several at once: each refusal gives the one enum, and no two fields one name
  Told(
    "struct A { var _a: Int; var name: Int; var _b: Int; var Default: Int; var toString: Int }"
      + holding("A"),
    [
      "A._a begins with _, as the names JavaScript and OneRPC keep for members of their own do; begin it with a small letter, ⟦var name2⟧, and write its JSON name in CodingKeys (⟦\(keys) { case name2 = \"_a\", name, name3 = \"_b\", `default` = \"Default\", name4 = \"toString\" }⟧)",
      "⟦var name3⟧, and write its JSON name in CodingKeys (\(keys) { case name2 = \"_a\", name, name3 = \"_b\", `default` = \"Default\", name4 = \"toString\" })",
      "⟦var `default`⟧, and write its JSON name in CodingKeys (\(keys) { case name2 = \"_a\", name, name3 = \"_b\", `default` = \"Default\", name4 = \"toString\" })",
      "A.toString is a property; every JavaScript object has a toString of its own, so give it another name, ⟦var name4⟧, and write its JSON name in CodingKeys (\(keys) { case name2 = \"_a\", name, name3 = \"_b\", `default` = \"Default\", name4 = \"toString\" })",
    ],
    "struct A { ⟦0⟧: Int; var name: Int; ⟦2⟧: Int; ⟦3⟧: Int; ⟦4⟧: Int; ⟦1⟧ }" + holding("A"),
    wire: [
      "A: struct", "A.Default: Int", "A._a: Int", "A._b: Int", "A.name: Int", "A.toString: Int",
    ]),
  Told(
    "struct A { var title: Int; var Title: Int; \(keys) { case title, Title = \"T\" } }"
      + holding("A"),
    ["⟦var name⟧, and write its JSON name in CodingKeys (⟦case name = \"T\"⟧)"],
    "struct A { var title: Int; ⟦0⟧: Int; \(keys) { case title; ⟦1⟧ } }" + holding("A"),
    wire: ["A: struct", "A.T: Int", "A.title: Int"]),
  Told(
    "struct A { var `2fa`: Bool }" + holding("A"),
    [
      "A.2fa is no name in Kotlin; begin it with a small letter, then letters, digits and _, ⟦var name⟧, and write its JSON name in CodingKeys (⟦\(keys) { case name = \"2fa\" }⟧)"
    ],
    "struct A { ⟦0⟧: Bool; ⟦1⟧ }" + holding("A"), wire: ["A: struct", "A.2fa: Bool"]),
  Told(
    "struct A { var hashValue: Int; \(keys) { case hashValue = \"hash\" } }" + holding("A"),
    [
      "A.hashValue is a property; the generated type is Hashable, which has a hashValue of its own, so give it another name, ⟦var name⟧, and write its JSON name in CodingKeys (⟦case name = \"hash\"⟧), in place of its case there"
    ],
    "struct A { ⟦0⟧: Int; \(keys) { ⟦1⟧ } }" + holding("A"), wire: ["A: struct", "A.hash: Int"]),
  Told(
    "struct A { var `self`: Int }" + holding("A"),
    [
      "A.self is a property; Swift reads a value's .self as the value, so give it another name, ⟦var name⟧, and write its JSON name in CodingKeys (⟦\(keys) { case name = \"self\" }⟧)"
    ],
    "struct A { ⟦0⟧: Int; ⟦1⟧ }" + holding("A"), wire: ["A: struct", "A.self: Int"]),
  Told(
    "struct A: Document { var id: Int; var json: Int }" + holding("A"),
    [
      "A.json is a property; the generated document has a function json() of its own, so give it another name, ⟦var name⟧, and write its JSON name in CodingKeys (⟦\(keys) { case id, name = \"json\" }⟧)"
    ],
    "struct A: Document { var id: Int; ⟦0⟧: Int; ⟦1⟧ }" + holding("A"),
    wire: ["A: Document", "A.id: Int", "A.json: Int"]),
  Told(
    "struct A { var URL: Int; var b: Int; \(keys) { case b } }" + holding("A"),
    [
      "⟦var uRL⟧, and write its JSON name in CodingKeys (⟦case uRL = \"URL\"⟧)",
      "A.URL has no case in A's CodingKeys, so it is not on the wire; give it a case",
    ],
    "struct A { ⟦0⟧: Int; var b: Int; \(keys) { case b; ⟦1⟧ } }" + holding("A"),
    wire: ["A: struct", "A.URL: Int", "A.b: Int"]),
  Told(
    "struct A { var URL: Int; enum CodingKeys: CodingKey { case URL } }" + holding("A"),
    [
      "CodingKeys is not an enum of String raw values; write \(keys), each case written",
      "⟦var uRL⟧, and write its JSON name in CodingKeys (⟦\(keys) { case uRL = \"URL\" }⟧)",
    ],
    "struct A { ⟦0⟧: Int; ⟦1⟧ }" + holding("A"), wire: ["A: struct", "A.URL: Int"]),
]

private let twoFaults: [Told] = [
  Told(
    "struct A: Document { var Id: Int? }" + holding(),
    [
      "A is a document and has no field that is always there; give it one, ⟦var name: String⟧, with ⟦case name⟧ in its CodingKeys, so",
      "⟦var id⟧, and write its JSON name in CodingKeys (⟦\(keys) { case id = \"Id\"⟧ })",
    ],
    "struct A: Document { ⟦2⟧: Int?; ⟦0⟧; ⟦3⟧; ⟦1⟧ } }" + holding(),
    wire: ["A: Document", "A.Id: Int?"], added: ["A.name: String"]),
  Told(
    "struct A { @X var URL: String; let _b: String; var toString }" + holding("A"),
    [
      "A._b is written with let; a field is written var …: Type",
      "⟦var uRL⟧, and write its JSON name in CodingKeys (⟦\(keys) { case uRL = \"URL\", name = \"_b\", name2 = \"toString\" }⟧)",
      "A.URL has the attribute @X; a field is written var …⟦: Type⟧ alone",
      "⟦var name⟧, and write its JSON name in CodingKeys",
      "⟦var name2⟧, and write its JSON name in CodingKeys",
      "A.toString has no type written after its own name; write it (var …⟦: Int⟧)",
    ],
    "struct A { ⟦0⟧⟦2⟧; ⟦3⟧⟦2⟧; ⟦4⟧⟦5⟧; ⟦1⟧ }" + holding("A"),
    wire: ["A: struct", "A.URL: String", "A._b: String", "A.toString: Int"]),
  Told(
    "struct A { var json: Int? }" + holding(),
    [
      "write it ⟦struct A: Document⟧, with its json under another name, ⟦var name⟧, and write its JSON name in CodingKeys (⟦\(keys) { case name = \"json\"⟧ }), and with a field that is always there, ⟦var id: String⟧, with ⟦case id⟧ in its CodingKeys, if it is a JSON document of its own, or"
    ],
    "⟦0⟧ { ⟦1⟧: Int?; ⟦3⟧; ⟦2⟧; ⟦4⟧ } }" + holding(),
    wire: ["A: Document", "A.json: Int?"], added: ["A.id: String"]),
]

private let codingKeys: [Told] = [
  // the raw value of a case that has a number is its name in Swift too
  Told(
    "struct A { var name: Int; enum CodingKeys: Int, CodingKey { case name = 1 } }" + holding("A"),
    [
      "A's CodingKeys is not an enum of String raw values; write ⟦\(keys)⟧, each case written ⟦case name⟧ or"
    ],
    "struct A { var name: Int; ⟦0⟧ { ⟦1⟧ } }" + holding("A"), wire: ["A: struct", "A.name: Int"]),
  Told(
    "struct A { var a: Int; typealias CodingKeys = Keys }" + holding("A"),
    ["A names its CodingKeys by a typealias; declare ⟦\(keys)⟧ in the struct"],
    "struct A { var a: Int; ⟦0⟧ { case a = \"key\" } }" + holding("A"),
    wire: ["A: struct", "A.key: Int"]),
  Told(
    "struct A { var name: Int; \(keys) { case name(Int) } }" + holding("A"),
    ["associated value; a CodingKeys enum holds cases alone, each written ⟦case name⟧ or"],
    "struct A { var name: Int; \(keys) { ⟦0⟧ } }" + holding("A"),
    wire: ["A: struct", "A.name: Int"]),
  Told(
    "struct A { var name: Int; \(keys) { case name = \"json_name\"; func f() {} } }" + holding("A"),
    ["holds cases alone, each written case name or ⟦case name = \"json_name\"⟧"],
    "struct A { var name: Int; \(keys) { ⟦0⟧ } }" + holding("A"),
    wire: ["A: struct", "A.json_name: Int"]),
  Told(
    "struct A { var a: Int; \(keys) { case a, `in` = \"b\" } }" + holding("A"),
    ["A has no field in; take the case out or declare ⟦var `in`: Type⟧"],
    "struct A { var a: Int; ⟦0⟧; \(keys) { case a, `in` = \"b\" } }" + holding("A"),
    wire: ["A: struct", "A.a: Int"],
    added: ["A.b: String"]),
]

private let fields: [Told] = [
  Told(
    "struct A { var a: Swift.String }" + holding("A"),
    ["A.a has type Swift.String, which the apps cannot read; a field's type is ⟦String⟧, Bool"],
    "struct A { var a: ⟦0⟧ }" + holding("A"), wire: ["A: struct", "A.a: String"]),
  Told(
    "struct A { @X var `in`: String }" + holding("A"),
    ["A.in has the attribute @X; a field is written ⟦var `in`: Type⟧ alone"],
    "struct A { ⟦0⟧ }" + holding("A"), wire: ["A: struct", "A.in: String"]),
  Told(
    "struct A { var `in` }" + holding("A"),
    ["A.in has no type written after its own name; write it (⟦var `in`: Int⟧)"],
    "struct A { ⟦0⟧ }" + holding("A"), wire: ["A: struct", "A.in: Int"]),
  Told(
    "struct A { var `in`: String { didSet {} } }" + holding("A"),
    ["A.in has an observer, which the generated type would not have; write ⟦var `in`: Type⟧ alone"],
    "struct A { ⟦0⟧ }" + holding("A"), wire: ["A: struct", "A.in: String"]),
  Told(
    "struct A { private var `in`: String }" + holding("A"),
    ["A.in is written with private; a field is written ⟦var `in`: Type⟧, and"],
    "struct A { ⟦0⟧ }" + holding("A"), wire: ["A: struct", "A.in: String"]),
  Told(
    "struct A { let `in`: String }" + holding("A"),
    ["A.in is written with let; a field is written ⟦var `in`: Type⟧"],
    "struct A { ⟦0⟧ }" + holding("A"), wire: ["A: struct", "A.in: String"]),
  Told(
    "struct A { var rows: [[Int]??]? }" + holding("A"),
    ["which JSON cannot tell from an optional; write ⟦[[Int]?]?⟧"],
    "struct A { var rows: ⟦0⟧ }" + holding("A"), wire: ["A: struct", "A.rows: [[Int]?]?"]),
  Told(
    "struct A { var a: Float }" + holding("A"),
    [
      "A.a has type Float, and no schema struct or enum Float is declared; a field's type is String, Bool, Int, Int64, ⟦Double⟧, Date, T?, [T], a schema struct, an enum of known values, enum Name: String { case a, b }, or an enum of structs, enum Name { case a(Struct), b(Other) }"
    ],
    "struct A { var a: ⟦0⟧ }" + holding("A"), wire: ["A: struct", "A.a: Double"]),
  Told(
    "struct A { var a: Int; func f() {} }" + holding("A"),
    ["a schema struct holds fields (⟦var name: Type⟧) and a CodingKeys enum, nothing else"],
    "struct A { var a: Int; ⟦0⟧ }" + holding("A"),
    wire: ["A: struct", "A.a: Int"],
    added: ["A.name: String"]),
  Told(
    "/** What it is. */\nstruct A { var a: Int }" + holding("A"),
    ["write each line of it with ⟦///⟧, or with // for"],
    "⟦0⟧ What it is.\nstruct A { var a: Int }" + holding("A"), wire: ["A: struct", "A.a: Int"]),
  Told(
    "/// What it is.\n\nstruct A { var a: Int }" + holding("A"),
    ["so no generated file holds it; write it on the lines right above one, with no blank line"],
    "/// What it is.\nstruct A { var a: Int }" + holding("A"), wire: ["A: struct", "A.a: Int"]),
]

private let knownValues: [Told] = [
  Told(
    "enum Kind: String { case Default, `2fa`, known, none = \"no one\", name }" + holding("Kind"),
    [
      "Kind.Default is no name of a constant in both languages; begin it with a small letter a to z, then ASCII letters, digits and _, and write its wire value beside it (⟦case `default` = \"Default\"⟧)",
      "Kind.2fa is no name of a constant in both languages; begin it with a small letter a to z, then ASCII letters, digits and _, and write its wire value beside it (⟦case name2 = \"2fa\"⟧)",
      "Kind.known is a case; the generated type has a list known of its own, so give it another name and write its wire value beside it (⟦case name3 = \"known\"⟧)",
      "Kind.none is a case; Swift reads .none of an optional field as the optional's own, so give it another name and write its wire value beside it (⟦case name4 = \"no one\"⟧)",
    ],
    "enum Kind: String { ⟦0⟧; ⟦1⟧; ⟦2⟧; ⟦3⟧; case name }" + holding("Kind"),
    wire: [
      "Kind: String", "Kind.2fa: known value", "Kind.Default: known value",
      "Kind.known: known value", "Kind.name: known value", "Kind.no one: known value",
    ]),
  Told(
    "enum Kind: String {}" + holding("Kind"),
    ["for each value known today, ⟦case name⟧ or ⟦case name = \"wire_value\"⟧, or write"],
    "enum Kind: String { ⟦0⟧ }" + holding("Kind"), wire: ["Kind: String"],
    added: ["Kind.name: known value"]),
  Told(
    "enum Kind: String { case b, a = \"\" }" + holding("Kind"),
    [
      "Kind.a has the wire value \"\", which is no value; take the case out, and write a field that may have none as ⟦Kind?⟧"
    ],
    "enum Kind: String { case b }" + holding("⟦0⟧"), wire: ["Kind: String", "Kind.b: known value"]),
  Told(
    "enum Kind: String { case name(Int) }" + holding("Kind"),
    ["known values hold none, ⟦enum Kind: String { case a, b }⟧, and an enum of structs"],
    "⟦0⟧" + holding("Kind"),
    wire: ["Kind: String"],
    added: ["Kind.a: known value", "Kind.b: known value"]),
  Told(
    "enum Kind: String { case a(Held), b(Held) }\nstruct Held {}" + holding("Kind"),
    [
      "and an enum of structs is written with no : String, ⟦enum Kind { case a(Struct), b(Other) }⟧"
    ],
    "⟦0⟧\nstruct Held {}" + holding("Kind"),
    wire: ["Held: struct", "Kind: enum", "Kind.a: Held", "Kind.b: Held"]),
  Told(
    "enum Kind: String { case name; func f() {} }" + holding("Kind"),
    ["an enum of known values holds cases alone, each written ⟦case name⟧ or"],
    "enum Kind: String { ⟦0⟧ }" + holding("Kind"), wire: ["Kind: String", "Kind.name: known value"]),
  Told(
    "public enum Kind: String { case a, b }" + holding("Kind"),
    ["an enum of known values is written ⟦enum Kind: String { case a, b }⟧ alone"],
    "⟦0⟧" + holding("Kind"),
    wire: ["Kind: String", "Kind.a: known value", "Kind.b: known value"]),
]

private let choices: [Told] = [
  Told(
    "enum Either { case a(Held), `in` }\nstruct Held {}" + holding("Either"),
    ["Either.in holds nothing; each case holds one schema struct, ⟦case `in`(Struct)⟧, one with"],
    "enum Either { case a(Held); ⟦0⟧ }\nstruct Held {}" + holding("Either"),
    wire: ["Either: enum", "Either.a: Held", "Either.in: Held", "Held: struct"]),
  Told(
    "enum Either { case a(Held, Held) }\nstruct Held {}" + holding("Either"),
    ["holds 2 values; hold them in the fields of one schema struct, ⟦case a(Struct)⟧"],
    "enum Either { ⟦0⟧ }\nstruct Held {}" + holding("Either"),
    wire: ["Either: enum", "Either.a: Held", "Held: struct"]),
  Told(
    "enum Either { case a(of: Held) }\nstruct Held {}" + holding("Either"),
    ["Either.a is written with more than its struct's type; write ⟦case a(Held)⟧ alone"],
    "enum Either { ⟦0⟧ }\nstruct Held {}" + holding("Either"),
    wire: ["Either: enum", "Either.a: Held", "Held: struct"]),
  Told(
    "enum Either { case a([Held]) }\nstruct Held {}" + holding("Either"),
    [
      "Either.a holds [Held], which is no schema struct; hold it in a field of one, ⟦case a(Struct)⟧"
    ],
    "enum Either { ⟦0⟧ }\nstruct Held {}" + holding("Either"),
    wire: ["Either: enum", "Either.a: Held", "Held: struct"]),
  Told(
    "enum Either { case a(Kind) }\nstruct Held {}\nenum Kind: String { case k }"
      + holding("Either", "Held"),
    [
      "Either.a holds Kind, which is an enum; hold it in a field of a schema struct, ⟦case a(Struct)⟧"
    ],
    "enum Either { ⟦0⟧ }\nstruct Held { var kind: Kind }\nenum Kind: String { case k }"
      + holding("Either"),
    wire: [
      "Either: enum", "Either.a: Held", "Held: struct", "Kind: String", "Kind.k: known value",
    ],
    added: ["Held.kind: Kind"]),
  Told(
    "enum Either { case a(B) }" + holding("Either"),
    ["and no schema struct B is declared; declare ⟦struct B { var field: Type }⟧"],
    "enum Either { case a(B) }\n⟦0⟧" + holding("Either"),
    wire: ["Either: enum", "Either.a: B"],
    added: ["B: struct", "B.field: String"]),
  Told(
    "enum Either { case a(Long) }" + holding("Either"),
    [
      "Either.a holds Long, and no schema struct Long is declared; declare ⟦struct Name { var field: Type }⟧, by a name of its own, and hold it, ⟦case a(Name)⟧"
    ],
    "enum Either { ⟦1⟧ }\n⟦0⟧" + holding("Either"),
    wire: ["Either: enum", "Either.a: Name"],
    added: ["Name: struct", "Name.field: String"]),
  Told(
    "enum Either { indirect case name(Held) }\nstruct Held {}" + holding("Either"),
    ["an enum of structs holds cases alone, each written ⟦case name(Struct)⟧"],
    "enum Either { ⟦0⟧ }\nstruct Held {}" + holding("Either"),
    wire: ["Either: enum", "Either.name: Held", "Held: struct"]),
  Told(
    "indirect enum Either { case a(Held), b(Held) }\nstruct Held {}" + holding("Either"),
    ["an enum of structs is written ⟦enum Either { case a(Struct), b(Other) }⟧ alone"],
    "⟦0⟧\nstruct Held {}" + holding("Either"),
    wire: ["Either: enum", "Either.a: Held", "Either.b: Held", "Held: struct"]),
]

private let typeNames: [Told] = [
  Told(
    "struct note { var a: Int }" + holding("note"),
    ["a schema struct is named note; begin its name with a capital letter A to Z, ⟦Note⟧"],
    "struct ⟦0⟧ { var a: Int }" + holding("⟦0⟧"), wire: ["Note: struct", "Note.a: Int"]),
  Told(
    "struct `Note` { var a: Int }" + holding("`Note`"),
    [
      "a schema struct is named `Note`, and Note is no word Swift reserves; write it with no backticks, ⟦Note⟧, wherever the schema names it"
    ],
    "struct ⟦0⟧ { var a: Int }" + holding("⟦0⟧"), wire: ["Note: struct", "Note.a: Int"]),
  Told(
    "struct `note` { var a: Int }" + holding("`note`"),
    ["a schema struct is named note; begin its name with a capital letter A to Z, ⟦Note⟧"],
    "struct ⟦0⟧ { var a: Int }" + holding("⟦0⟧"), wire: ["Note: struct", "Note.a: Int"]),
  Told(
    "struct `Note` { var a: Int }" + holding("Note"),
    [
      "a schema struct is named `Note`, and Note is no word Swift reserves; write it with no backticks, ⟦Note⟧"
    ],
    "struct ⟦0⟧ { var a: Int }" + holding("Note"), wire: ["Note: struct", "Note.a: Int"]),
  Told(
    "struct `Note`: Document { var a: Int }\nstruct `Other` { var a: Int }" + holding("Other"),
    ["with no backticks, ⟦Note⟧, wherever", "with no backticks, ⟦Other⟧, wherever"],
    "struct ⟦0⟧: Document { var a: Int }\nstruct ⟦1⟧ { var a: Int }" + holding("Other"),
    wire: ["Note: Document", "Note.a: Int", "Other: struct", "Other.a: Int"]),
  Told(
    "struct Note { var a: Int }" + holding("`Note`"),
    [
      "Reach.Input.r0 has type [`Note`], and Note is declared with no backticks; write it with none, ⟦Note⟧"
    ],
    "struct Note { var a: Int }" + holding("⟦0⟧"), wire: ["Note: struct", "Note.a: Int"]),
  Told(
    "enum Either { case a(`Note`) }\nstruct Note { var a: Int }" + holding("Either"),
    ["Either.a holds `Note`, and Note is declared with no backticks; write it with none, ⟦Note⟧"],
    "enum Either { case a(⟦0⟧) }\nstruct Note { var a: Int }" + holding("Either"),
    wire: ["Either: enum", "Either.a: Note", "Note: struct", "Note.a: Int"]),
  Told(
    "enum `Put`: SignedIn { struct Input {}; struct Output {} }" + holding(),
    [
      "a method is named `Put`, and Put is no word Swift reserves; write it with no backticks, ⟦Put⟧"
    ],
    "enum ⟦0⟧: SignedIn { struct Input {}; struct Output {} }" + holding(), wire: ["Put: SignedIn"]),
  Told(
    "enum `Kind`: String { case a }" + holding("`Kind`"),
    [
      "an enum is named `Kind`, and Kind is no word Swift reserves; write it with no backticks, ⟦Kind⟧"
    ],
    "enum ⟦0⟧: String { case a }" + holding("⟦0⟧"), wire: ["Kind: String", "Kind.a: known value"]),
]

private let structs: [Told] = [
  Told(
    "public struct A { var field: String }" + holding("A"),
    ["a schema struct is written ⟦struct A { var field: Type }⟧ alone, and"],
    "⟦0⟧" + holding("A"), wire: ["A: struct", "A.field: String"]),
  Told(
    "struct A: Document, Codable { var a: Int }" + holding("A"),
    ["write : Error alone on the error body, ⟦: Document⟧ alone on a document and nothing on"],
    "struct A⟦0⟧ { var a: Int }" + holding("A"), wire: ["A: Document", "A.a: Int"]),
  Told(
    "struct A { var a: Int }" + holding(),
    [
      "A is declared and no method or document reaches it; hold it in a field of a method's Input or Output or of a document, write it ⟦struct A: Document⟧ if it is a JSON document of its own, or take it out"
    ],
    "⟦0⟧ { var a: Int }" + holding(), wire: ["A: Document", "A.a: Int"]),
  Told(
    "struct A { var a: Int? }" + holding(),
    [
      "write it ⟦struct A: Document⟧, with a field that is always there, ⟦var id: String⟧, if it is"
    ],
    "⟦0⟧ { var a: Int?; ⟦1⟧ }" + holding(),
    wire: ["A: Document", "A.a: Int?"],
    added: ["A.id: String"]),
  Told(
    "struct A: Document { var a: Int? }" + holding(),
    ["A is a document and has no field that is always there; give it one, ⟦var id: String⟧, so {}"],
    "struct A: Document { var a: Int?; ⟦0⟧ }" + holding(),
    wire: ["A: Document", "A.a: Int?"],
    added: ["A.id: String"]),
  Told(
    "struct A: Document { var id: Int?; \(keys) { case id = \"name\" } }" + holding(),
    ["give it one, ⟦var name2: String⟧, with ⟦case name2⟧ in its CodingKeys, so {}"],
    "struct A: Document { var id: Int?; ⟦0⟧; \(keys) { case id = \"name\"; ⟦1⟧ } }" + holding(),
    wire: ["A: Document", "A.name: Int?"],
    added: ["A.name2: String"]),
  Told(
    "struct E: Error {}\nenum Put: Get { struct Output {} }",
    [
      "E is the schema's error body and has no field that is always there; give it one, ⟦var code: String⟧, so the {}"
    ],
    "struct E: Error { ⟦0⟧ }\nenum Put: Get { struct Output {} }",
    wire: ["E: Error", "Put: Get"],
    added: ["E.code: String"]),
  Told(
    "enum Put: Get { struct Output {} }",
    [
      "which a response of another status than 200 holds: ⟦struct ErrorBody: Error { var code: String }⟧"
    ],
    "enum Put: Get { struct Output {} }\n⟦0⟧",
    wire: ["Put: Get"],
    added: ["ErrorBody: Error", "ErrorBody.code: String"]),
  Told(
    "class A { var field: String }" + holding("A"),
    ["write it as a schema struct, ⟦struct A { var field: Type }⟧, or take it out"],
    "⟦0⟧" + holding("A"), wire: ["A: struct", "A.field: String"]),
  Told(
    "class E: Error {}\nenum Put: Get { struct Output {} }",
    ["the schema's error body is a struct, ⟦struct E: Error { var code: String }⟧"],
    "⟦0⟧\nenum Put: Get { struct Output {} }",
    wire: ["E: Error", "Put: Get"],
    added: ["E.code: String"]),
  Told(
    "enum E: Error { case a }\nenum Put: Get { struct Output {} }",
    [
      "E is an enum written : Error; the schema's error body is a struct, ⟦struct E: Error { var code: String }⟧"
    ],
    "⟦0⟧\nenum Put: Get { struct Output {} }",
    wire: ["E: Error", "Put: Get"],
    added: ["E.code: String"]),
  Told(
    "class A: Document { var field: String }" + holding(),
    ["a document is a struct, ⟦struct A: Document { var field: Type }⟧"],
    "⟦0⟧" + holding(), wire: ["A: Document", "A.field: String"]),
  Told(
    "enum A: Document { case a }" + holding(),
    [
      "A is an enum written : Document; a document is a struct, ⟦struct A: Document { var field: Type }⟧"
    ],
    "⟦0⟧" + holding(), wire: ["A: Document"],
    added: ["A.field: String"]),
  Told(
    "struct A { var a: Int }\nextension A { \(keys) { case a = \"b\" } }" + holding("A"),
    ["take it out, and declare a CodingKeys enum inside its struct"],
    "struct A { var a: Int; \(keys) { case a = \"b\" } }" + holding("A"),
    wire: ["A: struct", "A.b: Int"]),
  Told(
    "struct Note { var kind: Kind; enum Kind: String { case a, b } }" + holding("Note"),
    [
      "Kind is declared inside Note; declare it at the top level, ⟦enum Kind: String { case a, b }⟧"
    ],
    "struct Note { var kind: Kind }\n⟦0⟧" + holding("Note"),
    wire: [
      "Kind: String", "Kind.a: known value", "Kind.b: known value", "Note: struct",
      "Note.kind: Kind",
    ]),
  Told(
    "struct Note { var e: Either; enum Either { case a(Held), b(Held) } }\nstruct Held {}"
      + holding("Note"),
    [
      "Either is declared inside Note; declare it at the top level, ⟦enum Either { case a(Struct), b(Other) }⟧"
    ],
    "struct Note { var e: Either }\n⟦0⟧\nstruct Held {}" + holding("Note"),
    wire: [
      "Either: enum", "Either.a: Held", "Either.b: Held", "Held: struct", "Note: struct",
      "Note.e: Either",
    ]),
]

private let methods: [Told] = [
  Told(
    "struct ReachError: Error { var code: String }",
    [
      "a method is written ⟦enum Name: SignedIn { struct Input { … }; struct Output { … } }⟧, or SignedOut, or Get with an Output alone"
    ],
    "struct ReachError: Error { var code: String }\n⟦0⟧", wire: [],
    added: ["Name: SignedIn"]),
  Told(
    "enum put: Get { struct Output {} }" + holding(),
    ["a method is named put; begin its name with a capital letter A to Z, ⟦Put⟧"],
    "enum ⟦0⟧: Get { struct Output {} }" + holding(), wire: ["Put: Get"]),
  Told(
    "enum Put: Get { struct Input {}; struct Output {} }" + holding(),
    ["take the Input out, or write ⟦enum Put: SignedOut⟧"],
    "⟦0⟧ { struct Input {}; struct Output {} }" + holding(), wire: ["Put: SignedOut"]),
  Told(
    "enum Put: SignedIn { struct Input {} }" + holding(),
    ["a method's answer is written ⟦struct Output { … }⟧ inside it, with no fields when"],
    "enum Put: SignedIn { struct Input {}; ⟦0⟧ }" + holding(), wire: ["Put: SignedIn"]),
  Told(
    "enum Put: SignedIn { struct Output {} }" + holding(),
    ["what a method takes is written ⟦struct Input { … }⟧ inside it, with no fields when"],
    "enum Put: SignedIn { struct Output {}; ⟦0⟧ }" + holding(), wire: ["Put: SignedIn"]),
  Told(
    "enum Put { struct Input {}; struct Output {} }" + holding(),
    [
      "Put is written enum Put; a method says who calls it, ⟦enum Put: SignedIn⟧ (or : SignedOut, or"
    ],
    "⟦0⟧ { struct Input {}; struct Output {} }" + holding(), wire: ["Put: SignedIn"]),
  Told(
    "struct Put: SignedIn { struct Input {}; struct Output {} }" + holding(),
    ["Put is a struct written : SignedIn; a method is an enum, ⟦enum Put: SignedIn⟧ (or"],
    "⟦0⟧ { struct Input {}; struct Output {} }" + holding(), wire: ["Put: SignedIn"]),
  Told(
    "public enum Put: SignedIn { struct Input {}; struct Output {} }" + holding(),
    ["a method is written ⟦enum Put: SignedIn⟧ alone"],
    "⟦0⟧ { struct Input {}; struct Output {} }" + holding(), wire: ["Put: SignedIn"]),
  Told(
    "enum Put: SignedIn { struct Input {}; struct Output {}; func f() {} }" + holding(),
    [
      "a method is written enum Name⟦: SignedIn⟧ (or : SignedOut, or : Get), and holds struct Input"
    ],
    "enum Put⟦0⟧ { struct Input {}; struct Output {} }" + holding(), wire: ["Put: SignedIn"]),
  Told(
    "enum Put: SignedIn { case a(Held), b(Held) }\nstruct Held {}" + holding("Put"),
    ["and an enum of structs inherits nothing, ⟦enum Put { case a(Struct), b(Other) }⟧"],
    "⟦0⟧\nstruct Held {}" + holding("Put"),
    wire: ["Held: struct", "Put: enum", "Put.a: Held", "Put.b: Held"]),
  Told(
    "enum Kind { case a, b }" + holding("Kind"),
    ["a field's known values, ⟦enum Kind: String { case a, b }⟧, : String alone, or an enum"],
    "⟦0⟧" + holding("Kind"),
    wire: ["Kind: String", "Kind.a: known value", "Kind.b: known value"]),
  Told(
    "func f() {}" + holding(),
    ["schema structs, ⟦struct Name { var field: Type }⟧, enums of known values"],
    "⟦0⟧" + holding("Name"), wire: [],
    added: ["Name: struct", "Name.field: String"]),
]

private let all =
  fieldNames + twoFaults + codingKeys + fields + knownValues + choices + typeNames + structs
  + methods

/// A value of a Config with a fault, and the refusal of it, whose text to write stands between ⟦ and ⟧.
private struct ToldOfConfig: Sendable {
  let change: @Sendable (inout Config, String) -> Void
  let written: String
  let refusal: String

  func config(with value: String) -> Config {
    var changed = OneRPCTests.config()
    change(&changed, value)
    return changed
  }

  var refusalNow: String {
    do {
      _ = try checked(config(with: written))
      return "refused nothing"
    } catch {
      return "\(error)"
    }
  }
}

private let ofConfigs: [ToldOfConfig] = {
  let version: @Sendable (inout Config, String) -> Void = { $0.version = $1 }
  let module: @Sendable (inout Config, String) -> Void = { $0.module = $1 }
  let kotlin: @Sendable (inout Config, String) -> Void = { $0.kotlin?.sourceRoot = $1 }
  let package: @Sendable (inout Config, String) -> Void = { $0.kotlin?.package = $1 }
  let web: @Sendable (inout Config, String) -> Void = { $0.typeScript?.folder = $1 }
  let server: @Sendable (inout Config, String) -> Void = { $0.server?.sourceRoot = $1 }
  return [
    (version, "v 1", "write the API's version, \"⟦v1⟧\", whose schema is Schema/v1/"),
    (module, "my module", "write the module that compiles API.generated.swift, \"⟦API⟧\", at"),
    (kotlin, "", "is \"\"; write the Kotlin source root, \"⟦android/app/src/main/java/⟧\""),
    (web, "", "write the folder of the web app's source the file goes in, \"⟦web/src/api/⟧\""),
    (server, "", "write the folder of the server package's modules, \"⟦Sources/⟧\""),
    (
      kotlin, "/src/",
      "begins with /, and a folder is read from the root, which it may leave with ../; write the Kotlin source root, \"⟦android/app/src/main/java/⟧\""
    ),
    (kotlin, "android", "kotlin.sourceRoot \"android\" does not end in /; write \"⟦android/⟧\""),
    (
      web, "../web//./src",
      "typeScript.folder \"../web//./src\" does not end in /; write \"⟦../web/src/⟧\""
    ),
    (server, "..", "server.sourceRoot \"..\" does not end in /; write \"⟦../⟧\""),
    (
      kotlin, "a/../b/",
      "is another spelling of \"b/\", and a folder is written one way; write \"⟦b/⟧\""
    ),
    (package, "", "write the package Api.generated.kt declares, \"⟦app.api⟧\""),
    (package, "app.in", "is not names joined by dots, \"⟦app.api⟧\", each a letter"),
  ].map { ToldOfConfig(change: $0, written: $1, refusal: $2) }
}()

struct RefusalTextTests {
  /// What a refusal says to write, written as it says, is what generate takes, and the wire is the first schema's.
  @Test(arguments: all)
  private func whatARefusalSaysToWriteIsTakenAndLeavesTheWireAsItWas(told: Told) throws {
    let refused = refusals(of: told.schema)
    try #require(refused.count == told.refusals.count, "\(refused.joined(separator: "\n"))")
    for (refusal, words) in zip(refused, told.refusals) {
      #expect(refusal.contains(unmarked(words)), "\(refusal)")
    }
    #expect(
      try wire(of: told.schemaThatFollows).sorted() == (told.wire + told.added).sorted(),
      "\(told.schemaThatFollows)")
  }

  @Test func theValueARefusalOfAConfigSaysToWriteIsTaken() throws {
    for told in ofConfigs {
      #expect(told.refusalNow.contains(unmarked(told.refusal)), "\(told.refusalNow)")
      let value = try #require(told.refusal.split(separator: "⟦").last?.split(separator: "⟧").first)
      _ = try checked(told.config(with: String(value)))
    }
  }

  /// The JSON name is one no schema may write, or stands where it is not read: another refusal tells of that, and the name
  /// a refusal gave for it would be on the wire with no word.
  @Test(arguments: [
    "struct A { var URL: Int; \(keys) { case URL = \"\\(1)\" } }",
    "struct A { var URL: Int; \(keys) { case URL = \"$\" } }",
    "struct A { var URL: Int; typealias CodingKeys = Keys }",
    "struct A { var URL: Int }\nextension A { \(keys) { case URL = \"link\" } }",
    "struct A { var URL: Int\n#if DEBUG\n\(keys) { case URL = \"link\" }\n#endif\n}",
    "struct A { var URL: Int; \(keys) {\n#if DEBUG\ncase URL = \"link\"\n#endif\n} }",
    "struct A { var URL: Int; enum CodingKeys: Swift.String, CodingKey { case URL = \"link\" } }",
    "struct A { var URL: Int }\nextension `A` { \(keys) { case URL = \"link\" } }",
    "struct A { var URL: Int }\n#if DEBUG\nextension A { \(keys) { case URL = \"link\" } }\n#endif",
  ])
  func aJSONNameThatIsNotReadIsNotGiven(source: String) {
    let refused = refusals(of: source + holding("A"))
    #expect(refused.count == 2, "\(refused)")
    #expect(refused.contains { $0.hasSuffix("; begin it with a small letter") }, "\(refused)")
  }

  /// An #if with no CodingKeys in it hides no JSON name, and with none told the wire would change with no word.
  @Test func aJSONNameIsGivenBesideAnIfThatHoldsNoCodingKeys() {
    for source in [
      "struct A { var URL: Int\n#if DEBUG\nvar b: Int\n#endif\n}",
      "struct A { var URL: Int }\n#if DEBUG\nstruct B {}\n#endif",
    ] {
      let refused = refusals(of: source + holding("A"))
      #expect(refused.contains { $0.contains("{ case uRL = \"URL\" }") }, "\(refused)")
    }
  }

  @Test func aNameOfTooManyMarksIsNoJSONNameToWrite() {
    let name = "a" + String(repeating: "\u{301}", count: 31)
    for source in ["struct A { var \(name): Int }", "enum A: String { case \(name) }"] {
      let refused = refusals(of: source + holding("A"))
      #expect(!refused.isEmpty)
      #expect(!refused.joined().contains("and write its"), "\(refused)")
    }
  }

  /// Of a raw value that is no plain string, no wire value is made up, and its own fault is told beside the name's.
  @Test func aRefusedCaseOfNoPlainRawValueIsToldBothFaultsAndNoWireValue() {
    let refused = refusals(of: "enum A: String { case known = \"\\(1)\" }" + holding("A"))
    #expect(
      refused == [
        "OneRPC: Schema/v1/A.swift:1: A.known is a case; the generated type has a list known of its own, so give it another name",
        "OneRPC: Schema/v1/A.swift:1: A.known has the raw value \"\\(1)\"; write one string literal with no backslash and no interpolation",
      ])
  }

  /// A field may be named as any of these, between backticks where Swift reserves the word.
  @Test func aWordSwiftReservesIsGivenBetweenBackticksWhereAFieldOrACaseHasItsName() throws {
    let words =
      "associatedtype class deinit enum extension fileprivate func import init inout internal let operator private precedencegroup protocol public rethrows static struct subscript typealias var break case catch continue default defer do else fallthrough for guard if in repeat return throw switch where while as await any false is nil super throws true try some actor async borrowing consuming each get isolated lazy left mutating open optional override package required right set unowned weak willSet didSet"
      .split(separator: " ").map(String.init)
    for word in words {
      let refused = refusals(of: "struct A { let `\(word)`: Int }" + holding("A"))
      let text = try #require(refused.first?.split(separator: "a field is written ").last)
      let schema = "struct A { \(text.replacing("Type", with: "Int")) }" + holding("A")
      #expect(try wire(of: schema) == ["A: struct", "A.\(word): Int"])
    }
    let fields = words.map { "var `\($0)`: Int" }.joined(separator: "; ")
    let refused = refusals(of: "struct A { var URL: Int; \(fields) }" + holding("A"))
    let text = try #require(refused.first?.firstMatch(of: #/\((enum .*)\)/#)?.output.1)
    #expect(
      try wire(of: "struct A { var uRL: Int; \(fields); \(text) }" + holding("A"))
        == ["A: struct"] + (words + ["URL"]).map { "A.\($0): Int" }.sorted())
  }

  /// "\r\n" is one Character, which is no "\n".
  @Test(arguments: ["\r\n", "\r"])
  func aSchemaIsRefusedInTheSameWordsWhateverItsLinesEndIn(end: String) {
    let ofSeveralLines = [
      "#if DEBUG\nstruct B { var b: Int }\n#endif" + holding(),
      "struct A {\n  var a: Int\n  subscript(\n    i: Int\n  ) -> Int { i }\n}" + holding("A"),
      "struct A {\n  /// Stray.\n\n  /** Block.\n  */\n  var a: Int\n}" + holding("A"),
      "enum A: String {\n  case a = \"\"\"\n    one\n    two\n    \"\"\"\n}" + holding("A"),
      "struct A {\n  var a: [\n    String:\n    Int]\n}" + holding("A"),
    ]
    for schema in ofSeveralLines + all.map(\.schema) {
      let refused = refusals(of: schema)
      #expect(!refused.isEmpty)
      #expect(refusals(of: schema.replacing("\n", with: end)) == refused)
    }
  }

  /// A refusal is held here by each text in quotes its words are made of. One added later that says to write something
  /// has a row above, or stands in givesNoText.
  @Test func everyRefusalThatSaysToWriteHasItsRow() throws {
    let told = all.flatMap { refusals(of: $0.schema) } + ofConfigs.map(\.refusalNow)
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/OneRPC/")
    var unheld: [String] = []
    var found: Set<String> = []
    // these write the generated files, and their texts are code; Config.swift declares what a refusal is
    let writers: Set = [
      "Kotlin.swift", "Runtime.generated.swift", "Server.swift", "Swift.swift", "TypeScript.swift",
    ]
    for file in try FileManager.default.contentsOfDirectory(atPath: sources.path).sorted()
    where !writers.contains(file) {
      let text = try String(contentsOf: sources.appending(path: file), encoding: .utf8)
      for parts in literals(in: Syntax(Parser.parse(source: text)))
      // a text of several lines is no refusal, which is one line
      where saysToWrite(parts) && !parts.contains(where: { $0.contains("\n") }) {
        let whole = parts.joined(separator: "…")
        found.insert(whole)
        if !told.contains(where: { holds($0, inOrder: parts) }), !givesNoText.contains(whole) {
          unheld.append("\(file): \(whole)")
        }
      }
    }
    #expect(unheld == [], "\(unheld.joined(separator: "\n"))")
    #expect(givesNoText.subtracting(found) == [], "no refusal has these words any more")
  }
}

/// The refusals that say to write something and give no text to write in a schema or a Config, by their words with … for
/// what stands between them. The word release that one of them gives is of the generate program's command line.
private let givesNoText: Set<String> = [
  "enum E { case … }; struct S { var …: Int }",
  "… declares struct … here and at …; take one out",
  "… declares CodingKeys here and at …; take one out",
  "… has the static property …; …; take it out",
  "… has the computed property …; …; take it out",
  "… has an initial value; take it out: a missing key is never read as a value, and a field that may be left out is T?",
  "… declares case … here and at …; take one out",
  "\"…\" is no line of a release's record; restore the file as it was committed",
  "… has no line …, which every release's record has; restore the file as it was committed",
  "… is released with the paths under …, another version's, and this version's are under \"…\"; a new version's folder has no … until its own release, so take it out",
  "is added and … is released; take it out",
  "… holds ……, another version's, and is read with its subfolders; move that version to Schema/<version>/, beside this one",
  "the file is not UTF-8 text; save it as UTF-8",
  "the … … is declared here and at …; take one out",
  "the method … is declared here and at …; take one out",
  "… with no list between, and a Swift struct cannot hold itself; hold it in a list",
  "a method is named …; its name is its path, so it is ASCII letters, digits and _",
  "….… is declared here and at …; take one out",
  "….… and ….… have one wire value, \"…\"; take one out",
  "has the raw value …; its JSON key is its name, so take the raw value out",
  "has the wire value \"…\", which holds a quote, a dollar sign or a tab; take the case out: a value with no case is read and kept all the same",
  "has a wire value with more than 30 combining marks in a row, which no body is read with; take the case out",
  "has the raw value …; write one string literal with no backslash and no interpolation",
  "… is written with generic parameters, ……; take … out and write each field's own type",
  "… is written with generic parameters, ……; take … out",
  "write what it holds with no #if",
  "… is a link to …, and a version's schema is files of its own, as one is released and changes no more while another does; put a copy of what it names in its place",
  "version \"…\": … is no folder under root …; write the schema there, or the version of a folder under Schema/",
  "generateMain is given no Config; give it one for each version of the API",
  "the generate program does not take \"…\", and wrote nothing; give it no word to write the files, or the one word release, before a build that ships, to write the schema's wire down as released",
  "two Configs write …, and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own",
  "is … and is released as …; put it back",
  "is gone and is released as …; put it back",
  "… …, as installed apps hold … as … has it, and write the change …in a new version, a Config of a new version, whose schema is a folder of its own under Schema/",
  "… is gone and is released as … (…); put it back",
  "… is written : Error here and another schema struct at …; the schema has one error body, so take : Error off one",
  "… is a method here and … at …; the generated files hold both under one name, so give one another name",
  "… has a comment and no field, so no type is generated to hold it; write it on …",
  "… is named …; the generated files' own names begin with OneRPC, so begin its name with another word",
  "… is named …, a name the generated files use; give it another name",
  "a method is named …; its function would be …, which …, so give it another name",
  "… is named …, which is no name in Kotlin; write it in letters, digits and _",
  "… is named `…`, a word Swift reserves; give it another name",
  "….… and ….… have one JSON name, \"…\"; give one another raw value in CodingKeys",
  "…'s JSON name \"…\" is empty or holds a quote, a dollar sign or a tab; write a name that is not empty and holds none of them",
  "…'s JSON name has more than 30 combining marks in a row, and no body is read with such a key; write a name with fewer",
  ", a list of times, which the apps cannot read; write a list of a schema struct that holds the Date",
  ", a method or a method's own Input or Output, which no field holds; declare what two methods hold as a schema struct at the top level",
  "is no name of a case in both languages; begin it with a small letter a to z, then ASCII letters, digits and _",
]

/// The text of each string literal, in the parts its interpolations leave.
private func literals(in node: Syntax) -> [[String]] {
  let own = node.as(StringLiteralExprSyntax.self).map { literal in
    literal.segments.compactMap { $0.as(StringSegmentSyntax.self)?.content.text }
      .map { $0.replacing("\\\"", with: "\"").replacing("\\\\", with: "\\") }
  }
  return [own].compactMap(\.self)
    + node.children(viewMode: .sourceAccurate).flatMap { literals(in: $0) }
}

/// Whether it is of a refusal's words for what to do: each stands after a semicolon, or in a text of its own by one of
/// these verbs.
private func saysToWrite(_ parts: [String]) -> Bool {
  parts.contains { $0.contains(#/; |\b(?:write|written|declare|give|begin|put)\b/#) }
}

private func holds(_ text: String, inOrder parts: [String]) -> Bool {
  var rest = text[...]
  for part in parts {
    guard let found = part.isEmpty ? rest.startIndex..<rest.startIndex : rest.range(of: part) else {
      return false
    }
    rest = rest[found.upperBound...]
  }
  return true
}
