import Foundation
import Testing

@testable import OneRPC

private let readmeKotlinAPIFile =
  "integration/kotlin/src/test/kotlin/app/readme/Api.generated.kt"
private let readmeKotlinFile = "integration/kotlin/src/test/kotlin/app/readme/ReadmeTest.kt"
private let readmeTypeScriptAPIFile = "integration/typescript/src/readme/api/API.generated.ts"
private let readmeTypeScriptFile = "integration/typescript/src/readme/client.ts"
private let kotlinClientTests = "integration/kotlin/src/test/kotlin/app/api/ApiClientTest.kt"

private func text(of file: String) throws -> String {
  try String(contentsOf: root.appending(path: file), encoding: .utf8)
}

/// What a fence of README.md may name. A test below holds that kotlin's and ts's blocks are compiled. The gate's step
/// readme builds swift's whose first line is a path and the one whose second says that it is Package.swift, and runs
/// the sh block that generates; it looks at no other of the two. What is no code is text.
private let languages = ["swift", "kotlin", "ts", "sh", "text"]

/// The lines between two fences of README.md.
private struct Block {
  /// What the fence names, one of languages where README.md has no fault.
  let language: Substring
  /// The line of README.md its first is on.
  let line: Int
  let lines: [Substring]
}

/// The blocks between two fences, and a fault for each fence that is not ``` at the start of its line, that begins a
/// block and names none of languages, or that begins one no fence ends: the tests would not look at what the block
/// holds. A block made by its indent alone, with no fence, is not looked for.
private func blocks(of readme: String) -> (found: [Block], faults: [String]) {
  var found: [Block] = []
  var faults: [String] = []
  var open: (marker: Substring, language: Substring, start: Int)?
  let lines = readme.split(separator: "\n", omittingEmptySubsequences: false)
  for (index, line) in lines.enumerated() {
    // before it an indent, the mark of a list's item or a quotation's; a block of ``` may hold ~~~
    guard let fence = line.firstMatch(of: /^((?:[\s>*+\-]|[0-9]+[.)])*)(```|~~~)(.*)/)?.output,
      open.map({ $0.marker == fence.2 }) ?? true
    else { continue }
    let place = "README.md:\(index + 1): \(line)"
    let isMisplaced = !fence.1.isEmpty || fence.2 != "```"
    if isMisplaced {
      faults.append(
        "\(place) is a fence that no test looks for: write it as ``` at the start of the line, and the block's other fence so too"
      )
    }
    if let (marker, language, start) = open, !fence.3.allSatisfy(\.isWhitespace) {
      faults.append(
        "README.md:\(start): \(marker)\(language) begins a block that no fence ends before \(place), which begins another: end it with \(marker) on a line of its own above that one"
      )
    } else if let (_, language, start) = open {
      found.append(Block(language: language, line: start + 1, lines: Array(lines[start..<index])))
      open = nil
      continue
    }
    open = (fence.2, fence.3, index + 1)
    if isMisplaced { continue }
    if fence.3.isEmpty {
      faults.append(
        "\(place) names no language, so no test looks at the block: write ```text where it is no code, and else its language, of \(languages.joined(separator: ", "))"
      )
    } else if !languages.contains(String(fence.3)) {
      faults.append(
        "\(place) names a language no test looks at: write one of \(languages.joined(separator: ", ")) and nothing after it, sh for a shell's commands and text for what is no code; for another language write in Tests/OneRPCTests/ReadmeTests.swift what holds its blocks, and its name in languages"
      )
    }
  }
  if let (marker, language, start) = open {
    faults.append(
      "README.md:\(start): \(marker)\(language) begins a block that no fence ends: end it with \(marker) on a line of its own"
    )
  }
  return (found, faults)
}

/// The files of the API whose schema is README.md's own blocks of Schema/v1/, which its Kotlin and TypeScript blocks
/// are compiled with.
func readmeAPI() throws -> [String: String] {
  let folder = "Schema/v1/"
  let sources = blocks(of: try text(of: "README.md")).found.compactMap { block in
    block.lines.first.flatMap { first in
      first.hasPrefix("// " + folder) && first.hasSuffix(".swift")
        ? (file: String(first.dropFirst(3)), text: block.lines.joined(separator: "\n") + "\n")
        : nil
    }
  }
  let schema = try schema(
    declarations(sources: sources.sorted { $0.file < $1.file }, notUTF8: []), schemaFolder: folder)
  let origin = "README.md's blocks of \(folder)"
  return [
    readmeKotlinAPIFile: kotlinText(
      schema, package: "app.readme", visibility: .public, pathPrefix: "v1/", schemaFolder: origin),
    readmeTypeScriptAPIFile: typeScriptText(schema, pathPrefix: "v1/", schemaFolder: origin),
  ]
}

/// A text in one line, as README.md and the layout of code break lines each in its own places.
private func inOneLine(_ text: some StringProtocol) -> String {
  text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

/// The texts of the string literals in code, each cut at what is interpolated into it, whose own literals are among
/// them. It reads Swift, Kotlin and TypeScript as the runtimes are written: a comment is left out, and a regular
/// expression with a quote in it would be taken for a string.
private func literals(in code: String) -> [String] {
  var rest = Substring(code)
  var found: [String] = []
  /// Reads code up to the bracket that closes what an interpolation opened, or to the end.
  func readCode(until end: Character?) {
    var depth = 0
    while let first = rest.first {
      if rest.hasPrefix("//") {
        rest = rest.drop { !$0.isNewline }
      } else if rest.hasPrefix("/*") {
        rest = rest.firstRange(of: "*/").map { rest[$0.upperBound...] } ?? ""
      } else {
        rest.removeFirst()
        switch first {
        case "\"", "`": readString(until: first)
        case "(", "{": depth += 1
        case ")", "}":
          if depth == 0, first == end { return }
          depth -= 1
        default: break
        }
      }
    }
  }
  func readString(until quote: Character) {
    var piece = ""
    defer { found.append(piece) }
    while let first = rest.popFirst() {
      if first == quote { return }
      if (first == "\\" && rest.first == "(") || (first == "$" && rest.first == "{") {
        found.append(piece)
        piece = ""
        readCode(until: rest.removeFirst() == "(" ? ")" : "}")
      } else if first == "$", rest.first?.isLetter == true {
        found.append(piece)
        piece = ""
        rest = rest.drop { $0.isLetter || $0.isNumber }
      } else if first == "\\", let escaped = rest.popFirst() {
        piece += [first, escaped]
      } else {
        piece.append(first)
      }
    }
  }
  readCode(until: nil)
  return found
}

/// Where README.md says in which words Kotlin's and TypeScript's why are not Swift's.
private let readmeSection = "## Why a body does not fit"
private let readmeParagraph = "Kotlin and TypeScript say the same words, but for these."

/// The other texts of Kotlin's and TypeScript's runtimes that are no whole text of Swift's: none has to stand in
/// README.md, each for the reason beside it.
private let noDifferences: [String: Set<String>] = [
  kotlinRuntimeFile: [
    // the names of the file's own types, and what an error or a request prints
    "OneRPCTime", "OneRPCLong", "OneRPCDouble", "OneRPCBoolean", "OneRPCRequest(",
    "OneRPCResponse(", "characters)",
    "'s input is not written as JSON: a Double in it is no number, or a time is outside the years -9999 to 9999",
    // thrown where a value is written, and taken for OneRPCUnwritableInput
    "a time is outside the years -9999 to 9999",
    // what the library's messages, a number and the compiler are read or told by
    #"\nJSON input:"#, #"(?s) at (?:path|element): ([$].*)"#, "at path:", "at path: $", #"\n"#,
    "eE",
    "-?(0|[1-9][0-9]*)([.][0-9]+)?([eE][+-]?[0-9]+)?", "REDUNDANT_VISIBILITY_MODIFIER",
    // Swift's words too, which stand in a longer text of its own
    "another number",
  ],
  typeScriptRuntimeFile: [
    // the errors' names, and what one prints before its why
    "OneRPCWireError", "OneRPCUnwritableInput", "OneRPCRefused", "OneRPCUnreadableAnswer",
    "'s input is not written:",
    // the field of an OneRPCUnknown, which write.known looks for
    "unknown",
    // what typeof gives, and what `a ${typeof value}` is cut to: APIClient.test.ts alone holds found a bigint, and that
    // README.md tells of it is held by nobody
    "boolean", "number", "object", "string", "a",
    // Swift's words too, which stand in a longer text of its own, or which it makes of two
    "another number", "a number JSON can hold", "NaN or an infinity",
    "an object with one of the keys (", "more than one of them",
  ],
]

struct ReadmeTests {
  /// Each is compiled there, by Gradle or by tsc, with the API of README.md's own schema.
  @Test func everyKotlinAndTypeScriptBlockStandsInAFileThatIsCompiled() throws {
    let found = blocks(of: try text(of: "README.md")).found
    for (language, file) in [("kotlin", readmeKotlinFile), ("ts", readmeTypeScriptFile)] {
      func unindented(_ lines: [Substring]) -> [String] {
        lines.map { $0.trimmingCharacters(in: .whitespaces) }
      }
      let compiled = unindented(
        try text(of: file).split(separator: "\n", omittingEmptySubsequences: false))
      let ofLanguage = found.filter { $0.language == language }
      #expect(!ofLanguage.isEmpty, "README.md has no block that begins ```\(language)")
      for block in ofLanguage {
        #expect(
          compiled.contains(unindented(block.lines)),
          """
          README.md's block at line \(block.line) does not stand in \(file), which compiles it: write these lines \
          there, indented as that file is, in place of the block's older copy where it has one, or write \
          README.md's as they are there:
          \(block.lines.joined(separator: "\n"))
          """)
      }
    }
  }

  @Test func everyFenceOfTheReadmeIsOneTheTestsRead() throws {
    for fault in blocks(of: try text(of: "README.md")).faults {
      Issue.record("\(fault)")
    }
  }

  @Test func aFenceTheTestsDoNotReadIsAFault() {
    func faults(_ first: String, _ last: String) -> [String] {
      blocks(of: "a\n\(first)\nval a = 1\n\(last)\nb\n").faults
    }
    for language in languages {
      #expect(faults("```\(language)", "```") == [], "\(language)")
    }
    for (first, last) in [
      ("  ```kotlin", "  ```"), ("~~~kotlin", "~~~"), ("- ```ts", "  ```"), ("1. ```ts", "   ```"),
      ("> ```ts", "> ```"),
    ] {
      let found = faults(first, last)
      #expect(found.count == 2, "\(first)")
      #expect(
        found.first?.hasPrefix("README.md:2: \(first) is a fence that no test looks for") == true)
    }
    for (first, words) in [
      ("```", "names no language"), ("```kt", "names a language no test looks at"),
      ("```kotlin title", "names a language no test looks at"),
      ("````kotlin", "names a language no test looks at"),
    ] {
      let found = faults(first, "```")
      #expect(found.count == 1, "\(first)")
      #expect(found.first?.hasPrefix("README.md:2: \(first) \(words)") == true)
    }
    // the block with no end is told, and not each fence after it
    let open = blocks(of: "```text\na\n\n```kotlin\nval a = 1\n```\n\n```ts\na\n```\n")
    #expect(open.found.map(\.language) == ["kotlin", "ts"])
    #expect(
      open.faults == [
        "README.md:1: ```text begins a block that no fence ends before README.md:4: ```kotlin, which begins another: end it with ``` on a line of its own above that one"
      ])
    let holding = blocks(of: "```text\n~~~\n```\n")
    #expect(holding.found.map(\.lines) == [["~~~"]])
    #expect(holding.faults == [])
    #expect(
      faults("```kotlin", "") == [
        "README.md:2: ```kotlin begins a block that no fence ends: end it with ``` on a line of its own"
      ])
  }

  /// What README.md says is told of a text, beside the block that reads it, is what a Kotlin test expects.
  @Test func whatTheReadmeSaysOfItsKotlinBlocksTextsIsWhatTheirTestsExpect() throws {
    let readme = inOneLine(try text(of: "README.md"))
    let stored =
      #/Of `([^`]+)`, `oneRPCWhyUnread` with `serializer<StoredNotes>\(\)` then says `([^`]+): ([^`:]+)`/#
    let told = try #require(
      readme.firstMatch(of: stored),
      "README.md has no sentence \"Of `<text>`, `oneRPCWhyUnread` with `serializer<StoredNotes>()` then says `<place>: <problem>`\" after the block of StoredNotes: write it so, or change this test with it"
    ).output
    let expected = #""""\#(told.1)""" to OneRPCMisfit("\#(told.2)", "\#(told.3)")"#
    #expect(
      inOneLine(try text(of: kotlinClientTests)).contains(expected),
      "README.md says what is told of \(told.1), and no test of \(kotlinClientTests) expects it: write \(expected) there, or README.md's sentence as the test has it"
    )
    let logged = try #require(
      readme.firstMatch(of: #/It logs `([^`]+)`/#),
      "README.md has no sentence \"It logs `<line>`\" after the block that logs why the catalog is not read: write it so, or change this test with it"
    ).output.1
    #expect(
      try text(of: readmeKotlinFile).contains("\"\(logged)\""),
      "README.md says its block logs \(logged), and no test of \(readmeKotlinFile) expects it: write \"\(logged)\" there, or README.md's sentence as the test has it"
    )
  }

  @Test func eachTextOfAProblemThatSwiftHasNotStandsInTheReadme() throws {
    let readme = try text(of: "README.md")
    let start = try #require(
      readme.range(of: "\n\(readmeSection)\n"), "README.md has no section \(readmeSection)")
    let section = readme[start.upperBound...].components(separatedBy: "\n## ")[0]
    let paragraph = try #require(
      section.components(separatedBy: "\n\n").first { $0.hasPrefix(readmeParagraph) },
      "README.md's section \(readmeSection) has no paragraph that begins \"\(readmeParagraph)\"")
    // what stands between backquotes: a text's words may stand in the prose with another meaning
    let told = inOneLine(paragraph).split(separator: "`", omittingEmptySubsequences: false)
      .enumerated().filter { !$0.offset.isMultiple(of: 2) }.map { String($0.element) }
    // whole texts: a part of one of Swift's is no text of its own, as array is none for an array
    func texts(in code: String) -> Set<String> {
      Set(literals(in: code).map { $0.trimmingCharacters(in: .whitespaces) })
    }
    let swift = texts(in: apiRuntime + serverRuntime)
    for (file, end) in [
      (kotlinRuntimeFile, kotlinRuntimeEnd), (typeScriptRuntimeFile, typeScriptRuntimeEnd),
    ] {
      let runtime = try text(of: file).components(separatedBy: end)[0]
      let own = texts(in: runtime).subtracting(swift).filter { $0.contains(where: \.isLetter) }
      let others = try #require(noDifferences[file])
      for text in own.subtracting(others).sorted() {
        #expect(
          told.contains { $0.contains(text) },
          """
          \(file) has the text "\(text)", which Swift's runtimes have not and README.md does not tell: write it in \
          README.md under "\(readmeSection)", in the paragraph that begins "\(readmeParagraph)", between backquotes and \
          with what it is told of. Where no why ever tells it, or Swift says the same words by a longer text or by two, \
          write it in noDifferences of Tests/OneRPCTests/ReadmeTests.swift, beside the others of its reason
          """)
      }
      #expect(
        others.subtracting(own).sorted() == [],
        "noDifferences of Tests/OneRPCTests/ReadmeTests.swift holds texts that \(file) has no more, or that Swift's runtimes have now: take each out"
      )
    }
  }

  @Test func theLiteralsOfCodeAreItsTextsCutAtWhatIsInterpolated() {
    let code = #"""
      let a = "one" // "no"
      /* "nor this" */ let b = "two \(c ? "three" : f("}")) four" + `five ${g({ h: "six" })} $seven` + "$i.j \" \\"
      """#
    #expect(
      literals(in: code) == [
        "one", "two ", "three", "}", " four", "five ", "six", " ", "", "", #".j \" \\"#,
      ])
  }
}
