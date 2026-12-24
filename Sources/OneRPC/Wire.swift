import Foundation
import SwiftParser
import SwiftSyntax

/// The type of a field, and whether it may have no value.
struct FieldType: Equatable {
  let value: Value
  let isOptional: Bool

  /// Every switch over it names each case, with no default, so the compiler asks about a case added later.
  enum Value: Equatable {
    case time
    case wire(Wire)
  }

  fileprivate var heldOutsideLists: String? {
    switch value {
    case .time: nil
    case .wire(let wire): wire.heldOutsideLists
    }
  }
}

indirect enum Wire: Equatable {
  case string
  case bool
  case int
  case int64
  case double
  case structure(String)
  /// A string of the schema's enum of known values.
  case known(String)
  /// One struct of the schema's enum of structs, under its case's name.
  case choice(String)
  case list(Item)

  /// What a list holds: no time, and no optional of an optional.
  struct Item: Equatable {
    let type: Wire
    let isOptional: Bool
  }

  fileprivate var heldOutsideLists: String? {
    switch self {
    case .structure(let name), .choice(let name): name
    case .string, .bool, .int, .int64, .double, .known, .list: nil
    }
  }
}

struct Field: Equatable {
  let name: String
  let comment: [String]
  let isEscaped: Bool
  let jsonName: String
  let type: FieldType
}

struct Structure: Equatable {
  let name: StructName
  let comment: [String]
  let fields: [Field]

  var hasTime: Bool { fields.contains { $0.type.value == .time } }
}

/// The type of a field that is one of these strings today and may be another tomorrow.
struct KnownValues {
  let name: String
  let comment: [String]
  let values: [KnownValue]
}

struct KnownValue {
  let name: String
  let comment: [String]
  let isEscaped: Bool
  let wireValue: String
}

struct Choice {
  let name: String
  let comment: [String]
  let cases: [ChoiceCase]
}

struct ChoiceCase {
  let name: String
  let comment: [String]
  let isEscaped: Bool
  let structure: String
}

/// The names that no type and no method of a schema may have, beside those isOwnName tells. Most are a language's, or a
/// library's that the generated files import, as Foundation's Date and kotlinx.serialization's Json, which the files use
/// by their short names. Type, Protocol and RawValue in Swift, and Companion in Kotlin, are what a language has for a
/// type's own. The files' own are:
/// - API, the Swift enum that holds every type, where a type API would stand in its place;
/// - Input and Output, a method's, which would stand in place of a type so named in the method's own fields;
/// - Api_generatedKt, told below.
let takenNames: Set<String> = [
  "String", "Bool", "Int", "Int64", "Double", "Date", "CodingKeys", "CodingKey", "Decoder",
  "Encoder", "Codable", "Hashable", "Sendable", "Foundation", "Type", "Protocol", "Boolean", "Long",
  "List", "Json", "KSerializer", "SerialName", "Serializable", "SerialDescriptor",
  "PrimitiveSerialDescriptor", "PrimitiveKind", "ArithmeticException", "Any", "JsonDecoder",
  "JsonPrimitive", "IllegalArgumentException", "Exception", "Companion", "CompositeDecoder",
  "JsonElement", "OptIn", "Suppress", "RawRepresentable", "JvmInline",
  "Input", "Output", "Array", "Error", "JSON", "Number", "Object", "Promise", "Readonly",
  "Record", "RawValue", "API",
  // the JVM class of Api.generated.kt's functions, which the file's own name gives
  "Api_generatedKt",
]

/// Whether a name is one OneRPC keeps for the generated files: each that begins with its own, in capitals or not, used
/// now or not, so that a name a later version adds meets none of a schema written before it.
func isOwnName(_ name: String) -> Bool {
  name.lowercased().hasPrefix("onerpc")
}

/// The names every JavaScript object has. A field so named that has no value would be read as JavaScript's function, and
/// an object whose toString is no function throws where it is printed. Those that begin with _ are left out here, as no
/// field may begin with one. The TypeScript wire test holds that these are the engine's.
let everyObjectsNames: Set<String> = [
  "constructor", "hasOwnProperty", "isPrototypeOf", "propertyIsEnumerable", "toLocaleString",
  "toString", "valueOf",
]

/// Kotlin reads a name by Unicode scalars, each a letter, a decimal digit or _: ², Ⅷ and the accent written after
/// its letter are in Swift's names and in none of Kotlin's. Swift takes an emoji too, and any text between backticks.
private func isNameInBothLanguages(_ name: String) -> Bool {
  func isLetter(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
    default: scalar == "_"
    }
  }
  let scalars = name.unicodeScalars
  return scalars.first.map(isLetter) == true && scalars.contains { $0 != "_" }
    && scalars.allSatisfy { isLetter($0) || $0.properties.generalCategory == .decimalNumber }
}

struct Schema {
  let shared: [Structure]
  let knownValues: [KnownValues]
  let choices: [Choice]
  let methods: [Method]
  let errorBody: String
  let documents: [StructName]

  var structures: [Structure] { shared + methods.flatMap(\.structures) }
}

struct Method {
  let name: String
  let comment: [String]
  let call: Call
  let output: Structure?

  enum Call {
    /// A GET, which a cache in front of the server can answer, so it is called signed out.
    case get
    case signedOut(input: Structure?)
    case signedIn(input: Structure?)
  }

  /// Called with what tells the server who calls, so its client function is on the signed-in transport.
  var isSignedIn: Bool {
    if case .signedIn = call { true } else { false }
  }

  var structures: [Structure] {
    switch call {
    case .get: [output].compactMap(\.self)
    case .signedOut(let input), .signedIn(let input): [input, output].compactMap(\.self)
    }
  }
}

/// The declarations of a schema's files, read once: the schema is made of them, and a refusal of a released change
/// finds its line in them.
func declarations(sources: [(file: String, text: String)], notUTF8: [String]) -> Declarations {
  var read = Declarations()
  for file in notUTF8 {
    read.append(
      unreadable(
        Fault("the file is not UTF-8 text; save it as UTF-8", at: SchemaPlace(file: file, line: 1)))
    )
  }
  for source in sources {
    read.append(declarations(in: source.text, file: source.file))
  }
  return read
}

func schema(_ read: Declarations, schemaFolder: String) throws(Refusal) -> Schema {
  var walk = Walk(read)
  let firsts = read.firsts
  for first in firsts {
    let all = read.structs.filter { $0.name == first.name }
    if all.count > 1 {
      walk.refuse(
        "the \(first.named.noun) \(first.name) is declared here and at \(places(all.dropFirst().map(\.place))); take one out",
        at: first.place)
    }
  }
  if read.lacks(.method) {
    walk.faults.append(
      Fault(
        "no method is declared under \(schemaFolder); a method is written enum Name: SignedIn { struct Input { … }; struct Output { … } }, or SignedOut, or Get with an Output alone"
      ))
  }
  var methods: [Method] = []
  for (index, declared) in read.methods.enumerated() {
    let twins = read.methods.indices.filter { read.methods[$0].name == declared.name }
    guard twins[0] == index else {
      for part in [declared.input, declared.output].compactMap(\.self) {
        walk.reach(from: part)
      }
      continue
    }
    if twins.count > 1 {
      walk.refuse(
        "the method \(declared.name) is declared here and at \(places(twins.dropFirst().map { read.methods[$0].place })); take one out",
        at: declared.place)
    }
    if let made = method(declared, walk: &walk) {
      methods.append(made)
    }
  }
  let errors = firsts.filter { $0.inheritance == .errorBody }
  if errors.count > 1 {
    walk.refuse(
      "\(errors[0].name) is written : Error here and another schema struct at \(places(errors.dropFirst().map(\.place))); the schema has one error body, so take : Error off one",
      at: errors[0].place)
  }
  for error in errors {
    walk.visit(error)
  }
  if errors.count == 1, errors[0].properties.allSatisfy(\.mayBeLeftOut),
    read.lacks(.member(of: "\(errors[0].name)"))
  {
    walk.refuse(
      "\(errors[0].name) is the schema's error body and has no field that is always there; give it one, \(fieldToAdd("code", to: errors[0])), so the {} of a proxy is not read as it",
      at: errors[0].place)
  }
  if read.lacks(.errorBody) {
    walk.faults.append(
      Fault(
        "no error body is declared under \(schemaFolder); declare the one schema struct written : Error, which a response of another status than 200 holds: struct ErrorBody: Error { var code: String }"
      ))
  }
  let documents = firsts.filter { $0.inheritance == .document }
  for document in documents
  where document.properties.allSatisfy(\.mayBeLeftOut)
    && read.lacks(.member(of: "\(document.name)"))
  {
    walk.refuse(
      "\(document.name) is a document and has no field that is always there; give it one, \(fieldToAdd("id", to: document)), so {} is not read as it",
      at: document.place)
  }
  for inheriting in firsts where inheriting.inheritance != .nothing {
    walk.visit(inheriting)
  }
  let unreached = firsts.filter { !walk.seen.contains($0.name) }
  let mayBeReached = read.methods.isEmpty || !read.lacks(.holder)
  for declaration in unreached {
    if mayBeReached {
      walk.visit(declaration)
    } else {
      // what is said of it by a name it is not to keep would keep the name
      if walk.refuseBackticks(of: declaration) { continue }
      let document = declaration.named == .structure ? walk.asDocument(declaration) : ""
      walk.refuse(
        "\(declaration.name) is declared and no method or document reaches it; hold it in a field of a method's Input or Output or of a document, \(document)or take it out",
        at: declaration.place)
    }
  }
  for cycle in cycles(in: walk.found, choices: walk.choices) {
    if let first = walk.declared[cycle[0]] {
      walk.refuse(
        "\(cycle.map(\.description).joined(separator: " holds ")) with no list between, and a Swift struct cannot hold itself; hold it in a list",
        at: first.place)
    }
  }
  guard walk.faults.isEmpty, read.faults.isEmpty, let error = errors.first else {
    throw Refusal(read.faults + walk.faults)
  }
  return Schema(
    shared: walk.found, knownValues: walk.knownValues, choices: walk.choices, methods: methods,
    errorBody: error.name.own, documents: documents.map(\.name))
}

private func places(_ places: [SchemaPlace]) -> String {
  places.map(\.description).joined(separator: " and at ")
}

private func method(_ declared: MethodDeclaration, walk: inout Walk) -> Method? {
  let name = declared.name
  walk.refuseName(name, of: .method, at: declared.place)
  if let twin = walk.declared[.shared(name)] {
    walk.refuse(
      "\(name) is a method here and \(twin.named.words) at \(twin.place); the generated files hold both under one name, so give one another name",
      at: declared.place)
  }
  let input = declared.input.map { walk.visit(methodPart: $0) }
  let output = declared.output.map { walk.visit(methodPart: $0) }
  let held = { (structure: Structure) in structure.fields.isEmpty ? nil : structure }
  if output == nil, walk.read.lacks(.member(of: name)) {
    walk.refuse(
      "\(name) declares no struct Output; a method's answer is written struct Output { … } inside it, with no fields when it answers nothing",
      at: declared.place)
  }
  for part in [declared.input, declared.output].compactMap(\.self)
  where part.properties.isEmpty && !part.comment.isEmpty
    && walk.read.lacks(.member(of: "\(part.name)"))
  {
    walk.refuse(
      "\(part.name) has a comment and no field, so no type is generated to hold it; write it on \(name)",
      at: part.place)
  }
  switch declared.marker {
  case .get:
    if let written = declared.input {
      walk.refuse(
        "\(name) is a Get, which is sent with no body, and declares struct Input; take the Input out, or write enum \(name): SignedOut",
        at: written.place)
    }
    return output.map {
      Method(name: name, comment: declared.comment, call: .get, output: held($0))
    }
  case .signedIn, .signedOut:
    guard let input else {
      if walk.read.lacks(.member(of: name)) {
        walk.refuse(
          "\(name) declares no struct Input; what a method takes is written struct Input { … } inside it, with no fields when it takes nothing",
          at: declared.place)
      }
      return nil
    }
    let call: Method.Call =
      declared.marker == .signedIn ? .signedIn(input: held(input)) : .signedOut(input: held(input))
    return output.map {
      Method(name: name, comment: declared.comment, call: call, output: held($0))
    }
  case nil:
    return nil
  }
}

/// A name to write in a refusal, which none beside it has.
private func freeName(beside names: Set<String>) -> String {
  let others = (2...).lazy.map { "name\($0)" }
  return names.contains("name") ? others.first { !names.contains($0) } ?? "name" : "name"
}

/// The names a refusal gives in place of those that have a fault: each with a small letter where that is free, and no
/// two alike, as one that reads several refusals writes them all at once.
private func newNames(
  for names: [String], beside others: [String], isRefused: (String) -> Bool
) -> [String: String] {
  var taken = Set(names + others)
  var found: [String: String] = [:]
  for name in names where found[name] == nil && isRefused(name) {
    let small = lowercasingFirst(name)
    let new = taken.contains(small) || isRefused(small) ? freeName(beside: taken) : small
    taken.insert(new)
    found[name] = new
  }
  return found
}

/// A new name for each field whose own is refused.
private func newNames(ofFieldsIn declaration: StructDeclaration) -> [String: String] {
  newNames(
    for: declaration.properties.map(\.name), beside: (declaration.codingKeys ?? []).map(\.name)
  ) { fieldNameFault(of: $0, isOfDocument: declaration.inheritance == .document) != nil }
}

/// A field to write in a struct that has none that is always there, by a name that no field, no JSON name and no new name
/// there has. The struct has CodingKeys, or is told to write them, where a field gets a new name.
private func fieldToAdd(_ name: String, to declaration: StructDeclaration) -> String {
  let renamed = newNames(ofFieldsIn: declaration)
  let taken = Set(
    declaration.properties.flatMap { [$0.name, declaration.jsonName(of: $0)].compactMap(\.self) }
      + (declaration.codingKeys ?? []).map(\.name) + renamed.values)
  let free = taken.contains(name) ? freeName(beside: taken) : name
  let key =
    declaration.codingKeys == nil && renamed.isEmpty ? "" : ", with case \(free) in its CodingKeys"
  return "var \(free): String\(key)"
}

/// Why no field may have this name, in the words that follow it; Walk.rename gives the name to write.
private func fieldNameFault(of name: String, isOfDocument: Bool) -> String? {
  if name.first?.isUppercase == true {
    "begins with a capital letter, as the types the generated files name do; begin it with a small letter"
  } else if name.hasPrefix("_") {
    "begins with _, as the names JavaScript and OneRPC keep for members of their own do; begin it with a small letter"
  } else if !isNameInBothLanguages(name) {
    "is no name in Kotlin; begin it with a small letter, then letters, digits and _"
  } else if let languagesOwn = languagesOwn(name, isOfDocument: isOfDocument) {
    "is a property; \(languagesOwn), so give it another name"
  } else {
    nil
  }
}

private func languagesOwn(_ field: String, isOfDocument: Bool) -> String? {
  switch field {
  case "hashValue": "the generated type is Hashable, which has a hashValue of its own"
  case "self": "Swift reads a value's .self as the value"
  case "json" where isOfDocument: "the generated document has a function json() of its own"
  case _ where everyObjectsNames.contains(field):
    "every JavaScript object has a \(field) of its own"
  default: nil
  }
}

/// A field as a refusal says to write it, up to its type: with … for a name that is refused too, whose own refusal gives
/// the new one.
func fieldWritten(_ name: String, isOfDocument: Bool) -> String {
  fieldNameFault(of: name, isOfDocument: isOfDocument) == nil ? "var \(writtenName(name))" : "var …"
}

private enum Named {
  case method
  case structure
  case anEnum

  var noun: String {
    switch self {
    case .method: "method"
    case .structure: "schema struct"
    case .anEnum: "enum"
    }
  }

  var words: String {
    switch self {
    case .method, .structure: "a \(noun)"
    case .anEnum: "an \(noun)"
    }
  }
}

extension Property {
  fileprivate var mayBeLeftOut: Bool {
    if case .optional = typeWithText?.type { true } else { false }
  }
}

extension StructDeclaration {
  fileprivate var named: Named {
    switch kind {
    case .structure: .structure
    case .knownValues, .choice: .anEnum
    }
  }
}

/// A cycle through each struct that is on one, but those an earlier cycle here names: not every cycle, of which a few
/// structs may make many.
private func cycles(in structures: [Structure], choices: [Choice]) -> [[StructName]] {
  var held: [StructName: [StructName]] = [:]
  for structure in structures {
    held[structure.name] = structure.fields.compactMap {
      $0.type.heldOutsideLists.map(StructName.shared)
    }
  }
  for choice in choices {
    held[.shared(choice.name)] = choice.cases.map { .shared($0.structure) }
  }
  /// From name back to first, through none already passed.
  func path(from name: StructName, to first: StructName, passed: inout Set<StructName>)
    -> [StructName]?
  {
    for inner in held[name] ?? [] {
      if inner == first {
        return [name, first]
      }
      if passed.insert(inner).inserted, let rest = path(from: inner, to: first, passed: &passed) {
        return [name] + rest
      }
    }
    return nil
  }
  var told: Set<StructName> = []
  var found: [[StructName]] = []
  for structure in structures where !told.contains(structure.name) {
    var passed: Set<StructName> = []
    if let cycle = path(from: structure.name, to: structure.name, passed: &passed) {
      found.append(cycle)
      told.formUnion(cycle)
    }
  }
  return found
}

private struct Walk {
  let read: Declarations
  let declared: [StructName: StructDeclaration]
  let methodNames: Set<String>
  var seen: Set<StructName> = []
  var found: [Structure] = []
  var knownValues: [KnownValues] = []
  var choices: [Choice] = []
  var faults: [Fault] = []

  init(_ read: Declarations) {
    self.read = read
    declared = Dictionary(read.firsts.map { ($0.name, $0) }) { first, _ in first }
    methodNames = Set(read.methods.map(\.name))
  }

  mutating func refuse(_ text: String, at place: SchemaPlace) {
    faults.append(Fault(text, at: place))
  }

  mutating func refuseName(_ name: String, of kind: Named, at place: SchemaPlace) {
    if let fault = nameFault(of: name, kind) {
      refuse(fault, at: place)
    }
  }

  private func nameFault(of name: String, _ kind: Named) -> String? {
    if name.unicodeScalars.contains("`") {
      nameFault(betweenBackticks: withoutBackticks(name), kind)
    } else if isOwnName(name) {
      "\(kind.words) is named \(name); the generated files' own names begin with OneRPC, so begin its name with another word"
    } else if takenNames.contains(name) {
      "\(kind.words) is named \(name), a name the generated files use; give it another name"
    } else if name.first.map({ $0.isASCII && $0.isUppercase }) != true {
      "\(kind.words) is named \(name); begin its name with a capital letter A to Z\(capitalExample(of: name, kind))"
    } else if kind == .method,
      !name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
    {
      "a method is named \(name); its name is its path, so it is ASCII letters, digits and _"
    } else if kind == .method, let caller = languagesCaller(of: lowercasingFirst(name)) {
      "a method is named \(name); its function would be \(lowercasingFirst(name)), which \(caller), so give it another name"
    } else if !isNameInBothLanguages(name) {
      "\(kind.words) is named \(name), which is no name in Kotlin; write it in letters, digits and _"
    } else {
      nil
    }
  }

  /// Whether the declaration's name stands between backticks, which is then refused.
  mutating func refuseBackticks(of declaration: StructDeclaration) -> Bool {
    guard declaration.name.own.unicodeScalars.contains("`") else { return false }
    refuseName(declaration.name.own, of: declaration.named, at: declaration.place)
    return true
  }

  /// The declaration of a name that differs from this one by its backticks alone, which are two names here.
  private func declaredWithOtherBackticks(_ name: String) -> StructDeclaration? {
    let bare = withoutBackticks(name)
    return declared[.shared(bare == name ? "`\(name)`" : bare)]
  }

  /// What to write of a type that is written between backticks and declared without; "" of one declared between them,
  /// whose own refusal tells of that.
  private func bareName(of type: String) -> String {
    let bare = withoutBackticks(type)
    return bare == type
      ? "" : ", and \(bare) is declared with no backticks; write it with none, \(bare)"
  }

  /// Of a name that Swift takes with no backticks, the fault it has without them, or that they stand there.
  private func nameFault(betweenBackticks name: String, _ kind: Named) -> String? {
    if isNameInBothLanguages(name), Parser.parse(source: "struct \(name) {}").hasError {
      return "\(kind.words) is named `\(name)`, a word Swift reserves; give it another name"
    }
    return nameFault(of: name, kind)
      ?? "\(kind.words) is named `\(name)`, and \(name) is no word Swift reserves; write it with no backticks, \(name), wherever the schema names it"
  }

  /// The name with a capital letter where it is free, as a name a refusal gives is written as it is; none where its
  /// other letters are no name's either, which the next refusal tells.
  private func capitalExample(of name: String, _ kind: Named) -> String {
    let capital = name.prefix(1).uppercased() + name.dropFirst()
    guard capital.first.map({ $0.isASCII && $0.isUppercase }) == true,
      isNameInBothLanguages(capital), kind != .method || capital.allSatisfy(\.isASCII)
    else { return "" }
    let isFree =
      nameFault(of: capital, kind) == nil && declared[.shared(capital)] == nil
      && !methodNames.contains(capital)
    return isFree ? ", \(capital)" : ", and not \(capital), which is taken"
  }

  mutating func visit(_ declaration: StructDeclaration) {
    guard seen.insert(declaration.name).inserted else {
      return
    }
    refuseName(
      declaration.name.own, of: declaration.named, at: declaration.place)
    switch declaration.kind {
    case .structure: break
    case .knownValues(let cases):
      knownValues.append(
        KnownValues(
          name: declaration.name.own, comment: declaration.comment,
          values: values(of: cases, in: declaration)))
      return
    case .choice(let cases):
      reach(cases.flatMap(\.held).map(\.typeWithText.type))
      choices.append(
        Choice(
          name: declaration.name.own, comment: declaration.comment,
          cases: choiceCases(of: cases, in: declaration)))
      return
    }
    if case .other = declaration.inheritance {
      refuseInheritance(of: declaration)
    }
    reach(from: declaration)
    found.append(structure(of: declaration))
  }

  mutating func reach(from declaration: StructDeclaration) {
    reach(declaration.properties.compactMap(\.typeWithText?.type))
  }

  private mutating func reach(_ types: [WrittenType]) {
    for held in types.flatMap(\.names) {
      if let held = declared[.shared(held)] ?? declaredWithOtherBackticks(held) {
        visit(held)
      }
    }
  }

  mutating func visit(methodPart declaration: StructDeclaration) -> Structure {
    if declaration.inheritance != .nothing {
      refuseInheritance(of: declaration)
    }
    reach(from: declaration)
    return structure(of: declaration)
  }

  mutating func refuseInheritance(of declaration: StructDeclaration) {
    let fix =
      switch declaration.name {
      case .part: "take it out, a method's own Input and Output inherit nothing"
      case .shared:
        "write : Error alone on the error body, : Document alone on a document and nothing on another struct"
      }
    refuse(
      "\(declaration.name) is written : \(declaration.inheritance.written.joined(separator: ", ")); \(fix), as the generated type is Codable, Hashable and Sendable already",
      at: declaration.place)
  }

  /// The fields with no fault. It reaches nothing: the caller reaches first.
  private mutating func structure(of declaration: StructDeclaration) -> Structure {
    let name = declaration.name
    var fields: [Field] = []
    var jsonNames: [(field: String, jsonName: String)] = []
    let isDocument = declaration.inheritance == .document
    let renamed = newNames(ofFieldsIn: declaration)
    let keys = codingKeysToWrite(of: declaration, renamed)
    for (index, property) in declaration.properties.enumerated() {
      let twins = declaration.properties.enumerated().filter { $0.element.name == property.name }
      if twins.first?.offset != index {
        continue
      }
      if twins.count > 1 {
        let others = places(twins.dropFirst().map(\.element.place))
        refuse(
          "\(name).\(property.name) is declared here and at \(others); take one out",
          at: property.place)
      }
      if let fault = fieldNameFault(of: property.name, isOfDocument: isDocument) {
        let mend = renamed[property.name].map { rename(property, to: $0, in: declaration, keys) }
        refuse("\(name).\(property.name) \(fault)\(mend ?? "")", at: property.place)
      }
      let type = fieldType(of: property, in: declaration)
      guard let jsonName = jsonName(of: property, in: declaration) else {
        continue
      }
      if let other = jsonNames.first(where: { $0.jsonName == jsonName }) {
        refuse(
          "\(name).\(other.field) and \(name).\(property.name) have one JSON name, \"\(jsonName)\"; give one another raw value in CodingKeys",
          at: keyPlace(of: property, in: declaration))
      }
      jsonNames.append((property.name, jsonName))
      if let type {
        fields.append(
          Field(
            name: property.name, comment: property.comment, isEscaped: property.isEscaped,
            jsonName: jsonName, type: type))
      }
    }
    for key in declaration.codingKeys ?? []
    where !declaration.properties.contains(where: { $0.name == key.name })
      && read.lacks(.member(of: "\(name)"))
    {
      let mayBeDeclared = fieldNameFault(of: key.name, isOfDocument: isDocument) == nil
      let declaring = mayBeDeclared ? " or declare var \(writtenName(key.name)): Type" : ""
      refuse(
        "\(name)'s CodingKeys has a case \(key.name), and \(name) has no field \(key.name); take the case out\(declaring)",
        at: key.place)
    }
    return Structure(name: name, comment: declaration.comment, fields: fields)
  }

  /// What a refused field is to be written as, under the JSON name it has; "" where that is not known or none a schema
  /// may write, of which another refusal tells. keys is codingKeysToWrite's.
  private func rename(
    _ property: Property, to new: String, in declaration: StructDeclaration, _ keys: String?
  ) -> String {
    let old = declaration.codingKey(of: property)
    guard old != nil || read.lacks(.codingKeys(of: "\(declaration.name)")),
      let jsonName = declaration.jsonName(of: property), canBeWritten(jsonName)
    else { return "" }
    let written = keys ?? "case \(writtenName(new)) = \"\(jsonName)\""
    return
      ", var \(writtenName(new)), and write its JSON name in CodingKeys (\(written))\(old == nil ? "" : ", in place of its case there")"
  }

  /// What an unreached struct is told to write to be a document, whose fields may be named less freely.
  func asDocument(_ declaration: StructDeclaration) -> String {
    var document = declaration
    document.inheritance = .document
    var beside: [String] = []
    if let json = declaration.properties.first(where: { $0.name == "json" }),
      let new = newNames(ofFieldsIn: document)[json.name]
    {
      let keys = codingKeysToWrite(of: document, newNames(ofFieldsIn: document))
      beside.append("its json under another name\(rename(json, to: new, in: document, keys))")
    }
    if declaration.properties.allSatisfy(\.mayBeLeftOut) {
      beside.append("a field that is always there, \(fieldToAdd("id", to: document))")
    }
    let with = beside.isEmpty ? "" : ", with \(beside.joined(separator: ", and with ")),"
    return
      "write it struct \(declaration.name): Document\(with) if it is a JSON document of its own, "
  }

  /// The whole enum of a struct that has none and a refused field, which keeps every field's JSON name: every field has a
  /// case, as one with no case is on no wire. nil where the struct has an enum, or no field to rename.
  private func codingKeysToWrite(of declaration: StructDeclaration, _ renamed: [String: String])
    -> String?
  {
    guard declaration.codingKeys == nil, !renamed.isEmpty else { return nil }
    var names: Set<String> = []
    let cases = declaration.properties.map(\.name).filter { names.insert($0).inserted }
      .compactMap { name -> String? in
        guard let new = renamed[name] else { return writtenName(name) }
        return canBeWritten(name) ? "\(writtenName(new)) = \"\(name)\"" : nil
      }
    return "enum CodingKeys: String, CodingKey { case \(cases.joined(separator: ", ")) }"
  }

  /// Whether generate takes a text as a JSON name or a known value.
  private func canBeWritten(_ text: String) -> Bool {
    !text.isEmpty && !cannotStandBetweenQuotes(text) && !hasTooManyMarks(text)
  }

  /// The cases with no fault.
  private mutating func values(of cases: [EnumCase], in declaration: StructDeclaration)
    -> [KnownValue]
  {
    let name = declaration.name.own
    if cases.isEmpty, read.lacks(.member(of: name)) {
      refuse(
        "\(name) has no case; give it one for each value known today, case name or case name = \"wire_value\", or write its fields as String and take it out",
        at: declaration.place)
    }
    var values: [KnownValue] = []
    let renamed = newNames(for: cases.map(\.name), beside: []) { constantNameFault(of: $0) != nil }
    for written in cases {
      let new = renamed[written.name]
      if let new, let fault = constantNameFault(of: written.name) {
        refuse(
          "\(name).\(written.name) \(fault)\(wireValueToWrite(of: written, as: new))",
          at: written.place)
      }
      do throws(Wrong) {
        let value = try checkedWireValue(of: written, in: name)
        guard new == nil else { continue }
        if let other = values.first(where: { $0.wireValue == value }) {
          refuse(
            "\(name).\(other.name) and \(name).\(written.name) have one wire value, \"\(value)\"; take one out",
            at: written.place)
        }
        values.append(
          KnownValue(
            name: written.name, comment: written.comment, isEscaped: written.isEscaped,
            wireValue: value))
      } catch {
        refuse("\(name).\(written.name) \(error.text)", at: written.place)
      }
    }
    return values
  }

  /// The cases with no fault.
  private mutating func choiceCases(of cases: [EnumCase], in declaration: StructDeclaration)
    -> [ChoiceCase]
  {
    var found: [ChoiceCase] = []
    for written in cases {
      do throws(Wrong) {
        let name = try choiceName(of: written)
        guard let structure = try heldStructure(of: written) else { continue }
        found.append(
          ChoiceCase(
            name: name, comment: written.comment, isEscaped: written.isEscaped,
            structure: structure))
      } catch {
        refuse("\(declaration.name).\(written.name) \(error.text)", at: written.place)
      }
    }
    return found
  }

  private func choiceName(of written: EnumCase) throws(Wrong) -> String {
    guard isConstantName(written.name) else {
      throw Wrong(
        text:
          "is no name of a case in both languages; begin it with a small letter a to z, then ASCII letters, digits and _"
      )
    }
    if let own = swiftsOwnName(written.name) {
      throw Wrong(text: "is a case; \(own), so give it another name")
    }
    return written.name
  }

  /// The struct's name as its declaration spells it; nil for one that a declaration with a fault of its own may declare.
  private func heldStructure(of written: EnumCase) throws(Wrong) -> String? {
    let own = written.isEscaped ? "`\(written.name)`" : written.name
    let example = "case \(own)(Struct)"
    switch written.rawValue {
    case .none: break
    case .string(_, written: let raw), .other(written: let raw):
      throw Wrong(
        text: "has the raw value \(raw); its JSON key is its name, so take the raw value out")
    }
    guard let held = written.held.first else {
      throw Wrong(
        text:
          "holds nothing; each case holds one schema struct, \(example), one with no fields where there is nothing to say"
      )
    }
    if written.held.count > 1 {
      throw Wrong(
        text:
          "holds \(written.held.count) values; hold them in the fields of one schema struct, \(example)"
      )
    }
    let text = held.typeWithText.text
    guard held.isPlain else {
      throw Wrong(
        text: "is written with more than its struct's type; write case \(own)(\(text)) alone")
    }
    if held.typeWithText.type == .methodPart {
      throw Wrong(text: "holds \(text)\(methodsOwn)")
    }
    guard case .named(let type) = held.typeWithText.type else {
      throw Wrong(
        text: "holds \(text), which is no schema struct; hold it in a field of one, \(example)")
    }
    if let found = declared[.shared(type)] {
      guard found.named == .structure else {
        throw Wrong(
          text: "holds \(type), which is an enum; hold it in a field of a schema struct, \(example)"
        )
      }
      return found.name.own
    }
    if declaredWithOtherBackticks(type) != nil {
      let toWrite = bareName(of: type)
      if toWrite.isEmpty { return nil }
      throw Wrong(text: "holds \(type)\(toWrite)")
    }
    if Part(rawValue: type) != nil || methodNames.contains(type) {
      throw Wrong(text: "holds \(type)\(methodsOwn)")
    }
    if read.lacks(.structure(type)) {
      let toDeclare = nameFault(of: type, .structure) == nil ? type : "Name"
      let holding =
        toDeclare == type ? "" : ", by a name of its own, and hold it, case \(own)(Name)"
      throw Wrong(
        text:
          "holds \(type), and no schema struct \(type) is declared; declare struct \(toDeclare) { var field: Type }\(holding)"
      )
    }
    return nil
  }

  /// Why a function of this name is not the method's alone: the language calls it with no one asking, or calls another
  /// one in its place.
  private func languagesCaller(of function: String) -> String? {
    switch function {
    case "equals", "hashCode": "every Kotlin object has, and a call of it sends nothing"
    case "then": "JavaScript calls where a client is awaited"
    case "toJSON": "JavaScript calls where a client is given to JSON.stringify"
    case _ where everyObjectsNames.contains(function): "every JavaScript object has for its own use"
    default: nil
    }
  }

  private func swiftsOwnName(_ name: String) -> String? {
    switch name {
    case "self": "Swift reads a type's .self as the type"
    case "none", "some": "Swift reads .\(name) of an optional field as the optional's own"
    default: nil
    }
  }

  /// Why no case of known values may have this name, in the words that follow it; wireValueToWrite(of:as:) gives the
  /// case to write.
  private func constantNameFault(of name: String) -> String? {
    if !isConstantName(name) {
      "is no name of a constant in both languages; begin it with a small letter a to z, then ASCII letters, digits and _"
    } else if let own = constantsOwn(name) {
      "is a case; \(own), so give it another name"
    } else {
      nil
    }
  }

  /// The case to write in place of one whose name is refused, which keeps its wire value; "" for a raw value that is no
  /// wire value, which is refused beside this.
  private func wireValueToWrite(of written: EnumCase, as new: String) -> String {
    guard let value = written.value, canBeWritten(value) else { return "" }
    let comma = isConstantName(written.name) ? "" : ","
    return "\(comma) and write its wire value beside it (case \(writtenName(new)) = \"\(value)\")"
  }

  private func constantsOwn(_ name: String) -> String? {
    switch name {
    case "rawValue": "the generated type has a rawValue of its own"
    case "known": "the generated type has a list known of its own"
    default: swiftsOwnName(name)
    }
  }

  private func isConstantName(_ name: String) -> Bool {
    name.first?.isLowercase == true
      && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
  }

  private func checkedWireValue(of written: EnumCase, in name: String) throws(Wrong) -> String {
    let value = try written.wireValue()
    if value.isEmpty {
      throw Wrong(
        text:
          "has the wire value \"\", which is no value; take the case out, and write a field that may have none as \(name)?"
      )
    }
    if cannotStandBetweenQuotes(value) {
      throw Wrong(
        text:
          "has the wire value \"\(value)\", which holds a quote, a dollar sign or a tab; take the case out: a value with no case is read and kept all the same"
      )
    }
    if hasTooManyMarks(value) {
      throw Wrong(
        text:
          "has a wire value with more than 30 combining marks in a row, which no body is read with; take the case out"
      )
    }
    return value
  }

  /// Whether no body is read with a key or a known value of this text, by the rule of the runtime's
  /// OneRPCWire.whyCostly: a scalar counts as the marks it decomposes to, and one that becomes anything else ends a run.
  private func hasTooManyMarks(_ text: String) -> Bool {
    var run = 0
    return text.unicodeScalars.contains { scalar in
      let decomposed = String(scalar).decomposedStringWithCanonicalMapping.unicodeScalars
      let isMarks = decomposed.allSatisfy {
        $0.properties.canonicalCombiningClass != .notReordered
      }
      run = isMarks ? run + decomposed.count : 0
      return run > 30
    }
  }

  /// Whether a text between plain quotes is another text, in Swift or in Kotlin, or does not compile: Swift takes a tab
  /// between triple quotes alone. Every other control character its parser refuses in the schema. By scalars, as a
  /// compiler reads them: a quote with a combining mark after it is no Character of its own.
  private func cannotStandBetweenQuotes(_ text: String) -> Bool {
    text.unicodeScalars.contains { "\"$\t".unicodeScalars.contains($0) }
  }

  private func keyPlace(of property: Property, in declaration: StructDeclaration) -> SchemaPlace {
    declaration.codingKey(of: property)?.place ?? property.place
  }

  private mutating func jsonName(of property: Property, in declaration: StructDeclaration)
    -> String?
  {
    let field = "\(declaration.name).\(property.name)"
    let place = keyPlace(of: property, in: declaration)
    guard declaration.codingKeys != nil else { return property.name }
    guard let key = declaration.codingKey(of: property) else {
      if read.lacks(.member(of: "\(declaration.name)")) {
        refuse(
          "\(field) has no case in \(declaration.name)'s CodingKeys, so it is not on the wire; give it a case, or take it out of the schema struct",
          at: place)
      }
      return nil
    }
    let jsonName: String
    do throws(Wrong) {
      jsonName = try key.wireValue()
    } catch {
      refuse("\(field)'s case in CodingKeys \(error.text)", at: place)
      return nil
    }
    if jsonName.isEmpty || cannotStandBetweenQuotes(jsonName) {
      refuse(
        "\(field)'s JSON name \"\(jsonName)\" is empty or holds a quote, a dollar sign or a tab; write a name that is not empty and holds none of them",
        at: place)
      return nil
    }
    if hasTooManyMarks(jsonName) {
      refuse(
        "\(field)'s JSON name has more than 30 combining marks in a row, and no body is read with such a key; write a name with fewer",
        at: place)
      return nil
    }
    return jsonName
  }

  private mutating func fieldType(of property: Property, in declaration: StructDeclaration)
    -> FieldType?
  {
    let field = "\(declaration.name).\(property.name)"
    func fault(_ text: String) -> Fault {
      Fault(text, at: property.place)
    }
    // made for a refusal alone, as it is parsed
    var ownVar: String {
      fieldWritten(property.name, isOfDocument: declaration.inheritance == .document)
    }
    if let attribute = property.attributes.first {
      faults.append(
        fault(
          "\(field) has the attribute \(attribute); a field is written \(ownVar): Type alone"
        ))
      return nil
    }
    guard let written = property.typeWithText else {
      faults.append(
        fault(
          "\(field) has no type written after its own name; write it (\(ownVar): Int)"
        ))
      return nil
    }
    let (type, isOptional) = written.type.withoutOptional
    if type == .date {
      return FieldType(value: .time, isOptional: isOptional)
    }
    return wire(
      type, of: FieldWritten(place: property.place, name: field, typeText: written.text)
    ).map { FieldType(value: .wire($0), isOptional: isOptional) }
  }

  /// A field as a refusal of its type names it.
  private struct FieldWritten {
    let place: SchemaPlace
    let name: String
    let typeText: String
  }

  /// The type with its ? taken off already, by withoutOptional: one that is still there is a second.
  private mutating func wire(_ type: WrittenType, of field: FieldWritten) -> Wire? {
    func fault(_ text: String) -> Fault {
      Fault("\(field.name) has type \(field.typeText)\(text)", at: field.place)
    }
    switch type {
    case .string: return .string
    case .bool: return .bool
    case .int: return .int
    case .int64: return .int64
    case .double: return .double
    case .list(let inner):
      let (item, isOptional) = inner.withoutOptional
      return wire(item, of: field).map { .list(Wire.Item(type: $0, isOptional: isOptional)) }
    case .named(let name):
      if let held = declared[.shared(name)] {
        // the declaration's spelling: two of one name are equal here, and are two names to a compiler
        switch held.kind {
        case .structure: return .structure(held.name.own)
        case .knownValues: return .known(held.name.own)
        case .choice: return .choice(held.name.own)
        }
      }
      if declaredWithOtherBackticks(name) != nil {
        let toWrite = bareName(of: name)
        if !toWrite.isEmpty { faults.append(fault(toWrite)) }
      } else if Part(rawValue: name) != nil || methodNames.contains(name) {
        faults.append(fault(methodsOwn))
      } else if read.lacks(.structure(name)) {
        faults.append(fault(", and no schema struct or enum \(name) is declared; \(typeRule)"))
      }
      return nil
    case .methodPart:
      faults.append(fault(methodsOwn))
      return nil
    case .other:
      faults.append(fault(", which the apps cannot read; \(typeRule)"))
      return nil
    case .optional:
      // by scalars: a letter such as U+0D4E is one Character with the ? after it
      var once = field.typeText.unicodeScalars
      while once.contains("??".unicodeScalars) {
        once = once.replacing("??".unicodeScalars, with: "?".unicodeScalars)
      }
      faults.append(
        fault(
          ", an optional of an optional, which JSON cannot tell from an optional; write \(String(once))"
        ))
      return nil
    case .date:
      faults.append(
        fault(
          ", a list of times, which the apps cannot read; write a list of a schema struct that holds the Date"
        ))
      return nil
    }
  }

  private let methodsOwn =
    ", a method or a method's own Input or Output, which no field holds; declare what two methods hold as a schema struct at the top level"

  private let typeRule =
    "a field's type is String, Bool, Int, Int64, Double, Date, T?, [T], a schema struct, an enum of known values, enum Name: String { case a, b }, or an enum of structs, \(choiceWritten(for: "Name"))"
}
