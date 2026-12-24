import App
import Foundation
import Testing

private let misfitOfTooManyMarks = OneRPCMisfit(
  place: nil, problem: "more than 30 combining marks in a row", nameOfTheWhole: "the body")
private let misfitOfAKeyOfTooManyMarks = OneRPCMisfit(
  place: nil, problem: "a key with more than 30 combining marks in a row",
  nameOfTheWhole: "the body")
private let misfitOfNoJSON = OneRPCMisfit(
  place: nil, problem: "not JSON, or a number its field cannot hold", nameOfTheWhole: "the body")

private func acute(_ count: Int) -> String { String(repeating: "\u{301}", count: count) }

/// The processor's time that work takes. A bound of time is held against it, as a clock on the wall measures how busy the
/// machine is too: beside other work it told ten times and more of what the same test had taken alone. The time is that
/// of the thread this is called on, which the work does not leave, as it is not async.
private func processorTime(of work: () -> Void) throws -> Duration {
  func spent() throws -> Duration {
    var time = timespec()
    try #require(unsafe clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0)
    return .seconds(time.tv_sec) + .nanoseconds(time.tv_nsec)
  }
  let start = try spent()
  work()
  return try spent() - start
}

private struct Answering: OneRPCSignedOutTransport, OneRPCSignedInTransport {
  let answer: OneRPCResponse

  func send(_ request: OneRPCRequest) async throws(Never) -> OneRPCResponse { answer }
}

/// Whether an object has the key of 31 marks.
private struct HasKeyOfMarks: Decodable {
  let isFound: Bool

  init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: Step.self)
    isFound = fields.contains(.key(acute(31)))
  }
}

struct CostlyTextTests {
  /// What whyCostly(text:) counts of a scalar is what Foundation decomposes it to. A later Unicode's scalar that becomes
  /// marks and is not counted so fails here: it is added to marks(of:) in Sources/Runtime/API/Runtime.swift.
  @Test func eachScalarOfUnicodeCountsAsTheMarksItBecomesWhereItBecomesNothingElse() {
    /// Each scalar that is not marks alone ends a run: between two runs of 15 it would make one of more than 30.
    func between(_ scalars: [Unicode.Scalar]) -> String {
      acute(15) + scalars.map { String($0) + acute(15) }.joined()
    }
    var asMarks = 0
    var others: [Unicode.Scalar] = []
    for scalar in (0...0x10FFFF as ClosedRange<UInt32>).lazy.compactMap(Unicode.Scalar.init) {
      let decomposed = String(scalar).decomposedStringWithCanonicalMapping.unicodeScalars
      guard decomposed.allSatisfy({ $0.properties.canonicalCombiningClass != .notReordered })
      else {
        others.append(scalar)
        continue
      }
      asMarks += 1
      let code = String(scalar.value, radix: 16)
      let count = decomposed.count
      let rest = acute(30 - count)
      #expect(
        OneRPCWire.whyCostly(text: rest + String(scalar), nameOfTheWhole: "the body") == nil,
        "U+\(code) is \(count)")
      #expect(
        OneRPCWire.whyCostly(text: rest + "\u{301}" + String(scalar), nameOfTheWhole: "the body")
          == misfitOfTooManyMarks,
        "U+\(code) is \(count)")
      // a text of 30 bytes is not looked at
      #expect(count <= String(scalar).utf8.count, "U+\(code)")
    }
    #expect(asMarks > 900)
    #expect(others.count > 1_100_000)
    for start in stride(from: 0, to: others.count, by: 10_000) {
      let some = Array(others[start..<min(start + 10_000, others.count)])
      guard OneRPCWire.whyCostly(text: between(some), nameOfTheWhole: "the body") != nil else {
        continue
      }
      for scalar in some
      where OneRPCWire.whyCostly(text: between([scalar]), nameOfTheWhole: "the body") != nil {
        Issue.record(
          "whyCostly(text:) refuses 15 marks, U+\(String(scalar.value, radix: 16)) and 15 marks, and is to give nil, as a scalar that is no mark ends the run"
        )
      }
    }
  }

  @Test func aRunOf30MarksPassesAndOneOf31DoesNot() {
    #expect(OneRPCWire.whyCostly(text: "", nameOfTheWhole: "the body") == nil)
    #expect(OneRPCWire.whyCostly(text: acute(30), nameOfTheWhole: "the body") == nil)
    #expect(
      OneRPCWire.whyCostly(text: acute(30) + "a" + acute(30), nameOfTheWhole: "the body") == nil)
    #expect(
      OneRPCWire.whyCostly(text: acute(31), nameOfTheWhole: "the body") == misfitOfTooManyMarks)
    #expect(
      OneRPCWire.whyCostly(text: "a" + acute(31) + "a", nameOfTheWhole: "the body")
        == misfitOfTooManyMarks)
  }

  /// U+1F82 is a letter and three marks, and U+0344, U+0F73, U+0F75 and U+0F81 are two marks each, though the class of the
  /// last three is 0.
  @Test func aLetterWithItsMarksEndsARunAndAScalarThatIsTwoMarksCountsAsTwo() {
    #expect(
      OneRPCWire.whyCostly(text: acute(30) + "\u{1F82}" + acute(30), nameOfTheWhole: "the body")
        == nil)
    #expect(
      OneRPCWire.whyCostly(text: "\u{1F82}" + acute(31), nameOfTheWhole: "the body")
        == misfitOfTooManyMarks)
    for two in ["\u{344}", "\u{F73}", "\u{F75}", "\u{F81}"] {
      #expect(
        OneRPCWire.whyCostly(text: String(repeating: two, count: 15), nameOfTheWhole: "the body")
          == nil)
      #expect(
        OneRPCWire.whyCostly(text: String(repeating: two, count: 16), nameOfTheWhole: "the body")
          == misfitOfTooManyMarks)
      let key = #"{"\#(String(repeating: two, count: 16))":1}"#
      #expect(
        OneRPCWire.whyCostly(json: key, nameOfTheWhole: "the body") == misfitOfAKeyOfTooManyMarks)
    }
  }

  /// The decoder does not read the key with \q, which is in an object no type names, and reads those beside it. In the
  /// last the decoder steps over ABC\ after the \u, so the quote after them ends the string and KEY is a key.
  @Test(arguments: [
    (#"{"KEY":1}"#, misfitOfAKeyOfTooManyMarks),
    (#" [ {"a":"\\","b":{"a":[],"KEY" : 1}} ] "#, misfitOfAKeyOfTooManyMarks),
    (#"{"a":"\\\"","KEY":1}"#, misfitOfAKeyOfTooManyMarks),
    ("{\"a\":1,\"KEY\"\t\r\n:1}", misfitOfAKeyOfTooManyMarks),
    (#"{"KEY":1,"KEY":2}"#, misfitOfAKeyOfTooManyMarks),
    (#"{"a":{"é":1},"aKEYb":1}"#, misfitOfAKeyOfTooManyMarks),
    (#"{"a":{"\qabcdefghijklmnopqrstuvwxyz01234":1},"KEY":1}"#, misfitOfAKeyOfTooManyMarks),
    (#"{"id":"n1","x":"\uABC\","KEY":1}"#, misfitOfNoJSON),
  ])
  func aKeyIsFoundWhereverItStands(json: String, why: OneRPCMisfit) {
    for run in [
      acute(31), String(repeating: #"\u0301"#, count: 31), acute(1) + #"\u0316"# + acute(29),
      // U+1E8D0, a mark that JSON's escapes write as two
      String(repeating: "\u{1E8D0}", count: 31), String(repeating: #"\uD83A\uDCD0"#, count: 31),
    ] {
      let written = json.replacing("KEY", with: run)
      #expect(OneRPCWire.whyCostly(json: written, nameOfTheWhole: "the body") == why, "\(json)")
      // of a Data that does not begin at 0
      let slice = Data("  \(written)".utf8).dropFirst(2)
      #expect(OneRPCWire.whyCostly(json: slice, nameOfTheWhole: "the body") == why, "\(json)")
    }
    let taken = json.replacing("KEY", with: acute(30))
    #expect(
      OneRPCWire.whyCostly(json: taken, nameOfTheWhole: "the body")
        == (why == misfitOfNoJSON ? misfitOfNoJSON : nil), "\(json)"
    )
  }

  /// The pass and the decoder have to end each string at the same quote. Each text of these characters, after its
  /// beginning, stands before a key of 31 marks, and wherever the decoder finds that key, the pass has refused the JSON.
  /// The shortest that hides it from a pass with no look at the four after \u is six long, which the second row does not
  /// reach and the third does.
  @Test(arguments: [
    ("", #"\"ua"#, 7), ("", "\\\"u1,:{}\n", 5), (#"\u"#, "\\\"u1,:{}\n", 4),
  ])
  func noStringBeforeAKeyHidesItFromThePass(beginning: String, characters: String, most: Int) {
    let decoder = JSONDecoder()
    var found = 0
    var hidden: [String] = []
    var texts = [beginning]
    for length in 0...most {
      for text in texts {
        let json = Data(#"{"x":"\#(text)","\#(acute(31))":1}"#.utf8)
        guard (try? decoder.decode(HasKeyOfMarks.self, from: json))?.isFound == true else {
          continue
        }
        found += 1
        if OneRPCWire.whyCostly(json: json, nameOfTheWhole: "the body") == nil {
          hidden.append(text)
        }
      }
      if length < most {
        texts = texts.flatMap { text in characters.unicodeScalars.map { text + String($0) } }
      }
    }
    #expect(found > 1000)
    #expect(hidden.isEmpty, "after \(hidden.count) texts, the first \(hidden.prefix(5))")
  }

  /// No schema's key has so many: a type of the project's own may.
  @Test func aValueWithSuchAKeyIsNotWritten() throws {
    let error = try #require(throws: EncodingError.self) {
      try OneRPCWire.json(of: [acute(31): 1])
    }
    #expect(
      OneRPCWire.whyUnwritten(error, nameOfTheWhole: "the body") == misfitOfAKeyOfTooManyMarks)
    #expect(try OneRPCWire.json(of: ["a": 1]) == Data(#"{"a":1}"#.utf8))
  }

  /// Keys that may hold too many marks are read together, and the run of one does not go on in the next.
  @Test func theMarksOfTwoKeysAreNotCountedAsOneRun() {
    #expect(
      OneRPCWire.whyCostly(
        json: #"{"\#(acute(30))":1,"\#(acute(30))a":1}"#, nameOfTheWhole: "the body") == nil)
  }

  @Test(arguments: [
    #"\u"#, #"\u12"#, #"\u123g"#, #"\u 123"#, #"\u12\n"#, #"\u+123"#, "\\u12\u{E9}",
  ])
  func aJSONWithAnEscapeOfNoFourHexDigitsIsNone(escape: String) {
    #expect(
      OneRPCWire.whyCostly(json: #"{"id":"n1","x":"\#(escape)"}"#, nameOfTheWhole: "the body")
        == misfitOfNoJSON)
    #expect(
      OneRPCWire.whyCostly(json: #"{"id":"n1","\#(escape)":1}"#, nameOfTheWhole: "the body")
        == misfitOfNoJSON)
  }

  /// The decoder says of each what it is, where it is asked for: both step over the same bytes there.
  @Test(arguments: [#"\u12aF"#, #"\uD83D"#, #"\q"#, #"\\u12"#])
  func anotherEscapeIsLeftToTheDecoder(escape: String) {
    #expect(
      OneRPCWire.whyCostly(json: #"{"id":"n1","x":"\#(escape)"}"#, nameOfTheWhole: "the body")
        == nil)
  }

  @Test func aValueIsNoKey() {
    let run = acute(1000)
    for json in [
      #""\#(run)""#, #"["\#(run)",{"a":"\#(run)"}]"#, #"{"a":"\":\#(run)","b":"\#(run)\":"}"#,
    ] {
      #expect(OneRPCWire.whyCostly(json: json, nameOfTheWhole: "the body") == nil)
    }
  }

  /// Foundation reads each, but UTF-32 with the mark FF FE 00 00, and a look at the bytes of UTF-8 sees no key in it.
  @Test(arguments: [
    String.Encoding.utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian, .utf32BigEndian,
  ])
  func aJSONInAnotherEncodingIsNone(encoding: String.Encoding) throws {
    for json in ["{}", #"{"id":"n1"}"#, #"{"\#(acute(31))":1}"#, #""筆記""#] {
      for mark in ["", "\u{FEFF}"] {
        let bytes = try #require((mark + json).data(using: encoding))
        #expect(OneRPCWire.whyCostly(json: bytes, nameOfTheWhole: "the body") == misfitOfNoJSON)
      }
      #expect(
        OneRPCWire.whyCostly(json: Data(("\u{FEFF}" + json).utf8), nameOfTheWhole: "the body")?
          .problem
          != misfitOfNoJSON.problem)
    }
  }

  /// It is no JSON, wherever the byte stands, though Foundation reads one in a value that no type names.
  @Test func aJSONWithAZeroByteIsNone() {
    #expect(
      OneRPCWire.whyCostly(json: "{\"id\":\"n1\",\"x\":\"a\u{0}b\"}", nameOfTheWhole: "the body")
        == misfitOfNoJSON)
    #expect(
      OneRPCWire.whyCostly(json: #"{"id":"n1","x":"a\u0000b"}"#, nameOfTheWhole: "the body") == nil)
  }

  /// The string before the colons is read once: read for each, it takes more than ten times the bound, and
  /// 1 GB of memory. What it takes now is less than a tenth of the bound.
  @Test func whatIsNoJSONIsLookedAtInATimeThatGrowsWithItsSizeAlone() throws {
    let string = "\"" + String(repeating: "я", count: 50_000) + "\""
    let json = string + String(repeating: ":", count: 10_000)
    let time = try processorTime {
      #expect(OneRPCWire.whyCostly(json: json, nameOfTheWhole: "the body") == nil)
    }
    #expect(time < .milliseconds(700))
  }

  @Test(arguments: [200, 409])
  func anAnswerWithSuchAKeyOrInAnotherEncodingIsNotRead(status: Int) async throws {
    let body = #"{"name":"n","since":0,"code":"","message":"","retryAfter":0,"\#(acute(31))":1}"#
    for (bytes, why) in [
      (Data(body.utf8), misfitOfAKeyOfTooManyMarks),
      (try #require(body.data(using: .utf16LittleEndian)), misfitOfNoJSON),
    ] {
      let answer = OneRPCResponse(status: status, body: bytes)
      await #expect(
        throws: OneRPCCallError<Never>.unreadableAnswer(
          method: "WhoAmI", response: answer, why: why)
      ) {
        try await Answering(answer: answer).whoAmI()
      }
    }
  }
}
