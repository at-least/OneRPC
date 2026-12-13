import Foundation
import GetAndSignedInAPI
import GetAndSignedInServer

/// The older version, whose file names its own types as they are.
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
      API.ListNotes.Output(notes: [])
    }
  }

  struct SignedIn: APISignedInHandler {
    func putNote(_ input: API.PutNote.Input, as identity: String) async throws(Refused)
      -> API.PutNote.Output
    {
      API.PutNote.Output(notes: ["older " + input.note])
    }
  }
}
