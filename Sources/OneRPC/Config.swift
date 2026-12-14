/// What an API's files are, by its version and its module; every path follows from them, relative to the root
/// generate is given.
public struct Config: Sendable {
  /// The API's version, a folder's name: its schema is Schema/<version>/, read with its subfolders, and every method's
  /// path starts with <version>/.
  public var version: String
  /// The module the server and the apps compile API.generated.swift in, at Sources/<module>/; the server's file is
  /// Sources/<module>Server/API.server.generated.swift, a module that imports it.
  public var module: String
  public var kotlin: Kotlin?
  /// Whether the server's file is written.
  public var server: Bool

  public init(version: String, module: String, kotlin: Kotlin?, server: Bool) {
    self.version = version
    self.module = module
    self.kotlin = kotlin
    self.server = server
  }
}

public struct Kotlin: Sendable {
  public var sourceRoot: String
  public var package: String
  public var visibility: Visibility

  /// What each top-level declaration of the file is written as.
  public enum Visibility: String, Sendable {
    case `public`
    /// For a library: the apps that take it see none of the file.
    case `internal`
  }

  public init(sourceRoot: String, package: String, visibility: Visibility = .public) {
    self.sourceRoot = sourceRoot
    self.package = package
    self.visibility = visibility
  }
}

public struct Refusal: Error, Equatable, CustomStringConvertible {
  public let description: String

  init(_ what: String) {
    description = "OneRPC: " + what
  }

  init(_ faults: [Fault]) {
    let inOrder = faults.enumerated().sorted { first, second in
      let (a, b) = (first.element, second.element)
      guard let fileA = a.file else { return b.file == nil && first.offset < second.offset }
      guard let fileB = b.file else { return true }
      return (fileA, a.line, first.offset) < (fileB, b.line, second.offset)
    }
    description = inOrder.map { Refusal($0.element.text).description }.joined(separator: "\n")
  }

  init(_ refusal: Refusal, after faults: [Fault]) {
    description = (faults.map { Refusal($0.text).description } + [refusal.description])
      .joined(separator: "\n")
  }
}

struct Fault: Equatable {
  let file: String?
  let line: Int
  let text: String

  init(_ what: String) {
    file = nil
    line = 0
    text = what
  }

  init(_ what: String, file: String, line: Int, column: Int? = nil) {
    self.file = file
    self.line = line
    text = "\(file):\(line):\(column.map { "\($0):" } ?? "") \(what)"
  }
}
