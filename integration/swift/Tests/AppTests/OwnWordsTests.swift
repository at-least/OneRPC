import App
import Foundation
import Testing

private let noEnglish = "has no text in en"
private let tooManyMarks = "more than 30 combining marks in a row"

/// A type of a project's own that says itself what is wrong: a story with no text in English, or with a tag that is not
/// to be compared.
private struct Story: Decodable {
  private enum CodingKeys: CodingKey { case tag, text }

  let text: [String: String]

  init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    let tag = try fields.decodeIfPresent(String.self, forKey: .tag) ?? ""
    if let why = OneRPCWire.whyCostly(text: tag, nameOfTheWhole: "the tag") {
      throw OneRPCWire.decodingError(
        at: fields.codingPath + [CodingKeys.tag], problemThatMayBeLogged: why.problem)
    }
    text = try fields.decode([String: String].self, forKey: .text)
    guard text["en"] != nil else {
      throw OneRPCWire.decodingError(
        at: decoder.codingPath, problemThatMayBeLogged: noEnglish)
    }
  }
}

private struct Collection: Decodable {
  let stories: [Story]
}

private struct Library: Decodable {
  let collections: [Collection]
  let origin: API.Origin?
}

/// Catches what its story threw and throws one with words of its own, which quote the story, and the underlying error that
/// it caught, as a type does that adds what it knows.
private struct Retold: Decodable {
  private enum CodingKeys: CodingKey { case story }

  init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    do {
      _ = try fields.decode(Story.self, forKey: .story)
    } catch DecodingError.dataCorrupted(let context) {
      throw DecodingError.dataCorrupted(
        .init(
          codingPath: [CodingKeys.story],
          debugDescription: "of 912345678: \(context.debugDescription)",
          underlyingError: context.underlyingError))
    }
  }
}

private func refusal<Value: Decodable>(_: Value.Type, of json: String) -> OneRPCMisfit? {
  refusal { () throws(OneRPCMisfit) in
    _ = try OneRPCWire.read(
      Value.self, from: Data(json.utf8), nameOfTheWhole: "the library")
  }
}

/// What a type's own init(from:) says of itself, by OneRPCWire.decodingError(at:problemThatMayBeLogged:).
struct OwnWordsTests {
  private let good = #"{"text":{"en":"a"}}"#
  private let bad = #"{"text":{"de":"912345678"}}"#

  private func library(stories: String, origin: String = "null") -> String {
    #"{"collections":[{"stories":[\#(stories)]}],"origin":\#(origin)}"#
  }

  @Test func theWordsAreToldWithThePlaceInsideAListAndAnObject() {
    let json = library(stories: "\(good),\(good),\(good),\(bad)")
    let misfit = refusal(Library.self, of: json)
    #expect(
      misfit
        == OneRPCMisfit(
          place: "collections[0].stories[3]", problem: noEnglish, nameOfTheWhole: "the library"))
    #expect(misfit?.description == "the library: collections[0].stories[3]: has no text in en")
    #expect(
      refusal([Story].self, of: "[\(good),\(bad)]")?.description == "the library: [1]: \(noEnglish)"
    )
    #expect(refusal(Library.self, of: library(stories: good)) == nil)
  }

  @Test func theWordsOfTheWholeAreToldByItsName() {
    let misfit = refusal(Story.self, of: bad)
    #expect(
      misfit == OneRPCMisfit(place: nil, problem: noEnglish, nameOfTheWhole: "the library"))
    #expect(misfit?.description == "the library: has no text in en")
  }

  /// A schema's type holds types of the schema alone. The one of them that says something of itself is a known value,
  /// whose words go the same way.
  @Test func aTextThatIsNotToBeComparedIsToldAtItsFieldInATypeOfTheProjectsAndInOneOfTheSchemas() {
    let marks = String(repeating: "\u{301}", count: 31)
    #expect(
      refusal(
        Library.self, of: library(stories: #"\#(good),{"tag":"\#(marks)","text":{"en":"a"}}"#))?
        .description == "the library: collections[0].stories[1].tag: \(tooManyMarks)")
    #expect(
      refusal(
        Library.self,
        of: library(
          stories: good, origin: #"{"app":"\#(marks)","others":[],"reason":{"word":"in"}}"#))?
        .description == "the library: origin.app: \(tooManyMarks)")
  }

  @Test func toAnotherDecoderItIsADecodingErrorWithTheWordsAndThePath() throws {
    let json = Data(library(stories: "\(good),\(bad)").utf8)
    let error = try #require(throws: DecodingError.self) {
      try JSONDecoder().decode(Library.self, from: json)
    }
    guard case .dataCorrupted(let context) = error else {
      Issue.record("the story threw \(error), and is to throw DecodingError.dataCorrupted")
      return
    }
    #expect(context.debugDescription == noEnglish)
    #expect(
      context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }
        == ["collections", "0", "stories", "1"])
  }

  /// What stands around the words is each system's own. The runtime's refusals of a time and of an enum of structs are made
  /// as a type's own is.
  @Test func whoPrintsTheErrorOfAnotherDecoderReadsTheWordsOnceAndNoNameOfTheRuntimesOwn() throws {
    func thrown<Value: Decodable>(by _: Value.Type, of json: String) throws -> DecodingError {
      try #require(throws: DecodingError.self) {
        try JSONDecoder().decode(Value.self, from: Data(json.utf8))
      }
    }
    for (error, words) in [
      (try thrown(by: Story.self, of: bad), noEnglish),
      (
        try thrown(by: API.Catalog.self, of: #"{"updated":1.5,"title":"","albums":[]}"#),
        "expected a time as the milliseconds since 1970, in the years -9999 to 9999, found another number"
      ),
      (
        try thrown(by: API.Attachment.self, of: "{}"),
        "expected an object with one of the keys (link, photo, shelves, in, init, val, hashValue, serializer, descriptor, value, encode), found none of them"
      ),
    ] {
      guard case .dataCorrupted(let context) = error, let mark = context.underlyingError else {
        Issue.record("\(error) is to be a dataCorrupted with an underlying error")
        continue
      }
      for printed in ["\(error)", String(reflecting: error)] {
        #expect(printed.components(separatedBy: words).count == 2, "\(printed)")
        #expect(!printed.contains("\(type(of: mark))"), "\(printed)")
        #expect(printed.contains("none, as OneRPCWire made this error itself"), "\(printed)")
      }
      #expect(context.debugDescription == words)
    }
  }

  /// The mark vouches for the words that decodingError(at:problemThatMayBeLogged:) was given, and for none of an error that
  /// it was put into.
  @Test func theWordsThatWereVouchedForAreToldOfAnErrorThatTookTheirMarkAndHasWordsOfItsOwn() {
    #expect(
      refusal(Retold.self, of: #"{"story":\#(bad)}"#)
        == OneRPCMisfit(place: "story", problem: noEnglish, nameOfTheWhole: "the library"))
  }

  /// Another's words may quote the value, so they are told of no error but that call's.
  @Test func anotherDecodingErrorIsToldByItsPlaceAndNoneOfItsWords() {
    let another = DecodingError.dataCorrupted(
      .init(codingPath: [Step.key("a"), .index(1)], debugDescription: "912345678 is no code"))
    #expect(
      refusal(of: #"{"a":[1,2]}"#, whoseTypeThrows: another)
        == OneRPCMisfit(
          place: "a[1]", problem: "a value the field cannot hold", nameOfTheWhole: "the body"))
  }
}
