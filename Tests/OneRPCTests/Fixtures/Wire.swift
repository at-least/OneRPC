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

struct Origin {
  /// The app the note was written in.
  @Always var app: NoteApp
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
    var shelf: Shelf
  }
}

/// Keeps nothing: the answer is the shelf the note would make.
// The note here stays in the schema.
/// It is called before sign-in.
enum PutDraft: SignedOut {
  struct Input {
    var note: Note
    var weight: Double
  }

  struct Output {
    var shelf: Shelf
  }
}

/// Every shelf, as old as the cache in front of the server.
enum ListShelves: Get {
  struct Output {
    var shelves: [Shelf]
    @Always var urlPath: String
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
    @Always var id: String
  }

  struct Output {}
}

enum WhoAmI: SignedIn {
  struct Input {}

  struct Output {
    var name: String
  }
}

/// What every refused call is answered with.
struct ErrorBody: Error {
  @Always var code: String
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
  var updated: Date?
  var title: String
  var cover: Album?
  var albums: [Album]
}

struct Album {
  var title: String
  var rating: Double
  var isrc: String?
  var isReissue: Bool
  var released: Date?
}

/// Who signed in.
struct Session: Document {
  @Always var account: Account
  /// The account signed in before it.
  var last: Account?
  var others: [Account]
  var ends: Date?
}

// Its fields are @Always in each shape one takes.
struct Account {
  /// Never left out.
  @Always var id: String
  @Always var isOpen: Bool
  @Always var notes: Int
  @Always var bytes: Int64
  @Always var weight: Double
  @Always var app: NoteApp
  @Always var tags: [String]
  var name: String
}
