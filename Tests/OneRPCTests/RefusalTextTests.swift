import Foundation
import SwiftParser
import SwiftSyntax
import Testing

@testable import OneRPC

/// What generate says of a schema, and the schema once that is done.
private struct Run: Sendable {
  /// A part of each refusal, in their order, one that ends the refusal with \n after it. What it gives to write stands
  /// between ⟦ and ⟧.
  let refusals: [String]
  /// The schema that follows them: ⟦0⟧ stands for the first text they give to write, ⟦1⟧ for the next.
  let followed: String

  /// The texts to write, each with a type, a struct or a name of the schema where it names none.
  var texts: [String] {
    refusals.flatMap { $0.split(separator: "⟦", omittingEmptySubsequences: false).dropFirst() }
      .map { String($0.prefix { $0 != "⟧" }) }
      .map {
        $0.replacing(": Type", with: ": String").replacing("(Struct)", with: "(Held)")
          .replacing("(Other)", with: "(Held)").replacing("{ … }", with: "{}")
          .replacing("<the field's new name>", with: "uRL").replacing(
            "<its new name>", with: "Note")
      }
  }

  var schemaThatFollows: String {
    texts.enumerated().reduce(followed) {
      $0.replacing("⟦\($1.offset)⟧", with: $1.element)
    }
  }
}

/// A schema with a fault, and what comes of it as each run's refusals are followed, until generate takes it.
private struct Told: Sendable, CustomTestStringConvertible {
  let schema: String
  let runs: [Run]
  /// What the first schema has on the wire, as a release records it: the names and the values its Swift gives. A type's
  /// own name is on no wire, and stands here as the schema that follows has it.
  let wire: [String]
  /// The lines of that whose key or path changes, each with what it becomes: the refusals say that it does.
  let changed: [String: String]
  /// What the refusals say to add to that.
  let added: [String]

  init(
    _ schema: String, _ refusals: [String], _ followed: String, then runs: [Run] = [],
    wire: [String], changed: [String: String] = [:], added: [String] = []
  ) {
    self.schema = schema
    self.runs = [Run(refusals: refusals, followed: followed)] + runs
    self.wire = wire
    self.changed = changed
    self.added = added
  }

  var testDescription: String { schema }

  /// The schema of each run.
  var schemas: [String] { [schema] + runs.dropLast().map(\.schemaThatFollows) }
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
  let checked = try checked(config())
  return checked.record(of: try readSchema(checked, root: root).schema).text
    .split(separator: "\n").map(String.init)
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
      "A.URL begins with a capital letter, as the types the generated files name do; begin it with a small letter; write it ⟦var uRL⟧, and its JSON name in CodingKeys (⟦case uRL = \"link\"⟧), in place of its case there"
    ],
    "struct A { ⟦0⟧: String; \(keys) { ⟦1⟧ } }" + holding("A"),
    wire: ["A: struct", "A.link: String"]),
  Told(
    "struct A { var URL: String; var b: Int?; \(keys) { case b, URL } }" + holding("A"),
    [
      "small letter; write it ⟦var uRL⟧, and its JSON name in CodingKeys (⟦case uRL = \"URL\"⟧), in place"
    ],
    "struct A { ⟦0⟧: String; var b: Int?; \(keys) { case b; ⟦1⟧ } }" + holding("A"),
    wire: ["A: struct", "A.URL: String", "A.b: Int?"]),
  Told(
    "struct A { var b: Int; var URL: String; var `in`: Int }" + holding("A"),
    [
      "small letter; write it ⟦var uRL⟧, and its JSON name in CodingKeys (⟦\(keys) { case b, uRL = \"URL\", `in` }⟧)"
    ],
    "struct A { var b: Int; ⟦0⟧: String; var `in`: Int; ⟦1⟧ }" + holding("A"),
    wire: ["A: struct", "A.URL: String", "A.b: Int", "A.in: Int"]),
  // several at once: each refusal gives the one enum, and no two fields one name
  Told(
    "struct A { var _a: Int; var name: Int; var _b: Int; var Default: Int; var toString: Int }"
      + holding("A"),
    [
      "A._a begins with _, as the names JavaScript and OneRPC keep for members of their own do; begin it with a small letter; write it ⟦var name2⟧, and its JSON name in CodingKeys (⟦\(keys) { case name2 = \"_a\", name, name3 = \"_b\", `default` = \"Default\", name4 = \"toString\" }⟧)",
      "write it ⟦var name3⟧, and its JSON name in CodingKeys (\(keys) { case name2 = \"_a\", name, name3 = \"_b\", `default` = \"Default\", name4 = \"toString\" })",
      "write it ⟦var `default`⟧, and its JSON name in CodingKeys (\(keys) { case name2 = \"_a\", name, name3 = \"_b\", `default` = \"Default\", name4 = \"toString\" })",
      "A.toString is a property; every JavaScript object has a toString of its own, so give it another name; write it ⟦var name4⟧, and its JSON name in CodingKeys (\(keys) { case name2 = \"_a\", name, name3 = \"_b\", `default` = \"Default\", name4 = \"toString\" })",
    ],
    "struct A { ⟦0⟧: Int; var name: Int; ⟦2⟧: Int; ⟦3⟧: Int; ⟦4⟧: Int; ⟦1⟧ }" + holding("A"),
    wire: [
      "A: struct", "A.Default: Int", "A._a: Int", "A._b: Int", "A.name: Int", "A.toString: Int",
    ]),
  Told(
    "struct A { var title: Int; var Title: Int; \(keys) { case title, Title = \"T\" } }"
      + holding("A"),
    ["write it ⟦var name⟧, and its JSON name in CodingKeys (⟦case name = \"T\"⟧)"],
    "struct A { var title: Int; ⟦0⟧: Int; \(keys) { case title; ⟦1⟧ } }" + holding("A"),
    wire: ["A: struct", "A.T: Int", "A.title: Int"]),
  Told(
    "struct A { var `2fa`: Bool }" + holding("A"),
    [
      "A.2fa is no name in Kotlin; begin it with a small letter, then letters, digits and _; write it ⟦var name⟧, and its JSON name in CodingKeys (⟦\(keys) { case name = \"2fa\" }⟧)"
    ],
    "struct A { ⟦0⟧: Bool; ⟦1⟧ }" + holding("A"), wire: ["A: struct", "A.2fa: Bool"]),
  Told(
    "struct A { var hashValue: Int; \(keys) { case hashValue = \"hash\" } }" + holding("A"),
    [
      "A.hashValue is a property; the generated type is Hashable, which has a hashValue of its own, so give it another name; write it ⟦var name⟧, and its JSON name in CodingKeys (⟦case name = \"hash\"⟧), in place of its case there"
    ],
    "struct A { ⟦0⟧: Int; \(keys) { ⟦1⟧ } }" + holding("A"), wire: ["A: struct", "A.hash: Int"]),
  Told(
    "struct A { var `self`: Int }" + holding("A"),
    [
      "A.self is a property; Swift reads a value's .self as the value, so give it another name; write it ⟦var name⟧, and its JSON name in CodingKeys (⟦\(keys) { case name = \"self\" }⟧)"
    ],
    "struct A { ⟦0⟧: Int; ⟦1⟧ }" + holding("A"), wire: ["A: struct", "A.self: Int"]),
  Told(
    "struct A: Document { var id: Int; var json: Int }" + holding("A"),
    [
      "A.json is a property; the generated document has a function json() of its own, so give it another name; write it ⟦var name⟧, and its JSON name in CodingKeys (⟦\(keys) { case id, name = \"json\" }⟧)"
    ],
    "struct A: Document { var id: Int; ⟦0⟧: Int; ⟦1⟧ }" + holding("A"),
    wire: ["A: Document", "A.id: Int", "A.json: Int"]),
  // the CodingKeys of a struct inside it is not its own
  Told(
    "struct A { var URL: Int; \(keys) { case URL = \"link\" }; struct B { var x: Int; \(keys) { case x = \"y\" } } }"
      + holding("A", "B"),
    [
      "B is declared inside A; declare it at the top level",
      "write it ⟦var uRL⟧, and its JSON name in CodingKeys (⟦case uRL = \"link\"⟧), in place",
    ],
    "struct A { ⟦0⟧: Int; \(keys) { ⟦1⟧ } }\nstruct B { var x: Int; \(keys) { case x = \"y\" } }"
      + holding("A", "B"),
    wire: ["A: struct", "A.link: Int", "B: struct", "B.y: Int"]),
  // it was renamed without its case, or was on no wire
  Told(
    "struct A { var URL: Int; \(keys) { case url } }" + holding("A"),
    [
      "begin it with a small letter; write it ⟦var uRL⟧\n",
      "A.URL has no case in A's CodingKeys, so it is not on the wire; give it a case, case <the new name its other refusal gives>, or case <the new name its other refusal gives> = \"json_name\" where its JSON name is another, or take it out of the schema struct\n",
      "write ⟦case <the field's new name> = \"url\"⟧ in its place, else take the case out",
    ],
    "struct A { ⟦0⟧: Int; \(keys) { ⟦1⟧ } }" + holding("A"), wire: ["A: struct"],
    added: ["A.url: Int"]),
  Told(
    "struct A { var a: Int; var b: Int; var `in`: Int; \(keys) { case a } }" + holding("A"),
    [
      "A.b has no case in A's CodingKeys, so it is not on the wire; give it a case, ⟦case b⟧, or",
      "A.in has no case in A's CodingKeys, so it is not on the wire; give it a case, case `in`, or ⟦case `in` = \"json_name\"⟧ where its JSON name is another, or take it out of the schema struct\n",
    ],
    "struct A { var a: Int; var b: Int; var `in`: Int; \(keys) { case a; ⟦0⟧; ⟦1⟧ } }"
      + holding("A"),
    wire: ["A: struct", "A.a: Int"], added: ["A.b: Int", "A.json_name: Int"]),
  // with a small letter each is one that the generated type or JavaScript has too
  Told(
    "struct A { var HashValue: Int; var ToString: Int }" + holding("A"),
    [
      "write it ⟦var name⟧, and its JSON name in CodingKeys (⟦\(keys) { case name = \"HashValue\", name2 = \"ToString\" }⟧)",
      "write it ⟦var name2⟧, and",
    ],
    "struct A { ⟦0⟧: Int; ⟦2⟧: Int; ⟦1⟧ }" + holding("A"),
    wire: ["A: struct", "A.HashValue: Int", "A.ToString: Int"]),
]

/// The first refusal of a field URL of a struct that was not read whole.
private let ownKeysFirst = keysFirst("A's CodingKeys as its own refusal says")
private func keysFirst(_ toWrite: String) -> String {
  "A.URL begins with a capital letter, as the types the generated files name do; begin it with a small letter, but first write \(toWrite): generate then says how to write it and its JSON name\n"
}
private let ifFirst =
  "begin it with a small letter, but first write what A holds with no #if: generate then says how to write it and its JSON name\n"

/// How the cases of a CodingKeys are written, at each place that tells of one.
private let keysRule =
  "each case written case name, or case name = \"json_name\" where its stringValue is another string than its name; a case with a number, case a = 1, is written case a, as its JSON name is a"
private let keysRuleOfNumbers = keysRule.replacing("written case a,", with: "written ⟦case a⟧,")

private let ofURLInLink = Run(
  refusals: [
    "write it ⟦var uRL⟧, and its JSON name in CodingKeys (⟦case uRL = \"link\"⟧), in place of its case there\n"
  ],
  followed: "struct A { ⟦0⟧: Int; \(keys) { ⟦1⟧ } }" + holding("A"))

/// Schemas whose struct A has a CodingKeys, or an #if, that is not read whole, and their refusals.
private let ofURLNotReadWhole: [(schema: String, refusals: [String])] = [
  (
    "struct A { var URL: Int }\nextension A { \(keys) { case URL = \"link\" } }",
    [
      keysFirst("A's CodingKeys as the refusal of the extension of A says"),
      "take it out, and write enum CodingKeys: String, CodingKey inside A, in place of any there, \(keysRule)\n",
    ]
  ),
  (
    "struct A { var URL: Int }\nextension `A` { \(keys) { case URL = \"link\" } }",
    [
      keysFirst("A's CodingKeys as the refusal of the extension of `A` says"),
      "the extension of `A`",
    ]
  ),
  (
    "struct A { var URL: Int }\n#if DEBUG\nextension A { \(keys) { case URL = \"link\" } }\n#endif",
    [keysFirst("the extension of A with no #if"), "the code `#if DEBUG`"]
  ),
  (
    "struct A { var URL: Int; \(keys) { case URL } }\nextension A.CodingKeys { var stringValue: String { \"link\" } }",
    [
      keysFirst("A's CodingKeys as the refusal of the extension of A.CodingKeys says"),
      "take it out, and write enum CodingKeys: String, CodingKey inside A, in place of any there, \(keysRule)\n",
    ]
  ),
  (
    "struct A { var URL: Int; enum CodingKeys: Swift.String, CodingKey { case URL = \"link\" } }",
    ["is not an enum of String raw values", ownKeysFirst]
  ),
  (
    "struct A { var URL: Int; typealias CodingKeys = Keys }\nenum Keys: String, CodingKey { case URL = \"link\" }",
    [
      "A's CodingKeys is not an enum of String raw values", ownKeysFirst,
      "Keys is written enum Keys: String, CodingKey",
    ]
  ),
  (
    "struct A { var URL: Int\n#if DEBUG\n\(keys) { case URL = \"link\" }\n#endif\n}",
    [ifFirst, "A has members under #if"]
  ),
  (
    "struct A { var URL: Int; \(keys) {\n#if DEBUG\ncase URL = \"link\"\n#endif\n} }",
    [ifFirst, "A's CodingKeys has members under #if"]
  ),
  (
    "struct A { var URL: Int; \(keys) { case URL; var stringValue: String { \"link\" } } }",
    ["a CodingKeys enum holds cases alone, \(keysRule)\n", ownKeysFirst]
  ),
  (
    "struct A { var URL: Int; \(keys) { case URL }; \(keys) { case URL = \"link\" } }",
    ["A declares CodingKeys here and at", ownKeysFirst]
  ),
  (
    "struct A { var URL: Int; struct CodingKeys: CodingKey { var stringValue = \"link\" } }",
    ["A's CodingKeys is not an enum of String raw values", ownKeysFirst]
  ),
  (
    "struct A { var URL: Int }\nextension `A`.`CodingKeys` { var stringValue: String { \"link\" } }",
    [
      keysFirst("A's CodingKeys as the refusal of the extension of `A`.`CodingKeys` says"),
      "inside A, in place of any there, \(keysRule)\n",
    ]
  ),
]

private let ofANumberedKey: [(schema: String, refusals: [String])] = [
  (
    "struct A { var a: Int; typealias CodingKeys = Keys }\nenum Keys: Int, CodingKey { case a = 1 }",
    [
      "A's CodingKeys is not an enum of String raw values; write ⟦\(keys)⟧ in its place, \(keysRuleOfNumbers)\n",
      "Keys is written enum Keys: Int, CodingKey",
    ]
  ),
  (
    "struct A { var a: Int }\nextension A { enum CodingKeys: Int, CodingKey { case a = 1 } }",
    [
      "take it out, and write ⟦\(keys)⟧ inside A, in place of any there, \(keysRuleOfNumbers)\n"
    ]
  ),
  (
    "struct A { var a: Int; enum CodingKeys: Int, CodingKey { case a = 1 } }",
    [
      "A's CodingKeys is not an enum of String raw values; write ⟦\(keys)⟧ in its place, \(keysRuleOfNumbers)\n"
    ]
  ),
]

private let notReadWhole: [Told] =
  ofURLNotReadWhole.map { schema, refusals in
    Told(
      schema + holding("A"), refusals,
      "struct A { var URL: Int; \(keys) { case URL = \"link\" } }" + holding("A"),
      then: [ofURLInLink], wire: ["A: struct", "A.link: Int"])
  }
  // the key of a case with a number is its name
  + ofANumberedKey.map { schema, refusals in
    Told(
      schema + holding("A"), refusals, "struct A { var a: Int; ⟦0⟧ { ⟦1⟧ } }" + holding("A"),
      wire: ["A: struct", "A.a: Int"])
  } + [
    Told(
      "struct A { var a: Int; \(keys) { case a } }\nextension A.CodingKeys { var stringValue: String { \"link\" } }"
        + holding("A"),
      ["take it out, and write ⟦\(keys)⟧ inside A, in place of any there, \(keysRule)\n"],
      "struct A { var a: Int; ⟦0⟧ { case a = \"link\" } }" + holding("A"),
      wire: ["A: struct", "A.link: Int"]),
    Told(
      "struct A { var a: Int; enum `CodingKeys`: String, CodingKey { case a = \"link\" }; \(keys) { case a } }"
        + holding("A"),
      ["A declares CodingKeys here and at"],
      "struct A { var a: Int; \(keys) { case a = \"link\" } }" + holding("A"),
      wire: ["A: struct", "A.link: Int"]),
    // a refusal beside the name's waits for it too
    Told(
      "struct A { let URL: Int\n#if DEBUG\nvar b: Int\n#endif\n}" + holding("A"),
      [
        "A.URL is written with let; a field is written var <the new name its other refusal gives>: Type\n",
        ifFirst, "A has members under #if",
      ],
      "struct A { let URL: Int; var b: Int }" + holding("A"),
      then: [
        Run(
          refusals: [
            "A.URL is written with let",
            "write it ⟦var uRL⟧, and its JSON name in CodingKeys (⟦\(keys) { case uRL = \"URL\", b }⟧)",
          ], followed: "struct A { ⟦0⟧: Int; var b: Int; ⟦1⟧ }" + holding("A"))
      ], wire: ["A: struct", "A.URL: Int", "A.b: Int"]),
    // no method reaches it, and a field to add would have a case in the CodingKeys that is not read
    Told(
      "struct A { var a: Int?; enum CodingKeys: CodingKey { case a } }" + holding(),
      [
        "write ⟦\(keys)⟧ in its place, \(keysRule)\n",
        "write it ⟦struct A: Document⟧ if it is a JSON document",
      ],
      "⟦1⟧ { var a: Int?; ⟦0⟧ { case a } }" + holding(),
      then: [
        Run(
          refusals: ["give it one, ⟦var id: String⟧, with ⟦case id⟧ in CodingKeys, so"],
          followed: "struct A: Document { var a: Int?; ⟦0⟧; \(keys) { case a; ⟦1⟧ } }" + holding())
      ], wire: ["A: Document", "A.a: Int?"], added: ["A.id: String"]),
    // a field under #if has a JSON name too, or the name that another would be given
    Told(
      "struct A { var URL: Int\n#if DEBUG\nvar Big: Int\n#endif\n}" + holding("A"),
      [ifFirst, "A has members under #if"],
      "struct A { var URL: Int; var Big: Int }" + holding("A"),
      then: [
        Run(
          refusals: [
            "write it ⟦var uRL⟧, and its JSON name in CodingKeys (⟦\(keys) { case uRL = \"URL\", big = \"Big\" }⟧)",
            "write it ⟦var big⟧, and its JSON name in CodingKeys",
          ], followed: "struct A { ⟦0⟧: Int; ⟦2⟧: Int; ⟦1⟧ }" + holding("A"))
      ], wire: ["A: struct", "A.Big: Int", "A.URL: Int"]),
    Told(
      "struct A { var _a: Int\n#if DEBUG\nvar name: Int\n#endif\n}" + holding("A"),
      [ifFirst, "A has members under #if"],
      "struct A { var _a: Int; var name: Int }" + holding("A"),
      then: [
        Run(
          refusals: [
            "write it ⟦var name2⟧, and its JSON name in CodingKeys (⟦\(keys) { case name2 = \"_a\", name }⟧)"
          ], followed: "struct A { ⟦0⟧: Int; var name: Int; ⟦1⟧ }" + holding("A"))
      ], wire: ["A: struct", "A._a: Int", "A.name: Int"]),
    // and so has a known value
    Told(
      "enum Kind: String { case Known\n#if DEBUG\ncase name\n#endif\n}" + holding("Kind"),
      [
        "digits and _, but first write what Kind holds with no #if: generate then says how to write it and its wire value\n",
        "Kind has members under #if",
      ],
      "enum Kind: String { case Known, name }" + holding("Kind"),
      then: [
        Run(
          refusals: ["(⟦case name2 = \"Known\"⟧)"],
          followed: "enum Kind: String { ⟦0⟧; case name }" + holding("Kind"))
      ], wire: ["Kind: String", "Kind.Known: known value", "Kind.name: known value"]),
    // a method too: under the #if may stand the one that has the capital name
    Told(
      "enum put: Get { struct Output {} }\n#if DEBUG\nenum Put: SignedIn { struct Input {}; struct Output {} }\n#endif"
        + holding(),
      [
        "begin its name with a capital letter A to Z; no name is given here, as what another refusal says is not read may have it; its name is its path, so the path changes with it\n",
        "the code `#if DEBUG`",
      ],
      "enum put: Get { struct Output {} }\nenum Put: SignedIn { struct Input {}; struct Output {} }"
        + holding(),
      then: [
        Run(
          refusals: ["capital letter A to Z, and not Put, which is taken; its name is its path"],
          followed:
            "enum GetPut: Get { struct Output {} }\nenum Put: SignedIn { struct Input {}; struct Output {} }"
            + holding())
      ], wire: ["put: Get", "Put: SignedIn"], changed: ["put: Get": "GetPut: Get"]),
    // a raw value that is no plain string, and an enum whose field was renamed without its case
    Told(
      "struct A { var URL: Int; \(keys) { case URL = \"\\(1)\" } }" + holding("A"),
      [
        "write it ⟦var uRL⟧, and its case in CodingKeys by that name\n",
        "A.URL's case in CodingKeys has the raw value \"\\(1)\"; write one string literal",
      ],
      "struct A { ⟦0⟧: Int; \(keys) { case uRL = \"link\" } }" + holding("A"),
      wire: ["A: struct", "A.link: Int"]),
    Told(
      "struct A { var uRL: Int; \(keys) { case URL = \"link\" } }" + holding("A"),
      [
        "A.uRL has no case in A's CodingKeys",
        "A's CodingKeys has a case URL = \"link\", and A has no field URL; if a field was renamed from it, write ⟦case <the field's new name> = \"link\"⟧ in its place, else take the case out\n",
      ],
      "struct A { var uRL: Int; \(keys) { ⟦0⟧ } }" + holding("A"),
      wire: ["A: struct"], added: ["A.link: Int"]),
    Told(
      "struct A { var uRL: Int; \(keys) { case URL } }" + holding("A"),
      [
        "A.uRL has no case in A's CodingKeys",
        "A's CodingKeys has a case URL, and A has no field URL; if a field was renamed from it, write ⟦case <the field's new name> = \"URL\"⟧ in its place, else take the case out\n",
      ],
      "struct A { var uRL: Int; \(keys) { ⟦0⟧ } }" + holding("A"),
      wire: ["A: struct"], added: ["A.URL: Int"]),
    Told(
      "struct A { var a: Int; \(keys) { case a, `a$b` } }" + holding("A"),
      [
        "has a case a$b, and A has no field a$b; if a field was renamed from it, write case <the field's new name> = \"json_name\" in its place, else take the case out\n"
      ],
      "struct A { var a: Int; \(keys) { case a } }" + holding("A"),
      wire: ["A: struct", "A.a: Int"]),
    // no schema can keep a JSON name of two lines
    Told(
      "struct A { var uRL: Int; \(keys) {\n  case URL = \"\"\"\n    one\n    two\n    \"\"\"\n} }"
        + holding("A"),
      [
        "A.uRL has no case in A's CodingKeys",
        "has a case URL, and A has no field URL; if a field was renamed from it, write ⟦case <the field's new name> = \"json_name\"⟧ in its place, else take the case out\n",
      ],
      "struct A { var uRL: Int; \(keys) { ⟦0⟧ } }" + holding("A"),
      wire: ["A: struct"], added: ["A.json_name: Int"]),
    // nor one whose text the raw value's own does not say, which stands there as it is written
    Told(
      "struct A { var uRL: Int; \(keys) { case URL = \"a\\u{41}\" } }" + holding("A"),
      [
        "A.uRL has no case in A's CodingKeys",
        "has a case URL = \"a\\u{41}\", and A has no field URL; if a field was renamed from it, write ⟦case <the field's new name> = \"json_name\"⟧ in its place, else take the case out\n",
      ],
      "struct A { var uRL: Int; \(keys) { ⟦0⟧ } }" + holding("A"),
      wire: ["A: struct"], added: ["A.json_name: Int"]),
    // the cases of an enum wait for no CodingKeys, whatever file it stands in
    Told(
      "extension Kind { \(keys) { case Known } }\nenum Kind: String { case Known }"
        + holding("Kind"),
      [
        "the extension of Kind is at the schema's top level, where nothing reads it",
        "Kind.Known is no name of a constant in both languages; begin it with a small letter a to z, then ASCII letters, digits and _, and write its wire value beside it (⟦case name = \"Known\"⟧)",
      ],
      "enum Kind: String { ⟦0⟧ }" + holding("Kind"),
      wire: ["Kind: String", "Kind.Known: known value"]),
    // a refusal is one line, and what it gives is Swift
    Told(
      "struct A { var uRL: Int; \(keys) {\n  case URL = \"\"\"\n    link\n    \"\"\"\n} }"
        + holding("A"),
      [
        "A.uRL has no case in A's CodingKeys",
        "has a case URL = \"link\", and A has no field URL; if a field was renamed from it, write ⟦case <the field's new name> = \"link\"⟧ in its place, else take the case out\n",
      ],
      "struct A { var uRL: Int; \(keys) { ⟦0⟧ } }" + holding("A"),
      wire: ["A: struct"], added: ["A.link: Int"]),
  ]

private let marks = "a" + String(repeating: "\u{301}", count: 31)

/// Each has a name on the wire that its schema cannot keep.
private let namesThatChange: [Told] = [
  Told(
    "struct A { var `a$b`: Int; var URL: Int }" + holding("A"),
    [
      "A.a$b is no name in Kotlin; begin it with a small letter, then letters, digits and _; write it ⟦var name⟧\n",
      "A.a$b's JSON name \"a$b\" holds a quote, a dollar sign or a tab, and no schema can keep it; write another, and the key on the wire changes with it",
      "write it ⟦var uRL⟧, and its JSON name in CodingKeys (⟦\(keys) { case name, uRL = \"URL\" }⟧)",
    ],
    "struct A { ⟦0⟧: Int; ⟦1⟧: Int; ⟦2⟧ }" + holding("A"),
    wire: ["A: struct", "A.URL: Int", "A.a$b: Int"], changed: ["A.a$b: Int": "A.name: Int"]),
  Told(
    "struct A { var `a$b`: Int; enum CodingKeys: CodingKey { case `a$b` } }" + holding("A"),
    [
      "A's CodingKeys is not an enum of String raw values",
      "then letters, digits and _, but first write A's CodingKeys as its own refusal says: generate then says how to write it and its JSON name\n",
    ],
    "struct A { var `a$b`: Int; \(keys) { case `a$b` } }" + holding("A"),
    then: [
      Run(
        refusals: [
          "write it ⟦var name⟧, and its case in CodingKeys by that name\n",
          "A.a$b's JSON name \"a$b\" holds a quote, a dollar sign or a tab, and no schema can keep it; write another, and the key on the wire changes with it\n",
        ], followed: "struct A { ⟦0⟧: Int; \(keys) { case name = \"link\" } }" + holding("A"))
    ], wire: ["A: struct", "A.a$b: Int"], changed: ["A.a$b: Int": "A.link: Int"]),
  Told(
    "struct A { var \(marks): Int }" + holding("A"),
    [
      "is no name in Kotlin; begin it with a small letter, then letters, digits and _; write it ⟦var name⟧\n",
      "has more than 30 combining marks in a row, with which no body is read, and no schema can keep it; write another, and the key on the wire changes with it",
    ],
    "struct A { ⟦0⟧: Int }" + holding("A"),
    wire: ["A: struct", "A.\(marks): Int"], changed: ["A.\(marks): Int": "A.name: Int"]),
  Told(
    "struct A { var URL: Int; \(keys) { case URL = \"$\" } }" + holding("A"),
    [
      "; write it ⟦var uRL⟧, and its case in CodingKeys by that name\n",
      "A.URL's JSON name \"$\" holds a quote, a dollar sign or a tab, and no schema can keep it; write another, and the key on the wire changes with it",
    ],
    "struct A { ⟦0⟧: Int; \(keys) { case uRL = \"link\" } }" + holding("A"),
    wire: ["A: struct", "A.$: Int"], changed: ["A.$: Int": "A.link: Int"]),
  Told(
    "enum Either { case Note(Held), none(Held) }\nstruct Held {}" + holding("Either"),
    [
      "Either.Note is no name of a case in both languages; begin it with a small letter a to z, then ASCII letters, digits and _; its name is its JSON key, so the key on the wire changes with it, and no schema can keep \"Note\"",
      "Either.none is a case; Swift reads .none of an optional field as the optional's own, so give it another name; its name is its JSON key, so the key on the wire changes with it, and no schema can keep \"none\"",
    ],
    "enum Either { case note(Held), nothing(Held) }\nstruct Held {}" + holding("Either"),
    wire: ["Either: enum", "Either.Note: Held", "Either.none: Held", "Held: struct"],
    changed: [
      "Either.Note: Held": "Either.note: Held", "Either.none: Held": "Either.nothing: Held",
    ]),
  // a Mac loses a class of the two, or one that the generated enum has
  Told(
    "enum Either { case ab(Held), aB(Held), companion(Held), oneRPCCases(Held) }\nstruct Held {}"
      + holding("Either"),
    [
      "Either.aB is a case which differs in capitals alone from ab: Kotlin's compiler writes a file of each class by its name, and a Mac holds the two as one, so one class is lost; give it another name; its name is its JSON key, so the key on the wire changes with it\n",
      "Either.companion is a case which differs in capitals alone from Companion, which Kotlin writes in each such enum: ",
      "Either.oneRPCCases is a case which differs in capitals alone from OneRPCCases, which the generated enum holds: ",
    ],
    "enum Either { case ab(Held), b(Held), beside(Held), cases(Held) }\nstruct Held {}"
      + holding("Either"),
    wire: [
      "Either: enum", "Either.aB: Held", "Either.ab: Held", "Either.companion: Held",
      "Either.oneRPCCases: Held", "Held: struct",
    ],
    changed: [
      "Either.aB: Held": "Either.b: Held", "Either.companion: Held": "Either.beside: Held",
      "Either.oneRPCCases: Held": "Either.cases: Held",
    ]),
  Told(
    "enum Put: Get { struct Output { var a: Int } }\nenum PUT: Get { struct Output { var a: Int } }"
      + holding(),
    [
      "a method is named PUT, which differs in capitals alone from Put at Schema/v1/A.swift:1: Kotlin's compiler writes a file of each class by its name, and a Mac holds the two as one, so one class is lost; give it another name; its name is its path, so the path changes with it\n"
    ],
    "enum Put: Get { struct Output { var a: Int } }\nenum Other: Get { struct Output { var a: Int } }"
      + holding(),
    wire: ["PUT: Get", "PUT.Output.a: Int", "Put: Get", "Put.Output.a: Int"],
    changed: ["PUT: Get": "Other: Get", "PUT.Output.a: Int": "Other.Output.a: Int"]),
  Told(
    "enum put: Get { struct Output {} }" + holding(),
    [
      "a method is named put; begin its name with a capital letter A to Z, ⟦Put⟧; its name is its path, so the path changes with it"
    ],
    "enum ⟦0⟧: Get { struct Output {} }" + holding(), wire: ["put: Get"],
    changed: ["put: Get": "Put: Get"]),
]

private let twoFaults: [Told] = [
  Told(
    "struct A: Document { var Id: Int? }" + holding(),
    [
      "A is a document and has no field that is always there; give it one, ⟦var id2: String⟧, with ⟦case id2⟧ in CodingKeys, so",
      "write it ⟦var id⟧, and its JSON name in CodingKeys (⟦\(keys) { case id = \"Id\"⟧ })",
    ],
    "struct A: Document { ⟦2⟧: Int?; ⟦0⟧; ⟦3⟧; ⟦1⟧ } }" + holding(),
    wire: ["A: Document", "A.Id: Int?"], added: ["A.id2: String"]),
  Told(
    "struct A { @X var URL: String; let _b: String; var toString }" + holding("A"),
    [
      "A._b is written with let; a field is written var <the new name its other refusal gives>: Type",
      "write it ⟦var uRL⟧, and its JSON name in CodingKeys (⟦\(keys) { case uRL = \"URL\", name = \"_b\", name2 = \"toString\" }⟧)",
      "A.URL has the attribute @X; a field is written var <the new name its other refusal gives>⟦: Type⟧ alone",
      "write it ⟦var name⟧, and its JSON name in CodingKeys",
      "write it ⟦var name2⟧, and its JSON name in CodingKeys",
      "A.toString has no type written after its own name; write it (var <the new name its other refusal gives>⟦: Type⟧)",
    ],
    "struct A { ⟦0⟧⟦2⟧; ⟦3⟧⟦2⟧; ⟦4⟧⟦5⟧; ⟦1⟧ }" + holding("A"),
    wire: ["A: struct", "A.URL: String", "A._b: String", "A.toString: String"]),
  // of an unreached struct, whose name and fields are told as any other's
  Told(
    "struct A { var URL: Int?; var json: Int? }" + holding(),
    [
      "or of a document, write it ⟦struct A: Document⟧, with a field that is always there, ⟦var id: String⟧, with ⟦case id⟧ in CodingKeys, if it is a JSON document of its own, or take it out",
      "A.URL begins with a capital letter, as the types the generated files name do; begin it with a small letter; write it ⟦var uRL⟧, and its JSON name in CodingKeys (⟦\(keys) { case uRL = \"URL\", name = \"json\"⟧ })",
      "A.json is a property; the generated document has a function json() of its own, so give it another name; write it ⟦var name⟧, and",
    ],
    "⟦0⟧ { ⟦3⟧: Int?; ⟦5⟧: Int?; ⟦1⟧; ⟦4⟧; ⟦2⟧ } }" + holding(),
    wire: ["A: Document", "A.URL: Int?", "A.json: Int?"], added: ["A.id: String"]),
  // whichever is declared first, and whether or not one holds the other
  Told(
    "struct A { var b: B }\nstruct B { var json: Int }" + holding(),
    [
      "write it ⟦struct A: Document⟧ if",
      "B.json is a property; the generated document has a function json() of its own, so give it another name; write it ⟦var name⟧, and its JSON name in CodingKeys (⟦\(keys) { case name = \"json\" }⟧)",
      "write it ⟦struct B: Document⟧ if",
    ],
    "⟦0⟧ { var b: B }\n⟦3⟧ { ⟦1⟧: Int; ⟦2⟧ }" + holding(),
    wire: ["A: Document", "A.b: B", "B: Document", "B.json: Int"]),
  Told(
    "struct A: Document { var a: Int?; enum CodingKeys: CodingKey { case a } }" + holding(),
    ["write ⟦\(keys)⟧ in its place, each case written"],
    "struct A: Document { var a: Int?; ⟦0⟧ { case a } }" + holding(),
    then: [
      Run(
        refusals: ["give it one, ⟦var id: String⟧, with ⟦case id⟧ in CodingKeys, so"],
        followed: "struct A: Document { var a: Int?; ⟦0⟧; \(keys) { case a; ⟦1⟧ } }" + holding())
    ], wire: ["A: Document", "A.a: Int?"], added: ["A.id: String"]),
  Told(
    "struct note { var a: Int? }" + holding(),
    [
      "write it ⟦struct <its new name>: Document⟧, with a field that is always there, ⟦var id: String⟧, if it is a JSON",
      "a schema struct is named note; begin its name with a capital letter A to Z, Note\n",
    ],
    "⟦0⟧ { var a: Int?; ⟦1⟧ }" + holding(),
    wire: ["Note: Document", "Note.a: Int?"], added: ["Note.id: String"]),
]

private let codingKeys: [Told] = [
  // the raw value of a case that has a number is its name in Swift too
  Told(
    "struct A { var name: Int; enum CodingKeys: Int, CodingKey { case name = 1 } }" + holding("A"),
    [
      "A's CodingKeys is not an enum of String raw values; write ⟦\(keys)⟧ in its place, each case written ⟦case name⟧, or"
    ],
    "struct A { var name: Int; ⟦0⟧ { ⟦1⟧ } }" + holding("A"), wire: ["A: struct", "A.name: Int"]),
  Told(
    "struct A { var name: Int; \(keys) { case name(Int) } }" + holding("A"),
    ["associated value; a CodingKeys enum holds cases alone, each case written ⟦case name⟧, or"],
    "struct A { var name: Int; \(keys) { ⟦0⟧ } }" + holding("A"),
    wire: ["A: struct", "A.name: Int"]),
  Told(
    "struct A { var name: Int; \(keys) { case name = \"json_name\"; func f() {} } }" + holding("A"),
    [
      "holds cases alone, each case written case name, or ⟦case name = \"json_name\"⟧ where its stringValue is another string than its name; a case with"
    ],
    "struct A { var name: Int; \(keys) { ⟦0⟧ } }" + holding("A"),
    wire: ["A: struct", "A.json_name: Int"]),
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
    ["A.in has no type written after its own name; write it (⟦var `in`: Type⟧)"],
    "struct A { ⟦0⟧ }" + holding("A"), wire: ["A: struct", "A.in: String"]),
  // Swift gives each the type of the next that has one, and none past a value
  Told(
    "struct A { var a, b: [Int]?; var c, d = 1, e: Bool }" + holding("A"),
    [
      "A.d has an initial value",
      "A.a has no type written after its own name; write it (⟦var a: [Int]?⟧)\n",
      "A.c has no type written after its own name; write it (⟦var c: Type⟧)\n",
      "A.d has no type written after its own name; write it (⟦var d: Type⟧)\n",
    ],
    "struct A { ⟦0⟧; var b: [Int]?; ⟦1⟧; ⟦2⟧; var e: Bool }" + holding("A"),
    wire: ["A: struct", "A.a: [Int]?", "A.b: [Int]?", "A.c: String", "A.d: String", "A.e: Bool"]),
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
  // with a small letter each is one that the generated type or Swift has too
  Told(
    "enum Kind: String { case None, Some, Known, RawValue }" + holding("Kind"),
    [
      "(⟦case name = \"None\"⟧)", "(⟦case name2 = \"Some\"⟧)", "(⟦case name3 = \"Known\"⟧)",
      "(⟦case name4 = \"RawValue\"⟧)",
    ],
    "enum Kind: String { ⟦0⟧; ⟦1⟧; ⟦2⟧; ⟦3⟧ }" + holding("Kind"),
    wire: [
      "Kind: String", "Kind.Known: known value", "Kind.None: known value",
      "Kind.RawValue: known value", "Kind.Some: known value",
    ]),
  Told(
    "enum Kind: String {}" + holding("Kind"),
    ["for each value known today, ⟦case name⟧ or case name = \"wire_value\", or write"],
    "enum Kind: String { ⟦0⟧ }" + holding("Kind"), wire: ["Kind: String"],
    added: ["Kind.name: known value"]),
  Told(
    "enum Kind: String { case b, a = \"\" }" + holding("Kind"),
    [
      "Kind.a has the wire value \"\", which is empty; take the case out, and write a field that may have none as ⟦Kind?⟧"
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
  // no two names to declare are alike, and none is one the schema has or is told to declare
  Told(
    "enum Either { case a(Long), b(Long), c(Name3) }\nstruct Name {}" + holding("Either", "Name"),
    [
      "Either.a holds Long, and no schema struct Long is declared; declare ⟦struct Name2 { var field: Type }⟧, by a name of its own, and hold it, ⟦case a(Name2)⟧",
      "Either.b holds Long, and no schema struct Long is declared; declare ⟦struct Name4 { var field: Type }⟧, by a name of its own, and hold it, ⟦case b(Name4)⟧",
      "declare ⟦struct Name3 { var field: Type }⟧",
    ],
    "enum Either { ⟦1⟧; ⟦3⟧; case c(Name3) }\nstruct Name {}\n⟦0⟧\n⟦2⟧\n⟦4⟧"
      + holding("Either", "Name"),
    wire: [
      "Either: enum", "Either.a: Name2", "Either.b: Name4", "Either.c: Name3", "Name: struct",
    ],
    added: [
      "Name2: struct", "Name2.field: String", "Name3: struct", "Name3.field: String",
      "Name4: struct", "Name4.field: String",
    ]),
  Told(
    "enum Either { case a(Type), b(name) }\nstruct name {}\nenum name2: Get { struct Output { var x: Name3 } }"
      + holding("Either"),
    [
      "declare ⟦struct Name4 { var field: Type }⟧, by a name of its own, and hold it, ⟦case a(Name4)⟧",
      "a schema struct is named name; begin its name with a capital letter A to Z, ⟦Name⟧",
      "a method is named name2; begin its name with a capital letter A to Z, ⟦Name2⟧; its name is",
      "name2.Output.x has type Name3, and no schema struct or enum Name3 is declared",
    ],
    "enum Either { ⟦1⟧; case b(⟦2⟧) }\nstruct ⟦2⟧ {}\nenum ⟦3⟧: Get { struct Output { var x: Name3 } }\n⟦0⟧\nstruct Name3 {}"
      + holding("Either"),
    wire: [
      "Either: enum", "Either.a: Name4", "Either.b: Name", "Name: struct", "name2: Get",
      "name2.Output.x: Name3",
    ],
    changed: [
      "name2: Get": "Name2: Get",
      "name2.Output.x: Name3": "Name2.Output.x: Name3",
    ],
    added: ["Name3: struct", "Name4: struct", "Name4.field: String"]),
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

/// Each is taken with the other's name, and a type's is on no wire.
private let ofOneClassOnAMac: [Told] = [
  Told(
    "struct Note { var a: Int }\nstruct NOTE { var b: Int }" + holding("Note", "NOTE"),
    [
      "a schema struct is named NOTE, which differs in capitals alone from Note at Schema/v1/A.swift:1: Kotlin's compiler writes a file of each class by its name, and a Mac holds the two as one, so one class is lost; give it another name\n"
    ],
    "struct Note { var a: Int }\nstruct Other { var b: Int }" + holding("Note", "Other"),
    wire: ["Note: struct", "Note.a: Int", "Other: struct", "Other.b: Int"]),
  // the method keeps its name, whichever stands first
  Told(
    "enum PUT: String { case a }\nenum Put: Get { struct Output { var a: Int } }" + holding("PUT"),
    ["an enum is named PUT, which differs in capitals alone from Put at Schema/v1/A.swift:2: "],
    "enum Kind: String { case a }\nenum Put: Get { struct Output { var a: Int } }"
      + holding("Kind"),
    wire: ["Kind: String", "Kind.a: known value", "Put: Get", "Put.Output.a: Int"]),
  Told(
    "struct Api_GeneratedKt { var a: Int }" + holding("Api_GeneratedKt"),
    [
      "a schema struct is named Api_GeneratedKt, which differs in capitals alone from Api_generatedKt, the class of the Kotlin file's functions: "
    ],
    "struct Held { var a: Int }" + holding("Held"), wire: ["Held: struct", "Held.a: Int"]),
]

private let ofACapitalNameThatIsNearlyTaken = Told(
  "struct note { var a: Int }\nstruct NOTE { var b: Int }" + holding("note", "NOTE"),
  [
    "a schema struct is named note; begin its name with a capital letter A to Z, and not Note, which differs from NOTE in capitals alone\n"
  ],
  "struct Other { var a: Int }\nstruct NOTE { var b: Int }" + holding("Other", "NOTE"),
  wire: ["NOTE: struct", "NOTE.b: Int", "Other: struct", "Other.a: Int"])

/// A name that a refusal gives is one that the next run takes.
private let ofANameGivenBesideOneNearlyIt: [Told] = [
  // the method has no class
  Told(
    "struct note { var a: Int }\nenum NOTE: Get { struct Output {} }" + holding("note"),
    ["a schema struct is named note; begin its name with a capital letter A to Z, ⟦Note⟧"],
    "struct ⟦0⟧ { var a: Int }\nenum NOTE: Get { struct Output {} }" + holding("⟦0⟧"),
    wire: ["NOTE: Get", "Note: struct", "Note.a: Int"]),
  Told(
    "enum Either { case a(Note) }\nstruct NOTE { var b: Int }" + holding("Either", "NOTE"),
    [
      "Either.a holds Note, and no schema struct Note is declared; hold NOTE, declared at Schema/v1/A.swift:2, case a(NOTE), or declare ⟦struct Name { var field: Type }⟧, by a name of its own, and hold it, ⟦case a(Name)⟧\n"
    ],
    "enum Either { ⟦1⟧ }\n⟦0⟧\nstruct NOTE { var b: Int }" + holding("Either", "NOTE"),
    wire: ["Either: enum", "Either.a: Name", "NOTE: struct", "NOTE.b: Int"],
    added: ["Name: struct", "Name.field: String"]),
  // the likelier slip
  Told(
    "enum Either { case a(NOTE) }\nstruct Note { var b: Int }" + holding("Either", "Note"),
    ["is declared; hold Note, declared at Schema/v1/A.swift:2, ⟦case a(Note)⟧, or declare struct"],
    "enum Either { ⟦0⟧ }\nstruct Note { var b: Int }" + holding("Either", "Note"),
    wire: ["Either: enum", "Either.a: Note", "Note: struct", "Note.b: Int"]),
  // and so for a field, which may hold an enum too
  Told(
    "struct A { var a: [NOTE?]? }\nstruct Note { var b: Int }" + holding("A"),
    [
      "A.a has type [NOTE?]?, and no schema struct or enum NOTE is declared; hold Note, declared at Schema/v1/A.swift:2, ⟦var a: [Note?]?⟧, or write another type; a field's type is String, "
    ],
    "struct A { ⟦0⟧ }\nstruct Note { var b: Int }" + holding("A"),
    wire: ["A: struct", "A.a: [Note?]?", "Note: struct", "Note.b: Int"]),
  Told(
    "struct A { var `in`: STATE }\nenum State: String { case on }" + holding("A"),
    ["is declared; hold State, declared at Schema/v1/A.swift:2, ⟦var `in`: State⟧, or write"],
    "struct A { ⟦0⟧ }\nenum State: String { case on }" + holding("A"),
    wire: ["A: struct", "A.in: State", "State: String", "State.on: known value"]),
  Told(
    "struct A { var a: EITHER }\nenum Either { case a(Held) }\nstruct Held {}" + holding("A"),
    ["is declared; hold Either, declared at Schema/v1/A.swift:2, ⟦var a: Either⟧, or write"],
    "struct A { ⟦0⟧ }\nenum Either { case a(Held) }\nstruct Held {}" + holding("A"),
    wire: ["A: struct", "A.a: Either", "Either: enum", "Either.a: Held", "Held: struct"]),
  Told(
    "struct A { var a: NOTE }\nstruct note { var b: Int }" + holding("A"),
    [
      "is declared; hold note, declared at Schema/v1/A.swift:2, by its new name, or write another",
      "begin its name with a capital letter A to Z, ⟦Note⟧",
    ],
    "struct A { var a: ⟦0⟧ }\nstruct ⟦0⟧ { var b: Int }" + holding("A"),
    wire: ["A: struct", "A.a: Note", "Note: struct", "Note.b: Int"]),
  Told(
    "struct A { var a: [`NOTE`] }\nstruct Note { var b: Int }" + holding("A"),
    ["is declared; hold Note, declared at Schema/v1/A.swift:2, ⟦var a: [Note]⟧, or write"],
    "struct A { ⟦0⟧ }\nstruct Note { var b: Int }" + holding("A"),
    wire: ["A: struct", "A.a: [Note]", "Note: struct", "Note.b: Int"]),
  // a case holds no enum
  Told(
    "enum Either { case a(STATE) }\nenum State: String { case on }" + holding("Either", "State"),
    [
      "Either.a holds STATE, and no schema struct STATE is declared; declare ⟦struct Name { var field: Type }⟧, by a name of its own"
    ],
    "enum Either { case a(Name) }\n⟦0⟧\nenum State: String { case on }"
      + holding("Either", "State"),
    wire: ["Either: enum", "Either.a: Name", "State: String", "State.on: known value"],
    added: ["Name: struct", "Name.field: String"]),
  // which holds the struct as nothing else does, so none says to take it out
  Told(
    "enum Either { case a(NOTE) }\nstruct Note { var b: Int }" + holding("Either"),
    ["hold Note, declared at Schema/v1/A.swift:2, ⟦case a(Note)⟧, or declare struct"],
    "enum Either { ⟦0⟧ }\nstruct Note { var b: Int }" + holding("Either"),
    wire: ["Either: enum", "Either.a: Note", "Note: struct", "Note.b: Int"]),
  // one whose name is refused stands behind another
  Told(
    "enum Either { case a(NOTE) }\nstruct note { var b: Int }\nstruct Note { var c: Int }"
      + holding("Either", "note", "Note"),
    [
      "hold Note, declared at Schema/v1/A.swift:3, ⟦case a(Note)⟧, or declare struct",
      "a schema struct is named note; begin its name with a capital letter A to Z, and not Note, which is taken\n",
    ],
    "enum Either { ⟦0⟧ }\nstruct Other { var b: Int }\nstruct Note { var c: Int }"
      + holding("Either", "Other", "Note"),
    wire: [
      "Either: enum", "Either.a: Note", "Note: struct", "Note.c: Int", "Other: struct",
      "Other.b: Int",
    ]),
  // the class of the Kotlin file's functions
  Told(
    "struct api_GeneratedKt { var a: Int }" + holding("api_GeneratedKt"),
    [
      "A to Z, and not Api_GeneratedKt, which differs from Api_generatedKt in capitals alone\n"
    ],
    "struct Held { var a: Int }" + holding("Held"), wire: ["Held: struct", "Held.a: Int"]),
  // which has a new name to come
  Told(
    "enum Either { case a(Note) }\nstruct note { var b: Int }" + holding("Either", "note"),
    [
      "is declared; hold note, declared at Schema/v1/A.swift:2, by its new name, or declare struct",
      "begin its name with a capital letter A to Z, ⟦Note⟧",
    ],
    "enum Either { case a(⟦0⟧) }\nstruct ⟦0⟧ { var b: Int }" + holding("Either", "⟦0⟧"),
    wire: ["Either: enum", "Either.a: Note", "Note: struct", "Note.b: Int"]),
  // a method with no field, whose function alone has a class
  Told(
    "enum note: Get { struct Output {} }\nstruct NOTE { var b: Int }" + holding("NOTE"),
    ["a method is named note; begin its name with a capital letter A to Z, ⟦Note⟧; its name is"],
    "enum ⟦0⟧: Get { struct Output {} }\nstruct NOTE { var b: Int }" + holding("NOTE"),
    wire: ["NOTE: struct", "NOTE.b: Int", "note: Get"], changed: ["note: Get": "Note: Get"]),
  Told(
    "enum note: Get { struct Output {} }\nenum NOTE: Get { struct Output {} }" + holding(),
    ["a method is named note; begin its name with a capital letter A to Z, ⟦Note⟧; its name is"],
    "enum ⟦0⟧: Get { struct Output {} }\nenum NOTE: Get { struct Output {} }" + holding(),
    wire: ["NOTE: Get", "note: Get"], changed: ["note: Get": "Note: Get"]),
  // and one with a field, which has a class of its own
  Told(
    "enum note: Get { struct Output { var a: Int } }\nstruct NOTE { var b: Int }" + holding("NOTE"),
    [
      "a capital letter A to Z, and not Note, which differs from NOTE in capitals alone; its name is"
    ],
    "enum Other: Get { struct Output { var a: Int } }\nstruct NOTE { var b: Int }"
      + holding("NOTE"),
    wire: ["NOTE: struct", "NOTE.b: Int", "note: Get", "note.Output.a: Int"],
    changed: ["note: Get": "Other: Get", "note.Output.a: Int": "Other.Output.a: Int"]),
  Told(
    "enum `note`: Get { struct Output { var a: Int } }\nstruct NOTE { var b: Int }"
      + holding("NOTE"),
    [
      "a capital letter A to Z, and not Note, which differs from NOTE in capitals alone; its name is"
    ],
    "enum Other: Get { struct Output { var a: Int } }\nstruct NOTE { var b: Int }"
      + holding("NOTE"),
    wire: ["NOTE: struct", "NOTE.b: Int", "note: Get", "note.Output.a: Int"],
    changed: [
      "note: Get": "Other: Get", "note.Output.a: Int": "Other.Output.a: Int",
    ]),
  Told(
    "enum `note`: Get { struct Output {} }\nstruct NOTE { var b: Int }" + holding("NOTE"),
    ["a method is named note; begin its name with a capital letter A to Z, ⟦Note⟧; its name is"],
    "enum ⟦0⟧: Get { struct Output {} }\nstruct NOTE { var b: Int }" + holding("NOTE"),
    wire: ["NOTE: struct", "NOTE.b: Int", "note: Get"], changed: ["note: Get": "Note: Get"]),
  Told(
    "struct note { var a: Int }\nstruct `Note` { var b: Int }" + holding("note", "`Note`"),
    [
      "a capital letter A to Z, and not Note, which is taken\n",
      "write it with no backticks, ⟦Note⟧, wherever",
    ],
    "struct Other { var a: Int }\nstruct ⟦0⟧ { var b: Int }" + holding("Other", "⟦0⟧"),
    wire: ["Note: struct", "Note.b: Int", "Other: struct", "Other.a: Int"]),
  // it keeps its path: the next run names the struct that differs from it in capitals alone
  Told(
    "enum `Note`: Get { struct Output { var a: Int } }\nstruct NOTE { var b: Int }"
      + holding("NOTE"),
    ["write it with no backticks, ⟦Note⟧, wherever the schema names it\n"],
    "enum ⟦0⟧: Get { struct Output { var a: Int } }\nstruct NOTE { var b: Int }"
      + holding("NOTE"),
    then: [
      Run(
        refusals: [
          "a schema struct is named NOTE, which differs in capitals alone from Note at Schema/v1/A.swift:1: "
        ],
        followed:
          "enum Note: Get { struct Output { var a: Int } }\nstruct Other { var b: Int }"
          + holding("Other"))
    ],
    wire: ["Other: struct", "Other.b: Int", "Note: Get", "Note.Output.a: Int"]),
  // of the two, the one between backticks that Swift needs none of is written with none
  Told(
    "struct note { var a: Int }\nstruct `NOTE` { var b: Int }" + holding("note", "`NOTE`"),
    [
      "a capital letter A to Z, and not Note, which differs from NOTE in capitals alone\n",
      "write it with no backticks, ⟦NOTE⟧, wherever",
    ],
    "struct Other { var a: Int }\nstruct ⟦0⟧ { var b: Int }" + holding("Other", "⟦0⟧"),
    wire: ["NOTE: struct", "NOTE.b: Int", "Other: struct", "Other.a: Int"]),
  Told(
    "enum Either { case a(Type) }\nstruct NAME { var b: Int }" + holding("Either", "NAME"),
    [
      "declare ⟦struct Name2 { var field: Type }⟧, by a name of its own, and hold it, ⟦case a(Name2)⟧"
    ],
    "enum Either { ⟦1⟧ }\n⟦0⟧\nstruct NAME { var b: Int }" + holding("Either", "NAME"),
    wire: ["Either: enum", "Either.a: Name2", "NAME: struct", "NAME.b: Int"],
    added: ["Name2: struct", "Name2.field: String"]),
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
    ["give it one, ⟦var id2: String⟧, with ⟦case id2⟧ in CodingKeys, so {}"],
    "struct A: Document { var id: Int?; ⟦0⟧; \(keys) { case id = \"name\"; ⟦1⟧ } }" + holding(),
    wire: ["A: Document", "A.name: Int?"],
    added: ["A.id2: String"]),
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
    "enum Kind: Int { case low = 1 }" + holding("Kind"),
    [
      "a field's known values, enum Kind: String { case a, b }, : String alone, or an enum of structs, enum Kind { case a(Struct), b(Other) }, which inherits nothing; a raw value that is a number becomes a string on the wire, ⟦case low = \"1\"⟧ for case low = 1, and a field that is to stay a number is an Int or a Double\n"
    ],
    "enum Kind: String { ⟦0⟧ }" + holding("Kind"),
    wire: ["Kind: Int", "Kind.1: known value"], changed: ["Kind: Int": "Kind: String"]),
  Told(
    "enum Kind: Int { case low = 1 }" + holding("Kind"),
    ["and a field that is to stay a number is an ⟦Int⟧ or a Double\n"], holding("⟦0⟧"), wire: []),
  Told(
    "struct A { var k: Kind; enum Kind: Double { case half = 0.5 } }" + holding("A"),
    ["Kind is declared inside A; declare it at the top level\n"],
    "struct A { var k: Kind }\nenum Kind: Double { case half = 0.5 }" + holding("A"),
    then: [
      Run(
        refusals: ["and a field that is to stay a number is an Int or a ⟦Double⟧\n"],
        followed: "struct A { var k: ⟦0⟧ }" + holding("A"))
    ], wire: ["A: struct", "A.k: Double"]),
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
  fieldNames + notReadWhole + namesThatChange + twoFaults + codingKeys + fields + knownValues
  + choices + typeNames + ofOneClassOnAMac + [ofACapitalNameThatIsNearlyTaken]
  + ofANameGivenBesideOneNearlyIt + structs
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
    var ofChange: [String] = []
    var ofNumbers: [String] = []
    for (schema, run) in zip(told.schemas, told.runs) {
      for text in run.texts.indices {
        try #require(run.followed.contains("⟦\(text)⟧"), "nothing in it is written by ⟦\(text)⟧")
      }
      let refused = refusals(of: schema)
      try #require(
        refused.count == run.refusals.count, "\(schema)\n\(refused.joined(separator: "\n"))")
      for (refusal, words) in zip(refused, run.refusals) {
        #expect("\(refusal)\n".contains(unmarked(words)), "\(refusal)")
      }
      ofChange += refused.filter { $0.contains(#/(key on the wire|path) changes with it/#) }
      ofNumbers += refused.filter { $0.contains("a number becomes a string on the wire") }
    }
    var names: [String] = []
    for (line, new) in told.changed {
      #expect(
        told.wire.contains(line), "changed: has a line that is none of wire:; write it as there")
      let name = try #require(
        zip(line.split(separator: #/[.:]/#), new.split(separator: #/[.:]/#)).first { $0 != $1 }?.0,
        "changed: gives \(line) for itself; take it out"
      )
      .trimmingCharacters(in: .whitespaces)
      names.append(name)
      #expect(
        (ofChange + ofNumbers).contains { hasWord(name, in: $0) },
        "\(name) goes off the wire, and no refusal has that name and says that its key or its path changes, or a number; where the refusals give a way to keep it, follow that and take the line out of changed:, else the refusal's words in Sources/OneRPC/ have to say it"
      )
    }
    let ofNoLine = ofChange.filter { refusal in !names.contains { hasWord($0, in: refusal) } }
    #expect(
      ofNoLine == [],
      "these say that the wire changes: write into changed: which line of wire: becomes which")
    let kept = told.wire.map { told.changed[$0] ?? $0 }
    let last = try #require(told.runs.last).schemaThatFollows
    let wireOfTheLast = try wire(of: last)
    #expect(wireOfTheLast.sorted() == (kept + told.added).sorted(), "\(last)")
  }

  /// It has no class of its own name in Kotlin, and the compiler numbers those of the functions apart: no class is lost.
  @Test func aMethodWithNoFieldMayDifferFromATypeOrAnotherMethodInCapitalsAlone() throws {
    let empty = "SignedIn { struct Input {}; struct Output {} }"
    let wire = try wire(
      of: "struct PUT { var a: Int }\nenum Put: \(empty)\nenum Ping: \(empty)\nenum PING: \(empty)"
        + holding("PUT"))
    #expect(
      wire == ["PING: SignedIn", "PUT: struct", "PUT.a: Int", "Ping: SignedIn", "Put: SignedIn"])
  }

  @Test func aCodingKeysBetweenBackticksIsReadAsOneWithNone() throws {
    let wire = try wire(
      of: "struct A { var a: Int; enum `CodingKeys`: String, CodingKey { case a = \"link\" } }"
        + holding("A"))
    #expect(wire == ["A: struct", "A.link: Int"])
  }

  @Test func theValueARefusalOfAConfigSaysToWriteIsTaken() throws {
    for told in ofConfigs {
      #expect(told.refusalNow.contains(unmarked(told.refusal)), "\(told.refusalNow)")
      let value = try #require(told.refusal.split(separator: "⟦").last?.split(separator: "⟧").first)
      _ = try checked(told.config(with: String(value)))
    }
  }

  /// An #if beside the struct hides nothing of it, but an extension with its CodingKeys.
  @Test func aNameIsGivenBesideAnIfThatHoldsNothingOfItsStruct() {
    let refused = refusals(
      of: "struct A { var URL: Int }\n#if DEBUG\nstruct B {}\n#endif" + holding("A"))
    #expect(refused.contains { $0.contains("{ case uRL = \"URL\" }") }, "\(refused)")
  }

  @Test func aNameOfTooManyMarksIsNoWireValueToWrite() {
    let refused = refusals(of: "enum A: String { case \(marks) }" + holding("A"))
    #expect(refused.count == 2, "\(refused)")
    #expect(!refused.joined().contains("and write its"), "\(refused)")
  }

  /// Of a raw value that is no plain string, no wire value is made up, and its own fault is told beside the name's.
  @Test func aRefusedCaseOfNoPlainRawValueIsToldBothFaultsAndNoWireValue() {
    let refused = refusals(of: "enum A: String { case known = \"\\(1)\" }" + holding("A"))
    #expect(
      refused == [
        "OneRPC: Schema/v1/A.swift:1: A.known is a case; the generated type has a list known of its own, so give it another name",
        "OneRPC: Schema/v1/A.swift:1: A.known has the raw value \"\\(1)\"; write one string literal on one line with no backslash and no interpolation",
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
      let found = try wire(of: schema)
      #expect(found == ["A: struct", "A.\(word): Int"])
    }
    let fields = words.map { "var `\($0)`: Int" }.joined(separator: "; ")
    let refused = refusals(of: "struct A { var URL: Int; \(fields) }" + holding("A"))
    let text = try #require(refused.first?.firstMatch(of: #/\((enum .*)\)/#)?.output.1)
    let found = try wire(of: "struct A { var uRL: Int; \(fields); \(text) }" + holding("A"))
    #expect(
      found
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
    for schema in ofSeveralLines + all.flatMap(\.schemas) {
      let refused = refusals(of: schema)
      #expect(!refused.isEmpty)
      #expect(refusals(of: schema.replacing("\n", with: end)) == refused)
    }
  }

  /// A refusal is held here by each text in quotes its words are made of, where a row follows what it gives.
  @Test func everyRefusalThatSaysToWriteHasItsRow() throws {
    let told =
      all.flatMap { row in
        zip(row.schemas, row.runs).flatMap { schema, run in
          zip(refusals(of: schema), run.refusals).filter { $0.1.contains("⟦") }.map(\.0)
        }
      } + ofConfigs.map(\.refusalNow)
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/OneRPC/")
    var unheld: [String] = []
    var found: Set<String> = []
    // these write the generated files, and their texts are code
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
    #expect(
      unheld == [],
      """
      no row follows what these refusals say to write:
      \(unheld.joined(separator: "\n"))
      Add a row to a table above, one of all or ofConfigs, whose schema or Config is refused so, with the text it gives to write between ⟦ and ⟧. Where it gives no text to write, put its words into givesNoText, as they stand here after the file's name.
      """)
    let gone = givesNoText.subtracting(found).sorted()
    #expect(
      gone == [],
      "no refusal has these words any more; take them out of givesNoText:\n\(gone.joined(separator: "\n"))"
    )
  }
}

/// The texts that no row has to follow, by their words with … for what stands between them: refusals that say to write
/// something and give no text to write in a schema or a Config, and one text that is no refusal, as is said beside it.
/// The word release that one of them gives is of the generate program's command line.
private let givesNoText: Set<String> = [
  ", but first write …: generate then says how to write it and its …",
  "; no name is given here, as what another refusal says is not read may have it",
  // of a schema beside a release's record, which ReleaseTests follows
  "; the name differs from …, as it is released, in capitals alone; write … if it is that one, else another name",
  "a method is named …; its function would be …, which …, so give it another name…",
  "a method is named …; write it in ASCII letters, digits and _…",
  "has the wire value \"…\", which …; take the case out…",
  "is no name of a case in both languages; begin it with a small letter a to z, then ASCII letters, digits and _…",
  "; its name is its JSON key, so the key on the wire changes with it",
  "… is a method here and … at …; the generated files hold both under one name, so give the … another name, as the method's is its path",
  "… is named `…`, a word Swift reserves; give it another name…",
  "… is named …, a name the generated files use; give it another name…",
  "… is named …; the generated files' own names begin with OneRPC, so begin its name with another word…",
  "…'s JSON name \"…\" …, and no schema can keep it; write another, and the key on the wire changes with it",
  "the comment `///…` is on no struct, field or method, and no enum or case of one, so no generated file holds it; write it on the lines right above one, with no blank line between, or with // for a note the schema alone holds",
  // no refusal: the code that writtenName(_:) parses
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
  "… holds …, another version's, and is read with its subfolders; move that version to Schema/<version>/, beside this one",
  "the file is not UTF-8 text; save it as UTF-8",
  "the … … is declared here and at …; take one out",
  "the method … is declared here and at …; take one out",
  "… with no list between, and a Swift struct cannot hold itself; hold it in a list",
  "….… is declared here and at …; take one out",
  "….… and ….… have one wire value, \"…\"; take one out",
  "has the raw value …; its JSON key is its name, so take the raw value out",
  "has the raw value …; write one string literal on one line with no backslash and no interpolation",
  "… is written with generic parameters, ……; take … out and write each field's own type",
  "… is written with generic parameters, ……; take … out",
  "write what it holds with no #if",
  "… is a link to …, and a version's schema is files of its own, as one is released and changes no more while another does; put a copy of what it names in its place",
  "version \"…\": … is no folder under root …; write the schema there, or the version of a folder under Schema/",
  "generateMain is given no Config; give it one for each version of the API",
  "the generate program does not take \"…\", and wrote nothing; give it no word to write the files, or the one word release, before a build that ships, to write the schema's wire down as released",
  "two Configs write …, …",
  "two Configs write … and …, which are one file, …, …",
  "and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own",
  "two Configs write … and …, … differ in capitals or in the spelling of an accent alone, so a Mac holds them as one file, …, whose name differs in more",
  "two Configs have the versions … and …, which differ in capitals alone, so a Mac holds … and … as one folder; give one another version",
  "release wrote nothing, as the apps and the server are built of the files as they are, and not of what would be released; run the generate program with no word (swift run generate), commit what it wrote, then run it with the word release again (swift run generate release)",
  "… cannot be written, …; each file that a line wrote or unchanged names holds what is generated, and this one and those after it are as they were; mend what the error names and run the same command again, which writes the rest",
  "… cannot be read, …; …",
  "a file is written where what stands there is not what is generated, so let this user read it, chmod u+r …, or move it away",
  "… is not UTF-8 text; restore the file as it was committed",
  "… cannot be followed, as … cannot be looked at, …; mend what the error names, as with chmod u+x … where this user may not enter that folder, and run the same command again",
  "… cannot be followed, as … is a link that leads to itself; take that link away and run the same command again, which makes a generated file and the folders above it itself",
  "… cannot be followed, as … is a link after … others, the most that are followed; leave those on the way to … as they are and go by fewer of the rest: where a link names another link, have it name the file or the folder at the end of them instead, and where none does, put the file or the folder itself in the place of one; then run the same command again",
  "standard output does not take the line \"…\", …, and the run stopped there; mend what the error names, or send the output elsewhere, and run the same command again, which writes what is not written yet",
  "… cannot be read, …; what stands in it may be of the schema, so let this user read it, chmod u+rx …, or take it out",
  "which differs in capitals alone from …: Kotlin's compiler writes a file of each class by its name, and a Mac holds the two as one, so one class is lost; give it another name",
  "is … and is released as …; put it back",
  "is gone and is released as …; put it back",
  "… …, as installed apps hold … as … has it, and write the change …in a new version, a Config of a new version, whose schema is a folder of its own under Schema/",
  "… is gone and is released as … (…); put it back",
  "… is written : Error here and another schema struct at …; the schema has one error body, so take : Error off one",
  "… has a comment and no field, so no type is generated to hold it; write it on …",
  "… is named …, which is no name in Kotlin; write it in letters, digits and _",
  "….… and ….… have one JSON name, \"…\"; give one another raw value in CodingKeys",
  ", a list of times, which the apps cannot read; write a list of a schema struct that holds the Date",
  ", a method or a method's own Input or Output, which no field holds; declare what two methods hold as a schema struct at the top level",
]

/// Whether a name stands in a refusal by itself: put stands in Output, which is another.
private func hasWord(_ name: String, in refusal: String) -> Bool {
  let isOfName = { (character: Character?) in
    character.map { $0.isLetter || $0.isNumber || $0 == "_" } == true
  }
  return refusal.ranges(of: name).contains {
    !isOfName(refusal[..<$0.lowerBound].last) && !isOfName(refusal[$0.upperBound...].first)
  }
}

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
