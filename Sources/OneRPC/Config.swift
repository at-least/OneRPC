import Foundation

/// What an API's files are. The schema's folder and the API file follow from the version and the module, relative to
/// the root generate is given; the Kotlin file and the server's are under the source root each is given, and the
/// TypeScript file in its folder.
public struct Config: Sendable {
  /// The API's version, a folder's name: its schema is Schema/<version>/, read with its subfolders, and every method's
  /// path starts with <version>/.
  public var version: String
  /// The module the server and the apps compile API.generated.swift in, at Sources/<module>/.
  public var module: String
  public var kotlin: Kotlin?
  public var typeScript: TypeScript?
  public var server: Server?

  public init(
    version: String, module: String, kotlin: Kotlin?, typeScript: TypeScript?, server: Server?
  ) {
    self.version = version
    self.module = module
    self.kotlin = kotlin
    self.typeScript = typeScript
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

/// Where a web app's file is written: API.generated.ts in folder.
public struct TypeScript: Sendable {
  /// Relative to the root, which it may leave.
  public var folder: String

  public init(folder: String) {
    self.folder = folder
  }
}

/// Where the server's file is written: <module>Server/API.server.generated.swift under sourceRoot, a module that
/// imports the API's.
public struct Server: Sendable {
  /// The folder of the modules of the package the server's module is in, relative to the root, which it may leave.
  public var sourceRoot: String

  public init(sourceRoot: String) {
    self.sourceRoot = sourceRoot
  }
}

public struct Refusal: Error, Equatable, CustomStringConvertible {
  public let description: String

  /// One line, whatever it quotes: a type or a raw value may be written over several.
  init(_ what: String) {
    description = "OneRPC: " + asOneLine(what)
  }

  init(_ faults: [Fault]) {
    let inOrder = faults.enumerated().sorted { first, second in
      let (a, b) = (first.element, second.element)
      guard let placeA = a.place else { return b.place == nil && first.offset < second.offset }
      guard let placeB = b.place else { return true }
      return (placeA, first.offset) < (placeB, second.offset)
    }
    description = inOrder.map { Refusal($0.element.text).description }.joined(separator: "\n")
  }

  /// A line or more of each, in their order.
  init(_ refusals: [Refusal]) {
    description = refusals.map(\.description).joined(separator: "\n")
  }

  init(_ refusal: Refusal, after faults: [Fault]) {
    description = (faults.map { Refusal($0.text).description } + [refusal.description])
      .joined(separator: "\n")
  }
}

/// What stands over several lines in one, so that each line the program prints begins as its own do. A text of one line
/// stays as it is.
func asOneLine(_ text: String) -> String {
  let isLineEnd = { (character: Character) in "\n\r\r\n".contains(character) }
  guard text.contains(where: isLineEnd) else { return text }
  return text.split(whereSeparator: isLineEnd)
    .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
}

/// The one order of paths. Two that differ and are one String, é in its two spellings, stand in the order of their bytes:
/// Swift's own < gives such two no order, and they would stand as a folder gave them.
func isInOrder(path one: String, before other: String) -> Bool {
  one == other ? one.utf8.lexicographicallyPrecedes(other.utf8) : one < other
}

/// A line of a file in the schema's folder: one of the schema, or the record of what is released.
struct SchemaPlace: Comparable, CustomStringConvertible {
  let file: String
  let line: Int

  var description: String { "\(file):\(line)" }

  static func == (one: SchemaPlace, other: SchemaPlace) -> Bool {
    one.line == other.line && one.file.utf8.elementsEqual(other.file.utf8)
  }

  static func < (one: SchemaPlace, other: SchemaPlace) -> Bool {
    one.file.utf8.elementsEqual(other.file.utf8)
      ? one.line < other.line : isInOrder(path: one.file, before: other.file)
  }
}

struct Fault: Equatable {
  /// nil for a fault of no line: of a Config, of the schema as a whole or of a path that is a link.
  let place: SchemaPlace?
  let text: String

  init(_ what: String) {
    place = nil
    text = what
  }

  init(_ what: String, at place: SchemaPlace, column: Int? = nil) {
    self.place = place
    text = "\(place):\(column.map { "\($0):" } ?? "") \(what)"
  }
}

/// Why a check gives nothing of a value, thrown in its place. For a value of a Config, text is the whole refusal. For a
/// case, it is the words after what names the case, which the caller writes before them.
struct Wrong: Error {
  let text: String
}
