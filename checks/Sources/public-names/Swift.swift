import Foundation

/// The declarations of a Swift module, of the symbol graphs that swiftc writes as it compiles it, which hold none that is
/// unavailable: so the last version's list has no name that was gone in it already.
func swiftDeclarations(graphs: [Data]) throws -> [Declaration] {
  try graphs.flatMap { try JSONDecoder().decode(SymbolGraph.self, from: $0).declarations }
}

/// What this commit's text is compiled as, so that the graph holds what is unavailable too, and as nothing else is marked: an
/// ordinary deprecation is of the domain "*", and a call of it compiles.
func swiftWithTheUnavailableTold(_ text: String) -> String {
  text.replacing(/@available\(\s*\*, unavailable/, with: "@available(swift, deprecated: 1.0")
}

private struct SymbolGraph: Decodable {
  struct Symbol: Decodable {
    struct Identifier: Decodable { let precise: String }
    struct Fragment: Decodable {
      let kind: String
      let spelling: String
    }
    struct Availability: Decodable {
      let domain: String?
      let message: String?
      let renamed: String?
    }
    let identifier: Identifier
    let pathComponents: [String]
    let declarationFragments: [Fragment]
    let availability: [Availability]?
  }
  struct Relationship: Decodable {
    let kind: String
    let source: String
    let targetFallback: String?
  }
  let symbols: [Symbol]
  let relationships: [Relationship]

  var declarations: [Declaration] {
    // what a protocol of the library's gives a type is there as long as the type conforms to it
    let own = symbols.filter { !$0.identifier.precise.contains("::SYNTHESIZED::") }
    let paths = Dictionary(
      own.map { ($0.identifier.precise, $0.path) }, uniquingKeysWith: { first, _ in first })
    let conformances = relationships.compactMap { relationship -> Declaration? in
      guard relationship.kind == "conformsTo", let path = paths[relationship.source],
        let name = relationship.targetFallback, name != "Swift.SendableMetatype"
      else { return nil }
      let text = "extension \(path.joined(separator: ".")): \(name)"
      return Declaration(
        path: path + [": \(name)"], text: text, isTold: false, head: text, parameters: nil,
        tail: "",
        isSettable: false)
    }
    return own.compactMap(\.declaration) + conformances
  }
}

extension SymbolGraph.Symbol {
  /// The labels of a function are its parameters' to compare.
  fileprivate var path: [String] {
    pathComponents.map { name in
      guard name.first != "(", let labels = name.firstIndex(of: "(") else { return name }
      return String(name[..<labels])
    }
  }

  /// Nil for one that is unavailable and has no words.
  fileprivate var declaration: Declaration? {
    let told = availability?.first { $0.domain == "Swift" }
    if let told, told.message == nil, told.renamed == nil { return nil }
    let text = declarationFragments.map(\.spelling).joined()
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    // no call hangs on the name that a parameter has inside
    var compared = ""
    for fragment in declarationFragments {
      if fragment.kind == "internalParam" {
        while compared.last == " " { compared.removeLast() }
      } else {
        compared += fragment.spelling
      }
    }
    // a constant is read as a property that has a getter alone
    let isSettable = compared.contains(/^(static )?var [^{]*(\{ get set \})?$/)
    compared = compared.replacing(#/^(static )?let /#) { "\($0.1 ?? "")var " }
      .replacing(#/ \{ get( set)? \}$/#, with: "")
    let read = parts(compared)
    return Declaration(
      path: path, text: text, isTold: told != nil,
      head: read?.head ?? compared,
      parameters: read?.parameters.map { parameter in
        let halves = parameter.split(separator: " = ", maxSplits: 1)
        return Parameter(
          text: halves.first.map(String.init) ?? "", isOptional: halves.count == 2,
          isNamed: !parameter.hasPrefix("_:"))
      }, tail: read?.tail ?? "", isSettable: isSettable)
  }
}
