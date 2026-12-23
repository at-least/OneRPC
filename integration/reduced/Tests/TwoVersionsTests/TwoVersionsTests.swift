import Foundation
import SignedInAlone
import SignedOutAlone
import Testing

@testable import TwoVersions

struct TwoVersionsTests {
  @Test(arguments: [
    ("GET", "/v1/ListNotes", "", 200, #"{"notes":["older"]}"#),
    ("POST", "/v2/PutNote", #"{"note":"a"}"#, 200, #"{"notes":["ann's newer a"]}"#),
    ("POST", "/v1/SignIn", #"{"name":"bo"}"#, 200, #"{"token":"bo's token"}"#),
    ("POST", "/v1/PutNote", #"{"note":"a"}"#, 404, #"{"code":"unanswered"}"#),
    ("GET", "/v2/ListNotes", "", 404, #"{"code":"unanswered"}"#),
  ])
  func aPathIsAnsweredByTheVersionWhosePrefixItHas(
    verb: String, path: String, body: String, status: Int, want: String
  ) async throws {
    let answer = try #require(await answer(verb: verb, path: path, body: Data(body.utf8)))
    #expect(answer.status == status)
    #expect(String(decoding: answer.body, as: UTF8.self) == want)
  }

  @Test func aPathOfNeitherVersionIsAnsweredByNone() async {
    let answer = await answer(verb: "POST", path: "/v3/PutNote", body: Data())
    #expect(answer == nil)
  }

  @Test func aFileOfBothVersionsTurnsTheOldersOutputIntoTheNewers() {
    let older = SignedOutAlone.API.ListNotes.Output(notes: ["milk"])
    #expect(newer(older) == SignedInAlone.API.PutNote.Output(notes: ["milk"]))
  }

  @Test func eachVersionsClientCallsItsMethodThroughTheServer() async throws {
    #expect(try await V1.called().notes == ["older"])
    #expect(try await V1.signedIn().token == "ann's token")
    #expect(try await V2.called().notes == ["ann's newer milk"])
  }
}
