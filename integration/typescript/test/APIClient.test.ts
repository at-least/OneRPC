import assert from "node:assert/strict";
import { test } from "node:test";
import { inspect } from "node:util";
import { runInNewContext } from "node:vm";
import {
  type GET,
  type Note,
  OneRPCCallError,
  OneRPCJson,
  OneRPCRefused,
  OneRPCRequest,
  type OneRPCSend,
  OneRPCSignedInClient,
  OneRPCSignedOutClient,
  OneRPCUnreadableAnswer,
  OneRPCUnwritableInput,
  OneRPCWireError,
  type POST,
} from "../src/API.generated.ts";

const note: Note = {
  id: "n",
  body: "b",
  pinned: true,
  tags: [],
  length: 1,
  revision: 2,
  edits: [],
  flags: [],
  words: 3,
  marks: [],
};
const noteJSON =
  '{"id":"n","body":"b","pinned":true,"tags":[],"length":1,"revision":2,"edits":[],"flags":[],"words":3,"marks":[]}';
/** The cases of Attachment. */
const attachments = "link, photo, shelves, in, init, val, hashValue, serializer, descriptor, value, encode";

const shelf = { name: "inbox", notes: [], weight: 0.5, heights: [], rows: [], slots: [] };
const refusal = '{"code":"912345678","message":"call 912345678","retryAfter":1.5}';

/** Answers each request with status and body, and keeps it in sent. */
function answering(status: number, body: string, sent: OneRPCRequest[] = []): OneRPCSend {
  return async (request) => {
    sent.push(request);
    return Promise.resolve({ status, body });
  };
}

/** What a call threw, which is of type. */
async function thrown<T extends Error>(type: abstract new (...given: never) => T, call: Promise<unknown>): Promise<T> {
  try {
    await call;
  } catch (error) {
    assert.ok(error instanceof type, inspect(error));
    return error;
  }
  assert.fail("the call threw nothing");
}

/** Each text an app or its crash reporter may log of an error. */
function printed(error: Error): string {
  return [
    String(error),
    error.stack ?? "",
    JSON.stringify(error),
    inspect(error, { depth: null, showHidden: true }),
    inspect(error.cause, { depth: null }),
  ].join("\n");
}

test("aPostCarriesItsInputAndGivesItsOutput", async () => {
  const sent: OneRPCRequest[] = [];
  const answer = JSON.stringify({ shelf });
  const output = await new OneRPCSignedInClient(answering(200, answer, sent)).putNote({
    note,
    shelf: "inbox",
  });
  assert.equal(output.shelf.weight, 0.5);
  assert.deepEqual(
    sent.map((request) => [request.verb, request.name, request.path, request.body]),
    [["POST", "PutNote", "v1/PutNote", `{"note":${noteJSON},"shelf":"inbox"}`]],
  );
  const drafts: OneRPCRequest[] = [];
  const draft = await new OneRPCSignedOutClient(answering(200, answer, drafts)).putDraft({ note, weight: 2 });
  assert.equal(draft.shelf.weight, 0.5);
  assert.deepEqual(
    drafts.map((request) => [request.verb, request.path, request.body]),
    [["POST", "v1/PutDraft", `{"note":${noteJSON},"weight":2}`]],
  );
});

test("aGetCarriesNoBody", async () => {
  const sent: OneRPCRequest[] = [];
  const answer = JSON.stringify({ shelves: [shelf], url_path: "u", marker: {}, markers: [{}] });
  const output = await new OneRPCSignedOutClient(answering(200, answer, sent)).listShelves();
  assert.equal(output.urlPath, "u");
  assert.deepEqual(
    sent.map((request) => [request.verb, request.path, request.body]),
    [["GET", "v1/ListShelves", undefined]],
  );
  const woken: OneRPCRequest[] = [];
  await new OneRPCSignedOutClient(answering(200, "{}", woken)).wake();
  assert.deepEqual(
    woken.map((request) => [request.verb, request.path, request.body]),
    [["GET", "v1/Wake", undefined]],
  );
});

test("aStructAndAMethodNamedAsTheVerbsAreWrittenAndRead", async () => {
  const sent: OneRPCRequest[] = [];
  const get: GET = { path: "notes" };
  const output: POST.Output = await new OneRPCSignedInClient(answering(200, '{"got":[{"path":"notes"}]}', sent)).pOST({
    get,
  });
  assert.deepEqual(output, { got: [get] });
  assert.deepEqual(
    sent.map((request) => [request.verb, request.path, request.body]),
    [["POST", "v1/POST", '{"get":{"path":"notes"}}']],
  );
});

test("aMethodWithNoInputSendsAnEmptyObjectAndOneWithNoOutputReadsAnyObject", async () => {
  const sent: OneRPCRequest[] = [];
  const client = new OneRPCSignedOutClient(answering(200, '{"more":1}', sent));
  await client.ping();
  await client.is({ default: "d", val: "v", class: "c" });
  assert.deepEqual(
    sent.map((request) => request.body),
    ["{}", '{"default":"d","val":"v","class":"c"}'],
  );
  const signedIn: OneRPCRequest[] = [];
  const signedInClient = new OneRPCSignedInClient(answering(200, "{}", signedIn));
  await signedInClient.keep();
  await signedInClient.dropNote({ id: "n1" });
  assert.deepEqual(
    signedIn.map((request) => [request.path, request.body]),
    [
      ["v1/Keep", "{}"],
      ["v1/DropNote", '{"id":"n1"}'],
    ],
  );
  const asked: OneRPCRequest[] = [];
  const caller = await new OneRPCSignedInClient(answering(200, '{"name":"ann","since":1500}', asked)).whoAmI();
  assert.deepEqual(caller, { name: "ann", since: new Date(1500) });
  assert.deepEqual(
    asked.map((request) => [request.verb, request.path, request.body]),
    [["POST", "v1/WhoAmI", "{}"]],
  );
  const counts: OneRPCRequest[] = [];
  const output = await new OneRPCSignedOutClient(answering(200, '{"count":2}', counts)).countShelves();
  assert.equal(output.count, 2);
  assert.deepEqual(
    counts.map((request) => [request.verb, request.path, request.body]),
    [["POST", "v1/CountShelves", "{}"]],
  );
});

test("anAnswerThatIsNoObjectIsNotReadForAMethodWithNoOutput", async () => {
  for (const body of ["", "[]", "null", "5"]) {
    const call = new OneRPCSignedOutClient(answering(200, body)).ping();
    assert.equal((await thrown(OneRPCUnreadableAnswer, call)).method, "Ping");
  }
});

test("anotherStatusThan200IsThrownAsTheErrorBody", async () => {
  for (const status of [204, 400, 401, 500]) {
    const error = await thrown(OneRPCRefused, new OneRPCSignedInClient(answering(status, refusal)).whoAmI());
    assert.ok(error instanceof OneRPCCallError, inspect(error));
    assert.deepEqual([error.method, error.status, error.error.retryAfter], ["WhoAmI", status, 1.5]);
    assert.equal(error.message, `WhoAmI was answered ${String(status)}`);
    assert.ok(!printed(error).includes("912345678"), printed(error));
  }
});

test("anAnswerThatIsNotItsStatussIsThrownAsUnreadableWithItsPlaceAndPrintsNothingOfIt", async () => {
  const opened = "expected a time as the milliseconds since 1970, in the years -9999 to 9999";
  const oneAttachment = `expected an object with one of the keys (${attachments})`;
  const answers: readonly (readonly [status: number, body: string, why: string])[] = [
    [502, "912345678, a proxy's page", "the body: not JSON"],
    [401, '{"message":"912345678"}', "the body: code: missing"],
    [200, "", "the body: empty, where a JSON object goes"],
    [200, '{"name":"912345678"', "the body: not JSON: it ends too early"],
    [200, '["912345678"]', "the body: expected an object, found an array"],
    [200, "null", "the body: expected an object, found null"],
    [200, '{"shelves":{"912345678":1}}', "the body: shelves: expected an array, found an object"],
    [200, '{"shelves":[null]}', "the body: shelves[0]: expected an object, found null"],
    [200, '{"shelves":[{"name":912345678}]}', "the body: shelves[0].name: expected a string, found a number"],
    [
      200,
      `{"shelves":[${JSON.stringify({ ...shelf, opened: "912345678" })}]}`,
      `the body: shelves[0].opened: ${opened}, found a string`,
    ],
    [
      200,
      `{"shelves":[${JSON.stringify({ ...shelf, opened: 912345678.5 })}]}`,
      `the body: shelves[0].opened: ${opened}, found another number`,
    ],
    [
      200,
      `{"shelves":[${JSON.stringify({ ...shelf, rows: [[{ ...note, words: 912345678.5 }]] })}]}`,
      "the body: shelves[0].rows[0][0].words: expected a whole number from -(2^53 - 1) to 2^53 - 1, which is all a number here holds, found another number",
    ],
    [
      200,
      `{"shelves":[${JSON.stringify({ ...shelf, attachment: { 912345678: {} } })}]}`,
      `the body: shelves[0].attachment: ${oneAttachment}, found none of them`,
    ],
    [
      200,
      `{"shelves":[${JSON.stringify({ ...shelf, attachment: { link: { url: "912345678" }, photo: { width: 1 } } })}]}`,
      `the body: shelves[0].attachment: ${oneAttachment}, found more than one of them`,
    ],
  ];
  for (const [status, body, why] of answers) {
    const error = await thrown(
      OneRPCUnreadableAnswer,
      new OneRPCSignedOutClient(answering(status, body)).listShelves(),
    );
    assert.equal(error.why, why);
    assert.equal(error.message, `ListShelves's answer of status ${String(status)} is not read: ${why}`);
    assert.deepEqual(error.response, { status, body });
    assert.ok(!printed(error).includes("912345678"), printed(error));
  }
});

// What goes there and the kind of what was found are both said, and the value never.
test("aRefusalSaysWhatGoesThereAndTheKindFoundInItsPlace", () => {
  const kinds: readonly (readonly [value: unknown, found: string])[] = [
    ["912345678", "a string"],
    [912345678, "a number"],
    [true, "true or false"],
    [null, "null"],
    [{ 912345678: 1 }, "an object"],
    [[912345678], "an array"],
  ];
  const whole = "a whole number from -(2^53 - 1) to 2^53 - 1, which is all a number here holds";
  const time = "a time as the milliseconds since 1970, in the years -9999 to 9999";
  const fields: readonly (readonly [field: string, wanted: string, taken: readonly string[]])[] = [
    ["name", "a string", ["a string"]],
    ["weight", "a number a Double holds", ["a number"]],
    ["notes", "an array", ["an array"]],
    ["opened", time, ["a number", "null"]],
    ["notes[0].words", whole, ["a number"]],
    ["notes[0].pinned", "true or false", ["true or false"]],
    ["notes[0].origin", "an object", ["an object", "null"]],
  ];
  for (const [place, wanted, taken] of fields) {
    const [field, inNote] = place.split("notes[0].");
    for (const [value, found] of kinds.filter((kind) => !taken.includes(kind[1]))) {
      const given = inNote === undefined ? { [String(field)]: value } : { notes: [{ ...note, [inNote]: value }] };
      assert.throws(() => OneRPCJson.Shelf.read(JSON.stringify({ ...shelf, ...given }), "the text"), {
        message: `the text: ${place}: expected ${wanted}, found ${found}`,
      });
    }
  }
  const tooLarge = `{"name":"","notes":[],"weight":912345678e400,"heights":[],"rows":[],"slots":[]}`;
  assert.throws(() => OneRPCJson.Shelf.read(tooLarge, "the text"), {
    message: "the text: weight: expected a number a Double holds, found another number",
  });
});

// A caller whose values are not typed can give a number field anything; parseInt of no number gives NaN.
test("aValueThatIsNotWrittenIsToldWithTheKindFound", () => {
  const values: readonly (readonly [value: unknown, found: string])[] = [
    [NaN, "NaN or an infinity"],
    [-Infinity, "NaN or an infinity"],
    [null, "null"],
    [undefined, "no value"],
    ["912345678", "a string"],
    [912345678n, "a bigint"],
    [true, "true or false"],
    [[], "an array"],
    [{}, "an object"],
  ];
  const whole = "a whole number from -(2^53 - 1) to 2^53 - 1, which is all a number here holds";
  for (const [value, found] of values) {
    const untyped: Record<string, unknown> = { ...shelf, weight: value };
    assert.throws(() => Reflect.apply(OneRPCJson.Shelf.write, undefined, [untyped, "the value"]), {
      message: `the value: weight: expected a number JSON can hold, found ${found}`,
    });
    const inAList: Record<string, unknown> = { ...shelf, heights: [1, value] };
    assert.throws(() => Reflect.apply(OneRPCJson.Shelf.write, undefined, [inAList, "the value"]), {
      message: `the value: heights[1]: expected a number JSON can hold, found ${found}`,
    });
    assert.throws(() => Reflect.apply(OneRPCJson.Note.write, undefined, [{ ...note, words: value }, "the value"]), {
      message: `the value: words: expected ${whole}, found ${found}`,
    });
  }
  assert.throws(() => OneRPCJson.Note.write({ ...note, words: 1.5 }, "the value"), {
    message: `the value: words: expected ${whole}, found another number`,
  });
});

// The same of every type but a number, which would be written as no JSON or as another kind, a string as the list of its
// characters. Typed code too can give undefined: an index past an array's end has the type of its items.
test("aValueOfAnotherKindThanGoesThereIsNotWrittenAndNotSent", async () => {
  const values: readonly (readonly [value: unknown, found: string])[] = [
    [null, "null"],
    [undefined, "no value"],
    ["912345678", "a string"],
    [912345678, "a number"],
    [1.5, "a number"],
    [NaN, "a number"],
    [912345678n, "a bigint"],
    [Symbol("912345678"), "a symbol"],
    [(): string => "912345678", "a function"],
    [true, "true or false"],
    [["912345678"], "an array"],
    [{ 912345678: 1 }, "an object"],
  ];
  const origin = { app: "ios", others: [], reason: { word: "val" } };
  const fields: readonly (readonly [wanted: string, place: string, given: (value: unknown) => object])[] = [
    ["a string", "body", (value) => ({ body: value })],
    ["a string", "title", (value) => ({ title: value })],
    ["a string", "tags[1]", (value) => ({ tags: ["a", value] })],
    ["a string", "origin.app", (value) => ({ origin: { ...origin, app: value } })],
    ["a string", "origin.others[0]", (value) => ({ origin: { ...origin, others: [value] } })],
    ["true or false", "pinned", (value) => ({ pinned: value })],
    ["true or false", "flags[0]", (value) => ({ flags: [value] })],
    ["a Date", "due", (value) => ({ due: value })],
    ["an array", "tags", (value) => ({ tags: value })],
    ["an array", "origin.others", (value) => ({ origin: { ...origin, others: value } })],
    ["an object", "origin", (value) => ({ origin: value })],
    ["an object", "origin.reason", (value) => ({ origin: { ...origin, reason: value } })],
  ];
  /** The fields above that may have no value, and have none where it is undefined. */
  const optional = ["title", "due", "origin"];
  const sent: OneRPCRequest[] = [];
  const client = new OneRPCSignedInClient(answering(200, "{}", sent));
  const put = async (untyped: object): Promise<void> => {
    await Reflect.apply(async (input: never) => client.putNote(input), undefined, [{ note: untyped, shelf: "" }]);
  };
  for (const [wanted, place, given] of fields) {
    for (const [value, found] of values.filter((kind) => kind[1] !== wanted)) {
      if (optional.includes(place) && value === undefined) {
        continue;
      }
      const untyped = { ...note, ...given(value) };
      const why = `${place}: expected ${wanted}, found ${found}`;
      assert.throws(() => Reflect.apply(OneRPCJson.Note.write, undefined, [untyped, "the value"]), {
        message: `the value: ${why}`,
      });
      const error = await thrown(OneRPCUnwritableInput, put(untyped));
      assert.equal(error.why, `the body: note.${why}`);
      assert.ok(!printed(error).includes("912345678"), printed(error));
    }
  }
  // what stands where a value of a later server holds its string
  for (const [value, found] of values.filter((kind) => kind[1] !== "a string")) {
    const untyped = { ...origin, app: { unknown: value } };
    const why = `the value: app: expected a string, found ${found}`;
    assert.throws(() => Reflect.apply(OneRPCJson.Origin.write, undefined, [untyped, "the value"]), { message: why });
  }
  // Catalog.updated is a Date and no Date?, so undefined is refused there; a note's due is a Date?, which may have no value
  for (const [value, found] of values) {
    assert.throws(() => Reflect.apply(OneRPCJson.Catalog.write, undefined, [{ updated: value }, "the catalog"]), {
      message: `the catalog: updated: expected a Date, found ${found}`,
    });
  }
  const signedOut = new OneRPCSignedOutClient(answering(200, "{}", sent));
  const putDraft = async (untyped: unknown): Promise<void> => {
    await Reflect.apply(async (input: never) => signedOut.putDraft(input), undefined, [untyped]);
  };
  for (const attachment of [{ kind: "912345678", value: {} }, { kind: undefined, value: {} }, { link: { url: "" } }]) {
    const untyped = { note, weight: 1, attachment };
    const why = `attachment: expected an object with one of the kinds (${attachments}), found none of them`;
    assert.throws(() => Reflect.apply(OneRPCJson.PutDraft.Input.write, undefined, [untyped, "the value"]), {
      message: `the value: ${why}`,
    });
    const error = await thrown(OneRPCUnwritableInput, putDraft(untyped));
    assert.equal(error.why, `the body: ${why}`);
    assert.ok(!printed(error).includes("912345678"), printed(error));
  }
  const board = { first: { kind: "in", value: {} }, all: [], slots: [] };
  for (const [value, found] of values.filter((kind) => kind[1] !== "an object")) {
    // an enum of structs, a struct with no field in one, and each as an item of a list
    for (const [place, given] of [
      ["first", { first: value }],
      ["first.in", { first: { kind: "in", value } }],
      ["all[0]", { all: [value] }],
    ] as const) {
      const why = `the board: ${place}: expected an object, found ${found}`;
      const untyped = { ...board, ...given };
      assert.throws(() => Reflect.apply(OneRPCJson.Board.write, undefined, [untyped, "the board"]), { message: why });
    }
    // the whole itself, and the attachment and the input of a call
    const whole = `expected an object, found ${found}`;
    assert.throws(() => Reflect.apply(OneRPCJson.Board.write, undefined, [value, "the board"]), {
      message: `the board: ${whole}`,
    });
    const input = await thrown(OneRPCUnwritableInput, putDraft(value));
    assert.equal(input.why, `the body: ${whole}`);
    if (value !== undefined) {
      const error = await thrown(OneRPCUnwritableInput, putDraft({ note, weight: 1, attachment: value }));
      assert.equal(error.why, `the body: attachment: ${whole}`);
    }
  }
  assert.deepEqual(sent, []);
});

// A Date and a list of another window, frame or worker is no instanceof this one's.
test("aDateAndAListOfAnotherRealmAreWritten", () => {
  const due: unknown = runInNewContext("new Date(1796976000123)");
  const tags: unknown = runInNewContext("['a']");
  for (const [made, own] of [
    [due, Date.prototype],
    [tags, Array.prototype],
  ]) {
    assert.notEqual(Object.getPrototypeOf(made), own);
  }
  const written: unknown = Reflect.apply(OneRPCJson.Note.write, undefined, [{ ...note, due, tags }, "the note"]);
  assert.equal(written, OneRPCJson.Note.write({ ...note, due: new Date(1796976000123), tags: ["a"] }, "the note"));
});

// What a page stores is no body, and only the page knows what it is.
test("whatNoPlaceIsKnownOfIsPrintedByTheNameItsCallerGives", () => {
  for (const [text, why] of [
    ["912345678, a page", "not JSON"],
    ["", "empty, where a JSON object goes"],
    ["[]", "expected an object, found an array"],
  ] as const) {
    assert.throws(() => OneRPCJson.Catalog.read(text, "the stored catalog"), { message: `the stored catalog: ${why}` });
  }
  assert.throws(() => OneRPCJson.Catalog.read("{}", "the stored catalog"), {
    message: "the stored catalog: updated: missing",
  });
});

// Untyped code can give anything for a text: a store that holds none its null, a server's framework a Buffer.
test("aTextThatIsNoStringIsToldWithTheKindFound", async () => {
  const values: readonly (readonly [value: unknown, found: string])[] = [
    [null, "null"],
    [undefined, "no value"],
    [Buffer.from('{"id":"912345678"}'), "an object"],
    [{ id: "912345678" }, "an object"],
    [["912345678"], "an array"],
    [912345678, "a number"],
    [true, "true or false"],
  ];
  for (const [value, found] of values) {
    const why = `expected a string, found ${found}`;
    assert.throws(() => Reflect.apply(OneRPCJson.Note.read, undefined, [value, "the stored note"]), {
      name: "OneRPCWireError",
      message: `the stored note: ${why}`,
    });
    for (const status of [200, 409]) {
      const answer = Object.assign({ status, body: "" }, { body: value });
      const send: OneRPCSend = async () => Promise.resolve(answer);
      const error = await thrown(OneRPCUnreadableAnswer, new OneRPCSignedOutClient(send).listShelves());
      assert.equal(error.why, `the body: ${why}`);
      assert.ok(!printed(error).includes("912345678"), printed(error));
    }
  }
});

// No type of the app's own is read here, so a misfit of another whole is one that the app makes.
test("aMisfitIsPrintedWithTheNameOfTheWholeThenThePlaceWhereOneIsKnownThenTheProblem", () => {
  const inner = new OneRPCWireError(".limit", "missing", "the row's settings");
  assert.equal(inner.message, "the row's settings: limit: missing");
  assert.equal(inner.under(".rows[1]").message, "the row's settings: rows[1].limit: missing");
  assert.equal(inner.withNameOfTheWhole("the settings").message, "the settings: limit: missing");
  const outer = new OneRPCWireError("", inner.message, "the table");
  assert.equal(outer.message, "the table: the row's settings: limit: missing");
  assert.equal(outer.under(".rows[1]").message, "the table: rows[1]: the row's settings: limit: missing");
});

test("aTextThatEndsWithSomethingOpenIsToldAsEndingTooEarly", async () => {
  const early = "not JSON: it ends too early";
  for (const text of [
    '{"id":"a"',
    '{"id":',
    '{"tags":["a",',
    '{"tags":["a"',
    '{"x":[{"y":[]}',
    '{"id":"a',
    '{"id":"a\\',
    '{"id":"a\\"}',
    '{"id":"\\u12',
    '{"tit',
    '{"length":"1',
    '{"pinned":tru',
    '"',
  ]) {
    assert.throws(() => OneRPCJson.Note.read(text, "the stored note"), { message: `the stored note: ${early}` });
    const error = await thrown(OneRPCUnreadableAnswer, new OneRPCSignedOutClient(answering(200, text)).listShelves());
    assert.equal(error.why, `the body: ${early}`);
  }
  for (const text of ['{"id":"a"}}', '{"id":"a"]', '{"tags":["a"}', '{"tags":[}', '{"id":nope}', "nope", " "]) {
    assert.throws(() => OneRPCJson.Note.read(text, "the stored note"), { message: "the stored note: not JSON" });
  }
});

// The same texts stand in Swift's WhatIsJSONTests and in Kotlin's ReadTest. Nothing was cut off of such a text: a quote is
// missing before a word, or stands in a string with no escape, or a comma or a colon is missing, or white space that JSON
// has not stands before it.
test("aTextWithAQuoteWhereNoStringBeginsIsNotToldAsEndingTooEarly", async () => {
  for (const text of [
    '{"authToken":tok"}',
    '{"a":"b"c"}',
    '{"a" "b',
    '{"a"\n"b',
    '{"a":"b" "c',
    '["a""',
    '{"a":1"',
    '{"a":{}"b',
    '[[]"b',
    '"a" "b',
    '[\f"b',
  ]) {
    assert.throws(() => OneRPCJson.Note.read(text, "the stored note"), { message: "the stored note: not JSON" });
    const error = await thrown(OneRPCUnreadableAnswer, new OneRPCSignedOutClient(answering(200, text)).listShelves());
    assert.equal(error.why, "the body: not JSON");
  }
});

// The same texts stand in Swift's WhatIsJSONTests and in Kotlin's ReadTest. Nothing was cut off of such a text: an object
// or an array stands after a value, a word or a key's {, where JSON has none.
test("aTextWithABracketWhereNoValueBeginsIsNotToldAsEndingTooEarly", () => {
  const told = [
    '{"a":1}{"b":',
    '["a"{',
    '["a"[',
    '{"a":"b"[',
    '{"a"{',
    "{{",
    "{[",
    "[1[",
    "[] {",
    "[tru{",
    "{}\n[",
    "[\f{",
  ].map((text) => {
    try {
      return [text, OneRPCJson.Note.read(text, "the stored note")];
    } catch (error) {
      return [text, String(error)];
    }
  });
  assert.deepEqual(
    told.filter(([, words]) => words !== "OneRPCWireError: the stored note: not JSON"),
    [],
  );
});

test("aTextThatWasCutOffWithWhiteSpaceInItIsToldAsEndingTooEarly", () => {
  for (const text of [
    '{"a":"b',
    '{"a":',
    '{"a":"b",',
    '{"a":"b", \t\r\n',
    '{"a": \t\r\n',
    ' \t\r\n"b',
    '[ \t\r\n"b',
    '{ \t\r\n"a',
    '{"a" : \t\r\n"b',
    '[1, \t\r\n"b',
    " \t\r\n{",
    " \t\r\n[",
    '{"a": \t\r\n{',
    '{"a": \t\r\n[',
    "[ \t\r\n{",
    "[ \t\r\n[",
    "[1, \t\r\n{",
    "[1, \t\r\n[",
  ]) {
    assert.throws(() => OneRPCJson.Note.read(text, "the stored note"), {
      message: "the stored note: not JSON: it ends too early",
    });
  }
});

test("anInputJSONCannotHoldIsThrownAndNothingIsSent", async () => {
  const sent: OneRPCRequest[] = [];
  const error = await thrown(
    OneRPCUnwritableInput,
    new OneRPCSignedInClient(answering(200, "{}", sent)).putNote({
      note: { ...note, due: new Date(NaN) },
      shelf: "912345678",
    }),
  );
  assert.equal(error.why, "the body: note.due: a time outside the years -9999 to 9999");
  assert.equal(error.method, "PutNote");
  assert.ok(!printed(error).includes("912345678"), printed(error));
  assert.deepEqual(sent, []);
});

// Swift does not read a body that holds half of a character, and half of an emoji is easily cut.
test("aStringWithHalfOfACharacterIsNeitherSentNorRead", async () => {
  const sent: OneRPCRequest[] = [];
  const half = "hi 😀".slice(0, 4);
  const client = new OneRPCSignedInClient(answering(200, JSON.stringify({ name: half }), sent));
  const unwritable = [
    [{ ...note, title: half }, "note.title"],
    [{ ...note, tags: ["😀", half] }, "note.tags[1]"],
    [{ ...note, origin: { app: { unknown: half }, others: [], reason: { word: "val" } } }, "note.origin.app"],
  ] as const;
  for (const [cut, place] of unwritable) {
    const error = await thrown(OneRPCUnwritableInput, client.putNote({ note: cut, shelf: "" }));
    assert.equal(error.why, `the body: ${place}: a string with half of a character`);
  }
  assert.deepEqual(sent, []);
  const error = await thrown(OneRPCUnreadableAnswer, client.whoAmI());
  assert.equal(error.why, "the body: name: a string with half of a character");
});

// README.md says of each that Kotlin reads it: a control character with no escape, and a missing comma
test("aBodyThatIsNoJSONAndThatKotlinReadsIsRefused", () => {
  const names = ["a\nb", "a\tb", "a\u0001b"];
  for (const body of [...names.map((name) => `{"name":"${name}","since":0}`), '{"name":"a" "since":0}']) {
    assert.throws(() => OneRPCJson.WhoAmI.Output.read(body, "the text"), { message: "the text: not JSON" });
  }
});

// README.md says it, and that Swift reads the key as the field's
test("aKeyThatIsCanonicallyEqualToAFieldsIsSkipped", () => {
  for (const key of ["api\u212Aey", "api\\u212Aey"]) {
    assert.equal(OneRPCJson.Words.read(`{"id":"a","${key}":"b"}`, "the text").apiKey, undefined);
  }
  assert.equal(OneRPCJson.Words.read('{"id":"a","apiKey":"b"}', "the text").apiKey, "b");
});

test("eachErrorIsPrintedByItsName", () => {
  const response = { status: 200, body: "" };
  const errors = [
    new OneRPCWireError("", "w", "the stored note"),
    new OneRPCUnwritableInput("Ping", "w"),
    new OneRPCRefused("Ping", 400, { code: "", message: "", retryAfter: 0 }),
    new OneRPCUnreadableAnswer("Ping", response, "w"),
  ];
  assert.deepEqual(errors.map(String), [
    "OneRPCWireError: the stored note: w",
    "OneRPCUnwritableInput: Ping's input is not written as JSON: w",
    "OneRPCRefused: Ping was answered 400",
    "OneRPCUnreadableAnswer: Ping's answer of status 200 is not read: w",
  ]);
});

test("whatSendThrowsIsThrownAsItIs", async () => {
  const offline = new TypeError("fetch failed");
  const error = await thrown(TypeError, new OneRPCSignedOutClient(async () => Promise.reject(offline)).ping());
  assert.equal(error, offline);
});

test("aRequestPrintsNothingOfItsBody", () => {
  const request = new OneRPCRequest("POST", "SignIn", '{"token":"912345678"}');
  const texts = [inspect(request, { depth: null, showHidden: true }), JSON.stringify(request)];
  assert.ok(!texts.join("\n").includes("912345678"), texts.join("\n"));
});
