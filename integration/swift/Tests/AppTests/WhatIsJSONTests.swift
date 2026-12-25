import App
import Foundation
import Testing

/// Asks for each key and each value of a JSON.
private struct Whole: Decodable {
  init(from decoder: any Decoder) throws {
    do {
      let fields = try decoder.container(keyedBy: Step.self)
      for key in fields.allKeys { _ = try fields.decode(Whole.self, forKey: key) }
      return
    } catch DecodingError.typeMismatch {}
    do {
      var items = try decoder.unkeyedContainer()
      while !items.isAtEnd { _ = try items.decode(Whole.self) }
      return
    } catch DecodingError.typeMismatch {}
    let value = try decoder.singleValueContainer()
    if value.decodeNil() { return }
    do {
      _ = try value.decode(Bool.self)
      return
    } catch DecodingError.typeMismatch {}
    do { _ = try value.decode(String.self) } catch DecodingError.typeMismatch {
      // some zeros, as 0e1, Foundation reads as a Decimal and as no Double
      do { _ = try value.decode(Double.self) } catch { _ = try value.decode(Decimal.self) }
    }
  }
}

private struct Named: Decodable { let id: String }
private struct Field<Value: Decodable>: Decodable { let x: Value }

private func refusal<Value: Decodable>(_: Value.Type, of json: Data) -> OneRPCMisfit? {
  refusal { () throws(OneRPCMisfit) in
    _ = try OneRPCWire.read(Value.self, from: json, nameOfTheWhole: "the body")
  }
}

private func refusal<Value: Decodable>(_: Value.Type, of json: String) -> OneRPCMisfit? {
  refusal(Value.self, of: Data(json.utf8))
}

private func misfit(_ problem: String) -> OneRPCMisfit {
  OneRPCMisfit(place: nil, problem: problem, nameOfTheWhole: "the body")
}

private let notJSON = misfit("not JSON")
private let endsTooEarly = misfit("not JSON: it ends too early")
private let halfOfACharacter = misfit("a string with half of a character")
private let noDouble = OneRPCMisfit(
  place: "x", problem: "expected a number a Double holds, found another number",
  nameOfTheWhole: "the body")

struct WhatIsJSONTests {
  /// Where a string of this content is not refused as why: what the decoder refuses in a string that it is asked for alone,
  /// read refuses in each, of a field, under a key that no type names, in a key, in a key of an object that is not looked
  /// into, and where the string is the whole.
  private func places(whereAStringOf content: [UInt8], isNotRefusedAs why: OneRPCMisfit) -> [String]
  {
    let string = Data([0x22] + content + [0x22])
    var places: [String] = []
    if (try? JSONDecoder().decode(String.self, from: string)) != nil {
      places.append("the decoder itself")
    }
    for (before, after) in [
      (#"{"id":"#, "}"), (#"{"id":"n1","x":"#, "}"), (#"{"id":"n1","#, ":1}"),
      (#"{"id":"n1","x":[{"#, ":1}]}"), ("", ""),
    ] {
      let json = Data(before.utf8) + string + Data(after.utf8)
      if refusal(Named.self, of: json) != why { places.append("a struct after \(before)") }
      if refusal(AnyJSON.self, of: json) != why { places.append("any JSON after \(before)") }
    }
    return places
  }

  @Test(arguments: [
    #"\q"#, #"\'"#, #"\U0041"#, #"\x41"#, "\\\n", #"\u"#, #"\u12"#, #"\u123g"#, #"\u 123"#,
    #"\u12\n"#, #"\u+123"#, "\\u12\u{E9}", #"\n\q"#, "\u{1}", "a\tb", "a\nb", "\r", "\u{1F}",
  ])
  func anEscapeThatJSONLacksAndAControlCharacterAreNotJSONWhereverTheyStand(content: String) {
    #expect(places(whereAStringOf: Array(content.utf8), isNotRefusedAs: notJSON) == [])
  }

  /// Bytes that begin no character, one cut off, one spelled too long, half of one and one past U+10FFFF.
  @Test(
    arguments: [
      [0x80], [0xFF], [0x61, 0xC3], [0xE2, 0x82], [0xC0, 0xAF], [0xED, 0xA0, 0xBD],
      [0xF4, 0x90, 0x80, 0x80],
    ] as [[UInt8]])
  func bytesThatAreNoUTF8AreNotJSONWhereverTheyStand(content: [UInt8]) {
    #expect(places(whereAStringOf: content, isNotRefusedAs: notJSON) == [])
  }

  @Test(arguments: [
    #"\uD83D"#, #"\uDE00"#, #"\uD83Dx"#, #"\uD83D\n"#, #"\uD83D\u0041"#, #"\uDE00\uD83D"#,
    #"\uD83D\uD83D\uDE00"#, #"\uD83D\uDE00\ude00"#,
  ])
  func aStringWithHalfOfACharacterIsToldInTypeScriptsWordsWhereverItStands(content: String) {
    #expect(places(whereAStringOf: Array(content.utf8), isNotRefusedAs: halfOfACharacter) == [])
  }

  /// As TypeScript says it, which parses a text before it looks at its strings.
  @Test(arguments: [
    #"{"x":"\uD83D"]"#, #"["\uD83Dx\q"]"#, #"["\uD83D","\q"]"#, #"["\uD83D",01]"#,
    #"nope "\uD83D""#,
    #"["\uD83D\u12"]"#,
  ])
  func aTextWithHalfOfACharacterThatIsNoJSONForSomethingElseIsToldAsNone(json: String) {
    #expect(refusal(AnyJSON.self, of: json) == notJSON)
  }

  @Test func eachEscapeThatJSONHasIsRead() throws {
    let text = #"\"\\\/\b\f\n\r\t\u0041\u00e9\u00E9\u0000\uFFFF\uD83D\uDE00\ud83d\ude00\\u12\\q é😀"#
    let read = "\"\\/\u{8}\u{C}\n\r\tA\u{E9}\u{E9}\u{0}\u{FFFF}😀😀\\u12\\q é😀\u{7F}"
    let json = Data("{\"id\":\"\(text)\u{7F}\",\"\(text)\":[\"\(text)\"]}".utf8)
    #expect(try OneRPCWire.read(Named.self, from: json, nameOfTheWhole: "the body").id == read)
    #expect(refusal(AnyJSON.self, of: json) == nil)
  }

  @Test(arguments: [
    "01", "-01", "00", "-", "--1", "1-1", "1.", "-1.", "1.e5", "1e", "1e+", "1E-", "1.5.5", "1e5.5",
    "1e5e5", "0x1",
  ])
  func aNumberThatJSONSpellsOtherwiseIsNotJSON(number: String) {
    #expect(refusal(Field<Int>.self, of: #"{"x":\#(number)}"#) == notJSON)
    #expect(refusal(Named.self, of: #"{"id":"n1","x":[\#(number),1]}"#) == notJSON)
    #expect(refusal(AnyJSON.self, of: number) == notJSON)
  }

  @Test(arguments: ["0", "-0", "10", "-1.05", "0.0e0", "1E+5", "1e-05", "120e2"])
  func aNumberAsJSONSpellsItIsRead(number: String) {
    #expect(refusal(Field<Double>.self, of: #"{"x":\#(number),"y":[\#(number)]}"#) == nil)
    #expect(refusal(AnyJSON.self, of: number) == nil)
  }

  /// PlaceOfANumberTests has how it is told.
  @Test func aNumberThatItsFieldCannotHoldIsToldAsOneAndNotAsNoJSON() {
    for number in ["3.5", "99999999999999999999", "1e400"] {
      let json = #"{"x":\#(number)}"#
      #expect(
        refusal(Field<Int>.self, of: json)?.description
          == "the body: x: expected a whole number from -2^63 to 2^63 - 1, found another number",
        "\(number)")
      #expect(refusal(AnyJSON.self, of: json) == nil, "\(number)")
    }
  }

  @Test func whatIsNoJSONIsToldSoBesideANumberThatItsFieldCannotHoldToo() {
    for json in [
      #"{"x":3.5]"#, #"{"x":3.5,"y":"\q"}"#, #"{"x":3.5,"y":01}"#, #"{"x":3.5,"y":tru}"#,
    ] {
      #expect(refusal(Field<Int>.self, of: json) == notJSON, "\(json)")
    }
  }

  @Test(arguments: [
    "}", "]", "[}", "{]", "[1]]", #"{"x":1}}"#, #"{"x":[1}"#, #"{"x":[1}]"#, "[[1}", "[1]]]{",
    "tru", "nul", "NaN", "a", "'a'", "{x:1}", "{1:1}", "[1 1]", "[1,,1]", "[,1]",
    #"{"x":1 "y":1}"#, "{} {}", "1 1", " ", "/**/1", "[1\u{B}]", "[1\u{A0}]", "+1", ".5",
  ])
  func aTextThatIsNoJSONIsToldSoWhateverIsAskedOfIt(json: String) {
    #expect(refusal(AnyJSON.self, of: json) == notJSON)
    #expect(refusal(Field<Int>.self, of: json) == notJSON)
  }

  /// Cut inside an object, an array, a value, an escape or a character of one, a key, a word and a number. What was read of
  /// each before the cut is no matter: a half of a character, a number that does not fit.
  @Test(arguments: [
    "{", "[", #"{"x""#, #"{"x":"#, #"{"x":1"#, #"{"x":1,"#, #"{"y":[1,{"z":[]}"#, #"{"x":[1,2"#,
    #"{"x":"a"#, #"{"x":"1"#, #"{"x":"a\"}"#, #"{"x":"a\"#, #"{"x":"\u12"#, #"{"x":"\uD83D"#,
    #"{"x":"\uD83D""#, #"{"x"#, #"{"x":tru"#, #"{"x":3.5"#, #"{"x":3."#, #"{"x":-"#,
    #"["\uABC\"]"#, #"""#, #"{"id":"\q"#, #"{"x":01"#,
  ])
  func aTextThatEndsWithSomethingOpenIsToldAsEndingTooEarly(json: String) {
    #expect(refusal(AnyJSON.self, of: json) == endsTooEarly)
    #expect(refusal(Field<Int>.self, of: json) == endsTooEarly)
    #expect(endsTooEarly.description == "the body: not JSON: it ends too early")
  }

  /// The same texts stand in Kotlin's ReadTest and in TypeScript's APIClient.test.ts. Nothing was cut off of such a text: a
  /// quote is missing before a word, or stands in a string with no escape, or a comma or a colon is missing, or white space
  /// that JSON has not stands before it.
  @Test(arguments: [
    #"{"authToken":tok"}"#, #"{"a":"b"c"}"#, #"{"a" "b"#, "{\"a\"\n\"b", #"{"a":"b" "c"#, #"["a"""#,
    #"{"a":1""#,
    #"{"a":{}"b"#, #"[[]"b"#, #""a" "b"#, "[\u{0C}\"b",
  ])
  func aTextWithAQuoteWhereNoStringBeginsIsNotToldAsEndingTooEarly(json: String) {
    #expect(refusal(AnyJSON.self, of: json) == notJSON)
    #expect(refusal(Field<Int>.self, of: json) == notJSON)
  }

  /// The same texts stand in Kotlin's ReadTest and in TypeScript's APIClient.test.ts. Nothing was cut off of such a text: an
  /// object or an array stands after a value, a word or a key's {, where JSON has none.
  @Test(arguments: [
    #"{"a":1}{"b":"#, #"["a"{"#, #"["a"["#, #"{"a":"b"["#, #"{"a"{"#, "{{", "{[", "[1[", "[] {",
    "[tru{", "{}\n[",
    "[\u{0C}{",
  ])
  func aTextWithABracketWhereNoValueBeginsIsNotToldAsEndingTooEarly(json: String) {
    #expect(refusal(AnyJSON.self, of: json) == notJSON)
    #expect(refusal(Field<Int>.self, of: json) == notJSON)
  }

  @Test func ofAQuoteWhereNoStringBeginsAndADepthPastTheBoundTheFirstIsTold() {
    let open = String(repeating: "[", count: 100_000)
    #expect(refusal(AnyJSON.self, of: #"{"authToken":tok","x":"# + open) == notJSON)
    #expect(refusal(AnyJSON.self, of: open + #""a" "b"#)?.problem == "nested deeper than 64")
  }

  /// White space may stand before a string, and at the end of what was cut off. Before all of it Foundation takes a byte
  /// order mark.
  @Test(arguments: [
    #"{"a":"b"#, #"{"a":"#, #"{"a":"b","#, "{\"a\":\"b\", \t\r\n", "{\"a\": \t\r\n", " \t\r\n\"b",
    "[ \t\r\n\"b",
    "{ \t\r\n\"a", "{\"a\" : \t\r\n\"b", "[1, \t\r\n\"b", "\u{FEFF}\"b", "\u{FEFF} [\"b",
    " \t\r\n{", " \t\r\n[", "{\"a\": \t\r\n{", "{\"a\": \t\r\n[", "[ \t\r\n{", "[ \t\r\n[",
    "[1, \t\r\n{",
    "[1, \t\r\n[", "\u{FEFF}{", "\u{FEFF} [",
  ])
  func aTextThatWasCutOffWithWhiteSpaceInItIsToldAsEndingTooEarly(json: String) {
    #expect(refusal(AnyJSON.self, of: json) == endsTooEarly)
    #expect(refusal(Field<Int>.self, of: json) == endsTooEarly)
  }

  /// Beside JSON Foundation takes a byte order mark before it, and a comma after the last field or item.
  @Test func anObjectAndAnArrayAreReadWhereAValueBeginsAndWithWhatFoundationTakesBesideJSON() {
    for json in [
      "\u{FEFF}{}", "\u{FEFF} [{},[]]", " \t\r\n{\"a\": \t\r\n[ \t\r\n{}, \t\r\n[]]}", "[{},]",
      "{\"a\":[[],],}",
    ] {
      #expect(refusal(AnyJSON.self, of: json) == nil, "\(json.debugDescription)")
    }
  }

  @Test func aStringAloneIsReadWithAByteOrderMarkAndWhiteSpaceBeforeIt() {
    for json in [#""a""#, " \t\r\n\"a\" ", "\u{FEFF}\"a\"", "\u{FEFF} \"a\""] {
      #expect(refusal(String.self, of: json) == nil, "\(json.debugDescription)")
    }
  }

  @Test func aTextThatIsCutInACharacterIsToldAsEndingTooEarly() {
    let whole = Data(#"{"id":"筆記"}"#.utf8)
    for length in 1..<whole.count {
      #expect(refusal(Named.self, of: whole.prefix(length)) == endsTooEarly, "\(length) bytes")
    }
    #expect(refusal(Named.self, of: whole) == nil)
  }

  /// README.md says it. A fault in a string or a number is one once that string or number has ended.
  @Test(arguments: [
    #"{"id":"\q","#, #"{"x":01,"#, "{\"x\":\u{0}", "{\"x\":\"a\u{0}", "{\"x\":\"a\nb", "[N",
  ])
  func ofATextThatEndsTooEarlyAFaultBeforeItsEndIsTold(json: String) {
    #expect(refusal(AnyJSON.self, of: json) == notJSON)
  }

  /// README.md names a zero of each kind. Of the characters that are left once Foundation has looked at a number four at a
  /// time, it takes a digit after the e for one of the number itself.
  @Test func someZerosWithAnExponentAreReadAsNoDouble() {
    for zero in ["0e1", "0E1", "0e5", "0.00e5", "-0.0e5", "0.00e+5", "0.00e55", "0.000e5"] {
      #expect(refusal(Field<Double>.self, of: #"{"x":\#(zero)}"#) == noDouble, "\(zero)")
    }
    for zero in ["0", "0.0", "0e0", "0e10", "0e+1", "-0e1", "0.0e5", "0.000e50"] {
      #expect(refusal(Field<Double>.self, of: #"{"x":\#(zero)}"#) == nil, "\(zero)")
    }
  }

  /// README.md says it: the decoder takes this for every type, and so does read.
  @Test func aCommaAfterTheLastFieldOrItemAndAByteOrderMarkBeforeTheJSONAreTaken() {
    #expect(refusal(AnyJSON.self, of: "\u{FEFF}[1]") == nil)
    #expect(refusal(Field<[Int]>.self, of: #"{"x":[1,2,],}"#) == nil)
    #expect(refusal(AnyJSON.self, of: #"{"x":[1,2,],}"#) == nil)
    #expect(refusal(AnyJSON.self, of: "[1,,]") == notJSON)
  }

  /// An error of a type's own for the whole is none of the decoder's, though the JSON has a number in it.
  @Test func aValueThatATypeOfTheProjectsRefusesAsTheWholeIsToldAsNoNumberAndNoFaultOfTheJSON() {
    enum Word: String, Decodable { case a }
    let valueNotHeld = misfit("a value the field cannot hold")
    #expect(refusal(Word.self, of: #""b""#) == valueNotHeld)
    let error = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "no code"))
    #expect(refusal(of: #"{"x":3.5}"#, whoseTypeThrows: error) == valueNotHeld)
    #expect(refusal(of: "}", whoseTypeThrows: error) == notJSON)
  }

  /// Of each text made of these pieces: read with a type that asks for nothing takes it where the decoder reads each key and
  /// each value of it, and there alone. A fault that the look before the decoder passes over, and a text that it refuses
  /// and the decoder reads, fail here.
  @Test(arguments: [
    (
      #"{"x":""#, #""}"#,
      ["\\", "u", #"\uD83D"#, #"\uDE00"#, "0041", "n", "q", "\"", "\u{1}", "é"], 4
    ),
    ("[", "]", ["0", "1", ".", "-", "+", "e", ","], 5),
    ("", "", ["{", "}", "[", "]", ",", ":", #""a""#, "1", "-", "true", " "], 4),
  ])
  func aTypeThatAsksForNothingIsGivenWhereTheDecoderReadsEachValueAndThereAlone(
    before: String, after: String, pieces: [String], most: Int
  ) {
    var texts = [""]
    var taken = 0
    var refused = 0
    var differing: [String] = []
    for length in 0...most {
      for text in texts {
        let json = Data((before + text + after).utf8)
        // no bytes at all are told as another fault
        if json.isEmpty { continue }
        let isRead = (try? JSONDecoder().decode(Whole.self, from: json)) != nil
        if (refusal(AnyJSON.self, of: json) == nil) != isRead { differing.append(text) }
        if isRead { taken += 1 } else { refused += 1 }
      }
      if length < most { texts = texts.flatMap { text in pieces.map { text + $0 } } }
    }
    #expect(taken > 50)
    #expect(refused > 1000)
    #expect(differing.isEmpty, "\(differing.count) texts, the first \(differing.prefix(5))")
  }

  /// A megabyte of each, in less than a tenth of the bound: what is looked at once for each byte before it takes hours.
  @Test func aMegabyteOfStringsOrOfNumbersIsLookedAtInATimeThatGrowsWithItsSizeAlone() throws {
    func many(_ piece: String) -> String {
      String(repeating: piece, count: (1 << 20) / piece.utf8.count)
    }
    for (name, json, why) in [
      ("escapes", #"["\#(many(#"\n"#))"]"#, nil),
      ("characters in two halves", #"["\#(many(#"\uD83D\uDE00"#))"]"#, nil),
      ("half of a character last", #"["\#(many(#"\uD83D\uDE00"#))\uD83D"]"#, halfOfACharacter),
      ("a wrong escape last", #"["\#(many("a"))\q"]"#, notJSON),
      ("a string with no end", #"["\#(many(#"\""#))"#, endsTooEarly),
      ("strings of an escape", #"[\#(many(#""\n","#))1]"#, nil),
      ("letters that are not ASCII", #"["\#(many("é"))"]"#, nil),
      ("strings that are not ASCII", #"[\#(many(#""é","#))1]"#, nil),
      ("digits", "[\(many("1"))]", nil),
      ("digits and a point last", "[\(many("1")).]", notJSON),
      ("numbers", "[\(many("-1.5e1,"))1]", nil),
      ("quotes", many("\""), notJSON),
      ("points", "1\(many("."))", notJSON),
    ] as [(String, String, OneRPCMisfit?)] {
      let time = try processorTime {
        #expect(refusal(AnyJSON.self, of: json) == why, "\(name)")
      }
      #expect(time < .seconds(10), "\(name)")
    }
  }
}
