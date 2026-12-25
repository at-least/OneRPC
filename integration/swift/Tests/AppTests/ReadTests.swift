import App
import Foundation
import Testing

/// A JSON that a project reads beside a method's body.
private struct Settings: Decodable, Equatable {
  let limit: Int
  let name: String?
}

/// A type of a project's own that holds a JSON in a string.
private struct Row<Value: Codable>: Codable {
  let settings: [String: [Value]]

  init(settings: [String: [Value]]) { self.settings = settings }

  init(from decoder: any Decoder) throws {
    let text = try decoder.singleValueContainer().decode(String.self)
    settings = try OneRPCWire.read(
      [String: [Value]].self, from: Data(text.utf8), nameOfTheWhole: "the row's settings")
  }

  func encode(to encoder: any Encoder) throws {
    let json = try OneRPCWire.json(of: settings, nameOfTheWhole: "the row's settings")
    var container = encoder.singleValueContainer()
    try container.encode(String(decoding: json, as: UTF8.self))
  }
}

private struct Table<Value: Codable>: Codable {
  let rows: [Row<Value>]
}

/// A number whose field may be past what a Double holds each whole number of, as README.md has it read.
private struct ID: Decodable {
  let unsigned: UInt64?
  let signed: Int64?

  init(from decoder: any Decoder) throws {
    let decimal = try decoder.singleValueContainer().decode(Decimal.self)
    unsigned = UInt64(decimal.description)
    signed = Int64(decimal.description)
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
      "the field settings: not JSON"
    ),
    (
      #"{"limit":3,"another":"\u12"}"#,
      "the field settings: not JSON"
    ),
  ])
  func aCostlyJSONIsRefusedByTheNameItIsGivenBeforeItIsDecoded(json: String, why: String) {
    #expect(refusal { () throws(OneRPCMisfit) in _ = try read(json) }?.description == why)
  }

  @Test(arguments: [
    (
      #"{"limit":"3"}"#,
      "the field settings: limit: expected a whole number from -2^63 to 2^63 - 1, found a string"
    ),
    (#"{"name":"a"}"#, "the field settings: limit: missing"),
    (
      #"{"limit":3.5}"#,
      "the field settings: limit: expected a whole number from -2^63 to 2^63 - 1, found another number"
    ),
    ("[]", "the field settings: expected an object, found an array"),
    ("", "the field settings: empty, where a JSON object goes"),
    ("limit", "the field settings: not JSON"),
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
        == "the body: a value the field cannot hold")
  }

  private let marks = String(repeating: "\u{301}", count: 31)

  @Test func aJSONThatATypeHoldsInAStringIsWrittenAndRead() throws {
    let table = Table(rows: [Row(settings: ["a": [1]])])
    let json = try OneRPCWire.json(of: table, nameOfTheWhole: "the table")
    #expect(json == Data(#"{"rows":["{\"a\":[1]}"]}"#.utf8))
    let read = try OneRPCWire.read(Table<Int>.self, from: json, nameOfTheWhole: "the table")
    #expect(read.rows.map(\.settings) == [["a": [1]]])
  }

  /// A misfit quotes no value, so that of the inner JSON is told whole, with the name that the inner call was given: a place
  /// in it is none of the outer JSON, whose own place, rows[1], the decoder does not tell.
  @Test func theMisfitOfAJSONThatATypeHoldsInAStringIsToldAsOneOfThatJSON() {
    let kind = "expected a whole number from -2^63 to 2^63 - 1, found true or false"
    for (row, problem) in [
      (#"{\"a\":[true]}"#, "the row's settings: a[0]: \(kind)"),
      ("[]", "the row's settings: expected an object, found an array"),
      (
        #"{\"\#(marks)\":[]}"#,
        "the row's settings: a key with more than 30 combining marks in a row"
      ),
    ] {
      let json = Data(#"{"rows":["{}","\#(row)"]}"#.utf8)
      let misfit = OneRPCMisfit(place: nil, problem: problem, nameOfTheWhole: "the table")
      #expect(misfit.description == "the table: \(problem)")
      #expect(throws: misfit) {
        try OneRPCWire.read(Table<Int>.self, from: json, nameOfTheWhole: "the table")
      }
    }
  }

  @Test func theMisfitOfAJSONThatATypeWritesIntoAStringIsToldAsOneOfThatJSON() {
    for (settings, problem) in [
      (
        ["b": [1, .nan]],
        "the row's settings: b: expected a number JSON can hold, found NaN or an infinity"
      ),
      ([marks: []], "the row's settings: a key with more than 30 combining marks in a row"),
    ] as [([String: [Double]], String)] {
      let table = Table(rows: [Row(settings: [:]), Row(settings: settings)])
      #expect(throws: OneRPCMisfit(place: nil, problem: problem, nameOfTheWhole: "the table")) {
        try OneRPCWire.json(of: table, nameOfTheWhole: "the table")
      }
    }
  }

  /// The type may give the misfit of the JSON that it holds to decodingError(at:problemThatMayBeLogged:): the place of each
  /// of the two wholes is then told, each after the name of its own.
  @Test func theMisfitOfAJSONInAStringIsToldWithThePlaceOfTheStringWhereItsTypeGivesThat() {
    struct Placed: Decodable {
      init(from decoder: any Decoder) throws {
        do throws(OneRPCMisfit) {
          let text = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
          _ = try OneRPCWire.read(
            Settings.self, from: Data(text.utf8), nameOfTheWhole: "the row's settings")
        } catch {
          throw OneRPCWire.decodingError(
            at: decoder.codingPath, problemThatMayBeLogged: "\(error)")
        }
      }
    }
    func refused<Value: Decodable>(_: Value.Type, _ json: String) -> OneRPCMisfit? {
      refusal { () throws(OneRPCMisfit) in
        _ = try OneRPCWire.read(Value.self, from: Data(json.utf8), nameOfTheWhole: "the table")
      }
    }
    let missing = "the row's settings: limit: missing"
    let placed = refused([String: [Placed]].self, #"{"rows":["{\"limit\":1}","{}"]}"#)
    #expect(
      placed == OneRPCMisfit(place: "rows[1]", problem: missing, nameOfTheWhole: "the table"))
    #expect(placed?.description == "the table: rows[1]: the row's settings: limit: missing")
    let ofTheWhole = refused(Placed.self, #""{}""#)
    #expect(ofTheWhole?.description == "the table: the row's settings: limit: missing")
    let ofNoPlaceInIt = refused([Placed].self, #"["[]"]"#)
    #expect(
      ofNoPlaceInIt?.description
        == "the table: [0]: the row's settings: expected an object, found an array")
  }

  /// A key with an intValue is an item's in an array alone, whoever made it.
  @Test func anItemIsToldInBracketsAndAFieldByItsNameWhateverTheirKeysAre() {
    enum Numbered: Int, CodingKey { case limit = 1 }
    struct Limits: Codable {
      var limit = 0.0

      init(limit: Double) { self.limit = limit }

      init(from decoder: any Decoder) throws {
        limit = try decoder.container(keyedBy: Numbered.self).decode(Double.self, forKey: .limit)
      }

      func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: Numbered.self)
        try fields.encode(limit, forKey: .limit)
      }
    }
    struct Named: Decodable {
      struct Key: CodingKey {
        let stringValue: String
        let intValue: Int?

        init(stringValue: String) {
          self.stringValue = stringValue
          intValue = nil
        }
        init(intValue: Int) {
          stringValue = "\(intValue)"
          self.intValue = intValue
        }
      }

      init(from decoder: any Decoder) throws {
        var items = try decoder.unkeyedContainer()
        while !items.isAtEnd {
          let path = items.codingPath + [Key(intValue: items.currentIndex)]
          if try items.decode(String.self).isEmpty {
            throw OneRPCWire.decodingError(at: path, problemThatMayBeLogged: "is empty")
          }
        }
      }
    }
    func refused<Value: Decodable>(_: Value.Type, _ json: String) -> String? {
      refusal { () throws(OneRPCMisfit) in
        _ = try OneRPCWire.read(Value.self, from: Data(json.utf8), nameOfTheWhole: "the file")
      }?.description
    }
    #expect(
      refused([String: Named].self, #"{"stories":["a",""]}"#) == "the file: stories[1]: is empty")
    #expect(refused([Int: Named].self, #"{"7":["a",""]}"#) == "the file: 7[1]: is empty")
    #expect(refused([Limits].self, #"[{"limit":1},{}]"#) == "the file: [1].limit: missing")
    #expect(
      refused([Limits].self, #"[{"limit":"a"}]"#)
        == "the file: [0].limit: expected a number a Double holds, found a string")
    let notWritten = refusal { () throws(OneRPCMisfit) in
      _ = try OneRPCWire.json(of: [Limits(limit: .nan)], nameOfTheWhole: "the file")
    }
    #expect(
      notWritten?.description
        == "the file: [0].limit: expected a number JSON can hold, found NaN or an infinity")
  }

  /// README.md says why a type reads the JSON that it holds by read: the place in it is told as one of the outer, and what
  /// is no JSON as a number.
  @Test func theErrorOfADecoderThatATypeCallsItselfIsToldAtAPlaceOfTheOuterJSON() {
    struct Row: Decodable {
      enum CodingKeys: CodingKey { case limit, settings }

      init(from decoder: any Decoder) throws {
        let text = try decoder.container(keyedBy: CodingKeys.self)
          .decode(String.self, forKey: .settings)
        _ = try JSONDecoder().decode(Settings.self, from: Data(text.utf8))
      }
    }
    for (settings, why) in [
      (
        #"{\"limit\":\"a\"}"#,
        "the table: limit: expected a whole number from -2^63 to 2^63 - 1, found a number"
      ),
      ("{bad", "the table: a number its field cannot hold"),
    ] {
      let json = Data(#"{"limit":3,"settings":"\#(settings)"}"#.utf8)
      let misfit = refusal { () throws(OneRPCMisfit) in
        _ = try OneRPCWire.read(Row.self, from: json, nameOfTheWhole: "the table")
      }
      #expect(misfit?.description == why)
    }
  }

  /// README.md says it: a key is no value, and is a text of the sender's all the same.
  @Test func theKeyOfADictionaryStandsInThePlaceAsTheSenderWroteIt() {
    // a number is no index there
    for key in ["912345678", "007", "-1", "a b", "Index 3"] {
      let json = Data(#"{"text":{"\#(key)":["a",1]}}"#.utf8)
      let misfit = refusal { () throws(OneRPCMisfit) in
        _ = try OneRPCWire.read(
          [String: [String: [String]]].self, from: json, nameOfTheWhole: "the file")
      }
      #expect(
        misfit?.description == "the file: text.\(key)[1]: expected a string, found a number")
    }
    let rates = refusal { () throws(OneRPCMisfit) in
      _ = try OneRPCWire.json(of: ["rates": [7: Double.nan]], nameOfTheWhole: "the file")
    }
    #expect(
      rates?.description
        == "the file: rates.7: expected a number JSON can hold, found NaN or an infinity")
  }

  @Test func aMisfitIsPrintedWithTheNameOfTheWholeThenThePlaceWhereOneIsKnownThenTheProblem() {
    #expect(
      "\(OneRPCMisfit(place: "notes[0].id", problem: "missing", nameOfTheWhole: "the body"))"
        == "the body: notes[0].id: missing")
    #expect(
      "\(OneRPCMisfit(place: nil, problem: "not JSON", nameOfTheWhole: "the file a.json"))"
        == "the file a.json: not JSON")
  }

  /// README.md and the comment of read give the two calls for a JSON that a project decodes by a JSONDecoder of its own.
  @Test(
    arguments: [
      ("9007199254740993", 9_007_199_254_740_993, 9_007_199_254_740_993),
      ("9007199254740993.0", 9_007_199_254_740_993, 9_007_199_254_740_993),
      ("900719925474099300e-2", 9_007_199_254_740_993, 9_007_199_254_740_993),
      ("18446744073709551615", UInt64.max, nil), ("18446744073709551616", nil, nil),
      ("9223372036854775807", 9_223_372_036_854_775_807, Int64.max),
      ("-9223372036854775808", nil, Int64.min), ("-9223372036854775809", nil, nil),
      ("0", 0, 0), ("-1", nil, -1), ("5.5", nil, nil), ("9007199254740992.5", nil, nil),
      ("4503599627370497.5", nil, nil), ("5.\(String(repeating: "9", count: 50))", nil, nil),
      // the fraction begins past the digits that a Decimal holds, and is dropped
      (
        "9007199254740993.\(String(repeating: "0", count: 30))1", 9_007_199_254_740_993,
        9_007_199_254_740_993
      ),
      ("1e100", nil, nil),
    ] as [(String, UInt64?, Int64?)])
  func aDecimalKeepsEachIntegerOf64BitsAndNoOtherIsMadeOneButForAFractionPastItsDigits(
    number: String, unsigned: UInt64?, signed: Int64?
  ) throws {
    let id = try JSONDecoder().decode(ID.self, from: Data(number.utf8))
    #expect(id.unsigned == unsigned)
    #expect(id.signed == signed)
  }

  /// Each ends the process where a decoder reads it as an Int128, and the first three as an Int64 or a UInt64 too.
  @Test(arguments: [
    "0.\(String(repeating: "0", count: 115))9007199254740993e131",
    "9007199254740993\(String(repeating: "0", count: 200))E-200",
    "0.\(String(repeating: "0", count: 91))\(String(repeating: "9", count: 38))e107",
    "9007199254740993\(String(repeating: "0", count: 150))e-130",
    "0.\(String(repeating: "0", count: 127))12345678901234567e150",
  ])
  func aDecimalIsRefusedWhereAnIntegerOf64BitsOrMoreEndsTheProcess(number: String) {
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(ID.self, from: Data(number.utf8))
    }
  }

  /// Why README.md has a whole number read as a Decimal.
  @Test func aDoubleGivesAnotherIntegerFrom2ToThe53OnAndOneOfAFractionBelowIt() throws {
    func read(_ number: String) throws -> Int? {
      Int(exactly: try JSONDecoder().decode(Double.self, from: Data(number.utf8)))
    }
    #expect(try read("9007199254740991") == 9_007_199_254_740_991)
    #expect(try read("9007199254740993") == 9_007_199_254_740_992)
    #expect(try read("4503599627370497.5") == 4_503_599_627_370_498)
  }
}
