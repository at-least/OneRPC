import Foundation
import SignedInAloneAPI
import SignedInAloneServer

/// The newer version, which has no signed-out method: its handler of them is empty.
enum V2 {
  static func answer(verb: String, path: String, body: Data, caller: String) async -> APIResponse {
    await apiAnswer(
      verb: verb, path: path, body: body, signedOut: SignedOut(), signedIn: SignedIn()
    ) {
      call throws(Refused) in await call(caller)
    }.response
  }

  struct Refused: APIFailure {
    var status: Int { 401 }
    var body: API.ErrorBody { API.ErrorBody(code: "notSignedIn") }

    static func body(of unanswered: APIUnanswered) -> API.ErrorBody {
      API.ErrorBody(code: "unanswered")
    }
  }

  struct SignedOut: APISignedOutHandler {
    typealias Failure = Refused
  }

  struct SignedIn: APISignedInHandler {
    func putNote(_ input: API.PutNote.Input, as identity: String) async throws(Refused)
      -> API.PutNote.Output
    {
      API.PutNote.Output(notes: [identity + "'s newer " + input.note])
    }
  }

  /// Both transports, the signed-out one with no method to call.
  struct Loopback: APISignedOutTransport, APISignedInTransport {
    func send(_ request: APIRequest) async -> APIResponse {
      await V2.answer(
        verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
        caller: "ann")
    }
  }

  static func called() async throws(APICallError<Never>) -> API.PutNote.Output {
    try await Loopback().putNote(API.PutNote.Input(note: "milk"))
  }
}
