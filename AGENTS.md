# OneRPC

README.md is the manual of a project that uses OneRPC. This file is for work on OneRPC itself.

## Documents

- README.md says nothing of how OneRPC is built or tested, and this file nothing of how it is used. What a test or a
  step of the gate checks is said by its name and by its `why` in `one-gate.json`, in no document.
- Each Swift, Kotlin and TypeScript block of README.md is compiled as it stands there, but those of `Schema/v1/`, which
  `generate` reads and no compiler does. A Swift block whose first line is `// <path>.swift` is that file of a consumer's
  package, which the step `readme` makes, and `consumerFiles` in `checks/Sources/readme-package/ConsumerFiles.swift` finds
  the manifest and the commands. Any other block of the three stands in one of the files that `filesOfBlocks` in
  `Tests/OneRPCTests/ReadmeTests.swift` names, where what it takes from an app or a server is declared around it.

## Where things are

- `Sources/OneRPC/`: the module, which reads the schema and writes the files. `Runtime.generated.swift` there holds the
  text of the runtimes below, which the writers put in each file.
- The runtime is what every generated file holds whatever the schema, kept as code this repository compiles:
  - Swift: `Sources/Runtime/API/Runtime.swift` and `Sources/Runtime/Server/Runtime.swift`, each a target of its own,
    which every API file and every server file ends with. `Stub.swift` beside the first stands for a schema's part.
  - Kotlin: `integration/kotlin/src/runtime/kotlin/app/api/Runtime.kt`, above the line in it that says so; below is a small
    schema's part, which declares what the runtime names of a schema's. That part is what the writer writes for a schema
    of one-letter names, whose lines fit the layout's width. A generated file takes its own package and, for a library,
    `internal` in place of each top-level `public`.
  - TypeScript: `integration/typescript/src/Runtime.ts`, with the same schema's part below the same line.
- `integration/swift/Schema/v1/Wire.swift`: the schema the wire format is tested on. A new shape of a field, or a new kind
  of method, that `generate` takes is written there first.
- `integration/`: what the module writes from that schema, a sample of every type in `wire.json`, and each app's wire
  tests, all generated; the client tests and the server tests beside them are written by hand. The samples are made in
  `Tests/OneRPCTests/WireFixture.swift`, and TypeScript's own in `TypeScriptWireTest.swift` beside it.
- `Sources/ReadmeBlocks/` in `integration/swift`, `app/readme/` among `integration/kotlin`'s tests and `src/readme/` in
  `integration/typescript`: README.md's blocks, compiled with the API of README.md's own schema, which is generated beside
  them (Swift's in `Sources/Readme/` and `Sources/ReadmeServer/`). Swift's are called by `Tests/ReadmeBlocksTests/`. The
  block of a program that generates two versions needs the module itself, so it is in
  `Tests/AcceptanceTests/ReadmeVersions.swift`.
- `integration/reduced`: two APIs that lack a kind of method, the versions `v1` and `v2` of its `Schema/`. Its
  `TwoVersions`, written by hand, answers both side by side, as a server of two versions does.
- `integration/refused`: what a compiler has to refuse of the files in `integration/swift`, a target for each kind of
  mistake. `integration/kotlin/src/removedNames` is the same of the Kotlin file, for the names that were taken out of it.
- `integration/kotlin/src/publicNames`: the program that lists what a Kotlin file declares, for `public-names` in `checks/`.
- `one-gate.json`: the gate, which [OneGate](https://github.com/at-least/one-gate)'s program `one-gate` runs, with the
  system that runs each step and the files it reads. `one-gate.Dockerfile` is what a whole run on Linux runs in.
- `checks/`: what the gate runs of this repository's own that `one-gate.json` cannot say, a package of its own, so that a
  project which takes OneRPC does not resolve what it depends on.

## What is decided of the design

Each of these stands until the owner of the repository changes it. A project that asks for one is answered with it, and
what is new about its case is put to the owner.

- What one project alone needs waits until a second one needs it: one project's need is no design. Waiting so: a public
  function from a `Date` to the milliseconds the wire has; one type for Swift's signed-in and signed-out transports; a
  client call that blocks; words for a type of a project's own that takes two shapes, a string or a list, which
  `OneRPCWire.read` tells as `expected an array`.
- A schema declares shapes and no rules of values, which are the server's and change more often than a released API may.
  Refused for that: formats (a UUID, a calendar date, a phone number, base64, an integer of 32 bits).
- Swift's `why` gives a fraction in an integer field no place. Foundation's decoder refuses one with an error of no path
  and no type. The second read of a body, `ValueFound`, finds the kind of the value at the path that an error gives, so
  here it has nowhere to look: a body may hold other fractions that are right, as a `Double`'s, and which number stands
  where an integer goes is said by the types of the body's fields, which a `Decodable` type tells to a decoder alone.
- The limit of a request's body and its timeout are the HTTP server's, and `oneRPCAnswer` has neither.
- OneRPC gives no client for tests that is both transports. Both are protocols of one same `send`, so a project's test has
  one type that takes both on, as `Transport` in `integration/swift/Tests/AppTests/APIClientTests.swift`: a type of
  OneRPC's would be one more way to make a call.
- `Int` and `Int64` have 64 bits and are not narrowed for JavaScript, as that would take from Swift and Kotlin what only
  TypeScript lacks. `Int64` as a `bigint` could come later with no change of the wire.
- Where a name of OneRPC's may meet a schema's, OneRPC's is changed, as a rule that forbids a name makes every project
  pay for a common name of ours: so a new one begins with `OneRPC`. Beside those and the rules of how a name is spelled,
  `generate` refuses a name of a language's or of an imported library's that the files use by its short name, one that a
  language takes for itself where the schema's would stand (a struct `Type`, a method `Then`, a field `self`, a case
  `none`), one that differs in capitals alone from a name whose Kotlin class stands beside its own, as a Mac holds the
  two classes' files as one (`refuseOneClassOfTwo`, `choiceCases`; one that a release's record holds is not refused for
  it), and the few of ours that stand in `Sources/OneRPC/Wire.swift` with their reasons (`takenNames`, `languagesOwn`,
  `constantsOwn`, a field's `_`). None is added there for a name of OneRPC's that can be changed.

## After a change of the runtime or of a writer

`swift test` fails while `Runtime.generated.swift` or a generated file under `integration/` is stale. `ONERPC_UPDATE=1
swift test`, run once, rewrites them all, after a change of the runtime too: the tests give the writers the runtimes as
their files hold them (`runtimesRead`), and not the text that the module is built with, which the next build takes from
`Runtime.generated.swift`. The gate checks these files and never rewrites them.

## Gate

```
one-gate test          # before each commit, on this machine's system
one-gate test --all    # before a tag, once on a machine of one's own
one-gate passed        # before a tag: HEAD passed the whole gate, on Linux and on macOS
```

Each push to main has the whole gate run: Linux's on GitHub's machine (`.github/workflows/gate.yml`), macOS's on the
mini, by its `one-gate test-main`.

## On macOS

- `one-gate.json` says which steps the Mac runs, those not `only-on` Linux, and why it runs them. `one-gate test` on Linux
  gives no word of the Mac's.
- A change of the module or its tests, or to a file that another such step `reads`, is run on the mini before main has
  it, once the generated files are written again: `on-mini one-gate test` in the checkout on boss, which takes along what
  is not committed yet.

## A version's tag

- A version is tagged as soon as `one-gate passed` names both systems for main's commit. Nobody is asked first; the owner
  is told afterwards, with what each project changes.
- Before a new minor version is tagged, README.md's manifest names it: `.upToNextMinor(from:)` of the one before never
  takes it.
- Each text a message gives as old or new is printed at both versions before the tag, and never taken from the code
  alone: a pushed tag is not reworded.
- The message of a version's tag says whether the wire changed, what is sent or read: "The wire is as in 0.21.1", or
  each request and answer that differs. It also says what a project changes to move up, and gives each refusal and each
  `why` whose text changed, old and new, as projects' tests compare those texts.

## Removing a public name

- A public name taken out or renamed, of the module or of what every generated file holds (`Sources/Runtime/`,
  `Runtime.kt`, `Runtime.ts`), stays as a declaration that does not compile where it is used and
  names what to write: `@available(*, unavailable, renamed: "OneRPCSignedInTransport")` in Swift, `@kotlin.Deprecated("…",
  kotlin.ReplaceWith("…"), kotlin.DeprecationLevel.ERROR)` in Kotlin, in full as a schema may have a struct named
  `Deprecated`, and with no `ReplaceWith` where the new call goes in another place than the old one, and in TypeScript
  the two lines below. Without it a project that moves up is told only that the type is not found.

  ```ts
  export declare const OneRPCSession: new (renamed: "write OneRPCSignedInClient") => never;
  export type OneRPCSession = "write OneRPCSignedInClient";
  ```

  A function or a method of TypeScript's has the words as its `this`, before the parameters it had, as a call that gives no
  argument is told them too: `keep(this: "write store()", id: string): never;`. An overload of TypeScript's stays as long
  as another of its name does: tsc answers a call of it with what the other takes, and never prints the words.
- The module's own is taken out by the next minor version. A runtime's is taken out by the first minor version after
  its own that changes that language's runtime for another reason, and by none before: to take it out alone changes
  each project's generated file, and runs each project's tests of it, for nothing the project uses.
