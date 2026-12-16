# OneRPC

## On macOS

- `gate test` on the Mac runs the steps `swift` and `reduced`, `swift test` in copies of `integration/swift` and
  `integration/reduced`: the apps' Foundation is the Mac's, and a wire test can pass on Linux and fail there. On Linux
  it runs every step, with Linux's Foundation, so the Mac's word on a commit comes from GitHub's run, after the push to
  main.
- A change to `integration/swift`, `integration/reduced`, `integration/wire.json` or `Sources/Runtime/` is pushed first
  to a branch named `mac/<subject>`, which `.github/workflows/gate.yml` runs as it does main, for the Mac's word before
  main has it. Once `gate passed` holds for the commit, main fast-forwards to it: GitHub does not run it again, as the
  pass is noted on the commit.

## Removing a public name

- A public name taken out or renamed, of the module or of what every generated file holds (`Sources/Runtime/`,
  `Runtime.kt`, `Runtime.ts`), stays for one minor version as a declaration that does not compile where it is used and
  names what to write: `@available(*, unavailable, renamed: "OneRPCSignedInTransport")` in Swift, `@Deprecated("…",
  ReplaceWith("…"), DeprecationLevel.ERROR)` in Kotlin, and in TypeScript the two lines below. The next minor version
  takes it out. Without it a project that moves up is told only that the type is not found.

  ```ts
  export declare const OneRPCSession: new (renamed: "write OneRPCSignedInClient") => never;
  export type OneRPCSession = "write OneRPCSignedInClient";
  ```
