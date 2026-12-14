import Foundation
import SignedOutAloneAPI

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
  func signIn(_ input: API.SignIn.Input) async throws(Refused) -> API.SignIn.Output {
    API.SignIn.Output(token: input.name)
  }
}

struct Loopback: APISignedOutTransport {
  typealias Failure = Never

  func send(_ request: APIRequest) async -> APIResponse {
    await apiAnswer(
      verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
      signedOut: SignedOut()
    ).response
  }
}

func called() async throws(APICallError<Never>) -> API.SignIn.Output {
  try await Loopback().signIn(API.SignIn.Input(name: "ann"))
}
