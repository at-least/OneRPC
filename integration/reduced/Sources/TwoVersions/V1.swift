import Foundation
import SignedOutAloneAPI
import SignedOutAloneServer

/// The older version, which has no signed-in method: its handler of them is empty and its closure never called.
/// Its signed-out methods are a get and a post, built here with no upcoming feature.
enum V1 {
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
    func listNotes() async throws(Refused) -> API.ListNotes.Output {
      API.ListNotes.Output(notes: ["older"])
    }

    func signIn(_ input: API.SignIn.Input) async throws(Refused) -> API.SignIn.Output {
      API.SignIn.Output(token: input.name + "'s token")
    }
  }

  struct SignedIn: APISignedInHandler {
    typealias Identity = String
    typealias Failure = Refused
  }

  /// Both transports, the signed-in one with no method to call.
  struct Loopback: APISignedOutTransport, APISignedInTransport {
    func send(_ request: APIRequest) async -> APIResponse {
      await V1.answer(
        verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
        caller: "ann")
    }
  }

  static func called() async throws(APICallError<Never>) -> API.ListNotes.Output {
    try await Loopback().listNotes()
  }

  static func signedIn() async throws(APICallError<Never>) -> API.SignIn.Output {
    try await Loopback().signIn(API.SignIn.Input(name: "ann"))
  }
}
