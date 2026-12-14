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
      if arguments == ["format"] {
        exitOnError {
          try repository.formatSwift()
          try repository.formatKotlin()
        }
        exit(0)
      }
      let (run, words) = exitOnError { try Run.askedWithWords(by: arguments, gate: "Gate") }
      guard words.count == 1, let mac = words.first, !mac.isEmpty, mac != "format" else {
        say(
          .failed(
            "gate: want the ssh host of a Mac, with --all for every step, or format: make test mac=<host>, "
              + "make test all=1 mac=<host> and make format run them"
          ))
        exit(2)
      }
      exitOnError { try refuseAMacNotReached(mac) }
      exit(runGate(repository.parts(mac: mac), repository: repository.root, run: run))
    #endif
  }
}
