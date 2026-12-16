import Foundation
import OneGate
import OneRPCGate

// What `gate` runs, from the repository's root.
let repository = exitOnError {
  try Repository(
    root: FileManager.default.currentDirectoryPath, home: NSHomeDirectory(),
    cache: ProcessInfo.processInfo.environment["XDG_CACHE_HOME"])
}
gateMain(on: [.linux, .macOS], test: TestCommand { _ in repository.parts() })
