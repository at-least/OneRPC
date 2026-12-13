import Foundation
import OneRPC
import Testing

private let record = "Schema/API.released.txt"

private func config(pathPrefix: String = "v1/") -> Config {
  Config(
    pathPrefix: pathPrefix, schemaFolder: "Schema/", swiftFolder: "API/", kotlin: nil, server: nil)
}

private let notes = """
  import Foundation
  struct Note {
    var id: String
    var due: Date?
    var app: NoteApp
    var rows: [[Int?]]
    enum CodingKeys: String, CodingKey { case id, due = "due: at", app, rows }
  }
  enum NoteApp: String { case notes }
  struct Extra {}
  struct Catalog: Document { var top: Note? }
  struct Refused: Error { var code: String }
  enum PutNote: SignedIn {
    struct Input { var note: Note; var extra: Extra }
    struct Output {}
  }
  enum ListNotes: Get { struct Output { var notes: [Note] } }
  enum Ping: SignedOut { struct Input {}; struct Output {} }
  """

/// A folder that holds the schema, gone when the test ends.
private final class Project {
  let root = FileManager.default.temporaryDirectory.appending(
    path: "OneRPC-\(UUID().uuidString)")

  init(_ schema: String) throws {
    try write(schema)
  }

  deinit {
    try? FileManager.default.removeItem(at: root)
  }

  func write(_ text: String, to path: String = "Schema/Notes.swift") throws {
    let file = root.appending(path: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }

  func text(of path: String) throws -> String {
    try String(contentsOf: root.appending(path: path), encoding: .utf8)
  }

  func refusal(pathPrefix: String = "v1/") -> String {
    do {
      _ = try generate(config(pathPrefix: pathPrefix), root: root)
      return "generate refused nothing"
    } catch {
      return "\(error)"
    }
  }
}

struct ReleaseTests {
  @Test func releaseWritesEachThingTheWireHolds() throws {
    let project = try Project(notes)
    try release(config(), root: project.root)
    #expect(
      try project.text(of: record) == """
        // What the released apps send and read, written by OneRPC's release(). DO NOT EDIT.
        // generate refuses a schema that changes it; a new method or a new document is no change.
        Catalog: Document
        Catalog.top: Note?
        Extra: struct
        ListNotes: Get
        ListNotes.Output.notes: [Note]
        Note: struct
        Note.app: String
        Note.due: at: Date?
        Note.id: String
        Note.rows: [[Int?]]
        Ping: SignedOut
        PutNote: SignedIn
        PutNote.Input.extra: Extra
        PutNote.Input.note: Note
        Refused: Error
        Refused.code: String
        pathPrefix: "v1/"

        """)
    #expect(project.refusal() == "generate refused nothing")
  }

  @Test(arguments: [
    ("var id: String\n", "var id: Int\n", 3, "Note.id is Int and is released as String"),
    ("var id: String\n", "var id: String?\n", 3, "Note.id is String? and is released as String"),
    ("var top: Note?", "var top: Note", 11, "Catalog.top is Note and is released as Note?"),
    (
      "\"due: at\"", "\"due\"", 2,
      "Note.due: at is gone and is released as Date?"
    ),
    ("var note: Note; ", "", 14, "PutNote.Input.note is gone and is released as Note"),
    (
      "var code: String }", "var code: String; var why: String? }", 12,
      "Refused.why is added and Refused is released"
    ),
    (
      "enum Ping: SignedOut { struct Input {}",
      "enum Ping: SignedOut { struct Input { var a: Int? }",
      18, "Ping.Input.a is added and Ping is released"
    ),
    ("Extra {}", "Extra { var a: Int? }", 10, "Extra.a is added and Extra is released"),
    ("Ping: SignedOut", "Ping: SignedIn", 18, "Ping is SignedIn and is released as SignedOut"),
  ])
  func aChangeOfWhatIsReleasedIsRefusedWhereItIsWritten(
    was: String, now: String, line: Int, what: String
  ) throws {
    let project = try Project(notes)
    try release(config(), root: project.root)
    try project.write(notes.replacing(was, with: now))
    let refusal = project.refusal()
    #expect(
      refusal.contains(
        "OneRPC: Schema/Notes.swift:\(line): \(what) (\(record)); an installed app holds it as it was, so put it back, and write the change as a method or a document of another name or as a new version, a schema folder and a pathPrefix of its own"
      ), "the refusal is\n\(refusal)")
  }

  @Test func aReleasedMethodTakenOutIsRefusedOnce() throws {
    let project = try Project(notes)
    try release(config(), root: project.root)
    try project.write(
      notes.replacing("enum ListNotes: Get { struct Output { var notes: [Note] } }\n", with: ""))
    let refusal = project.refusal()
    #expect(
      refusal.hasPrefix("OneRPC: ListNotes is gone and is released as Get (\(record));"),
      "the refusal is\n\(refusal)")
    #expect(!refusal.contains("\n"), "the refusal is\n\(refusal)")
  }

  @Test(arguments: [
    (
      "a new method, what it holds, and a new document",
      notes + """

        struct Tag { var name: String }
        enum TagNote: SignedIn { struct Input { var note: Note; var tag: Tag }; struct Output {} }
        struct Tags: Document { var all: [Tag] }
        """
    ),
    ("a known value", notes.replacing("case notes }", with: "case notes, paper }")),
    (
      "known values taken for a String",
      notes.replacing("var app: NoteApp", with: "var app: String").replacing(
        "enum NoteApp: String { case notes }\n", with: "")
    ),
    (
      "another order, a comment and a field's other Swift name",
      notes.replacing(
        "  var id: String\n  var due: Date?\n",
        with: "  /// None.\n  var at: Date?\n  var id: String\n"
      ).replacing("due = \"due: at\"", with: "at = \"due: at\"")
    ),
  ])
  func whatNoInstalledAppSeesIsNoChange(what: String, schema: String) throws {
    let project = try Project(notes)
    try release(config(), root: project.root)
    try project.write(schema)
    #expect(project.refusal() == "generate refused nothing", "\(what)")
  }

  @Test func theNextReleaseAddsWhatIsNewAndFreezesItToo() throws {
    let project = try Project(notes)
    try release(config(), root: project.root)
    let more = notes + "\nenum Count: Get { struct Output { var all: Int } }"
    try project.write(more)
    #expect(!(try project.text(of: record)).contains("Count"))
    try release(config(), root: project.root)
    #expect(try project.text(of: record).contains("\nCount: Get\nCount.Output.all: Int\n"))
    try project.write(more.replacing("var all: Int", with: "var all: Double"))
    #expect(
      project.refusal().contains("Count.Output.all is Double and is released as Int"))
  }

  @Test func releaseRefusesAChangeAndLeavesTheRecordAsItIs() throws {
    let project = try Project(notes)
    try release(config(), root: project.root)
    let before = try project.text(of: record)
    try project.write(notes.replacing("var id: String\n", with: "var id: Int\n"))
    #expect(throws: Refusal.self) { try release(config(), root: project.root) }
    #expect(try project.text(of: record) == before)
  }

  @Test func aCopyOfAReleasedSchemaUnderAnotherPrefixIsToldToLeaveTheRecordOut() throws {
    let project = try Project(notes)
    try release(config(), root: project.root)
    #expect(
      project.refusal(pathPrefix: "v2/")
        == "OneRPC: pathPrefix is \"v2/\" and \(record) was released with \"v1/\"; a new version is a schema folder of its own, which has no API.released.txt until its own release"
    )
  }

  @Test func aLineReleaseDoesNotWriteIsRefusedWithItsPlace() throws {
    let project = try Project(notes)
    try release(config(), root: project.root)
    try project.write(try project.text(of: record) + "=======\n", to: record)
    #expect(
      project.refusal()
        == "OneRPC: \(record):20: \"=======\" is no line release() writes; restore the file as it was committed"
    )
  }
}
