import Foundation

// Its comment holds what would end a Kotlin comment, or open one inside it, if it were written there as it is here.
/// A note, 一則筆記. Its body may hold */ and /*, /**/ and a/*/b, a $price and a ${total}, C:\notes and [brackets].
///
/// @param id looks like a tag of KDoc
//// is a line that begins with a slash, and this one ends with a backslash \
struct Note {
  /// Chosen by the app that made the note.
  var id: String
  /// May be empty: a note can be its title alone.
  ///
  /// Markdown, */ in it too.
  var body: String
  var pinned: Bool
  var tags: [String]
  var length: Int64
  var revision: Int64
  var limit: Int64?
  var edits: [Int64]
  var title: String?
  var locked: Bool?
  var flags: [Bool]
  var words: Int
  var views: Int?
  var marks: [Int]
  var due: Date?
  var origin: Origin?
}

/// What is clipped to a shelf.
enum Attachment {
  /// A page on the web. Its address may hold */ and /*.
  case link(Link)
  case photo(Photo)
  case shelves(Clipping)
  /// Nothing can be said of it.
  case `in`(Extra)
  // named by a word one of the languages reserves, or by a member of the generated types
  case `init`(Extra)
  case val(Extra)
  case hashValue(Extra)
  case serializer(Extra)
  case descriptor(Extra)
  case value(Extra)
  case encode(Extra)
}

struct Link {
  var url: String
}

struct Photo {
  var width: Int
  var taken: Date?
}

/// Other shelves: an enum may hold what holds it, through a list.
struct Clipping {
  var shelves: [Shelf]
}

struct Origin {
  /// The app the note was written in.
  var app: NoteApp
  var others: [NoteApp]
  var last: NoteApp?
  var reason: Reason
}

struct Reason {
  var word: Word
}

/// An app notes come from.
enum NoteApp: String {
  /// This one. It writes */ and /* in its notes.
  case notes
  case paper = "Paper 筆記"
  /// Not ours.
  case web, desk
}

// Its cases are words Swift or Kotlin reserves, names of members the generated types have, and the function that
// writes Kotlin's list of them.
enum Word: String {
  case `default`, `in`, `is`, `init`, val, hashCode, hashValue, serializer, listOf
}

struct Shelf {
  var name: String
  var notes: [Note]
  var top: Note?
  var weight: Double
  var rating: Double?
  var heights: [Double]
  var rows: [[Note]]
  var slots: [Note?]
  var labels: [String]?
  var opened: Date?
  var aliases: [String?]?
  var attachment: Attachment?
}

/// Puts the note on the caller's shelf, over the one of the same id.
enum PutNote: SignedIn {
  /// What the app holds of the note.
  struct Input {
    var note: Note
    /// The shelf's name.
    var shelf: String
  }

  /// The shelf with the note on it.
  struct Output {
    // named on the wire as a path through the field below, and before it, as the first that fits is not the one taken
    /// How many notes are on it.
    var noteCount: Int?
    var shelf: Shelf

    enum CodingKeys: String, CodingKey {
      case noteCount = "shelf.notes"
      case shelf
    }
  }
}

/// Keeps nothing: the answer is the shelf the note would make.
// The note here stays in the schema.
/// It is called before sign-in.
enum PutDraft: SignedOut {
  struct Input {
    var note: Note
    var weight: Double
    var attachment: Attachment?
  }

  struct Output {
    var shelf: Shelf
  }
}

/// Every shelf, as old as the cache in front of the server.
enum ListShelves: Get {
  struct Output {
    var shelves: [Shelf]
    var urlPath: String
    var marker: Extra
    var lastMarker: Extra?
    var markers: [Extra]

    enum CodingKeys: String, CodingKey {
      case shelves
      case urlPath = "url_path"
      case marker
      case lastMarker = "last_marker"
      case markers
    }
  }
}

enum Ping: SignedOut {
  struct Input {}

  struct Output {}
}

/// Starts a server that sleeps while nobody calls it.
enum Wake: Get {
  struct Output {}
}

/// How many shelves there are, counted at each call.
enum CountShelves: SignedOut {
  struct Input {}

  struct Output {
    var count: Int
  }
}

// Its function is named by a word Swift and Kotlin reserve; of its fields, Swift alone reserves the first's name,
// Kotlin alone the second's, and both the third's.
enum Is: SignedOut {
  struct Input {
    var `default`: String
    var val: String
    var `class`: String
  }

  struct Output {}
}

/// Answers nothing, and the same for a note that is not there.
enum DropNote: SignedIn {
  struct Input {
    var id: String
  }

  struct Output {}
}

enum WhoAmI: SignedIn {
  struct Input {}

  struct Output {
    var name: String
    /// When the caller signed in.
    var since: Date
  }
}

// Its name begins with K, which Swift takes U+212A, the Kelvin sign, for: a path that holds that is no method's.
enum Keep: SignedIn {
  struct Input {}

  struct Output {}
}

// Two methods with no field may differ in capitals alone, as Kotlin's compiler numbers the classes of their functions.
enum KEEP: SignedIn {
  struct Input {}

  struct Output {}
}

// Named as the verbs are, which Kotlin's file has as constants of its own: neither name is the files' to take.
struct GET {
  var path: String
}

enum POST: SignedIn {
  struct Input {
    var get: GET
  }

  struct Output {
    var got: [GET]
  }
}

/// What every refused call is answered with.
struct ErrorBody: Error {
  var code: String
  var message: String
  /// Seconds; 0 when trying again does not help.
  var retryAfter: Double
}

/// Holds no field.
struct Extra {}

// Its fields, and Album's, are not in their names' order, and isReissue and isrc are ordered one way by their bytes
// and the other with no regard to case.
/// The shop's albums.
struct Catalog: Document {
  var updated: Date
  var title: String
  var cover: Album?
  var albums: [Album]
}

/// Holds an enum of structs in each way a field can.
struct Board: Document {
  var first: Attachment
  var all: [Attachment]
  var last: Attachment?
  var slots: [Attachment?]
}

struct Album {
  var title: String
  var rating: Double
  var isrc: String?
  var isReissue: Bool
  var released: Date?
}

// The names that a language may take for its own, in each place a schema has a name. Words' fields and Reserved's cases
// are every word that Swift, Kotlin or TypeScript reserves and members that the generated types have or might: a word
// the writers do not escape does not compile here.
struct Words: Document {
  var id: String
  var abstract: String?
  var any: String?
  var arguments: String?
  var `as`: String?
  var `associatedtype`: String?
  var async: String?
  var await: String?
  var boolean: String?
  var `break`: String?
  var `case`: String?
  var `catch`: String?
  var `class`: String?
  var client: String?
  var component1: String?
  var const: String?
  var `continue`: String?
  var copy: String?
  var debugger: String?
  var declare: String?
  var `default`: String?
  var `defer`: String?
  var `deinit`: String?
  var delete: String?
  var description: String?
  var `do`: String?
  var `else`: String?
  var encode: String?
  var `enum`: String?
  var equals: String?
  var eval: String?
  var export: String?
  var extends: String?
  var `extension`: String?
  var `fallthrough`: String?
  var `false`: String?
  var `fileprivate`: String?
  var finally: String?
  var `for`: String?
  var fun: String?
  var `func`: String?
  var function: String?
  var get: String?
  var `guard`: String?
  var hash: String?
  var hashCode: String?
  var `if`: String?
  var implements: String?
  var `import`: String?
  var `in`: String?
  var `init`: String?
  var `inout`: String?
  var instanceof: String?
  var interface: String?
  var `internal`: String?
  var `is`: String?
  var key: String?
  var keyof: String?
  var kind: String?
  var length: String?
  var `let`: String?
  var module: String?
  var name: String?
  var namespace: String?
  var never: String?
  var new: String?
  var `nil`: String?
  var null: String?
  var number: String?
  var object: String?
  var `open`: String?
  var `operator`: String?
  var package: String?
  var `precedencegroup`: String?
  var `private`: String?
  var `protocol`: String?
  var prototype: String?
  var `public`: String?
  var read: String?
  var readonly: String?
  var `repeat`: String?
  var `rethrows`: String?
  var `return`: String?
  var serializer: String?
  var set: String?
  var `static`: String?
  var string: String?
  var `struct`: String?
  var `subscript`: String?
  var `super`: String?
  var `switch`: String?
  var symbol: String?
  var then: String?
  var this: String?
  var `throw`: String?
  var `throws`: String?
  var toJSON: String?
  var `true`: String?
  var `try`: String?
  var type: String?
  var `typealias`: String?
  var typeof: String?
  var undefined: String?
  var unknown: String?
  var val: String?
  var value: String?
  var `var`: String?
  var void: String?
  var when: String?
  var `where`: String?
  var `while`: String?
  var with: String?
  var write: String?
  var yield: String?
  // reserved by none: Swift takes U+212A, the Kelvin sign, for its K in a body's key
  var apiKey: String?
}

enum Reserved: String {
  case abstract, any, arguments, `as`, `associatedtype`, async, await, boolean, `break`, `case`,
    `catch`, `class`, client, component1, const, `continue`, copy, debugger, declare, `default`,
    `defer`, `deinit`, delete, description, `do`, `else`, encode, `enum`, equals, eval, export,
    extends, `extension`, `fallthrough`, `false`, `fileprivate`, finally, `for`, fun, `func`,
    function, get, `guard`, hash, hashCode, `if`, implements, `import`, `in`, `init`, `inout`,
    instanceof, interface, `internal`, `is`, key, keyof, kind, length, `let`, module, name,
    namespace, never, new, `nil`, null, number, object, `open`, `operator`, package,
    `precedencegroup`, `private`, `protocol`, prototype, `public`, read, readonly, `repeat`,
    `rethrows`, `return`, serializer, set, `static`, string, `struct`, `subscript`, `super`,
    `switch`, symbol, then, this, `throw`, `throws`, toJSON, `true`, `try`, type, `typealias`,
    typeof, undefined, unknown, val, value, `var`, void, when, `where`, `while`, with, write,
    yield
}

// The names every JavaScript object has are no field's, and are JSON names and cases as any other.
struct Inherited: Document {
  var text: String
  var maker: String?
  var held: Inheritance
  var reserved: Reserved?

  enum CodingKeys: String, CodingKey {
    case text = "toString"
    case maker = "constructor"
    case held
    case reserved
  }
}

enum Inheritance {
  case toString(Extra)
  case constructor(Extra)
  case valueOf(Extra)
}
