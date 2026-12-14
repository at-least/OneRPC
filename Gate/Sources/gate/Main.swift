import Foundation
import OneGate
import OneRPCGate

/// What the Makefile's targets run, from the repository's root.
@main struct Gate {
  static func main() {
    cleanUpWhenInterrupted()
    #if !os(Linux)
      say(.failed("gate: it runs from Linux and tests on the Mac over ssh: run make test on lab"))
      exit(2)
    #else
      let repository: Repository
      do {
        repository = try Repository(
          root: FileManager.default.currentDirectoryPath, home: NSHomeDirectory(),
          cache: ProcessInfo.processInfo.environment["XDG_CACHE_HOME"])
      } catch {
        say(.failed("gate: \(error)"))
        exit(2)
      }
      let arguments = Array(CommandLine.arguments.dropFirst())
      switch (arguments.first, arguments.count) {
      case ("test", 2) where !arguments[1].isEmpty:
        let mac = arguments[1]
        orExit { try refuseAMacNotReached(mac) }
        exit(
          runGate(
            repository.parts(mac: mac, say: say), repository: repository.root, run: .whole, say: say
          ))
      case ("quick", 2) where !arguments[1].isEmpty:
        let mac = arguments[1]
        orExit { try refuseAMacNotReached(mac) }
        let quick = Run.quick(gate: "Gate")
        exit(
          runGate(
            repository.parts(mac: mac, say: say), repository: repository.root, run: quick, say: say)
        )
      case ("format", 1):
        orExit {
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

  private static func orExit(_ work: () throws -> Void) {
    do {
      try work()
    } catch {
      exitIfInterrupted()
      say(.failed("gate: \(error)"))
      exit(1)
    }
  }
}

/// Unbuffered: the programs the gate runs write to the same terminal or log.
@Sendable func say(_ line: Line) {
  switch line {
  case .passed(let text): FileHandle.standardOutput.write(Data("\(text)\n".utf8))
  case .failed(let text): FileHandle.standardError.write(Data("\(text)\n".utf8))
  }
}
