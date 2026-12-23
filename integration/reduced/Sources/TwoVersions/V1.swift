import Foundation
import SignedOutAlone
import SignedOutAloneServer

/// The older version, which has no signed-in method: its handler of them is empty and its closure never called.
/// Its signed-out methods are gets, one with no output, and posts, one with no input.
enum V1 {
  static func answer(verb: String, path: String, body: Data, caller: String) async -> OneRPCResponse
  {
    await oneRPCAnswer(
      verb: verb, path: path, body: body, signedOut: SignedOut(), signedIn: SignedIn()
    ) {
      call throws(Refused) in await call(caller)
    }.response
  }

  struct Refused: OneRPCFailure {
    var status: Int { 401 }
    var body: API.ErrorBody { API.ErrorBody(code: "notSignedIn") }

    static func body(of unanswered: OneRPCUnanswered) -> API.ErrorBody {
      API.ErrorBody(code: "unanswered")
    }
  }

  struct SignedOut: OneRPCSignedOutHandler {
    func listNotes() async throws(Refused) -> API.ListNotes.Output {
      API.ListNotes.Output(notes: ["older"])
    }

    func wake() async throws(Refused) {}

    func countNotes() async throws(Refused) -> API.CountNotes.Output {
      API.CountNotes.Output(count: 1)
    }

    func signIn(_ input: API.SignIn.Input) async throws(Refused) -> API.SignIn.Output {
      API.SignIn.Output(token: input.name + "'s token")
    }
  }

  struct SignedIn: OneRPCSignedInHandler {
    typealias Identity = String
    typealias Failure = Refused
  }

  /// Both transports, the signed-in one with no method to call.
  struct Loopback: OneRPCSignedOutTransport, OneRPCSignedInTransport {
    func send(_ request: OneRPCRequest) async -> OneRPCResponse {
      await V1.answer(
        verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
        caller: "ann")
    }
  }

  static func called() async throws(OneRPCCallError<Never>) -> API.ListNotes.Output {
    try await Loopback().listNotes()
  }

  static func woken() async throws(OneRPCCallError<Never>) {
    try await Loopback().wake()
  }

  static func counted() async throws(OneRPCCallError<Never>) -> API.CountNotes.Output {
    try await Loopback().countNotes()
  }

  static func signedIn() async throws(OneRPCCallError<Never>) -> API.SignIn.Output {
    try await Loopback().signIn(API.SignIn.Input(name: "ann"))
  }
}
