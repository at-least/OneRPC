export type OneRPCVerb = "GET" | "POST";

/** One request of the API. Printed, it shows no body, which may hold a token. */
export class OneRPCRequest {
  readonly verb: OneRPCVerb;
  /** Its method's name. */
  readonly name: string;
  readonly #body: string | undefined;

  constructor(verb: OneRPCVerb, name: string, body: string | undefined) {
    this.verb = verb;
    this.name = name;
    this.#body = body;
  }

  /** Relative to the server's base URL. */
  get path(): string {
    return ONERPC_PATH_PREFIX + this.name;
  }

  /** The JSON a POST carries; undefined for a GET. */
  get body(): string | undefined {
    return this.#body;
  }
}

/** What the server answered, whatever its status. */
export interface OneRPCResponse {
  readonly status: number;
  readonly body: string;
}

/**
 * Sends one request, its verb, path and body, and returns the answer, whatever the status. It throws where it returns
 * none: no answer came, or one came that it would not read, as one of more bytes than it takes. A client's function
 * throws the same.
 */
export type OneRPCSend = (request: OneRPCRequest) => Promise<OneRPCResponse>;

/** The value of a string the schema does not know, which a later server may send: it is kept, and written as it came. */
export interface OneRPCUnknown {
  readonly unknown: string;
}

/**
 * A text that is not read as a type of the schema, or a value to write that JSON cannot hold or that is of another kind
 * than goes there. The message begins with nameOfTheWhole, what the caller calls the whole text or value, and says where
 * and what goes there: the stored shelf: notes[0].title: expected a string, found a number, or where no place in it is
 * known, the stored note: not JSON. It quotes nothing of the value, which may hold a token.
 */
export class OneRPCWireError extends Error {
  readonly #path: string;
  readonly #why: string;
  readonly #nameOfTheWhole: string;

  constructor(path: string, why: string, nameOfTheWhole: string) {
    const place = path.replace(/^\./, "");
    super(`${nameOfTheWhole}: ${place === "" ? "" : `${place}: `}${why}`);
    this.name = "OneRPCWireError";
    this.#path = path;
    this.#why = why;
    this.#nameOfTheWhole = nameOfTheWhole;
  }

  /** The same, in the value at place of what holds it. */
  under(place: string): OneRPCWireError {
    return new OneRPCWireError(place + this.#path, this.#why, this.#nameOfTheWhole);
  }

  /** The same, of a whole that has another name. */
  withNameOfTheWhole(nameOfTheWhole: string): OneRPCWireError {
    return new OneRPCWireError(this.#path, this.#why, nameOfTheWhole);
  }
}

/**
 * What the functions below throw. They do not know what the whole is, which is a method's body where a client calls them;
 * a OneRPCType, which its caller gives the name, puts that in its place.
 */
function fault(path: string, why: string): OneRPCWireError {
  return new OneRPCWireError(path, why, "the body");
}

/** What a client's function throws, besides what its send threw. */
export abstract class OneRPCCallError extends Error {
  /** The method's name. */
  readonly method: string;

  constructor(method: string, message: string) {
    super(message);
    this.method = method;
  }
}

/**
 * The input holds a value JSON cannot hold, or one of another kind than goes there, or is nested deeper than is read, and
 * nothing was sent.
 */
export class OneRPCUnwritableInput extends OneRPCCallError {
  /** Where, and what: the body: note.due: a time outside the years -9999 to 9999. */
  readonly why: string;

  constructor(method: string, why: string) {
    super(method, `${method}'s input is not written as JSON: ${why}`);
    this.name = "OneRPCUnwritableInput";
    this.why = why;
  }
}

/**
 * The server answered with another status than 200 and the schema's error body. Printed, it shows nothing of error,
 * which may hold a phone or an email.
 */
export class OneRPCRefused extends OneRPCCallError {
  readonly status: number;
  readonly #error: OneRPCErrorBody;

  constructor(method: string, status: number, error: OneRPCErrorBody) {
    super(method, `${method} was answered ${String(status)}`);
    this.name = "OneRPCRefused";
    this.status = status;
    this.#error = error;
  }

  get error(): OneRPCErrorBody {
    return this.#error;
  }
}

/**
 * The body is not JSON of what its status says it holds, a 200's the method's output, another's the error body, or it is
 * nested deeper than is read.
 * Whatever its status, a 200 too, the method is not known to have run: a proxy may have answered for the server.
 * Printed, it shows nothing of the response, whose body may hold a token.
 */
export class OneRPCUnreadableAnswer extends OneRPCCallError {
  /** Where reading stopped, and what goes there: the body: shelves[0].name: expected a string, found a number. */
  readonly why: string;
  readonly #response: OneRPCResponse;

  constructor(method: string, response: OneRPCResponse, why: string) {
    super(method, `${method}'s answer of status ${String(response.status)} is not read: ${why}`);
    this.name = "OneRPCUnreadableAnswer";
    this.why = why;
    this.#response = response;
  }

  get response(): OneRPCResponse {
    return this.#response;
  }
}

/**
 * A type of the schema as JSON text. Both throw OneRPCWireError, whose message begins with nameOfTheWhole, what the caller
 * calls the text or the value: "the stored note".
 */
export interface OneRPCType<T> {
  readonly read: (text: string, nameOfTheWhole: string) => T;
  readonly write: (value: T, nameOfTheWhole: string) => string;
}

function oneRPCType<T>(from: (json: unknown) => T, to: (value: T) => string): OneRPCType<T> {
  return {
    read: (text, nameOfTheWhole) => inWhole(nameOfTheWhole, () => from(parsed(text))),
    write: (value, nameOfTheWhole) => inWhole(nameOfTheWhole, () => closedAndBounded(to(value))),
  };
}

/**
 * The most objects and arrays that stand open at once in a JSON that is read, as in Swift, whose smallest stack sets it.
 * The reader recurses, and a type that holds itself through a list lets the text say how deep: past the stack it throws
 * a RangeError.
 */
const mostNested = 64;

const notJSON = "not JSON";

/**
 * The same text, refused where it is nested past mostNested, ends with an object, an array or a string still open, or is
 * no JSON as it closes another than is open, or has a quote or an opening bracket where none begins: each does as the
 * first thing, or after [, a comma or a colon, and a quote after { too. A bracket in a string opens nothing.
 */
function closedAndBounded(text: string): string {
  // what closes each object and array that is open, the innermost last
  const closing: string[] = [];
  let isInString = false;
  // the last character that stands in no string and is no white space; at first a colon, after which a value stands too
  let previous = ":";
  for (let index = 0; index < text.length; index += 1) {
    const character = text.charAt(index);
    if (isInString) {
      if (character === "\\") {
        index += 1;
      } else if (character === '"') {
        isInString = false;
      }
      continue;
    }
    if (" \t\r\n".includes(character)) {
      continue;
    }
    if (character === '"') {
      if (!"{[,:".includes(previous)) {
        throw fault("", notJSON);
      }
      isInString = true;
    } else if (character === "{" || character === "[") {
      if (!"[,:".includes(previous)) {
        throw fault("", notJSON);
      }
      closing.push(character === "{" ? "}" : "]");
      if (closing.length > mostNested) {
        throw fault("", `nested deeper than ${String(mostNested)}`);
      }
    } else if ((character === "}" || character === "]") && closing.pop() !== character) {
      throw fault("", notJSON);
    }
    previous = character;
  }
  if (isInString || closing.length > 0) {
    throw fault("", "not JSON: it ends too early");
  }
  return text;
}

function parsed(text: string): unknown {
  // the types do not keep out what untyped code gives for a text, or for the body of an answer
  if (typeof text !== "string") {
    throw expected("a string", text);
  }
  if (text === "") {
    throw fault("", "empty, where a JSON object goes");
  }
  closedAndBounded(text);
  try {
    return JSON.parse(text);
  } catch {
    // no cause: the engine's message quotes the text
    throw fault("", notJSON);
  }
}

type OneRPCFields = Readonly<Record<string, unknown>>;

function isFields(json: unknown): json is OneRPCFields {
  return typeof json === "object" && json !== null && !Array.isArray(json);
}

/** No type predicate, as Array.isArray is: beside a list's own type that one gives items of any type. */
function isList(value: unknown): boolean {
  return Array.isArray(value);
}

/** What work gives, a fault in it told with the place it is at. */
function at<T>(place: string, work: () => T): T {
  try {
    return work();
  } catch (error) {
    throw error instanceof OneRPCWireError ? error.under(place) : error;
  }
}

/** What work gives, a fault in it told of the whole that has this name. */
function inWhole<T>(nameOfTheWhole: string, work: () => T): T {
  try {
    return work();
  } catch (error) {
    throw error instanceof OneRPCWireError ? error.withNameOfTheWhole(nameOfTheWhole) : error;
  }
}

/** The kind of a value, as a refusal names what it found: the value itself may be a token. */
function kindFound(value: unknown): string {
  if (value === null) {
    return "null";
  }
  if (value === undefined) {
    return "no value";
  }
  if (typeof value === "boolean") {
    return "true or false";
  }
  if (typeof value === "object") {
    return Array.isArray(value) ? "an array" : "an object";
  }
  return `a ${typeof value}`;
}

function unfit(what: string, found: string): OneRPCWireError {
  return fault("", `expected ${what}, found ${found}`);
}

function expected(what: string, json: unknown): OneRPCWireError {
  return unfit(what, kindFound(json));
}

/** Where a number goes, a number that is refused is one of another size, or a fraction. */
function expectedNumber(what: string, json: unknown): OneRPCWireError {
  return unfit(what, typeof json === "number" ? "another number" : kindFound(json));
}

/** The same of a value to write, which may be a number that JSON has none for. */
function expectedToWrite(what: string, value: unknown): OneRPCWireError {
  const isNone = typeof value === "number" && !Number.isFinite(value);
  return isNone ? unfit(what, "NaN or an infinity") : expectedNumber(what, value);
}

const wholeNumber = "a whole number from -(2^53 - 1) to 2^53 - 1, which is all a number here holds";

/** The milliseconds since 1970 of the years -9999 to 9999 in UTC, which a time is in, as in Swift. */
function isTime(milliseconds: number): boolean {
  return milliseconds >= -377_705_116_800_000 && milliseconds <= 253_402_300_799_999;
}

/**
 * The milliseconds since 1970 of a Date, one of another window or realm too, which is no instanceof this one's; undefined
 * of a value that is no Date.
 */
function millisecondsOf(value: unknown): number | undefined {
  try {
    return Date.prototype.getTime.call(value);
  } catch {
    return undefined;
  }
}

/** A string may hold half of a character, as "😀".slice(0, 1) does, which no UTF-8 holds and Swift does not read. */
function whole(text: string): string {
  if (/[\uD800-\uDFFF]/u.test(text)) {
    throw fault("", "a string with half of a character");
  }
  return text;
}

const read = {
  text: (json: unknown): string => {
    if (typeof json === "string") {
      return whole(json);
    }
    throw expected("a string", json);
  },
  flag: (json: unknown): boolean => {
    if (typeof json === "boolean") {
      return json;
    }
    throw expected("true or false", json);
  },
  whole: (json: unknown): number => {
    // + 0: JSON's -0 is 0 in a whole number
    if (typeof json === "number" && Number.isSafeInteger(json)) {
      return json + 0;
    }
    throw expectedNumber(wholeNumber, json);
  },
  double: (json: unknown): number => {
    // 1e999 is parsed as Infinity
    if (typeof json === "number" && Number.isFinite(json)) {
      return json;
    }
    throw expectedNumber("a number a Double holds", json);
  },
  time: (json: unknown): Date => {
    if (typeof json === "number" && Number.isInteger(json) && isTime(json)) {
      return new Date(json);
    }
    throw expectedNumber("a time as the milliseconds since 1970, in the years -9999 to 9999", json);
  },
  fields: (json: unknown): OneRPCFields => {
    if (isFields(json)) {
      return json;
    }
    throw expected("an object", json);
  },
  nothing: (json: unknown): void => {
    read.fields(json);
  },
  field: <T>(fields: OneRPCFields, key: string, from: (json: unknown) => T): T => {
    // a key of its own: every object has a toString and a constructor
    if (!Object.hasOwn(fields, key)) {
      throw fault(`.${key}`, "missing");
    }
    return at(`.${key}`, () => from(fields[key]));
  },
  optionalField: <T>(fields: OneRPCFields, key: string, from: (json: unknown) => T): T | undefined => {
    const isNone = !Object.hasOwn(fields, key) || fields[key] === null;
    return isNone ? undefined : read.field(fields, key, from);
  },
  list: <T>(from: (json: unknown) => T): ((json: unknown) => readonly T[]) => {
    return (json) => {
      if (!Array.isArray(json)) {
        throw expected("an array", json);
      }
      return json.map((item: unknown, index) => at(`[${String(index)}]`, () => from(item)));
    };
  },
  optional: <T>(from: (json: unknown) => T): ((json: unknown) => T | undefined) => {
    return (json) => (json === null ? undefined : from(json));
  },
  known: <T extends string>(values: readonly T[]): ((json: unknown) => T | OneRPCUnknown) => {
    return (json) => {
      const text = read.text(json);
      return values.find((value) => value === text) ?? { unknown: text };
    };
  },
  /** The one key of cases that fields has; one with none of them or two is refused. */
  oneOf: <T extends string>(fields: OneRPCFields, cases: readonly T[]): T => {
    const [first, ...others] = cases.filter((key) => Object.hasOwn(fields, key));
    if (first === undefined || others.length > 0) {
      const found = first === undefined ? "none of them" : "more than one of them";
      throw unfit(`an object with one of the keys (${cases.join(", ")})`, found);
    }
    return first;
  },
};

const write = {
  text: (value: string): string => {
    // the types do not keep out what untyped code gives, nor the undefined of an index past an array's end
    if (typeof value === "string") {
      return JSON.stringify(whole(value));
    }
    throw expected("a string", value);
  },
  flag: (value: boolean): string => {
    if (typeof value === "boolean") {
      return String(value);
    }
    throw expected("true or false", value);
  },
  whole: (value: number): string => {
    if (Number.isSafeInteger(value)) {
      return String(value);
    }
    throw expectedToWrite(wholeNumber, value);
  },
  double: (value: number): string => {
    if (!Number.isFinite(value)) {
      throw expectedToWrite("a number JSON can hold", value);
    }
    return Object.is(value, -0) ? "-0" : String(value);
  },
  time: (value: Date): string => {
    const milliseconds = millisecondsOf(value);
    if (milliseconds === undefined) {
      // not in the words of read.time: whoever gave the milliseconds that they ask for would be refused again
      throw expected("a Date", value);
    }
    if (isTime(milliseconds)) {
      return String(milliseconds);
    }
    throw fault("", "a time outside the years -9999 to 9999");
  },
  /** Refuses a value that is no object where a struct or an enum of structs goes. */
  object: (value: unknown): void => {
    if (!isFields(value)) {
      throw expected("an object", value);
    }
  },
  nothing: (): string => {
    return "{}";
  },
  fields: (fields: readonly string[]): string => {
    return `{${fields.filter((field) => field !== "").join(",")}}`;
  },
  field: <T>(key: string, value: T, to: (value: T) => string): string => {
    return `${JSON.stringify(key)}:${at(`.${key}`, () => to(value))}`;
  },
  /** No value is no key. */
  optionalField: <T>(key: string, value: T | undefined, to: (value: T) => string): string => {
    return value === undefined ? "" : write.field(key, value, to);
  },
  list: <T>(to: (value: T) => string): ((values: readonly T[]) => string) => {
    const item = (values: readonly T[], value: T, index: number): string => {
      // new Array<string>(2) holds no string, whatever its type says
      if (!Object.hasOwn(values, index)) {
        throw fault("", "an item never set");
      }
      return to(value);
    };
    return (values) => {
      // Array.from below would take a string's characters for items, and an object for an empty list
      if (!isList(values)) {
        throw expected("an array", values);
      }
      // Array.from and not map, which skips an item never set
      const items = Array.from(values, (value, index) => at(`[${String(index)}]`, () => item(values, value, index)));
      return `[${items.join(",")}]`;
    };
  },
  optional: <T>(to: (value: T) => string): ((value: T | undefined) => string) => {
    return (value) => (value === undefined ? "null" : to(value));
  },
  known: (value: string | OneRPCUnknown): string => {
    if (typeof value === "string") {
      return write.text(value);
    }
    if (isFields(value) && "unknown" in value) {
      return write.text(value.unknown);
    }
    throw expected("a string", value);
  },
  /** What a value is refused with whose kind is none of the cases, which the types keep out of typed code alone. */
  noneOf: (cases: readonly string[]): OneRPCWireError => {
    return unfit(`an object with one of the kinds (${cases.join(", ")})`, "none of them");
  },
};

const client = {
  get: async <O>(send: OneRPCSend, method: string, from: (json: unknown) => O): Promise<O> => {
    return client.answer(send, new OneRPCRequest("GET", method, undefined), from);
  },
  post: async <I, O>(
    send: OneRPCSend,
    method: string,
    input: I,
    to: (input: I) => string,
    from: (json: unknown) => O,
  ): Promise<O> => {
    let body: string;
    try {
      body = closedAndBounded(to(input));
    } catch (error) {
      throw error instanceof OneRPCWireError ? new OneRPCUnwritableInput(method, error.message) : error;
    }
    return client.answer(send, new OneRPCRequest("POST", method, body), from);
  },
  answer: async <O>(send: OneRPCSend, request: OneRPCRequest, from: (json: unknown) => O): Promise<O> => {
    const response = await send(request);
    try {
      if (response.status === 200) {
        return from(parsed(response.body));
      }
      throw new OneRPCRefused(request.name, response.status, OneRPCErrorBody$read(parsed(response.body)));
    } catch (error) {
      throw error instanceof OneRPCWireError
        ? new OneRPCUnreadableAnswer(request.name, response, error.message)
        : error;
    }
  },
};

// OneRPC writes what is above into every TypeScript file as it is. Below is what it writes for the schema of
// stubSchema in Tests/OneRPCTests/IntegrationTests.swift, which ONERPC_UPDATE=1 swift test writes here, so that each
// part above is compiled.

/** What every method's path starts with, relative to the server's base URL. */
const ONERPC_PATH_PREFIX = "v1/";

export type OneRPCErrorBody = E;

function OneRPCErrorBody$read(json: unknown): OneRPCErrorBody {
  return E$read(json);
}

export interface E {
  readonly code: string;
}

export type C = { readonly kind: "e"; readonly value: E } | { readonly kind: "f"; readonly value: E };

export namespace Ping {
  export interface Output {
    readonly stub: C;
  }
}

function E$read(json: unknown): E {
  const fields = read.fields(json);
  return {
    code: read.field(fields, "code", read.text),
  };
}

function E$write(value: E): string {
  write.object(value);
  return write.fields([write.field("code", value.code, write.text)]);
}

function Ping$Output$read(json: unknown): Ping.Output {
  const fields = read.fields(json);
  return {
    stub: read.field(fields, "stub", C$read),
  };
}

function Ping$Output$write(value: Ping.Output): string {
  write.object(value);
  return write.fields([write.field("stub", value.stub, C$write)]);
}

function C$read(json: unknown): C {
  const fields = read.fields(json);
  const kind = read.oneOf(fields, ["e", "f"]);
  switch (kind) {
    case "e":
      return { kind, value: read.field(fields, kind, E$read) };
    case "f":
      return { kind, value: read.field(fields, kind, E$read) };
  }
}

function C$write(value: C): string {
  write.object(value);
  switch (value.kind) {
    case "e":
      return write.fields([write.field(value.kind, value.value, E$write)]);
    case "f":
      return write.fields([write.field(value.kind, value.value, E$write)]);
    default:
      throw write.noneOf(["e", "f"]);
  }
}

/** Each type as JSON text, for a document, or a cache of the app's own: OneRPCJson.E.read(text, "the stored text"). */
export const OneRPCJson = {
  E: oneRPCType<E>(E$read, E$write),
  Ping: {
    Output: oneRPCType<Ping.Output>(Ping$Output$read, Ping$Output$write),
  },
};

/**
 * Calls a method over send, whose requests are
 * the Get and SignedOut methods', called before sign-in: they take no token.
 */
export class OneRPCSignedOutClient {
  readonly #send: OneRPCSend;

  constructor(send: OneRPCSend) {
    this.#send = send;
  }

  async ping(): Promise<Ping.Output> {
    return client.get(this.#send, "Ping", Ping$Output$read);
  }
}

/**
 * Calls a method over send, whose requests are
 * the SignedIn methods': each carries what tells the server who calls.
 */
export class OneRPCSignedInClient {
  readonly #send: OneRPCSend;

  constructor(send: OneRPCSend) {
    this.#send = send;
  }

  async pong(): Promise<void> {
    return client.post(this.#send, "Pong", undefined, write.nothing, read.nothing);
  }
}
