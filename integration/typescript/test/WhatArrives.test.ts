// An answer to an app, as deep and as large as a stranger makes it.
import assert from "node:assert/strict";
import { test } from "node:test";
import { type ListShelves, type Note, OneRPCJson, OneRPCSignedOutClient, type Shelf } from "../src/API.generated.ts";

const tooDeep = "the body: nested deeper than 64";

function noteJSON(words = "0"): string {
  return `{"id":"","body":"","pinned":false,"tags":[],"length":0,"revision":0,"edits":[],"flags":[],"words":${words},"marks":[]}`;
}

function shelfJSON({ notes = "", rows = "", attachment = "null" } = {}): string {
  return `{"name":"","notes":[${notes}],"weight":0,"heights":[],"rows":[${rows}],"slots":[],"attachment":${attachment}}`;
}

/** Shelves inside shelves, four levels of JSON for each, around the innermost. */
function shelvesJSON(count: number, innermost: string): string {
  let shelf = innermost;
  for (let made = 0; made < count; made += 1) {
    shelf = shelfJSON({ attachment: `{"shelves":{"shelves":[${shelf}]}}` });
  }
  return shelf;
}

/** An answer to listShelves. A shelf in it stands under two levels, and holds one more, its empty lists. */
function output(shelf: string): string {
  return `{"shelves":[${shelf}],"url_path":"","marker":{},"markers":[]}`;
}

const note: Note = {
  id: "",
  body: "",
  pinned: false,
  tags: [],
  length: 0,
  revision: 0,
  edits: [],
  flags: [],
  words: 0,
  marks: [],
};
const shelf: Shelf = { name: "", notes: [], weight: 0, heights: [], rows: [], slots: [] };

function shelves(count: number, innermost: Shelf): Shelf {
  let made = innermost;
  for (let index = 0; index < count; index += 1) {
    made = { ...shelf, attachment: { kind: "shelves", value: { shelves: [made] } } };
  }
  return made;
}

async function listShelves(body: string, status = 200): Promise<ListShelves.Output> {
  return new OneRPCSignedOutClient(async () => Promise.resolve({ status, body })).listShelves();
}

/**
 * What work gives, with the processor's time it took of this process in seconds, as a clock on the wall measures how busy
 * the machine is too. Node runs a test file in a process of its own, whose other threads collect what work leaves.
 */
async function timed<T>(work: () => Promise<T>): Promise<[T, number]> {
  const start = process.cpuUsage();
  const result = await work();
  const spent = process.cpuUsage(start);
  return [result, (spent.user + spent.system) / 1e6];
}

/** What work threw, by its name and its message, which has the place and the problem in it. */
async function told(work: () => unknown): Promise<string> {
  try {
    await work();
  } catch (error) {
    return String(error);
  }
  return "nothing was thrown";
}

/** Of a call that takes longer the case, its time and the bound are told. */
function assertTook(seconds: number, bound: number, what: string): void {
  assert.ok(
    seconds < bound,
    `${what} took ${String(seconds)} s of the processor, and is to take less than ${String(bound)} s`,
  );
}

// Node's stack is 984 KB here, as nothing sets another.
test("anAnswerAtTheBoundOfDepthIsReadAndADeeperOneIsRefused", async () => {
  const read = await listShelves(output(shelvesJSON(15, shelfJSON())));
  assert.deepEqual(
    OneRPCJson.ListShelves.Output.write(read, "the value"),
    OneRPCJson.ListShelves.Output.write(
      { shelves: [shelves(15, shelf)], urlPath: "", marker: {}, markers: [] },
      "the value",
    ),
  );
  const deeper = {
    "a level deeper": output(shelvesJSON(15, shelfJSON({ rows: "[]" }))),
    "20000 levels": output(shelvesJSON(5000, shelfJSON())),
    "a megabyte of brackets": "[".repeat(1 << 20),
  };
  for (const [name, body] of Object.entries(deeper)) {
    // the case stands in both, so what fails prints it with what was told and what was wanted
    assert.deepEqual(
      {
        case: name,
        ofA200: await told(async () => listShelves(body)),
        ofA409: await told(async () => listShelves(body, 409)),
        ofADocument: await told(() => OneRPCJson.Board.read(body, "the board")),
      },
      {
        case: name,
        ofA200: `OneRPCUnreadableAnswer: ListShelves's answer of status 200 is not read: ${tooDeep}`,
        ofA409: `OneRPCUnreadableAnswer: ListShelves's answer of status 409 is not read: ${tooDeep}`,
        ofADocument: "OneRPCWireError: the board: nested deeper than 64",
      },
    );
  }
});

// What the server would refuse is told where it is made.
test("aValueAtTheBoundOfDepthIsWrittenAndADeeperOneIsRefused", async () => {
  const sent: (string | undefined)[] = [];
  const client = new OneRPCSignedOutClient(async (request) => {
    sent.push(request.body);
    return Promise.resolve({ status: 200, body: `{"shelf":${shelfJSON()}}` });
  });
  const attached = (innermost: Shelf) => ({ kind: "shelves", value: { shelves: [shelves(14, innermost)] } }) as const;
  const good = attached({ ...shelf, notes: [note] });
  const bad = attached({ ...shelf, rows: [[note]] });
  await client.putDraft({ note, weight: 0, attachment: good });
  assert.equal(sent.length, 1);
  assert.equal(
    await told(async () => client.putDraft({ note, weight: 0, attachment: bad })),
    `OneRPCUnwritableInput: PutDraft's input is not written as JSON: ${tooDeep}`,
  );
  assert.equal(sent.length, 1);
  const written = OneRPCJson.Board.write({ first: good, all: [], slots: [] }, "the value");
  assert.equal(OneRPCJson.Board.write(OneRPCJson.Board.read(written, "the text"), "the value"), written);
  assert.equal(
    await told(() => OneRPCJson.Board.write({ first: bad, all: [], slots: [] }, "the board")),
    "OneRPCWireError: the board: nested deeper than 64",
  );
});

// What stands beside another is no deeper, and a bracket in a string opens nothing.
test("onlyWhatIsOpenAtOnceCountsAsDepth", async () => {
  const brackets = "[{".repeat(1000);
  const known = output(shelfJSON()).slice(0, -1);
  for (const more of [`"${brackets}":1`, `"x":"\\"${brackets}\\\\"`, `"x":[${"[],{},".repeat(1000)}1]`]) {
    assert.equal((await listShelves(`${known},${more}}`)).shelves.length, 1);
  }
});

// It takes less than a tenth of the bound.
test("anAnswerOf100000StructsIsRead", async () => {
  const body = output(shelfJSON({ notes: Array.from({ length: 100_000 }, () => noteJSON()).join(",") }));
  const [read, seconds] = await timed(async () => listShelves(body));
  assert.equal(read.shelves[0]?.notes.length, 100_000);
  assertTook(seconds, 5, "an answer of 100000 structs");
});

// The engine reads it as a number near it, or as Infinity. It takes less than a tenth of the bound.
test("aNumberOfAMillionDigitsWhereAnIntGoesIsRefusedInATimeThatGrowsWithItsSizeAlone", async () => {
  const digits = "9".repeat(1_000_000);
  const why =
    "the body: shelves[0].notes[0].words: expected a whole number from -(2^53 - 1) to 2^53 - 1, which is all a number here holds, found another number";
  for (const words of [digits, `1.5${digits}`, `1e${digits}`]) {
    const body = output(shelfJSON({ notes: noteJSON(words) }));
    const [refusal, seconds] = await timed(async () => told(async () => listShelves(body)));
    const name = `words that begin ${words.slice(0, 4)}`;
    assert.deepEqual(
      [name, refusal],
      [name, `OneRPCUnreadableAnswer: ListShelves's answer of status 200 is not read: ${why}`],
    );
    assertTook(seconds, 3, name);
  }
});
