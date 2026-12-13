import Foundation
import Testing
import TwoVersions

struct TwoVersionsTests {
  @Test(arguments: [
    ("/v1/PutNote", #"{"note":"a"}"#, 200, #"{"notes":["older a"]}"#),
    ("/v2/PutNote", #"{"note":"a"}"#, 200, #"{"notes":["newer a"]}"#),
    ("/v2/SignIn", #"{"name":"ann"}"#, 200, #"{"token":"ann"}"#),
    ("/v1/SignIn", #"{"name":"ann"}"#, 404, #"{"code":"unanswered"}"#),
  ])
  func aPathIsAnsweredByTheVersionWhosePrefixItHas(
    path: String, body: String, status: Int, want: String
  ) async throws {
    let answer = try #require(await answer(verb: "POST", path: path, body: Data(body.utf8)))
    #expect(answer.status == status)
    #expect(String(decoding: answer.body, as: UTF8.self) == want)
  }

  @Test func aPathOfNeitherVersionIsAnsweredByNone() async {
    let answer = await answer(verb: "POST", path: "/v3/PutNote", body: Data())
    #expect(answer == nil)
  }
}
