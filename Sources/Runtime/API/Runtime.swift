public import Foundation

/// One request of the API: name is its method's, the path after API.pathPrefix.
public enum OneRPCRequest: Hashable, Sendable {
  case get(name: String)
  case post(name: String, body: Data)

  public var verb: OneRPCVerb {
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

public enum OneRPCVerb: String, Sendable {
  case get = "GET"
  case post = "POST"
}

/// The status and body of one answer: what a transport returns and what oneRPCAnswer gives the server to send.
public struct OneRPCResponse: Hashable, Sendable {
  public var status: Int
  public var body: Data

  public init(status: Int, body: Data) {
    self.status = status
    self.body = body
  }
}

/// Why a body does not fit the schema. Neither part quotes a value of the body, which may be a secret.
public struct OneRPCMisfit: Hashable, Sendable {
  /// The field, by the body's JSON keys: note.tags[1]. Nil when it is the body itself, and when no field is known: the
  /// body is not JSON, a number is a fraction or past what its field holds, or the error is none of a coder's.
  public let place: String?
  /// What is wrong there, with no place in it: expected a string, found a number.
  public let problem: String

  public init(place: String?, problem: String) {
    self.place = place
    self.problem = problem
  }
}

extension OneRPCMisfit: CustomStringConvertible {
  /// note.tags[1]: expected a string, found a number, or with no place, the body: expected an object, found an array.
  public var description: String { "\(place ?? "the body"): \(problem)" }
}

/// Everything a method's client function throws.
public enum OneRPCCallError<Failure: Error>: Error {
  /// The input is one JSON cannot hold (a Double that is no number, a time outside the years -9999 to 9999); nothing was
  /// sent.
  case unwritableInput(method: String, why: OneRPCMisfit)
  /// What send threw. The server may have run the method: a timeout is thrown after the request reached it.
  case sendFailed(method: String, failure: Failure)
  /// The server answered with another status than 200 and the schema's error body.
  case refused(method: String, status: Int, error: OneRPCErrorBody)
  /// The body is not JSON of what its status says it holds: a 200's the method's output, another's the error body.
  /// Whatever its status, a 200 too, the method is not known to have run: a proxy may have answered for the server.
  /// why quotes nothing of the body, which may hold a token.
  case unreadableAnswer(method: String, response: OneRPCResponse, why: OneRPCMisfit)
}

extension OneRPCCallError: Equatable where Failure: Equatable {}

extension OneRPCCallError: CustomStringConvertible {
  /// What a log holds: no field of the error body, which may hold a phone or an email, and nothing of another body.
  public var description: String {
    switch self {
    case .unwritableInput(let method, let why): "\(method)'s input is not written as JSON: \(why)"
    case .sendFailed(let method, let failure): "\(method) got no answer: \(failure)"
    case .refused(let method, let status, _): "\(method) was answered \(status)"
    case .unreadableAnswer(let method, let response, let why):
      "\(method)'s answer of status \(response.status) is not read: \(why)"
    }
  }
}

/// Sends one request, its verb, path and body, and returns the answer, whatever the status; send throws when it
/// has no answer to return. Its requests are the Get and SignedOut methods', called before sign-in: they take no
/// token. An API with no such method has it too, with no function.
public protocol OneRPCSignedOutTransport: Sendable {
  associatedtype Failure: Error

  func send(_ request: OneRPCRequest) async throws(Failure) -> OneRPCResponse
}

/// Sends one request, its verb, path and body, and returns the answer, whatever the status; send throws when it
/// has no answer to return. Its requests are the SignedIn methods': each carries what tells the server who calls.
/// An API with no such method has it too, with no function.
public protocol OneRPCSignedInTransport: Sendable {
  associatedtype Failure: Error

  func send(_ request: OneRPCRequest) async throws(Failure) -> OneRPCResponse
}

// on the error type: its Failure is send's, and OneRPCCallError.answer is no method of the schema's own name
extension OneRPCCallError {
  /// What send answers to request, read as the method's output, or thrown.
  fileprivate static func answer<Output: Decodable & Sendable>(
    to request: OneRPCRequest, send: (OneRPCRequest) async throws(Failure) -> OneRPCResponse
  ) async throws(Self) -> Output {
    let response: OneRPCResponse
    do { response = try await send(request) } catch {
      throw .sendFailed(method: request.name, failure: error)
    }
    guard response.status == 200 else {
      let error: OneRPCErrorBody = try read(response, of: request.name)
      throw .refused(method: request.name, status: response.status, error: error)
    }
    return try read(response, of: request.name)
  }

  /// The same for a POST of input as its JSON; nothing is sent when it is none.
  fileprivate static func answer<Input: Encodable, Output: Decodable & Sendable>(
    posting input: Input, to method: String,
    send: (OneRPCRequest) async throws(Failure) -> OneRPCResponse
  ) async throws(Self) -> Output {
    let body: Data
    do {
      body = try OneRPCWire.encoder.encode(input)
    } catch {
      throw .unwritableInput(method: method, why: OneRPCWire.whyUnwritten(error))
    }
    return try await answer(to: .post(name: method, body: body), send: send)
  }

  private static func read<Body: Decodable>(_ response: OneRPCResponse, of method: String)
    throws(Self)
    -> Body
  {
    do {
      return try JSONDecoder().decode(Body.self, from: response.body)
    } catch {
      let why = OneRPCWire.whyUnread(error, of: response.body)
      throw .unreadableAnswer(method: method, response: response, why: why)
    }
  }
}

/// How the API's JSON is written and read, by this file and by the server's, a module of its own.
public enum OneRPCWire: Sendable {
  /// The keys sorted, so the same value gives the same bytes each time, and / as it is, as the Kotlin client
  /// writes it.
  public static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return encoder
  }

  /// What the body of a method with no field is read as: any JSON object. The init(from:) Swift writes for an
  /// empty struct asks for no container, so it reads any JSON.
  public struct Nothing: Decodable, Sendable {
    private enum Key: CodingKey {}

    public init(from decoder: any Decoder) throws {
      _ = try decoder.container(keyedBy: Key.self)
    }
  }

  /// The milliseconds since 1970 of the years -9999 to 9999 in UTC, which a time is in: a Date gives back
  /// each of them, and a server that counts it in microseconds, or takes its Date back to an Int64, has room for it.
  fileprivate static let times: ClosedRange<Int64> = -377_705_116_800_000...253_402_300_799_999

  /// A time's milliseconds since 1970, to the nearest; nil for one outside times, or no number.
  fileprivate static func milliseconds(of time: Date) -> Int64? {
    Int64(exactly: (time.timeIntervalSince1970 * 1000).rounded())
      .flatMap { times.contains($0) ? $0 : nil }
  }

  /// What whyUnread says goes where a time does.
  private static let kindOfTime =
    "a time as the milliseconds since 1970, in the years -9999 to 9999"

  /// What a DecodingError of this file's own carries: whyUnread takes its words, and none of another error's, which may
  /// quote the body.
  fileprivate struct ValueNotRead: Error {
    let problem: String

    /// A number, and none that is a time.
    static var noTime: ValueNotRead {
      ValueNotRead(problem: "expected \(kindOfTime), found another number")
    }

    /// An enum of structs whose object has the key of no case, or those of two.
    static func notOneCase(of keys: String, hasSeveral: Bool) -> ValueNotRead {
      ValueNotRead(
        problem:
          "expected an object with one of the keys (\(keys)), found \(hasSeveral ? "more than one" : "none") of them"
      )
    }

    func thrown(at path: [any CodingKey]) -> DecodingError {
      .dataCorrupted(.init(codingPath: path, debugDescription: problem, underlyingError: self))
    }
  }

  /// A second read of a body, for the kind of its value at a path. A JSONDecoder reads it, as it did the first time, so
  /// of a key written twice it takes the same value. JSONSerialization's true and 1 are both an NSNumber, which each
  /// system tells apart in its own way.
  private struct ValueFound: Decodable {
    private struct NoValueAtPath: Error {}

    /// Where the decoder carries the path to init(from:), which takes nothing else.
    private static let pathKey = CodingUserInfoKey(rawValue: "path")

    private let kind: String

    /// A string, a number, true or false, null, an array or an object; nil where the body has no value at the path.
    static func kind(at path: [any CodingKey], in body: Data) -> String? {
      let decoder = JSONDecoder()
      if let pathKey { decoder.userInfo[pathKey] = path }
      // it throws for a body that is no JSON, and where the path leads to nothing
      return (try? decoder.decode(ValueFound.self, from: body))?.kind
    }

    init(from decoder: any Decoder) throws {
      guard let pathKey = Self.pathKey, let path = decoder.userInfo[pathKey] as? [any CodingKey]
      else { throw NoValueAtPath() }
      let holder = try path.reduce(decoder) { try Self.step(to: $1, in: $0) }
      let value = try holder.singleValueContainer()
      kind =
        if value.decodeNil() {
          "null"
        } else if (try? value.decode(Bool.self)) != nil {
          "true or false"
        } else if Self.isKind(of: String.self, in: value) {
          "a string"
        } else if Self.isKind(of: Nothing.self, in: value) {
          "an object"
        } else if (try? holder.unkeyedContainer()) != nil {
          "an array"
        } else {
          // not asked for: a Double refuses one past what it holds
          "a number"
        }
    }

    /// Whether a value is of the kind Kind is read from, a string or an object. One that is, and has a wrong escape in
    /// it, is refused too, but with no typeMismatch: the decoder looks inside a string, or at an object's keys, only
    /// once it reads one. A Bool has no inside, so it is one only where the decoder reads it.
    private static func isKind<Kind: Decodable>(
      of kind: Kind.Type, in value: any SingleValueDecodingContainer
    ) -> Bool {
      do { _ = try value.decode(kind) } catch DecodingError.typeMismatch { return false } catch {}
      return true
    }

    /// The decoder of the value one key further. A key with an intValue is an item's, or a field's named by a number.
    private static func step<Key: CodingKey>(to key: Key, in decoder: any Decoder) throws
      -> any Decoder
    {
      if let index = key.intValue, var items = try? decoder.unkeyedContainer() {
        while !items.isAtEnd, items.currentIndex < index { _ = try items.superDecoder() }
        guard !items.isAtEnd, items.currentIndex == index else { throw NoValueAtPath() }
        return try items.superDecoder()
      }
      let fields = try decoder.container(keyedBy: Key.self)
      // a decoder gives null for a key that is missing
      guard fields.contains(key) else { throw NoValueAtPath() }
      return try fields.superDecoder(forKey: key)
    }
  }

  /// What is said of a field's Date that milliseconds(of:) gives nil for.
  fileprivate static let timeOutside = "a time outside the years -9999 to 9999"

  /// Why a value is not written as JSON.
  public static func whyUnwritten(_ error: any Error) -> OneRPCMisfit {
    guard case .invalidValue(let value, let context) = error as? EncodingError else {
      return OneRPCMisfit(place: nil, problem: "not written, by \(unprinted(error))")
    }
    let problem =
      // a schema's time is always a field's, so an error with no path is of none: PropertyListEncoder gives one for any
      // Date that is the whole value, whatever its year
      if !context.codingPath.isEmpty, let time = value as? Date, milliseconds(of: time) == nil {
        timeOutside
      } else if let number = value as? Double, !number.isFinite {
        "expected a number JSON can hold, found NaN or an infinity"
      } else {
        "a value the field cannot hold"
      }
    return OneRPCMisfit(place: place(context.codingPath), problem: problem)
  }

  /// Why a body is not read, by the decoder's error, which tells a body of no bytes as any that is no JSON. The kind of
  /// what was found is read from the body at the error's path, as each system words the error in its own way. It is left
  /// out in one case, where the body has no value at that path: the error is of another body, or of a decoder set to
  /// read other keys than the body's (convertFromSnakeCase) or more than JSON (allowsJSON5).
  public static func whyUnread(_ error: any Error, of body: Data) -> OneRPCMisfit {
    guard !body.isEmpty else {
      return OneRPCMisfit(place: nil, problem: "empty, where a JSON object goes")
    }
    func kind(_ type: Any.Type) -> String {
      switch type {
      case is Date.Type: kindOfTime
      case is String.Type: "a string"
      case is Bool.Type: "true or false"
      case is Int.Type, is Int64.Type: "a whole number from -2^63 to 2^63 - 1"
      case is Double.Type: "a number a Double holds"
      // of a document of the project's own
      case is any Numeric.Type: "a number"
      case is [Any].Type: "an array"
      default: "an object"
      }
    }
    let unknown = OneRPCMisfit(place: nil, problem: "not read, by \(unprinted(error))")
    guard let error = error as? DecodingError else { return unknown }
    switch error {
    case .valueNotFound(let type, let context):
      return OneRPCMisfit(
        place: place(context.codingPath), problem: "expected \(kind(type)), found null")
    case .typeMismatch(let type, let context):
      let found = ValueFound.kind(at: context.codingPath, in: body).map { ", found \($0)" }
      return OneRPCMisfit(
        place: place(context.codingPath), problem: "expected \(kind(type))\(found ?? "")")
    case .dataCorrupted(let context):
      let problem =
        if let ours = context.underlyingError as? ValueNotRead {
          ours.problem
        } else if context.codingPath.isEmpty {
          // a decoder may give a number of the wrong size or a fraction this error, with no path
          "not JSON, or a number its field cannot hold"
        } else {
          "a value the field cannot hold"
        }
      return OneRPCMisfit(place: place(context.codingPath), problem: problem)
    case .keyNotFound(let key, let context):
      return OneRPCMisfit(place: place(context.codingPath + [key]), problem: "missing")
    @unknown default:
      return unknown
    }
  }

  /// An error of no kind a coder is known to throw, by its type alone.
  private static func unprinted(_ error: any Error) -> String {
    "an error of type \(type(of: error)), not printed as it may quote the body"
  }

  /// Where in a body its coder stopped, by its JSON keys: note.tags[1], or nil for the body itself.
  private static func place(_ path: [any CodingKey]) -> String? {
    guard !path.isEmpty else { return nil }
    var place = ""
    for key in path {
      if let index = key.intValue {
        place += "[\(index)]"
      } else {
        place += (place.isEmpty ? "" : ".") + key.stringValue
      }
    }
    return place
  }
}

extension KeyedDecodingContainer {
  /// A time of OneRPCWire.times; a missing or null key is refused.
  fileprivate func time(forKey key: Key) throws -> Date {
    if contains(key), try decodeNil(forKey: key) {
      throw DecodingError.valueNotFound(
        Date.self, .init(codingPath: codingPath + [key], debugDescription: "null"))
    }
    let refusal = OneRPCWire.ValueNotRead.noTime.thrown(at: codingPath + [key])
    let milliseconds: Int64
    do { milliseconds = try decode(Int64.self, forKey: key) } catch {
      if case DecodingError.keyNotFound = error { throw error }
      if case DecodingError.typeMismatch(_, let context) = error {
        throw DecodingError.typeMismatch(Date.self, context)
      }
      // a fraction, or a number no Int64 holds, is an error of Foundation's own, not a DecodingError
      throw refusal
    }
    guard OneRPCWire.times.contains(milliseconds) else { throw refusal }
    return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
  }

  /// The same, a missing or null key being no time.
  fileprivate func timeIfPresent(forKey key: Key) throws -> Date? {
    let isPresent = try contains(key) && !decodeNil(forKey: key)
    return isPresent ? try time(forKey: key) : nil
  }
}

extension KeyedEncodingContainer {
  /// A time as OneRPCWire.milliseconds(of:) gives it, and refused where that is nil.
  fileprivate mutating func encode(time: Date, forKey key: Key) throws {
    guard let milliseconds = OneRPCWire.milliseconds(of: time) else {
      throw EncodingError.invalidValue(
        time, .init(codingPath: codingPath + [key], debugDescription: OneRPCWire.timeOutside)
      )
    }
    try encode(milliseconds, forKey: key)
  }

  /// The same, no time writing no key.
  fileprivate mutating func encodeIfPresent(time: Date?, forKey key: Key) throws {
    if let time { try encode(time: time, forKey: key) }
  }
}
