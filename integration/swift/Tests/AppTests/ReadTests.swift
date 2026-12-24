import App
import Foundation
import Testing

/// A JSON that a project reads beside a method's body.
private struct Settings: Decodable, Equatable {
  let limit: Int
  let name: String?
}

/// A type of a project's own that holds a JSON in a string.
private struct Row: Codable {
  let settings: [String: [Int]]

  init(settings: [String: [Int]]) { self.settings = settings }

  init(from decoder: any Decoder) throws {
    let text = try decoder.singleValueContainer().decode(String.self)
    settings = try OneRPCWire.read(
      [String: [Int]].self, from: Data(text.utf8), nameOfTheWhole: "the row's settings")
  }

  func encode(to encoder: any Encoder) throws {
    let json = try OneRPCWire.json(of: settings, nameOfTheWhole: "the row's settings")
    var container = encoder.singleValueContainer()
    try container.encode(String(decoding: json, as: UTF8.self))
  }
}

struct ReadTests {
  private func read(_ json: String) throws(OneRPCMisfit) -> Settings {
    try OneRPCWire.read(
      Settings.self, from: Data(json.utf8), nameOfTheWhole: "the field settings")
  }

  @Test func theValueOfAGoodJSONIsGiven() throws {
    #expect(
      try read(#"{"limit":3,"name":"a","another":[1e300]}"#) == Settings(limit: 3, name: "a"))
    #expect(try read(#"{"limit":3e0}"#) == Settings(limit: 3, name: nil))
  }

  /// The first ends the process where a decoder reads it as the Int that limit is.
  @Test(arguments: [
    (
      #"{"limit":0.\#(String(repeating: "0", count: 115))9007199254740993e131}"#,
      "the field settings: a number with an exponent and more than 100 characters"
    ),
    (
      #"{"limit":3,"another":\#(String(repeating: "[", count: 100_000))"#,
      "the field settings: nested deeper than 64"
    ),
    (
      #"{"limit":3,"\#(String(repeating: "\u{301}", count: 31))":1}"#,
      "the field settings: a key with more than 30 combining marks in a row"
    ),
    (
      "{\"limit\":3,\"another\":\"\u{0}\"}",
      "the field settings: not JSON, or a number its field cannot hold"
    ),
    (
      #"{"limit":3,"another":"\u12"}"#,
      "the field settings: not JSON, or a number its field cannot hold"
    ),
  ])
  func aCostlyJSONIsRefusedByTheNameItIsGivenBeforeItIsDecoded(json: String, why: String) {
    #expect(refusal { () throws(OneRPCMisfit) in _ = try read(json) }?.description == why)
  }

  @Test(arguments: [
    (#"{"limit":"3"}"#, "limit: expected a whole number from -2^63 to 2^63 - 1, found a string"),
    (#"{"name":"a"}"#, "limit: missing"),
    (#"{"limit":3.5}"#, "the field settings: not JSON, or a number its field cannot hold"),
    ("[]", "the field settings: expected an object, found an array"),
    ("", "the field settings: empty, where a JSON object goes"),
    ("limit", "the field settings: not JSON, or a number its field cannot hold"),
  ])
  func aJSONThatDoesNotFitIsRefusedAtItsPlaceOrByTheNameItIsGiven(json: String, why: String) {
    let refused = refusal { () throws(OneRPCMisfit) in _ = try read(json) }
    #expect(refused?.description == why)
    #expect(refused?.nameOfTheWhole == "the field settings")
  }

  /// A type's own init(from:) may throw a DecodingError whose words quote the value, as well as an error of its own, which
  /// AppTests' anErrorOfATypesOwnIsToldWithoutItsWords throws.
  @Test func theWordsOfADecodingErrorOfATypesOwnAreNotTold() {
    let secret = "912345678"
    let context = DecodingError.Context(
      codingPath: [], debugDescription: "\(secret) is no code")
    #expect(
      refusal(of: secret, whoseTypeThrows: DecodingError.dataCorrupted(context))?.description
        == "the body: not JSON, or a number its field cannot hold")
  }

  /// A misfit quotes no value, so that of the inner JSON is told whole, behind the name of the outer one.
  @Test func theMisfitOfAJSONThatATypeHoldsInAStringIsTold() throws {
    let row = try OneRPCWire.json(of: Row(settings: ["a": [1]]), nameOfTheWhole: "the row")
    #expect(row == Data(#""{\"a\":[1]}""#.utf8))
    let held = try OneRPCWire.read(Row.self, from: row, nameOfTheWhole: "the row")
    #expect(held.settings == ["a": [1]])
    let unread = #expect(throws: OneRPCMisfit.self) {
      try OneRPCWire.read(
        Row.self, from: Data(#""{\"a\":[true]}""#.utf8), nameOfTheWhole: "the row")
    }
    #expect(
      unread?.description
        == "the row: a[0]: expected a whole number from -2^63 to 2^63 - 1, found true or false")
    let unwritten = #expect(throws: OneRPCMisfit.self) {
      try OneRPCWire.json(
        of: Row(settings: [String(repeating: "\u{301}", count: 31): []]), nameOfTheWhole: "the row"
      )
    }
    #expect(
      unwritten?.description
        == "the row: the row's settings: a key with more than 30 combining marks in a row")
  }
}
