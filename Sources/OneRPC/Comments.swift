import SwiftSyntax

/// The /// lines on a declaration, each as it is written after its ///.
func comment(on declaration: some SyntaxProtocol) -> [String] {
  runs(in: declaration.leadingTrivia, at: declaration.position).attached?.lines ?? []
}

/// A comment a reader of the schema takes for one the generated files hold, and they do not.
func commentFaults(in tree: SourceFileSyntax, lines: SourceLocationConverter) -> [Fault] {
  var faults: [Fault] = []
  func refuse(_ text: String, at position: AbsolutePosition) {
    faults.append(Fault(text, at: SchemaPlace(lines.location(for: position))))
  }
  for token in tree.tokens(viewMode: .sourceAccurate) {
    let before = runs(in: token.leadingTrivia, at: token.position)
    // the trivia after a token is the rest of its line
    let after = runs(in: token.trailingTrivia, at: token.endPositionBeforeTrailingTrivia)
    var stray = before.stray + after.stray + [after.attached].compactMap(\.self)
    if let attached = before.attached, !beginsCommentedDeclaration(token) {
      stray.append(attached)
    }
    for run in stray {
      refuse(
        "the comment `///\(run.lines[0])` is on no struct, field or method, and no enum or case of one, so no generated file holds it; write it on the lines right above one, with no blank line between, or with // for a note the schema alone holds",
        at: run.position)
    }
    for block in before.blocks + after.blocks {
      refuse(
        "a comment is written /** */; write each line of it with ///, or with // for a note the schema alone holds",
        at: block)
    }
  }
  return faults
}

private struct Run {
  let position: AbsolutePosition
  var lines: [String]
}

/// The runs of /// lines in a token's trivia: the one that reaches the token, and those a blank line cuts off. A //
/// between two lines ends no run.
private func runs(in trivia: Trivia, at start: AbsolutePosition)
  -> (attached: Run?, stray: [Run], blocks: [AbsolutePosition])
{
  var position = start
  var run: Run?
  var stray: [Run] = []
  var blocks: [AbsolutePosition] = []
  var newlines = 0
  for piece in trivia {
    switch piece {
    case .docLineComment(let text):
      let line = String(text.unicodeScalars.dropFirst("///".count))
      run = Run(position: run?.position ?? position, lines: (run?.lines ?? []) + [line])
      newlines = 0
    case .docBlockComment:
      blocks.append(position)
      newlines = 0
    case .lineComment, .blockComment:
      newlines = 0
    case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
      newlines += count
      if newlines > 1, let cut = run {
        stray.append(cut)
        run = nil
      }
    default: break
    }
    position += piece.sourceLength
  }
  return (run, stray, blocks)
}

/// A declaration the schema's reader refuses counts as one: its own fault is enough.
private func beginsCommentedDeclaration(_ token: TokenSyntax) -> Bool {
  sequence(first: Syntax(token), next: \.parent).prefix { $0.position == token.position }
    .contains {
      $0.isProtocol((any DeclSyntaxProtocol).self) && !$0.is(ImportDeclSyntax.self)
        && !isCodingKeys($0)
    }
}

/// A struct's CodingKeys enum or a case of one: an enum of that name anywhere else is refused by its name.
private func isCodingKeys(_ declaration: Syntax) -> Bool {
  guard declaration.is(EnumDeclSyntax.self) || declaration.is(EnumCaseDeclSyntax.self) else {
    return false
  }
  let holders = sequence(first: declaration, next: \.parent).filter {
    $0.is(EnumDeclSyntax.self) || $0.is(StructDeclSyntax.self)
  }
  return (holders.first?.as(EnumDeclSyntax.self)?.name.text).map(withoutBackticks) == "CodingKeys"
    && holders.dropFirst().first?.is(StructDeclSyntax.self) == true
}
