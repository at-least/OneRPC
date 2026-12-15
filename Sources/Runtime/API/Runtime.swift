public import Foundation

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
  /// The input is one JSON cannot hold (a Double that is no number, a time outside the years 1 to 9999); nothing was
  /// sent.
  case unwritableInput(method: String, why: String)
  /// What send threw. The server may have run the method: a timeout is thrown after the request reached it.
  case sendFailed(method: String, failure: Failure)
  /// The server answered with another status than 200 and the schema's error body.
  case refused(method: String, status: Int, error: APIErrorBody)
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
    case .unreadableAnswer(let method, let response, let why):
      "\(method)'s answer of status \(response.status) is not read: \(why)"
    }
  }
}

/// Sends one request, its verb, path and body, and returns the answer, whatever the status; send throws when it
/// has no answer to return. Its requests are the Get and SignedOut methods', called before sign-in: they take no
/// token. An API with no such method has it too, with no function.
public protocol APISignedOutTransport: Sendable {
  associatedtype Failure: Error

  func send(_ request: APIRequest) async throws(Failure) -> APIResponse
}

/// Sends one request, its verb, path and body, and returns the answer, whatever the status; send throws when it
/// has no answer to return. Its requests are the SignedIn methods': each carries what tells the server who calls.
/// An API with no such method has it too, with no function.
public protocol APISignedInTransport: Sendable {
  associatedtype Failure: Error

  func send(_ request: APIRequest) async throws(Failure) -> APIResponse
}

// on the error type: its Failure is send's, and APICallError.answer is no method of the schema's own name
extension APICallError {
  /// What send answers to request, read as the method's output, or thrown.
  fileprivate static func answer<Output: Decodable & Sendable>(
    to request: APIRequest, send: (APIRequest) async throws(Failure) -> APIResponse
  ) async throws(Self) -> Output {
    let response: APIResponse
    do { response = try await send(request) } catch {
      throw .sendFailed(method: request.name, failure: error)
    }
    guard response.status == 200 else {
      let error: APIErrorBody = try read(response, of: request.name)
      throw .refused(method: request.name, status: response.status, error: error)
    }
    return try read(response, of: request.name)
  }

  /// The same for a POST of input as its JSON; nothing is sent when it is none.
  fileprivate static func answer<Input: Encodable, Output: Decodable & Sendable>(
    posting input: Input, to method: String, send: (APIRequest) async throws(Failure) -> APIResponse
  ) async throws(Self) -> Output {
    let body: Data
    do {
      body = try APIWire.encoder.encode(input)
    } catch {
      throw .unwritableInput(method: method, why: APIWire.whyUnwritten(error))
    }
    return try await answer(to: .post(name: method, body: body), send: send)
  }

  private static func read<Body: Decodable>(_ response: APIResponse, of method: String) throws(Self)
    -> Body
  {
    do {
      return try JSONDecoder().decode(Body.self, from: response.body)
    } catch {
      throw .unreadableAnswer(method: method, response: response, why: APIWire.whyUnread(error))
    }
  }
}

/// How the API's JSON is written and read, by this file and by the server's, a module of its own.
public enum APIWire {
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

  /// The milliseconds since 1970 of the years 1 to 9999 in UTC, which a time is in: its text has four digits of a year,
  /// and a server that counts it in microseconds, or takes its Date back to an Int64, has room for it.
  fileprivate static let times: ClosedRange<Int64> = -62_135_596_800_000...253_402_300_799_999

  /// A time of times as its one text, 2026-12-15T09:25:43.123Z: in UTC, to the millisecond. The calendar is counted
  /// here, as Foundation's differs between the versions of the systems the apps run on.
  fileprivate static func timeText(_ milliseconds: Int64) -> String {
    func digits(_ number: Int64, _ count: Int) -> String {
      let text = String(number)
      return String(repeating: "0", count: count - text.count) + text
    }
    let dayLength: Int64 = 86_400_000
    // from 0000-03-01, so that a leap day ends its year; an era is the 400 years the calendar repeats by
    let sinceMarch = milliseconds + 719_468 * dayLength
    let (days, rest) = (sinceMarch / dayLength, sinceMarch % dayLength)
    let (era, day) = (days / 146_097, days % 146_097)
    let yearOfEra = (day - day / 1460 + day / 36_524 - day / 146_096) / 365
    let dayOfYear = day - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
    let monthFromMarch = (5 * dayOfYear + 2) / 153
    let month = monthFromMarch < 10 ? monthFromMarch + 3 : monthFromMarch - 9
    let year = era * 400 + yearOfEra + (month <= 2 ? 1 : 0)
    let dayOfMonth = dayOfYear - (153 * monthFromMarch + 2) / 5 + 1
    let date = "\(digits(year, 4))-\(digits(month, 2))-\(digits(dayOfMonth, 2))"
    let clock =
      "\(digits(rest / 3_600_000, 2)):\(digits(rest / 60_000 % 60, 2)):\(digits(rest / 1000 % 60, 2))"
    return "\(date)T\(clock).\(digits(rest % 1000, 3))Z"
  }

  /// The time a text is, and nil for one timeText does not write: another zone, no milliseconds, a 30 February.
  fileprivate static func time(_ text: String) -> Int64? {
    // before the copy: a body may hold a text as long as the server's bound
    guard text.utf8.count == 24 else { return nil }
    let bytes = text.utf8.map { Int64($0) - 48 }
    func number(_ place: Range<Int>) -> Int64 { bytes[place].reduce(0) { $0 * 10 + $1 } }
    let month = number(5..<7)
    let year = number(0..<4) - (month <= 2 ? 1 : 0)
    let monthFromMarch = month > 2 ? month - 3 : month + 9
    let days =
      365 * year + year / 4 - year / 100 + year / 400 + (153 * monthFromMarch + 2) / 5
      + number(8..<10) - 1 - 719_468
    let minutes = (days * 24 + number(11..<13)) * 60 + number(14..<16)
    let milliseconds = (minutes * 60 + number(17..<19)) * 1000 + number(20..<23)
    return times.contains(milliseconds) && timeText(milliseconds) == text ? milliseconds : nil
  }

  /// What whyUnread says of a value that is no time.
  fileprivate static let notATime =
    "expected a time as 2026-12-15T09:25:43.123Z, in UTC and the years 1 to 9999"

  /// What whyUnwritten says of a Date that timeText has no text for.
  fileprivate static let timeOutside = "a time outside the years 1 to 9999"

  /// Why a value is not written as JSON, by its place: note.marks[1]: a value the field cannot hold. It quotes no
  /// value, which may be a secret.
  public static func whyUnwritten(_ error: any Error) -> String {
    guard case .invalidValue(_, let context) = error as? EncodingError else {
      return "a value the field cannot hold"
    }
    let why =
      context.debugDescription == timeOutside ? timeOutside : "a value the field cannot hold"
    return "\(place(context.codingPath)): \(why)"
  }

  /// Why a body is not read, by its place: note.tags[1]: expected a string. It quotes no value of the body,
  /// which may be a secret.
  public static func whyUnread(_ error: any Error) -> String {
    guard let error = error as? DecodingError else { return "\(error)" }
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
      return "\(place(context.codingPath)): expected \(kind(type)), found null"
    case .typeMismatch(let type, let context):
      return "\(place(context.codingPath)): expected \(kind(type))"
    // a decoder may give a number of the wrong size or a fraction this error, with no path
    case .dataCorrupted(let context) where context.codingPath.isEmpty:
      return "the body is not JSON, or holds a number its field cannot"
    case .dataCorrupted(let context) where context.debugDescription == notATime:
      return "\(place(context.codingPath)): \(notATime)"
    case .dataCorrupted(let context):
      return "\(place(context.codingPath)): a value the field cannot hold"
    case .keyNotFound(let key, let context):
      return "\(place(context.codingPath + [key])): missing"
    @unknown default:
      return "\(error)"
    }
  }

  /// Where in a body its coder stopped, by its JSON keys: note.tags[1], or the body itself.
  private static func place(_ path: [any CodingKey]) -> String {
    guard !path.isEmpty else { return "the body" }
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
  /// A time, its text read by APIWire.time; a missing or null key is refused.
  fileprivate func time(forKey key: Key) throws -> Date {
    let refusal = DecodingError.dataCorruptedError(
      forKey: key, in: self, debugDescription: APIWire.notATime)
    let text: String
    do { text = try decode(String.self, forKey: key) } catch DecodingError.typeMismatch,
      DecodingError.valueNotFound
    {
      throw refusal
    }
    guard let milliseconds = APIWire.time(text) else { throw refusal }
    return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
  }

  /// The same, a missing or null key being no time.
  fileprivate func timeIfPresent(forKey key: Key) throws -> Date? {
    let isPresent = try contains(key) && !decodeNil(forKey: key)
    return isPresent ? try time(forKey: key) : nil
  }
}

extension KeyedEncodingContainer {
  /// A time to its nearest millisecond; one outside APIWire.times, or no number, is refused.
  fileprivate mutating func encode(time: Date, forKey key: Key) throws {
    guard let milliseconds = Int64(exactly: (time.timeIntervalSince1970 * 1000).rounded()),
      APIWire.times.contains(milliseconds)
    else {
      throw EncodingError.invalidValue(
        time, .init(codingPath: codingPath + [key], debugDescription: APIWire.timeOutside)
      )
    }
    try encode(APIWire.timeText(milliseconds), forKey: key)
  }

  /// The same, no time writing no key.
  fileprivate mutating func encodeIfPresent(time: Date?, forKey key: Key) throws {
    if let time { try encode(time: time, forKey: key) }
  }
}
