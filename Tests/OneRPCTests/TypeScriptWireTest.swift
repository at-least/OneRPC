import Testing

@testable import OneRPC

extension JSON {
  /// Each whole number past 2^53, which JavaScript's number does not hold, as one as odd below it.
  fileprivate var safe: JSON {
    switch self {
    case .integer(let whole) where whole > 1 << 53: .integer(1 << 54 - whole)
    case .list(let items): .list(items.map(\.safe))
    case .object(let fields): .object(fields.mapValues(\.safe))
    case .string, .bool, .integer, .double: self
    }
  }
}

extension WireFixture {
  static let typeScriptTestFile = "integration/typescript/test/APIWire.generated.test.ts"

  /// What JSON.parse makes of a number too small for a Double is 0, and what stands here for noDoubles refuses the rest.
  private static let tooSmall = "1e-400"
  /// JSON.parse reads a key written twice at its last, where Swift and Kotlin read an enum of structs' at its first.
  private static let repeated = #"{"link":{"url":"u"},"link":{"url":"v"}}"#
  private static let repeatedWithNull = #"{"link":{"url":"u"},"link":null}"#

  /// The type as the app builds it: a field with no value is not written.
  private func typeScriptBuilt(_ structure: Structure, setting: [String: String] = [:]) throws
    -> String
  {
    let pairs: [String] = try structure.fields.compactMap { field in
      let zero: String? =
        switch field.type.value {
        case _ where field.type.isOptional: nil
        case .wire(.string): "\"\""
        case .wire(.bool): "false"
        case .wire(.int), .wire(.int64), .wire(.double): "0"
        case .wire(.list): "[]"
        case .time: "new Date(0)"
        case .wire(.structure(let name)):
          try typeScriptBuilt(self.structure(named: .shared(name)))
        case .wire(.known): "{ unknown: \"\" }"
        case .wire(.choice(let name)):
          try choice(named: name).cases.first.map {
            "{ kind: \"\($0.name)\", value: \(try typeScriptBuilt(self.structure(named: .shared($0.structure)))) }"
          }
        }
      return (setting[field.name] ?? zero).map { "\(field.name): \($0)" }
    }
    return pairs.isEmpty ? "{}" : "{ \(pairs.joined(separator: ", ")) }"
  }

  func typeScriptTest() throws -> String {
    let texts = { (texts: [String]) in
      "[\(texts.map(Self.quoted).joined(separator: ", "))]"
    }
    let reads = { (structure: Structure, jsons: [String], value: String) in
      "  reads(OneRPCJson.\(structure.name), \(texts(jsons)), \(value));\n"
    }
    let refuses = { (structure: Structure, jsons: [String]) in
      "  refuses(OneRPCJson.\(structure.name), \(texts(jsons)));\n"
    }
    var out = Self.header
    out += #"""

      import assert from "node:assert/strict";
      import { test } from "node:test";

      import { OneRPCJson, OneRPCWireError, NoteApp, Word } from "../src/API.generated.ts";
      import type { Album, OneRPCType, Attachment } from "../src/API.generated.ts";

      /** Each text is read as value. */
      function reads<T>(type: OneRPCType<T>, texts: readonly string[], value: T): void {
        for (const json of texts) assert.equal(type.write(type.read(json, "the text"), "the value"), type.write(value, "the value"), json);
      }

      function refuses<T>(type: OneRPCType<T>, texts: readonly string[]): void {
        for (const json of texts) assert.throws(() => type.read(json, "the text"), OneRPCWireError, json);
      }

      function roundTrips<T>(type: OneRPCType<T>, json: string): void {
        assert.deepEqual(JSON.parse(type.write(type.read(json, "the text"), "the value")), JSON.parse(json));
      }

      // The names and types are the schema's: each sample has a value of its own in each field.
      test("everyTypeRoundTripsItsSample", () => {

      """#
    for structure in structures {
      out +=
        "  roundTrips(OneRPCJson.\(structure.name), \(Self.quoted(try sample(of: structure).safe.compact)));\n"
    }
    out += """
      });

      // An optional key that is missing or null is undefined, and a key this build does not know is skipped.
      test("everyTypeReadsAMissingOrNullOptionalAsUndefinedAndSkipsAnUnknownKey", () => {

      """
    for structure in structures {
      out += reads(structure, try jsonWithNoOptional(structure), try typeScriptBuilt(structure))
    }
    out += """
      });

      // A key of a field that is not optional is refused when it is missing and when it is null.
      test("noTypeIsReadWithoutAFieldThatIsNotOptional", () => {

      """
    for structure in structures where structure.fields.contains(where: { !$0.type.isOptional }) {
      out += refuses(structure, try jsonLackingOne(structure))
    }
    out += """
      });

      // A number, true or false in quotes is a string, in a list and an optional too.
      test("noTypeIsReadWithANumberOrABooleanInQuotes", () => {

      """
    for structure in structures {
      let texts = try jsonQuotingOne(structure)
      if !texts.isEmpty { out += refuses(structure, texts) }
    }
    out += """
      });

      // One JSON number has many spellings, and each is read as it; Swift's and Kotlin's tests have the same lists.
      test("aNumberIsReadInEachOfItsSpellingsAndNothingElseIs", () => {

      """
    let (keyed, int) = try field(FieldType(value: .wire(.int), isOptional: false))
    let (timed, time) = try field(FieldType(value: .time, isOptional: true))
    let (dated, date) = try field(FieldType(value: .time, isOptional: false))
    let (weighed, double) = try field(FieldType(value: .wire(.double), isOptional: false))
    let (marked, bool) = try field(FieldType(value: .wire(.bool), isOptional: false))
    for (structure, field, value) in [
      (keyed, int, "5"), (weighed, double, "5"), (timed, time, "new Date(5)"),
      (dated, date, "new Date(5)"),
    ] {
      out += reads(
        structure,
        try Self.spellingsOfFive.map { try json(structure, setting: [field.jsonName: $0]) },
        try typeScriptBuilt(structure, setting: [field.name: value]))
    }
    for (structure, field, wrong) in [
      (keyed, int, Self.noWholes), (timed, time, Self.noTimes), (dated, date, Self.noTimes),
      (weighed, double, Self.noDoubles.filter { $0 != Self.tooSmall }),
      (marked, bool, Self.noBools),
    ] {
      out += refuses(
        structure, try wrong.map { try json(structure, setting: [field.jsonName: $0]) })
    }
    let whole = { (text: String) in
      Self.quoted(try self.json(keyed, setting: [int.jsonName: text]))
    }
    let aWhole = { (value: String) in
      try self.typeScriptBuilt(keyed, setting: [int.name: value])
    }
    let refusedWhole =
      "expected a whole number from -(2^53 - 1) to 2^53 - 1, which is all a number here holds, found"
    out += #"""
      });

      // JavaScript's number does not tell the whole numbers past 2^53 - 1 apart, so one is refused and not read as another.
      test("aWholeNumberPastWhatANumberHoldsIsRefusedReadAndWritten", () => {
        for (const largest of [Number.MAX_SAFE_INTEGER, Number.MIN_SAFE_INTEGER]) {
          const json = OneRPCJson.\#(keyed.name).write(\#(try aWhole("largest")), "the value");
          assert.equal(OneRPCJson.\#(keyed.name).read(json, "the text").\#(int.name), largest);
        }
        const why = "\#(int.jsonName): \#(refusedWhole) another number";
        for (const json of [\#(try (Self.spellingsOfOddLarge + ["9007199254740992", "-9007199254740992", "9223372036854775807"]).map(whole).joined(separator: ", "))]) {
          assert.throws(() => OneRPCJson.\#(keyed.name).read(json, "the text"), { message: `the text: ${why}` }, json);
        }
        // a whole number has one zero, which JSON may write -0
        assert.ok(Object.is(OneRPCJson.\#(keyed.name).read(\#(try whole("-0")), "the text").\#(int.name), 0));
        for (const past of [Number.MAX_SAFE_INTEGER + 1, Number.MIN_SAFE_INTEGER - 1, 5.5]) {
          assert.throws(() => OneRPCJson.\#(keyed.name).write(\#(try aWhole("past")), "the value"), { message: `the value: ${why}` }, String(past));
        }
        for (const none of [NaN, Infinity]) {
          assert.throws(() => OneRPCJson.\#(keyed.name).write(\#(try aWhole("none")), "the value"), {
            message: "the value: \#(int.jsonName): \#(refusedWhole) NaN or an infinity",
          });
        }
      });

      test("aDoubleThatIsNoNumberIsNotWritten", () => {
        for (const none of [NaN, Infinity, -Infinity]) {
          assert.throws(() => OneRPCJson.\#(weighed.name).write(\#(try typeScriptBuilt(weighed, setting: [double.name: "none"])), "the value"), {
            message: "the value: \#(double.jsonName): expected a number JSON can hold, found NaN or an infinity",
          });
        }
      });

      // JSON.parse tells neither of these, and no app or server of OneRPC's writes them: Swift and Kotlin refuse the
      // first, and read an enum of structs' key written twice at its first.
      test("aNumberTooSmallIsZeroAndAKeyWrittenTwiceIsReadAtItsLast", () => {
        reads(OneRPCJson.\#(weighed.name), \#(texts([try json(weighed, setting: [double.jsonName: Self.tooSmall])])), \#(try typeScriptBuilt(weighed)));
        const board = { first: { kind: "link", value: { url: "v" } }, all: [], slots: [] } as const;
        reads(OneRPCJson.Board, \#(texts([Self.board(Self.repeated)])), board);
        refuses(OneRPCJson.Board, \#(texts([Self.board(Self.repeatedWithNull)])));
      });

      // A Date of JavaScript's holds whole milliseconds, and may be none.
      test("aTimeIsReadAndWrittenAsTheMillisecondsSince1970", () => {
        for (const milliseconds of [\#(Self.times.map { String($0) }.joined(separator: ", "))]) {
          const json = OneRPCJson.\#(timed.name).write(\#(try typeScriptBuilt(timed, setting: [time.name: "new Date(milliseconds)"])), "the value");
          assert.ok(json.includes(`"\#(time.jsonName)":${String(milliseconds)}`), json);
          assert.equal(OneRPCJson.\#(timed.name).read(json, "the text").\#(time.name)?.getTime(), milliseconds);
        }
        for (const milliseconds of [-377705116800001, 253402300800000, 8.64e15, NaN]) {
          assert.throws(() => OneRPCJson.\#(timed.name).write(\#(try typeScriptBuilt(timed, setting: [time.name: "new Date(milliseconds)"])), "the value"), {
            message: "the value: \#(time.jsonName): a time outside the years -9999 to 9999",
          });
        }
        assert.ok(!OneRPCJson.\#(timed.name).write(\#(try typeScriptBuilt(timed)), "the value").includes("\#(time.jsonName)"));
      });

      // A document is read from the bytes its Swift server writes, where no value is no key.
      test("aDocumentIsReadFromTheBytesSwiftWrites", () => {
        const albums: readonly Album[] = [
          { title: "AC/DC", rating: 4.1, isrc: "TWA471200001", isReissue: true, released: new Date(1796976000123) },
          { title: "", rating: 0.1, isReissue: false },
        ];
        const json = \#(Self.quoted(Self.documentJSON));
        reads(OneRPCJson.Catalog, [json], { updated: new Date(1796976001456), title: "rock/live", albums });
        const read = OneRPCJson.Catalog.read(json, "the text");
        assert.equal(read.updated.getTime(), 1796976001456);
        assert.equal(read.cover, undefined);
        assert.equal(read.albums[1]?.released, undefined);
        for (const [time, found] of [
          ["null", "null"],
          ["\"2026-12-15T09:25:43.123Z\"", "a string"],
          ["1796976001456.5", "another number"],
        ] as const) {
          assert.throws(() => OneRPCJson.Catalog.read(`{"updated":${time},"title":"","albums":[]}`, "the text"), {
            message: `the text: updated: expected a time as the milliseconds since 1970, in the years -9999 to 9999, found ${found}`,
          });
        }
      });

      // Swift's and Kotlin's tests hold that these are the texts they write.
      test("whatTheOthersWriteIsReadAsTheSameValue", () => {
        for (const [own, swifts, kotlins] of [\#(Self.writtenAlbums.map { "[\([$0.typeScript, $0.swift, $0.kotlin].map(Self.quoted).joined(separator: ", "))]" }.joined(separator: ", "))] as const) {
          for (const json of [own, swifts, kotlins]) {
            assert.equal(OneRPCJson.Album.write(OneRPCJson.Album.read(json, "the text"), "the value"), own, json);
          }
        }
      });

      // An enum of structs is an object of one key, its case's name, with the struct under it; a key that is no case's is
      // skipped as in a struct, and is no case.
      test("anEnumOfStructsIsReadAndWrittenByItsCasesName", () => {
        const board = { first: { kind: "link", value: { url: "u" } }, all: [], slots: [undefined] } as const;
        assert.equal(OneRPCJson.Board.write(board, "the value"), "{\"first\":{\"link\":{\"url\":\"u\"}},\"all\":[],\"slots\":[null]}");
        reads(OneRPCJson.Board, \#(texts(Self.linked.filter { ![Self.board(Self.repeated), Self.board(Self.repeatedWithNull)].contains($0) })), { ...board, slots: [] });
        refuses(OneRPCJson.Board, \#(texts(Self.noAttachments)));
        const photo = OneRPCJson.Board.read(\#(Self.quoted(Self.board(#"{"photo":{"width":1,"taken":2000}}"#))), "the text").first;
        assert.equal(taken(photo)?.getTime(), 2000);
      });

      /** It has no default: a case added to the schema does not compile here. */
      function taken(attachment: Attachment): Date | undefined {
        switch (attachment.kind) {
          case "photo":
            return attachment.value.taken;
          case "link":
          case "shelves":
          case "in":
          case "init":
          case "val":
          case "hashValue":
          case "serializer":
          case "descriptor":
          case "value":
          case "encode":
            return undefined;
        }
      }

      // A list says which of its items is not written.
      test("aListIsWrittenItemByItem", () => {
        const board = { first: { kind: "link", value: { url: "" } }, all: [] } as const;
        const json = OneRPCJson.Board.write({ ...board, slots: [undefined, undefined] }, "the value");
        assert.equal(json, "{\"first\":{\"link\":{\"url\":\"\"}},\"all\":[],\"slots\":[null,null]}");
        assert.deepEqual(OneRPCJson.Board.read(json, "the text").slots, [undefined, undefined]);
        const photo: Attachment = { kind: "photo", value: { width: 0.5 } };
        assert.throws(() => OneRPCJson.Board.write({ ...board, slots: [undefined, photo] }, "the value"), {
          message: /^the value: slots\[1\]\.photo\.width: expected a whole number/,
        });
        const shelf = { name: "", notes: [], weight: 0, heights: [], rows: [], slots: [] };
        const origin = { app: "web", others: [], reason: { word: "val" } } as const;
        for (const [place, unset] of [
          ["slots", (): string => OneRPCJson.Board.write({ ...board, slots: new Array<Attachment | undefined>(1) }, "the value")],
          ["all", (): string => OneRPCJson.Board.write({ ...board, all: new Array<Attachment>(1), slots: [] }, "the value")],
          ["labels", (): string => OneRPCJson.Shelf.write({ ...shelf, labels: new Array<string>(1) }, "the value")],
          ["others", (): string => OneRPCJson.Origin.write({ ...origin, others: new Array<NoteApp>(1) }, "the value")],
        ] as const) {
          assert.throws(unset, { message: `the value: ${place}[0]: an item never set` });
        }
      });

      // Every object has these, and more that begin with _, so generate refuses a field and a method's function of one's name; as a JSON name and as
      // a case, one is a key of the body where the body itself holds it.
      test("theNamesEveryObjectHasAreTheOnesGenerateRefuses", () => {
        assert.deepEqual(
          Object.getOwnPropertyNames(Object.prototype).filter((name) => !name.startsWith("_")).sort(),
          [\#(everyObjectsNames.sorted().map(Self.quoted).joined(separator: ", "))],
          "mend everyObjectsNames in Wire.swift",
        );
      });

      test("aKeyEveryObjectHasIsReadWhereTheBodyHoldsIt", () => {
        const json = "{\"toString\":\"t\",\"held\":{\"valueOf\":{}}}";
        assert.deepEqual(OneRPCJson.Inherited.read(json, "the text"), {
          text: "t",
          maker: undefined,
          held: { kind: "valueOf", value: {} },
          reserved: undefined,
        });
        assert.throws(() => OneRPCJson.Inherited.read("{\"held\":{\"valueOf\":{}}}", "the text"), { message: "the text: toString: missing" });
      });

      // A value this build does not know is kept and written back as it came.
      test("aKnownValueIsItsTextAndAnUnknownOneIsKept", () => {
        const json = "{\"app\":\"Paper 筆記\",\"others\":[\"notes\",\"web\"],\"last\":\"desk\",\"reason\":{\"word\":\"default\"}}";
        assert.deepEqual(OneRPCJson.Origin.read(json, "the text"), {
          app: "Paper 筆記",
          others: ["notes", "web"],
          last: "desk",
          reason: { word: "default" },
        });
        assert.equal(OneRPCJson.Origin.write(OneRPCJson.Origin.read(json, "the text"), "the value"), json);
        const later = "{\"app\":\"slate\",\"others\":[\"notes\",\"slate\"],\"last\":\"slate\",\"reason\":{\"word\":\"toString\"}}";
        assert.deepEqual(OneRPCJson.Origin.read(later, "the text"), {
          app: { unknown: "slate" },
          others: ["notes", { unknown: "slate" }],
          last: { unknown: "slate" },
          reason: { word: { unknown: "toString" } },
        });
        assert.equal(OneRPCJson.Origin.write(OneRPCJson.Origin.read(later, "the text"), "the value"), later);
        const quoted = "{\"app\":\"a\\\"b\\\\\",\"others\":[],\"reason\":{\"word\":\"\"}}";
        assert.equal(OneRPCJson.Origin.write(OneRPCJson.Origin.read(quoted, "the text"), "the value"), quoted);
        assert.deepEqual(NoteApp.known, ["notes", "Paper 筆記", "web", "desk"]);
        assert.deepEqual(Word.known, ["default", "in", "is", "init", "val", "hashCode", "hashValue", "serializer", "listOf"]);
        refuses(OneRPCJson.Origin, ["{\"app\":1,\"others\":[],\"reason\":{\"word\":\"\"}}", "{\"app\":\"notes\",\"others\":[null],\"reason\":{\"word\":\"\"}}"]);
      });

      """#
    return out
  }
}
