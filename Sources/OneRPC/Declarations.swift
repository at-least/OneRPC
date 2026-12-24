import Foundation
import SwiftDiagnostics
import SwiftParser
import SwiftParserDiagnostics
import SwiftSyntax

extension SchemaPlace {
  init(_ location: SourceLocation) {
    self.init(file: location.file, line: location.line)
  }
}

enum StructName: Hashable, CustomStringConvertible {
  case shared(String)
  case part(Part, of: String)

  var description: String {
    switch self {
    case .shared(let name): name
    case .part(let part, let method): "\(method).\(part.rawValue)"
    }
  }

  var own: String {
    switch self {
    case .shared(let name): name
    case .part(let part, _): part.rawValue
    }
  }
}

enum Part: String {
  case input = "Input"
  case output = "Output"
}

enum Inheritance: Equatable {
  case nothing
  case errorBody
  case document
  case other([String])

  fileprivate init(_ written: [String]) {
    self =
      switch written {
      case []: .nothing
      case ["Error"]: .errorBody
      case ["Document"]: .document
      default: .other(written)
      }
  }

  var written: [String] {
    switch self {
    case .nothing: []
    case .errorBody: ["Error"]
    case .document: ["Document"]
    case .other(let written): written
    }
  }

  fileprivate var namesError: Bool {
    guard case .other(let written) = self else { return false }
    return written.contains { $0 == "Error" || endsByBytes($0, in: ".Error") }
  }
}

struct StructDeclaration {
  let name: StructName
  let place: SchemaPlace
  let comment: [String]
  var inheritance = Inheritance.nothing
  var properties: [Property] = []
  var codingKeys: [EnumCase]?
  var kind = Kind.structure

  enum Kind {
    case structure
    case knownValues([EnumCase])
    /// Each case holds a schema struct.
    case choice([EnumCase])
  }

  func codingKey(of property: Property) -> EnumCase? {
    codingKeys?.first { $0.name == property.name }
  }

  /// The types of its fields or its cases, as they are written.
  var typesHeld: [WrittenType] {
    guard case .choice(let cases) = kind else {
      return properties.compactMap(\.typeWithText?.type)
    }
    return cases.flatMap(\.held).map(\.typeWithText.type)
  }

  /// The field's name on the wire: the raw value of its case in CodingKeys, or its own name. nil for a raw value that is
  /// no plain string.
  func jsonName(of property: Property) -> String? {
    codingKey(of: property).map(\.value) ?? property.name
  }
}

enum Marker: String, CaseIterable {
  case signedIn = "SignedIn"
  case signedOut = "SignedOut"
  case get = "Get"

  static func written(for name: String) -> String {
    let others = allCases.dropFirst().map { "or : \($0.rawValue)" }.joined(separator: ", ")
    return "enum \(name): \(allCases[0].rawValue) (\(others))"
  }
}

private func knownValuesWritten(for name: String) -> String {
  "enum \(name): String { case a, b }"
}

func choiceWritten(for name: String) -> String {
  "enum \(name) { case a(Struct), b(Other) }"
}

struct MethodDeclaration {
  let name: String
  let place: SchemaPlace
  let comment: [String]
  var marker: Marker?
  var input: StructDeclaration?
  var output: StructDeclaration?

  /// Whether Kotlin's file has a class of its name, which holds those of its Input and its Output that have a field.
  var hasAClass: Bool {
    [input, output].contains { $0?.properties.isEmpty == false }
  }
}

struct Property {
  let name: String
  let place: SchemaPlace
  let comment: [String]
  let isEscaped: Bool
  /// nil where none is written after the field's own name.
  let typeWithText: TypeWithText?
  /// The type a refusal gives a field that has none written: the one Swift gives it, the next in its var, or Type.
  let typeToWrite: String
  let attributes: [String]
}

/// A type and its text in the schema, which a refusal quotes.
struct TypeWithText {
  let type: WrittenType
  let text: String

  fileprivate init(_ type: TypeSyntax) {
    self.type = WrittenType(type)
    text = type.trimmedDescription
  }
}

struct EnumCase {
  let name: String
  let isEscaped: Bool
  let comment: [String]
  let rawValue: RawValue
  let held: [Held]
  let place: SchemaPlace

  /// The string on the wire.
  func wireValue() throws(Wrong) -> String {
    switch rawValue {
    case .none: return name
    case .string(let value, written: _): return value
    case .other(written: let raw):
      throw Wrong(
        text:
          "has the raw value \(raw); write one string literal with no backslash and no interpolation"
      )
    }
  }

  /// The wire value, or nil for a raw value that is no plain string.
  var value: String? { try? wireValue() }

  /// What stands between a case's parentheses; isPlain for a type alone, with no label and no default.
  struct Held {
    let typeWithText: TypeWithText
    let isPlain: Bool
  }
}

/// What stands for a case's raw value. Its text as it is written, quotes and all, is what a refusal quotes.
enum RawValue: Equatable {
  /// None is written.
  case none
  case string(String, written: String)
  /// Anything else than one plain string literal: a number, an interpolation, a backslash.
  case other(written: String)

  var written: String? {
    switch self {
    case .none: nil
    case .string(_, let written), .other(let written): written
    }
  }

  fileprivate init(_ expression: ExprSyntax?) {
    guard let expression else {
      self = .none
      return
    }
    let written = expression.trimmedDescription
    guard let literal = expression.as(StringLiteralExprSyntax.self), literal.segments.count == 1,
      let segment = literal.segments.first?.as(StringSegmentSyntax.self),
      // by scalars: a backslash with a combining mark after it is no Character of its own
      !segment.content.text.unicodeScalars.contains("\\")
    else {
      self = .other(written: written)
      return
    }
    self = .string(segment.content.text, written: written)
  }
}

indirect enum WrittenType: Equatable {
  case string
  case bool
  case int
  case int64
  case double
  case date
  case named(String)
  case list(WrittenType)
  case optional(WrittenType)
  case methodPart
  case other

  fileprivate init(_ type: TypeSyntax) {
    if let optional = type.as(OptionalTypeSyntax.self) {
      self = .optional(WrittenType(optional.wrappedType))
    } else if let array = type.as(ArrayTypeSyntax.self) {
      self = .list(WrittenType(array.element))
    } else if let identifier = type.as(IdentifierTypeSyntax.self),
      identifier.genericArgumentClause == nil
    {
      self = WrittenType(name: identifier.name.text)
    } else {
      self = Self.namesMethodPart(Syntax(type)) ? .methodPart : .other
    }
  }

  private static func namesMethodPart(_ node: Syntax) -> Bool {
    if let member = node.as(MemberTypeSyntax.self), Part(rawValue: member.name.text) != nil {
      return true
    }
    return node.children(viewMode: .sourceAccurate).contains { namesMethodPart($0) }
  }

  var names: [String] {
    switch self {
    case .named(let name): [name]
    case .optional(let inner), .list(let inner): inner.names
    case .string, .bool, .int, .int64, .double, .date, .methodPart, .other: []
    }
  }

  /// The type with one ? taken off, and whether it had one.
  var withoutOptional: (type: WrittenType, isOptional: Bool) {
    if case .optional(let inner) = self { (inner, true) } else { (self, false) }
  }

  private init(name: String) {
    switch name {
    case "String": self = .string
    case "Bool": self = .bool
    case "Int": self = .int
    case "Int64": self = .int64
    case "Double": self = .double
    case "Date": self = .date
    default: self = .named(name)
    }
  }
}

struct Unread {
  enum Name: Equatable {
    case one(String)
    case any
  }

  enum Could {
    case beMethod
    case beErrorBody
    case holdFields
  }

  let name: Name
  let could: Set<Could>

  fileprivate init(name: Name, could: Set<Could>) {
    self.name = name
    self.could = could
  }
}

struct Declarations {
  var structs: [StructDeclaration] = []
  var methods: [MethodDeclaration] = []
  var faults: [Fault] = []
  private(set) var unread: [Unread] = []
  /// The methods, structs and enums that are not read whole, by their names with no backticks ("Put", "Put.Input"), each
  /// with what to write first, as a refusal says it: what is not read may hold a name, or what a name is on the wire.
  private var toWriteFirst: [String: String] = [:]
  /// The same of each whose CodingKeys alone is not read whole. An extension's owner may turn out a method or an enum.
  private var keysToWriteFirst: [String: String] = [:]
  /// The same of every declaration, where a file cannot be read: it may hold the CodingKeys of a struct of another file.
  fileprivate var toWriteBeforeAny: String?
  /// Each extension, with the declaration whose CodingKeys it holds or extends.
  fileprivate var extensions: [(ofKeysOf: String?, fault: String, place: SchemaPlace)] = []

  fileprivate mutating func refuse(_ name: Unread.Name, could: Set<Unread.Could>, by fault: Fault) {
    faults.append(fault)
    unread.append(Unread(name: name, could: could))
  }

  /// A file that is not read, or what stands under #if: any declaration may be in it.
  fileprivate mutating func leaveAnythingUnread() {
    unread.append(Unread(name: .any, could: [.beMethod, .beErrorBody, .holdFields]))
  }

  /// What stands under #if is not read, and may hold a struct that nothing else does, declare one, or be the member
  /// that name is found to lack.
  fileprivate mutating func readNothingUnderIf(of members: [DeclSyntax], in name: String) {
    if members.contains(where: { $0.is(IfConfigDeclSyntax.self) }) {
      leaveAnythingUnread()
      toWriteFirst[withoutBackticks(name)] = "what \(name) holds with no #if"
    }
  }

  /// toWrite is what to write first, as a refusal says it.
  fileprivate mutating func leaveKeysUnread(of name: String, toWrite: String) {
    let name = withoutBackticks(name)
    keysToWriteFirst[name] = keysToWriteFirst[name] ?? toWrite
  }

  /// Those of each extension in a file, one under #if too, whose own refusal names no extension.
  fileprivate mutating func leaveKeysUnread(ofExtensionsIn node: Syntax, isUnderIf: Bool = false) {
    if let found = node.as(ExtensionDeclSyntax.self), let owner = ownerOfKeys(in: found) {
      let extended = "the extension of \(found.extendedType.trimmedDescription)"
      leaveKeysUnread(
        of: owner,
        toWrite: isUnderIf
          ? "\(extended) with no #if"
          : "\(owner)'s CodingKeys as the refusal of \(extended) says")
    }
    for child in node.children(viewMode: .sourceAccurate) {
      leaveKeysUnread(
        ofExtensionsIn: child, isUnderIf: isUnderIf || node.is(IfConfigDeclSyntax.self))
    }
  }

  /// Whether it is a method or an enum, whose cases and names no CodingKeys changes.
  private func hasNoCodingKeys(_ name: String) -> Bool {
    methods.contains { withoutBackticks($0.name) == name }
      || structs.contains {
        if case .structure = $0.kind { false } else { withoutBackticks("\($0.name)") == name }
      }
  }

  /// Of every file's extensions, as what one extends may stand in another file.
  var extensionFaults: [Fault] {
    extensions.map { owner, fault, place in
      let toWrite = owner.flatMap {
        hasNoCodingKeys($0)
          ? nil
          : ", and write enum CodingKeys: String, CodingKey inside \($0), in place of any there, \(keysRule)"
      }
      return Fault(fault + (toWrite ?? ""), at: place)
    }
  }

  mutating func append(_ other: Declarations) {
    structs += other.structs
    methods += other.methods
    faults += other.faults
    unread += other.unread
    toWriteFirst.merge(other.toWriteFirst) { first, _ in first }
    keysToWriteFirst.merge(other.keysToWriteFirst) { first, _ in first }
    toWriteBeforeAny = toWriteBeforeAny ?? other.toWriteBeforeAny
    extensions += other.extensions
  }

  var firsts: [StructDeclaration] {
    var names: Set<StructName> = []
    return structs.filter { names.insert($0.name).inserted }
  }

  /// Of each method, struct and enum.
  var namesWithoutBackticks: Set<String> {
    Set((methods.map(\.name) + structs.map(\.name.own)).map(withoutBackticks))
  }

  enum Sought {
    case method
    case errorBody
    case holder
    case structure(String)
    /// A field, a case, a CodingKeys, an Input or an Output that the declaration of this name does not show.
    case member(of: String)
  }

  func lacks(_ sought: Sought) -> Bool {
    switch sought {
    case .method:
      methods.isEmpty && !unread.contains { $0.could.contains(.beMethod) }
    case .errorBody:
      !firsts.contains { $0.inheritance == .errorBody || $0.inheritance.namesError }
        && !unread.contains { $0.could.contains(.beErrorBody) }
    case .holder:
      !unread.contains { $0.could.contains(.holdFields) }
    case .structure(let name):
      !structs.contains { $0.name == .shared(name) }
        && !unread.contains { $0.name == .any || $0.name == .one(name) }
    case .member(let name):
      whatToWriteFirst(in: name) == nil
    }
  }

  /// What a refusal of a name in the declaration of this name says to write before a new one is given; nil of one that is
  /// read whole.
  func whatToWriteFirst(in name: String) -> String? {
    let name = withoutBackticks(name)
    let ofKeys = keysToWriteFirst[name].flatMap { hasNoCodingKeys(name) ? nil : $0 }
    return toWriteFirst[name] ?? ofKeys ?? toWriteBeforeAny
  }
}

func unreadable(_ file: String, _ fault: Fault) -> Declarations {
  var unreadable = Declarations()
  unreadable.faults.append(fault)
  unreadable.leaveAnythingUnread()
  unreadable.toWriteBeforeAny = "\(file) so that it can be read"
  return unreadable
}

/// A file that does not parse is refused by its first diagnostic alone: the later ones follow from it.
func declarations(in source: String, file: String) -> Declarations {
  let tree = Parser.parse(source: source)
  let lines = SourceLocationConverter(fileName: file, tree: tree)
  if let first = ParseDiagnosticsGenerator.diagnostics(for: tree).first {
    let location = first.location(converter: lines)
    return unreadable(
      file, Fault(first.message, at: SchemaPlace(location), column: location.column))
  }
  var reader = Reader(lines: lines)
  reader.found.leaveKeysUnread(ofExtensionsIn: Syntax(tree))
  for statement in tree.statements {
    reader.read(topLevel: statement.item)
  }
  reader.found.faults += commentFaults(in: tree, lines: lines)
  return reader.found
}

/// Each declaration of CodingKeys in a struct's members or an extension, one under #if too, and none of a struct or an
/// enum declared inside it.
private func codingKeys(in node: Syntax) -> [Syntax] {
  let name =
    node.as(EnumDeclSyntax.self)?.name ?? node.as(StructDeclSyntax.self)?.name
    ?? node.as(TypeAliasDeclSyntax.self)?.name
  if let name {
    return withoutBackticks(name.text) == "CodingKeys" ? [node] : []
  }
  return node.children(viewMode: .sourceAccurate).flatMap(codingKeys)
}

/// The declaration whose CodingKeys an extension holds or extends, by its name with no backticks.
private func ownerOfKeys(in node: ExtensionDeclSyntax) -> String? {
  let extended = withoutBackticks(node.extendedType.trimmedDescription)
  if endsByBytes(extended, in: ".CodingKeys") {
    return String(extended.dropLast(".CodingKeys".count))
  }
  return codingKeys(in: Syntax(node)).isEmpty ? nil : extended
}

/// How the cases of a CodingKeys are written.
private let keysRule =
  "each case written case name, or case name = \"json_name\" where its stringValue is another string than its name; a case with a number, case a = 1, is written case a, as its JSON name is a"

/// The name of a field or a case as the schema writes it: between backticks where Swift reserves it.
func writtenName(_ name: String) -> String {
  Parser.parse(source: "enum E { case \(name) }; struct S { var \(name): Int }").hasError
    ? "`\(name)`" : name
}

/// By scalars: a name between backticks may begin with a combining mark, and may hold U+1FEF, which is equal to a
/// backtick.
func withoutBackticks(_ name: String) -> String {
  String(String.UnicodeScalarView(name.unicodeScalars.filter { $0 != "`" }))
}

private struct Reader {
  let lines: SourceLocationConverter
  var found = Declarations()

  private func place(of node: some SyntaxProtocol) -> SchemaPlace {
    SchemaPlace(node.startLocation(converter: lines))
  }

  private mutating func fault(_ text: String, at place: SchemaPlace) {
    found.faults.append(Fault(text, at: place))
  }

  private mutating func fault(_ text: String, at node: some SyntaxProtocol) {
    fault(text, at: place(of: node))
  }

  private mutating func refuse(
    whole name: String, could: Set<Unread.Could>, _ text: String, at place: SchemaPlace
  ) {
    found.refuse(.one(name), could: could, by: Fault(text, at: place))
  }

  private func inherited(_ clause: InheritanceClauseSyntax?) -> [String] {
    clause?.inheritedTypes.map(\.type.trimmedDescription) ?? []
  }

  private func hasMarker(_ inherited: [String]) -> Bool {
    inherited.contains { Marker(rawValue: $0) != nil }
  }

  private let topRule =
    "the schema's top level holds import lines, schema structs, struct Name { var field: Type }, enums of known values, \(knownValuesWritten(for: "Name")), enums of structs, \(choiceWritten(for: "Name")), and methods, \(Marker.written(for: "Name"))"

  mutating func read(topLevel item: CodeBlockItemSyntax.Item) {
    guard case .decl(let declaration) = item else {
      fault(unread("the code \(quoted(item))"), at: item)
      return
    }
    if declaration.is(ImportDeclSyntax.self) {
      return
    }
    if let node = declaration.as(StructDeclSyntax.self) {
      read(topLevel: node)
    } else if let node = declaration.as(EnumDeclSyntax.self) {
      read(topLevel: node)
    } else if let node = declaration.as(ClassDeclSyntax.self) {
      refuse("a class", named: node.name.text, inherited(node.inheritanceClause), at: node)
    } else if let node = declaration.as(ActorDeclSyntax.self) {
      refuse("an actor", named: node.name.text, inherited(node.inheritanceClause), at: node)
    } else if let node = declaration.as(ProtocolDeclSyntax.self) {
      refuse("a protocol", named: node.name.text, inherited(node.inheritanceClause), at: node)
    } else if let node = declaration.as(ExtensionDeclSyntax.self) {
      found.extensions.append(
        (
          ownerOfKeys(in: node),
          unread("the extension of \(node.extendedType.trimmedDescription)"),
          place(of: node)
        ))
    } else if let node = declaration.as(TypeAliasDeclSyntax.self) {
      refuse(
        whole: node.name.text, could: [], unread("the typealias \(node.name.text)"),
        at: place(of: node))
    } else if let node = declaration.as(FunctionDeclSyntax.self) {
      fault(unread("the function \(node.name.text)"), at: node)
    } else if let node = declaration.as(VariableDeclSyntax.self) {
      let names = node.bindings.map(\.pattern.trimmedDescription).joined(separator: ", ")
      fault(unread("\(node.bindingSpecifier.text) \(names)"), at: node)
    } else if declaration.is(IfConfigDeclSyntax.self) {
      fault(
        unread("the code \(quoted(declaration))", write: removal(of: declaration)), at: declaration)
      found.leaveAnythingUnread()
    } else {
      fault(unread("the code \(quoted(declaration))"), at: declaration)
    }
  }

  private func unread(_ what: String, write: String = "take it out") -> String {
    "\(what) is at the schema's top level, where nothing reads it; \(topRule); \(write)"
  }

  /// What stands before the first { of its first line. By scalars: "\r\n" is one Character, which is no "\n".
  private func quoted(_ node: some SyntaxProtocol) -> String {
    let start = node.trimmedDescription.unicodeScalars.prefix {
      !"{\n\r".unicodeScalars.contains($0)
    }
    return "`\(String(start).trimmingCharacters(in: .whitespaces))`"
  }

  private mutating func refuse(
    _ kind: String, named name: String, _ inherited: [String], at node: some SyntaxProtocol
  ) {
    let after = inherited.joined(separator: ", ")
    let place = place(of: node)
    if hasMarker(inherited) {
      refuse(
        whole: name, could: [.holdFields, .beMethod],
        "\(name) is \(kind) written : \(after); a method is an enum, \(Marker.written(for: name))",
        at: place)
    } else if inherited.contains("Error") {
      refuse(
        whole: name, could: [.holdFields, .beErrorBody],
        "\(name) is \(kind) written : \(after); the schema's error body is a struct, struct \(name): Error { var code: String }",
        at: place)
    } else if inherited.contains("Document") {
      refuse(
        whole: name, could: [.holdFields],
        "\(name) is \(kind) written : \(after); a document is a struct, struct \(name): Document { var field: Type }",
        at: place)
    } else {
      refuse(
        whole: name, could: [.holdFields],
        "\(name) is \(kind); \(topRule); write it as a schema struct, struct \(name) { var field: Type }, or take it out",
        at: place)
    }
  }

  private mutating func read(topLevel node: StructDeclSyntax) {
    let name = node.name.text
    if hasMarker(inherited(node.inheritanceClause)) {
      refuse("a struct", named: name, inherited(node.inheritanceClause), at: node.structKeyword)
    } else {
      found.structs.append(structDeclared(node, named: .shared(name)))
    }
  }

  /// A declaration is read by its name, what it inherits and what it holds. No generated file would have what else is
  /// written on it: the method would not be deprecated, nor the struct private.
  private mutating func refuseBeside(
    _ name: String, attributes: AttributeListSyntax, modifiers: DeclModifierListSyntax,
    generics: GenericParameterClauseSyntax? = nil, requirements: GenericWhereClauseSyntax?,
    what: String, written: String, at place: SchemaPlace
  ) {
    let beside =
      attributes.map(\.trimmedDescription) + modifiers.map(\.trimmedDescription)
      + [generics?.trimmedDescription, requirements?.trimmedDescription].compactMap(\.self)
    for extra in beside {
      fault(
        "\(name) is written with \(extra); \(what) is written \(written) alone, and the generated type is public",
        at: place)
    }
  }

  private mutating func structDeclared(_ node: StructDeclSyntax, named name: StructName)
    -> StructDeclaration
  {
    var declared = StructDeclaration(
      name: name, place: place(of: node.structKeyword), comment: comment(on: node))
    let inherited = inherited(node.inheritanceClause)
    declared.inheritance = Inheritance(inherited)
    let after = inherited.isEmpty ? "" : ": " + inherited.joined(separator: ", ")
    refuseBeside(
      "\(name)", attributes: node.attributes, modifiers: node.modifiers,
      requirements: node.genericWhereClause, what: "a schema struct",
      written: "struct \(name.own)\(after) { var field: Type }", at: declared.place)
    if let generic = node.genericParameterClause?.trimmedDescription {
      fault(
        "\(name) is written with generic parameters, \(name)\(generic); take \(generic) out and write each field's own type",
        at: declared.place)
    }
    found.readNothingUnderIf(of: node.memberBlock.members.map(\.decl), in: "\(name)")
    var keysPlace: SchemaPlace?
    for member in node.memberBlock.members {
      read(member.decl, into: &declared, keysPlace: &keysPlace)
    }
    let keys = codingKeys(in: Syntax(node.memberBlock))
    let areReadWhole =
      declared.codingKeys != nil && keys.count == 1
      && keys[0].as(EnumDeclSyntax.self)?.memberBlock.members.allSatisfy {
        $0.decl.is(EnumCaseDeclSyntax.self)
      } == true
    if !keys.isEmpty, !areReadWhole {
      found.leaveKeysUnread(of: "\(name)", toWrite: "\(name)'s CodingKeys as its own refusal says")
    }
    return declared
  }

  /// Refuses a struct or an enum declared inside another declaration; false for a member that is neither.
  @discardableResult
  private mutating func refuseNested(_ member: DeclSyntax, inside owner: StructName) -> Bool {
    let name: String
    let inherited: [String]
    let keyword: TokenSyntax
    if let node = member.as(StructDeclSyntax.self) {
      (name, inherited) = (node.name.text, self.inherited(node.inheritanceClause))
      keyword = node.structKeyword
    } else if let node = member.as(EnumDeclSyntax.self),
      withoutBackticks(node.name.text) != "CodingKeys"
    {
      (name, inherited) = (node.name.text, self.inherited(node.inheritanceClause))
      keyword = node.enumKeyword
    } else {
      return false
    }
    let node = member.as(EnumDeclSyntax.self)
    let isChoice = node.map { firstHolding($0) != nil } == true
    let isEnum = node != nil && !hasMarker(inherited)
    // one of another type is told what it is to be, and what changes with that, once it stands there
    let toWrite =
      isEnum && inherited.allSatisfy { $0 == "String" }
      ? ", \(isChoice ? choiceWritten(for: name) : knownValuesWritten(for: name))" : ""
    var could: Set<Unread.Could> = isEnum && !isChoice ? [] : [.holdFields]
    if hasMarker(inherited) {
      could.insert(.beMethod)
    }
    if inherited.contains("Error") {
      could.insert(.beErrorBody)
    }
    refuse(
      whole: name, could: could,
      "\(name) is declared inside \(owner); declare it at the top level\(toWrite)",
      at: place(of: keyword))
    return true
  }

  /// The name of the enum's first case written with parentheses.
  private func firstHolding(_ node: EnumDeclSyntax) -> String? {
    node.memberBlock.members.lazy.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }
      .flatMap(\.elements).first { $0.parameterClause != nil }?.name.text
  }

  private mutating func read(topLevel node: EnumDeclSyntax) {
    let name = node.name.text
    let inherited = inherited(node.inheritanceClause)
    let place = place(of: node.enumKeyword)
    let written =
      "enum \(name)" + (inherited.isEmpty ? "" : ": " + inherited.joined(separator: ", "))
    let whoCalls =
      "\(name) is written \(written); a method says who calls it, \(Marker.written(for: name))"
    let members = node.memberBlock.members.map(\.decl)
    let structs = members.compactMap { $0.as(StructDeclSyntax.self) }
    found.readNothingUnderIf(of: members, in: name)
    guard hasMarker(inherited) else {
      if Inheritance(inherited) == .errorBody {
        refuse(
          whole: name, could: [.beErrorBody, .holdFields],
          "\(name) is an enum written : Error; the schema's error body is a struct, struct \(name): Error { var code: String }",
          at: place)
      } else if Inheritance(inherited) == .document {
        refuse(
          whole: name, could: [.holdFields],
          "\(name) is an enum written : Document; a document is a struct, struct \(name): Document { var field: Type }",
          at: place)
      } else if structs.contains(where: { Part(rawValue: $0.name.text) != nil }) {
        refuse(whole: name, could: [.beMethod, .holdFields], whoCalls, at: place)
      } else if inherited == ["String"], let holding = firstHolding(node) {
        refuse(
          whole: name, could: [.holdFields],
          "\(name) is written \(written) and its case \(holding) holds a value; known values hold none, \(knownValuesWritten(for: name)), and an enum of structs is written with no : String, \(choiceWritten(for: name))",
          at: place)
      } else if inherited == ["String"] {
        found.structs.append(
          enumDeclared(
            node, what: "an enum of known values", written: knownValuesWritten(for: name),
            rule:
              "an enum of known values holds cases alone, each written case name or case name = \"wire_value\""
          ) { .knownValues($0) })
      } else if inherited.isEmpty, firstHolding(node) != nil {
        found.structs.append(
          enumDeclared(
            node, what: "an enum of structs", written: choiceWritten(for: name),
            rule: "an enum of structs holds cases alone, each written case name(Struct)"
          ) { .choice($0) })
      } else {
        // the type of the raw values is the first that Swift reads
        let ofNumbers =
          ["String", "CodingKey", nil].contains(inherited.first)
          ? ""
          : "; a raw value that is a number becomes a string on the wire, case low = \"1\" for case low = 1, and a field that is to stay a number is an Int or a Double"
        refuse(
          whole: name, could: firstHolding(node) == nil ? [] : [.holdFields],
          "\(name) is written \(written); an enum is a method, \(Marker.written(for: name)), a field's known values, \(knownValuesWritten(for: name)), : String alone, or an enum of structs, \(choiceWritten(for: name)), which inherits nothing\(ofNumbers)",
          at: place)
        for member in members {
          refuseNested(member, inside: .shared(name))
        }
      }
      return
    }
    if structs.isEmpty, let holding = firstHolding(node) {
      refuse(
        whole: name, could: [.beMethod, .holdFields],
        "\(name) is written \(written) and its case \(holding) holds a value; a method holds struct Input and struct Output, \(Marker.written(for: name)), and an enum of structs inherits nothing, \(choiceWritten(for: name))",
        at: place)
      return
    }
    var declared = MethodDeclaration(
      name: name, place: place, comment: comment(on: node))
    refuseBeside(
      name, attributes: node.attributes, modifiers: node.modifiers,
      requirements: node.genericWhereClause, what: "a method",
      written: written, at: place)
    if inherited.count == 1 {
      declared.marker = Marker(rawValue: inherited[0])
    } else {
      fault(whoCalls, at: place)
    }
    if let generic = node.genericParameterClause?.trimmedDescription {
      fault(
        "\(name) is written with generic parameters, \(name)\(generic); take \(generic) out",
        at: place)
    }
    var firstPlaces: [Part: SchemaPlace] = [:]
    for member in members {
      guard let held = member.as(StructDeclSyntax.self) else {
        if refuseNested(member, inside: .shared(name)) {
          continue
        }
        fault(
          "\(name) has \(description(of: member)); a method is written \(Marker.written(for: "Name")), and holds struct Input and struct Output, nothing else; \(removal(of: member))",
          at: member)
        continue
      }
      guard let part = Part(rawValue: held.name.text) else {
        refuseNested(member, inside: .shared(name))
        continue
      }
      let partPlace = self.place(of: held.structKeyword)
      if let first = firstPlaces[part] {
        fault(
          "\(name) declares struct \(part.rawValue) here and at \(partPlace); take one out",
          at: first)
        continue
      }
      firstPlaces[part] = partPlace
      let type = structDeclared(held, named: .part(part, of: name))
      switch part {
      case .input: declared.input = type
      case .output: declared.output = type
      }
    }
    found.methods.append(declared)
  }

  private mutating func enumDeclared(
    _ node: EnumDeclSyntax, what: String, written: String, rule: String,
    kind: ([EnumCase]) -> StructDeclaration.Kind
  ) -> StructDeclaration {
    let name = node.name.text
    var declared = StructDeclaration(
      name: .shared(name), place: place(of: node.enumKeyword), comment: comment(on: node))
    refuseBeside(
      name, attributes: node.attributes, modifiers: node.modifiers,
      generics: node.genericParameterClause, requirements: node.genericWhereClause, what: what,
      written: written, at: declared.place)
    let members = node.memberBlock.members.map(\.decl).filter {
      !refuseNested($0, inside: .shared(name))
    }
    for written in members.compactMap({ $0.as(EnumCaseDeclSyntax.self) }) {
      for extra in written.attributes.map(\.trimmedDescription)
        + written.modifiers.map(\.trimmedDescription)
      {
        fault("\(name) has a case written with \(extra); \(rule)", at: written.caseKeyword)
      }
    }
    declared.kind = kind(cases(in: members, of: name, rule: rule))
    return declared
  }

  private mutating func read(
    _ member: DeclSyntax, into declared: inout StructDeclaration, keysPlace: inout SchemaPlace?
  ) {
    let name = declared.name
    if let variable = member.as(VariableDeclSyntax.self) {
      read(variable, into: &declared)
    } else if codingKeys(in: Syntax(member)) == [Syntax(member)] {
      if let first = keysPlace {
        fault(
          "\(name) declares CodingKeys here and at \(place(of: member)); take one out",
          at: first)
        return
      }
      keysPlace = place(of: member)
      guard let keys = member.as(EnumDeclSyntax.self),
        inherited(keys.inheritanceClause).contains("String")
      else {
        fault(
          "\(name)'s CodingKeys is not an enum of String raw values; write enum CodingKeys: String, CodingKey in its place, \(keysRule)",
          at: member)
        return
      }
      found.readNothingUnderIf(of: keys.memberBlock.members.map(\.decl), in: "\(name)")
      let rule = "a CodingKeys enum holds cases alone, \(keysRule)"
      let cases = cases(
        in: keys.memberBlock.members.map(\.decl), of: "\(name)'s CodingKeys", rule: rule)
      for holding in cases where !holding.held.isEmpty {
        fault(
          "\(name)'s CodingKeys has the case \(holding.name) with an associated value; \(rule)",
          at: holding.place)
      }
      declared.codingKeys = cases
    } else if !refuseNested(member, inside: name) {
      fault(
        "\(name) has \(description(of: member)); \(memberRule); \(removal(of: member))", at: member)
    }
  }

  private func description(of member: DeclSyntax) -> String {
    if member.is(IfConfigDeclSyntax.self) {
      "members under #if"
    } else if let function = member.as(FunctionDeclSyntax.self) {
      "the function \(function.name.text)"
    } else if member.is(EnumCaseDeclSyntax.self) {
      "a case"
    } else if member.is(InitializerDeclSyntax.self) {
      "an init"
    } else {
      "the member \(quoted(member))"
    }
  }

  private func removal(of member: DeclSyntax) -> String {
    member.is(IfConfigDeclSyntax.self) ? "write what it holds with no #if" : "take it out"
  }

  private let memberRule =
    "a schema struct holds fields (var name: Type) and a CodingKeys enum, nothing else"

  private mutating func read(_ variable: VariableDeclSyntax, into declared: inout StructDeclaration)
  {
    let attributes = variable.attributes.map(\.trimmedDescription)
    let modifiers = variable.modifiers.map(\.trimmedDescription)
    for (index, binding) in variable.bindings.enumerated() {
      let place = place(of: binding)
      let written = binding.pattern.trimmedDescription
      let name = withoutBackticks(written)
      let field = "\(declared.name).\(name)"
      // made for a refusal alone, as it is parsed
      func ownVar() -> String {
        "var \(nameToWrite(name, isOfDocument: declared.inheritance == .document))"
      }
      if modifiers.contains("static") {
        fault(
          "\(declared.name) has the static property \(name); \(memberRule); take it out", at: place
        )
        continue
      }
      if let accessors = binding.accessorBlock?.accessors {
        guard isObservers(accessors) else {
          fault(
            "\(declared.name) has the computed property \(name); \(memberRule); take it out",
            at: place)
          continue
        }
        fault(
          "\(field) has an observer, which the generated type would not have; write \(ownVar()): Type alone",
          at: place)
      } else if let modifier = modifiers.first {
        fault(
          "\(field) is written with \(modifier); a field is written \(ownVar()): Type, and the generated type makes it public",
          at: place)
      } else if variable.bindingSpecifier.tokenKind != .keyword(.var) {
        fault(
          "\(field) is written with \(variable.bindingSpecifier.text); a field is written \(ownVar()): Type",
          at: place)
      } else if binding.initializer != nil {
        fault(
          "\(field) has an initial value; take it out: a missing key is never read as a value, and a field that may be left out is T?",
          at: place)
      }
      // a value ends the names that a type further on is for
      let typed = variable.bindings.dropFirst(index).first {
        $0.typeAnnotation != nil || $0.initializer != nil
      }
      declared.properties.append(
        Property(
          name: name, place: place, comment: comment(on: variable),
          isEscaped: written.hasPrefix("`"),
          typeWithText: (binding.typeAnnotation?.type).map(TypeWithText.init),
          typeToWrite: typed?.typeAnnotation?.type.trimmedDescription ?? "Type",
          attributes: attributes))
    }
  }

  private func isObservers(_ accessors: AccessorBlockSyntax.Accessors) -> Bool {
    switch accessors {
    case .getter: false
    case .accessors(let accessors):
      accessors.allSatisfy {
        $0.accessorSpecifier.tokenKind == .keyword(.willSet)
          || $0.accessorSpecifier.tokenKind == .keyword(.didSet)
      }
    }
  }

  private mutating func cases(in members: [DeclSyntax], of enumName: String, rule: String)
    -> [EnumCase]
  {
    var cases: [EnumCase] = []
    for member in members {
      guard let declaration = member.as(EnumCaseDeclSyntax.self) else {
        fault("\(enumName) has \(description(of: member)); \(rule)", at: member)
        continue
      }
      for element in declaration.elements {
        let name = withoutBackticks(element.name.text)
        let place = place(of: element)
        if let first = cases.first(where: { $0.name == name }) {
          fault(
            "\(enumName) declares case \(name) here and at \(place); take one out",
            at: first.place)
        } else {
          cases.append(
            EnumCase(
              name: name, isEscaped: element.name.text.hasPrefix("`"),
              comment: comment(on: declaration), rawValue: RawValue(element.rawValue?.value),
              held: element.parameterClause?.parameters.map {
                EnumCase.Held(
                  typeWithText: TypeWithText($0.type),
                  isPlain: $0.firstName == nil && $0.defaultValue == nil && $0.modifiers.isEmpty)
              } ?? [], place: place))
        }
      }
    }
    return cases
  }
}
