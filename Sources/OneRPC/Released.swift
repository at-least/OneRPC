import Foundation

private let releasedFileName = "API.released.txt"

/// One line of the record: what a released thing is called and what it is, `PutNote.Input.note` and `Note`.
private struct WireLine: Equatable {
  let name: String
  let type: String

  init(_ name: String, _ type: String) {
    self.name = name
    self.type = type
  }

  /// A type holds no ": " and a JSON name may.
  init?(_ text: String) {
    guard let colon = text.range(of: ": ", options: .backwards) else { return nil }
    name = String(text[..<colon.lowerBound])
    type = String(text[colon.upperBound...])
  }

  var text: String { "\(name): \(type)" }

  /// The method or the struct the line is of.
  var owner: String { String(name.prefix { $0 != "." }) }
}

private func wireLines(of schema: Schema, pathPrefix: String) -> [WireLine] {
  var lines = [WireLine("pathPrefix", "\"\(pathPrefix)\"")]
  for structure in schema.shared {
    let kind: String? =
      if structure.name.own == schema.errorBody {
        "Error"
      } else if schema.documents.contains(structure.name) {
        "Document"
      } else {
        nil
      }
    lines.append(WireLine(structure.name.own, kind ?? "struct"))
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
  return lines.sorted { $0.name < $1.name }
}

private func wireText(_ type: FieldType) -> String {
  switch type {
  case .time: "Date?"
  case .value(let value): wireText(value)
  }
}

private func wireText(_ type: Wire) -> String {
  switch type {
  // a known value is any string on the wire, so an enum gains a case, or a String becomes one, with no change there
  case .string, .known: "String"
  case .bool: "Bool"
  case .int: "Int"
  case .int64: "Int64"
  case .double: "Double"
  case .structure(let name): name
  case .list(let inner): "[\(wireText(inner))]"
  case .optional(let inner): "\(wireText(inner))?"
  }
}

/// What the schema changed of what the record holds. A method, a document or a struct the record does not name is new,
/// and no installed app calls or holds it.
func refuseChanges(
  of schema: Schema, pathPrefix: String, since record: String,
  sources: [(file: String, text: String)],
  schemaFolder: String
) throws(Refusal) {
  let file = schemaFolder + releasedFileName
  var released: [WireLine] = []
  for (index, text) in record.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
  where !text.isEmpty && !text.hasPrefix("//") {
    guard let line = WireLine(String(text)) else {
      throw Refusal([
        Fault(
          "\"\(text)\" is no line release() writes; restore the file as it was committed",
          file: file,
          line: index + 1)
      ])
    }
    released.append(line)
  }
  let present = wireLines(of: schema, pathPrefix: pathPrefix)
  let types = Dictionary(present.map { ($0.name, $0.type) }) { first, _ in first }
  let releasedNames = Set(released.map(\.name))
  let releasedOwners = Set(released.map(\.owner))
  let presentOwners = Set(present.map(\.owner))
  var changes: [(line: WireLine, what: String)] = []
  for line in released {
    if line.name == "pathPrefix" {
      if types[line.name] != line.type {
        throw Refusal(
          "pathPrefix is \(types[line.name] ?? "") and \(file) was released with \(line.type); a new version is a schema folder of its own, which has no \(releasedFileName) until its own release"
        )
      }
    } else if let type = types[line.name] {
      if type != line.type {
        changes.append((line, "is \(type) and is released as \(line.type)"))
      }
    } else if line.name == line.owner || presentOwners.contains(line.owner) {
      changes.append((line, "is gone and is released as \(line.type)"))
    }
  }
  for line in present
  where !releasedNames.contains(line.name) && releasedOwners.contains(line.owner) {
    changes.append((line, "is added and \(line.owner) is released"))
  }
  guard !changes.isEmpty else { return }
  let places = places(in: sources)
  throw Refusal(
    changes.map { line, what in
      let text =
        "\(line.name) \(what) (\(file)); an installed app holds it as it was, so put it back, and write the change as a method or a document of another name or as a new version, a schema folder and a pathPrefix of its own"
      let holder = line.name.range(of: ".", options: .backwards).map {
        String(line.name[..<$0.lowerBound])
      }
      guard let place = places[line.name] ?? holder.flatMap({ places[$0] }) ?? places[line.owner]
      else { return Fault(text) }
      return Fault(text, file: place.file, line: place.line)
    })
}

/// Where each line's thing is written. A Schema holds no places, and only a refusal asks for them.
private func places(in sources: [(file: String, text: String)]) -> [String: (
  file: String, line: Int
)] {
  var read = Declarations()
  for source in sources {
    read.append(declarations(in: source.text, file: source.file))
  }
  var found: [String: (file: String, line: Int)] = [:]
  for method in read.methods {
    found[method.name] = (method.file, method.line)
  }
  for held in read.structs + read.methods.flatMap({ [$0.input, $0.output].compactMap(\.self) }) {
    found["\(held.name)"] = (held.file, held.line)
    for property in held.properties {
      let key = held.codingKeys?.first { $0.name == property.name }?.value ?? property.name
      found["\(held.name).\(key)"] = (held.file, property.line)
    }
  }
  return found
}

func releasedRecord(in folder: URL) throws -> String? {
  let file = folder.appending(path: releasedFileName)
  return try FileManager.default.fileExists(atPath: file.path)
    ? String(contentsOf: file, encoding: .utf8) : nil
}

/// Writes down what the schema generates as released: from then on generate refuses a change of any of it. An app that
/// ships calls it before its build, each time: what is already released stays as it is, and what is new is added.
public func release(_ config: Config, root: URL) throws {
  let checked = try checked(config)
  let schema = try readSchema(checked, root: root)
  let lines = wireLines(of: schema, pathPrefix: checked.pathPrefix).map { $0.text + "\n" }.joined()
  let text = """
    // What the released apps send and read, written by OneRPC's release(). DO NOT EDIT.
    // generate refuses a schema that changes it; a new method or a new document is no change.

    """
  try Data((text + lines).utf8).write(
    to: root.appending(path: checked.schemaFolder).appending(path: releasedFileName))
}
