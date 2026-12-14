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
    public enum API {

    """
  for structure in schema.shared {
    out += declaration(of: structure, indent: "    ") + "\n"
  }
  for known in schema.knownValues {
    out += declaration(of: known) + "\n"
  }
  for choice in schema.choices {
    out += declaration(of: choice) + "\n"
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
    // the init Swift would write reads null, a list and a number too
    return out + """
      \(indent)    public init() {}

      \(indent)    private enum CodingKeys: CodingKey {}

      \(indent)    public init(from decoder: any Decoder) throws {
      \(indent)        _ = try decoder.container(keyedBy: CodingKeys.self)
      \(indent)    }
      \(indent)}

      """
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

private func declaration(of choice: Choice) -> String {
  var out = swiftComment(choice.comment, indent: "    ")
  out += "    public enum \(choice.name): Codable, Hashable, Sendable {\n"
  for held in choice.cases {
    out += swiftComment(held.comment, indent: "        ")
    out += "        case \(escaped(held.name, isEscaped: held.isEscaped))(\(held.structure))\n"
  }
  return out + "    }\n"
}

/// Swift's own coding would put the struct one key deeper, under "_0".
private func choiceCoding(of choice: Choice) -> String {
  var keys = ""
  var read = ""
  var written = ""
  for held in choice.cases {
    let name = escaped(held.name, isEscaped: held.isEscaped)
    keys += "        case \(name) = \"\(held.name)\"\n"
    read +=
      "        case .\(name): self = .\(name)(try c.decode(API.\(held.structure).self, forKey: .\(name)))\n"
    written += "        case .\(name)(let value): try c.encode(value, forKey: .\(name))\n"
  }
  return """
    /// An object of one key, its case's name; one with none of them or two is refused.
    extension API.\(choice.name) {
        private enum CodingKeys: String, CodingKey {
    \(keys)    }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard let key = c.allKeys.first, c.allKeys.count == 1 else {
                throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "not one case of \(choice.name)"))
            }
            switch key {
    \(read)        }
        }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
    \(written)        }
        }
    }


    """
}

/// A time is the whole number of milliseconds, whatever the coder's own date strategy; a type with none is coded by
/// the conformance Swift writes, which refuses a missing or null key of a field that is not optional.
private func timeCoding(of structure: Structure) -> String {
  var read = ""
  var written = ""
  for field in structure.fields {
    let name = escapedName(field)
    // self.: a field may be named c, encoder or decoder
    switch field.type {
    case .time:
      read += "        self.\(name) = try c.time(forKey: .\(name))\n"
      written += "        try c.encode(time: self.\(name), forKey: .\(name))\n"
    case .value(.optional(let inner)):
      read +=
        "        self.\(name) = try c.decodeIfPresent(\(swiftType(inner, structPrefix: "API.")).self, forKey: .\(name))\n"
      written += "        try c.encodeIfPresent(self.\(name), forKey: .\(name))\n"
    case .value(let value):
      read +=
        "        self.\(name) = try c.decode(\(swiftType(value, structPrefix: "API.")).self, forKey: .\(name))\n"
      written += "        try c.encode(self.\(name), forKey: .\(name))\n"
    }
  }
  return """
    extension API.\(structure.name) {
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
    \(read)    }

        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
    \(written)    }
    }


    """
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
              throw EncodingError.invalidValue(time, .init(codingPath: codingPath + [key], debugDescription: "no time the API holds"))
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

      public var name: String {
          switch self {
          case .get(let name), .post(let name, _): name
          }
      }

      /// Relative to the server's base URL.
      public var path: String { API.pathPrefix + name }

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

  /// Everything a method's client function throws.
  public enum APICallError<Failure: Error>: Error {
      /// The input is one JSON cannot hold (a Double that is no number); nothing was sent.
      case unwritableInput(method: String, why: String)
      /// What send threw. The server may have run the method: a timeout is thrown after the request reached it.
      case sendFailed(method: String, failure: Failure)
      /// The server answered with another status than 200 and the schema's error body.
      case refused(method: String, status: Int, error: API.\#(errorBody))
      /// The body is not JSON of what its status says it holds: a 200's the method's output, another's the error body.
      /// Whatever its status, a 200 too, the method is not known to have run: a proxy may have answered for the server.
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
  // on the error type: its Failure is send's, and APICallError.answer is no method of the schema's own name
  extension APICallError {
      /// What send answers to request, read as the method's output, or thrown.
      fileprivate static func answer<Output: Decodable & Sendable>(to request: APIRequest, send: (APIRequest) async throws(Failure) -> APIResponse) async throws(Self) -> Output {
          let response: APIResponse
          do { response = try await send(request) } catch { throw .sendFailed(method: request.name, failure: error) }
          guard response.status == 200 else {
              let error: API.\#(errorBody) = try read(response, of: request.name)
              throw .refused(method: request.name, status: response.status, error: error)
          }
          return try read(response, of: request.name)
      }

      /// The same for a POST of input as its JSON; nothing is sent when it is none.
      fileprivate static func answer<Input: Encodable, Output: Decodable & Sendable>(posting input: Input, to method: String, send: (APIRequest) async throws(Failure) -> APIResponse) async throws(Self) -> Output {
          let body: Data
          do { body = try JSONEncoder.wire.encode(input) } catch { throw .unwritableInput(method: method, why: error.whyUnwritten) }
          return try await answer(to: .post(name: method, body: body), send: send)
      }

      private static func read<Body: Decodable>(_ response: APIResponse, of method: String) throws(Self) -> Body {
          do {
              return try JSONDecoder().decode(Body.self, from: response.body)
          } catch {
              throw .unreadableAnswer(method: method, response: response, why: error.whyUnread)
          }
      }
  }


  """#
}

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

/// Why a body is not written, by the place in it: a coder's own description can quote a value, and what a client throws
/// or a server answers is logged. The same text on every platform.
let swiftWhyUnwritten = #"""
  extension Array where Element == any CodingKey {
      /// Where in a body its coder stopped, by its JSON keys: note.tags[1], or the body itself.
      fileprivate var place: String {
          guard !isEmpty else { return "the body" }
          var place = ""
          for key in self {
              if let index = key.intValue {
                  place += "[\(index)]"
              } else {
                  place += (place.isEmpty ? "" : ".") + key.stringValue
              }
          }
          return place
      }
  }

  extension Error {
      /// Why a value is not written as JSON, by its place: note.marks[1]: a value JSON cannot hold. It quotes no value,
      /// which may be a secret.
      fileprivate var whyUnwritten: String {
          guard case .invalidValue(_, let context) = self as? EncodingError else { return "a value JSON cannot hold" }
          return "\(context.codingPath.place): a value JSON cannot hold"
      }
  }

  """#

/// Why a body is not read, by the place in it, the same way; it needs the place swiftWhyUnwritten declares.
let swiftWhyUnread = #"""
  extension Error {
      /// Why a body is not read, by its place: note.tags[1]: expected a string. It quotes no value of the body,
      /// which may be a secret.
      fileprivate var whyUnread: String {
          guard let error = self as? DecodingError else { return "\(self)" }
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
              return "\(context.codingPath.place): expected \(kind(type)), found null"
          case .typeMismatch(let type, let context):
              return "\(context.codingPath.place): expected \(kind(type))"
          // a decoder may give a number of the wrong size or a fraction this error, with no path
          case .dataCorrupted(let context) where context.codingPath.isEmpty:
              return "the body is not JSON, or holds a number its field cannot"
          case .dataCorrupted(let context):
              return "\(context.codingPath.place): a value the field cannot hold"
          case .keyNotFound(let key, let context):
              return "\((context.codingPath + [key]).place): missing"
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

      init(from decoder: any Decoder) throws {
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
  let signedOut = methods.filter { !$0.isSignedIn }
  let signedIn = methods.filter(\.isSignedIn)
  if !signedOut.isEmpty {
    out += transport(
      "APISignedOutTransport",
      comment:
        "Its requests are the Get and SignedOut methods', called before sign-in: they take no token.",
      methods: signedOut)
  }
  if !signedIn.isEmpty {
    out += transport(
      "APISignedInTransport",
      comment:
        "Its requests are the SignedIn methods': each carries what tells the server who calls.",
      methods: signedIn)
  }
  return out + clientAnswer(errorBody: errorBody) + swiftEncoder + "\n" + swiftWhyUnwritten + "\n"
    + swiftWhyUnread
}

/// A protocol of its own for each kind of caller, as the server's handlers are: code that holds no signed-in
/// transport has no signed-in method to call, and send knows from its protocol whether to send a token.
private func transport(_ name: String, comment: String, methods: [Method]) -> String {
  var out = """
    /// Sends one request, its verb, path and body, and returns the answer, whatever the status; send throws when it
    /// has no answer to return. \(comment)
    public protocol \(name): Sendable {
        associatedtype Failure: Error

        func send(_ request: APIRequest) async throws(Failure) -> APIResponse
    }

    extension \(name) {

    """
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
      method.output.map { (" -> API.\($0.name)", "") } ?? ("", "let _: APINothing = ")
    out += swiftComment(method.comment, indent: "    ")
    out +=
      "    public func \(function)(\(parameter)) async throws(APICallError<Failure>)\(returned) {\n"
    out += "        \(read)try await APICallError.\(answer)\n    }\n"
  }
  return out + "}\n\n"
}
