import App
import Foundation
import Testing

private struct Offline: Error, Equatable {}

private actor Sent {
  var requests: [OneRPCRequest] = []

  func add(_ request: OneRPCRequest) {
    requests.append(request)
  }
}

private struct Transport: OneRPCSignedOutTransport, OneRPCSignedInTransport {
  let answer: Result<OneRPCResponse, Offline>
  let sent = Sent()

  init(status: Int, body: String) {
    answer = .success(OneRPCResponse(status: status, body: Data(body.utf8)))
  }

  init(throwing error: Offline) {
    answer = .failure(error)
  }

  func send(_ request: OneRPCRequest) async throws(Offline) -> OneRPCResponse {
    await sent.add(request)
    return try answer.get()
  }
}

private let oneAttachment =
  "expected an object with one of the keys (link, photo, shelves, in, init, val, hashValue, serializer, descriptor, value, encode)"

/// A value of each kind JSON has, and how a refusal names the kind.
private let kinds = [
  (#""912345678""#, "a string"), ("912345678", "a number"), ("true", "true or false"),
  ("null", "null"), (#"{"912345678":1}"#, "an object"), ("[912345678]", "an array"),
]

/// A step of the path a DecodingError gives.
enum Step: CodingKey {
  case key(String)
  case index(Int)

  init(stringValue: String) { self = .key(stringValue) }
  init(intValue: Int) { self = .index(intValue) }

  var stringValue: String {
    switch self {
    case .key(let key): key
    case .index(let index): "Index \(index)"
    }
  }

  var intValue: Int? {
    switch self {
    case .key: nil
    case .index(let index): index
    }
  }
}

private let timeOutsideTheYears = "a time outside the years -9999 to 9999"

/// By their seconds since 1970: one just outside at each end, those that are no number, and one no Int64 holds.
private let timesOutsideTheYears = [
  -377_705_116_800.001, 253_402_300_800, .infinity, -.infinity, .nan, 1e300,
]

private func note(id: String, due: Date? = nil) -> API.Note {
  API.Note(
    id: id, body: "", pinned: false, tags: [], length: 0, revision: 0, limit: nil, edits: [],
    title: nil, locked: nil, flags: [], words: 0, views: nil, marks: [], due: due)
}

private func shelf(name: String) -> API.Shelf {
  API.Shelf(
    name: name, notes: [], top: nil, weight: 0, rating: nil, heights: [], rows: [], slots: [],
    labels: nil, opened: nil, aliases: nil)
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

/// A shelf's JSON, the same way.
private func shelfJSON(_ given: [String: String] = [:]) -> String {
  let least = [
    "name": #""inbox""#, "notes": "[]", "weight": "0", "heights": "[]", "rows": "[]",
    "slots": "[]",
  ]
  return object(least.merging(given) { $1 })
}

/// The JSON of a ListShelves' output.
private func output(shelves: String = "[]", urlPath: String = #""shelves""#) -> String {
  object(["shelves": shelves, "url_path": urlPath, "marker": "{}", "markers": "[]"])
}

struct APIClientTests {
  @Test func aPostIsSentAsItsInputsJSONToItsMethodsPathAndItsOutputIsRead() async throws {
    let transport = Transport(status: 200, body: object(["shelf": shelfJSON()]))
    let input = API.PutNote.Input(note: note(id: "n1"), shelf: "inbox")
    let output = try await transport.putNote(input)
    #expect(output == API.PutNote.Output(shelf: shelf(name: "inbox")))
    let sent = await transport.sent.requests
    let request = try #require(sent.first)
    #expect(sent.count == 1)
    #expect(request.verb.rawValue == "POST")
    #expect(request.name == "PutNote")
    #expect(request.path == "v1/PutNote")
    let body = try #require(request.body)
    #expect(try JSONDecoder().decode(API.PutNote.Input.self, from: body) == input)
    #expect(String(decoding: body, as: UTF8.self).hasPrefix(#"{"note":{"body":"","edits":[],"#))
  }

  @Test func anInputIsWrittenWithASlashAsItIs() async throws {
    let transport = Transport(status: 200, body: "{}")
    try await transport.dropNote(API.DropNote.Input(id: "a/b"))
    let body = try #require(await transport.sent.requests.first?.body)
    #expect(String(decoding: body, as: UTF8.self) == #"{"id":"a/b"}"#)
  }

  @Test func aGetIsSentToItsMethodsPathWithNoBody() async throws {
    let transport = Transport(status: 200, body: output())
    let output = try await transport.listShelves()
    #expect(output.urlPath == "shelves")
    let sent = await transport.sent.requests
    #expect(sent == [.get(name: "ListShelves")])
    #expect(sent.map(\.verb.rawValue) == ["GET"])
    #expect(sent.map(\.name) == ["ListShelves"])
    #expect(sent.map(\.path) == ["v1/ListShelves"])
    #expect(sent.map(\.body) == [nil])
    let nothing = Transport(status: 200, body: "{}")
    try await nothing.wake()
    #expect(await nothing.sent.requests == [.get(name: "Wake")])
  }

  @Test(arguments: [404, 204])
  func anAnswerOfAnotherStatusThan200IsThrownWithItsStatusAndTheErrorBody(status: Int) async {
    let transport = Transport(status: status, body: #"{"code":"gone","message":"","retryAfter":0}"#)
    let gone = API.ErrorBody(code: "gone", message: "", retryAfter: 0)
    await #expect(
      throws: OneRPCCallError<Offline>.refused(method: "ListShelves", status: status, error: gone)
    ) {
      try await transport.listShelves()
    }
  }

  @Test func anErrorPrintsItsMethodAndStatusAndNoFieldOfTheErrorBody() {
    let body = API.ErrorBody(code: "912345678", message: "912345678", retryAfter: 0)
    let answered = OneRPCResponse(status: 200, body: Data("912345678".utf8))
    let printed: [(OneRPCCallError<Offline>, String)] = [
      (.refused(method: "Ping", status: 409, error: body), "Ping was answered 409"),
      (
        .unreadableAnswer(
          method: "Ping", response: answered,
          why: OneRPCMisfit(place: "code", problem: "missing", nameOfTheWhole: "the body")),
        "Ping's answer of status 200 is not read: code: missing"
      ),
      (
        .unwritableInput(
          method: "Ping",
          why: OneRPCMisfit(place: "at", problem: "no number", nameOfTheWhole: "the body")),
        "Ping's input is not written as JSON: at: no number"
      ),
      (.sendFailed(method: "Ping", failure: Offline()), "Ping's send failed: Offline()"),
    ]
    for (error, want) in printed {
      #expect("\(error)" == want)
      #expect(String(reflecting: error) == want)
      #expect(!"\(error as NSError)".contains("912345678"))
      #expect(!error.localizedDescription.contains("912345678"))
    }
  }

  /// A proxy's 401 does not sign the user out, nor is its 200 an answer.
  @Test(arguments: [
    (401, "{}", OneRPCMisfit(place: "code", problem: "missing", nameOfTheWhole: "the body")),
    (
      502, #"{"message":"bad gateway"}"#,
      OneRPCMisfit(place: "code", problem: "missing", nameOfTheWhole: "the body")
    ),
    (
      401, #"{"code":null}"#,
      OneRPCMisfit(
        place: "code", problem: "expected a string, found null", nameOfTheWhole: "the body")
    ),
    (200, "{}", OneRPCMisfit(place: "shelves", problem: "missing", nameOfTheWhole: "the body")),
    (
      200, #"{"message":"sign in"}"#,
      OneRPCMisfit(place: "shelves", problem: "missing", nameOfTheWhole: "the body")
    ),
    (
      200,
      output(shelves: "[\(shelfJSON(["notes": "[\(noteJSON()),\(noteJSON(["origin": "{}"]))]"]))]"),
      OneRPCMisfit(
        place: "shelves[0].notes[1].origin.app", problem: "missing", nameOfTheWhole: "the body")
    ),
  ])
  func aJSONObjectWithoutAFieldThatIsNotOptionalIsThrownAsUnreadable(
    status: Int, body: String, why: OneRPCMisfit
  ) async {
    let transport = Transport(status: status, body: body)
    let answered = OneRPCResponse(status: status, body: Data(body.utf8))
    await #expect(
      throws: OneRPCCallError<Offline>.unreadableAnswer(
        method: "ListShelves", response: answered, why: why)
    ) {
      try await transport.listShelves()
    }
  }

  @Test func aNullWhereATimeGoesIsToldAsFoundNull() async {
    let body = #"{"name":"ann","since":null}"#
    let problem =
      "expected a time as the milliseconds since 1970, in the years -9999 to 9999, found null"
    await #expect(
      throws: OneRPCCallError<Offline>.unreadableAnswer(
        method: "WhoAmI", response: OneRPCResponse(status: 200, body: Data(body.utf8)),
        why: OneRPCMisfit(place: "since", problem: problem, nameOfTheWhole: "the body"))
    ) {
      try await Transport(status: 200, body: body).whoAmI()
    }
  }

  @Test(arguments: ["a proxy's page", "", "[]", "7", "null", #""gone""#])
  func anotherStatusWhoseBodyIsNoJSONObjectIsThrownAsUnreadableWithTheAnswer(body: String) async {
    let transport = Transport(status: 502, body: body)
    let answered = OneRPCResponse(status: 502, body: Data(body.utf8))
    do {
      let output = try await transport.listShelves()
      Issue.record(
        "listShelves read \(output) from a 502 of \(body), and is to throw unreadableAnswer")
    } catch .unreadableAnswer(let method, let response, let why) {
      #expect(method == "ListShelves")
      #expect(response == answered)
      #expect(why.place == nil)
    } catch {
      Issue.record(
        "listShelves threw \(error) for a 502 of \(body), and is to throw unreadableAnswer")
    }
  }

  /// A token or a phone in an answer is not in the error an app logs.
  @Test(arguments: [
    ("912345678, a proxy's page", "the body: not JSON, or a number its field cannot hold"),
    ("", "the body: empty, where a JSON object goes"),
    (#"{"url_path":"912345678""#, "the body: not JSON, or a number its field cannot hold"),
    (
      output(shelves: "[\(shelfJSON(["notes": "[\(noteJSON(["words": "912345678.5"]))]"]))]"),
      "the body: not JSON, or a number its field cannot hold"
    ),
    (#"["912345678"]"#, "the body: expected an object, found an array"),
    (output(urlPath: #"{"912345678":1}"#), "url_path: expected a string, found an object"),
    (
      output(
        shelves: "[\(shelfJSON(["notes": "[\(noteJSON(["words": #""912345678""#]))]"]))]"),
      "shelves[0].notes[0].words: expected a whole number from -2^63 to 2^63 - 1, found a string"
    ),
    (
      output(shelves: "[\(shelfJSON(["opened": #""912345678""#]))]"),
      "shelves[0].opened: expected a time as the milliseconds since 1970, in the years -9999 to 9999, found a string"
    ),
    (
      output(shelves: "[\(shelfJSON(["attachment": #"{"912345678":{"url":"912345678"}}"#]))]"),
      "shelves[0].attachment: \(oneAttachment), found none of them"
    ),
    (
      output(shelves: "[\(shelfJSON(["attachment": #"{"link":{"url":912345678}}"#]))]"),
      "shelves[0].attachment.link.url: expected a string, found a number"
    ),
  ])
  func a200WhoseBodyIsNotTheOutputIsThrownWithItsPlaceAndTheErrorPrintsNothingOfIt(
    body: String, why expected: String
  ) async {
    let transport = Transport(status: 200, body: body)
    do {
      let output = try await transport.listShelves()
      Issue.record("listShelves read \(output) from \(body), and is to throw unreadableAnswer")
    } catch .unreadableAnswer(let method, let response, let why) {
      #expect(method == "ListShelves")
      #expect(response == OneRPCResponse(status: 200, body: Data(body.utf8)))
      #expect(why.description == expected)
      let thrown = OneRPCCallError<Offline>.unreadableAnswer(
        method: method, response: response, why: why)
      #expect(!"\(thrown)\(String(reflecting: thrown))".contains("912345678"))
    } catch {
      Issue.record("listShelves threw \(error) for \(body), and is to throw unreadableAnswer")
    }
  }

  @Test(arguments: [
    ("912345678.5", "another number"), ("91234567800000000000", "another number"),
    (#"{"a":912345678}"#, "an object"), ("[912345678]", "an array"), ("true", "true or false"),
  ])
  func a200WithNoTimeWhereATimeGoesIsThrownWithItsPlaceAndWhatGoesThere(
    time: String, found: String
  ) async {
    let body = output(shelves: "[\(shelfJSON(["opened": time]))]")
    await #expect(
      throws: OneRPCCallError<Offline>.unreadableAnswer(
        method: "ListShelves", response: OneRPCResponse(status: 200, body: Data(body.utf8)),
        why: OneRPCMisfit(
          place: "shelves[0].opened",
          problem:
            "expected a time as the milliseconds since 1970, in the years -9999 to 9999, found \(found)",
          nameOfTheWhole: "the body")
      )
    ) { try await Transport(status: 200, body: body).listShelves() }
  }

  /// What goes there and the kind of what was found are both said, and the value never.
  @Test(arguments: [
    ("name", "a string", ["a string"]), ("weight", "a number a Double holds", ["a number"]),
    ("notes", "an array", ["an array"]),
    (
      "opened", "a time as the milliseconds since 1970, in the years -9999 to 9999",
      ["a number", "null"]
    ),
    ("notes[0].words", "a whole number from -2^63 to 2^63 - 1", ["a number"]),
    ("notes[0].pinned", "true or false", ["true or false"]),
    ("notes[0].origin", "an object", ["an object", "null"]),
  ])
  func aRefusalSaysWhatGoesThereAndTheKindFoundInItsPlace(
    place: String, wanted: String, taken: [String]
  ) {
    let noteField = place.hasPrefix("notes[0].") ? String(place.dropFirst("notes[0].".count)) : nil
    for (value, found) in kinds where !taken.contains(found) {
      let given =
        noteField.map { ["notes": "[\(noteJSON([$0: value]))]"] } ?? [place: value]
      let body = Data(shelfJSON(given).utf8)
      do {
        let read = try JSONDecoder().decode(API.Shelf.self, from: body)
        Issue.record("a shelf with \(found) at \(place) was read, as \(read), and is to be refused")
      } catch {
        #expect(
          OneRPCWire.whyUnread(error, of: body, nameOfTheWhole: "the body")
            == OneRPCMisfit(
              place: place, problem: "expected \(wanted), found \(found)",
              nameOfTheWhole: "the body"))
      }
    }
  }

  /// A system's Foundation may word its error as it likes: the kind is read from the body.
  @Test(arguments: kinds)
  func theKindFoundIsTheBodysWhateverTheErrorsOwnWordsAre(value: String, found: String) {
    let places: [(body: String, path: [Step], place: String?)] = [
      (value, [], nil),
      (#"{"other":[],"title":\#(value)}"#, [.key("title")], "title"),
      // a value of each kind stands before the item, as each is stepped over
      (
        #"{"tags":["a",1,true,null,{"a":1},[1],\#(value),"a"]}"#, [.key("tags"), .index(6)],
        "tags[6]"
      ),
      ("[[],[\(value)]]", [.index(1), .index(0)], "[1][0]"),
      (
        #"{"attachment":{"link":{"url":\#(value)}}}"#,
        [.key("attachment"), .key("link"), .key("url")], "attachment.link.url"
      ),
    ]
    for (body, path, place) in places {
      let error = DecodingError.typeMismatch(
        Date.self,
        .init(codingPath: path, debugDescription: "Another type, a dictionary, was there.")
      )
      #expect(
        OneRPCWire.whyUnread(error, of: Data(body.utf8), nameOfTheWhole: "the body")
          == OneRPCMisfit(
            place: place,
            problem:
              "expected a time as the milliseconds since 1970, in the years -9999 to 9999, found \(found)",
            nameOfTheWhole: "the body"), "\(body)")
    }
  }

  /// Foundation's decoder reads no Double from it, and it is a number all the same.
  @Test func aNumberPastWhatADoubleHoldsIsFoundAsANumber() {
    let body = Data(shelfJSON(["name": "1e999"]).utf8)
    do {
      let read = try JSONDecoder().decode(API.Shelf.self, from: body)
      Issue.record("a shelf whose name is 1e999 was read, as \(read), and is to be refused")
    } catch {
      #expect(
        OneRPCWire.whyUnread(error, of: body, nameOfTheWhole: "the body")
          == OneRPCMisfit(
            place: "name", problem: "expected a string, found a number", nameOfTheWhole: "the body")
      )
    }
  }

  /// Foundation's decoder looks inside a string, or at an object's keys, only once it reads one: a wrong escape there is
  /// no typeMismatch, and the value is a string or an object all the same.
  @Test(arguments: [
    (#""\ud800""#, "a string"), (#""\q""#, "a string"), (#"{"\ud800":1}"#, "an object"),
  ])
  func aStringOrAnObjectWithAWrongEscapeInItIsFoundAsWhatItIs(value: String, found: String) {
    let body = Data(shelfJSON(["weight": value]).utf8)
    do {
      let read = try JSONDecoder().decode(API.Shelf.self, from: body)
      Issue.record("a shelf whose weight is \(value) was read, as \(read), and is to be refused")
    } catch {
      #expect(
        OneRPCWire.whyUnread(error, of: body, nameOfTheWhole: "the body")
          == OneRPCMisfit(
            place: "weight", problem: "expected a number a Double holds, found \(found)",
            nameOfTheWhole: "the body"))
    }
  }

  /// A project may read a document of its own with keys that are numbers.
  @Test func theKindFoundUnderAKeyThatIsANumberIsTold() {
    let body = Data(#"{"7":true}"#.utf8)
    do {
      let read = try JSONDecoder().decode([Int: String].self, from: body)
      Issue.record("true was read as a string, in \(read), and is to be refused")
    } catch {
      #expect(
        OneRPCWire.whyUnread(error, of: body, nameOfTheWhole: "the body")
          == OneRPCMisfit(
            place: "[7]", problem: "expected a string, found true or false",
            nameOfTheWhole: "the body"))
    }
  }

  /// The decoder takes one of the two, the string or the number: the refused one is found only where it took that.
  @Test func theKindFoundUnderAKeyWrittenTwiceIsOfTheValueTheDecoderTook() {
    func refusals<Read: Decodable>(_: Read.Type) -> [String] {
      [#"{"url":"u","url":1}"#, #"{"url":1,"url":"u"}"#].compactMap { text in
        let body = Data(text.utf8)
        do { _ = try JSONDecoder().decode(Read.self, from: body) } catch {
          return OneRPCWire.whyUnread(error, of: body, nameOfTheWhole: "the body").description
        }
        return nil
      }
    }
    #expect(refusals(API.Link.self) == ["url: expected a string, found a number"])
    // the decoder reads a dictionary of a project's own in another way than an object's fields
    #expect(
      refusals([String: Int].self)
        == ["url: expected a whole number from -2^63 to 2^63 - 1, found a string"])
  }

  /// A type's refusal may be a typeMismatch of something else than the kind, as of two keys in an enum whose Codable
  /// Swift writes: "expected an object" alone would read as if another kind had been found.
  @Test func theKindFoundIsToldWhereItIsTheKindThatGoesThereToo() {
    let error = DecodingError.typeMismatch(
      API.Link.self, .init(codingPath: [], debugDescription: "One key goes there."))
    #expect(
      OneRPCWire.whyUnread(error, of: Data("{}".utf8), nameOfTheWhole: "the body")
        == OneRPCMisfit(
          place: nil, problem: "expected an object, found an object", nameOfTheWhole: "the body"))
  }

  /// The body beside an error may be another than the one it was thrown for.
  @Test(arguments: [
    ("{}", [Step.key("notes")]), (#"{"notes":[1]}"#, [.key("notes"), .index(1)]),
    (#"{"notes":[1]}"#, [.key("notes"), .index(-1)]),
    (#"{"notes":[1]}"#, [.key("notes"), .key("words")]),
    (#"{"notes":1}"#, [.key("notes"), .index(0)]),
    (#"{"notes":null}"#, [.key("notes"), .key("a")]),
    ("no JSON", [.key("notes")]), ("no JSON", []),
  ])
  func aPlaceTheBodyHasNoValueAtIsToldWithNoKindFound(body: String, path: [Step]) {
    let error = DecodingError.typeMismatch(
      String.self,
      .init(
        codingPath: path,
        debugDescription: "Expected to decode String but found a number instead."))
    #expect(
      OneRPCWire.whyUnread(error, of: Data(body.utf8), nameOfTheWhole: "the body").problem
        == "expected a string")
  }

  /// No method's body is an enum of structs, but a project may read one by itself.
  @Test func anEnumOfStructsThatIsTheWholeBodyIsToldWithTheKeysOfItsCases() {
    for (body, found) in [
      ("{}", "none"), (#"{"link":{"url":"u"},"photo":{"width":1}}"#, "more than one"),
    ] {
      let body = Data(body.utf8)
      do {
        let read = try JSONDecoder().decode(API.Attachment.self, from: body)
        Issue.record(
          "an attachment with \(found) of its cases was read, as \(read), and is to be refused")
      } catch {
        #expect(
          OneRPCWire.whyUnread(error, of: body, nameOfTheWhole: "the body")
            == OneRPCMisfit(
              place: nil, problem: "\(oneAttachment), found \(found) of them",
              nameOfTheWhole: "the body"))
      }
    }
  }

  /// A type of the project's own may refuse a Double that JSON has a number for.
  @Test func onlyADoubleThatIsNoNumberIsToldAsNaNOrAnInfinity() {
    func why(_ value: Double) -> String {
      let context = EncodingError.Context(codingPath: [], debugDescription: "")
      return OneRPCWire.whyUnwritten(
        EncodingError.invalidValue(value, context), nameOfTheWhole: "the body"
      ).problem
    }
    #expect(why(.nan) == "expected a number JSON can hold, found NaN or an infinity")
    #expect(why(-.infinity) == "expected a number JSON can hold, found NaN or an infinity")
    #expect(why(-5) == "a value the field cannot hold")
  }

  /// A project may refuse a field's time of its own accord, in its own words, and give the error here.
  @Test func aRefusedTimeIsToldByWhetherItIsOutsideTheYearsWhateverTheErrorSays() {
    func problem(_ seconds: Double) -> String {
      let context = EncodingError.Context(
        codingPath: [Step.key("due")], debugDescription: "not this one")
      let time = Date(timeIntervalSince1970: seconds)
      return OneRPCWire.whyUnwritten(
        EncodingError.invalidValue(time, context), nameOfTheWhole: "the body"
      ).problem
    }
    for seconds in timesOutsideTheYears {
      #expect(problem(seconds) == timeOutsideTheYears, "\(seconds)")
    }
    for seconds in [-377_705_116_800, 0, 253_402_300_799.999] {
      #expect(problem(seconds) == "a value the field cannot hold", "\(seconds)")
    }
  }

  /// A property list is refused for being a Date alone, whatever the time, and that error names no field.
  @Test func foundationsRefusalOfADateThatIsTheWholeValueIsNotToldAsATimeOutsideTheYears() {
    let error = #expect(throws: EncodingError.self) {
      try PropertyListEncoder().encode(Date(timeIntervalSince1970: 253_402_300_800))
    }
    #expect(
      error.map { OneRPCWire.whyUnwritten($0, nameOfTheWhole: "the body") }
        == OneRPCMisfit(
          place: nil, problem: "a value the field cannot hold", nameOfTheWhole: "the body"))
  }

  /// Foundation's encoder writes a Date as a Double and refuses that, so its error holds no Date.
  @Test(arguments: [Double.infinity, -.infinity, .nan])
  func aTimeFoundationsOwnEncoderRefusesIsToldAsTheNumberItIs(seconds: Double) {
    let strategies: [JSONEncoder.DateEncodingStrategy] = [
      .deferredToDate, .secondsSince1970, .millisecondsSince1970,
    ]
    for strategy in strategies {
      let encoder = JSONEncoder()
      encoder.dateEncodingStrategy = strategy
      let error = #expect(throws: EncodingError.self) {
        try encoder.encode(["due": Date(timeIntervalSince1970: seconds)])
      }
      #expect(
        error.map { OneRPCWire.whyUnwritten($0, nameOfTheWhole: "the body") }
          == OneRPCMisfit(
            place: "due", problem: "expected a number JSON can hold, found NaN or an infinity",
            nameOfTheWhole: "the body"),
        "\(strategy)")
    }
  }

  /// A project logs the error a document's json() throws.
  @Test(arguments: [Double.infinity, 253_402_300_800])
  func theErrorOfATimeOutsideTheYearsIsPrintedWithItsFieldAndItsWordsAlone(seconds: Double) {
    let time = Date(timeIntervalSince1970: seconds)
    let thrown = #expect(throws: EncodingError.self) {
      try JSONEncoder().encode(note(id: "", due: time))
    }
    guard case .invalidValue(_, let context) = thrown else {
      Issue.record(
        "a note due at \(seconds) threw \(String(describing: thrown)), and is to throw EncodingError.invalidValue"
      )
      return
    }
    #expect(context.codingPath.map(\.stringValue) == ["due"])
    let plain = EncodingError.invalidValue(
      time, .init(codingPath: context.codingPath, debugDescription: timeOutsideTheYears))
    #expect(thrown.map { String(describing: $0) } == String(describing: plain))
  }

  /// A project gives these what its own reading or writing of a document threw, which may quote the document.
  @Test func anErrorOfNoCoderIsNotPrinted() {
    struct Quoting: Error { let body = "912345678" }
    let unprinted = "by an error of type Quoting, not printed as it may quote the body"
    #expect(
      OneRPCWire.whyUnread(Quoting(), of: Data("{}".utf8), nameOfTheWhole: "the body")
        == OneRPCMisfit(place: nil, problem: "not read, \(unprinted)", nameOfTheWhole: "the body"))
    #expect(
      OneRPCWire.whyUnwritten(Quoting(), nameOfTheWhole: "the body")
        == OneRPCMisfit(
          place: nil, problem: "not written, \(unprinted)", nameOfTheWhole: "the body"))
  }

  /// A header's value, a document or what an app stored is no body, and only the caller knows what it is.
  @Test func whatNoPlaceIsKnownOfIsPrintedByTheNameItsCallerGives() throws {
    let marks = String(repeating: "\u{301}", count: 31)
    let header = try #require(OneRPCWire.whyCostly(text: marks, nameOfTheWhole: "the header alg"))
    #expect(header.description == "the header alg: more than 30 combining marks in a row")
    #expect(header.place == nil)
    #expect(header.nameOfTheWhole == "the header alg")
    let zero = "{\u{0}}"
    for claims in [
      OneRPCWire.whyCostly(json: zero, nameOfTheWhole: "the claims"),
      OneRPCWire.whyCostly(json: Data(zero.utf8), nameOfTheWhole: "the claims"),
    ] {
      #expect(claims?.description == "the claims: not JSON, or a number its field cannot hold")
    }
    func whyNotRead(_ text: String) throws -> OneRPCMisfit {
      let body = Data(text.utf8)
      let error = try #require(throws: DecodingError.self) {
        try JSONDecoder().decode(API.Catalog.self, from: body)
      }
      return OneRPCWire.whyUnread(error, of: body, nameOfTheWhole: "the catalog")
    }
    #expect(try whyNotRead("[]").description == "the catalog: expected an object, found an array")
    #expect(try whyNotRead("").description == "the catalog: empty, where a JSON object goes")
    let missing = try whyNotRead("{}")
    #expect(missing.description == "updated: missing")
    #expect(missing.nameOfTheWhole == "the catalog")
    let marked = try #require(throws: EncodingError.self) { try OneRPCWire.json(of: [marks: 1]) }
    #expect(
      OneRPCWire.whyUnwritten(marked, nameOfTheWhole: "the settings").description
        == "the settings: a key with more than 30 combining marks in a row")
    #expect(
      OneRPCWire.whyUnwritten(Offline(), nameOfTheWhole: "the settings").description
        == "the settings: not written, by an error of type Offline, not printed as it may quote the settings"
    )
  }

  @Test func whatSendThrowsIsThrownAsSendFailed() async {
    let transport = Transport(throwing: Offline())
    await #expect(
      throws: OneRPCCallError<Offline>.sendFailed(method: "ListShelves", failure: Offline())
    ) {
      try await transport.listShelves()
    }
  }

  @Test func aMethodWithNoInputIsPostedAnEmptyObjectAndOneWithNoOutputReturnsNothing() async throws
  {
    let nothing = Transport(status: 200, body: "{}")
    let pinged: Void = try await nothing.ping()
    let dropped: Void = try await nothing.dropNote(API.DropNote.Input(id: "n1"))
    #expect(pinged == dropped)
    #expect(
      await nothing.sent.requests == [
        .post(name: "Ping", body: Data("{}".utf8)),
        .post(name: "DropNote", body: Data(#"{"id":"n1"}"#.utf8)),
      ])
    let named = Transport(status: 200, body: #"{"name":"ann","since":1500}"#)
    #expect(
      try await named.whoAmI()
        == API.WhoAmI.Output(name: "ann", since: Date(timeIntervalSince1970: 1.5)))
    #expect(await named.sent.requests == [.post(name: "WhoAmI", body: Data("{}".utf8))])
    let counted = Transport(status: 200, body: #"{"count":2}"#)
    #expect(try await counted.countShelves() == API.CountShelves.Output(count: 2))
    #expect(await counted.sent.requests == [.post(name: "CountShelves", body: Data("{}".utf8))])
  }

  @Test(arguments: [
    ("{}", true), (#"{"name":"ann"}"#, true), ("[]", false), ("7", false), ("no JSON", false),
    ("", false),
  ])
  func aMethodWithNoOutputReadsAJSONObjectAndThrowsAnotherBodyAsUnreadable(
    body: String, isRead: Bool
  )
    async
  {
    let transport = Transport(status: 200, body: body)
    do {
      try await transport.ping()
      #expect(isRead, "ping read \(body), and is to throw unreadableAnswer")
    } catch .unreadableAnswer(let method, let response, _) {
      #expect(!isRead, "ping threw unreadableAnswer for \(body), and is to read it")
      #expect(method == "Ping")
      #expect(response == OneRPCResponse(status: 200, body: Data(body.utf8)))
    } catch {
      Issue.record(
        "ping threw \(error) for \(body), and is to \(isRead ? "read it" : "throw unreadableAnswer")"
      )
    }
  }

  @Test func anInputJSONCannotHoldIsThrownAndNothingIsSent() async {
    let transport = Transport(status: 200, body: "{}")
    let endless = API.PutNote.Input(
      note: note(id: "", due: Date(timeIntervalSince1970: .infinity)), shelf: "")
    do {
      let output = try await transport.putNote(endless)
      Issue.record(
        "putNote sent a time that is no number and read \(output), and is to throw unwritableInput")
    } catch .unwritableInput(let method, let why) {
      #expect(method == "PutNote")
      #expect(why.description == "note.due: a time outside the years -9999 to 9999")
    } catch {
      Issue.record(
        "putNote with a time that is no number threw \(error), and is to throw unwritableInput")
    }
    #expect(await transport.sent.requests == [])
  }

  /// Kotlin says each in the same words: the same rows stand in its test
  /// anInputJsonCannotHoldIsThrownWithItsPlaceAndNothingIsSent, in ApiClientTest.kt. The place is the same too, but of a
  /// number in a `[Double]`: Foundation's encoder names the list alone, heights, and Kotlin the item, heights[1]. The
  /// times are made of seconds, as Date.distantPast and Date.distantFuture are inside the years, where Kotlin's
  /// DISTANT_PAST and DISTANT_FUTURE are outside.
  @Test func eachFaultOfAnInputIsToldWithItsPlaceAndTheFirstWrittenIsToldFirst() async {
    let noNumber = "expected a number JSON can hold, found NaN or an infinity"
    let good = note(id: "")
    let endless = note(id: "", due: Date(timeIntervalSince1970: 1e14))
    func holding(_ change: (inout API.Shelf) -> Void) -> API.PutDraft.Input {
      var held = shelf(name: "")
      held.notes = [good]
      held.heights = [1]
      change(&held)
      return API.PutDraft.Input(
        note: good, weight: 1, attachment: .shelves(API.Clipping(shelves: [held])))
    }
    let held = "attachment.shelves.shelves[0]"
    let inputs: [(API.PutDraft.Input, place: String, problem: String)] = [
      (API.PutDraft.Input(note: good, weight: .nan), "weight", noNumber),
      (API.PutDraft.Input(note: endless, weight: 1), "note.due", timeOutsideTheYears),
      // the first is told, in the order that they are written
      (API.PutDraft.Input(note: endless, weight: .nan), "note.due", timeOutsideTheYears),
      (holding { $0.heights = [1, .infinity] }, "\(held).heights", noNumber),
      (holding { $0.rating = -.nan }, "\(held).rating", noNumber),
      (
        holding { $0.rows = [[], [good, endless]] }, "\(held).rows[1][1].due", timeOutsideTheYears
      ),
      // each list and object before it is closed
      (
        holding { $0.opened = Date(timeIntervalSince1970: -1e14) }, "\(held).opened",
        timeOutsideTheYears
      ),
    ]
    let transport = Transport(status: 200, body: "{}")
    for (input, place, problem) in inputs {
      await #expect(
        throws: OneRPCCallError<Offline>.unwritableInput(
          method: "PutDraft",
          why: OneRPCMisfit(place: place, problem: problem, nameOfTheWhole: "the body"))
      ) {
        try await transport.putDraft(input)
      }
    }
    #expect(await transport.sent.requests == [])
  }

  @Test(arguments: timesOutsideTheYears)
  func anInputWithATimeOutsideTheYearsIsThrownWithItsFieldAndNothingIsSent(seconds: Double) async {
    let transport = Transport(status: 200, body: "{}")
    let due = note(id: "", due: Date(timeIntervalSince1970: seconds))
    await #expect(
      throws: OneRPCCallError<Offline>.unwritableInput(
        method: "PutNote",
        why: OneRPCMisfit(
          place: "note.due", problem: timeOutsideTheYears, nameOfTheWhole: "the body"))
    ) {
      try await transport.putNote(API.PutNote.Input(note: due, shelf: ""))
    }
    #expect(await transport.sent.requests == [])
  }

  /// Foundation looks a key up as a String, as README.md says, and the other languages' decoders skip this one.
  @Test(arguments: ["api\u{212A}ey", #"api\u212Aey"#])
  func aKeyThatIsCanonicallyEqualToAFieldsIsReadAsTheFields(key: String) throws {
    let body = Data(#"{"id":"a","\#(key)":"b"}"#.utf8)
    #expect(try JSONDecoder().decode(API.Words.self, from: body) == API.Words(id: "a", apiKey: "b"))
  }

  /// README.md says of each that Kotlin reads it: a control character with no escape, and a missing comma.
  @Test(arguments: [
    "{\"name\":\"a\nb\",\"since\":0}", "{\"name\":\"a\tb\",\"since\":0}",
    "{\"name\":\"a\u{1}b\",\"since\":0}", #"{"name":"a" "since":0}"#,
  ])
  func aBodyThatIsNoJSONAndThatKotlinReadsIsRefused(body: String) async {
    let problem = "not JSON, or a number its field cannot hold"
    await #expect(
      throws: OneRPCCallError<Offline>.unreadableAnswer(
        method: "WhoAmI", response: OneRPCResponse(status: 200, body: Data(body.utf8)),
        why: OneRPCMisfit(place: nil, problem: problem, nameOfTheWhole: "the body"))
    ) {
      try await Transport(status: 200, body: body).whoAmI()
    }
  }

  /// The same of half of a character, which TypeScript tells with its place.
  @Test func aStringWithHalfOfACharacterIsRefusedWithNoPlace() async {
    let body = #"{"name":"\uD83D","since":0}"#
    let problem = "not JSON, or a number its field cannot hold"
    await #expect(
      throws: OneRPCCallError<Offline>.unreadableAnswer(
        method: "WhoAmI", response: OneRPCResponse(status: 200, body: Data(body.utf8)),
        why: OneRPCMisfit(place: nil, problem: problem, nameOfTheWhole: "the body"))
    ) {
      try await Transport(status: 200, body: body).whoAmI()
    }
  }

  /// Foundation skips it, as README.md says, and the other languages' decoders do not.
  @Test func aBodyWithALeadingByteOrderMarkIsRead() async throws {
    try await Transport(status: 200, body: "\u{FEFF}{}").ping()
  }
}
