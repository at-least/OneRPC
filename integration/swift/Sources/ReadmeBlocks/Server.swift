import Foundation
import Readme
import ReadmeServer

// The Swift blocks of README.md that a server copies, held as those of Client.swift beside it are.

struct UserID: Hashable, Sendable {}

/// A request as a server's HTTP library gives it, and who the server finds that its token is of.
struct Received {
  let verb: String
  let path: String
  let body: Data
  let user: UserID?
}

struct Settings: Decodable {}

private func keep(_ note: API.Note, of identity: UserID) async -> Bool { true }
private func google(_ idToken: String) async throws(Refused) {
  guard idToken == "Google's token" else { throw .notSignedIn }
}
private func apple(_ idToken: String, _ authorizationCode: String) async throws(Refused) {
  guard idToken == "Apple's token", authorizationCode == "code" else { throw .notSignedIn }
}
private func userID(of received: Received) async throws(Refused) -> UserID {
  guard let user = received.user else { throw .notSignedIn }
  return user
}
private func log(_ outcome: OneRPCAnswer<Refused>.Outcome, caller: UserID?) {}

enum Refused: OneRPCFailure {
  case notSignedIn
  case noSuchNote(id: String)
  case bodyTooLarge

  var status: Int {
    switch self {
    case .notSignedIn: 401
    case .noSuchNote: 404
    case .bodyTooLarge: 413
    }
  }

  var body: API.ErrorBody {
    switch self {
    case .notSignedIn: API.ErrorBody(code: "notSignedIn", message: "")
    case .noSuchNote(let id): API.ErrorBody(code: "noSuchNote", message: id)
    case .bodyTooLarge: API.ErrorBody(code: "bodyTooLarge", message: "")
    }
  }

  static func body(of unanswered: OneRPCUnanswered) -> API.ErrorBody {
    switch unanswered {
    case .noSuchMethod: API.ErrorBody(code: "noSuchMethod", message: "")
    case .wrongVerb: API.ErrorBody(code: "wrongVerb", message: "")
    case .unreadableInput: API.ErrorBody(code: "unreadableInput", message: "")
    case .unwritableOutput: API.ErrorBody(code: "serverFault", message: "")
    }
  }
}

struct SignedIn: OneRPCSignedInHandler {
  func putNote(_ input: API.PutNote.Input, as identity: UserID) async throws(Refused)
    -> API.PutNote.Output
  {
    guard await keep(input.note, of: identity) else { throw .noSuchNote(id: input.note.id) }
    return API.PutNote.Output(note: input.note)
  }
}

/// The function of the schema's other signed-in method, which README.md's handler leaves out.
extension SignedIn {
  func link(_ input: API.Link.Input, as identity: UserID) async throws(Refused) -> API.Link.Output {
    API.Link.Output(linked: [input.provider])
  }
}

struct SignedOut: OneRPCSignedOutHandler {
  func listNotes() async throws(Refused) -> API.ListNotes.Output { API.ListNotes.Output(notes: []) }

  func signIn(_ input: API.SignIn.Input) async throws(Refused) {
    switch input.credential {
    case .google(let login): try await google(login.idToken)
    case .apple(let login): try await apple(login.idToken, login.authorizationCode)
    }
  }
}

enum Log {
  @TaskLocal static var caller: UserID?
}

func answered(_ received: Received) async -> OneRPCResponse {
  // received: the HTTP request the server read
  var caller: UserID?
  let answer = await oneRPCAnswer(
    verb: received.verb, path: received.path, body: received.body, signedOut: SignedOut(),
    signedIn: SignedIn()
  ) { call throws(Refused) in
    let id = try await userID(of: received)
    caller = id
    return await Log.$caller.withValue(id) { await call(id) }
  }
  log(answer.outcome, caller: caller)
  return answer.response
}

/// A story: its text by language, and a tag that is looked up in a Set.
struct Story: Decodable {
  private enum CodingKeys: CodingKey { case tag, text }

  let tag: String
  let text: [String: String]

  init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    tag = try fields.decode(String.self, forKey: .tag)
    if let why = OneRPCWire.whyCostly(text: tag, nameOfTheWhole: "the tag") {
      throw OneRPCWire.decodingError(
        at: fields.codingPath + [CodingKeys.tag], problemThatMayBeLogged: why.problem)
    }
    text = try fields.decode([String: String].self, forKey: .text)
    guard text["en"] != nil else {
      throw OneRPCWire.decodingError(
        at: decoder.codingPath, problemThatMayBeLogged: "has no text in en")
    }
  }
}

func limited(client: String, settings: String, limits: [String: Int]) throws -> (
  Int, Settings
) {
  /// The server's failure, with the one case that the block takes.
  enum Refused: Error { case unreadable(OneRPCMisfit) }
  // client: a header's value; settings: a String of the input that holds a JSON
  if let why = OneRPCWire.whyCostly(text: client, nameOfTheWhole: "the header client") {
    throw Refused.unreadable(why)  // one case more of the server's own
  }
  let limit = limits[client] ?? 10
  let read: Settings
  do throws(OneRPCMisfit) {
    read = try OneRPCWire.read(
      Settings.self, from: Data(settings.utf8), nameOfTheWhole: "the field settings")
  } catch {
    throw Refused.unreadable(error)
  }
  return (limit, read)
}
