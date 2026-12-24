import Foundation

private let releasedFileName = "API.released.txt"

/// One line of the record: what a released thing is called and what it is, `PutNote.Input.note` and `Note`.
private struct WireLine {
  let name: String
  let type: String

  init(_ name: String, _ type: String) {
    self.name = name
    self.type = type
  }

  /// A type holds no ": " and a JSON name may. By bytes, as a letter such as U+0D4E at a name's end is one Character
  /// with the : after it, and Foundation's range(of:) finds whole Characters on a Mac.
  init?(_ text: some StringProtocol) {
    let bytes = Array(text.utf8)
    guard
      let colon = bytes.indices.dropLast()
        .last(where: { bytes[$0] == UInt8(ascii: ":") && bytes[$0 + 1] == UInt8(ascii: " ") })
    else { return nil }
    name = String(decoding: bytes[..<colon], as: UTF8.self)
    type = String(decoding: bytes[(colon + 2)...], as: UTF8.self)
  }

  var text: String { "\(name): \(type)" }

  /// Two spellings of é are one String and two JSON keys.
  var key: [UInt8] { Array(name.utf8) }
  var bytes: [UInt8] { Array(text.utf8) }

  /// The method, the struct or the enum the line is of. By scalars, as is each part of a line: a . and the combining
  /// mark a JSON name begins with are one Character.
  var owner: String { String(name.unicodeScalars.prefix { $0 != "." }) }

  var isOwn: Bool { name == owner }

  /// The method's Input or Output the line is of, `PutNote.Input`. Of a struct's field it is no declaration's name.
  var part: String {
    name.unicodeScalars.split(separator: ".", omittingEmptySubsequences: false).prefix(2)
      .map { String($0) }.joined(separator: ".")
  }

  /// The type with no list or optional around it: `Note` of `[[Note?]]?`.
  var typeName: String {
    String(
      String.UnicodeScalarView(
        type.unicodeScalars.filter { !"[]?".unicodeScalars.contains($0) }))
  }
}

private let prefixName = "pathPrefix"
private let knownValue = "known value"
private let plainStruct = "struct"
private let enumOfStructs = "enum"

private func prefixLine(_ pathPrefix: String) -> WireLine {
  WireLine(prefixName, "\"\(pathPrefix)\"")
}

private func wireLines(of schema: Schema) -> [WireLine] {
  var lines: [WireLine] = []
  for structure in schema.shared {
    let kind =
      if structure.name.own == schema.errorBody {
        "Error"
      } else if schema.documents.contains(structure.name) {
        "Document"
      } else {
        plainStruct
      }
    lines.append(WireLine(structure.name.own, kind))
  }
  for known in schema.knownValues {
    lines.append(WireLine(known.name, "String"))
    lines += known.values.map { WireLine("\(known.name).\($0.wireValue)", knownValue) }
  }
  for choice in schema.choices {
    lines.append(WireLine(choice.name, enumOfStructs))
    lines += choice.cases.map { WireLine("\(choice.name).\($0.name)", $0.structure) }
  }
  for method in schema.methods {
    let marker: Marker =
      switch method.call {
      case .get: .get
      case .signedOut: .signedOut
      case .signedIn: .signedIn
      }
    lines.append(WireLine(method.name, marker.rawValue))
  }
  for structure in schema.structures {
    for field in structure.fields {
      lines.append(WireLine("\(structure.name).\(field.jsonName)", wireText(field.type)))
    }
  }
  return lines
}

private func wireText(_ type: FieldType) -> String {
  let value =
    switch type.value {
    case .time: "Date"
    case .wire(let wire): wireText(wire)
    }
  return type.isOptional ? value + "?" : value
}

private func wireText(_ type: Wire) -> String {
  switch type {
  case .string: "String"
  case .bool: "Bool"
  case .int: "Int"
  case .int64: "Int64"
  case .double: "Double"
  case .structure(let name), .known(let name), .choice(let name): name
  case .list(let item): "[\(wireText(item.type))\(item.isOptional ? "?" : "")]"
  }
}

/// The record of a schema folder, read.
struct Released {
  private let file: String
  fileprivate let lines: [WireLine]

  /// nil where nothing is released. A record that cannot be read whole is refused, as one that held nothing would
  /// let every change through. So is another version's, copied with its schema, before the schema is held to it.
  init?(in schemaFolder: String, pathPrefix: String, root: URL) throws(Refusal) {
    file = schemaFolder + releasedFileName
    let path = root.appending(path: file)
    guard FileManager.default.fileExists(atPath: path.path) else { return nil }
    let data = try dataOfFile(
      file, at: path,
      mend:
        "the schema is held to what it says is released, so let this user read it, chmod u+r \(shellWord(file)), or restore the file as it was committed"
    )
    guard let text = String(data: data, encoding: .utf8) else {
      throw Refusal("\(file) is not UTF-8 text; restore the file as it was committed")
    }
    var lines: [WireLine] = []
    // at the line ends a release writes or a checkout makes of them, "\r\n" being one Character: isNewline is true of
    // U+2028, U+2029 and U+0085 too, which a JSON name and a known value may hold
    let written = text.split(
      omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
    for (index, text) in written.enumerated() where !text.isEmpty && !text.hasPrefix("//") {
      guard let line = WireLine(text) else {
        throw Refusal([
          Fault(
            "\"\(text)\" is no line of a release's record; restore the file as it was committed",
            at: SchemaPlace(file: file, line: index + 1))
        ])
      }
      lines.append(line)
    }
    guard let prefix = lines.first(where: { $0.name == prefixName })?.type else {
      throw Refusal(
        "\(file) has no line \(prefixName), which every release's record has; restore the file as it was committed"
      )
    }
    guard prefix == prefixLine(pathPrefix).type else {
      throw Refusal(
        "\(file) is released with the paths under \(prefix), another version's, and this version's are under \"\(pathPrefix)\"; a new version's folder has no \(releasedFileName) until its own release, so take it out"
      )
    }
    self.lines = lines.filter { $0.name != prefixName }
  }

  /// Each method, struct and enum by its name, and what each holds, a case as Login.google.
  var names: Set<String> { Set(lines.map(\.name)) }

  /// A released method, struct or enum that the schema declares no more.
  struct Undeclared {
    let name: String
    let kind: Named
    /// Whether Kotlin's file had a class of its name: of a method with a field alone, which has a line of its own here.
    let hasAClass: Bool
    fileprivate let type: String
  }

  /// One written between backticks that Swift needs none of is declared, and has a refusal of its own. One that may stand
  /// in what is not read is among these.
  func undeclared(in read: Declarations) -> [Undeclared] {
    let declared = read.namesWithoutBackticks
    let withMembers = Set(lines.filter { !$0.isOwn }.map(\.owner))
    return lines.filter { $0.isOwn && !declared.contains($0.name) }.map { line in
      let kind: Named =
        if Marker(rawValue: line.type) != nil {
          .method
        } else if line.type == enumOfStructs || line.type == "String" {
          .anEnum
        } else {
          .structure
        }
      return Undeclared(
        name: line.name, kind: kind,
        hasAClass: kind != .method || withMembers.contains(line.name), type: line.type)
    }
  }

  /// What the schema changed of what is released. A method, a document, a struct or an enum the record does not name is
  /// new, and no installed app calls or holds it; an app keeps a known value added later as one it does not know, and
  /// never meets a case added to an enum it only sends.
  func refuseChanges(of schema: Schema, read: Declarations) throws(Refusal) {
    let present = wireLines(of: schema).sorted { $0.name < $1.name }
    let types = Dictionary(present.map { ($0.key, $0.type) }) { first, _ in first }
    let releasedKeys = Set(lines.map(\.key))
    let releasedOwners = Set(lines.map(\.owner))
    let presentOwners = Set(present.map(\.owner))
    let sent = Set(lines.filter { $0.isOwn && $0.type == enumOfStructs }.map(\.name))
      .subtracting(readByApps)
    var changes: [(line: WireLine, what: String)] = []
    for line in lines {
      if let type = types[line.key] {
        if type != line.type, !(line.isOwn && line.type == plainStruct && type == "Document") {
          changes.append((line, "is \(type) and is released as \(line.type); put it back"))
        }
      } else if line.isOwn || presentOwners.contains(line.owner) {
        changes.append((line, "is gone and is released as \(line.type); put it back"))
      }
    }
    for line in present
    where !releasedKeys.contains(line.key) && releasedOwners.contains(line.owner)
      && line.type != knownValue && !sent.contains(line.owner)
    {
      changes.append((line, "is added and \(line.owner) is released; take it out"))
    }
    guard !changes.isEmpty else { return }
    let places = places(in: read)
    let errorBodies = Set(lines.filter { $0.isOwn && $0.type == "Error" }.map(\.name))
    throw Refusal(
      changes.map { line, what in
        let another =
          errorBodies.contains(line.owner) ? "" : "as a method or a document of another name, or "
        return fault(
          "\(line.name) \(what), as installed apps hold \(line.owner) as \(file) has it, and write the change \(another)in a new version, a Config of a new version, whose schema is a folder of its own under Schema/",
          at: line, places: places)
      })
  }

  /// The structs and enums an output, a document or the error body holds, by the record and not the schema: what a new
  /// method answers is read only by apps built with every case the schema has by then.
  private var readByApps: Set<String> {
    let kinds = Dictionary(lines.filter(\.isOwn).map { ($0.name, $0.type) }) { first, _ in first }
    let held = Dictionary(grouping: lines.filter { !$0.isOwn }, by: \.owner)
    var found: Set<String> = []
    var next = kinds.filter { $0.value == "Document" || $0.value == "Error" }.map(\.key)
    for method in kinds where Marker(rawValue: method.value) != nil {
      next += (held[method.key] ?? [])
        .filter { $0.name.utf8.starts(with: "\(method.key).Output.".utf8) }
        .map(\.typeName)
    }
    while let name = next.popLast() {
      if found.insert(name).inserted {
        next += (held[name] ?? []).map(\.typeName)
      }
    }
    return found
  }

  /// The released methods, structs and enums the schema declares no more. A schema refused for what a missing one
  /// leaves behind (a struct no method reaches) is told these too. A refused declaration has its own fault and is not
  /// gone.
  func gone(from read: Declarations) -> [Fault] {
    undeclared(in: read).filter { read.lacks(.structure($0.name)) }.map {
      Fault("\($0.name) is gone and is released as \($0.type) (\(file)); put it back")
    }
  }

  private func fault(_ text: String, at line: WireLine, places: Places) -> Fault {
    guard
      let place = places.members[line.name] ?? places.holders[line.part]
        ?? places.holders[line.owner]
    else { return Fault(text) }
    return Fault(text, at: place)
  }
}

/// Where each line's thing is written. The two are apart, as a struct's field may have the JSON name Input.
private struct Places {
  /// Each method, struct and enum, and a method's Input and Output, PutNote.Input.
  var holders: [String: SchemaPlace] = [:]
  /// Each field and case, by its line's name.
  var members: [String: SchemaPlace] = [:]
}

/// A Schema holds no places, and only a refusal asks for them.
private func places(in read: Declarations) -> Places {
  var found = Places()
  for method in read.methods {
    found.holders[method.name] = method.place
  }
  for held in read.structs + read.methods.flatMap({ [$0.input, $0.output].compactMap(\.self) }) {
    found.holders["\(held.name)"] = held.place
    if case .choice(let cases) = held.kind {
      for written in cases {
        found.members["\(held.name).\(written.name)"] = written.place
      }
    }
    for property in held.properties {
      if let jsonName = held.jsonName(of: property) {
        found.members["\(held.name).\(jsonName)"] = property.place
      }
    }
  }
  return found
}

/// A schema folder is read with its subfolders, so a version's folder copied inside another's is read as part of it.
/// paths are those read, from root, in their order.
func refuseAVersionInside(_ schemaFolder: String, holding paths: [String]) throws(Refusal) {
  let own = schemaFolder + releasedFileName
  if let inner = paths.first(where: {
    endsByBytes($0, in: "/" + releasedFileName) && !$0.utf8.elementsEqual(own.utf8)
  }) {
    throw Refusal(
      "\(schemaFolder) holds \(inner), another version's, and is read with its subfolders; move that version to Schema/<version>/, beside this one"
    )
  }
}

extension CheckedConfig {
  var recordPath: String { schemaFolder + releasedFileName }

  /// What the schema generates, to be written down as released: from then on generate refuses a change of any of it. A
  /// project asks for it before each build that ships: what is already released stays as it is, and what is new is added.
  func record(of schema: Schema) -> GeneratedFile {
    let lines = ([prefixLine(pathPrefix)] + wireLines(of: schema))
      .sorted { $0.name < $1.name }.map { $0.text + "\n" }.joined()
    let text = """
      // What the released apps send and read, written by OneRPC's generateMain for the word release. DO NOT EDIT.
      // generate refuses a schema that changes it; a new method or a new document is no change.

      """
    return GeneratedFile(path: recordPath, text: text + lines)
  }
}

/// What a release of the schema adds to what is released, none where nothing is, as a report says it: each new line of the
/// record but those of a method, a document, a struct or an enum that is new itself, whose own line stands for them.
func newlyReleased(of schema: Schema, beside released: Released?) -> [String] {
  let before = Set((released?.lines ?? []).map(\.bytes))
  let new = wireLines(of: schema).filter { !before.contains($0.bytes) }
  let newOwners = Set(new.filter(\.isOwn).map(\.name))
  return new.filter { $0.isOwn || !newOwners.contains($0.owner) }
    .sorted { $0.name < $1.name }.map(\.text)
}
