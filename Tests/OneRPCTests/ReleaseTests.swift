import Foundation
import Testing

@testable import OneRPC

private let record = "Schema/v1/API.released.txt"

private func config(version: String = "v1") -> Config {
  Config(version: version, module: "API", kotlin: nil, typeScript: nil, server: nil)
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
  enum NoteApp: String { case notes, web = "the web" }
  struct Extra {}
  struct Catalog: Document { var all: [Note]; var top: Note? }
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

  func write(_ text: String, to path: String = "Schema/v1/Notes.swift") throws {
    let file = root.appending(path: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }

  func text(of path: String) throws -> String {
    try String(contentsOf: root.appending(path: path), encoding: .utf8)
  }

  /// Gives back what the generate program says it did.
  @discardableResult
  func run(_ words: [String]) throws -> [String] {
    var said: [String] = []
    try carryOut(
      words, of: [config()], root: root, elapsed: { .milliseconds(41) }, say: { said.append($0) })
    return said
  }

  /// The files first, as release writes no record while one is not what the schema generates.
  @discardableResult
  func release() throws -> [String] {
    try run([])
    return try run(["release"])
  }

  func refusal(_ words: [String]) -> String {
    do {
      return "refused nothing: \(try run(words))"
    } catch {
      return "\(error)"
    }
  }

  func refusal(version: String = "v1") -> String {
    do {
      _ = try generate(config(version: version), root: root)
      return "generate refused nothing"
    } catch {
      return "\(error)"
    }
  }
}

struct ReleaseTests {
  @Test func releaseWritesEachThingTheWireHolds() throws {
    let project = try Project(notes)
    try project.release()
    let released = try project.text(of: record)
    #expect(
      released == """
        // What the released apps send and read, written by OneRPC's generateMain for the word release. DO NOT EDIT.
        // generate refuses a schema that changes it; a new method or a new document is no change.
        Catalog: Document
        Catalog.all: [Note]
        Catalog.top: Note?
        Extra: struct
        ListNotes: Get
        ListNotes.Output.notes: [Note]
        Note: struct
        Note.app: NoteApp
        Note.due: at: Date?
        Note.id: String
        Note.rows: [[Int?]]
        NoteApp: String
        NoteApp.notes: known value
        NoteApp.the web: known value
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
    (
      "var id: String\n", "var id: Int\n", 3,
      "Note.id is Int and is released as String; put it back"
    ),
    (
      "var id: String\n", "var id: String?\n", 3,
      "Note.id is String? and is released as String; put it back"
    ),
    (
      "var top: Note?", "var top: Note", 11,
      "Catalog.top is Note and is released as Note?; put it back"
    ),
    (
      "var due: Date?", "var due: Date", 4,
      "Note.due: at is Date and is released as Date?; put it back"
    ),
    (
      "\"due: at\"", "\"due\"", 2,
      "Note.due: at is gone and is released as Date?; put it back"
    ),
    ("var note: Note; ", "", 14, "PutNote.Input.note is gone and is released as Note; put it back"),
    (
      "web = \"the web\"", "web", 9,
      "NoteApp.the web is gone and is released as known value; put it back"
    ),
    (
      "var app: NoteApp", "var app: NoteApp?", 5,
      "Note.app is NoteApp? and is released as NoteApp; put it back"
    ),
    (
      "enum Ping: SignedOut { struct Input {}",
      "enum Ping: SignedOut { struct Input { var a: Int? }",
      18, "Ping.Input.a is added and Ping is released; take it out"
    ),
    (
      "Extra {}", "Extra { var a: Int? }", 10, "Extra.a is added and Extra is released; take it out"
    ),
    (
      "Ping: SignedOut", "Ping: SignedIn", 18,
      "Ping is SignedIn and is released as SignedOut; put it back"
    ),
  ])
  func aChangeOfWhatIsReleasedIsRefusedWhereItIsWritten(
    was: String, now: String, line: Int, what: String
  ) throws {
    let project = try Project(notes)
    try project.release()
    try project.write(notes.replacing(was, with: now))
    let refusal = project.refusal()
    #expect(
      refusal.contains(
        "OneRPC: Schema/v1/Notes.swift:\(line): \(what), as installed apps hold \(what.prefix { $0 != "." && $0 != " " }) as \(record) has it, and write the change as a method or a document of another name, or in a new version, a Config of a new version, whose schema is a folder of its own under Schema/"
      ), "the refusal is\n\(refusal)")
  }

  /// A JSON name may hold a dot, and what stands before the dot may be the name of another field.
  @Test(arguments: [
    (
      "    var noteCount: Int?\n", "case noteCount = \"shelf.notes\", shelf", "case shelf", 8,
      "PutNote.Output.shelf.notes is gone and is released as Int?; put it back"
    ),
    (
      "  var app: String\n", "case id, app = \"id.app\"", "case id", 1,
      "Note.id.app is gone and is released as String; put it back"
    ),
    (
      "  var part: String\n", "case input = \"Input\", part = \"Input.part\"",
      "case input = \"Input\"", 14,
      "Shelf.Input.part is gone and is released as String; put it back"
    ),
  ])
  func aFieldThatIsGoneIsToldAtItsStructWhateverItsJSONNameHolds(
    field: String, keys: String, left: String, line: Int, what: String
  ) throws {
    let dotted = """
      struct Note {
        var id: String
        var app: String
        enum CodingKeys: String, CodingKey { case id, app = "id.app" }
      }
      enum PutNote: SignedIn {
        struct Input { var note: Note }
        struct Output {
          var noteCount: Int?
          var shelf: Shelf
          enum CodingKeys: String, CodingKey { case noteCount = "shelf.notes", shelf }
        }
      }
      struct Shelf {
        var input: String
        var part: String
        enum CodingKeys: String, CodingKey { case input = "Input", part = "Input.part" }
      }
      struct Refused: Error { var code: String }
      """
    let project = try Project(dotted)
    try project.release()
    try project.write(dotted.replacing(field, with: "").replacing(keys, with: left))
    #expect(
      project.refusal().hasPrefix("OneRPC: Schema/v1/Notes.swift:\(line): \(what), as installed"),
      "\(project.refusal())")
  }

  @Test func aReleasedMethodTakenOutIsRefusedOnce() throws {
    let project = try Project(notes)
    try project.release()
    try project.write(
      notes.replacing("enum ListNotes: Get { struct Output { var notes: [Note] } }\n", with: ""))
    let refusal = project.refusal()
    #expect(
      refusal.hasPrefix(
        "OneRPC: ListNotes is gone and is released as Get; put it back, as installed apps"),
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
    ("a known value", notes.replacing("case notes, web", with: "case notes, paper, web")),
    (
      "a struct that is a document too",
      notes.replacing("struct Note {", with: "struct Note: Document {")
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
    try project.release()
    try project.write(schema)
    #expect(project.refusal() == "generate refused nothing", "\(what)")
  }

  @Test func theNextReleaseAddsWhatIsNewAndFreezesItToo() throws {
    let project = try Project(notes)
    try project.release()
    let more = notes + "\nenum Count: Get { struct Output { var all: Int } }"
    try project.write(more)
    let before = try project.text(of: record)
    #expect(!before.contains("Count"))
    try project.release()
    let released = try project.text(of: record)
    #expect(released.contains("\nCount: Get\nCount.Output.all: Int\n"))
    try project.write(more.replacing("var all: Int", with: "var all: Double"))
    #expect(
      project.refusal().contains("Count.Output.all is Double and is released as Int"))
  }

  /// A new method, document, struct or enum stands for what is new with it, and a line more of what was released before
  /// for itself.
  @Test func releaseSaysWhatIsReleasedNowAndWasNotBefore() throws {
    let project = try Project(notes)
    let first = try project.release()
    #expect(
      first.contains(
        "OneRPC: v1: released now and not before, which cannot be taken back: Catalog: Document, Extra: struct, ListNotes: Get, Note: struct, NoteApp: String, Ping: SignedOut, PutNote: SignedIn, Refused: Error"
      ), "\(first)")
    try project.write(
      notes.replacing("case notes, web", with: "case notes, paper, web") + """

        struct Tag { var name: String }
        enum TagNote: SignedIn { struct Input { var tag: Tag }; struct Output {} }
        struct Tags: Document { var all: [Tag] }
        """)
    let second = try project.release()
    #expect(
      second.contains(
        "OneRPC: v1: released now and not before, which cannot be taken back: NoteApp.paper: known value, Tag: struct, TagNote: SignedIn, Tags: Document"
      ), "\(second)")
    let third = try project.release()
    #expect(third.contains("OneRPC: v1: nothing is released that was not before"), "\(third)")
  }

  @Test func releaseSaysAStructThatIsADocumentNow() throws {
    let project = try Project(notes)
    try project.release()
    try project.write(notes.replacing("struct Note {", with: "struct Note: Document {"))
    let said = try project.release()
    #expect(
      said.contains(
        "OneRPC: v1: released now and not before, which cannot be taken back: Note: Document"),
      "\(said)")
  }

  @Test func releaseRefusesAChangeAndLeavesTheRecordAsItIs() throws {
    let project = try Project(notes)
    try project.release()
    let before = try project.text(of: record)
    try project.write(notes.replacing("var id: String\n", with: "var id: Int\n"))
    // the files are of the changed schema, as release refuses stale ones whatever the record holds
    try FileManager.default.removeItem(at: project.root.appending(path: record))
    try project.run([])
    try project.write(before, to: record)
    let refusal = project.refusal(["release"])
    #expect(refusal.contains(": Note.id is Int and is released as String; "), "\(refusal)")
    let after = try project.text(of: record)
    #expect(after == before)
  }

  /// A release made before such a pair was refused: neither can be renamed, and Linux builds its Kotlin.
  @Test(arguments: [
    // two types, with a method that holds both
    (
      "struct Paper { var a: Int }\nstruct Note { var b: Int }\nenum Put: Get { struct Output { var a: Paper; var b: Note } }",
      "Paper", "NOTE"
    ),
    // two methods, with a field and with none
    (
      "enum Paper: Get { struct Output { var a: Int } }\nenum Note: Get { struct Output { var a: Int } }",
      "Paper", "NOTE"
    ),
    (
      "enum Paper: Get { struct Output {} }\nenum Note: Get { struct Output {} }", "Paper", "NOTE"
    ),
    // a type and a method
    (
      "struct Paper { var a: Int }\nenum Note: Get { struct Output { var a: Paper } }", "Paper",
      "NOTE"
    ),
    // two cases, and one of each name that the generated enum has
    (either(of: "paper", "note"), "paper", "nOTE"),
    (either(of: "paper", "note"), "paper", "companion"),
    (either(of: "paper", "note"), "paper", "oneRPCCases"),
  ])
  func aPairThatDiffersInCapitalsAloneAndIsReleasedIsTaken(
    schema: String, other: String, twin: String
  ) throws {
    let project = try Project(schema + "\nstruct Refused: Error { var code: String }")
    try project.release()
    for path in [record, "Schema/v1/Notes.swift"] {
      try project.write(project.text(of: path).replacing(other, with: twin), to: path)
    }
    let released = try project.text(of: record).split(separator: "\n").sorted()
    let refusal = project.refusal()
    #expect(refusal == "generate refused nothing")
    let said = try project.release()
    #expect(said.contains("OneRPC: v1: nothing is released that was not before"), "\(said)")
    let again = try project.text(of: record).split(separator: "\n").sorted()
    #expect(again == released)
  }

  /// Both names are released, and one is written with a small letter by mistake: it is given back its own.
  @Test func aReleasedNameIsGivenBesideAnotherItDiffersFromInCapitalsAlone() throws {
    let schema = """
      struct Note { var a: Int }
      struct Paper { var b: Int }
      enum Put: Get { struct Output { var a: Note; var b: Paper } }
      struct Refused: Error { var code: String }
      """
    let project = try Project(schema)
    try project.release()
    let released = try project.text(of: record).replacing("Paper", with: "NOTE")
    try project.write(released, to: record)
    let respelt = schema.replacing("Note", with: "note").replacing("Paper", with: "NOTE")
    try project.write(respelt)
    let refusal = project.refusal()
    #expect(
      refusal.contains(
        "; the name differs from Note, as it is released, in capitals alone; write Note"),
      "\(refusal)")
  }

  /// The refusal that gives a name and the one that says what is gone name one thing to write: a schema that follows both
  /// is taken.
  @Test(arguments: [
    (
      "enum FAQ: Get { struct Output { var a: Int } }",
      "enum faq: Get { struct Output { var a: Int } }",
      "a method is named faq; begin its name with a capital letter A to Z; the name differs from FAQ, as it is released, in capitals alone; write FAQ if it is that one, else another name; its name is its path, so the path changes with it",
      "enum FAQ: Get { struct Output { var a: Int } }"
    ),
    (
      "struct NOTE { var a: Int }\nenum Put: Get { struct Output { var a: NOTE } }",
      "struct note { var a: Int }\nenum Put: Get { struct Output { var a: note } }",
      "a schema struct is named note; begin its name with a capital letter A to Z; the name differs from NOTE, as it is released, in capitals alone; write NOTE if it is that one, else another name",
      "struct NOTE { var a: Int }\nenum Put: Get { struct Output { var a: NOTE } }"
    ),
    (
      "enum STATE: String { case on }\nenum Put: Get { struct Output { var a: STATE } }",
      "enum state: String { case on }\nenum Put: Get { struct Output { var a: state } }",
      "an enum is named state; begin its name with a capital letter A to Z; the name differs from STATE, as it is released, in capitals alone; write STATE if it is that one, else another name",
      "enum STATE: String { case on }\nenum Put: Get { struct Output { var a: STATE } }"
    ),
    // of a released pair, which of the two it is
    (
      "enum Faq: Get { struct Output {} }\nenum FAQ: Get { struct Output {} }",
      "enum fAQ: Get { struct Output {} }\nenum faq: Get { struct Output {} }",
      "a method is named faq; begin its name with a capital letter A to Z; the name differs from FAQ or Faq, as it is released, in capitals alone; write FAQ or Faq if it is that one, else another name; its name is its path, so the path changes with it",
      "enum FAQ: Get { struct Output {} }\nenum Faq: Get { struct Output {} }"
    ),
    // of two methods, each of which is told so, one is put back
    (
      "enum FAQ: Get { struct Output { var a: Int } }",
      "enum fAQ: Get { struct Output { var a: Int } }\nenum faq: Get { struct Output { var a: Int } }",
      "a method is named faq; begin its name with a capital letter A to Z; the name differs from FAQ, as it is released, in capitals alone; write FAQ if it is that one, else another name; its name is its path, so the path changes with it",
      "enum FAQ: Get { struct Output { var a: Int } }\nenum Other: Get { struct Output { var a: Int } }"
    ),
    // of another kind than the released one, which is put back beside it
    (
      "enum FAQ: Get { struct Output { var a: Int } }",
      "struct faq { var a: Int }\nenum Put: Get { struct Output { var a: faq } }",
      "a schema struct is named faq; begin its name with a capital letter A to Z; the name differs from FAQ, as it is released, in capitals alone; write FAQ if it is that one, else another name",
      "enum FAQ: Get { struct Output { var a: Int } }\nstruct Other { var a: Int }\nenum Put: Get { struct Output { var a: Other } }"
    ),
    // a type that a case or a field holds
    (
      "enum Either { case a(Note) }\nstruct Note { var b: Int }\nenum Put: Get { struct Output { var a: Either } }",
      "enum Either { case a(NOTE) }\nenum Put: Get { struct Output { var a: Either } }",
      "Either.a holds NOTE, and no schema struct NOTE is declared; hold Note, as it is released, case a(Note), or declare struct Name { var field: Type }, by a name of its own, and hold it, case a(Name)",
      "enum Either { case a(Note) }\nstruct Note { var b: Int }\nenum Put: Get { struct Output { var a: Either } }"
    ),
    (
      "struct FAQ { var b: Int }\nenum Put: Get { struct Output { var a: [FAQ] } }",
      "struct Faq { var b: Int }\nenum Put: Get { struct Output { var a: [faq] } }",
      "Put.Output.a has type [faq], and no schema struct or enum faq is declared; hold FAQ, as it is released, var a: [FAQ], or write another type; ",
      "struct FAQ { var b: Int }\nenum Put: Get { struct Output { var a: [FAQ] } }"
    ),
    (
      "struct FAQ { var b: Int }\nenum Put: Get { struct Output { var a: FAQ } }",
      "struct faq { var b: Int }\nenum Put: Get { struct Output { var a: Faq } }",
      "Put.Output.a has type Faq, and no schema struct or enum Faq is declared; hold FAQ, as it is released, var a: FAQ, or write another type; ",
      "struct FAQ { var b: Int }\nenum Put: Get { struct Output { var a: FAQ } }"
    ),
    // a struct to declare is given no name beside it
    (
      "struct NAME { var b: Int }\nenum Put: Get { struct Output { var a: NAME } }",
      "enum Either { case a(Type) }\nenum Other: Get { struct Output { var a: Either } }",
      "declare struct Name2 { var field: Type }, by a name of its own, and hold it, case a(Name2)",
      "struct NAME { var b: Int }\nenum Put: Get { struct Output { var a: NAME } }\nenum Either { case a(Name2) }\nstruct Name2 { var field: String }\nenum Other: Get { struct Output { var a: Either } }"
    ),
  ])
  func aNameGivenBesideAReleasedOneInOtherCapitalsIsTakenWithIt(
    released: String, now: String, words: String, followed: String
  ) throws {
    let end = "\nstruct Refused: Error { var code: String }"
    let project = try Project(released + end)
    try project.release()
    try project.write(now + end)
    let refusal = project.refusal()
    #expect(refusal.contains("is gone and is released as"), "\(refusal)")
    #expect(refusal.contains(words), "\(refusal)")
    try project.write(followed + end)
    let ofTheNext = project.refusal()
    #expect(ofTheNext == "generate refused nothing")
  }

  /// One between backticks is told of them alone, and FAQ is told to be put back beside it: the next run says of the two
  /// what they differ in.
  @Test func aNameInBackticksBesideAReleasedOneInOtherCapitalsIsFollowedRunByRun() throws {
    let end = "\nstruct Refused: Error { var code: String }"
    func method(_ name: String) -> String { "enum \(name): Get { struct Output { var a: Int } }" }
    let project = try Project(method("FAQ") + end)
    try project.release()
    try project.write(method("`Faq`") + end)
    let refusal = project.refusal()
    #expect(
      refusal.contains(
        "FAQ is gone and is released as Get (Schema/v1/API.released.txt); put it back"),
      "\(refusal)")
    #expect(
      refusal.contains(
        "a method is named `Faq`, and Faq is no word Swift reserves; write it with no backticks, Faq, wherever the schema names it"
      ), "\(refusal)")
    try project.write("\(method("Faq"))\n\(method("FAQ"))\(end)")
    let ofTheNext = project.refusal()
    #expect(
      ofTheNext.contains(
        "a method is named Faq, which differs in capitals alone from FAQ at Schema/v1/Notes.swift:2: "
      ), "\(ofTheNext)")
    #expect(ofTheNext.contains("; give it another name; its name is its path"), "\(ofTheNext)")
    try project.write("\(method("Other"))\n\(method("FAQ"))\(end)")
    let ofTheLast = project.refusal()
    #expect(ofTheLast == "generate refused nothing")
  }

  /// The part may hold the released declaration, so no refusal says that Note is free, taken or gone.
  @Test func aReleasedNameThatAPartLeftUnreadMayDeclareIsNotGiven() throws {
    let note = "struct Note { var b: Int }"
    let end = """

      enum Put: Get { struct Output { var a: Note } }
      struct Refused: Error { var code: String }
      """
    let project = try Project(note + end)
    try project.release()
    let method = "\nenum note: Get { struct Output { var c: Int } }"
    try project.write("#if DEBUG\n\(note)\n#endif\(method)\(end)")
    let refusal = project.refusal()
    #expect(
      refusal.contains(
        "a method is named note; begin its name with a capital letter A to Z; no name is given here, as what another refusal says is not read may have it; its name is its path"
      ), "\(refusal)")
    #expect(!refusal.contains("is gone"), "\(refusal)")
    try project.write(note + method.replacing("note", with: "Other") + end)
    let ofTheNext = project.refusal()
    #expect(ofTheNext == "generate refused nothing")
  }

  /// The struct is told to be put back, and no other is given to the case in its place.
  @Test func aCaseOfAReleasedStructThatIsRespeltIsNotToldToHoldTheNewName() throws {
    let schema = """
      enum Either { case a(NOTE) }
      struct NOTE { var b: Int }
      enum Put: Get { struct Output { var a: Either; var b: [NOTE] } }
      struct Refused: Error { var code: String }
      """
    let project = try Project(schema)
    try project.release()
    try project.write(
      schema.replacing("struct NOTE", with: "struct Note").replacing("[NOTE]", with: "[Note]"))
    let refusal = project.refusal()
    #expect(refusal.contains("NOTE is gone and is released as struct"), "\(refusal)")
    #expect(
      "\(refusal)\n".contains(
        "no schema struct NOTE is declared; declare struct NOTE { var field: Type }\n"),
      "\(refusal)")
  }

  /// The new one is refused, though it stands in a file before the released one's, or before it in the enum.
  @Test(arguments: [
    (
      "struct Note { var a: Int }\nenum Put: Get { struct Output { var a: Note } }",
      "struct NOTE { var b: Int }\nenum Other: Get { struct Output { var b: NOTE } }",
      "Schema/v1/A.swift:1: a schema struct is named NOTE, which differs in capitals alone from Note at Schema/v1/Notes.swift:1: "
    ),
    (
      "struct Note { var a: Int }\nenum Put: Get { struct Output { var a: Note } }",
      "enum NOTE: Get { struct Output { var b: Int } }",
      "Schema/v1/A.swift:1: a method is named NOTE, which differs in capitals alone from Note at Schema/v1/Notes.swift:1: "
    ),
    (
      "enum Ping: Get { struct Output { var a: Int } }",
      "enum PING: Get { struct Output { var b: Int } }",
      "Schema/v1/A.swift:1: a method is named PING, which differs in capitals alone from Ping at Schema/v1/Notes.swift:1: "
    ),
  ])
  func theNewOfTwoNamesThatDifferInCapitalsAloneIsRefusedWhereverItStands(
    released: String, new: String, words: String
  ) throws {
    let project = try Project(released + "\nstruct Refused: Error { var code: String }")
    try project.release()
    try project.write(new, to: "Schema/v1/A.swift")
    let refusal = project.refusal()
    #expect(refusal.hasPrefix("OneRPC: " + words), "\(refusal)")
    #expect(!refusal.contains("\n"), "\(refusal)")
  }

  @Test func theNewOfTwoCasesThatDifferInCapitalsAloneIsRefusedWhereverItStands() throws {
    let released = """
      enum Either { case ab(Held) }
      struct Held { var a: Int }
      enum Put: SignedIn { struct Input { var held: Either }; struct Output {} }
      struct Refused: Error { var code: String }
      """
    let project = try Project(released)
    try project.release()
    try project.write(released.replacing("case ", with: "case aB(Held), "))
    let refusal = project.refusal()
    #expect(
      refusal.hasPrefix(
        "OneRPC: Schema/v1/Notes.swift:1: Either.aB is a case which differs in capitals alone from ab: "
      ), "\(refusal)")
    #expect(!refusal.contains("\n"), "\(refusal)")
  }

  /// The second copy lacks a released method and has a fault of its own: the record is not this version's, so neither is
  /// told.
  @Test(arguments: [notes, "enum Ping: Get {}"])
  func aCopyOfAReleasedSchemaUnderAnotherPrefixIsToldToLeaveTheRecordOut(copy: String) throws {
    let project = try Project(notes)
    try project.release()
    try project.write(copy, to: "Schema/v2/Notes.swift")
    try project.write(try project.text(of: record), to: "Schema/v2/API.released.txt")
    #expect(
      project.refusal(version: "v2")
        == "OneRPC: Schema/v2/API.released.txt is released with the paths under \"v1/\", another version's, and this version's are under \"v2/\"; a new version's folder has no API.released.txt until its own release, so take it out"
    )
  }

  @Test func aLineReleaseDoesNotWriteIsRefusedWithItsPlace() throws {
    let project = try Project(notes)
    try project.release()
    try project.write(try project.text(of: record) + "=======\n", to: record)
    #expect(
      project.refusal()
        == "OneRPC: \(record):24: \"=======\" is no line of a release's record; restore the file as it was committed"
    )
  }

  @Test func theErrorBodysChangeIsANewVersionAloneAsTheSchemaHasOne() throws {
    let project = try Project(notes)
    try project.release()
    try project.write(
      notes.replacing("var code: String }", with: "var code: String; var why: String? }"))
    #expect(
      project.refusal()
        == "OneRPC: Schema/v1/Notes.swift:12: Refused.why is added and Refused is released; take it out, as installed apps hold Refused as \(record) has it, and write the change in a new version, a Config of a new version, whose schema is a folder of its own under Schema/"
    )
  }

  /// Windows and git's autocrlf write them.
  @Test func aRecordWithCarriageReturnsHoldsWhatItHeld() throws {
    let project = try Project(notes)
    try project.release()
    try project.write(try project.text(of: record).replacing("\n", with: "\r\n"), to: record)
    #expect(project.refusal() == "generate refused nothing")
    try project.write(notes.replacing("var id: String\n", with: "var id: Int\n"))
    #expect(project.refusal().contains("Note.id is Int and is released as String"))
  }

  @Test func aRecordThatHoldsNothingIsRefusedAndNotTakenForNoRelease() throws {
    let project = try Project(notes)
    try project.write("", to: record)
    #expect(
      project.refusal()
        == "OneRPC: \(record) has no line pathPrefix, which every release's record has; restore the file as it was committed"
    )
  }

  /// A checkout never makes it so, and no line of it can be named.
  @Test func aRecordThatIsNotUTF8IsRefused() throws {
    let project = try Project(notes)
    let file = project.root.appending(path: record)
    try Data([0xFF, 0xFE, 0x41]).write(to: file)
    #expect(
      project.refusal()
        == "OneRPC: \(record) is not UTF-8 text; restore the file as it was committed")
  }

  /// A folder is in its place, which no user reads as a file.
  @Test func aRecordThatIsThereAndCannotBeReadIsNotTakenForNone() throws {
    let project = try Project(notes)
    try project.write("", to: record + "/Kept.txt")
    let refusal = project.refusal()
    #expect(refusal.hasPrefix("OneRPC: \(record) cannot be read, "), "\(refusal)")
  }

  @Test func aJSONNameOfOtherBytesIsAnotherName() throws {
    let accented = notes.replacing("\"due: at\"", with: "\"\u{E9}\"")
    let project = try Project(accented)
    try project.release()
    try project.write(notes.replacing("\"due: at\"", with: "\"e\u{301}\""))
    #expect(project.refusal().contains("is gone and is released as Date?"))
  }

  /// Told of the struct alone, its writer would take that out too.
  @Test func aReleasedMethodTakenOutIsToldBesideWhatItLeavesBehind() throws {
    let alone = """
      struct Note { var id: String }
      struct Refused: Error { var code: String }
      enum PutNote: SignedIn { struct Input { var note: Note }; struct Output {} }
      enum Ping: SignedOut { struct Input {}; struct Output {} }
      """
    let project = try Project(alone)
    try project.release()
    try project.write(
      alone.replacing(
        "enum PutNote: SignedIn { struct Input { var note: Note }; struct Output {} }\n", with: ""))
    let refusal = project.refusal()
    #expect(
      refusal.hasPrefix(
        "OneRPC: PutNote is gone and is released as SignedIn (\(record)); put it back\nOneRPC: Schema/v1/Notes.swift:1: Note is declared and no method or document reaches it;"
      ), "the refusal is\n\(refusal)")
  }

  /// To Swift the letter U+0D4E and the / after it are one Character.
  @Test(arguments: ["v2", "a\u{D4E}"])
  func aVersionsFolderInsideAnothersIsRefused(inner: String) throws {
    let project = try Project(notes)
    try project.release()
    try project.write(try project.text(of: record), to: "Schema/v1/\(inner)/API.released.txt")
    #expect(
      project.refusal()
        == "OneRPC: Schema/v1/ holds Schema/v1/\(inner)/API.released.txt, another version's, and is read with its subfolders; move that version to Schema/<version>/, beside this one"
    )
  }

  @Test func twoVersionsBesideEachOtherAreEachTheirOwn() throws {
    let project = try Project(notes)
    try project.release()
    try project.write(
      notes.replacing("var id: String\n", with: "var id: Int\n"), to: "Schema/v2/Notes.swift")
    _ = try generate(config(version: "v2"), root: project.root)
    #expect(project.refusal() == "generate refused nothing")
  }

  /// An installed app that meets a case it has not reads nothing of the body, so one more is a change, as a known
  /// value more is not.
  @Test(arguments: [
    (
      "case google(Google), apple(Apple)", "case google(Google)", 1,
      "Login.apple is gone and is released as Apple; put it back"
    ),
    (
      "case google(Google), apple(Apple)",
      "case google(Google), apple(Apple)\n  case phone(Google)",
      3, "Login.phone is added and Login is released; take it out"
    ),
    (
      "apple(Apple)", "apple(Google)", 2,
      "Login.apple is Google and is released as Apple; put it back"
    ),
  ])
  func aCaseOfAnEnumOfStructsAnInstalledAppReadsIsNeitherAddedNorTakenOutNorRetyped(
    was: String, now: String, line: Int, what: String
  ) throws {
    let project = try Project(logins)
    try project.release()
    let written = try project.text(of: record)
    #expect(
      written.contains("Login: enum\nLogin.apple: Apple\nLogin.google: Google\n"), "\(written)")
    #expect(project.refusal() == "generate refused nothing")
    try project.write(logins.replacing(was, with: now))
    let refusal = project.refusal()
    #expect(
      refusal.contains("OneRPC: Schema/v1/Notes.swift:\(line): \(what)"),
      "the refusal is\n\(refusal)")
  }

  /// An installed app sends the cases it has and reads none, and the server's switch has no default.
  @Test func aCaseMoreOfAnEnumOnlyInputsHoldIsNoChangeUntilAReleasedMethodAnswersIt() throws {
    let answers = "\nenum Me: Get { struct Output { var login: Login } }"
    let sent = logins.replacing(answers, with: "")
    let project = try Project(sent)
    try project.release()
    let phone = { (schema: String) in
      schema.replacing("apple(Apple)\n", with: "apple(Apple), phone(Phone)\n")
        + "\nstruct Phone { var number: String }"
    }
    try project.write(phone(sent))
    #expect(project.refusal() == "generate refused nothing")
    // an app that calls Me is built with the case
    try project.write(phone(logins))
    try project.release()
    let released = try project.text(of: record)
    #expect(released.contains("\nLogin.phone: Phone\n"))
    try project.write(
      phone(logins).replacing("phone(Phone)\n", with: "phone(Phone), mail(Phone)\n"))
    #expect(project.refusal().contains("Login.mail is added and Login is released; take it out"))
  }

  @Test(arguments: [
    ("case google(Google), apple(Apple)", "case google(Google)", "Login.apple is gone"),
    ("apple(Apple)", "apple(Google)", "Login.apple is Google and is released as Apple"),
    ("struct Google { ", "struct Google { var mail: String?; ", "Google.mail is added"),
    ("var login: Login; ", "var login: Login; var at: Int?; ", "SignIn.Input.at is added"),
  ])
  func everyOtherChangeOfWhatAnInputHoldsIsRefused(was: String, now: String, what: String) throws {
    let sent = logins.replacing("\nenum Me: Get { struct Output { var login: Login } }", with: "")
    let project = try Project(sent)
    try project.release()
    try project.write(sent.replacing(was, with: now))
    #expect(project.refusal().contains(what), "\(project.refusal())")
  }

  @Test(arguments: [
    "enum Me: Get { struct Output { var all: [Login?]? } }",
    "enum Me: SignedIn { struct Input {}; struct Output { var page: Page } }\nstruct Page { var all: [Login] }",
    "struct Page: Document { var login: Login }",
    "struct Page: Document { var either: Either }\nenum Either { case a(Held) }\nstruct Held { var login: Login }",
  ])
  func aCaseMoreOfAnEnumAnInstalledAppReadsIsRefusedHoweverItIsHeld(reader: String) throws {
    let held = logins.replacing("enum Me: Get { struct Output { var login: Login } }", with: reader)
    let project = try Project(held)
    try project.release()
    try project.write(held.replacing("apple(Apple)\n", with: "apple(Apple), phone(Apple)\n"))
    #expect(project.refusal().contains("Login.phone is added and Login is released"))
  }

  @Test func aCaseMoreOfAnEnumTheErrorBodyHoldsIsRefused() throws {
    let held = logins.replacing("\nenum Me: Get { struct Output { var login: Login } }", with: "")
      .replacing("var code: String }\nenum", with: "var code: String; var login: Login? }\nenum")
    let project = try Project(held)
    try project.release()
    try project.write(held.replacing("apple(Apple)\n", with: "apple(Apple), phone(Apple)\n"))
    #expect(project.refusal().contains("Login.phone is added and Login is released"))
  }

  @Test func anEnumOfKnownValuesTurnedIntoOneOfStructsIsRefused() throws {
    let structs = "enum Login {\n  case google(Google), apple(Apple)\n}"
    // Google and Apple stay reached
    let known =
      "enum Login: String { case google, apple }\nstruct Both: Document { var google: Google; var apple: Apple }"
    let project = try Project(logins.replacing(structs, with: known))
    try project.release()
    try project.write(logins)
    #expect(project.refusal().contains("Login is enum and is released as String; put it back"))
  }

  @Test(arguments: [
    ("enum Login: Codable {", "Login is written enum Login: Codable"),
    ("enum `Login` {", "write it with no backticks, Login, wherever the schema names it"),
  ])
  func aReleasedDeclarationThatIsRefusedIsNotToldAsGone(written: String, words: String) throws {
    let project = try Project(logins)
    try project.release()
    try project.write(logins.replacing("enum Login {", with: written))
    let refusal = project.refusal()
    #expect(refusal.contains(words), "\(refusal)")
    #expect(!refusal.contains("is gone"), "\(refusal)")
  }

  @Test func aReleasedEnumOfStructsIsNoLackOfItselfBesideAnotherFault() throws {
    let project = try Project(logins)
    try project.release()
    try project.write(logins + "\nstruct Alone {}")
    let refusal = project.refusal()
    #expect(refusal.hasPrefix("OneRPC: Schema/v1/Notes.swift:9: Alone is declared"), "\(refusal)")
  }

  /// To Swift the . before the mark is no . but one Character with it, and the field would be of no struct.
  @Test func aFieldMoreWhoseJSONNameBeginsWithAMarkIsRefused() throws {
    let project = try Project(notes)
    try project.release()
    try project.write(
      notes.replacing(
        "struct Extra {}",
        with:
          "struct Extra { var a: Int?; enum CodingKeys: String, CodingKey { case a = \"\u{302}a\" } }"
      ))
    #expect(
      project.refusal().contains("Extra.\u{302}a is added and Extra is released; take it out"),
      "\(project.refusal())")
  }

  /// To Swift the mark after the . of Output. and the letter before the ? of an optional are one Character with it, and
  /// the enum would be one that no app reads.
  @Test(arguments: [
    (
      "Login",
      "{ var login: Login; enum CodingKeys: String, CodingKey { case login = \"\u{302}l\" } }"
    ),
    ("Login\u{D4E}", "{ var login: Login\u{D4E}? }"),
  ])
  func aCaseMoreOfAnEnumAnInstalledAppReadsIsRefusedHoweverItIsSpelt(name: String, output: String)
    throws
  {
    let held = logins.replacing("{ var login: Login }", with: output)
      .replacing("enum Login {", with: "enum \(name) {")
      .replacing("Input { var login: Login;", with: "Input { var login: \(name);")
    let project = try Project(held)
    try project.release()
    try project.write(held.replacing("apple(Apple)\n", with: "apple(Apple), phone(Apple)\n"))
    #expect(
      project.refusal().contains("\(name).phone is added and \(name) is released"),
      "\(project.refusal())")
  }

  /// Character.isNewline is true of each, and a JSON name and a known value may hold it.
  @Test(arguments: ["\u{2028}", "\u{2029}", "\u{85}"])
  func aRecordReleaseWroteIsReadBack(separator: String) throws {
    let project = try Project(
      notes.replacing("\"due: at\"", with: "\"due\(separator)at\"")
        .replacing("\"the web\"", with: "\"the\(separator)web\""))
    try project.release()
    #expect(project.refusal() == "generate refused nothing")
  }
}

/// A schema whose enum of structs has these two cases.
private func either(of first: String, _ second: String) -> String {
  "enum Either { case \(first)(Held), \(second)(Held) }\nstruct Held { var a: Int }\nenum Put: Get { struct Output { var held: Either } }"
}

private let logins = """
  enum Login {
    case google(Google), apple(Apple)
  }
  struct Google { var token: String }
  struct Apple { var token: String; var code: String }
  struct Refused: Error { var code: String }
  enum SignIn: SignedOut { struct Input { var login: Login; var apple: Apple }; struct Output {} }
  enum Me: Get { struct Output { var login: Login } }
  """
