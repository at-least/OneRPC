import Foundation
import OneGate
import OneRPCGate

// What `gate` runs, from the repository's root: `gate test [--all] <mac host>`, on Linux alone, which tests on the Mac
// over ssh.
let repository = exitOnError {
  try Repository(
    root: FileManager.default.currentDirectoryPath, home: NSHomeDirectory(),
    cache: ProcessInfo.processInfo.environment["XDG_CACHE_HOME"])
}
gateMain(
  on: [.linux],
  test: TestCommand(words: ["<mac host>"]) { words in
    guard words.count == 1 else { throw Refused("want one Mac, by its ssh host") }
    try refuseAMacNotReached(words[0])
    return repository.parts(mac: words[0])
  })
