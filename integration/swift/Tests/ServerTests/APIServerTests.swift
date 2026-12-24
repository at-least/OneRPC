import App
import AppServer
import Foundation
import Testing

private let oneAttachment =
  "expected an object with one of the keys (link, photo, shelves, in, init, val, hashValue, serializer, descriptor, value, encode)"

private let noNumber = "expected a number JSON can hold, found NaN or an infinity"

private func errorBody(_ code: String, message: String = "") -> API.ErrorBody {
  API.ErrorBody(code: code, message: message, retryAfter: 0)
}

private func shelf(name: String, weight: Double = 0) -> API.Shelf {
  API.Shelf(
    name: name, notes: [], top: nil, weight: weight, rating: nil, heights: [], rows: [], slots: [],
    labels: nil, opened: nil, aliases: nil)
}

private func note(id: String) -> API.Note {
  API.Note(
    id: id, body: "", pinned: false, tags: [], length: 0, revision: 0, limit: nil, edits: [],
    title: nil, locked: nil, flags: [], words: 0, views: nil, marks: [], due: nil)
}

private func shelves(_ shelves: [API.Shelf], urlPath: String) -> API.ListShelves.Output {
  API.ListShelves.Output(
    shelves: shelves, urlPath: urlPath, marker: API.Extra(), lastMarker: nil, markers: [])
}

private enum Log {
  @TaskLocal static var caller: String?
}

private enum Failure: OneRPCFailure, Equatable {
  case notSignedIn
  case shelfIsFull
  case ofStatus(Int)
  case holdsNoNumber

  var status: Int {
    switch self {
    case .notSignedIn: 401
    case .shelfIsFull, .holdsNoNumber: 409
    case .ofStatus(let status): status
    }
  }

  var body: API.ErrorBody {
    switch self {
    case .notSignedIn: errorBody("notSignedIn")
    case .shelfIsFull: errorBody("shelfIsFull", message: "take a note out first")
    case .ofStatus: errorBody("ofStatus")
    case .holdsNoNumber: API.ErrorBody(code: "holdsNoNumber", message: "", retryAfter: .nan)
    }
  }

  static func body(of unanswered: OneRPCUnanswered) -> API.ErrorBody {
    switch unanswered {
    // by bytes: == takes the square of the length of a path that is one run of marks
    case .noSuchMethod(let path) where path.utf8.elementsEqual("/v1/HoldsNoNumber".utf8):
      API.ErrorBody(code: "", message: "", retryAfter: .infinity)
    case .noSuchMethod(let path): errorBody("noSuchMethod", message: path)
    case .wrongVerb(let method, let allowed):
      errorBody("wrongVerb", message: "\(method) is sent as a \(allowed.rawValue)")
    case .unreadableInput(let method, let why):
      errorBody(
        "unreadableInput",
        message: why.problem.isEmpty ? "" : method + (Log.caller.map { ", logged for " + $0 } ?? "")
      )
    case .unwritableOutput(let method, let why):
      errorBody("unwritableOutput", message: why.problem.isEmpty ? "" : method)
    }
  }
}

private struct SignedOut: OneRPCSignedOutHandler {
  func listShelves() async throws(Failure) -> API.ListShelves.Output {
    shelves([], urlPath: "shelves")
  }

  func putDraft(_ input: API.PutDraft.Input) async throws(Failure) -> API.PutDraft.Output {
    var drafts = shelf(name: "draft of " + input.note.id)
    if input.note.origin != nil { drafts.top = input.note }
    return API.PutDraft.Output(shelf: drafts)
  }

  func ping() async throws(Failure) {}

  func wake() async throws(Failure) {}

  func countShelves() async throws(Failure) -> API.CountShelves.Output {
    API.CountShelves.Output(count: 2)
  }

  func `is`(_ input: API.Is.Input) async throws(Failure) {}
}

private actor Reached {
  var count = 0

  func add() { count += 1 }
}

private struct SignedIn: OneRPCSignedInHandler {
  let reached = Reached()
  var since = Date(timeIntervalSince1970: 1.5)

  func putNote(_ input: API.PutNote.Input, as identity: String) async throws(Failure)
    -> API.PutNote.Output
  {
    await reached.add()
    switch input.shelf {
    case "full": throw .shelfIsFull
    case "holds no number": throw .holdsNoNumber
    case "weighs no number": return API.PutNote.Output(shelf: shelf(name: "", weight: .nan))
    case "logged": return API.PutNote.Output(shelf: shelf(name: Log.caller ?? "nobody"))
    case let shelf where shelf.hasPrefix("fails with "):
      throw .ofStatus(Int(shelf.dropFirst("fails with ".count)) ?? 0)
    default: return API.PutNote.Output(shelf: shelf(name: identity + "'s " + input.note.id))
    }
  }

  func dropNote(_ input: API.DropNote.Input, as identity: String) async throws(Failure) {
    if input.id == "the shelf's last" { throw .shelfIsFull }
  }

  func whoAmI(as identity: String) async throws(Failure) -> API.WhoAmI.Output {
    API.WhoAmI.Output(name: identity, since: since)
  }

  func keep(as identity: String) async throws(Failure) {}
  func kEEP(as identity: String) async throws(Failure) {}

  func pOST(_ input: API.POST.Input, as identity: String) async throws(Failure) -> API.POST.Output {
    API.POST.Output(got: [input.get])
  }
}

private func answered(
  to request: OneRPCRequest, identity: String? = "ann", signedIn: SignedIn = SignedIn()
) async -> OneRPCAnswer<Failure> {
  await oneRPCAnswer(
    verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
    signedOut: SignedOut(), signedIn: signedIn
  ) {
    call throws(Failure) in
    guard let identity else { throw .notSignedIn }
    return await call(identity)
  }
}

/// The answer to a request no client function sends, with nobody signed in.
private func answered(verb: String, path: String, body: Data = Data()) async -> OneRPCAnswer<
  Failure
> {
  await oneRPCAnswer(
    verb: verb, path: path, body: body, signedOut: SignedOut(), signedIn: SignedIn()
  ) { call throws(Failure) in throw .notSignedIn }
}

/// What a server logs a request with: its answer, and who called, which the closure alone learns.
private func logged(_ request: OneRPCRequest, identity: String? = "ann") async
  -> (answer: OneRPCAnswer<Failure>, caller: String?)
{
  var caller: String?
  let answer = await oneRPCAnswer(
    verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
    signedOut: SignedOut(), signedIn: SignedIn()
  ) {
    call throws(Failure) in
    guard let identity else { throw .notSignedIn }
    caller = identity
    return await Log.$caller.withValue(identity) { await call(identity) }
  }
  return (answer, caller)
}

private func answerToPutNote(onShelf shelf: String) async -> OneRPCAnswer<Failure> {
  await answered(to: .post(name: "PutNote", body: note(onShelf: shelf)))
}

private func text(_ response: OneRPCResponse) -> String {
  String(decoding: response.body, as: UTF8.self)
}

private func refused(_ code: String, message: String = "") -> String {
  #"{"code":"\#(code)","message":"\#(message)","retryAfter":0}"#
}

private struct Loopback: OneRPCSignedOutTransport, OneRPCSignedInTransport {
  typealias Failure = Never

  func send(_ request: OneRPCRequest) async -> OneRPCResponse {
    await answered(to: request).response
  }
}

private final class Session {
  var asked = 0
}

private actor Router {
  private let session = Session()

  /// The closure reads what the actor alone holds, and nothing here is Sendable.
  func answer(to request: OneRPCRequest) async -> (answer: OneRPCAnswer<Failure>, asked: Int) {
    let answer = await oneRPCAnswer(
      verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
      signedOut: SignedOut(), signedIn: SignedIn()
    ) {
      call throws(Failure) in
      session.asked += 1
      return await call("ann")
    }
    return (answer, session.asked)
  }
}

/// An actor that has another turn waiting while it answers a request.
private actor Waited {
  private var hadAnotherTurn = false

  func answerWithATurnWaiting(to request: OneRPCRequest) async -> (
    answer: OneRPCAnswer<Failure>, hadAnotherTurn: Bool
  ) {
    hadAnotherTurn = false
    let turn = Task { hadAnotherTurn = true }
    let answer = await oneRPCAnswer(
      verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
      signedOut: SignedOut(), signedIn: SignedIn()
    ) { call throws(Failure) in await call("ann") }
    let hadIt = hadAnotherTurn
    await turn.value
    return (answer, hadIt)
  }
}

/// A note's JSON: each key it is not read without, and those given.
private func noteJSON(_ given: [String: String] = [:]) -> String {
  let least = [
    "id": #""n1""#, "body": #""""#, "pinned": "false", "tags": "[]", "length": "0",
    "revision": "0", "edits": "[]", "flags": "[]", "words": "0", "marks": "[]",
  ]
  return object(least.merging(given) { $1 })
}

private func object(_ fields: [String: String]) -> String {
  "{" + fields.map { "\"\($0.key)\":\($0.value)" }.joined(separator: ",") + "}"
}

/// The JSON of a PutNote's input and of a PutDraft's, each of which skips the other's key.
private func input(note: String = noteJSON(), shelf: String = #""inbox""#) -> String {
  object(["note": note, "shelf": shelf, "weight": "0"])
}

private let note = Data(input().utf8)

private func note(onShelf shelf: String) -> Data {
  Data(input(shelf: "\"\(shelf)\"").utf8)
}

struct APIServerTests {
  @Test func eachClientFunctionIsAnsweredByItsHandler() async throws {
    let client = Loopback()
    let input = API.PutNote.Input(note: note(id: "n1"), shelf: "")
    #expect(try await client.putNote(input).shelf.name == "ann's n1")
    let draft = API.PutDraft.Input(note: note(id: "n1"), weight: 0)
    #expect(try await client.putDraft(draft).shelf.name == "draft of n1")
    try await client.ping()
    try await client.wake()
    #expect(try await client.countShelves().count == 2)
    try await client.is(API.Is.Input(default: "d", val: "v", class: "c"))
    try await client.dropNote(API.DropNote.Input(id: "n1"))
    try await client.keep()
    try await client.kEEP()
    let get = API.GET(path: "notes")
    #expect(try await client.pOST(API.POST.Input(get: get)).got == [get])
    #expect(
      try await client.whoAmI()
        == API.WhoAmI.Output(name: "ann", since: Date(timeIntervalSince1970: 1.5)))
    #expect(try await client.listShelves().urlPath == "shelves")
    let full = errorBody("shelfIsFull", message: "take a note out first")
    await #expect(
      throws: OneRPCCallError<Never>.refused(method: "PutNote", status: 409, error: full)
    ) {
      try await client.putNote(API.PutNote.Input(note: note(id: "n1"), shelf: "full"))
    }
    await #expect(
      throws: OneRPCCallError<Never>.refused(method: "DropNote", status: 409, error: full)
    ) {
      try await client.dropNote(API.DropNote.Input(id: "the shelf's last"))
    }
  }

  @Test func aSignedInMethodIsAnsweredByItsHandlerWithWhoCalls() async throws {
    let answer = await answered(to: .post(name: "PutNote", body: note))
    #expect(answer.response.status == 200)
    #expect(
      try JSONDecoder().decode(API.PutNote.Output.self, from: answer.response.body).shelf.name
        == "ann's n1")
    #expect(answer.outcome == .output(method: "PutNote"))
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test func aSignedInMethodIsAnsweredWhatTheClosureThrowsBeforeItsInputIsRead() async {
    let answer = await answered(
      to: .post(name: "PutNote", body: Data("no JSON".utf8)), identity: nil)
    #expect(answer.response.status == 401)
    #expect(text(answer.response) == refused("notSignedIn"))
    #expect(answer.outcome == .failed(method: "PutNote", .notSignedIn))
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test func aClosureThatThrowsReachesNoHandler() async {
    let signedIn = SignedIn()
    let request = OneRPCRequest.post(name: "PutNote", body: note)
    let refused = await answered(to: request, identity: nil, signedIn: signedIn)
    #expect(refused.outcome == .failed(method: "PutNote", .notSignedIn))
    #expect(await signedIn.reached.count == 0)
    _ = await answered(to: request, signedIn: signedIn)
    #expect(await signedIn.reached.count == 1)
  }

  @Test func aTaskLocalSetInTheClosureIsSeenByTheHandlerAndWhileTheInputIsRefused() async throws {
    let handled = await logged(
      .post(name: "PutNote", body: note(onShelf: "logged")))
    #expect(
      try JSONDecoder().decode(API.PutNote.Output.self, from: handled.answer.response.body).shelf
        .name == "ann")
    let unread = await logged(.post(name: "PutNote", body: Data("no JSON".utf8)))
    #expect(
      text(unread.answer.response)
        == refused("unreadableInput", message: "PutNote, logged for ann"))
  }

  /// What the closure sets around call holds until the answer is whole: the output is written there too.
  @Test(arguments: [
    (note(onShelf: "inbox"), 200), (Data("no JSON".utf8), 400), (note(onShelf: "full"), 409),
    (note(onShelf: "weighs no number"), 500),
  ])
  func whatCallGivesTheClosureIsTheAnswer(body: Data, status: Int) async {
    var given: OneRPCAnswer<Failure>?
    let answer = await oneRPCAnswer(
      verb: "POST", path: "/v1/PutNote", body: body, signedOut: SignedOut(), signedIn: SignedIn()
    ) {
      call throws(Failure) in
      let whole = await call("ann")
      given = whole
      return whole
    }
    #expect(answer.response.status == status)
    #expect(given == answer)
  }

  @Test func aSignedInMethodsOutputJSONCannotHoldIsAnswered500() async {
    let answer = await answerToPutNote(onShelf: "weighs no number")
    #expect(answer.response.status == 500)
    #expect(text(answer.response) == refused("unwritableOutput", message: "PutNote"))
    let why = OneRPCMisfit(place: "shelf.weight", problem: noNumber)
    #expect(answer.outcome == .unanswered(.unwritableOutput(method: "PutNote", why: why)))
    #expect(answer.unwritableErrorBody == nil)
  }

  /// oneRPCAnswer suspends for a handler and for the closure alone. A request that reaches neither is answered before the
  /// caller's actor runs anything else, so what the actor holds is after the call as it was before it.
  @Test(arguments: [
    (OneRPCRequest.post(name: "PutDraft", body: Data("no JSON".utf8)), 400),
    (.get(name: "PutDraft"), 405), (.get(name: "PutNote"), 405),
    (.post(name: "ListShelves", body: Data()), 405), (.get(name: "NoMethod"), 404),
  ])
  func aRequestThatReachesNoHandlerAndNoClosureIsAnsweredInOneTurnOfTheCallersActor(
    request: OneRPCRequest, status: Int
  ) async {
    let (answer, hadAnotherTurn) = await Waited().answerWithATurnWaiting(to: request)
    #expect(answer.response.status == status)
    #expect(!hadAnotherTurn)
  }

  /// A handler of the caller's own global actor is reached, and its output written, with no other turn between.
  @Test(arguments: [
    (OneRPCRequest.get(name: "ListShelves"), 200), (.post(name: "PutDraft", body: note), 500),
    (.post(name: "Ping", body: Data("{}".utf8)), 200), (.get(name: "Wake"), 200),
    (.post(name: "CountShelves", body: Data("{}".utf8)), 200),
    (.post(name: "Is", body: Data(#"{"default":"d","val":"v","class":"c"}"#.utf8)), 409),
  ])
  @Desk func aSignedOutHandlerOfTheCallersActorIsAnsweredInOneTurnOfIt(
    request: OneRPCRequest, status: Int
  ) async {
    let turns = Turns()
    let turn = Task { turns.others += 1 }
    let answer = await oneRPCAnswer(
      verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
      signedOut: AtTheDesk(), signedIn: SignedIn()
    ) { call throws(Failure) in await call("ann") }
    #expect(answer.response.status == status, "\(text(answer.response))")
    #expect(turns.others == 0)
    await turn.value
  }

  @Test func whoCallsIsKnownAfterTheAnswerForEachSignedInCallAndNoOther() async {
    let handled = await logged(.post(name: "PutNote", body: note))
    #expect(handled.answer.outcome == .output(method: "PutNote"))
    #expect(handled.caller == "ann")
    let unread = await logged(.post(name: "PutNote", body: Data("no JSON".utf8)))
    #expect(unread.answer.response.status == 400)
    #expect(unread.caller == "ann")
    let notSignedIn = await logged(.post(name: "PutNote", body: note), identity: nil)
    #expect(notSignedIn.answer.outcome == .failed(method: "PutNote", .notSignedIn))
    #expect(notSignedIn.caller == nil)
    let signedOut = await logged(.post(name: "PutDraft", body: note))
    #expect(signedOut.answer.outcome == .output(method: "PutDraft"))
    #expect(signedOut.caller == nil)
    let unanswered = await logged(.get(name: "PutNote"))
    #expect(
      unanswered.answer.outcome == .unanswered(.wrongVerb(method: "PutNote", allowed: .post)))
    #expect(unanswered.caller == nil)
  }

  @Test func aSignedOutMethodIsAnsweredWithoutTheClosure() async throws {
    let post = await answered(to: .post(name: "PutDraft", body: note), identity: nil)
    #expect(post.response.status == 200)
    #expect(
      try JSONDecoder().decode(API.PutDraft.Output.self, from: post.response.body).shelf.name
        == "draft of n1")
    #expect(post.outcome == .output(method: "PutDraft"))
    let get = await answered(to: .get(name: "ListShelves"), identity: nil)
    #expect(get.response.status == 200)
    #expect(
      try JSONDecoder().decode(API.ListShelves.Output.self, from: get.response.body).urlPath
        == "shelves")
    #expect(get.outcome == .output(method: "ListShelves"))
  }

  @Test func aValueTheServerDoesNotKnowReachesTheHandlerAndIsWrittenAsItCame() async throws {
    let origin = #"{"app":"slate","others":[],"reason":{"word":"in"}}"#
    let body = input(note: noteJSON(["origin": origin]))
    let answer = await answered(to: .post(name: "PutDraft", body: Data(body.utf8)), identity: nil)
    #expect(answer.outcome == .output(method: "PutDraft"))
    #expect(text(answer.response).contains(#""app":"slate""#))
  }

  @Test(arguments: [
    ("no JSON", "the body: not JSON, or a number its field cannot hold"),
    ("", "the body: empty, where a JSON object goes"),
    (
      input(note: noteJSON(["words": "1.5"])),
      "the body: not JSON, or a number its field cannot hold"
    ),
    ("[]", "the body: expected an object, found an array"),
    (input(note: "7"), "note: expected an object, found a number"),
    (
      input(note: noteJSON(["marks": #"[1,"two"]"#])),
      "note.marks[1]: expected a whole number from -2^63 to 2^63 - 1, found a string"
    ),
    (
      input(note: noteJSON(["tags": #"["a",null]"#])), "note.tags[1]: expected a string, found null"
    ),
    (
      input(note: noteJSON(["origin": #"{"app":7}"#])),
      "note.origin.app: expected a string, found a number"
    ),
    (
      input(note: noteJSON(["origin": #"{"app":"notes","others":[null]}"#])),
      "note.origin.others[0]: expected a string, found null"
    ),
    (input(note: noteJSON(["origin": "{}"])), "note.origin.app: missing"),
  ])
  func aBodyThatIsNotTheInputIsAnswered400WithItsPlaceAndReachesNoHandler(
    body: String, why expected: String
  ) async {
    let answer = await answered(to: .post(name: "PutNote", body: Data(body.utf8)))
    #expect(answer.response.status == 400)
    #expect(text(answer.response) == refused("unreadableInput", message: "PutNote"))
    guard case .unanswered(.unreadableInput(method: "PutNote", let why)) = answer.outcome else {
      Issue.record("the outcome is \(answer.outcome)")
      return
    }
    #expect(why.description == expected)
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test(arguments: [
    ("{}", OneRPCMisfit(place: "attachment", problem: "\(oneAttachment), found none of them")),
    (
      #"{"slate":{"url":"u"}}"#,
      OneRPCMisfit(place: "attachment", problem: "\(oneAttachment), found none of them")
    ),
    (
      #"{"link":{"url":"u"},"photo":{"width":1}}"#,
      OneRPCMisfit(place: "attachment", problem: "\(oneAttachment), found more than one of them")
    ),
    (#"{"link":{}}"#, OneRPCMisfit(place: "attachment.link.url", problem: "missing")),
  ])
  func anEnumOfStructsWithNotOneCaseIsAnswered400WithItsPlace(
    attachment: String, why: OneRPCMisfit
  ) async {
    let body = #"{"note":\#(noteJSON([:])),"weight":0,"attachment":\#(attachment)}"#
    let answer = await answered(to: .post(name: "PutDraft", body: Data(body.utf8)))
    #expect(answer.response.status == 400)
    #expect(answer.outcome == .unanswered(.unreadableInput(method: "PutDraft", why: why)))
  }

  /// A server names the field in its error body from place, with no reading of the text.
  @Test(arguments: [
    (input(note: noteJSON(["due": "253402300800000"])), "note.due"),
    (input(note: noteJSON(["tags": #"["a",7]"#])), "note.tags[1]"),
    (input(note: noteJSON(["origin": "{}"])), "note.origin.app"),
    ("[]", nil), ("null", nil), ("no JSON", nil), (input(note: noteJSON(["words": "1.5"])), nil),
  ])
  func anUnreadableInputGivesItsFieldAloneAndNilWhereNoneIsKnown(
    body: String, place: String?
  ) async {
    let answer = await answered(to: .post(name: "PutNote", body: Data(body.utf8)))
    guard case .unanswered(.unreadableInput(_, let why)) = answer.outcome else {
      Issue.record("the outcome is \(answer.outcome)")
      return
    }
    #expect(why.place == place)
  }

  @Test(arguments: [
    ("{}", OneRPCMisfit(place: "id", problem: "missing")),
    (#"{"id":null}"#, OneRPCMisfit(place: "id", problem: "expected a string, found null")),
  ])
  func anInputWithoutAFieldThatIsNotOptionalIsAnswered400(body: String, why: OneRPCMisfit) async {
    let answer = await answered(to: .post(name: "DropNote", body: Data(body.utf8)))
    #expect(answer.response.status == 400)
    #expect(answer.outcome == .unanswered(.unreadableInput(method: "DropNote", why: why)))
  }

  @Test(arguments: [
    ("{}", true), (#"{"id":"n1"}"#, true), ("[]", false), ("7", false), ("no JSON", false),
    ("", false),
  ])
  func aMethodWithNoInputReadsAJSONObjectAndAnswers400ToAnotherBody(body: String, isRead: Bool)
    async
  {
    let ping = await answered(to: .post(name: "Ping", body: Data(body.utf8)))
    let whoAmI = await answered(to: .post(name: "WhoAmI", body: Data(body.utf8)))
    let count = await answered(to: .post(name: "CountShelves", body: Data(body.utf8)))
    guard isRead else {
      for (method, answer) in [("Ping", ping), ("WhoAmI", whoAmI), ("CountShelves", count)] {
        #expect(answer.response.status == 400)
        #expect(text(answer.response) == refused("unreadableInput", message: method))
        guard case .unanswered(.unreadableInput(method: method, _)) = answer.outcome else {
          Issue.record("the outcome is \(answer.outcome)")
          continue
        }
      }
      return
    }
    #expect(ping.response == OneRPCResponse(status: 200, body: Data("{}".utf8)))
    #expect(ping.outcome == .output(method: "Ping"))
    #expect(
      whoAmI.response
        == OneRPCResponse(status: 200, body: Data(#"{"name":"ann","since":1500}"#.utf8)))
    #expect(whoAmI.outcome == .output(method: "WhoAmI"))
    #expect(count.response == OneRPCResponse(status: 200, body: Data(#"{"count":2}"#.utf8)))
    #expect(count.outcome == .output(method: "CountShelves"))
  }

  @Test func aMethodWithNoOutputIsAnswered200AndAnEmptyObjectFromItsHandler() async {
    let dropped = await answered(to: .post(name: "DropNote", body: Data(#"{"id":"n1"}"#.utf8)))
    #expect(dropped.response == OneRPCResponse(status: 200, body: Data("{}".utf8)))
    #expect(dropped.outcome == .output(method: "DropNote"))
    let last = Data(#"{"id":"the shelf's last"}"#.utf8)
    let kept = await answered(to: .post(name: "DropNote", body: last))
    #expect(kept.response.status == 409)
    #expect(kept.outcome == .failed(method: "DropNote", .shelfIsFull))
    let unasked = await answered(to: .post(name: "DropNote", body: last), identity: nil)
    #expect(unasked.outcome == .failed(method: "DropNote", .notSignedIn))
    let woken = await answered(to: .get(name: "Wake"), identity: nil)
    #expect(woken.response == OneRPCResponse(status: 200, body: Data("{}".utf8)))
    #expect(woken.outcome == .output(method: "Wake"))
  }

  @Test func aMethodSentWithTheOtherVerbIsAnswered405WhoeverCalls() async {
    for name in ["PutNote", "PutDraft", "CountShelves"] {
      let answer = await answered(to: .get(name: name), identity: nil)
      #expect(answer.response.status == 405)
      #expect(text(answer.response) == refused("wrongVerb", message: "\(name) is sent as a POST"))
      #expect(answer.outcome == .unanswered(.wrongVerb(method: name, allowed: .post)))
    }
    for name in ["ListShelves", "Wake"] {
      let answer = await answered(to: .post(name: name, body: Data()))
      #expect(answer.response.status == 405)
      #expect(text(answer.response) == refused("wrongVerb", message: "\(name) is sent as a GET"))
      #expect(answer.outcome == .unanswered(.wrongVerb(method: name, allowed: .get)))
    }
  }

  /// An HTTP server hands over any verb, and one in other letters is another verb.
  @Test(arguments: ["HEAD", "OPTIONS", "PUT", "get", "post", ""])
  func aVerbThatIsNeitherGETNorPOSTIsAnswered405(verb: String) async {
    for (name, allowed) in [("ListShelves", OneRPCVerb.get), ("PutNote", .post)] {
      let answer = await answered(verb: verb, path: "/v1/" + name)
      #expect(answer.response.status == 405)
      #expect(answer.outcome == .unanswered(.wrongVerb(method: name, allowed: allowed)))
      #expect(answer.allowedVerb == allowed)
    }
  }

  @Test func onlyA405HasAnAllowedVerb() async {
    #expect(await answered(to: .get(name: "ListShelves")).allowedVerb == nil)
    #expect(await answered(to: .get(name: "NoMethod")).allowedVerb == nil)
    #expect(await answerToPutNote(onShelf: "full").allowedVerb == nil)
  }

  @Test func aGETsBodyIsNotRead() async {
    for name in ["ListShelves", "Wake"] {
      let answer = await answered(verb: "GET", path: "/v1/" + name, body: Data("no JSON".utf8))
      #expect(answer.response.status == 200)
    }
  }

  /// Each with a verb no method has too: a path that is no method's has no verb to allow.
  @Test(arguments: [
    "/v1/putNote", "/v1/PUTNOTE", "/v1/PutNotes", "/v1/", "/v1", "/", "", "/v1/v1/PutNote",
    "/v1//PutNote", "/v1/PutNote/", "/v1/Put%4Eote", "/v1/PutNote\u{0}", "/v1/PutNote?a=b",
    "/PutNote", "PutNote", "v1/PutNote", "/v1PutNote", "/v2/PutNote", "/V1/PutNote", "//v1/PutNote",
    // the first is equal to Keep's path in Swift, by the Kelvin sign for K
    "/v1/\u{212A}eep", "/v1/\u{302}Keep", "/v1/Keep\u{302}",
  ])
  func aPathThatIsNoMethodsIsAnswered404WhoeverCalls(path: String) async {
    for verb in ["POST", "GET", "HEAD"] {
      let answer = await answered(verb: verb, path: path, body: note)
      #expect(answer.response.status == 404)
      let written = path.replacing("\u{0}", with: #"\u0000"#)
      #expect(text(answer.response) == refused("noSuchMethod", message: written))
      #expect(answer.outcome == .unanswered(.noSuchMethod(path: path)))
    }
  }

  @Test func aHandlersFailureIsAnsweredWithItsStatusAndItsBodyItsKeysSorted() async {
    let answer = await answerToPutNote(onShelf: "full")
    #expect(answer.response.status == 409)
    #expect(text(answer.response) == refused("shelfIsFull", message: "take a note out first"))
    #expect(answer.outcome == .failed(method: "PutNote", .shelfIsFull))
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test(arguments: [
    OneRPCRequest.get(name: "ListShelves"), .post(name: "PutDraft", body: note),
    .post(name: "Ping", body: Data("{}".utf8)), .get(name: "Wake"),
    .post(name: "CountShelves", body: Data("{}".utf8)),
    .post(name: "Is", body: Data(#"{"default":"d","val":"v","class":"c"}"#.utf8)),
  ])
  func aSignedOutHandlersFailureIsAnsweredWithItsStatusAndItsBody(request: OneRPCRequest) async {
    let answer = await oneRPCAnswer(
      verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
      signedOut: Full(), signedIn: SignedIn()
    ) { call throws(Failure) in throw .notSignedIn }
    #expect(answer.response.status == 409)
    #expect(text(answer.response) == refused("shelfIsFull", message: "take a note out first"))
    #expect(answer.outcome == .failed(method: request.name, .shelfIsFull))
    #expect(answer.unwritableErrorBody == nil)
  }

  /// A 200 is an output's alone. HTTP gives a 1xx, a 204, a 205 and a 304 no body, so the error body would be lost and the
  /// app be told of an unreadable answer. The others are no status.
  @Test(arguments: [200, 100, 101, 199, 204, 205, 304, .min, -1, 0, 99, 600, .max])
  func aFailureOfAStatusThatHasNoErrorBodyIsAnswered500WithItsBody(status: Int) async {
    let answer = await answerToPutNote(onShelf: "fails with \(status)")
    #expect(answer.response.status == 500)
    #expect(text(answer.response) == refused("ofStatus"))
    #expect(answer.outcome == .failed(method: "PutNote", .ofStatus(status)))
    #expect(answer.unwritableErrorBody == nil)
    #expect(Failure.ofStatus(status).response == answer.response)
  }

  @Test(arguments: [201, 203, 206, 300, 303, 305, 400, 499, 500, 503, 599])
  func aFailureOfAnotherStatusIsAnsweredWithIt(status: Int) async {
    let answer = await answerToPutNote(onShelf: "fails with \(status)")
    #expect(answer.response.status == status)
    #expect(text(answer.response) == refused("ofStatus"))
  }

  @Test func anErrorBodyJSONCannotHoldIsAnswered500WithAnEmptyObject() async throws {
    let answer = await answerToPutNote(onShelf: "holds no number")
    #expect(answer.response == OneRPCResponse(status: 500, body: Data("{}".utf8)))
    #expect(answer.outcome == .failed(method: "PutNote", .holdsNoNumber))
    #expect(
      answer.unwritableErrorBody
        == OneRPCMisfit(place: "retryAfter", problem: noNumber))
  }

  @Test func aFailuresResponseIsTheOneItIsAnsweredWithWhenThrown() {
    let full = Failure.shelfIsFull.response
    #expect(full.status == 409)
    #expect(text(full) == refused("shelfIsFull", message: "take a note out first"))
    #expect(
      Failure.holdsNoNumber.response == OneRPCResponse(status: 500, body: Data("{}".utf8)))
  }

  @Test func anActorCallsItWithAClosureThatReadsTheActorsOwnState() async throws {
    let (answer, asked) = await Router().answer(to: .post(name: "PutNote", body: note))
    #expect(
      try JSONDecoder().decode(API.PutNote.Output.self, from: answer.response.body).shelf.name
        == "ann's n1")
    #expect(asked == 1)
  }

  @Test func theOutputIsWrittenWithItsKeysSortedSoItsBytesAreTheSameEachTime() async {
    let answer = await answered(to: .post(name: "PutDraft", body: note), identity: nil)
    let want =
      #"{"shelf":{"heights":[],"name":"draft of n1","notes":[],"rows":[],"slots":[],"weight":0}}"#
    #expect(text(answer.response) == want)
  }

  /// A server's router names a method's route by it.
  @Test func eachMethodGivesThePathItsRequestHas() {
    #expect(API.PutNote.path == "v1/PutNote")
    #expect(API.PutNote.path == OneRPCRequest.post(name: "PutNote", body: Data()).path)
    #expect(API.ListShelves.path == OneRPCRequest.get(name: "ListShelves").path)
    #expect(API.Ping.path == "v1/Ping")
  }

  @Test func theOutputIsWrittenWithASlashAsItIs() async {
    let answer = await answered(to: .post(name: "WhoAmI", body: Data("{}".utf8)), identity: "a/b")
    #expect(text(answer.response) == #"{"name":"a/b","since":1500}"#)
  }

  @Test func anOutputJSONCannotHoldIsAnswered500() async {
    let answer = await oneRPCAnswer(
      verb: "GET", path: "/v1/ListShelves", body: Data(), signedOut: NoNumber(),
      signedIn: SignedIn()
    ) { call throws(Failure) in await call("ann") }
    #expect(answer.response.status == 500)
    #expect(text(answer.response) == refused("unwritableOutput", message: "ListShelves"))
    guard case .unanswered(.unwritableOutput(method: "ListShelves", let why)) = answer.outcome
    else {
      Issue.record("the outcome is \(answer.outcome)")
      return
    }
    #expect(why.description == "shelves[0].weight: \(noNumber)")
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test(arguments: [-377_705_116_800.001, 253_402_300_800, .infinity, -.infinity, .nan, 1e300])
  func anOutputWithATimeOutsideTheYearsIsAnswered500WithItsField(seconds: Double) async {
    let answer = await answered(
      to: .post(name: "WhoAmI", body: Data("{}".utf8)),
      signedIn: SignedIn(since: Date(timeIntervalSince1970: seconds)))
    #expect(answer.response.status == 500)
    #expect(text(answer.response) == refused("unwritableOutput", message: "WhoAmI"))
    let why = OneRPCMisfit(place: "since", problem: "a time outside the years -9999 to 9999")
    #expect(answer.outcome == .unanswered(.unwritableOutput(method: "WhoAmI", why: why)))
  }

  @Test func anUnansweredRequestsErrorBodyJSONCannotHoldIsAnswered500AndSaysWhichRequest() async {
    let answer = await answered(to: .get(name: "HoldsNoNumber"))
    #expect(answer.response == OneRPCResponse(status: 500, body: Data("{}".utf8)))
    #expect(answer.outcome == .unanswered(.noSuchMethod(path: "/v1/HoldsNoNumber")))
    #expect(
      answer.unwritableErrorBody
        == OneRPCMisfit(place: "retryAfter", problem: noNumber))
  }

  @Test func anInputWithALeadingByteOrderMarkIsRead() async {
    let answer = await answered(to: .post(name: "Ping", body: Data("\u{FEFF}{}".utf8)))
    #expect(answer.outcome == .output(method: "Ping"))
  }

  /// The worst found: its decoding takes the square of its size where it is not refused before.
  @Test(arguments: [
    ("itself", problemOfAKeyOfTooManyMarks), ("escapes", problemOfAKeyOfTooManyMarks),
    ("UTF-16", notJSONProblem),
  ])
  func aBodyWhoseKeyIsALongRunOfMarksIsAnswered400InATimeThatGrowsWithItsSizeAlone(
    written: String, problem: String
  ) async throws {
    let run = worstRun(of: 500_000)
    func body(_ key: String) -> String {
      #"{"default":"d","val":"v","class":"c","secret\#(key)":1}"#
    }
    let sent =
      switch written {
      case "escapes": Data(body(escaped(run)).utf8)
      case "UTF-16": try #require(body(run).data(using: .utf16LittleEndian))
      default: Data(body(run).utf8)
      }
    #expect(sent.count > 900_000)
    let (answer, time) = try await timed { await answered(to: .post(name: "Is", body: sent)) }
    #expect(time < bound)
    #expect(answer.response.status == 400)
    let why = OneRPCMisfit(place: nil, problem: problem)
    #expect(answer.outcome == .unanswered(.unreadableInput(method: "Is", why: why)))
    // neither says anything of the body
    #expect(text(answer.response) == refused("unreadableInput", message: "Is"))
    #expect(why.description == "the body: \(problem)")
  }

  @Test func aKeyOf30MarksIsTakenAndOneOf31IsRefused() async {
    func outcome(key: String) async -> OneRPCAnswer<Failure>.Outcome {
      let body = Data(#"{"id":"n1","\#(key)":{}}"#.utf8)
      return await answered(to: .post(name: "DropNote", body: body)).outcome
    }
    for taken in [marks(30), "a" + marks(30), marks(30) + "a" + marks(30), escaped(marks(30))] {
      #expect(await outcome(key: taken) == .output(method: "DropNote"))
    }
    let why = OneRPCMisfit(place: nil, problem: problemOfAKeyOfTooManyMarks)
    let halves = escaped(marks(16)) + marks(15)
    for refused in [marks(31), "a" + marks(31), marks(31) + "a", escaped(marks(31)), halves] {
      #expect(
        await outcome(key: refused)
          == .unanswered(.unreadableInput(method: "DropNote", why: why)))
    }
  }

  /// A person's own text may hold a long run, and one that looks like a key is none.
  @Test(arguments: [marks(1000), "\":" + marks(1000), "a\":" + marks(40) + "\":", "\\"])
  func aValueOfManyMarksReachesTheHandlerAsItWasSent(id: String) async throws {
    let written = id.replacing("\\", with: #"\\"#).unicodeScalars.map {
      $0 == "\"" ? #"\""# : String($0)
    }.joined()
    let body = Data(input(note: noteJSON(["id": "\"\(written)\""])).utf8)
    let answer = await answered(to: .post(name: "PutDraft", body: body))
    #expect(answer.outcome == .output(method: "PutDraft"))
    let output = try JSONDecoder().decode(API.PutDraft.Output.self, from: answer.response.body)
    #expect(output.shelf.name.utf8.elementsEqual(("draft of " + id).utf8))
  }

  /// A handler compares it with the constants, which costs the square of a long run's length.
  @Test(arguments: ["", "notes", "\u{E9}"])
  func aKnownValueWithALongRunOfMarksIsAnswered400WithItsPlace(before: String) async throws {
    func answer(_ value: String) async -> OneRPCAnswer<Failure> {
      let origin = #"{"app":"slate","others":["\#(value)"],"reason":{"word":"in"}}"#
      let body = Data(input(note: noteJSON(["origin": origin])).utf8)
      return await answered(to: .post(name: "PutDraft", body: body))
    }
    #expect(await answer(before + marks(30)).outcome == .output(method: "PutDraft"))
    let why = OneRPCMisfit(
      place: "note.origin.others[0]", problem: "more than 30 combining marks in a row")
    for long in [marks(31), worstRun(of: 500_000)] {
      let (answer, time) = try await timed { await answer(before + long) }
      #expect(time < bound)
      #expect(answer.outcome == .unanswered(.unreadableInput(method: "PutDraft", why: why)))
    }
  }

  @Test func aVerbAndAPathOfALongRunOfMarksAreRefusedInATimeThatGrowsWithTheirSizeAlone()
    async throws
  {
    let run = worstRun(of: 500_000)
    let (answers, time) = try await timed {
      [
        await answered(verb: run, path: "/v1/PutNote"),
        await answered(verb: "POST" + run, path: "/v1/PutNote"),
        await answered(verb: "POST", path: run), await answered(verb: "POST", path: "/v1/" + run),
        await answered(verb: "POST", path: "/v1/PutNote" + run),
      ]
    }
    #expect(time < bound)
    #expect(answers.map(\.response.status) == [405, 405, 404, 404, 404])
  }

  @Test func aListOf5MBIsReadAndAFaultInItsLastItemIsToldInATimeThatGrowsWithItsSizeAlone()
    async throws
  {
    // a bound of its own: with a copy of what the look has passed made at each item, 1,500,000 items take only six times
    // the other bound, and more items would read too near to it. Here the work takes a tenth of the bound, and that
    // fault more than ten times it
    let (count, listBound) = (2_500_000, Duration.seconds(16))
    func body(last: String) -> Data {
      let marks = String(repeating: "1,", count: count - 1) + last
      return Data(input(note: noteJSON(["marks": "[\(marks)]"])).utf8)
    }
    let (whole, atFault) = (body(last: "1"), body(last: #""two""#))
    let (good, readTime) = try await timed {
      await answered(to: .post(name: "PutDraft", body: whole))
    }
    #expect(good.outcome == .output(method: "PutDraft"))
    #expect(readTime < listBound)
    let (bad, refusedTime) = try await timed {
      await answered(to: .post(name: "PutDraft", body: atFault))
    }
    let why = OneRPCMisfit(
      place: "note.marks[\(count - 1)]",
      problem: "expected a whole number from -2^63 to 2^63 - 1, found a string")
    #expect(bad.outcome == .unanswered(.unreadableInput(method: "PutDraft", why: why)))
    #expect(refusedTime < listBound)
  }

  /// No type names x, so the decoder never sees that its escape is wrong.
  @Test func aBodyWhoseWrongEscapeHidesAKeyIsAnswered400() async {
    let body = Data(#"{"id":"n1","x":"\uABC\","\#(marks(31))":1}"#.utf8)
    let answer = await answered(to: .post(name: "DropNote", body: body))
    #expect(answer.response.status == 400)
    let why = OneRPCMisfit(place: nil, problem: notJSONProblem)
    #expect(answer.outcome == .unanswered(.unreadableInput(method: "DropNote", why: why)))
  }

  /// A time's refusal names the path to it, which is walked for a time that is refused alone: walked for each, it takes
  /// more than ten times the bound here. The body is some 480 levels deep, more than oneRPCAnswer takes, so that the walk
  /// is long: the decoder reads it itself, on a thread with a stack of its own, as one of Swift's concurrency has 512 KB on
  /// macOS, which so deep a body overflows.
  @Test func manyTimesDeepInABodyAreReadInATimeThatGrowsWithItsSizeAlone() async throws {
    func shelf(_ field: String) -> String {
      #"{"name":"","notes":[],"weight":0,"heights":[],"rows":[],"slots":[],\#(field)}"#
    }
    var attachment = #"{"shelves":{"shelves":[\#(shelf(#""opened":0"#))"#
    attachment += String(repeating: "," + shelf(#""opened":0"#), count: 80_000) + "]}}"
    for _ in 1..<120 {
      attachment = #"{"shelves":{"shelves":[\#(shelf(#""attachment":\#(attachment)"#))]}}"#
    }
    let body = Data(object(["note": noteJSON(), "weight": "0", "attachment": attachment]).utf8)
    let time = try await withCheckedThrowingContinuation { reading in
      let thread = Thread {
        reading.resume(
          with: Result {
            let start = try processorTime().spent
            _ = try JSONDecoder().decode(API.PutDraft.Input.self, from: body)
            return try processorTime().spent - start
          })
      }
      thread.stackSize = 8 << 20
      thread.start()
    }
    #expect(time < .seconds(3))
  }
}

private let problemOfAKeyOfTooManyMarks = "a key with more than 30 combining marks in a row"
private let notJSONProblem = "not JSON, or a number its field cannot hold"

/// Of the processor's time: more than ten times what each work takes, alone on the machine, and less than a tenth of what
/// the square of its size takes. Beside tests on every core a work takes up to four times what it takes alone.
private let bound = Duration.seconds(10)

/// What the processor has spent so far on the thread this is called on, and which thread that is. A bound of time is held
/// against it, as a clock on the wall measures how busy the machine is too: beside other work it told ten times and more
/// of what the same test had taken alone. Two readings tell a time only where they are of one thread. The
/// Thread itself is given, as its address alone may be a later thread's once it is gone.
private func processorTime() throws -> (spent: Duration, thread: Thread) {
  var time = timespec()
  try #require(unsafe clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0)
  return (.seconds(time.tv_sec) + .nanoseconds(time.tv_nsec), Thread.current)
}

/// What work gives, and the processor's time it took. oneRPCAnswer waits for nothing here, so it ends on the thread it
/// began on. Work that waits and comes back to its thread is not seen here, and its time would hold what the thread did
/// for others meanwhile: so none that waits is timed.
private func timed<Result>(_ work: () async -> Result) async throws -> (Result, Duration) {
  let start = try processorTime()
  let result = await work()
  let end = try processorTime()
  try #require(
    end.thread === start.thread,
    "the work went on on another thread, so its time is not known; time work that waits for nothing, or run it on a Thread of its own, as manyTimesDeepInABodyAreReadInATimeThatGrowsWithItsSizeAlone does"
  )
  return (result, end.spent - start.spent)
}

/// Marks of two classes by turns, each of which takes two bytes.
private func marks(_ count: Int) -> String {
  String((0..<count).map { $0.isMultiple(of: 2) ? "\u{301}" : "\u{316}" }.joined())
}

/// The run of marks of two bytes each that took the longest of those measured: every class there is, from the last in
/// order to the first.
private func worstRun(of count: Int) -> String {
  var ofClass: [UInt8: Unicode.Scalar] = [:]
  for scalar in ("\u{300}"..."\u{7FF}" as ClosedRange<Unicode.Scalar>).scalars {
    ofClass[scalar.properties.canonicalCombiningClass.rawValue] = scalar
  }
  ofClass[0] = nil
  let descending = ofClass.sorted { $0.key > $1.key }
  return descending.map { String(repeating: String($0.value), count: count / descending.count) }
    .joined()
}

extension ClosedRange<Unicode.Scalar> {
  fileprivate var scalars: [Unicode.Scalar] {
    (lowerBound.value...upperBound.value).compactMap(Unicode.Scalar.init)
  }
}

private func escaped(_ text: String) -> String {
  text.utf16.map { #"\u0"# + String($0, radix: 16) }.joined()
}

private struct NoNumber: OneRPCSignedOutHandler {
  func listShelves() async throws(Failure) -> API.ListShelves.Output {
    shelves([shelf(name: "", weight: .nan)], urlPath: "")
  }

  func putDraft(_ input: API.PutDraft.Input) async throws(Failure) -> API.PutDraft.Output {
    API.PutDraft.Output(shelf: shelf(name: ""))
  }

  func ping() async throws(Failure) {}

  func wake() async throws(Failure) {}

  func countShelves() async throws(Failure) -> API.CountShelves.Output {
    API.CountShelves.Output(count: 0)
  }

  func `is`(_ input: API.Is.Input) async throws(Failure) {}
}

private struct Full: OneRPCSignedOutHandler {
  func listShelves() async throws(Failure) -> API.ListShelves.Output { throw .shelfIsFull }

  func putDraft(_ input: API.PutDraft.Input) async throws(Failure) -> API.PutDraft.Output {
    throw .shelfIsFull
  }

  func ping() async throws(Failure) { throw .shelfIsFull }

  func wake() async throws(Failure) { throw .shelfIsFull }

  func countShelves() async throws(Failure) -> API.CountShelves.Output { throw .shelfIsFull }

  func `is`(_ input: API.Is.Input) async throws(Failure) { throw .shelfIsFull }
}

@globalActor private actor Desk {
  static let shared = Desk()
}

@Desk private final class Turns {
  var others = 0
}

private struct AtTheDesk: OneRPCSignedOutHandler {
  @Desk func listShelves() async throws(Failure) -> API.ListShelves.Output {
    shelves([], urlPath: "")
  }

  @Desk func putDraft(_ input: API.PutDraft.Input) async throws(Failure) -> API.PutDraft.Output {
    API.PutDraft.Output(shelf: shelf(name: "", weight: .nan))
  }

  @Desk func ping() async throws(Failure) {}

  @Desk func wake() async throws(Failure) {}

  @Desk func countShelves() async throws(Failure) -> API.CountShelves.Output {
    API.CountShelves.Output(count: 0)
  }

  @Desk func `is`(_ input: API.Is.Input) async throws(Failure) { throw .shelfIsFull }
}
