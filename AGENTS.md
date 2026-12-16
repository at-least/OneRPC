# OneRPC

README.md is the manual of a project that uses OneRPC. This file is for work on OneRPC itself.

## Documents

- README.md says nothing of how OneRPC is built or tested, and this file nothing of how it is used. What a test or a
  step of the gate checks is said by its name and its comment, in no document.
- README.md's code blocks are a package the gate builds and runs (the step `readme`): a block is a file of it when its
  first line is `// <path>.swift`, and `consumerFiles` in `Gate/Sources/OneRPCGate/Readings.swift` finds the manifest
  and the commands. Its other code blocks are compiled by nobody: check them by hand against the runtime when a name
  in them changes.

## Where things are

- `Sources/OneRPC/`: the module, which reads the schema and writes the files. `Runtime.generated.swift` there holds the
  text of the runtimes below, which the writers put in each file.
- The runtime is what every generated file holds whatever the schema, kept as code this repository compiles:
  - Swift: `Sources/Runtime/API/Runtime.swift` and `Sources/Runtime/Server/Runtime.swift`, each a target of its own,
    which every API file and every server file ends with. `Stub.swift` beside the first stands for a schema's part.
  - Kotlin: `integration/kotlin/src/runtime/kotlin/app/api/Runtime.kt`, above the line in it that says so; below is the
    smallest schema's part, so that each of its parts is called. That part is what the writer writes for a schema of
    one-letter names, whose lines fit the layout's width. A generated file takes its own package and, for a library,
    `internal` in place of each top-level `public`.
  - TypeScript: `integration/typescript/src/Runtime.ts`, with the same schema's part below the same line.
- `integration/swift/Schema/v1/Wire.swift`: the schema the wire format is tested on. Its fields hold every shape
  `generate` takes, and a test fails when it takes a shape no such field holds.
- `integration/`: what the module writes from that schema, a sample of every type in `wire.json`, and each app's wire
  tests, all generated; the client tests and the server tests beside them are written by hand. Each number's and each
  time's sample is one a narrower reader changes (an odd `Int` or `Int64` above 2^53, a `Double` a third past an
  integer, a time off the whole second). TypeScript's wire tests hold samples of their own, whose whole numbers are as
  odd just below 2^53.
- `integration/reduced`: two APIs that lack a kind of method, the versions `v1` and `v2` of its `Schema/`. Its
  `TwoVersions`, written by hand, answers both side by side, as a server of two versions does.
- `Gate/`: the gate, a package of its own on [OneGate](https://github.com/at-least/OneGate). `Gate.swift` lists its
  parts and `Apps.swift` the steps of `apps`, with the system that runs each and the files it reads.

## After a change of the runtime or of a writer

`swift test` fails while `Runtime.generated.swift` or a generated file under `integration/` is stale. `ONERPC_UPDATE=1
swift test` rewrites them. After a change of the runtime it is run twice, as the module that writes `integration/` is
built with the text the first run wrote. The gate checks these files and never rewrites them.

## Gate

```
gate test          # before each commit, on this machine's system
gate test --all    # before a tag, once on a machine of one's own
gate passed        # before a tag: GitHub's machines passed HEAD, on Linux and on macOS
```

GitHub's machines run the whole gate for each push to main or to a branch `mac/<subject>`
(`.github/workflows/gate.yml`).

## On macOS

- Linux runs every step, the Mac `swift` and `reduced` alone: the apps' Foundation is the system's own, and a wire test
  can pass on Linux and fail on the Mac. On Linux `gate test` so gives no word of the Mac's.
- A change to `integration/swift`, `integration/reduced`, `integration/wire.json` or `Sources/Runtime/` is pushed first
  to a branch `mac/<subject>`, for the Mac's word before main has it. Once `gate passed` holds for the commit, main
  fast-forwards to it: GitHub does not run it again, as the pass is noted on the commit.

## A version's tag

- The message of a version's tag says whether the wire changed, what is sent or read: "The wire is as in 0.21.1", or
  each request and answer that differs. It also says what a project changes to move up, and gives each refusal and each
  `why` whose text changed, old and new, as projects' tests compare those texts.

## Removing a public name

- A public name taken out or renamed, of the module or of what every generated file holds (`Sources/Runtime/`,
  `Runtime.kt`, `Runtime.ts`), stays as a declaration that does not compile where it is used and
  names what to write: `@available(*, unavailable, renamed: "OneRPCSignedInTransport")` in Swift, `@kotlin.Deprecated("…",
  kotlin.ReplaceWith("…"), kotlin.DeprecationLevel.ERROR)` in Kotlin, in full as a schema may have a struct named
  `Deprecated`, and in TypeScript the two lines below. Without it a project that moves up is told only that the type is
  not found.

  ```ts
  export declare const OneRPCSession: new (renamed: "write OneRPCSignedInClient") => never;
  export type OneRPCSession = "write OneRPCSignedInClient";
  ```
- The module's own is taken out by the next minor version. A runtime's is taken out by the first minor version after
  its own that changes that language's runtime for another reason, and by none before: to take it out alone changes
  each project's generated file, and runs each project's tests of it, for nothing the project uses.
