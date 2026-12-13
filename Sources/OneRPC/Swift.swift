import SwiftParser
import SwiftSyntax

private func escapedName(_ field: Field) -> String {
  escaped(field.name, isEscaped: field.isEscaped)
}

private func escaped(_ name: String, isEscaped: Bool) -> String {
  isEscaped || Parser.parse(source: "_ = \(name)").hasError ? "`\(name)`" : name
}

/// A label takes any word bare but the one that would open a parameter (inout); backticks around another are a
/// warning.
private func label(_ field: Field) -> String {
  Parser.parse(source: "f(\(field.name): 0)").hasError ? "`\(field.name)`" : field.name
}

private func swiftType(_ type: FieldType) -> String {
  switch type {
  case .time: "Foundation.Date?"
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
  case .structure(let name), .known(let name): structPrefix + name
  }
}

private func swiftZero(_ type: FieldType, emptyStructures: Set<StructName>) -> String? {
  switch type {
  case .value(.string): "\"\""
  case .value(.bool): "false"
  case .value(.int), .value(.int64), .value(.double): "0"
  case .value(.list): "[]"
  case .value(.optional), .time: nil
  case .value(.structure(let name)): emptyStructures.contains(.shared(name)) ? ".init()" : ".zero"
  case .value(.known): ".init(rawValue: \"\")"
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

    import Foundation

    /// The wire types of \(schemaFolder). An app type that needs another shape
    /// converts from these. A missing or null key reads as the field's zero value,
    /// and is refused for a field the schema writes @Always.
    public enum API {

    """
  for structure in schema.shared {
    out += declaration(of: structure, indent: "    ") + "\n"
  }
  for known in schema.knownValues {
    out += declaration(of: known) + "\n"
  }
  for method in schema.methods where !method.structures.isEmpty {
    let declarations = method.structures.map { declaration(of: $0, indent: "        ") }
    out += "    public enum \(method.name) {\n" + declarations.joined(separator: "\n") + "    }\n\n"
  }
  out += """
        /// What every method's path starts with, relative to the server's base URL.
        public static let pathPrefix = "\(pathPrefix)"
    }


    """
  let emptyStructures = Set(structures.filter(\.fields.isEmpty).map(\.name))
  let heldBare = Set(
    structures.flatMap(\.fields).compactMap { field -> StructName? in
      if !field.isAlways, case .value(.structure(let name)) = field.type {
        .shared(name)
      } else {
        nil
      }
    })
  for structure in structures where !structure.fields.isEmpty {
    out += coding(
      of: structure, hasZero: heldBare.contains(structure.name), emptyStructures: emptyStructures)
  }
  for document in schema.documents {
    out += """
      extension API.\(document) {
          /// The document as JSON, its keys sorted: the same bytes for the same value each time. It throws an
          /// EncodingError for a value JSON cannot hold, a Double or a time that is no number.
          public func json() throws -> Foundation.Data {
              try Foundation.JSONEncoder.wire.encode(self)
          }
      }


      """
  }
  if structures.contains(where: \.hasTime) {
    out += swiftTimeCoding
  }
  out += client(methods: schema.methods, errorBody: schema.errorBody)
  return out
}

private func declaration(of structure: Structure, indent: String) -> String {
  var out = swiftComment(structure.comment, indent: indent)
  out += "\(indent)public struct \(structure.name.own): Codable, Hashable, Sendable {\n"
  if structure.fields.isEmpty {
    return out + "\(indent)    public init() {}\n\(indent)}\n"
  }
  for field in structure.fields {
    out += swiftComment(field.comment, indent: indent + "    ")
    out += "\(indent)    public var \(escapedName(field)): \(swiftType(field.type))\n"
  }
  out += "\n\(indent)    public init(\n"
  for (index, field) in structure.fields.enumerated() {
    let comma = index == structure.fields.count - 1 ? "" : ","
    // an optional's alone defaults, as in the init Swift writes: a field added to the schema is an argument
    // every construction site gives
    let initial = field.type.isOptional ? " = nil" : ""
    out += "\(indent)        \(escapedName(field)): \(swiftType(field.type))\(initial)\(comma)\n"
  }
  out += "\(indent)    ) {\n"
  for field in structure.fields {
    out += "\(indent)        self.\(escapedName(field)) = \(escapedName(field))\n"
  }
  out += "\(indent)    }\n\n\(indent)    enum CodingKeys: String, CodingKey {\n"
  for field in structure.fields {
    out += "\(indent)        case \(escapedName(field)) = \"\(field.jsonName)\"\n"
  }
  return out + "\(indent)    }\n\(indent)}\n"
}

/// A struct, not an enum: a value the schema does not know yet is kept, and a switch over it needs a default.
private func declaration(of known: KnownValues) -> String {
  var out = swiftComment(known.comment, indent: "    ")
  out += """
        public struct \(known.name): RawRepresentable, Codable, Hashable, Sendable {
            public let rawValue: String

            public init(rawValue: String) {
                self.rawValue = rawValue
            }


    """
  for value in known.values {
    out += swiftComment(value.comment, indent: "        ")
    out +=
      "        public static let \(escaped(value.name, isEscaped: value.isEscaped)) = \(known.name)(rawValue: \"\(value.wireValue)\")\n"
  }
  let constants = known.values.map { "." + escaped($0.name, isEscaped: $0.isEscaped) }
  out += """

            /// Every constant above, in the schema's order.
            public static let known: [\(known.name)] = [\(constants.joined(separator: ", "))]

    """
  return out + "    }\n"
}

/// zero is fileprivate, so the app builds the type with each argument.
private func coding(of structure: Structure, hasZero: Bool, emptyStructures: Set<StructName>)
  -> String
{
  var out = "extension API.\(structure.name) {\n"
  if hasZero {
    let arguments = structure.fields.compactMap { field in
      swiftZero(field.type, emptyStructures: emptyStructures).map { "\(label(field)): \($0)" }
    }
    out +=
      "    fileprivate static let zero = API.\(structure.name)(\(arguments.joined(separator: ", ")))\n\n"
  }
  out += "    public init(from decoder: Decoder) throws {\n"
  out += "        let c = try decoder.container(keyedBy: CodingKeys.self)\n        try self.init(\n"
  for (index, field) in structure.fields.enumerated() {
    let comma = index == structure.fields.count - 1 ? "" : ","
    let key = ".\(escapedName(field))"
    out += "            \(label(field)): "
    switch field.type {
    case .time:
      out += "c.time(forKey: \(key))"
    case .value(let value):
      if field.isAlways {
        out += "c.decode(\(swiftType(value, structPrefix: "API.")).self, forKey: \(key))"
        break
      }
      let zero = swiftZero(field.type, emptyStructures: emptyStructures).map { " ?? " + $0 } ?? ""
      let read = if case .optional(let inner) = value { inner } else { value }
      out +=
        "c.decodeIfPresent(\(swiftType(read, structPrefix: "API.")).self, forKey: \(key))\(zero)"
    }
    out += comma + "\n"
  }
  out += "        )\n    }\n"
  if structure.hasTime {
    out += "\n    public func encode(to encoder: Encoder) throws {\n"
    out += "        var c = encoder.container(keyedBy: CodingKeys.self)\n"
    for field in structure.fields {
      let key = ".\(escapedName(field))"
      switch field.type {
      // self.: a field may be named c or encoder
      case .time: out += "        try c.encode(time: self.\(escapedName(field)), forKey: \(key))\n"
      case .value(.optional):
        out += "        try c.encodeIfPresent(self.\(escapedName(field)), forKey: \(key))\n"
      case .value(.string), .value(.bool), .value(.int), .value(.int64), .value(.double),
        .value(.structure), .value(.known), .value(.list):
        out += "        try c.encode(self.\(escapedName(field)), forKey: \(key))\n"
      }
    }
    out += "    }\n"
  }
  return out + "}\n\n"
}

private let swiftTimeCoding = #"""
  extension KeyedDecodingContainer {
      /// A time as the server writes it, the milliseconds since 1970; a missing
      /// or null key is no time.
      fileprivate func time(forKey key: Key) throws -> Date? {
          guard let milliseconds = try decodeIfPresent(Int64.self, forKey: key) else { return nil }
          return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
      }
  }

  extension KeyedEncodingContainer {
      /// A time to its nearest millisecond; no time writes no key, and a time
      /// that is no number of milliseconds (infinite, not a number) is refused.
      fileprivate mutating func encode(time: Date?, forKey key: Key) throws {
          guard let time else { return }
          guard let milliseconds = Int64(exactly: (time.timeIntervalSince1970 * 1000).rounded()) else {
              throw EncodingError.invalidValue(time, .init(codingPath: codingPath + [key], debugDescription: "\(time.timeIntervalSince1970) seconds since 1970 is no time the API holds"))
          }
          try encode(milliseconds, forKey: key)
      }
  }


  """#

func swiftName(_ name: String) -> String {
  Parser.parse(source: "func \(name)() {}").hasError ? "`\(name)`" : name
}

private func clientTypes(errorBody: String) -> String {
  #"""
  /// One request of the API: name is its method's, the path after API.pathPrefix.
  public enum APIRequest: Hashable, Sendable {
      case get(name: String)
      case post(name: String, body: Data)

      public var verb: APIVerb {
          switch self {
          case .get: .get
          case .post: .post
          }
      }

      /// Relative to the server's base URL.
      public var path: String {
          switch self {
          case .get(let name), .post(let name, _): API.pathPrefix + name
          }
      }

      /// The JSON a POST carries; a GET carries none.
      public var body: Data? {
          switch self {
          case .get: nil
          case .post(_, let body): body
          }
      }
  }

  public enum APIVerb: String, Sendable {
      case get = "GET"
      case post = "POST"
  }

  /// The status and body of one answer: what a transport returns and what apiAnswer gives the server to send.
  public struct APIResponse: Hashable, Sendable {
      public var status: Int
      public var body: Data

      public init(status: Int, body: Data) {
          self.status = status
          self.body = body
      }
  }

  /// Sends one request to the server, its verb, path and body, and returns the answer, whatever the
  /// status; send throws when it has no answer to return.
  public protocol APITransport: Sendable {
      associatedtype Failure: Error

      func send(_ request: APIRequest) async throws(Failure) -> APIResponse
  }

  /// Everything a method's client function throws.
  public enum APICallError<Failure: Error>: Error {
      /// The input is one JSON cannot hold (a Double that is no number); nothing was sent.
      case unwritableInput(method: String, why: String)
      /// What send threw. The server may have run the method: a timeout is thrown after the request reached it.
      case sendFailed(method: String, failure: Failure)
      /// The server answered with another status than 200 and the schema's error body.
      case refused(method: String, status: Int, error: API.\#(errorBody))
      /// The body is not JSON of what its status says it holds: a 200's the method's output, another's the error body.
      /// why names the place and quotes nothing of the body, which may hold a token.
      case unreadableAnswer(method: String, response: APIResponse, why: String)
  }

  extension APICallError: Equatable where Failure: Equatable {}

  extension APICallError: CustomStringConvertible {
      /// What a log holds: no field of the error body, which may hold a phone or an email, and nothing of another body.
      public var description: String {
          switch self {
          case .unwritableInput(let method, let why): "\(method)'s input is not written as JSON: \(why)"
          case .sendFailed(let method, let failure): "\(method) got no answer: \(failure)"
          case .refused(let method, let status, _): "\(method) was answered \(status)"
          case .unreadableAnswer(let method, let response, let why): "\(method)'s answer of status \(response.status) is not read: \(why)"
          }
      }
  }


  """#
}

private func clientAnswer(errorBody: String) -> String {
  #"""
      fileprivate func answer<Output: Decodable & Sendable>(to request: APIRequest, of method: String) async throws(APICallError<Failure>) -> Output {
          let response: APIResponse
          do { response = try await send(request) } catch { throw .sendFailed(method: method, failure: error) }
          guard response.status == 200 else {
              let error: API.\#(errorBody) = try read(response, of: method)
              throw .refused(method: method, status: response.status, error: error)
          }
          return try read(response, of: method)
      }

      fileprivate func read<Body: Decodable>(_ response: APIResponse, of method: String) throws(APICallError<Failure>) -> Body {
          do {
              return try JSONDecoder().decode(Body.self, from: response.body)
          } catch {
              throw .unreadableAnswer(method: method, response: response, why: error.whyUnread)
          }
      }

  """#
}

private let clientBody = #"""

      fileprivate func body<Input: Encodable>(_ input: Input, of method: String) throws(APICallError<Failure>) -> Data {
          do {
              return try JSONEncoder.wire.encode(input)
          } catch {
              throw .unwritableInput(method: method, why: "\(error)")
          }
      }

  """#

let swiftEncoder = """
  extension JSONEncoder {
      /// What this file writes JSON with: the keys sorted, so the same value gives the same bytes each time, and / as it
      /// is, as the Kotlin client writes it.
      fileprivate static var wire: JSONEncoder {
          let encoder = JSONEncoder()
          encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
          return encoder
      }
  }

  """

/// The decoder's own description can quote a value of the body, and what a client throws is logged.
let swiftWhyUnread = #"""
  extension Error {
      /// Why a body is not read, the place named by its JSON keys: note.tags[1]: expected a string. It quotes no value
      /// of the body, which may be a secret.
      fileprivate var whyUnread: String {
          guard let error = self as? DecodingError else { return "\(self)" }
          func path(_ keys: [any CodingKey]) -> String {
              guard !keys.isEmpty else { return "the body" }
              var path = ""
              for key in keys {
                  if let index = key.intValue {
                      path += "[\(index)]"
                  } else {
                      path += (path.isEmpty ? "" : ".") + key.stringValue
                  }
              }
              return path
          }
          func kind(_ type: Any.Type) -> String {
              switch type {
              case is String.Type: "a string"
              case is Bool.Type: "true or false"
              case is any Numeric.Type: "a number"
              case is [Any].Type: "an array"
              default: "an object"
              }
          }
          switch error {
          case .valueNotFound(let type, let context):
              return "\(path(context.codingPath)): expected \(kind(type)), found null"
          case .typeMismatch(let type, let context):
              return "\(path(context.codingPath)): expected \(kind(type))"
          // a decoder may give a number of the wrong size or a fraction this error, with no path
          case .dataCorrupted(let context) where context.codingPath.isEmpty:
              return "the body is not JSON, or holds a number its field cannot"
          case .dataCorrupted(let context):
              return "\(path(context.codingPath)): a value the field cannot hold"
          case .keyNotFound(let key, let context):
              return "\(path(context.codingPath + [key])): missing"
          @unknown default:
              return "\(error)"
          }
      }
  }

  """#

/// What a method's body that holds no field is read as, the server's input or the client's answer: any JSON
/// object. The init(from:) Swift writes for an empty struct asks for no container, so it reads any JSON.
func nothingType(readAs what: String) -> String {
  """
  /// What \(what) is read as: any JSON object.
  private struct APINothing: Decodable {
      private enum Key: CodingKey {}

      init(from decoder: Decoder) throws {
          _ = try decoder.container(keyedBy: Key.self)
      }
  }


  """
}

private func client(methods: [Method], errorBody: String) -> String {
  var out = clientTypes(errorBody: errorBody)
  if methods.contains(where: { $0.output == nil }) {
    out += nothingType(readAs: "the answer of a method with no output")
  }
  out += "extension APITransport {\n"
  for (index, method) in methods.enumerated() {
    if index > 0 {
      out += "\n"
    }
    let function = swiftName(lowercasingFirst(method.name))
    let name = method.name
    let (parameter, request): (String, String) =
      switch method.call {
      case .get: ("", ".get(name: \"\(name)\")")
      case .signedOut(let input?), .signedIn(let input?):
        (
          "_ input: API.\(input.name)",
          ".post(name: \"\(name)\", body: try body(input, of: \"\(name)\"))"
        )
      case .signedOut(nil), .signedIn(nil):
        ("", ".post(name: \"\(name)\", body: Data(\"{}\".utf8))")
      }
    let (returned, read) =
      method.output.map { (" -> API.\($0.name)", "") } ?? ("", "let _: APINothing = ")
    out += swiftComment(method.comment, indent: "    ")
    out +=
      "    public func \(function)(\(parameter)) async throws(APICallError<Failure>)\(returned) {\n"
    out += "        \(read)try await answer(to: \(request), of: \"\(name)\")\n    }\n"
  }
  return out + "}\n\nextension APITransport {\n" + clientAnswer(errorBody: errorBody)
    + clientBody + "}\n\n" + swiftEncoder + "\n" + swiftWhyUnread
}
