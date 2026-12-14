import Foundation
import GetAndSignedInAPI

struct Refused: APIFailure {
  var status: Int { 401 }
  var body: API.ErrorBody { API.ErrorBody(code: "notSignedIn") }

  static func body(of unanswered: APIUnanswered) -> API.ErrorBody {
    switch unanswered {
    case .noSuchMethod: API.ErrorBody(code: "noSuchMethod")
    case .wrongVerb: API.ErrorBody(code: "wrongVerb")
    case .unreadableInput: API.ErrorBody(code: "unreadableInput")
    case .unwritableOutput: API.ErrorBody(code: "unwritableOutput")
    }
  }
}

struct SignedOut: APISignedOutHandler {
  func listNotes() async throws(Refused) -> API.ListNotes.Output {
    API.ListNotes.Output(notes: [])
  }
}

struct SignedIn: APISignedInHandler {
  func putNote(_ input: API.PutNote.Input, as identity: String) async throws(Refused)
    -> API.PutNote.Output
  {
    API.PutNote.Output(notes: [identity + "'s " + input.note])
  }
}

struct Loopback: APISignedOutTransport, APISignedInTransport {
  typealias Failure = Never

  func send(_ request: APIRequest) async -> APIResponse {
    await apiAnswer(
      verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
      signedOut: SignedOut(), signedIn: SignedIn()
    ) {
      call throws(Refused) in await call("ann")
    }.response
  }
}

func called() async throws(APICallError<Never>) -> API.ListNotes.Output {
  try await Loopback().listNotes()
}

func calledSignedIn() async throws(APICallError<Never>) -> API.PutNote.Output {
  try await Loopback().putNote(API.PutNote.Input(note: "milk"))
}
