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

  /// A type holds no ": " and a JSON name may.
  init?(_ text: some StringProtocol) {
    guard let colon = text.range(of: ": ", options: .backwards) else { return nil }
    name = String(text[..<colon.lowerBound])
    type = String(text[colon.upperBound...])
  }

  var text: String { "\(name): \(type)" }

  /// Two spellings of é are one String and two JSON keys.
  var key: [UInt8] { Array(name.utf8) }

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
  switch type {
  case .time: "Date"
  case .optionalTime: "Date?"
  case .value(let value): wireText(value)
  }
}

private func wireText(_ type: Wire) -> String {
  switch type {
  case .string: "String"
  case .bool: "Bool"
  case .int: "Int"
  case .int64: "Int64"
  case .double: "Double"
  case .structure(let name), .known(let name), .choice(let name): name
  case .list(let inner): "[\(wireText(inner))]"
  case .optional(let inner): "\(wireText(inner))?"
  }
}

/// The record of a schema folder, read.
struct Released {
  private let file: String
  private let lines: [WireLine]

  /// nil where nothing is released. A record that cannot be read whole is refused, as one that held nothing would
  /// let every change through. So is another version's, copied with its schema, before the schema is held to it.
  init?(in schemaFolder: String, pathPrefix: String, root: URL) throws {
    file = schemaFolder + releasedFileName
    let path = root.appending(path: file)
    guard FileManager.default.fileExists(atPath: path.path) else { return nil }
    var lines: [WireLine] = []
    // at the line ends a release writes or a checkout makes of them, "\r\n" being one Character: isNewline is true of
    // U+2028, U+2029 and U+0085 too, which a JSON name and a known value may hold
    let written = try String(contentsOf: path, encoding: .utf8)
      .split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
    for (index, text) in written.enumerated() where !text.isEmpty && !text.hasPrefix("//") {
      guard let line = WireLine(text) else {
        throw Refusal([
          Fault(
            "\"\(text)\" is no line of a release's record; restore the file as it was committed",
            file: file, line: index + 1)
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
    let places = places(in: read)
    return lines.filter {
      $0.isOwn && places.holders[$0.name] == nil && read.lacks(.structure($0.name))
    }.map {
      Fault("\($0.name) is gone and is released as \($0.type) (\(file)); put it back")
    }
  }

  private func fault(_ text: String, at line: WireLine, places: Places) -> Fault {
    guard
      let place = places.members[line.name] ?? places.holders[line.part]
        ?? places.holders[line.owner]
    else { return Fault(text) }
    return Fault(text, file: place.file, line: place.line)
  }
}

/// Where each line's thing is written. The two are apart, as a struct's field may have the JSON name Input.
private struct Places {
  typealias Place = (file: String, line: Int)

  /// Each method, struct and enum, and a method's Input and Output, PutNote.Input.
  var holders: [String: Place] = [:]
  /// Each field and case, by its line's name.
  var members: [String: Place] = [:]
}

/// A Schema holds no places, and only a refusal asks for them.
private func places(in read: Declarations) -> Places {
  var found = Places()
  for method in read.methods {
    found.holders[method.name] = (method.file, method.line)
  }
  for held in read.structs + read.methods.flatMap({ [$0.input, $0.output].compactMap(\.self) }) {
    found.holders["\(held.name)"] = (held.file, held.line)
    if case .choice(let cases) = held.kind {
      for written in cases {
        found.members["\(held.name).\(written.name)"] = (held.file, written.line)
      }
    }
    for property in held.properties {
      let key = held.codingKeys?.first { $0.name == property.name }?.value ?? property.name
      found.members["\(held.name).\(key)"] = (held.file, property.line)
    }
  }
  return found
}

/// A schema folder is read with its subfolders, so a version's folder copied inside another's is read as part of it.
func refuseAVersionInside(_ schemaFolder: String, root: URL) throws {
  let folder = root.appending(path: schemaFolder)
  let paths = (try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []
  if let inner = paths.sorted().first(where: { endsByBytes($0, in: "/" + releasedFileName) }) {
    throw Refusal(
      "\(schemaFolder) holds \(schemaFolder)\(inner), another version's, and is read with its subfolders; move that version to Schema/<version>/, beside this one"
    )
  }
}

/// What the schema generates, to be written down as released, and the record's path: from then on generate refuses a
/// change of any of it. A project asks for it before each build that ships: what is already released stays as it is, and
/// what is new is added.
func record(of config: CheckedConfig, root: URL) throws -> (path: String, text: String) {
  let schema = try readSchema(config, root: root)
  let lines = ([prefixLine(config.pathPrefix)] + wireLines(of: schema))
    .sorted { $0.name < $1.name }.map { $0.text + "\n" }.joined()
  let text = """
    // What the released apps send and read, written by OneRPC's generateMain for the word release. DO NOT EDIT.
    // generate refuses a schema that changes it; a new method or a new document is no change.

    """
  return (config.schemaFolder + releasedFileName, text + lines)
}
