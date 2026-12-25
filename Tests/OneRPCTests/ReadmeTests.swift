import Foundation
import Testing

@testable import OneRPC

private let readmeSwiftAPIFile = "integration/swift/Sources/Readme/API.generated.swift"
private let readmeSwiftServerFile =
  "integration/swift/Sources/ReadmeServer/API.server.generated.swift"
private let readmeKotlinAPIFile =
  "integration/kotlin/src/test/kotlin/app/readme/Api.generated.kt"
private let readmeKotlinFile = "integration/kotlin/src/test/kotlin/app/readme/ReadmeTest.kt"
private let readmeTypeScriptAPIFile = "integration/typescript/src/readme/api/API.generated.ts"
private let readmeTypeScriptFile = "integration/typescript/src/readme/client.ts"
/// The files that hold README.md's blocks of a language, each compiled by the gate: Swift's by integration/swift's build and
/// the module's, Kotlin's by Gradle and TypeScript's by tsc. This is the one list of them.
private let filesOfBlocks = [
  (
    language: "swift",
    files: [
      "integration/swift/Sources/ReadmeBlocks/Client.swift",
      "integration/swift/Sources/ReadmeBlocks/Server.swift",
      "Tests/AcceptanceTests/ReadmeVersions.swift",
    ]
  ), (language: "kotlin", files: [readmeKotlinFile]),
  (language: "ts", files: [readmeTypeScriptFile]),
]
private let kotlinClientTests = "integration/kotlin/src/test/kotlin/app/api/ApiClientTest.kt"

private func text(of file: String) throws -> String {
  try String(contentsOf: root.appending(path: file), encoding: .utf8)
}

/// What a fence of README.md may name. A test below holds that each block of swift, kotlin and ts stands in a file that is
/// compiled, or is a file of the package that the gate's step readme makes: there `generate` reads those of Schema/v1/, which
/// no compiler does, and the others are compiled. That step runs the sh block that generates, and looks at no other of sh.
/// What is no code is text.
private let languages = ["swift", "kotlin", "ts", "sh", "text"]

/// The lines between two fences of README.md.
private struct Block {
  /// What the fence names, one of languages where README.md has no fault.
  let language: Substring
  /// The line of README.md its first is on.
  let line: Int
  let lines: [Substring]

  /// Whether it is a file of the package that the gate's step readme makes, which takes it of a block of swift alone: one
  /// of the schema, which `generate` reads there and no compiler does, one of the generate program's or of its test's,
  /// which are compiled, each by its first line, or the manifest by its second. A path that is in no target's folder would
  /// be written there and looked at by nobody.
  var isFileOfTheConsumers: Bool {
    guard language == "swift" else { return false }
    return lines.first?.contains(
      /^\/\/ (?:Schema\/v1|Sources\/generate|Tests\/GenerateTests)\/[A-Za-z0-9]+\.swift$/) == true
      || lines.dropFirst().first?.hasPrefix("// Package.swift:") == true
  }
}

/// The blocks between two fences, and a fault for each fence that is not ``` at the start of its line, that begins a
/// block and names none of languages, or that begins one no fence ends: the tests would not look at what the block
/// holds. In a block only a line of ``` with no more than three spaces before it is a fence, as in Markdown, so a comment
/// may hold a sample with fences of its own.
/// A block with no fence, made by its indent alone or by HTML's <pre>, is not looked for.
private func blocks(of readme: String) -> (found: [Block], faults: [String]) {
  var found: [Block] = []
  var faults: [String] = []
  var open: (language: Substring, start: Int)?
  let lines = readme.split(separator: "\n", omittingEmptySubsequences: false)
  for (index, line) in lines.enumerated() {
    let place = "README.md:\(index + 1): \(line)"
    guard line.hasPrefix("```") else {
      if let above = open, line.contains(/^ {1,3}```+\s*$/) {
        faults.append(
          "\(place) ends the block of line \(above.start) in Markdown, whose readers take what follows for text: write it as ``` at the start of the line"
        )
        found.append(
          Block(
            language: above.language, line: above.start + 1,
            lines: Array(lines[above.start..<index])))
        open = nil
        continue
      }
      // before it an indent, the mark of a list's item or a quotation's
      if open == nil, line.contains(/^(?:[\s>*+\-]|[0-9]+[.)])*(?:```|~~~)/) {
        faults.append(
          "\(place) is a fence that no test looks for: write it as ``` at the start of the line, and the block's other fence so too"
        )
      }
      continue
    }
    let language = line.dropFirst(3)
    if let above = open {
      if language.allSatisfy(\.isWhitespace) {
        let held = Array(lines[above.start..<index])
        found.append(Block(language: above.language, line: above.start + 1, lines: held))
        open = nil
        continue
      }
      faults.append(
        "README.md:\(above.start): ```\(above.language) begins a block that no fence ends before \(place), which begins another: end it with ``` on a line of its own above that one"
      )
    }
    open = (language, index + 1)
    if !languages.contains(String(language)) {
      let named = language.isEmpty ? "no language" : "a language no test looks at"
      faults.append(
        "\(place) names \(named): write one of \(languages.joined(separator: ", ")) and nothing after it, sh for a shell's commands and text for what is no code; for another language write in Tests/OneRPCTests/ReadmeTests.swift what holds its blocks, and its name in languages"
      )
    }
  }
  if let (language, start) = open {
    faults.append(
      "README.md:\(start): ```\(language) begins a block that no fence ends: end it with ``` on a line of its own"
    )
  }
  return (found, faults)
}

/// The lines of a file of code behind which a block of README.md is found all the same and no compiler refuses what is wrong
/// in it, each with its number and with what stands there. A string of several lines opens on a line with an odd count of
/// its marks, and a Swift regular expression of several lines by #/ at a line's end. Kotlin's Suppress lets a block call a
/// name that is deprecated as an error, as one taken out of the runtime is, and TypeScript's comments of @ts- let one pass
/// with any error of its types. An import that Linux alone has is the one line that an #if may hold.
private func whatHidesABlock(in code: String) -> [String] {
  let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
  func holdsTheImportAlone(from index: Int) -> Bool {
    lines[index...].prefix(3).map { $0.trimmingCharacters(in: .whitespaces) } == [
      "#if canImport(FoundationNetworking)", "import FoundationNetworking", "#endif",
    ]
  }
  return lines.enumerated().compactMap { index, line in
    let hidden: String? =
      if line.contains(/\/\*/.matchingSemantics(.unicodeScalar)) {
        "a comment that may have several lines: write it with //"
      } else if line.contains(/^\s*#(?:if|elseif|else)\b/),
        !holdsTheImportAlone(from: index)
      {
        "a condition of the build: take it away from around what it holds"
      } else if [/"""/, /`/].contains(where: {
        line.matches(of: $0.matchingSemantics(.unicodeScalar)).count % 2 == 1
      }) {
        "a string of several lines: write it in one line"
      } else if line.contains(/#\/\s*$/) {
        "a regular expression of several lines: write it in one line"
      } else if line.contains(/Suppress/) {
        "an annotation that silences the compiler: take it away, and mend what the compiler then says"
      } else if line.contains(/@ts-(?:ignore|expect-error|nocheck)/) {
        "a comment that silences the compiler: take it away, and mend what the compiler then says"
      } else {
        nil
      }
    return hidden.map { "\(index + 1): \(line): \($0)" }
  }
}

/// The files of the API whose schema is README.md's own blocks of Schema/v1/, which its Swift, Kotlin and TypeScript
/// blocks are compiled with.
func readmeAPI() throws -> [String: String] {
  let folder = "Schema/v1/"
  let sources = blocks(of: try text(of: "README.md")).found.compactMap { block in
    block.lines.first.flatMap { first in
      block.isFileOfTheConsumers && first.hasPrefix("// " + folder)
        ? (file: String(first.dropFirst(3)), text: block.lines.joined(separator: "\n") + "\n")
        : nil
    }
  }
  let schema = try schema(
    declarations(sources: sources.sorted { $0.file < $1.file }, notUTF8: []), schemaFolder: folder,
    released: nil)
  let origin = "README.md's blocks of \(folder)"
  let runtimes = try runtimesRead()
  return [
    readmeSwiftAPIFile: swiftText(
      schema, pathPrefix: "v1/", schemaFolder: origin, runtime: runtimes.api),
    readmeSwiftServerFile: serverText(
      schema, module: "Readme", schemaFolder: origin, runtime: runtimes.server),
    readmeKotlinAPIFile: kotlinText(
      schema, package: "app.readme", visibility: .public, pathPrefix: "v1/", schemaFolder: origin,
      runtimes: runtimes),
    readmeTypeScriptAPIFile: typeScriptText(
      schema, pathPrefix: "v1/", schemaFolder: origin, runtime: runtimes.typeScript),
  ]
}

/// A text in one line, as README.md and the layout of code break lines each in its own places.
private func inOneLine(_ text: some StringProtocol) -> String {
  text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

/// The texts of the string literals in code, each cut at what is interpolated into it, whose own literals are among
/// them. It reads Swift, Kotlin and TypeScript as the runtimes are written: a comment is left out, and so is one character
/// between two ', which a text is looked at for. More between them is a string of TypeScript's, whose layout keeps the ' of
/// one that holds a ". A regular expression with a quote in it would be taken for a string.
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
        case "'": readBetweenApostrophes()
        case "(", "{": depth += 1
        case ")", "}":
          if depth == 0, first == end { return }
          depth -= 1
        default: break
        }
      }
    }
  }
  /// Nothing is interpolated there.
  func readBetweenApostrophes() {
    var piece = ""
    var length = 0
    while let first = rest.popFirst(), first != "'" {
      piece.append(first)
      if first == "\\", let escaped = rest.popFirst() { piece.append(escaped) }
      length += 1
    }
    if length > 1 { found.append(piece) }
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
        rest = rest.drop { $0.isLetter || $0.isNumber || $0 == "_" }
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
    "OneRPCResponse(", "characters)", "OneRPCUnwritableInput:", "OneRPCRefused:",
    "OneRPCUnreadableAnswer:", "OneRPCUnreadableJson:",
    // thrown to an app that gives a type to another format, and told by no why
    "a type of OneRPC's is written and read as JSON alone, and",
    "is of another format: use OneRPCJson",
    // what the library's messages, a number and the compiler are read or told by
    #"\nJSON input:"#, #"(?s) at (?:path|element): ([$].*)"#, "at path:", "at path: $",
    "eE",
    // the white space of JSON that a look at the brackets and quotes steps over
    #"\t\r\n"#,
    "-?(0|[1-9][0-9]*)([.][0-9]+)?([eE][+-]?[0-9]+)?", "REDUNDANT_VISIBILITY_MODIFIER",
    // Swift's words too, which it makes of two texts, or of a type's size, or
    // that stand in a longer text of its own
    "another number", "not read, by an error of type", "a whole number from -2^63 to 2^63 - 1",
    // what the compiler says of a name that was taken out
    #"write oneRPCRead(text, serializer, \"the file catalog.json\") in place of this and of the OneRPCJson.decodeFromString whose error this was given, and catch (error: OneRPCUnreadableJson) there: error.why is the OneRPCMisfit that this gave; the comment of oneRPCRead says what to do with a JSON that it does not take, one nested deeper than"#,
  ],
  typeScriptRuntimeFile: [
    // the errors' names
    "OneRPCWireError", "OneRPCUnwritableInput", "OneRPCRefused", "OneRPCUnreadableAnswer",
    // the field of an OneRPCUnknown, which write.known looks for
    "unknown",
    // the white space of JSON that a look at the brackets and quotes steps over
    #"\t\r\n"#,
    // what typeof gives, and what `a ${typeof value}` is cut to: APIClient.test.ts alone holds found a bigint, and that
    // README.md tells of it is held by nobody
    "boolean", "number", "object", "string", "a",
    // Swift's words too, which stand in a longer text of its own, or which it makes of two
    "a number JSON can hold", "NaN or an infinity", "another number",
    "an object with one of the keys (", "more than one of them",
  ],
]

struct ReadmeTests {
  @Test func everyBlockOfCodeStandsInAFileThatIsCompiled() throws {
    let found = blocks(of: try text(of: "README.md")).found
    func unindented(_ lines: [Substring]) -> [String] {
      lines.map { $0.trimmingCharacters(in: .whitespaces) }
    }
    for (language, files) in filesOfBlocks {
      let compiled = try files.map { file in
        let code = try text(of: file)
        for line in whatHidesABlock(in: code) {
          Issue.record(
            "\(file):\(line), as a block of README.md that stands behind it is found by this test all the same, and no compiler refuses what is wrong in it"
          )
        }
        return unindented(code.split(separator: "\n", omittingEmptySubsequences: false))
      }
      let ofLanguage = found.filter { $0.language == language }
      #expect(!ofLanguage.isEmpty, "README.md has no block that begins ```\(language)")
      for block in ofLanguage where !block.isFileOfTheConsumers {
        #expect(
          compiled.contains { $0.contains(unindented(block.lines)) },
          """
          README.md's block at line \(block.line) stands in no file that is compiled: write these lines in \
          \(files.joined(separator: " or ")), indented as that file is, in place of the block's older copy where it has \
          one, or write README.md's as they are there:
          \(block.lines.joined(separator: "\n"))
          """)
      }
    }
  }

  @Test(arguments: [
    ("/*", "*/", "a comment"), ("/** Of it.", " */", "a comment"),
    ("#if NEVER", "#endif", "a condition of the build"),
    ("  #if os(macOS)", "  #endif", "a condition of the build"),
    ("#else", "#endif", "a condition of the build"),
    ("#elseif os(macOS)", "#endif", "a condition of the build"),
    ("let text = \"\"\"", "  \"\"\"", "a string of several lines"),
    ("let text = #\"\"\"", "  \"\"\"#", "a string of several lines"),
    ("val text = \"\"\"a", "b\"\"\"", "a string of several lines"),
    ("const text = `", "`;", "a string of several lines"),
    ("let text = #/", "  /#", "a regular expression of several lines"),
    ("@Suppress(\"DEPRECATION_ERROR\")", "", "an annotation that silences the compiler"),
    ("@file:Suppress(\"DEPRECATION_ERROR\")", "", "an annotation that silences the compiler"),
    ("#if canImport(FoundationNetworking)", "#endif", "a condition of the build"),
    ("// @ts-nocheck", "", "a comment that silences the compiler"),
    ("  // @ts-ignore: it is", "", "a comment that silences the compiler"),
    ("// @ts-expect-error", "", "a comment that silences the compiler"),
  ])
  func whatHidesABlockFromTheCompilerIsAFault(first: String, last: String, what: String) {
    let found = whatHidesABlock(in: "a()\n\(first)\nb()\n\(last)\n")
    #expect(found.first?.hasPrefix("2: \(first): \(what)") == true, "\(found)")
  }

  @Test func whatHidesNoBlockIsNoFault() {
    let code = [
      "#if canImport(FoundationNetworking)", "  import FoundationNetworking", "#endif",
      "// a comment of one line", "let `in` = \"\"\"{\"a\":1}\"\"\"", "const path = `v1/${name}`;",
      "#expect(a)",
    ].joined(separator: "\n")
    #expect(whatHidesABlock(in: code) == [])
  }

  @Test func aBlockIsAFileOfTheConsumersOnlyWhereItsFenceIsOfSwift() {
    func areFiles(_ language: String) -> [Bool] {
      [
        "// Schema/v1/A.swift", "// Sources/generate/main.swift", "// tools\n// Package.swift: it",
        "// ../Schema/v1/A.swift", "// Schema/v1/../A.swift",
      ].flatMap { blocks(of: "```\(language)\n\($0)\n```\n").found.map(\.isFileOfTheConsumers) }
    }
    #expect(areFiles("swift") == [true, true, true, false, false])
    for language in languages where language != "swift" {
      #expect(areFiles(language) == [false, false, false, false, false], "\(language)")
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
    for last in ["  ```", " ```` "] {
      let found = blocks(of: "```kotlin\nval a = 1\n\(last)\n\n```ts\na\n```\n")
      #expect(found.found.map(\.language) == ["kotlin", "ts"])
      #expect(
        found.faults == [
          "README.md:3: \(last) ends the block of line 1 in Markdown, whose readers take what follows for text: write it as ``` at the start of the line"
        ])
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
    // a sample in a comment of the block's code
    let sample: [Substring] = ["/**", " * ```ts", " * a", " * ```", " */", "~~~"]
    let holding = blocks(of: "```ts\n\(sample.joined(separator: "\n"))\n```\n")
    #expect(holding.found.map(\.lines) == [sample])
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
      #/Of `([^`]+)`, `oneRPCRead` with `serializer<StoredNotes>\(\)` then says `[^`:]+: ([^`:]+): ([^`:]+)`/#
    let told = try #require(
      readme.firstMatch(of: stored),
      "README.md has no sentence \"Of `<text>`, `oneRPCRead` with `serializer<StoredNotes>()` then says `<name>: <place>: <problem>`\" after the block of StoredNotes: write it so, or change this test with it"
    ).output
    let expected = #""""\#(told.1)""" to misfit("\#(told.2)", "\#(told.3)")"#
    #expect(
      inOneLine(try text(of: kotlinClientTests)).contains(expected),
      "README.md says what is told of \(told.1), and no test of \(kotlinClientTests) expects it: write \(expected) there, or README.md's sentence as the test has it"
    )
    let logged = try #require(
      readme.firstMatch(of: #/It logs `([^`]+)`/#),
      "README.md has no sentence \"It logs `<line>`\" after the block that logs why the catalog is not read: write it so, or change this test with it"
    ).output.1
    let kotlin = try text(of: readmeKotlinFile)
    #expect(
      kotlin.contains("\"\(logged)\""),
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
    let runtimes = try runtimesRead()
    let swift = texts(in: runtimes.api + runtimes.server)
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

  @Test func howDeepABodyNestsIsOneNumberInEachRuntimeAndInTheReadme() throws {
    let bounds = try [
      "Sources/Runtime/API/Runtime.swift", kotlinRuntimeFile, typeScriptRuntimeFile,
    ]
    .map { file in
      let bound = /(?:mostNested|ONERPC_MOST_NESTED) = ([0-9]+)/
      return try String(
        #require(try text(of: file).firstMatch(of: bound), "\(file) has no bound").output.1)
    }
    #expect(Set(bounds).count == 1, "\(bounds)")
    let readme = inOneLine(try text(of: "README.md"))
    let told = readme.matches(
      of: /(?:nested deeper|no more) than ([0-9]+)(?:`| objects and arrays)/)
    #expect(told.count > 1)
    #expect(Set(told.map { String($0.output.1) }) == Set(bounds))
  }

  @Test func howLongANumberIsReadIsAsTheReadmeSays() throws {
    let kotlin = try text(of: kotlinRuntimeFile)
    let bound = try #require(kotlin.firstMatch(of: /ONERPC_LONGEST_WHOLE = ([0-9]+)/)).output.1
    let swift = try #require(
      try runtimesRead().api.firstMatch(of: /longestWithExponent = ([0-9]+)/)
    ).output.1
    let readme = inOneLine(try text(of: "README.md"))
    let ofKotlin = readme.matches(of: /in each spelling of no more than ([0-9]+) characters/)
    #expect(Set(ofKotlin.map(\.output.1)) == [bound])
    let ofSwift = readme.matches(of: /an exponent and more than ([0-9]+) characters/)
    #expect(Set(ofSwift.map(\.output.1)) == [swift])
    #expect(
      readme.matches(of: /[0-9]+ characters/).count == ofKotlin.count + ofSwift.count,
      "README.md says a number of characters in other words than these two, which this test holds to no bound: write it in the words of the bound it is of"
    )
  }

  @Test func howManyMarksATextMayHoldIsOneNumberInTheRuntimeInGenerateAndInTheReadme() throws {
    let bounds = try [apiRuntimeFile, "Sources/OneRPC/Wire.swift"].map { file in
      try String(
        #require(
          try text(of: file).firstMatch(of: /let mostMarks = ([0-9]+)/),
          "\(file) has no line let mostMarks = <the number>"
        ).output.1)
    }
    #expect(Set(bounds).count == 1, "\(bounds)")
    let told = inOneLine(try text(of: "README.md")).matches(of: /([0-9]+) combining marks/)
    #expect(told.count > 1)
    #expect(Set(told.map { String($0.output.1) }) == Set(bounds))
  }

  @Test func howManyLinksAreFollowedIsAsTheReadmeSays() throws {
    let bound = try #require(
      try text(of: "Sources/OneRPC/Generate.swift").firstMatch(of: /let mostLinks = ([0-9]+)/)
    ).output.1
    let told = inOneLine(try text(of: "README.md")).matches(of: /more than ([0-9]+) links/)
    #expect(told.map(\.output.1) == [bound])
  }

  @Test func theLiteralsOfCodeAreItsTextsCutAtWhatIsInterpolated() {
    let code = #"""
      let a = "one" // "no"
      /* "nor this" */ let b = "two \(c ? "three" : f("}")) four" + `five ${g({ h: "six" })} $seven` + "$i.j \" \\"
      if (d === '"' || d == '\\') "$NINE_NINE ten"
      if (d == '\'' || d == '\n') "eleven" + 'it is "twelve" ${g}, it\'s' + "thirteen"
      """#
    #expect(
      literals(in: code) == [
        "one", "two ", "three", "}", " four", "five ", "six", " ", "", "", #".j \" \\"#, "", " ten",
        "eleven", #"it is "twelve" ${g}, it\'s"#, "thirteen",
      ])
  }
}
