# OneRPC

## On macOS

- Nothing is edited, gated or committed on the Mac: `gate test <mac-ssh-host>` (with `--all`, every step) runs on Linux and refuses to
  start elsewhere.
- The gate's part `apps` copies `integration/swift` and `integration/reduced` to the Mac it is given, runs
  `swift test` in each there over ssh, and removes the copy: the apps'
  Foundation is the Mac's, and a wire test can pass on Linux and fail there.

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
