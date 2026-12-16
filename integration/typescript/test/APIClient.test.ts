import assert from "node:assert/strict";
import { test } from "node:test";
import { inspect } from "node:util";
import {
  type Note,
  OneRPCCallError,
  OneRPCRefused,
  OneRPCRequest,
  type OneRPCSend,
  OneRPCSignedInClient,
  OneRPCSignedOutClient,
  OneRPCUnreadableAnswer,
  OneRPCUnwritableInput,
  OneRPCWireError,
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
  const answers: readonly (readonly [status: number, body: string, why: string])[] = [
    [502, "912345678, a proxy's page", "the body: expected JSON"],
    [401, '{"message":"912345678"}', "code: missing"],
    [200, "", "the body: empty, where a JSON object goes"],
    [200, '{"name":"912345678"', "the body: expected JSON"],
    [200, '["912345678"]', "the body: expected an object"],
    [200, "null", "the body: expected an object, found null"],
    [200, '{"shelves":{"912345678":1}}', "shelves: expected an array"],
    [200, '{"shelves":[null]}', "shelves[0]: expected an object, found null"],
    [200, '{"shelves":[{"name":912345678}]}', "shelves[0].name: expected a string"],
    [200, `{"shelves":[${JSON.stringify({ ...shelf, opened: "912345678" })}]}`, `shelves[0].opened: ${opened}`],
    [200, `{"shelves":[${JSON.stringify({ ...shelf, opened: 912345678.5 })}]}`, `shelves[0].opened: ${opened}`],
    [
      200,
      `{"shelves":[${JSON.stringify({ ...shelf, rows: [[{ ...note, words: 912345678.5 }]] })}]}`,
      "shelves[0].rows[0][0].words: expected a whole number from -(2^53 - 1) to 2^53 - 1, which is all a number here holds",
    ],
    [
      200,
      `{"shelves":[${JSON.stringify({ ...shelf, attachment: { 912345678: {} } })}]}`,
      "shelves[0].attachment: a value the field cannot hold",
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

test("anInputJSONCannotHoldIsThrownAndNothingIsSent", async () => {
  const sent: OneRPCRequest[] = [];
  const error = await thrown(
    OneRPCUnwritableInput,
    new OneRPCSignedInClient(answering(200, "{}", sent)).putNote({
      note: { ...note, due: new Date(NaN) },
      shelf: "912345678",
    }),
  );
  assert.equal(error.why, "note.due: a time outside the years -9999 to 9999");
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
    assert.equal(error.why, `${place}: a string with half of a character`);
  }
  assert.deepEqual(sent, []);
  const error = await thrown(OneRPCUnreadableAnswer, client.whoAmI());
  assert.equal(error.why, "name: a string with half of a character");
});

test("eachErrorIsPrintedByItsName", () => {
  const response = { status: 200, body: "" };
  const errors = [
    new OneRPCWireError("", "w"),
    new OneRPCUnwritableInput("Ping", "w"),
    new OneRPCRefused("Ping", 400, { code: "", message: "", retryAfter: 0 }),
    new OneRPCUnreadableAnswer("Ping", response, "w"),
  ];
  assert.deepEqual(errors.map(String), [
    "OneRPCWireError: the body: w",
    "OneRPCUnwritableInput: Ping's input is not written: w",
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
