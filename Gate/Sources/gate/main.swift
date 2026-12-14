import Foundation
import OneGate
import OneRPCGate

// What `gate` runs, from the repository's root: `gate test [--all] <mac host>` and `gate format`.
#if os(Linux)
  let repository = exitOnError {
    try Repository(
      root: FileManager.default.currentDirectoryPath, home: NSHomeDirectory(),
      cache: ProcessInfo.processInfo.environment["XDG_CACHE_HOME"])
  }
  gateMain(
    test: TestCommand(words: ["<mac host>"]) { words in
      guard words.count == 1 else { throw Refused("want one Mac, by its ssh host") }
      try refuseAMacNotReached(words[0])
      return repository.parts(mac: words[0])
    },
    commands: [
      Command("format") { _, _ in
        try repository.formatSwift()
        try repository.formatKotlin()
      }
    ])
#else
  say(.failed("gate: it runs from Linux and tests on the Mac over ssh: run make test on lab"))
  exit(2)
#endif
