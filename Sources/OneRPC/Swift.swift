import SwiftParser
import SwiftSyntax

private func escapedName(_ field: Field) -> String {
  escaped(field.name, isEscaped: field.isEscaped)
}

private func escaped(_ name: String, isEscaped: Bool) -> String {
  isEscaped || Parser.parse(source: "_ = \(name)").hasError ? "`\(name)`" : name
}

private func swiftType(_ type: FieldType) -> String {
  switch type {
  case .time: "Foundation.Date"
  case .optionalTime: "Foundation.Date?"
  case .value(let value): swiftType(value)
  }
}

private func swiftType(_ type: Wire, structPrefix: String = "") -> String {
  switch type {
  case .string: "String"
  case .bool: "Bool"
  case .int: "Int"
  case .int64: "Int64"
  case .double: "Double"
  case .list(let inner): "[" + swiftType(inner, structPrefix: structPrefix) + "]"
  case .optional(let inner): swiftType(inner, structPrefix: structPrefix) + "?"
  case .structure(let name), .known(let name), .choice(let name): structPrefix + name
  }
}

/// A schema's comment as it is written there.
func swiftComment(_ lines: [String], indent: String) -> String {
  lines.map { "\(indent)///\($0)\n" }.joined()
}

func swiftText(_ schema: Schema, pathPrefix: String, schemaFolder: String) -> String {
  let structures = schema.structures
  var out = header(schemaFolder: schemaFolder)
  out += """

    public import Foundation

    /// The wire types of \(schemaFolder). An app type that needs another shape
    /// converts from these. A missing or null key is nil for an optional field and is
    /// refused for any other.
    public enum API: Sendable {

    """
  for structure in schema.shared {
    out += declaration(of: structure, indent: "  ") + "\n"
  }
  for known in schema.knownValues {
    out += declaration(of: known) + "\n"
  }
  for choice in schema.choices {
    out += declaration(of: choice) + "\n"
  }
  for method in schema.methods {
    let path = """
          /// Relative to the server's base URL, as pathPrefix is.
          public static let path = API.pathPrefix + "\(method.name)"

      """
    let declarations = [path] + method.structures.map { declaration(of: $0, indent: "    ") }
    out +=
      "  public enum \(method.name): Sendable {\n" + declarations.joined(separator: "\n")
      + "  }\n\n"
  }
  out += """
      /// What every method's path starts with, relative to the server's base URL.
      public static let pathPrefix = "\(pathPrefix)"
    }

    /// The schema's error body: the body of each answer of another status than 200.
    public typealias OneRPCErrorBody = API.\(schema.errorBody)


    """
  for structure in structures where structure.hasTime {
    out += timeCoding(of: structure)
  }
  for choice in schema.choices {
    out += choiceCoding(of: choice)
  }
  for document in schema.documents {
    out += """
      extension API.\(document) {
        /// The document as JSON, its keys sorted: the same bytes for the same value each time. It throws an
        /// EncodingError for a value JSON cannot hold, a Double that is no number or a time outside
        /// the years -9999 to 9999.
        public func json() throws -> Foundation.Data {
          try OneRPCWire.encoder.encode(self)
        }
      }


      """
  }
  out += transport("OneRPCSignedOutTransport", methods: schema.methods.filter { !$0.isSignedIn })
  out += transport("OneRPCSignedInTransport", methods: schema.methods.filter(\.isSignedIn))
  return out + apiRuntime
}

private func declaration(of structure: Structure, indent: String) -> String {
  var out = swiftComment(structure.comment, indent: indent)
  out += "\(indent)public struct \(structure.name.own): Codable, Hashable, Sendable {\n"
  if structure.fields.isEmpty {
    // the init Swift would write reads null, a list and a number too
    return out + """
      \(indent)  public init() {}

      \(indent)  private enum CodingKeys: CodingKey {}

      \(indent)  public init(from decoder: any Decoder) throws {
      \(indent)    _ = try decoder.container(keyedBy: CodingKeys.self)
      \(indent)  }
      \(indent)}

      """
  }
  for field in structure.fields {
    out += swiftComment(field.comment, indent: indent + "  ")
    out += "\(indent)  public var \(escapedName(field)): \(swiftType(field.type))\n"
  }
  out += "\n\(indent)  public init(\n"
  for (index, field) in structure.fields.enumerated() {
    let comma = index == structure.fields.count - 1 ? "" : ","
    // an optional's alone defaults, as in the init Swift writes: a field added to the schema is an argument
    // every construction site gives
    let initial = field.type.isOptional ? " = nil" : ""
    out += "\(indent)    \(escapedName(field)): \(swiftType(field.type))\(initial)\(comma)\n"
  }
  out += "\(indent)  ) {\n"
  for field in structure.fields {
    out += "\(indent)    self.\(escapedName(field)) = \(escapedName(field))\n"
  }
  out += "\(indent)  }\n\n\(indent)  enum CodingKeys: String, CodingKey {\n"
  for field in structure.fields {
    out += "\(indent)    case \(escapedName(field)) = \"\(field.jsonName)\"\n"
  }
  return out + "\(indent)  }\n\(indent)}\n"
}

/// A struct, not an enum: a value the schema does not know yet is kept, and a switch over it needs a default.
private func declaration(of known: KnownValues) -> String {
  var out = swiftComment(known.comment, indent: "  ")
  out += """
      public struct \(known.name): RawRepresentable, Codable, Hashable, Sendable {
        public let rawValue: String

        public init(rawValue: String) {
          self.rawValue = rawValue
        }


    """
  for value in known.values {
    out += swiftComment(value.comment, indent: "    ")
    out +=
      "    public static let \(escaped(value.name, isEscaped: value.isEscaped)) = \(known.name)(rawValue: \"\(value.wireValue)\")\n"
  }
  let constants = known.values.map { "." + escaped($0.name, isEscaped: $0.isEscaped) }
  out += """

        /// Every constant above, in the schema's order.
        public static let known: [\(known.name)] = [\(constants.joined(separator: ", "))]

    """
  return out + "  }\n"
}

private func declaration(of choice: Choice) -> String {
  var out = swiftComment(choice.comment, indent: "  ")
  out += "  public enum \(choice.name): Codable, Hashable, Sendable {\n"
  for held in choice.cases {
    out += swiftComment(held.comment, indent: "    ")
    out += "    case \(escaped(held.name, isEscaped: held.isEscaped))(\(held.structure))\n"
  }
  return out + "  }\n"
}

/// Swift's own coding would put the struct one key deeper, under "_0".
private func choiceCoding(of choice: Choice) -> String {
  let names = choice.cases.map(\.name).joined(separator: ", ")
  var keys = ""
  var read = ""
  var written = ""
  for held in choice.cases {
    let name = escaped(held.name, isEscaped: held.isEscaped)
    keys += "    case \(name) = \"\(held.name)\"\n"
    read +=
      "    case .\(name): self = .\(name)(try c.decode(API.\(held.structure).self, forKey: .\(name)))\n"
    written += "    case .\(name)(let value): try c.encode(value, forKey: .\(name))\n"
  }
  return """
    /// An object of one key, its case's name; one with none of them or two is refused.
    extension API.\(choice.name) {
      private enum CodingKeys: String, CodingKey {
    \(keys)  }

      public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let key = c.allKeys.first, c.allKeys.count == 1 else {
          throw OneRPCWire.ValueNotRead.notOneCase(of: "\(names)", hasSeveral: !c.allKeys.isEmpty).thrown(at: c.codingPath)
        }
        switch key {
    \(read)    }
      }

      public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
    \(written)    }
      }
    }


    """
}

/// A time is its milliseconds since 1970, whatever the coder's own date strategy; a type with none is coded by
/// the conformance Swift writes, which refuses a missing or null key of a field that is not optional.
private func timeCoding(of structure: Structure) -> String {
  var read = ""
  var written = ""
  for field in structure.fields {
    let name = escapedName(field)
    // self.: a field may be named c, encoder or decoder
    switch field.type {
    case .time:
      read += "    self.\(name) = try c.time(forKey: .\(name))\n"
      written += "    try c.encode(time: self.\(name), forKey: .\(name))\n"
    case .optionalTime:
      read += "    self.\(name) = try c.timeIfPresent(forKey: .\(name))\n"
      written += "    try c.encodeIfPresent(time: self.\(name), forKey: .\(name))\n"
    case .value(.optional(let inner)):
      read +=
        "    self.\(name) = try c.decodeIfPresent(\(swiftType(inner, structPrefix: "API.")).self, forKey: .\(name))\n"
      written += "    try c.encodeIfPresent(self.\(name), forKey: .\(name))\n"
    case .value(let value):
      read +=
        "    self.\(name) = try c.decode(\(swiftType(value, structPrefix: "API.")).self, forKey: .\(name))\n"
      written += "    try c.encode(self.\(name), forKey: .\(name))\n"
    }
  }
  return """
    extension API.\(structure.name) {
      public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
    \(read)  }

      public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
    \(written)  }
    }


    """
}

func swiftName(_ name: String) -> String {
  Parser.parse(source: "func \(name)() {}").hasError ? "`\(name)`" : name
}

/// The client functions of one kind of caller's methods, on its transport, which the runtime declares.
private func transport(_ name: String, methods: [Method]) -> String {
  guard !methods.isEmpty else { return "" }
  var out = "extension \(name) {\n"
  for (index, method) in methods.enumerated() {
    if index > 0 {
      out += "\n"
    }
    let function = swiftName(lowercasingFirst(method.name))
    let name = method.name
    let (parameter, answer): (String, String) =
      switch method.call {
      case .get: ("", "answer(to: .get(name: \"\(name)\"), send: send)")
      case .signedOut(let input?), .signedIn(let input?):
        ("_ input: API.\(input.name)", "answer(posting: input, to: \"\(name)\", send: send)")
      case .signedOut(nil), .signedIn(nil):
        ("", "answer(to: .post(name: \"\(name)\", body: Data(\"{}\".utf8)), send: send)")
      }
    let (returned, read) =
      method.output.map { (" -> API.\($0.name)", "") } ?? ("", "let _: OneRPCWire.Nothing = ")
    out += swiftComment(method.comment, indent: "  ")
    out +=
      "  public func \(function)(\(parameter)) async throws(OneRPCCallError<Failure>)\(returned) {\n"
    out += "    \(read)try await OneRPCCallError.\(answer)\n  }\n"
  }
  return out + "}\n\n"
}
