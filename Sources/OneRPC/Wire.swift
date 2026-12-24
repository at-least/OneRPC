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
        file,
        Fault("the file is not UTF-8 text; save it as UTF-8", at: SchemaPlace(file: file, line: 1)))
    )
  }
  for source in sources {
    read.append(declarations(in: source.text, file: source.file))
  }
  return read
}

/// released is the record of what is released, nil where nothing is.
func schema(_ read: Declarations, schemaFolder: String, released: Released?) throws(Refusal)
  -> Schema
{
  var walk = Walk(read, released: released)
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
      "\(errors[0].name) is the schema's error body and has no field that is always there; give it one, \(walk.fieldToAdd("code", to: errors[0])), so the {} of a proxy is not read as it",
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
      "\(document.name) is a document and has no field that is always there; give it one, \(walk.fieldToAdd("id", to: document)), so {} is not read as it",
      at: document.place)
  }
  for inheriting in firsts where inheriting.inheritance != .nothing {
    walk.visit(inheriting)
  }
  let unreached = firsts.filter { !walk.seen.contains($0.name) }
  let mayBeReached = read.methods.isEmpty || !read.lacks(.holder)
  if !mayBeReached {
    // each is read as the document it may become, so that a field no document has is told too
    for declaration in unreached where declaration.named == .structure {
      walk.declared[declaration.name]?.inheritance = .document
    }
  }
  for declaration in unreached.compactMap({ walk.declared[$0.name] }) {
    if !mayBeReached {
      var document = ""
      if declaration.named == .structure {
        let name = "\(declaration.name)"
        let isRefused = walk.nameFault(of: name, .structure) != nil
        let needsField =
          read.lacks(.member(of: name)) && declaration.properties.allSatisfy(\.mayBeLeftOut)
        let field =
          needsField
          ? ", with a field that is always there, \(walk.fieldToAdd("id", to: declaration))," : ""
        document =
          "write it struct \(isRefused ? "<its new name>" : name): Document\(field) if it is a JSON document of its own, "
      }
      walk.refuse(
        "\(declaration.name) is declared and no method or document reaches it; hold it in a field of a method's Input or Output or of a document, \(document)or take it out",
        at: declaration.place)
    }
    walk.visit(declaration)
  }
  walk.refuseOneClassOfTwo()
  for cycle in cycles(in: walk.found, choices: walk.choices) {
    if let first = walk.declared[cycle[0]] {
      walk.refuse(
        "\(cycle.map(\.description).joined(separator: " holds ")) with no list between, and a Swift struct cannot hold itself; hold it in a list",
        at: first.place)
    }
  }
  let faults = read.faults + read.extensionFaults + walk.faults
  guard faults.isEmpty, let error = errors.first else { throw Refusal(faults) }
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
      "\(name) is a method here and \(twin.named.words) at \(twin.place); the generated files hold both under one name, so give the \(twin.named.noun) another name, as the method's is its path",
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

/// A to Z.
private func beginsWithACapitalLetter(_ name: String) -> Bool {
  name.first.map { $0.isASCII && $0.isUppercase } == true
}

/// The first of name, name2, name3, … that is free, to write in a refusal.
private func freeName(_ name: String = "name", isTaken: (String) -> Bool) -> String {
  isTaken(name) ? (2...).lazy.map { "\(name)\($0)" }.first { !isTaken($0) } ?? name : name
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
    let new = taken.contains(small) || isRefused(small) ? freeName(isTaken: taken.contains) : small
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

/// Why no field may have this name, in the words that follow it; newNames(ofFieldsIn:) gives the name to write.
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

/// A field's name as a refusal says to write it.
func nameToWrite(_ name: String, isOfDocument: Bool) -> String {
  fieldNameFault(of: name, isOfDocument: isOfDocument) == nil
    ? writtenName(name) : "<the new name its other refusal gives>"
}

/// Why no schema may have this text for a JSON name or a known value, in the words that follow it.
private func wireFault(of text: String) -> String? {
  if text.isEmpty {
    "is empty"
  } else if cannotStandBetweenQuotes(text) {
    "holds a quote, a dollar sign or a tab"
  } else if hasTooManyMarks(text) {
    "has more than 30 combining marks in a row, with which no body is read"
  } else {
    nil
  }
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

enum Named {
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

  /// What a new name changes beside itself: a type's is on no wire.
  var changes: String {
    self == .method ? "; its name is its path, so the path changes with it" : ""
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
  /// Released.names.
  let released: Set<String>
  /// What is released and declared no more. Released.gone says to put back each that no part left unread may declare.
  private let undeclared: [Released.Undeclared]
  /// Of each method, struct and enum, with no backticks, as a refusal says to write it.
  private let namesDeclared: Set<String>
  var declared: [StructName: StructDeclaration]
  let methodNames: Set<String>
  /// The names that a refusal gives to no struct it says to declare, as nameOnAMac has them: each that is declared or
  /// that a field or a case names as its type, what is released, and each given before.
  private var namesTaken: Set<String>
  var seen: Set<StructName> = []
  var found: [Structure] = []
  var knownValues: [KnownValues] = []
  var choices: [Choice] = []
  var faults: [Fault] = []

  init(_ read: Declarations, released: Released?) {
    self.read = read
    self.released = released?.names ?? []
    undeclared = released?.undeclared(in: read) ?? []
    namesDeclared = read.namesWithoutBackticks
    declared = Dictionary(read.firsts.map { ($0.name, $0) }) { first, _ in first }
    methodNames = Set(read.methods.map(\.name))
    let parts = read.methods.flatMap { [$0.input, $0.output].compactMap(\.self) }
    let names = (read.structs + parts).flatMap { [$0.name.own] + $0.typesHeld.flatMap(\.names) }
    namesTaken = Set(
      (namesDeclared + names.map(withoutBackticks) + undeclared.map(\.name)).map(nameOnAMac))
  }

  mutating func refuse(_ text: String, at place: SchemaPlace) {
    faults.append(Fault(text, at: place))
  }

  /// A class that Kotlin's compiler names by its own name alone.
  private struct OwnClass {
    let name: String
    /// nil of the class that the file's functions stand in.
    let declaration: (kind: Named, place: SchemaPlace)?
  }

  /// Each such class of the file: its functions' own, and that of each type and of each method with a field. A method
  /// with none has the class of its function alone, and those of two functions that differ in capitals alone the compiler
  /// tells apart by a number, keep$1 and kEEP$2, which integration/kotlin's tests hold.
  private var ownClasses: [OwnClass] {
    [OwnClass(name: "Api_generatedKt", declaration: nil)]
      + read.methods.filter(\.hasAClass).map {
        OwnClass(name: $0.name, declaration: (.method, $0.place))
      }
      + read.firsts.map { OwnClass(name: $0.name.own, declaration: ($0.named, $0.place)) }
  }

  /// Kotlin's compiler writes each class into a file by its name, and says nothing of one that a Mac puts in another's
  /// place. What is released comes first and is not refused, as it can be renamed no more, and Kotlin is built on Linux
  /// too; then the methods, as a method's path has its name.
  mutating func refuseOneClassOfTwo() {
    var found: [String: String] = [:]
    // two of one name have a refusal of their own
    var names: Set<String> = []
    let stays = { [released] (one: OwnClass) in
      one.declaration == nil || released.contains(one.name)
    }
    for one in ownClasses.filter(stays) + ownClasses.filter({ !stays($0) }) {
      let name = one.name
      guard let (kind, place) = one.declaration else {
        found[nameOnAMac(name)] = "\(name), the class of the Kotlin file's functions"
        continue
      }
      guard nameFault(of: name, kind) == nil, names.insert(name).inserted else { continue }
      if let other = found[nameOnAMac(name)] {
        if !stays(one) {
          refuse(
            "\(kind.words) is named \(name), \(differsInCapitalsAlone(from: other))\(kind.changes)",
            at: place)
        }
      } else {
        found[nameOnAMac(name)] = "\(name) at \(place)"
      }
    }
  }

  /// What a new name is refused beside, as refuseOneClassOfTwo does, now or once what is released is put back; own is the
  /// name it is given in place of. Each is by its name with no backticks, as it is told to be written. None where the name
  /// is released itself, which is not refused, and for a method with no field.
  private func twins(of name: String, _ kind: Named, inPlaceOf own: String) -> [String] {
    guard !released.contains(name),
      kind != .method
        || read.methods.contains(where: { withoutBackticks($0.name) == own && $0.hasAClass })
    else { return [] }
    return
      (ownClasses.map { withoutBackticks($0.name) } + undeclared.filter(\.hasAClass).map(\.name))
      .filter { $0 != name && $0 != own && nameOnAMac($0) == nameOnAMac(name) }
  }

  /// The released name to put back in the place of a declaration's own, which is given here with no backticks: one of its
  /// kind that differs from it in capitals alone and is declared no more. Several declarations may be like it, and one alone
  /// is given it: the one that a capital first letter makes it of, else the first. One that keeps its name takes it from
  /// none.
  private func releasedName(inPlaceOf name: String, _ kind: Named) -> String? {
    let declared: [(name: String, kind: Named)] =
      read.methods.map { ($0.name, .method) } + read.firsts.map { ($0.name.own, $0.named) }
    let renamed = declared.filter {
      $0.kind == kind && nameOnAMac(withoutBackticks($0.name)) == nameOnAMac(name)
        && !released.contains($0.name) && !beginsWithACapitalLetter($0.name)
    }.map { withoutBackticks($0.name) }
    return releasedNames(like: name, among: [kind]).first { back in
      (renamed.first { uppercasingFirst($0) == back } ?? renamed.first) == name
    }
  }

  /// The names of what is released, of these kinds, and to be put back, that differ from this one in capitals alone; none
  /// where this one is released itself.
  private func releasedNames(like name: String, among kinds: Set<Named>) -> [String] {
    guard !released.contains(name) else { return [] }
    return undeclared.filter {
      kinds.contains($0.kind) && nameOnAMac($0.name) == nameOnAMac(name)
        && read.lacks(.structure($0.name))
    }.map(\.name)
  }

  private func differsInCapitalsAlone(from other: String) -> String {
    "which differs in capitals alone from \(other): Kotlin's compiler writes a file of each class by its name, and a Mac holds the two as one, so one class is lost; give it another name"
  }

  mutating func refuseName(_ name: String, of kind: Named, at place: SchemaPlace) {
    if let fault = nameFault(of: name, kind) {
      refuse(fault, at: place)
    }
  }

  func nameFault(of name: String, _ kind: Named) -> String? {
    if name.unicodeScalars.contains("`") {
      nameFault(betweenBackticks: withoutBackticks(name), kind)
    } else if isOwnName(name) {
      "\(kind.words) is named \(name); the generated files' own names begin with OneRPC, so begin its name with another word\(kind.changes)"
    } else if takenNames.contains(name) {
      "\(kind.words) is named \(name), a name the generated files use; give it another name\(kind.changes)"
    } else if !beginsWithACapitalLetter(name) {
      "\(kind.words) is named \(name); begin its name with a capital letter A to Z\(releasedName(inPlaceOf: name, kind).map { ", \($0), as it is released" } ?? capitalExample(of: name, kind) + kind.changes)"
    } else if kind == .method,
      !name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
    {
      "a method is named \(name); write it in ASCII letters, digits and _\(kind.changes)"
    } else if kind == .method, let caller = languagesCaller(of: lowercasingFirst(name)) {
      "a method is named \(name); its function would be \(lowercasingFirst(name)), which \(caller), so give it another name\(kind.changes)"
    } else if !isNameInBothLanguages(name) {
      "\(kind.words) is named \(name), which is no name in Kotlin; write it in letters, digits and _"
    } else {
      nil
    }
  }

  /// The declaration of a name that differs from this one by its backticks alone, which are two names here.
  private func declaredWithOtherBackticks(_ name: String) -> StructDeclaration? {
    let bare = withoutBackticks(name)
    return declared[.shared(bare == name ? "`\(name)`" : bare)]
  }

  /// What to write of a type that is written between backticks and declared without; nil of one declared between them,
  /// whose own refusal tells of that.
  private func bareName(of type: String) -> String? {
    let bare = withoutBackticks(type)
    return bare == type
      ? nil : ", and \(bare) is declared with no backticks; write it with none, \(bare)"
  }

  /// Of a name that Swift takes with no backticks, the fault it has without them, or that they stand there.
  private func nameFault(betweenBackticks name: String, _ kind: Named) -> String? {
    if isNameInBothLanguages(name), Parser.parse(source: "struct \(name) {}").hasError {
      return
        "\(kind.words) is named `\(name)`, a word Swift reserves; give it another name\(kind.changes)"
    }
    if let fault = nameFault(of: name, kind) { return fault }
    let back = releasedName(inPlaceOf: name, kind)
    // one with a small first letter is given another name, and this one keeps its own
    if back == nil,
      let other = twins(of: name, kind, inPlaceOf: name).first(where: beginsWithACapitalLetter)
    {
      return
        "\(kind.words) is named `\(name)`, and \(name) is no word Swift reserves and differs from \(other) in capitals alone; give it another name, with no backticks\(kind.changes)"
    }
    let toWrite = back.map { "\($0), as it is released" } ?? name
    return
      "\(kind.words) is named `\(name)`, and \(name) is no word Swift reserves; write it with no backticks, \(toWrite), wherever the schema names it"
  }

  /// The name with a capital letter where it is free, as a name a refusal gives is written as it is, and why none is given
  /// where it is not; how to write the other letters where they are no name's either.
  private func capitalExample(of name: String, _ kind: Named) -> String {
    let others = name.dropFirst()
    guard isNameInBothLanguages("A\(others)"), kind != .method || others.allSatisfy(\.isASCII)
    else {
      return kind == .method
        ? ", then ASCII letters, digits and _" : ", then letters, digits and _"
    }
    let capital = uppercasingFirst(name)
    guard beginsWithACapitalLetter(capital) else { return "" }
    if nameFault(of: capital, kind) != nil || namesDeclared.contains(capital)
      || undeclared.contains(where: { $0.name == capital })
    {
      return ", and not \(capital), which is taken"
    }
    if let other = twins(of: capital, kind, inPlaceOf: name).first {
      return ", and not \(capital), which differs from \(other) in capitals alone"
    }
    return read.lacks(.structure(capital))
      ? ", \(capital)"
      : "; no name is given here, as what another refusal says is not read may have it"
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
      reach(from: declaration)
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
    for held in declaration.typesHeld.flatMap(\.names) {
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
      if let fault = fieldNameFault(of: property.name, isOfDocument: isDocument),
        let new = renamed[property.name]
      {
        refuse(
          "\(name).\(property.name) \(fault)\(fieldToWrite(property, as: new, in: declaration, keys))",
          at: property.place)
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
      // its JSON name, where a schema can hold it
      let kept = key.value.flatMap { wireFault(of: $0) == nil ? "\"\($0)\"" : nil }
      // as it is written, but a value written over some lines, which would end the refusal's line, as its JSON name
      let written = key.rawValue.written.flatMap { $0.contains(where: \.isNewline) ? kept : $0 }
      refuse(
        "\(name)'s CodingKeys has a case \(key.name)\(written.map { " = \($0)" } ?? ""), and \(name) has no field \(key.name); if a field was renamed from it, write case <the field's new name> = \(kept ?? "\"json_name\"") in its place, else take the case out",
        at: key.place)
    }
    return Structure(name: name, comment: declaration.comment, fields: fields)
  }

  /// A field to write in a struct that has none that is always there, by a name that no field, no JSON name and no new name
  /// there has. The struct has a CodingKeys, or is told to write one where a field gets a new name.
  func fieldToAdd(_ name: String, to declaration: StructDeclaration) -> String {
    let renamed = newNames(ofFieldsIn: declaration)
    let taken = Set(
      declaration.properties.flatMap { [$0.name, declaration.jsonName(of: $0)].compactMap(\.self) }
        + (declaration.codingKeys ?? []).map(\.name) + renamed.values)
    let free = freeName(name, isTaken: taken.contains)
    let hasKeys = declaration.codingKeys != nil || !renamed.isEmpty
    return "var \(free): String\(hasKeys ? ", with case \(free) in CodingKeys" : "")"
  }

  /// What stands in place of a new name in a declaration that is not read whole; nil in one that is.
  private func whatComesFirst(in name: String, before onWire: String) -> String? {
    read.whatToWriteFirst(in: name).map {
      ", but first write \($0): generate then says how to write it and its \(onWire)"
    }
  }

  /// A refused field under its new name, with the JSON name it has. One that no schema may write, or that the field has
  /// none of, is told by a refusal of its own. keys is codingKeysToWrite's, nil where the struct has a CodingKeys.
  private func fieldToWrite(
    _ property: Property, as new: String, in declaration: StructDeclaration, _ keys: String?
  ) -> String {
    if let first = whatComesFirst(in: "\(declaration.name)", before: "JSON name") { return first }
    let field = "; write it var \(writtenName(new))"
    let old = declaration.codingKey(of: property)
    guard let jsonName = declaration.jsonName(of: property), wireFault(of: jsonName) == nil else {
      return old == nil ? field : "\(field), and its case in CodingKeys by that name"
    }
    if let keys { return "\(field), and its JSON name in CodingKeys (\(keys))" }
    return old == nil
      ? field
      : "\(field), and its JSON name in CodingKeys (case \(writtenName(new)) = \"\(jsonName)\"), in place of its case there"
  }

  /// The whole enum of a struct that has none and a refused field, which keeps every field's JSON name: every field has a
  /// case, as one with no case is on no wire. nil where the struct has an enum, or no field to rename.
  private func codingKeysToWrite(of declaration: StructDeclaration, _ renamed: [String: String])
    -> String?
  {
    guard declaration.codingKeys == nil, !renamed.isEmpty else { return nil }
    var names: Set<String> = []
    let cases = declaration.properties.map(\.name).filter { names.insert($0).inserted }
      .map { name in
        guard let new = renamed[name] else { return writtenName(name) }
        return wireFault(of: name) == nil
          ? "\(writtenName(new)) = \"\(name)\"" : writtenName(new)
      }
    return "enum CodingKeys: String, CodingKey { case \(cases.joined(separator: ", ")) }"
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
        let toWrite =
          whatComesFirst(in: name, before: "wire value") ?? wireValueToWrite(of: written, as: new)
        refuse("\(name).\(written.name) \(fault)\(toWrite)", at: written.place)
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
    // the classes that the enum's own holds beside those of its cases
    var classes = [
      nameOnAMac("Companion"): "Companion, which Kotlin writes in each such enum",
      nameOnAMac("OneRPCCases"): "OneRPCCases, which the generated enum holds",
    ]
    // what is released comes first and is not refused, as in refuseOneClassOfTwo
    let releasedCases = cases.map(\.name).filter {
      released.contains("\(declaration.name).\($0)")
    }
    for name in releasedCases where classes[nameOnAMac(name)] == nil {
      classes[nameOnAMac(name)] = name
    }
    for written in cases {
      do throws(Wrong) {
        let name = try choiceName(of: written)
        if !releasedCases.contains(name) {
          if let other = classes[nameOnAMac(name)] {
            throw Wrong(
              text: "is a case \(differsInCapitalsAlone(from: other))\(caseChanges)")
          }
          classes[nameOnAMac(name)] = name
        }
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

  private let caseChanges =
    "; its name is its JSON key, so the key on the wire changes with it"

  private func choiceName(of written: EnumCase) throws(Wrong) -> String {
    let changes = "\(caseChanges), and no schema can keep \"\(written.name)\""
    guard isConstantName(written.name) else {
      throw Wrong(
        text:
          "is no name of a case in both languages; begin it with a small letter a to z, then ASCII letters, digits and _\(changes)"
      )
    }
    if let own = swiftsOwnName(written.name) {
      throw Wrong(text: "is a case; \(own), so give it another name\(changes)")
    }
    return written.name
  }

  /// The struct's name as its declaration spells it; nil for one that a declaration with a fault of its own may declare.
  private mutating func heldStructure(of written: EnumCase) throws(Wrong) -> String? {
    let own = written.isEscaped ? "`\(written.name)`" : written.name
    let example = "case \(own)(Struct)"
    if let raw = written.rawValue.written {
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
      guard let toWrite = bareName(of: type) else { return nil }
      throw Wrong(text: "holds \(type)\(toWrite)")
    }
    if Part(rawValue: type) != nil || methodNames.contains(type) {
      throw Wrong(text: "holds \(type)\(methodsOwn)")
    }
    if read.lacks(.structure(type)) {
      var (toDeclare, holding) = (type, "")
      if nameFault(of: type, .structure) != nil
        || !twins(of: type, .structure, inPlaceOf: type).isEmpty
      {
        toDeclare = freeName("Name") {
          namesTaken.contains(nameOnAMac($0)) || !read.lacks(.structure($0))
        }
        namesTaken.insert(nameOnAMac(toDeclare))
        holding = ", by a name of its own, and hold it, case \(own)(\(toDeclare))"
      }
      let another = toHoldInstead(of: type, among: [.structure]) { "case \(own)(\($0))" }
      throw Wrong(
        text:
          "holds \(type), and no schema struct \(type) is declared; \(another.map { "\($0), or " } ?? "")declare struct \(toDeclare) { var field: Type }\(holding)"
      )
    }
    return nil
  }

  /// What to hold in place of a type that nothing declares, in the words of a refusal: what differs from it in capitals
  /// alone, the likelier slip, of these kinds, written as toHold says of its name. What is released and to be put back goes
  /// before what is declared. nil where there is none, and where the type is released itself, as another refusal says to put
  /// it back.
  private mutating func toHoldInstead(
    of type: String, among kinds: Set<Named>, toHold: (String) -> String
  ) -> String? {
    let type = withoutBackticks(type)
    guard !released.contains(type) else { return nil }
    let nearly = read.firsts.filter {
      kinds.contains($0.named) && nameOnAMac(withoutBackticks($0.name.own)) == nameOnAMac(type)
    }
    if let back = releasedNames(like: type, among: kinds).first {
      // what is told to take that name is held by it, so no refusal says to take it out
      for found in nearly
      where releasedName(inPlaceOf: withoutBackticks(found.name.own), found.named) == back {
        visit(found)
      }
      return "hold \(back), as it is released, \(toHold(back))"
    }
    let free = nearly.first { nameFault(of: $0.name.own, $0.named) == nil }
    guard let found = free ?? nearly.first else { return nil }
    // it is to be held, so no refusal says to take it out
    visit(found)
    return
      "hold \(found.name), declared at \(found.place), \(free == nil ? "by its new name" : toHold(found.name.own))"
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
    guard let value = written.value, wireFault(of: value) == nil else { return "" }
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
    guard let fault = wireFault(of: value) else { return value }
    let instead =
      if value.isEmpty {
        ", and write a field that may have none as \(name)?"
      } else if hasTooManyMarks(value) {
        ""
      } else {
        ": a value with no case is read and kept all the same"
      }
    throw Wrong(
      text: "has the wire value \"\(value)\", which \(fault); take the case out\(instead)")
  }

  private func keyPlace(of property: Property, in declaration: StructDeclaration) -> SchemaPlace {
    declaration.codingKey(of: property)?.place ?? property.place
  }

  private mutating func jsonName(of property: Property, in declaration: StructDeclaration)
    -> String?
  {
    // of a struct that is not read whole, what is read may be none of the wire's
    guard read.lacks(.member(of: "\(declaration.name)")) else { return nil }
    let field = "\(declaration.name).\(property.name)"
    let place = keyPlace(of: property, in: declaration)
    let key = declaration.codingKey(of: property)
    if key == nil, declaration.codingKeys != nil {
      let toWrite =
        "case \(nameToWrite(property.name, isOfDocument: declaration.inheritance == .document))"
      refuse(
        "\(field) has no case in \(declaration.name)'s CodingKeys, so it is not on the wire; give it a case, \(toWrite), or \(toWrite) = \"json_name\" where its JSON name is another, or take it out of the schema struct",
        at: place)
      return nil
    }
    do throws(Wrong) {
      let jsonName = try key?.wireValue() ?? property.name
      guard let fault = wireFault(of: jsonName) else { return jsonName }
      refuse(
        "\(field)'s JSON name \"\(jsonName)\" \(fault), and no schema can keep it; write another, and the key on the wire changes with it",
        at: place)
    } catch {
      refuse("\(field)'s case in CodingKeys \(error.text)", at: place)
    }
    return nil
  }

  private mutating func fieldType(of property: Property, in declaration: StructDeclaration)
    -> FieldType?
  {
    let name = "\(declaration.name).\(property.name)"
    if let attribute = property.attributes.first {
      refuse(
        "\(name) has the attribute \(attribute); a field is written \(varToWrite(property, in: declaration)): Type alone",
        at: property.place)
      return nil
    }
    guard let written = property.typeWithText else {
      refuse(
        "\(name) has no type written after its own name; write it (\(varToWrite(property, in: declaration)): \(property.typeToWrite))",
        at: property.place)
      return nil
    }
    let (type, isOptional) = written.type.withoutOptional
    if type == .date {
      return FieldType(value: .time, isOptional: isOptional)
    }
    let field = FieldWritten(property: property, declaration: declaration, typeText: written.text)
    return wire(type, of: field).map { FieldType(value: .wire($0), isOptional: isOptional) }
  }

  /// A field to write, up to its type.
  private func varToWrite(_ property: Property, in declaration: StructDeclaration) -> String {
    "var \(nameToWrite(property.name, isOfDocument: declaration.inheritance == .document))"
  }

  /// A field as a refusal of its type names it.
  private struct FieldWritten {
    let property: Property
    let declaration: StructDeclaration
    let typeText: String

    /// The type's text with another text in place of a part. By scalars: a letter such as U+0D4E is one Character with
    /// the ? after it.
    func typeText(with new: String, inPlaceOf old: String) -> String {
      String(typeText.unicodeScalars.replacing(old.unicodeScalars, with: new.unicodeScalars))
    }
  }

  /// The type with its ? taken off already, by withoutOptional: one that is still there is a second.
  private mutating func wire(_ type: WrittenType, of field: FieldWritten) -> Wire? {
    func fault(_ text: String) -> Fault {
      Fault(
        "\(field.declaration.name).\(field.property.name) has type \(field.typeText)\(text)",
        at: field.property.place)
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
        if let toWrite = bareName(of: name) { faults.append(fault(toWrite)) }
      } else if Part(rawValue: name) != nil || methodNames.contains(name) {
        faults.append(fault(methodsOwn))
      } else if read.lacks(.structure(name)) {
        let toWrite = varToWrite(field.property, in: field.declaration)
        let another = toHoldInstead(of: name, among: [.structure, .anEnum]) {
          "\(toWrite): \(field.typeText(with: $0, inPlaceOf: name))"
        }
        faults.append(
          fault(
            ", and no schema struct or enum \(name) is declared; \(another.map { "\($0), or write another type; " } ?? "")\(typeRule)"
          ))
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
