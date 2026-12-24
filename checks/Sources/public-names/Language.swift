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

  /// scope is what the declaration stands in, nil at the top of the file.
  func refusal(of gone: Gone, in files: String, scope: Declaration?, since version: String)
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
    let texts = ways.isEmpty ? [old.text] : ways
    let declarations = texts.compactMap { declaration(telling: old, text: $0, in: scope) }
    guard declarations.count == texts.count else {
      return "\(start) No declaration can say that of it: keep it as it was"
    }
    return
      "\(start) Have it take its calls again, or write in \(sources):\n\(declarations.joined(separator: "\n"))"
  }

  /// The declaration to write in the place of one that is gone. Nil where none can tell a call of it.
  private func declaration(telling old: Declaration, text: String, in scope: Declaration?)
    -> String?
  {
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
    case .typeScript:
      let isInAClass = scope?.text.contains(#/^(abstract )?class /#) == true
      let word = #""write <the new name>""#
      if let read = parts(text), text.contains(/^((static|function) )*("[^"]*"|[^ (:?=]+)\(/) {
        if name == "constructor" {
          let given = read.parameters + [#"renamed: "write <the new call>""#]
          return "constructor(\(given.joined(separator: ", ")));"
        }
        let given = [#"this: "write <the new call>""#] + read.parameters
        let call = "\(read.head)(\(given.joined(separator: ", "))): never"
        return scope == nil
          ? "export declare \(call);"
          : isInAClass ? #"\#(call) { throw new Error("no call of it compiles"); }"# : "\(call);"
      }
      if name.hasPrefix("namespace ") { return nil }
      if name.hasPrefix("type ") { return "export \(name) = \(word);" }
      if scope == nil { return "export declare const \(name): new (renamed: \(word)) => never;" }
      return "\(isInAClass ? "declare " : "")readonly \(name): \(word);"
    }
  }
}

extension Declaration {
  /// This way to call it, as its language writes it, with no name of a parameter where a call hangs on none.
  fileprivate var asWritten: String {
    "\(head)(\((parameters ?? []).map(\.text).joined(separator: ", ")))\(tail)"
  }
}
