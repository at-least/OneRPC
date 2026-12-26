enum Language: CaseIterable {
  case swift, kotlin, typeScript

  init?(ofFile path: String) {
    guard let language = Self.allCases.first(where: { path.hasSuffix($0.ending) }) else {
      return nil
    }
    self = language
  }

  var ending: String {
    switch self {
    case .swift: ".swift"
    case .kotlin: ".kt"
    case .typeScript: ".ts"
    }
  }

  /// Whether the compiler prints the words of an overload that is declared as gone where another is live. tsc answers with
  /// what the live one takes.
  var tellsBesideALiveOne: Bool { self != .typeScript }

  /// Where what is written into every file stands, and where what a writer writes does.
  fileprivate var sources: String {
    switch self {
    case .swift:
      "Sources/Runtime/, or where a writer writes it, Sources/OneRPC/Swift.swift or Server.swift"
    case .kotlin:
      "integration/kotlin/src/runtime/kotlin/app/api/Runtime.kt, or where the writer writes it, Sources/OneRPC/Kotlin.swift"
    case .typeScript:
      "integration/typescript/src/Runtime.ts, or where the writer writes it, Sources/OneRPC/TypeScript.swift"
    }
  }

  /// last is what the file held, where what the declaration stands in is, and how a class was made.
  func refusal(of gone: Gone, in files: String, last: [Declaration], since version: String)
    -> String
  {
    let old = gone.old
    let ways = gone.ways.map(\.asWritten)
    let called = ways.isEmpty ? "" : ", called as \(ways.joined(separator: " or as "))"
    let start =
      "\(files): \(version) has \(old.path.joined(separator: ".")), written \(old.text)\(called), and now it is neither there as it was nor declared as gone with what to write in its place, so a project that moves up is told only that it does not compile."
    if gone.isDisplaced {
      return
        "\(start) What stands there now under its name leaves no place for such a declaration: keep what was there, and give the new one a name of its own"
    }
    // one of TypeScript's tells of each way at once
    let texts = ways.isEmpty || self == .typeScript ? [old.text] : ways
    let declarations = texts.compactMap { declaration(telling: old, text: $0, in: last) }
    guard declarations.count == texts.count else {
      return "\(start) No declaration can say that of it: keep it as it was"
    }
    return
      "\(start) Have it take its calls again, or write in \(sources):\n\(declarations.joined(separator: "\n"))"
  }

  /// The declaration to write in the place of one that is gone. Nil where none can tell a call of it.
  private func declaration(telling old: Declaration, text: String, in last: [Declaration])
    -> String?
  {
    let scope = last.first { $0.path == old.path.dropLast() }
    let name = old.path.last ?? ""
    switch self {
    case .swift:
      let words = #"@available(*, unavailable, message: "write <the new call>")"#
      if text.hasPrefix("extension ") { return "\(words)\n\(text) {}" }
      if text.hasPrefix("case ") { return "\(words)\n\(text)" }
      let isType = text.contains(#/^(struct|class|enum|protocol|actor) /#)
      let body =
        isType ? " {}" : text.hasPrefix("typealias ") ? "" : #" { fatalError("unavailable") }"#
      let written =
        "public "
        + text.replacing(#/^(static )?let /#) { "\($0.1 ?? "")var " }
        .replacing(#/ \{ get( set)? \}$/#, with: "") + body
      guard let scope, scope.text.hasPrefix("protocol ") else { return "\(words)\n\(written)" }
      // a protocol's own members are none of them unavailable
      return
        "extension \(scope.path.joined(separator: ".")) {\n  \(words)\n  \(written)\n}"
    case .kotlin:
      if name.hasPrefix(": ") { return nil }
      let given = text.replacing(" = …", with: " = <the default it had>")
      let gone = #"error("no call of it compiles")"#
      let written =
        if text == name {
          text
        } else if name == "constructor" {
          "public \(given) : this(<what it takes now>)"
        } else if text.contains(#/^(suspend )?fun /#) {
          "public \(given) = \(gone)"
        } else if text.contains(#/^va[lr] /#) {
          "public val \(text.dropFirst(4)) get() = \(gone)"
        } else {
          "public \(text)"
        }
      return
        "@kotlin.Deprecated(\"write <the new call>\", level = kotlin.DeprecationLevel.ERROR)\n\(written)"
    case .typeScript: return old.typeScriptTelling(in: scope, of: last)
    }
  }
}

extension Declaration {
  /// This way to call it, as its language writes it, with no name of a parameter where a call hangs on none.
  fileprivate var asWritten: String {
    "\(head)(\((parameters ?? []).map(\.text).joined(separator: ", ")))\(tail)"
  }
}
