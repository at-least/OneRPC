import Foundation
import OneGate
import OneRPCGate

/// What the Makefile's targets run, from the repository's root.
@main struct Gate {
  static func main() {
    #if !os(Linux)
      say(.failed("gate: it runs from Linux and tests on the Mac over ssh: run make test on lab"))
      exit(2)
    #else
      let repository = exitOnError {
        try Repository(
          root: FileManager.default.currentDirectoryPath, home: NSHomeDirectory(),
          cache: ProcessInfo.processInfo.environment["XDG_CACHE_HOME"])
      }
      let arguments = Array(CommandLine.arguments.dropFirst())
      switch (arguments.first, arguments.count) {
      case ("test", 2) where !arguments[1].isEmpty:
        let mac = arguments[1]
        exitOnError { try refuseAMacNotReached(mac) }
        exit(runGate(repository.parts(mac: mac), repository: repository.root, run: .whole))
      case ("quick", 2) where !arguments[1].isEmpty:
        let mac = arguments[1]
        exitOnError { try refuseAMacNotReached(mac) }
        exit(
          runGate(
            repository.parts(mac: mac), repository: repository.root, run: .quick(gate: "Gate")))
      case ("format", 1):
        exitOnError {
          try repository.formatSwift()
          try repository.formatKotlin()
        }
      default:
        say(
          .failed(
            "gate: want test <ssh host of a Mac>, quick <ssh host of a Mac> or format: make test mac=<host>, "
              + "make quick mac=<host> and make format run them"
          ))
        exit(2)
      }
    #endif
  }
}
