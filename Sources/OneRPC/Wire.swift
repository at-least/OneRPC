/// Every switch over it names each case, with no default, so the compiler asks about a case added later.
enum FieldType: Equatable {
  case time
  case value(Wire)

  var structureOutsideLists: String? {
    switch self {
    case .time: nil
    case .value(let value): value.structureOutsideLists
    }
  }

  var structure: String? {
    switch self {
    case .time: nil
    case .value(let value): value.structure
    }
  }

  /// Whether nil is a value of it: a missing key then reads as nil.
  var isOptional: Bool {
    switch self {
    case .time, .value(.optional): true
    case .value(.string), .value(.bool), .value(.int), .value(.int64), .value(.double),
      .value(.structure), .value(.list):
      false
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
  case list(Wire)
  case optional(Wire)

  var structureOutsideLists: String? {
    switch self {
    case .structure(let name): name
    case .optional(let inner): inner.structureOutsideLists
    case .string, .bool, .int, .int64, .double, .list: nil
    }
  }

  var structure: String? {
    switch self {
    case .structure(let name): name
    case .list(let inner), .optional(let inner): inner.structure
    case .string, .bool, .int, .int64, .double: nil
    }
  }
}

struct Field: Equatable {
  let name: String
  let isEscaped: Bool
  let jsonName: String
  let type: FieldType
}

struct Structure: Equatable {
  let name: StructName
  let fields: [Field]

  var hasTime: Bool { fields.contains { $0.type == .time } }
}

let takenNames: Set<String> = [
  "String", "Bool", "Int", "Int64", "Double", "Date", "API", "APITransport", "CodingKeys",
  "CodingKey", "Decoder", "Encoder", "Codable", "Hashable", "Sendable", "Foundation", "Type",
  "Protocol",
  "Boolean", "Long", "List", "Json", "KSerializer", "SerialName", "Serializable",
  "SerialDescriptor", "PrimitiveSerialDescriptor", "PrimitiveKind", "JsonDecoder", "ApiJson",
  "ApiTimeSerializer", "ApiNothing", "ApiTransport", "API_PATH_PREFIX", "APIRequest", "APIVerb",
  "APIResponse",
  "APICallError", "APINothing", "ApiRequest", "ApiResponse", "ApiCallException", "ApiRefused",
  "ApiUnreadableAnswer", "ApiUnwritableInput", "ApiVerb", "IllegalArgumentException", "Exception",
  "Throwable", "GET", "POST", "Input", "Output",
]

struct Schema {
  /// The schema structs outside the methods, each after those it holds outside a list.
  var shared: [Structure]
  var methods: [Method]
  /// The name of the one struct of shared written : Error, the body of a response of another status than 200.
  var errorBody: String

  var structures: [Structure] { shared + methods.flatMap(\.structures) }
}

/// Its Input and Output are named .part(.input, of: name) and .part(.output, of: name). One the schema declares
/// with no field is nil: the generated files hold no type for it, the client function takes no input or returns
/// nothing, and so does the handler's.
struct Method {
  let name: String
  let call: Call
  let output: Structure?

  enum Call {
    /// A GET, which a cache in front of the server can answer, so it is called signed out.
    case get
    case post(input: Structure?, access: Access)
  }

  var structures: [Structure] {
    switch call {
    case .get: [output].compactMap(\.self)
    case .post(let input, _): [input, output].compactMap(\.self)
    }
  }
}

enum Access {
  case signedOut
  case signedIn
}

/// What a method's enum inherits, which says who calls it.
enum Marker: String, CaseIterable {
  case signedIn = "SignedIn"
  case signedOut = "SignedOut"
  case get = "Get"

  /// "enum Put: SignedIn (or : SignedOut, or : Get)"
  static func written(for name: String) -> String {
    let others = allCases.dropFirst().map { "or : \($0.rawValue)" }.joined(separator: ", ")
    return "enum \(name): \(allCases[0].rawValue) (\(others))"
  }
}

/// Throws one Refusal of every fault found. A fault of one declaration stops the checks that read what it refused
/// and no other: a declaration refused as a whole has its inside unread, and nothing is said to be missing that it
/// or a file that is not read may hold.
func schema(sources: [(file: String, text: String)], notUTF8: [String], schemaFolder: String)
  throws(Refusal) -> Schema
{
  var read = Declarations()
  for file in notUTF8 {
    read.append(
      unreadable(Fault("the file is not UTF-8 text; save it as UTF-8", file: file, line: 1)))
  }
  for source in sources {
    read.append(declarations(in: source.text, file: source.file))
  }
  var walk = Walk(read)
  let firsts = read.firsts
  for first in firsts {
    let all = read.structs.filter { $0.name == first.name }
    if all.count > 1 {
      walk.refuse(
        "the schema struct \(first.name) is declared here and at \(places(all.dropFirst())); take one out",
        file: first.file, line: first.line)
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
      // a later declaration: how its text is written is told, and what its fields name is reached
      for part in [declared.input, declared.output].compactMap(\.self) {
        walk.reach(from: part)
      }
      continue
    }
    if twins.count > 1 {
      walk.refuse(
        "the method \(declared.name) is declared here and at \(places(twins.dropFirst().map { read.methods[$0] })); take one out",
        file: declared.file, line: declared.line)
    }
    if let made = method(declared, walk: &walk) {
      methods.append(made)
    }
  }
  let errors = firsts.filter { $0.inheritance == .errorBody }
  if errors.count > 1 {
    walk.refuse(
      "\(errors[0].name) is written : Error here and another schema struct at \(places(errors.dropFirst())); the schema has one error body, so take : Error off one",
      file: errors[0].file, line: errors[0].line)
  }
  for error in errors {
    walk.visit(error)
  }
  if errors.count == 1, errors[0].properties.isEmpty {
    walk.refuse(
      "\(errors[0].name) is the schema's error body and has no field; give it one, var code: String, so a body that is no JSON object is not read as it",
      file: errors[0].file, line: errors[0].line)
  }
  if read.lacks(.errorBody) {
    walk.faults.append(
      Fault(
        "no error body is declared under \(schemaFolder); declare the one schema struct written : Error, which a response of another status than 200 holds: struct ErrorBody: Error { var code: String }"
      ))
  }
  // refused for what it inherits, and read whole wherever it is declared
  for inheriting in firsts where inheriting.inheritance != .nothing {
    walk.visit(inheriting)
  }
  let unreached = firsts.filter { !walk.seen.contains($0.name) }
  // with no method, or with fields unread, what reaches each struct cannot be told: each is read whole
  let mayBeReached = read.methods.isEmpty || !read.lacks(.holder)
  for declaration in unreached {
    if mayBeReached {
      walk.visit(declaration)
    } else {
      walk.refuse(
        "\(declaration.name) is declared and no method reaches it; hold it in a field of a method's Input or Output, or take it out",
        file: declaration.file, line: declaration.line)
    }
  }
  for cycle in cycles(in: walk.found) {
    if let first = walk.declared[cycle[0]] {
      walk.refuse(
        "\(cycle.map(\.description).joined(separator: " holds ")) with no list between, and a Swift struct cannot hold itself; hold it in a list",
        file: first.file, line: first.line)
    }
  }
  guard walk.faults.isEmpty, read.faults.isEmpty, let error = errors.first else {
    throw Refusal(read.faults + walk.faults)
  }
  return Schema(shared: walk.found, methods: methods, errorBody: error.name.own)
}

/// "Schema/A.swift:2 and at Schema/B.swift:1"
private func places(_ declared: some Sequence<StructDeclaration>) -> String {
  declared.map { "\($0.file):\($0.line)" }.joined(separator: " and at ")
}

private func places(_ declared: some Sequence<MethodDeclaration>) -> String {
  declared.map { "\($0.file):\($0.line)" }.joined(separator: " and at ")
}

/// nil for a method with a fault in what a Method is made of.
private func method(_ declared: MethodDeclaration, walk: inout Walk) -> Method? {
  let name = declared.name
  walk.refuseName(name, of: .method, file: declared.file, line: declared.line)
  if let twin = walk.declared[.shared(name)] {
    walk.refuse(
      "\(name) is a method here and a schema struct at \(twin.file):\(twin.line); the generated files hold both under one name, so give one another name",
      file: declared.file, line: declared.line)
  }
  let input = declared.input.map { walk.visit(methodPart: $0) }
  let output = declared.output.map { walk.visit(methodPart: $0) }
  let held = { (structure: Structure) in structure.fields.isEmpty ? nil : structure }
  if output == nil {
    walk.refuse(
      "\(name) declares no struct Output; a method's answer is written struct Output { … } inside it, with no fields when it answers nothing",
      file: declared.file, line: declared.line)
  }
  switch declared.marker {
  case .get:
    if let written = declared.input {
      walk.refuse(
        "\(name) is a Get, which is sent with no body, and declares struct Input; take the Input out, or write enum \(name): SignedOut",
        file: declared.file, line: written.line)
    }
    return output.map { Method(name: name, call: .get, output: held($0)) }
  case .signedIn, .signedOut:
    guard let input else {
      walk.refuse(
        "\(name) declares no struct Input; what a method takes is written struct Input { … } inside it, with no fields when it takes nothing",
        file: declared.file, line: declared.line)
      return nil
    }
    let access: Access = declared.marker == .signedIn ? .signedIn : .signedOut
    return output.map {
      Method(name: name, call: .post(input: held(input), access: access), output: held($0))
    }
  case nil:
    return nil
  }
}

enum Named {
  case method
  case structure

  var words: String {
    switch self {
    case .method: "a method"
    case .structure: "a schema struct"
    }
  }
}

/// Every cycle that shares no struct with one before it.
private func cycles(in structures: [Structure]) -> [[StructName]] {
  var held: [StructName: [StructName]] = [:]
  for structure in structures {
    held[structure.name] = structure.fields.compactMap {
      $0.type.structureOutsideLists.map(StructName.shared)
    }
  }
  var done: Set<StructName> = []
  func search(_ name: StructName, path: [StructName]) -> [StructName]? {
    if let start = path.firstIndex(of: name) {
      return Array(path[start...]) + [name]
    }
    if done.contains(name) {
      return nil
    }
    for inner in held[name] ?? [] {
      if let found = search(inner, path: path + [name]) {
        return found
      }
    }
    done.insert(name)
    return nil
  }
  var found: [[StructName]] = []
  for structure in structures {
    if let cycle = search(structure.name, path: []) {
      found.append(cycle)
      done.formUnion(cycle)
    }
  }
  return found
}

private struct Walk {
  let read: Declarations
  /// The first declaration of each schema struct's name.
  let declared: [StructName: StructDeclaration]
  let methodNames: Set<String>
  var seen: Set<StructName> = []
  var found: [Structure] = []
  var faults: [Fault] = []

  init(_ read: Declarations) {
    self.read = read
    declared = Dictionary(read.firsts.map { ($0.name, $0) }) { first, _ in first }
    methodNames = Set(read.methods.map(\.name))
  }

  mutating func refuse(_ text: String, file: String, line: Int) {
    faults.append(Fault(text, file: file, line: line))
  }

  mutating func refuseName(_ name: String, of kind: Named, file: String, line: Int) {
    if name.contains("`") {
      refuse(
        "\(kind.words) is named \(name), a word Swift reserves; give it another name", file: file,
        line: line)
    } else if takenNames.contains(name) {
      refuse(
        "\(kind.words) is named \(name), a name the generated files use; give it another name",
        file: file, line: line)
    } else if name.first.map({ $0.isASCII && $0.isUppercase }) != true {
      let capital = name.prefix(1).uppercased() + name.dropFirst()
      let example = capital.first.map { $0.isASCII && $0.isUppercase } == true ? ", \(capital)" : ""
      refuse(
        "\(kind.words) is named \(name); begin its name with a capital letter A to Z\(example)",
        file: file, line: line)
    } else if kind == .method,
      !name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
    {
      refuse(
        "a method is named \(name); its name is its path, so it is ASCII letters, digits and _",
        file: file, line: line)
    }
  }

  /// A struct outside the methods, found once, after the structs its fields hold.
  mutating func visit(_ declaration: StructDeclaration) {
    guard seen.insert(declaration.name).inserted else {
      return
    }
    refuseName(declaration.name.own, of: .structure, file: declaration.file, line: declaration.line)
    if case .other = declaration.inheritance {
      refuseInheritance(of: declaration)
    }
    reach(from: declaration)
    found.append(structure(of: declaration))
  }

  /// Visits each struct its fields name, however a field is written: one the checks refuse reaches all the same.
  mutating func reach(from declaration: StructDeclaration) {
    for property in declaration.properties {
      for held in property.type?.names ?? [] {
        if let held = declared[.shared(held)] {
          visit(held)
        }
      }
    }
  }

  /// A method's Input or Output, which no field holds and no name check reads: its name is the method's.
  mutating func visit(methodPart declaration: StructDeclaration) -> Structure {
    if declaration.inheritance != .nothing {
      refuseInheritance(of: declaration)
    }
    reach(from: declaration)
    return structure(of: declaration)
  }

  mutating func refuseInheritance(of declaration: StructDeclaration) {
    refuse(
      "\(declaration.name) is written : \(declaration.inheritance.written.joined(separator: ", ")); take it out, the generated type is Codable, Hashable and Sendable already; only the error body inherits, : Error",
      file: declaration.file, line: declaration.line)
  }

  /// The fields with no fault. It reaches nothing: the caller reaches first.
  private mutating func structure(of declaration: StructDeclaration) -> Structure {
    let name = declaration.name
    let file = declaration.file
    var fields: [Field] = []
    var jsonNames: [(field: String, jsonName: String)] = []
    for (index, property) in declaration.properties.enumerated() {
      let twins = declaration.properties.enumerated().filter { $0.element.name == property.name }
      if twins.first?.offset != index {
        continue
      }
      if twins.count > 1 {
        let others = twins.dropFirst().map { "\(file):\($0.element.line)" }
        refuse(
          "\(name).\(property.name) is declared here and at \(others.joined(separator: " and at ")); take one out",
          file: file, line: property.line)
      }
      if property.name.first?.isUppercase == true {
        refuse(
          "\(name).\(property.name) begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case \(lowercasingFirst(property.name)) = \"\(property.name)\")",
          file: file, line: property.line)
      }
      let swiftsOwn: String? =
        switch property.name {
        case "hashValue": "the generated type is Hashable, which has a hashValue of its own"
        case "self": "Swift reads a value's .self as the value"
        default: nil
        }
      if let swiftsOwn {
        refuse(
          "\(name).\(property.name) is a property; \(swiftsOwn), so give it another name",
          file: file, line: property.line)
      }
      let type = fieldType(of: property, in: declaration)
      guard let jsonName = jsonName(of: property, in: declaration) else {
        continue
      }
      if let other = jsonNames.first(where: { $0.jsonName == jsonName }) {
        refuse(
          "\(name).\(other.field) and \(name).\(property.name) have one JSON name, \"\(jsonName)\"; give one another raw value in CodingKeys",
          file: file, line: keyLine(of: property, in: declaration))
      }
      jsonNames.append((property.name, jsonName))
      if let type {
        fields.append(
          Field(name: property.name, isEscaped: property.isEscaped, jsonName: jsonName, type: type))
      }
    }
    for key in declaration.codingKeys ?? []
    where !declaration.properties.contains(where: { $0.name == key.name }) {
      refuse(
        "\(name)'s CodingKeys has a case \(key.name), and \(name) has no field \(key.name); take the case out or declare var \(key.name)",
        file: file, line: key.line)
    }
    return Structure(name: name, fields: fields)
  }

  private func keyLine(of property: Property, in declaration: StructDeclaration) -> Int {
    declaration.codingKeys?.first { $0.name == property.name }?.line ?? property.line
  }

  private mutating func jsonName(of property: Property, in declaration: StructDeclaration)
    -> String?
  {
    let field = "\(declaration.name).\(property.name)"
    let line = keyLine(of: property, in: declaration)
    guard let keys = declaration.codingKeys else { return property.name }
    guard let key = keys.first(where: { $0.name == property.name }) else {
      refuse(
        "\(field) has no case in \(declaration.name)'s CodingKeys, so it is not on the wire; give it a case, or take it out of the schema struct",
        file: declaration.file, line: line)
      return nil
    }
    guard let jsonName = key.jsonName else {
      refuse(
        "\(field)'s case in CodingKeys has the raw value \(key.rawText); write one string literal with no backslash and no interpolation",
        file: declaration.file, line: line)
      return nil
    }
    if jsonName.isEmpty || jsonName.contains(where: { "\"$".contains($0) }) {
      refuse(
        "\(field)'s JSON name \"\(jsonName)\" is empty or holds a quote or a dollar sign; write a name that is not empty and holds neither",
        file: declaration.file, line: line)
      return nil
    }
    return jsonName
  }

  private mutating func fieldType(of property: Property, in declaration: StructDeclaration)
    -> FieldType?
  {
    let field = "\(declaration.name).\(property.name)"
    func fault(_ text: String) -> Fault {
      Fault(text, file: declaration.file, line: property.line)
    }
    if let attribute = property.attributes.first {
      faults.append(
        fault(
          "\(field) has the attribute \(attribute); a field is written var \(property.name): Type alone"
        ))
      return nil
    }
    guard let written = property.type else {
      faults.append(
        fault(
          "\(field) has no type written after its own name; write it (var \(property.name): Int)"))
      return nil
    }
    if written.hasOptionalOfOptional {
      var once = property.typeText
      while once.contains("??") {
        once = once.replacing("??", with: "?")
      }
      faults.append(
        fault(
          "\(field) has type \(property.typeText), an optional of an optional, which JSON cannot tell from an optional; write \(once)"
        ))
      return nil
    }
    if written == .optional(.date) {
      return .time
    }
    return wire(
      written,
      at: Place(
        file: declaration.file, line: property.line, field: field, typeText: property.typeText,
        isTop: true)
    ).map { .value($0) }
  }

  private struct Place {
    let file: String
    let line: Int
    let field: String
    let typeText: String
    var isTop: Bool
  }

  /// nil for a type that is refused, or that names what is refused as a whole.
  private mutating func wire(_ written: WrittenType, at place: Place) -> Wire? {
    var inside = place
    inside.isTop = false
    func fault(_ text: String) -> Fault {
      Fault("\(place.field) has type \(place.typeText)\(text)", file: place.file, line: place.line)
    }
    switch written {
    case .string: return .string
    case .bool: return .bool
    case .int: return .int
    case .int64: return .int64
    case .double: return .double
    case .list(let inner): return wire(inner, at: inside).map { .list($0) }
    case .optional(let inner): return wire(inner, at: inside).map { .optional($0) }
    case .named(let name):
      if declared[.shared(name)] != nil {
        return .structure(name)
      }
      if Part(rawValue: name) != nil || methodNames.contains(name) {
        faults.append(fault(methodsOwn))
      } else if read.lacks(.structure(name)) {
        faults.append(fault(", and no schema struct \(name) is declared; \(typeRule)"))
      }
      return nil
    case .methodPart:
      faults.append(fault(methodsOwn))
      return nil
    case .other:
      faults.append(fault(", which the apps cannot read; \(typeRule)"))
      return nil
    case .date:
      // under a list: Date? alone is a time, and an optional of an optional is refused before this
      faults.append(
        fault(
          place.isTop
            ? "; a time is a field of type Date?, nil for no time"
            : ", a list of times, which the apps cannot read; write a list of a schema struct that holds the Date?"
        ))
      return nil
    }
  }

  private let methodsOwn =
    ", a method or a method's own Input or Output, which no field holds; declare what two methods hold as a schema struct at the top level"

  private let typeRule =
    "a field's type is String, Bool, Int, Int64, Double, Date?, T?, [T] or a schema struct"
}
