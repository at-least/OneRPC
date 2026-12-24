import Foundation
import Readme
import ReadmeServer
import Testing

@testable import ReadmeBlocks

/// README.md's Swift blocks, called. What answers the client's calls is an HTTP server, which the blocks leave to the
/// project, so they are sent to a URL of a scheme that no URL loading has, and none leaves the process: no test runs what
/// the client does with an answer, or with a refusal of 409.
struct ReadmeBlocksTests {
  private let note = API.Note(id: "n1", due: nil)

  private func putNote(by user: UserID?) async throws -> OneRPCResponse {
    let input = try JSONEncoder().encode(API.PutNote.Input(note: note))
    return await answered(
      Received(verb: "POST", path: "/" + API.PutNote.path, body: input, user: user))
  }

  @Test func aSignedOutCallIsAnsweredWithItsOutput() async {
    let answer = await answered(
      Received(verb: "GET", path: "/" + API.ListNotes.path, body: Data(), user: nil))
    #expect(answer == OneRPCResponse(status: 200, body: Data(#"{"notes":[]}"#.utf8)))
  }

  @Test func aSignedInCallOfNobodyIsRefused() async throws {
    let answer = try await putNote(by: nil)
    #expect(answer.status == 401)
    let error = try JSONDecoder().decode(API.ErrorBody.self, from: answer.body)
    #expect(error == API.ErrorBody(code: "notSignedIn", message: ""))
  }

  @Test func aSignedInCallOfAUserIsAnsweredWithItsOutput() async throws {
    let answer = try await putNote(by: UserID())
    #expect(answer.status == 200)
    let output = try JSONDecoder().decode(API.PutNote.Output.self, from: answer.body)
    #expect(output == API.PutNote.Output(note: note))
  }

  @Test(arguments: [
    (API.Credential.google(API.GoogleLogin(idToken: "Google's token")), 200),
    (.google(API.GoogleLogin(idToken: "Apple's token")), 401),
    (.apple(API.AppleLogin(idToken: "Apple's token", authorizationCode: "code")), 200),
    (.apple(API.AppleLogin(idToken: "Apple's token", authorizationCode: "")), 401),
  ])
  func eachCaseOfACredentialReachesItsOwnCheck(credential: API.Credential, status: Int) async throws
  {
    let input = try JSONEncoder().encode(API.SignIn.Input(credential: credential))
    let answer = await answered(
      Received(verb: "POST", path: "/" + API.SignIn.path, body: input, user: nil))
    #expect(answer.status == status)
  }

  @Test func aProviderThisBuildDoesNotKnowIsShownByItsRawValue() {
    var screen = Screen()
    for provider in [API.Provider.google, .apple, API.Provider(rawValue: "x")] {
      screen.show(provider: provider)
    }
    #expect(screen.shown == ["Google", "Apple", "x"])
  }

  @Test func aCallThatReachesNoServerThrowsWhatItsSendThrew() async throws {
    let server = try #require(URL(string: "nowhere://server"))
    let listed = await #expect(throws: OneRPCCallError<any Error>.self) {
      try await called(server: server, token: "t", note: note)
    }
    let put = await #expect(throws: OneRPCCallError<any Error>.self) {
      try await refused(
        session: Session(server: server, token: "t"), input: API.PutNote.Input(note: note))
    }
    for (thrown, wanted) in [(listed, "ListNotes"), (put, "PutNote")] {
      guard case .sendFailed(let method, let failure) = thrown else {
        Issue.record(
          "\(wanted) sent to \(server) threw \(String(describing: thrown)), and is to throw .sendFailed"
        )
        continue
      }
      #expect(method == wanted)
      // a URLError, whose type is of another module on Linux
      let error = failure as NSError
      #expect(error.domain == "NSURLErrorDomain")
      #expect(
        error.userInfo["NSErrorFailingURLStringKey"] as? String == "\(server)/v1/\(wanted)")
    }
  }

  @Test func aDocumentIsReadAsItWasWrittenAndOneThatNestsTooDeepIsNot() throws {
    let albums = [API.Album(title: "a")]
    #expect(try read(bytes: written(albums: albums)) == API.Catalog(albums: albums))
    #expect(read(bytes: Data(String(repeating: "[", count: 100_000).utf8)) == nil)
    #expect(read(bytes: Data("{}".utf8)) == nil)
  }

  /// The third ends the process where the decoder with settings reads it with no look before.
  @Test func aJSONForADecoderWithSettingsIsLookedAtBeforeThatDecodesIt() {
    let date = #""date":"2026-12-15T09:20:00Z""#
    #expect(
      release(from: Data(#"{"build":3,\#(date)}"#.utf8))
        == Release(build: 3, date: Date(timeIntervalSince1970: 1_797_326_400)))
    #expect(release(from: Data(#"{"build":3,"date":0}"#.utf8)) == nil)
    let number = "0.\(String(repeating: "0", count: 115))9007199254740993e131"
    #expect(release(from: Data(#"{"build":\#(number),\#(date)}"#.utf8)) == nil)
  }

  @Test func aStoryThatItsTypeRefusesIsToldWithItsPlaceAndItsWords() throws {
    func stories(_ json: String) throws(OneRPCMisfit) -> [Story] {
      try OneRPCWire.read([Story].self, from: Data(json.utf8), nameOfTheWhole: "the stories")
    }
    let good = #"{"tag":"a","text":{"en":"b"}}"#
    #expect(try stories("[\(good)]").map(\.text) == [["en": "b"]])
    let marks = String(repeating: "\u{301}", count: 31)
    for (bad, why) in [
      (#"{"tag":"a","text":{"de":"b"}}"#, "the stories: [1]: has no text in en"),
      (
        #"{"tag":"\#(marks)","text":{"en":"b"}}"#,
        "the stories: [1].tag: more than 30 combining marks in a row"
      ),
    ] {
      let misfit = #expect(throws: OneRPCMisfit.self) { try stories("[\(good),\(bad)]") }
      #expect(misfit?.description == why)
    }
  }

  @Test func aHeaderOfTooManyMarksIsRefusedBeforeItIsLookedUp() throws {
    let limits = ["app": 3]
    #expect(try limited(client: "app", settings: "{}", limits: limits).0 == 3)
    #expect(try limited(client: "b", settings: "{}", limits: limits).0 == 10)
    let marks = "a" + String(repeating: "\u{301}", count: 31)
    #expect(throws: (any Error).self) {
      try limited(client: marks, settings: "{}", limits: limits)
    }
    #expect(throws: (any Error).self) {
      try limited(client: "app", settings: "{\"\(marks)\":1}", limits: limits)
    }
  }
}
