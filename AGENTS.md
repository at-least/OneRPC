# OneRPC

## On macOS

- Nothing is edited, gated or committed on the Mac: `make test mac=<mac-ssh-host>` (with `all=1`, every step) runs on Linux and refuses to
  start elsewhere.
- The gate's part `apps` copies `integration/swift` and `integration/reduced` to the Mac it is given, runs
  `swift test` in each there over ssh, and removes the copy: the apps'
  Foundation is the Mac's, and a wire test can pass on Linux and fail there.
