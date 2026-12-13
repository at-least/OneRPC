# OneRPC

Agents write this project entirely, and it is fully optimized for agent vibe coding, debugging, and RSI.

Writes both sides' code of an API from one schema: the Swift file a Swift server and its Swift apps compile, and, when
asked, the Kotlin file of an Android app and the Swift file of the server's handlers. The first two hold the API's
types with their JSON names and one client function per method; the server's holds one function per method for the
server to write, so a method the server does not handle does not compile. A missing or null key reads as the field's
zero value, unless the schema writes the field `@Always` ([Always](#always)), so a server can drop a field without
breaking an app already installed. The Swift types are public, `Codable`, `Hashable` and `Sendable`, with a public
memberwise init that takes each field, an optional one (`T?`, `Date?`) defaulting to nil: a field added to the schema
is an argument every place that builds the type gives. Every declaration of the Kotlin file writes its visibility,
`public` or, for a library's own use, `internal`, so an Android library module built with `explicitApi()` takes it,
and an app module with extra warnings as errors does too.

The schema is plain Swift in a folder no target compiles, which `OneRPC` reads as syntax. A method is an enum that
says who calls it and holds what it takes and what it answers; a struct two methods share is declared beside them, and
so is the enum of a field's known values ([Known values](#known-values)).
Each struct's `var` properties are its fields, and a field's JSON name is its property's own name (or its raw value
in a `CodingKeys` enum the struct declares).

```swift
// Schema/Notes.swift
import Foundation

struct Note {
  var id: String
  /// None for a note with no reminder.
  var due: Date?
}

/// Keeps the note in place of the one of the same id.
enum PutNote: SignedIn {
  struct Input {
    var note: Note
  }

  struct Output {
    var note: Note
  }
}

enum ListNotes: Get {
  struct Output {
    var notes: [Note]
  }
}

struct ErrorBody: Error {
  @Always var code: String
  var message: String
}
```

- `enum Name: SignedIn` is a method of a signed-in caller, `enum Name: SignedOut` one called before sign-in; each
  holds `struct Input` and `struct Output`, with no fields when it takes or answers nothing. Its path is the path
  prefix and `Name`, sent as a POST of its input's JSON.
- `enum Name: Get` holds `struct Output` alone: it is sent as a GET with no body and called signed out, as a cache in
  front of the server can answer it.
- A schema struct outside the methods is one that the fields of a method or a document hold, a document, or the error
  body. One that none of these reaches or that inherits anything else is refused.
- `struct Name: Error` is the schema's error body: every schema has exactly one, the body of each response of another
  status than 200, which a client function throws and a server's failure gives. It has at least one field.
- `struct Name: Document` is a JSON document that is no method's input or output ([Document](#document)). It has at
  least one field, and a field may hold it as it holds any schema struct.
- `enum Name: String` is the known values of a field ([Known values](#known-values)). One that no method, document or
  error body reaches is refused, as a struct is.
- A file's top level holds `import` lines, schema structs, enums of known values and methods, nothing else: a struct
  or an enum inside another declaration is refused, and so is an enum that is neither a method nor `: String` alone.
- A method's name begins with a capital letter and is ASCII letters, digits and `_`, as its path is; it is no struct's
  or enum's name and no name the generated files use. Its `Input` and `Output` are its own: no field holds them.

## Comments

What a type cannot say ("may be empty: Apple can withhold it") is written in the schema with `///` and is in the
generated files where an agent reads it. The schema's text is the whole comment there.

- A struct's, an `Input`'s and an `Output`'s is on its Swift struct and its Kotlin class, and a field's on its property
  in both. A `var` of several fields gives its comment to each.
- An enum of known values' is on its type in both, and a case's on its constant. A `case` of several gives its comment
  to each.
- A method's is on its client function in Swift and in Kotlin and on the function the server's handler protocol
  requires. It is not on the `enum` or `object` that holds the method's types.
- The comment is the `///` lines right above the declaration, with no blank line between. Its lines are written in
  their order with their text unchanged, blank ones kept and none wrapped. A `//` line is a note the schema alone
  holds, between two `///` lines too.
- Kotlin ends a comment at `*/` and opens one inside it at `/*`, so its file has `*\/` and `/\*` for them, and a
  space before a text written right after its `///`. `[name]` and an `@word` that begins a line are written as they
  are, and KDoc reads them as a link and a tag.
- A `///` that no generated file would hold is refused, with where to write it: one a blank line cuts off, one after
  code on its line, one on an `import`, on `CodingKeys` or a case of it, on the second name of a `var` or a `case`, at
  the end of a struct, an enum or a file, and one on an `Input` or `Output` with no field, which has no type. So is
  `/** */`: write `///`.

## Fields

A field is written `var name: Type`, where the name begins with a small letter, is letters, digits and `_`, and is not
`self` or `hashValue` (a JSON name of another spelling is a case's raw value in `CodingKeys`), and the type is `String`, `Bool`, `Int`, `Int64`
(Kotlin `Long` for both; 64 bits on every server and phone these run on), `Double`, `Date?`, `T?` (never `T??`), `[T]`,
a schema struct or an enum of known values, each found by its own name, which begins with a capital letter. A schema
struct holds fields and a `CodingKeys` enum, nothing else, and its `CodingKeys` holds cases alone, one for each field.
A field named by a word Swift reserves is written between backticks in the schema; one named by a word Kotlin reserves
is written plain, and the generated Kotlin file puts it between backticks.

## Always

A proxy or a captive portal answers a 200 with `{}`, or a 401 with `{"message": …}`. Read as any missing key is, the
first is an output of zero values and the second a refusal that signs the user out. A field the server always sends is
written `@Always`, and a body where its key is missing or null is not read:

```swift
// Schema/Session.swift
struct Account {
  @Always var id: String
  var name: String
}

enum RenewSession: SignedIn {
  struct Input {}

  struct Output {
    @Always var account: Account
  }
}
```

- A client function throws `.unreadableAnswer`, its `why` `account: missing` (in Kotlin `ApiUnreadableAnswer`, its
  `place` `account`), with the status on its `response`. `apiAnswer` answers an input without it as
  `.unreadableInput`. So write it on one field of each output an app trusts, and on the error body's `code`. A method
  with no output has no field to write it on: any JSON object is its answer.
- The `{}` `apiAnswer` gives for an error body JSON cannot hold is `.unreadableAnswer` too, its status the 500.
- It says the key is there, not that its value is a good one: `""` is read.
- A struct that holds an `@Always` field has no zero value, so a field of its type is `@Always` too, or `T?` or in a
  list; `generate` refuses another. One element of a list without its `@Always` field makes the whole body unread.
- Its type is no optional, so no time, and no struct with no field.
- It is written on a field alone: on a struct, a method or a case it is refused.
- In Kotlin its constructor argument has no default.
- The server can never drop it again: an app installed with it reads no body that lacks it. Nor can it be added to a
  document while older ones without the key are still stored, nor to an input while an installed app sends none: the
  server answers that app 400. Take it for an id, a token or a code, not for each
  field that happens to be sent.

## Known values

A field that is one of a few strings has an enum of them as its type, not `String` with the strings in a comment:

```swift
// Schema/Link.swift
/// Who signs the caller in.
enum Provider: String {
  case google, apple
  case line = "LINE Login"
}

enum Link: SignedIn {
  struct Input {
    var provider: Provider
  }

  struct Output {
    var linked: [Provider]
    var last: Provider?
  }
}
```

On the wire it is the plain string, the case's raw value or its name. The generated type is no enum: an app already
installed must read a value a later server adds, and keep it and write it back unchanged. It is a Swift struct and a
Kotlin value class of one `rawValue`, with a constant for each case, by the case's name in both:

```swift
switch provider {
case .google: showGoogle()
case .apple: showApple()
default: showOther(provider.rawValue)
}
```

```kotlin
when (provider) {
  Provider.google -> showGoogle()
  Provider.apple -> showApple()
  else -> showOther(provider.rawValue)
}
```

- A `switch` needs a `default` and a `when` an `else`, which a value this build does not know takes.
- `apiAnswer` gives a handler an input's value the server does not know as it came, so the handler's `default` throws
  its own `Failure`.
- An enum of the app's or the server's own is turned into the generated type by a `switch` over its cases with no
  `default` (in Kotlin, by a constant each entry holds): a case missed, or a constant the schema dropped, does not
  compile. `Provider(rawValue:)` compiles with any string; it is for a string from outside the code, a database's.
- `Provider.known` is the list of the constants, in the schema's order. Code that turns the generated type into an enum
  of its own compiles when the schema gains a value, which falls to its `default`: a test that gives it each of
  `known` fails then.
- A missing or null key reads as `Provider(rawValue: "")`, no case's value: a case of `""` is refused, and a field that
  may have no value is `Provider?`.
- The enum holds cases alone, at least one, no two of one value. A case's name begins with a small letter and is ASCII
  letters, digits and `_`; a raw value of any other spelling is written beside it, one string literal with no backslash,
  quote or dollar sign. No case is named `rawValue` or `known`, which the generated type has, or `self`, `none` or
  `some`, which Swift reads as something else. One named by a word Swift reserves is written between backticks in the
  schema, as Swift wants it.

## Document

A document is JSON the server writes and the apps read by some other way than a method: a catalog on a CDN. It has no
path, no client function and no handler; it and every struct it holds are generated as any schema struct is. A schema
has a method all the same.

```swift
// Schema/Catalog.swift
struct Catalog: Document {
  var albums: [Album]
}

struct Album {
  var title: String
}
```

Its Swift type alone has `json()`, in `API.generated.swift`, so a job that links no handler writes it. It gives the
same bytes for the same value each time, the keys sorted and `/` as it is, and throws an `EncodingError` for a value
JSON cannot hold, a `Double` or a time that is no number. The name the document is stored under and its md5 are the
server's business. No field of a document is named `json`: the function has the name.

```swift
let bytes = try API.Catalog(albums: albums).json()
```

It is read with no function of its own, in Swift and in Kotlin:

```swift
let catalog = try JSONDecoder().decode(API.Catalog.self, from: bytes)
```

```kotlin
val catalog = ApiJson.decodeFromString(Catalog.serializer(), text)
```

A missing key reads as the field's zero value (an `@Always` field's is refused), so a field can be added while older
documents are still stored, and an app already installed skips a key it does not know. Kotlin only reads a document:
it writes `null` where Swift writes no key and sorts no keys, so its bytes are others.

## Refusals

What `generate`, `write` and `staleFiles` cannot write they refuse by throwing one `Refusal`, every fault on a line
of its own (a file that cannot be read or written throws Foundation's own error): the `Config`'s by its values'
order, and with one the schema is not read; else the schema's by file path then line, each with the way to write it:

```
OneRPC: Schema/Notes.swift:6: Note.due has type Date; a time is a field of type Date?, nil for no time
OneRPC: Schema/Notes.swift:11: Body is declared inside PutNote.Input; declare it at the top level
```

## Generate

```swift
// swift-tools-version: 6.2
// Package.swift: only the generate executable depends on OneRPC, which brings swift-syntax; the test target
// depends on generate, and no target the server or an app links depends on either
import PackageDescription

let package = Package(
  name: "server",
  platforms: [.macOS(.v13)],
  dependencies: [.package(url: "https://github.com/newlix/OneRPC.git", .upToNextMinor(from: "0.5.3"))],
  targets: [
    .target(name: "API"),
    .executableTarget(name: "generate", dependencies: [.product(name: "OneRPC", package: "OneRPC")]),
    .testTarget(name: "GenerateTests", dependencies: ["generate"]),
  ]
)
```

```swift
// Sources/generate/main.swift
import Foundation
import OneRPC

func config() -> Config {
  Config(
    pathPrefix: "v1/", schemaFolder: "Schema/", swiftFolder: "Sources/API/",
    kotlin: Kotlin(sourceRoot: "android/app/src/main/java/", package: "app.api"), server: nil)
}

/// The package's folder. A function: a global of main.swift is not initialized when the test imports it.
func root() -> URL {
  URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}

do {
  try write(config(), root: root())
} catch {
  print(error)
  exit(1)
}
```

```sh
# once, before the first run: SwiftPM refuses a target whose folder is missing
mkdir -p Sources/API
swift run generate
swift test
```

`swift run generate` writes the files and makes the folders they are in. A test of the repository reads the
same `config()` and `root()` and fails while a generated file differs from what the schema generates. It binds the
paths first, so its failure prints them:

```swift
// Tests/GenerateTests/GenerateTests.swift
import Foundation
import OneRPC
import Testing

@testable import generate

@Test func theGeneratedFilesAreWhatTheSchemaGenerates() throws {
  let stale = try staleFiles(config(), root: root())
  #expect(stale == [], "not what Schema/ generates: swift run generate, and commit the result")
}
```

## Config

- `pathPrefix`: what every method's path starts with, relative to the server's base URL: `""` or folders each ending
  in a slash, `"v1/"`. The Swift file holds it as `API.pathPrefix`.
- `schemaFolder`: the schema's folder, ending in `/`, read with its subfolders.
- `swiftFolder`: the folder `API.generated.swift` is written to, a target the server and the apps compile.
- `kotlin`: `Kotlin(sourceRoot:package:)`, the Kotlin source root folder and the package the file declares
  (`app.api`); the file is `Api.generated.kt` under the package's folders,
  `android/app/src/main/java/app/api/Api.generated.kt`. `kotlin: nil` writes no Kotlin file. A library other apps take
  (an SDK) gives `visibility: .internal`: its own module alone sees the file's types and functions, and an app that
  takes the library can name none of them. Left out, it is `.public`.
- `server`: `Server(folder:apiModule:)`, the folder `API.server.generated.swift`, the server's handlers, is written
  to, and the module that compiles `API.generated.swift`, which it imports, a name that is no word Swift reserves.
  The folder is outside `swiftFolder`, and `swiftFolder` outside it: a target the apps do not compile, and a target
  compiles its subfolders. `server: nil` writes no server file.
- Each folder is relative to the root given and ends in `/`; it may leave root (`../android/`). `swiftFolder` and
  `server.folder` are outside `schemaFolder`. The files' names are fixed, so tools and agents can tell a generated
  file by its name, and generating overwrites no other file.

## Client

Each method is a function on `APITransport` (in Kotlin, `ApiTransport`), which the app implements with `send` alone:
it sends the request's verb, path and body and returns the status and body the server answered, whatever the status.
The function writes its input and reads its output itself, so the wire format is no coder of the app's. Who needs a
token is `send`'s business. A method whose `Input` has no field has a function that takes no input, `ping()`, and
posts `{}`; one whose `Output` has no field has a function that returns nothing, and reads any JSON object as its
answer. No type is generated for either.

```swift
struct HTTP: APITransport {
  let server: URL

  func send(_ request: APIRequest) async throws -> APIResponse {
    var sent = URLRequest(url: server.appending(path: request.path))
    sent.httpMethod = request.verb.rawValue
    sent.httpBody = request.body
    let (body, answer) = try await URLSession.shared.data(for: sent)
    guard let answer = answer as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return APIResponse(status: answer.statusCode, body: body)
  }
}

let output = try await HTTP(server: server).putNote(API.PutNote.Input(note: note))
```

`send` reads the request's `verb`, `path` and `body`; its cases, `.get(name:)` and `.post(name:body:)`, are what a
server gives `apiAnswer`. A function throws `APICallError<Failure>`, `Failure` being what `send` throws, each case
with the method's name: `.sendFailed` with what `send` threw, a timeout after the request reached the server too, so
the server may have run the method; `.refused` for an answer of another status than 200, with the status and the
schema's error body read from it; `.unreadableAnswer` for a body that is not JSON of what its status says it holds,
its `why` in the words of an unreadable input's ([Server](#server)); and `.unwritableInput` for an input JSON cannot
hold, before anything is sent. In Kotlin a function throws `ApiRefused`, `ApiUnreadableAnswer` or
`ApiUnwritableInput`, each an `ApiCallException`, and what `send` threw as it is.

An answer can hold a token or a phone, so an error printed or logged, its cause and stack trace too, quotes nothing of
a body that is not read, nor of an input: `.unreadableAnswer` says where it stopped (`shelves[0].name: expected a
string`), and `ApiUnreadableAnswer`'s `place` is that place, `the body`, or `a time`, whose place
kotlinx.serialization does not give. The body itself is the error's `response`, for the app to read; an `APIResponse`
and Kotlin's `ApiRequest` and `ApiResponse` print its length alone. A refusal prints its method and status alone
(`PutNote was answered 409`): an app that logs why writes the field it wants of the error's `error`, its `code`.

```swift
do {
  try await http.putNote(input)
} catch .refused(_, 409, let error) {
  show(error.message)
}
```

A JSON object another machine answered with (a proxy's 502) lacks the error body's `@Always` field and is
`.unreadableAnswer`. With no field of the error body `@Always`, it is `.refused` with no field set.

## Server

The server's file holds `apiAnswer`, `APIAnswer`, `APIFailure`, `APIUnanswered` and the handler protocols, two, each
with one function per method: `APISignedOutHandler`, and `APISignedInHandler`, whose functions also take who calls, a
type the server chooses as `Identity`. A function throws `Failure`, the one error type the server chooses for both
protocols and for the `signedInCall` closure. It is an `APIFailure`: it gives the `status` and the `body`, the
schema's error body, of the response it is answered as, and the body of a request `apiAnswer` answers itself. A method
whose `Input` has no field has a function that takes no input (a signed-in one, who calls alone:
`func signOut(as identity: Identity)`), and one whose `Output` has no field has a function that returns nothing. An API
with no method of one kind has no protocol of that kind. The file imports Foundation and `apiModule` alone.

```swift
enum Refused: APIFailure {
  case notSignedIn
  case noSuchNote(id: String)
  case noSuchPath
  case bodyTooLarge

  var status: Int {
    switch self {
    case .notSignedIn: 401
    case .noSuchNote, .noSuchPath: 404
    case .bodyTooLarge: 413
    }
  }

  var body: API.ErrorBody { … }

  static func body(of unanswered: APIUnanswered) -> API.ErrorBody {
    switch unanswered {
    case .noSuchMethod: API.ErrorBody(code: "noSuchMethod", message: "")
    case .wrongVerb: API.ErrorBody(code: "wrongVerb", message: "")
    case .unreadableInput: API.ErrorBody(code: "unreadableInput", message: "")
    case .unwritableOutput: API.ErrorBody(code: "serverFault", message: "")
    }
  }
}
```

```swift
struct SignedIn: APISignedInHandler {
  func putNote(_ input: API.PutNote.Input, as identity: UserID) async throws(Refused) -> API.PutNote.Output {
    …
  }
}
```

The server turns each HTTP request into an `APIRequest`: a GET into `.get(name:)` and a POST into
`.post(name:body:)`, the name being the path after `API.pathPrefix` and the body the bytes the server read and
bounded.

```swift
/// path is the request's path below the server's base URL, with no slash before it: "v1/PutNote".
func apiRequest(verb: String, path: String, body: Data) -> APIRequest? {
  guard path.hasPrefix(API.pathPrefix) else { return nil }
  let name = String(path.dropFirst(API.pathPrefix.count))
  switch verb {
  case "GET": return .get(name: name)
  case "POST": return .post(name: name, body: body)
  default: return nil
  }
}
```

A request the server refuses before it calls `apiAnswer` (a path outside the prefix and a verb that is neither GET nor
POST, which are no `APIRequest`, or a body over the server's bound) is answered with a failure's `response`:
`Refused.bodyTooLarge.response` is the `APIResponse` `apiAnswer` gives for that failure thrown, its status and its body
as JSON, 500 and `{}` for a body JSON cannot hold.

`apiAnswer` answers one request: the server gives it the `APIRequest`, its handlers, and a trailing closure,
`signedInCall`, that stands around each call of a signed-in method and is called for no other. The closure is given
`call`, the rest of the call: it finds who calls, or throws when nobody is signed in, and returns what `call` answers for
them. `call` reads the input, runs the handler and writes the output, so what the closure sets around it (a task-local
the log reads) holds for all three. An `APIAnswer` is made by `apiAnswer` alone, so a closure has no other answer to
return. `apiAnswer` starts no task of its own, and when the API has a signed-in method it runs on the caller's actor, so
the closure may read what that actor holds, and set a variable of the function around it.

```swift
enum Log {
  @TaskLocal static var caller: UserID?
}
```

```swift
// received: the HTTP request the server read
guard let request = apiRequest(verb: received.verb, path: received.path, body: received.body) else { … }
var caller: UserID?
let answer = await apiAnswer(to: request, signedOut: SignedOut(), signedIn: SignedIn()) { call throws(Refused) in
  let id = try await userID(of: received)
  caller = id
  return await Log.$caller.withValue(id) { await call(id) }
}
log(answer.outcome, caller: caller)
```

The task-local is for the lines logged during the call and ends with it; the request's own line is logged after
`apiAnswer`, with `caller`: who called for a signed-in call, its input refused or not, and nil for a signed-out one, one
nobody is signed in for and a request no method answers. A server that logs neither writes the closure
`{ call throws(Refused) in await call(try await userID(of: received)) }`. The closure names its error type,
`call throws(Refused) in`, even one that throws nothing: the compiler refuses it without.

`apiAnswer` throws nothing: every request gets an `APIAnswer<Refused>`. The server sends its `response`, the status and body of
an `APIResponse`, as they are, and logs its `outcome`, what the response was answered from. `.output(method:)` is a
handled request: a 200 with the output as JSON, its keys sorted and `/` as it is, the same bytes each time, `{}` for a
method with no output. `.failed(method:_:)` holds what the handler or the closure threw, answered as its `status` with
its `body` as JSON; a 200 is an output's alone, so a failure that gives 200 is answered 500. `.unanswered` holds the `APIUnanswered`
of a request `apiAnswer` answers itself, with its own status and `Failure.body(of:)`: `.noSuchMethod`, a name that is
not a method's letter for letter (404); `.wrongVerb`, a get that was posted or a post that was got (405);
`.unreadableInput`, a body that is not the method's input, or for a method with no input no JSON object (400),
its `why` naming the place by the input's JSON keys, an index in brackets, and quoting no value: `the body: expected
an object`, `note.marks[1]: expected a number` (or `a string`, `true or false`, `an array`, `an object`),
`note.tags[1]: expected a string, found null`, and `the body is not JSON, or holds a number its field cannot`, two
things Foundation's decoder tells apart by no place (a fraction for an `Int`, a number past `Int64`);
`.unwritableOutput`, an output JSON cannot hold, a `Double` that is no number (500). An error body JSON cannot hold is
answered 500 with `{}`, under the outcome it was the body of, and `unwritableErrorBody` says why; it is nil for every
other answer.

A missing or null key is `.unreadableInput` for an `@Always` field alone, `id: missing` or `id: expected a string,
found null`. For another it reads as the field's zero value, so a handler cannot tell a `String` left out from one
sent as `""`, nor an `Int` left out from 0. A field that must have a value is checked by the handler, which throws its
own `Failure` naming the field: a batch whose `version` is `""` is otherwise stored as one of a version named `""`.
Where the zero value is itself a right one and a key left out must be told from it, the field is `T?`, and `nil` is
the key left out.

## Time

A time is a field of type `Date?`, the one form for it: `Date`, `[Date]`, `Date??` and `Foundation.Date?` are refused.

On the wire it is the whole number of milliseconds since 1970 in UTC, `1796976000123`, which JavaScript's
`Date.getTime()` gives and `new Date(ms)` takes; no time is no key as Swift writes it and `null` as Kotlin does, and
both read either. The apps hold a Swift `Date?` and a Kotlin `kotlin.time.Instant?`, `nil` and `null` for no time or a
missing key. A Kotlin file that holds a time starts with `@file:OptIn(kotlin.time.ExperimentalTime::class)`, so the
app needs no opt-in of its own. The generated types read and write the number themselves, so the client's and the
server's coders need no date strategy, and a coder of the app's own (a cache on disk) reads and writes the same
whatever its date strategy.
A time the app made is written as the nearest millisecond by both: a Swift `Date` holds seconds as a `Double`, a hair
under some whole milliseconds, so dropping what is finer would write the millisecond before.

## Tests

The wire format (JSON names, zero values for missing keys, number precision, times) is tested on this module's own
schema, `Tests/OneRPCTests/Fixtures/Wire.swift`, whose fields hold every shape `generate` takes; a test fails when
it takes a shape no such field holds. `integration/` holds what the module writes from it: the two generated API
files and the server's, a sample of every type in `wire.json`, and each app's wire tests; the client tests and the
server tests beside them are written by hand. Each number's sample is one a narrower reader changes (an odd `Int` or
`Int64` above 2^53, a `Double` a third past an integer, a time off the whole second).

The server's file changes shape with the API: it declares a handler protocol only for a kind of method the API has,
and `apiAnswer` takes `signedInCall` and runs on the caller's actor only when a method is signed-in. The integration
schema has every kind, so `integration/reduced` holds the files of five APIs that have fewer, each from a schema
under `Tests/OneRPCTests/ReducedFixtures/` (gets alone, signed-in posts alone, signed-out posts alone, a get with
signed-in posts, signed-out with signed-in posts), and beside each server file a `Handlers.swift` written by hand:
the handlers, a call of `apiAnswer` and a client call.

`swift test` fails while a generated file under `integration/` is stale, and `ONERPC_UPDATE=1 swift test` rewrites
them.

`./integration.sh <mac-ssh-host>`, from Linux, runs these steps and prints each as ran and passed or FAILED, with its
seconds, or as NOT RUN. Above a FAILED line it prints what the failing test wanted and got. The Mac's steps run beside
the others and are printed last, with the seconds the Mac measured:
- generated: the module's test that `integration/` holds what the module writes now;
- swift (Linux), swift (Darwin): `swift test` in `integration/swift`, on Linux and on the Mac given. The wire tests:
  every type decodes its sample and encodes it back digit for digit, reads a missing, null or unknown key as its zero
  values, refuses a missing or null key of an `@Always` field, is built by its memberwise init (with each argument
  that is not optional, the optional ones nil; in Kotlin a `Note` with no argument, as it has no `@Always` field) as a
  dictionary key apart from one of another `Int`, and writes a time the app made as the nearest millisecond, refuses a
  text where a time goes and writes no time as no key (in Kotlin, as null); a document is written as the exact bytes
  the test holds, the same on Linux and the Mac, and read back, in Kotlin from those bytes too; a known value is its
  constant and in its type's `known`, and one this build does not know is kept and written back.
  The client tests: a function sends its verb, its path and its input's JSON, `/` as it is, reads its output, takes no
  input and returns nothing for a method that has none, and throws each case of `APICallError`, which prints nothing
  of a body it did not read. The server tests: `apiAnswer` answers each kind of method from its handler, one with no
  input or no output too, writes the same bytes each time, `/` as it is, answers each failure and each unanswered
  request with its status and error body and gives its outcome, a failure's own `response` the same, an unreadable
  input's `why` naming its place, answers each client function given it as the transport, reaches no handler when the
  closure throws, and runs the handler and refuses an input
  under the task-local the closure sets, who calls known after the answer for a signed-in call alone;
- swift (missing conformance): on Linux, the tests' handlers without one method's function, and their failure
  without its body of an unanswered request, do not compile;
- swift (reduced APIs, Linux), swift (reduced APIs, Darwin): `swift build` in `integration/reduced`, every warning
  an error, on Linux and on the Mac;
- readme: on Linux, the package this README tells a consumer to write, made of its own code blocks: each block
  whose first line is `// <path>.swift`, `Package.swift` with its dependency pointed at this checkout, and the commands
  block, run as it is written. It passes when `swift run generate` wrote the files and the package's one test
  passed. The package stays in `.build/readme/` with its build products;
- kotlin: `./gradlew test` in `integration/kotlin`, the same wire tests and client tests, built with every warning an
  error, with `explicitApi()` and without.

It exits non-zero unless each ran and passed. The Mac's steps are NOT RUN for a Mac ssh does not reach and for one
with no `swift`, each with that reason.

## Gate

```
scripts/gate.sh <mac-ssh-host>
```

It first checks that the Mac answers ssh, and fails at once when it does not. Then its checks, the first that fails
ending it: `format`, swift-format's lint with `.swift-format` (`scripts/swift-format.sh format` rewrites the files it
names); `acceptance`, no `@testable` in `Tests/AcceptanceTests`; `build`, with every warning an error; and
`kotlin-lint`, `scripts/kotlin-lint.sh lint`: ktfmt's check of the layout of the Kotlin written by hand
(`scripts/kotlin-lint.sh format` rewrites it) and detekt with `integration/kotlin/detekt.yml` on that and on the
generated Kotlin, its jars fetched once, into `~/.cache/onerpc-gate`.

Then its test steps, both run whatever the first gives: `test`, `swift test`, of which a failure prints the failing
tests' lines alone; and `apps`, `./integration.sh` with its steps' lines. It prints each step with its seconds, and
last `gate: ok` or `gate: failed at` and every step that failed, those of `apps` by name.

Both scripts run `swift test` with `ONERPC_UPDATE` unset: they check `integration/` and
never rewrite it.
