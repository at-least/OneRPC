import Foundation
import SignedOutAndSignedInAPI
import SignedOutAndSignedInServer

/// The newer version, whose file names its own types as they are.
enum V2 {
  static func answer(_ request: APIRequest, caller: String) async -> APIResponse {
    await apiAnswer(to: request, signedOut: SignedOut(), signedIn: SignedIn()) {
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
    func signIn(_ input: API.SignIn.Input) async throws(Refused) -> API.SignIn.Output {
      API.SignIn.Output(token: input.name)
    }
  }

  struct SignedIn: APISignedInHandler {
    func putNote(_ input: API.PutNote.Input, as identity: String) async throws(Refused)
      -> API.PutNote.Output
    {
      API.PutNote.Output(notes: ["newer " + input.note])
    }
  }
}
