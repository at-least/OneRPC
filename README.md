# OneRPC

Agents write this project entirely, and it is fully optimized for agent vibe coding and debugging.

Writes both sides' code of an API from one schema: the Swift file a Swift server and its Swift apps compile, and, when
asked, the Kotlin file of an Android app, the TypeScript file of a web app ([TypeScript](#typescript)) and the Swift
file of the server's handlers. The first three hold the API's
types with their JSON names and one client function per method; the server's holds one function per method for the
server to write, so a method the server does not handle does not compile. A body without a field of the schema is not
read, in either direction, unless the field is written `T?` ([Required](#required)). The Swift types are public,
`Codable`, `Hashable` and `Sendable`, with a public memberwise init that takes each field, an optional one (`T?`)
defaulting to nil: a field added to the schema is an argument every place that builds the type gives. Every
declaration of the Kotlin file writes its visibility, `public` or, for a library's own use, `internal`, so an Android
library module built with `explicitApi()` takes it, and an app module with extra warnings as errors does too.
The Swift files compile in a target with warnings as errors, strict memory safety, a library's
`.treatWarning("ExplicitSendable", as: .error)` and the upcoming features `ExistentialAny`, `MemberImportVisibility` and
`InternalImportsByDefault`, and in a target with none of them.

The schema is plain Swift in a folder no target compiles, which `OneRPC` reads as syntax. A method is an enum that
says who calls it and holds what it takes and what it answers; a struct two methods share is declared beside them, and
so is an enum, of a field's known values ([Known values](#known-values)) or of structs
([Enums of structs](#enums-of-structs)).
Each struct's `var` properties are its fields, and a field's JSON name is its property's own name (or its raw value
in a `CodingKeys` enum the struct declares).

```swift
// Schema/v1/Notes.swift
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
  var code: String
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
  status than 200, which a client function throws and a server's failure gives. It has at least one
  field that is no `T?`.
- `struct Name: Document` is a JSON document that is no method's input or output ([Document](#document)). It has at
  least one field that is no `T?`, and a field may hold it as it holds any schema struct.
- `enum Name: String` is the known values of a field ([Known values](#known-values)). One that no method, document or
  error body reaches is refused, as a struct is.
- `enum Name { case a(Struct), b(Other) }` is one of several structs ([Enums of structs](#enums-of-structs)). It and
  its structs are reached as any other.
- A file's top level holds `import` lines, schema structs, the two kinds of enum and methods, nothing else: a struct
  or an enum inside another declaration is refused, and so is an enum that inherits anything but `String` or a
  method's kind.
- A method's name begins with a capital letter and is ASCII letters, digits and `_`, as its path is; it is no struct's
  or enum's name. Its `Input` and `Output` are its own: no field holds them.

## Names

A name that a language the files are written in would take for its own is refused by `generate` or escaped in the file,
never changed, so an API's names are the same in every language. This holds whatever files the `Config` asks for: a
released name is never changed, and the language may be asked for later.

- Escaped: a word one language reserves, as a field, a case or a method's function (`default`, `when`, `delete`).
- Refused as the name of a struct, an enum or a method: a name of the languages' own that the files use (`String`,
  `List`, `Promise`, and `API`, which holds the types in Swift), and each that begins with `OneRPC`, as every other
  name of the files' own does, used now or not, so that a later version of OneRPC adds one without meeting a schema's.
- Refused as a field: what a value has of its own, `self` and `hashValue` in Swift and the names every JavaScript
  object has, `toString`, `constructor` and `valueOf` among them, where a field with no value would be read as
  JavaScript's function; and each that begins with `_`, as `__proto__` does, kept for members that JavaScript or a later
  version of OneRPC gives a value. Each is free as a JSON name, written in `CodingKeys`.
- Refused as a method: one whose function every Kotlin object has, `Equals` and `HashCode`, as a call would reach
  Kotlin's and send nothing; and one whose function JavaScript would call with no one asking, `Then`, `ToJSON` and those
  every JavaScript object has.

## Comments

What a type cannot say ("may be empty: Apple can withhold it") is written in the schema with `///` and is in the
generated files where an agent reads it. The schema's text is the whole comment there.

- A struct's, an `Input`'s and an `Output`'s is on its Swift struct and its Kotlin class, and a field's on its property
  in both. A `var` of several fields gives its comment to each.
- An enum of known values' is on its type in both, and a case's on its constant. A `case` of several gives its comment
  to each.
- An enum of structs' is on its Swift enum and its Kotlin interface, and a case's on its Swift case and its Kotlin
  class.
- In TypeScript each is on the type, the field, the member of the union or the client's function it is written for.
- A method's is on its client function in Swift and in Kotlin and on the function the server's handler protocol
  requires. It is not on the `enum` or `object` that holds the method's types.
- The comment is the `///` lines right above the declaration, with no blank line between. Its lines are written in
  their order with their text unchanged, blank ones kept and none wrapped. A `//` line is a note the schema alone
  holds, between two `///` lines too.
- Kotlin ends a comment at `*/` and opens one inside it at `/*`, so its file has `*\/` and `/\*` for them, and a space
  before a text written right after its `///`. TypeScript's has `*\/` too, and `@ ts-` for the `@ts-` of a comment
  `tsc` obeys. `[name]` and an `@word` that begins a line are written as they are, and KDoc reads them as a link and a
  tag.
- A `///` that no generated file would hold is refused, with where to write it: one a blank line cuts off, one after
  code on its line, one on an `import`, on `CodingKeys` or a case of it, on the second name of a `var` or a `case`, at
  the end of a struct, an enum or a file, and one on an `Input` or `Output` with no field, which has no type. So is
  `/** */`: write `///`.

## Fields

A field is written `var name: Type`, where the name begins with no capital letter, no digit and no `_`, is letters,
digits and `_`, and is free ([Names](#names); a JSON name of another spelling is a case's raw value in `CodingKeys`),
and the type is `String`, `Bool`, `Int`, `Int64` (Kotlin `Long` for both; 64 bits on every server and phone these run
on, and a `number` in [TypeScript](#typescript)), `Double`, `Date`, `T?` (never `T??`), `[T]`, a schema struct, an
enum of known values or an enum of structs, each found by its own name, which begins with a capital letter. A schema
struct holds fields and a `CodingKeys` enum, nothing else, and its `CodingKeys` holds cases alone, one for each field.
A field named by a word Swift reserves is written between backticks in the schema; one named by a word Kotlin reserves
is written plain, and the generated Kotlin file puts it between backticks.

## Required

A field of type `T` is always in the JSON: a body where its key is missing or null is not read, the same in each
language, for an input, an output, an error body and a document. `T?` is the one way to write a field that may have
no value, and it reads as nil when its key is missing or null. A key the schema does not name is skipped.

- So what another machine answers (a proxy's 200 with `{}`, a captive portal's 401 with `{"message": …}`) is neither
  an output nor a refusal. A client function throws `.unreadableAnswer`, its `why` `account: missing` (in Kotlin
  `OneRPCUnreadableAnswer`, the same `why`), with the status on its `response`; `oneRPCAnswer` answers such an
  input as `.unreadableInput`.
- A method with no output has no field to miss: any JSON object is its answer, a proxy's `{}` too. Where the app acts
  on the answer (deletes what it sent), the method has an output with a field the server always sends, as the sent
  batch's `batchID`.
- An unreadable answer of status 200 is no success: a proxy whose routes match nothing may answer an empty 200, and
  the method never ran. The app takes it as it takes `.sendFailed`, not known to be done, and does not read the status
  to call it done.
- The error body and each document have a field that is no `T?`, which `generate` sees to, so `{}` is neither.
- That a key is there says nothing of its value: `""` is read, and a server that takes no empty name checks it.
- One element of a list that lacks a field makes the whole body unread.
- A time is as any other field: `Date` is always there, and `Date?` is nil when its key is missing ([Time](#time)).
- A number, `true` or `false` in quotes is a string, and a body with one where a number or a `Bool` goes is not read. A
  number is read in each of JSON's spellings, so an `Int` takes `5`, `5.0` and `5e0` and not `5.5`. Both read it as
  Foundation does, by way of a `Double`, so one nearer to 5 than a `Double` can tell is 5, and a `Double` takes no
  `1e-400`, which it could hold only as 0. From 2^53 on Kotlin reads an `Int` exactly in each spelling, and Foundation
  (Swift 6.4) only one written as digits alone: with a fraction or an exponent it refuses some near the ends of
  `Int64` and drops some fractions. Neither app writes such a spelling.

## Known values

A field that is one of a few strings has an enum of them as its type, not `String` with the strings in a comment:

```swift
// Schema/v1/Link.swift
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
- `oneRPCAnswer` gives a handler an input's value the server does not know as it came, so the handler's `default` throws
  its own `Failure`.
- An enum of the app's or the server's own is turned into the generated type by a `switch` over its cases with no
  `default` (in Kotlin, by a constant each entry holds): a case missed, or a constant the schema dropped, does not
  compile. `Provider(rawValue:)` compiles with any string; it is for a string from outside the code, a database's.
- `Provider.known` is the list of the constants, in the schema's order. Code that turns the generated type into an enum
  of its own compiles when the schema gains a value, which falls to its `default`: a test that gives it each of
  `known` fails then.
- A case of `""` is refused: a field that may have no value is written `Provider?`.
- The enum holds cases alone, at least one, no two of one value. A case's name begins with a small letter and is ASCII
  letters, digits and `_`; a raw value of any other spelling is written beside it, one string literal with no backslash,
  quote or dollar sign. No case is named `rawValue` or `known`, which the generated type has, or `self`, `none` or
  `some`, which Swift reads as something else. One named by a word Swift reserves is written between backticks in the
  schema, as Swift wants it.

## Enums of structs

What is one of several things, each with fields of its own, is an enum whose cases hold a schema struct each. Written
as one struct with the fields of them all, it would need a comment to say which fields go together, and a value with
the wrong ones would compile.

```swift
// Schema/v1/SignIn.swift
enum Credential {
  case google(GoogleLogin)
  case apple(AppleLogin)
}

struct GoogleLogin {
  var idToken: String
}

struct AppleLogin {
  var idToken: String
  var authorizationCode: String
}

enum SignIn: SignedOut {
  struct Input {
    var credential: Credential
  }

  struct Output {}
}
```

On the wire it is an object of one key, the case's name, with the struct under it:
`{"credential":{"apple":{"idToken":"…","authorizationCode":"…"}}}`. It is a Swift enum, and a Kotlin sealed interface
with a class for each case, by the case's name, its struct in `value`:

```swift
switch input.credential {
case .google(let login): try await google(login.idToken)
case .apple(let login): try await apple(login.idToken, login.authorizationCode)
}
```

```kotlin
val credential: Credential = Credential.apple(AppleLogin(idToken, authorizationCode))
when (credential) {
  is Credential.google -> showGoogle(credential.value)
  is Credential.apple -> showApple(credential.value)
}
```

- The `switch` and the `when` have no `default` and no `else`, so a case added in a new version of the API does not
  compile until each has an answer for it.
- A body with no key of a case, only a key that is none, or the keys of two is not read: the place is the field's
  (`credential: a value the field cannot hold`). A key that is no case's beside the one that is is skipped, as in a
  struct.
- Each case holds one schema struct, with no label. One with nothing to say holds a struct with no fields, `struct
  Skipped {}`, and is `{"skipped":{}}`. Two values, a `String`, a list or another enum go in a field of a struct.
- A case's name is its JSON key. It begins with a small letter and is ASCII letters, digits and `_`, and is not
  `self`, `none` or `some`, which Swift reads as something else. One named by a word Swift reserves is written between
  backticks.
- The enum inherits nothing: `: String` is the known values of a field, which hold nothing and may gain a value after
  a release. An enum of structs gains a case only while released inputs alone hold it ([Versions](#versions)): an
  installed app that reads one has no type for what a new case holds.
- A struct that holds itself through an enum holds it in a list, as it would through a struct.

## Document

A document is JSON the server writes and the apps read by some other way than a method: a catalog on a CDN. It has no
path, no client function and no handler; it and every struct it holds are generated as any schema struct is. A schema
has a method all the same.

```swift
// Schema/v1/Catalog.swift
struct Catalog: Document {
  var albums: [Album]
}

struct Album {
  var title: String
}
```

Its Swift type alone has `json()`, in `API.generated.swift`, so a job that links no handler writes it. It gives the
same bytes for the same value each time, the keys sorted and `/` as it is, and throws an `EncodingError` for a value
JSON cannot hold, a `Double` that is no number or a time outside the years -9999 to 9999. The name the document is
stored under and its md5 are the server's business. No field of a document is named `json`: the function has the name.

```swift
let bytes = try API.Catalog(albums: albums).json()
```

It is read with no function of its own, in Swift and in Kotlin:

```swift
let catalog = try JSONDecoder().decode(API.Catalog.self, from: bytes)
```

```kotlin
val catalog = OneRPCJson.decodeFromString(serializer<Catalog>(), text)
```

An app skips a key it does not know, and does not read a document that lacks a field of its schema's. Kotlin only
reads a document: it sorts no keys, so its bytes are others. So are those TypeScript writes, in the schema's order.

## Refusals

What `generate`, `write` and `staleFiles` cannot write they refuse by throwing one `Refusal`, every fault on a line
of its own (a file that cannot be read or written throws Foundation's own error): the `Config`'s by its values'
order, and with one the schema is not read; else the schema's by file path then line, each with the way to write it:

```
OneRPC: Schema/v1/Notes.swift:6: Note.due has type Date??, an optional of an optional, which JSON cannot tell from an optional; write Date?
OneRPC: Schema/v1/Notes.swift:11: Body is declared inside PutNote.Input; declare it at the top level
```

## Generate

```swift
// swift-tools-version: 6.2
// Package.swift: only the generate executable depends on OneRPC, which brings swift-syntax; the test target
// depends on generate, and no target the server or an app links depends on either
import PackageDescription

let package = Package(
  name: "server",
  platforms: [.macOS(.v15)],
  dependencies: [.package(url: "https://github.com/at-least/OneRPC.git", .upToNextMinor(from: "0.21.1"))],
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
    version: "v1", module: "API",
    kotlin: Kotlin(sourceRoot: "android/app/src/main/java/", package: "app.api"),
    typeScript: nil, server: nil)
}

/// The package's folder. A function: a global of main.swift is not initialized when the test imports it.
func root() -> URL {
  URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}

do {
  if CommandLine.arguments.contains("release") {
    try release(config(), root: root())
  } else {
    try write(config(), root: root())
  }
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
  #expect(stale == [], "not what Schema/v1/ generates: swift run generate, and commit the result")
}
```

## Versions

An app stays installed for years, so what a released one calls never changes: a change is a new version beside the
old, not one endpoint that takes what every version sends. `swift run generate release` writes the schema's wire to
`Schema/v1/API.released.txt`, which is committed; from then on `generate` refuses a schema that changes a line of it:

```
OneRPC: Schema/v1/Notes.swift:5: Note.id is Int and is released as String; put it back, as installed apps hold Note as Schema/v1/API.released.txt has it, and write the change as a method or a document of another name, or in a new version, a Config of a new version, whose schema is a folder of its own under Schema/
```

- The step that ships an app runs it before the build, every time, and commits the file: what is released already
  stays as it is and what is new joins it. With no such file nothing is released, and the schema changes freely.
- Released: each method, its kind, each document, the error body, every struct they hold with each field's JSON name
  and type, each case of an enum of structs with its struct, each known value as it is on the wire, and the version's
  path prefix.
  No field is added, taken out, retyped or turned into `T?` or back, no case of an enum of structs is taken out or
  given another struct, none is added to an enum an installed app reads (a released output, a document or the error
  body holds it, itself or in what it holds), and no known value is taken out or respelled.
- Free: a new method, a new document and what is new with them; a known value more, as an app keeps one it does not
  know; a case more of an enum of structs that released inputs alone hold, as an installed app sends the cases it has
  and the server's `switch` does not compile without the new one (it is deployed before the app that sends it); a
  comment, the order of the fields and of the cases, a field's Swift name under the same JSON name.
- A field more of an input is refused, a `T?` too: the server would have to know for good what each older app leaves
  out, and no compiler asks it to.
- A change of one method is a method of another name; a change of the error body or of a struct many methods hold is a
  new version: a copy of the schema folder without its `API.released.txt`, `Schema/v2/` beside `Schema/v1/`, with a
  `Config` of its own whose `version`, `module`, Kotlin package and TypeScript folder are its own. What nobody calls
  is left out of it.
- An old version is served until no installed app calls it; then its folders are deleted whole.
- A file an app keeps on the device in a generated type is read by the app's next version too: its name holds the
  version of the API, or the app drops one it does not read.

```swift
// Schema/v1 and Schema/v2, each a Config
for version in ["v1", "v2"] {
  try write(
    Config(
      version: version, module: "API" + version,
      kotlin: Kotlin(sourceRoot: "android/app/src/main/java/", package: "app.api." + version),
      typeScript: TypeScript(folder: "web/src/api/" + version + "/"),
      server: Server(sourceRoot: "Sources/")),
    root: root())
}
```

The server gives a path to the version whose prefix it has. Each version's handlers are in a file that imports that
version's two modules alone, and names `API.Note` and `oneRPCAnswer` as they are; a file of both, which turns one
version's type into the other's, names each with its module, `APIv1.API.Note`. An app links the one version it calls.

## Config

A `Config` names the API's version and its module, which give the paths of the schema and of `API.generated.swift`
under the root given, the source roots the Kotlin file and the server's go under, and the TypeScript file's folder:

- `version`: a folder's name of letters, digits, `-`, `_` and `.`, and not `.` or `..`: `"v1"`. The schema is
  `Schema/v1/`, read with its subfolders, and every method's path starts with `v1/`, which the Swift file holds as
  `API.pathPrefix`.
- `module`: the module the server and the apps compile `API.generated.swift` in, a name that is no word Swift
  reserves: `Sources/API/API.generated.swift` for `"API"`.
- `server`: `Server(sourceRoot:)`, the folder of the server package's modules, which ends in `/` and may leave root;
  the handlers are `Sources/APIServer/API.server.generated.swift` for `"Sources/"`, a module of its own that imports
  `API`. A package whose API module apps take (an SDK) holds none of the server: its server is a package of its own,
  `"../server/Sources/"`, which depends on it. `server: nil` writes no server file.
  The `generate` executable of such a project is in a package the SDK does not name, with `root()` the SDK's folder; if
  that package depends on the SDK, `Sources/API` needs one Swift file before the first run, as SwiftPM refuses a product
  whose target is empty.
- `kotlin`: `Kotlin(sourceRoot:package:)`, the Kotlin source root folder, which ends in `/` and may leave root
  (`../android/app/src/main/java/`), and the package the file declares (`app.api`); the file is `Api.generated.kt`
  under the package's folders, `android/app/src/main/java/app/api/Api.generated.kt`. `kotlin: nil` writes no Kotlin
  file. A library other apps take (an SDK) gives `visibility: .internal`: its own module alone sees the file's types
  and functions, and an app that takes the library can name none of them. Left out, it is `.public`.
- `typeScript`: `TypeScript(folder:)`, the folder `API.generated.ts` is written in, which ends in `/` and may leave
  root: `"web/src/api/"`. Each version has a folder of its own. `typeScript: nil` writes no TypeScript file.
- The files' names are fixed, so tools and agents can tell a generated file by its name, and generating overwrites no
  other file.

## Client

Each method is a function on a transport of its kind of caller, as the server's handlers are split:
`OneRPCSignedOutTransport` holds the `Get` and `SignedOut` methods, `OneRPCSignedInTransport` the `SignedIn` ones (in
Kotlin, `OneRPCSignedOutTransport` and `OneRPCSignedInTransport`), and an API with no method of a kind has that
transport all the same, with no function, so an app's transports are written the same whatever kinds of method the API
has. The app implements each with `send` alone: it sends the request's verb, path and body and returns the status and
body the server answered, whatever the status. Code that holds no signed-in transport, a screen before sign-in, has no
signed-in method to call, and each `send` knows from its protocol alone whether to send a token: the signed-out one
sends none, the signed-in one always does. Code signed in that calls a signed-out method holds a transport of each. The
function writes its input and reads its output itself, so the wire format is no coder of the app's. The file also
declares `OneRPCErrorBody`, the schema's error body by a name of its own, and `OneRPCWire`, the encoder, what makes a
`OneRPCMisfit` of an error of reading or writing a body and `Nothing`, what a body with no field is read as, which the
server's file uses too. `OneRPCWire.encoder` writes what the wire tests hold, so a project may store its own JSON with
it, and a change of how it writes is a change of the wire. A method whose `Input` has no field has a function that takes
no input, `ping()`, and posts `{}`; one whose `Output` has no field has a function that returns nothing, and reads any
JSON object as its answer. No type is generated for either.

A Kotlin client function suspends in `send` alone, starts no thread and needs no coroutine library. With a `send` that
blocks and never suspends, a call made by the standard library's `startCoroutine` with an `EmptyCoroutineContext` has
run whole on the caller's thread when `startCoroutine` returns, so an app that sends from a thread of its own needs no
second client.

```swift
struct Guest: OneRPCSignedOutTransport {
  let server: URL

  func send(_ request: OneRPCRequest) async throws -> OneRPCResponse {
    try await http(request, to: server, token: nil)
  }
}

struct Session: OneRPCSignedInTransport {
  let server: URL
  let token: String

  func send(_ request: OneRPCRequest) async throws -> OneRPCResponse {
    try await http(request, to: server, token: token)
  }
}

func http(_ request: OneRPCRequest, to server: URL, token: String?) async throws -> OneRPCResponse {
  var sent = URLRequest(url: server.appending(path: request.path))
  sent.httpMethod = request.verb.rawValue
  sent.httpBody = request.body
  if let token {
    sent.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
  }
  let (body, answer) = try await URLSession.shared.data(for: sent)
  guard let answer = answer as? HTTPURLResponse else { throw URLError(.badServerResponse) }
  return OneRPCResponse(status: answer.statusCode, body: body)
}

let notes = try await Guest(server: server).listNotes()
let output = try await Session(server: server, token: token).putNote(API.PutNote.Input(note: note))
```

`send` reads the request's `verb`, `path` and `body`, and `name`, its method's, for a log; its cases, `.get(name:)` and
`.post(name:body:)`, are what a server gives `oneRPCAnswer`. A function throws `OneRPCCallError<Failure>`, `Failure`
being what `send` throws, each case with the method's name: `.sendFailed` with what `send` threw, a timeout after the
request reached the server too, so the server may have run the method; `.refused` for an answer of another status than
200, with the status and the schema's error body read from it; `.unreadableAnswer` for a body that is not JSON of what
its status says it holds; and `.unwritableInput` for an input JSON cannot hold, before anything is sent. The `why` of
these two is a `OneRPCMisfit`, the server's too ([Server](#server)), and prints as `note.due: a time outside the years
-9999 to 9999`, the same on Linux and the Mac. In Kotlin a function throws `OneRPCRefused`, whose `error` is a
`OneRPCErrorBody`, the schema's error body by a name of its own, `OneRPCUnreadableAnswer` or `OneRPCUnwritableInput`,
each a `OneRPCCallException`, and what `send` threw as it is.

An answer can hold a token or a phone, so an error printed or logged, its cause and stack trace too, quotes nothing of a
body that is not read, nor of an input: the `why` of `.unreadableAnswer`, and of Kotlin's `OneRPCUnreadableAnswer`, is a
`OneRPCMisfit` (`shelves[0].name: expected a string`). In Kotlin its `place` is null for the body itself and where its
syntax is wrong, and its `problem` is `missing`, what a time is, or `not JSON of what goes there`, as Kotlin's decoder
tells the rest apart only in a message that quotes the body. The body itself is the error's `response`, for the app to
read; a `OneRPCResponse` and Kotlin's `OneRPCRequest` and `OneRPCResponse` print its length alone. A refusal prints its
method and status alone (`PutNote was answered 409`): an app that logs why writes the field it wants of the error's
`error`, its `code`.

```swift
do {
  try await http.putNote(input)
} catch .refused(_, 409, let error) {
  show(error.message)
}
```

A JSON object another machine answered with (a proxy's 502) lacks the error body's fields and is `.unreadableAnswer`,
and so is the `{}` `oneRPCAnswer` gives for an error body JSON cannot hold.

## Server

The server's file holds `oneRPCAnswer`, `OneRPCAnswer`, `OneRPCFailure`, `OneRPCUnanswered` and the handler protocols,
two, each with one function per method: `OneRPCSignedOutHandler`, and `OneRPCSignedInHandler`, whose functions also
take who calls, a type the server chooses as `Identity`. A function throws `Failure`, the one error type the server
chooses for both protocols and for the `signedInCall` closure. It is a `OneRPCFailure`: it gives the `status` and the
`body`, the schema's error body, of the response it is answered as, and the body of a request `oneRPCAnswer` answers
itself. A method whose `Input` has no field has a function that takes no input (a signed-in one, who calls alone:
`func signOut(as identity: Identity)`), and one whose `Output` has no field has a function that returns nothing. An
API with no method of one kind has that protocol all the same, empty, and the server's handler of it names its types
alone, an empty signed-out one `typealias Failure = Refused` and an empty signed-in one `Identity` too (`typealias
Identity = UserID`): the server's call of `oneRPCAnswer` is the same whatever kinds of method the API has. The file
imports Foundation and the `module` alone.

```swift
enum Refused: OneRPCFailure {
  case notSignedIn
  case noSuchNote(id: String)
  case bodyTooLarge

  var status: Int {
    switch self {
    case .notSignedIn: 401
    case .noSuchNote: 404
    case .bodyTooLarge: 413
    }
  }

  var body: API.ErrorBody { … }

  static func body(of unanswered: OneRPCUnanswered) -> API.ErrorBody {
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
struct SignedIn: OneRPCSignedInHandler {
  func putNote(_ input: API.PutNote.Input, as identity: UserID) async throws(Refused) -> API.PutNote.Output {
    …
  }
}
```

`oneRPCAnswer` answers one HTTP request. The server gives it the request's verb as it was sent, its path below the
server's base URL with the slash before it and without the query (`/v1/PutNote`), and the body, the bytes the server
read and bounded; `oneRPCAnswer` finds the method from them. With them it takes the handlers and a trailing closure,
`signedInCall`, that stands around each call of a signed-in method and is called for no other. The closure is given
`call`, the rest of the call: it finds who calls, or throws when nobody is signed in, and returns what `call` answers
for them. `call` reads the input, runs the handler and writes the output, so what the closure sets around it (a
task-local the log reads) holds for all three. A `OneRPCAnswer` is made by `oneRPCAnswer` alone, so a closure has no
other answer to return. `oneRPCAnswer` starts no task of its own, and runs on the caller's actor, so the closure may
read what that actor holds, and set a variable of the function around it.

A request the server refuses before it calls `oneRPCAnswer` (a body over the server's bound) is answered with a
failure's `response`: `Refused.bodyTooLarge.response` is the `OneRPCResponse` `oneRPCAnswer` gives for that failure
thrown, its status and its body as JSON, 500 and `{}` for a body JSON cannot hold.

```swift
enum Log {
  @TaskLocal static var caller: UserID?
}
```

```swift
// received: the HTTP request the server read
var caller: UserID?
let answer = await oneRPCAnswer(
  verb: received.verb, path: received.path, body: received.body, signedOut: SignedOut(), signedIn: SignedIn()
) { call throws(Refused) in
  let id = try await userID(of: received)
  caller = id
  return await Log.$caller.withValue(id) { await call(id) }
}
log(answer.outcome, caller: caller)
```

The task-local is for the lines logged during the call and ends with it; the request's own line is logged after
`oneRPCAnswer`, with `caller`: who called for a signed-in call, its input refused or not, and nil for a signed-out
one, one nobody is signed in for and a request no method answers. A server that logs neither writes the closure `{
call throws(Refused) in await call(try await userID(of: received)) }`. The closure names its error type, `call
throws(Refused) in`, even one that throws nothing: the compiler refuses it without.

`oneRPCAnswer` throws nothing: every request gets a `OneRPCAnswer<Refused>`. The server sends its `response`, the status
and body of a `OneRPCResponse`, as they are, and logs its `outcome`, what the response was answered from.
`.output(method:)` is a handled request: a 200 with the output as JSON, its keys sorted and `/` as it is, the same
bytes each time, `{}` for a method with no output. `.failed(method:_:)` holds what the handler or the closure threw,
answered as its `status` with its `body` as JSON; a 200 is an output's alone, so a failure that gives 200 is answered
500. `.unanswered` holds the `OneRPCUnanswered` of a request `oneRPCAnswer` answers itself, with its own status and
`Failure.body(of:)`: `.noSuchMethod`, a path that is not `/`, `API.pathPrefix` and a method's name letter for letter,
whatever its verb (404); `.wrongVerb`, a method sent with any verb but its own, a `HEAD` and an `OPTIONS` too (405),
for which the answer's `allowedVerb` is what the server sends as the `Allow` header, and nil for every other answer;
`.unreadableInput`, a body that is not the method's input, or for a method with no input no JSON object (400), its
`why` a `OneRPCMisfit`; `.unwritableOutput`, an output JSON cannot hold, a `Double` that is no number or a time outside
the years -9999 to 9999 (500), its `why` a `OneRPCMisfit` too. An error body JSON cannot hold is answered 500 with
`{}`, under the outcome it was the body of, and `unwritableErrorBody` is its `OneRPCMisfit`, nil for every other answer.

A `OneRPCMisfit` says why a body does not fit the schema, in two parts that quote no value of the body. Its `place` is
the field by the body's JSON keys, an index in brackets, `note.marks[1]`, so a server whose error body names the field
fills it with `why.place`. Its `problem` is what is wrong there, for example `missing`, `expected a string, found null`
or, for a time, `expected a time as the milliseconds since 1970, in the years -9999 to 9999`. Printed, it is both,
`note.marks[1]: expected a number`. `place` is nil, and printed `the body`, for a fault of the body itself, `the body:
expected an object`, and where Foundation's decoder gives no place: `the body: not JSON, or a number its field cannot
hold`, which is also a fraction for an `Int` and a number past `Int64`.

A missing or null key of a field that is no `T?` is `.unreadableInput`, `id: missing` or `id: expected a string, found
null`, so a handler gets no input with a value the caller did not send. What the value may be (a name that is not
`""`) the handler checks, and throws its own `Failure` naming the field.

## TypeScript

`API.generated.ts` imports nothing and runs in any browser or runtime with `Object.hasOwn` (2022 on). It compiles with
`strict` and each stricter flag of TypeScript 7, `erasableSyntaxOnly` too, and holds no `any`, no cast and no default
export. A web app makes a client of each kind of caller from a function that sends one request:

```ts
import {
  OneRPCRefused,
  type OneRPCRequest,
  type OneRPCResponse,
  OneRPCSignedInClient,
  OneRPCSignedOutClient,
  type Note,
} from "./api/API.generated.ts";

async function http(request: OneRPCRequest, token?: string): Promise<OneRPCResponse> {
  const headers = new Headers({ "Content-Type": "application/json" });
  if (token !== undefined) {
    headers.set("Authorization", `Bearer ${token}`);
  }
  const answer = await fetch(`https://api.example.com/${request.path}`, {
    method: request.verb,
    headers,
    body: request.body ?? null,
  });
  return { status: answer.status, body: await answer.text() };
}

export async function keep(note: Note, token: string): Promise<string> {
  const guest = new OneRPCSignedOutClient(async (request) => http(request));
  const session = new OneRPCSignedInClient(async (request) => http(request, token));
  try {
    await session.putNote({ note });
    return `${String((await guest.listNotes()).notes.length)} notes`;
  } catch (error) {
    if (error instanceof OneRPCRefused && error.status === 409) {
      return error.error.message;
    }
    throw error;
  }
}
```

- A struct is an interface of `readonly` fields, by the schema's names, not the JSON ones. A `T?` is a field that may
  be left out or `undefined`; `null` is none of it. A method's types are `PutNote.Input` and `PutNote.Output`, as in
  Swift and Kotlin.
- `Int`, `Int64` and `Double` are `number`. A whole number past 2^53 - 1 either way, which a `number` does not tell from
  the next, is refused, read and written, though Swift, Kotlin and the server take it: an ID that large is a `String`
  in the schema. A time is a `Date`.
- An enum of known values is the union of its strings and `OneRPCUnknown`, `{ unknown: string }`, which a value this
  build does not know is read as, and written back from as it came. So a misspelt value does not compile, and a
  `switch` has a `default` for the unknown one. `Provider.known` is the list.
- An enum of structs is a union by `kind`, its struct in `value`: `{ kind: "apple", value: { … } }`. A `switch` over
  `kind` in a function that returns a value for each does not compile when the schema gains a case.
- A client's function throws `OneRPCRefused`, its `error` the schema's error body, `OneRPCUnreadableAnswer` or
  `OneRPCUnwritableInput`, each a `OneRPCCallError`, the last two with a `why`, one text of the place and what is wrong
  there, `note.due: a time outside the years -9999 to 9999`, and what `send` threw as it is. Printed or given to
  `JSON.stringify`, none shows the answer's body or the error body, which may hold a token or a phone; nor does a
  request its body.
- `OneRPCJson` reads and writes each struct and each method's input and output as text, for a document or a cache of
  the app's own: `OneRPCJson.Catalog.read(text)`, `OneRPCJson.Note.write(note)`,
  `OneRPCJson.PutNote.Input.write(input)`. They throw `OneRPCWireError`. `JSON.stringify` of a value is not the API's
  JSON.
- It parses with the engine's `JSON.parse`, which hides two things Swift and Kotlin see, and which no server of
  OneRPC's writes: a number too small for a `Double`, `1e-400`, is read as 0 and not refused, and a key written twice
  is read at its last and not its first.
- A string with half of a character, as `"😀".slice(0, 1)` gives, is refused, read and written, as Swift does not read
  one. Kotlin sends `?` in its place.
- A web app's linter leaves the file out, as any generated file: an enum of one struct is a `switch` of one case.
  OneGate does by its first line.

## Time

A time is a field of type `Date`, or `Date?` for one that may be none. `[Date]` is refused, a list of a struct that
holds the `Date` being its one form, and so are `Date??` and `Foundation.Date`.

On the wire it is the Unix epoch's time in milliseconds, a whole number: `1796976000123`, and before 1970 a number
below zero. JavaScript's `Date.getTime()` gives it and `new Date(ms)` takes it. The apps hold a Swift `Date`, a Kotlin
`kotlin.time.Instant` and a JavaScript `Date`. A `Date?` with no time writes no key, and a missing key and `null` are
read as no time; a body that lacks a `Date` is not read. Every Kotlin file starts with
`@file:OptIn(kotlin.time.ExperimentalTime::class)`, so the app needs no opt-in of its own.

- A text is refused, of digits too, and so is a fraction of a millisecond. The refusal says what goes there, in each
  language: `note.due: expected a time as the milliseconds since 1970, in the years -9999 to 9999`. The seconds since
  1970 are such a number too and are read, as a day of January 1970: a body written by hand takes milliseconds.
- A time is in the years -9999 to 9999 in UTC, the year 0 being 1 BC: both refuse to read or write one outside them,
  so a server that counts it in microseconds, or takes its `Date` back to an `Int64`, has room for each it is given.
  Swift's `Date.distantPast` and `Date.distantFuture` are inside, and Kotlin's `DISTANT_PAST` and `DISTANT_FUTURE`
  outside; no time is nil, not one of these. A database may hold less: PostgreSQL's times start at 4713 BC.
- The generated types read and write the number themselves, so the client's and the server's coders need no date
  strategy, and a coder of the app's own (a cache on disk) reads and writes the same whatever its date strategy.
- A time the app made is written as the nearest millisecond by both: a Swift `Date` holds seconds as a `Double`, a hair
  under some whole milliseconds, so dropping what is finer would write the millisecond before. So a time the app made is
  not equal to the same time read back, and one it compares later is the one the server answered.
- A calendar day (`2026-12-15`) is no time: it is a `String` the handler checks.

## Tests

The wire format (JSON names, missing and null keys, number precision, times) is tested on this module's own schema,
`integration/swift/Schema/v1/Wire.swift`, whose fields hold every shape `generate` takes; a test fails when it takes a
shape no such field holds. `integration/` holds what the module writes from it: the three generated API files and the
server's, a sample of every type in `wire.json`, and each app's wire tests; the client tests and the server tests
beside them are written by hand. Each number's and each time's sample is one a narrower reader changes (an odd `Int`
or `Int64` above 2^53, a `Double` a third past an integer, a time off the whole second); TypeScript's wire tests hold
samples of their own, whose whole numbers are as odd just below 2^53.

The generated files have the same shape whatever kinds of method the API has: both transports, both handler protocols
and the same `oneRPCAnswer`, a kind with no method empty. `integration/reduced` holds the files of two APIs, the
versions `v1` and `v2` of `integration/reduced/Schema/`, one with signed-out methods alone, a get and a post, and one
with a signed-in post alone; its `TwoVersions`, written by hand, answers both side by side as a server of two versions
does, with an empty handler for the kind each lacks, and calls each version's method through its client.

What every API file and every server file ends with, the same whatever the schema, is Swift compiled in this
package: `Sources/Runtime/API/Runtime.swift` and `Sources/Runtime/Server/Runtime.swift`, each a target of its own
(`Stub.swift` beside the first stands for a schema's part), laid out as every Swift file is. A generated Swift file
is laid out the same way, two spaces deep, so the runtime it ends with reads as the rest of it.
What every Kotlin file holds above the schema's part is Kotlin compiled in this repository too:
`integration/kotlin/src/runtime/kotlin/app/api/Runtime.kt`, the source set `runtime` of `integration/kotlin`, laid out
as every Kotlin file is, with the smallest schema's part below the line that says so, so that each of its parts is
called. That part is what the writer writes for a schema of one-letter names, whose lines fit the layout's width. A
file takes its package and, for a library, `internal` in place of each top-level `public`.
What every TypeScript file holds above the schema's part is `integration/typescript/src/Runtime.ts`, with the same
schema's part below the line that says so.
`Sources/OneRPC/Runtime.generated.swift` holds the text of them all, which the writers put in each file.

`swift test` fails while `Runtime.generated.swift` or a generated file under `integration/` is stale, and
`ONERPC_UPDATE=1 swift test` rewrites them; after a change of the runtime it runs twice, as the module that writes
`integration/` is built with the text the first run wrote.

The gate's part `apps` runs these steps and prints each as ran and passed, with its seconds, or as failed with what the
failing test wanted and got. `swift` and `reduced` run on Linux and on macOS, the others on Linux alone. Each count of
tests it wants is what the test files declare: a line that starts with `@Test` in a Swift or a Kotlin one, and one that
starts with `test("` in a TypeScript one. A Swift test an `#if` leaves out on one system so fails there:
- generated: the module's test that `integration/` holds what the module writes now;
- swift: `swift test` in `integration/swift`, on Linux and on macOS, each with its own Foundation. The wire tests: every
  type decodes its sample and encodes it back digit for digit, reads a missing or null key of a `T?` as nil, refuses
  one of another field, each in turn, and a number, `true` or `false` in quotes, reads a number in each of its JSON
  spellings, the same list in every app, skips a key it does not know, is built by its memberwise init, each argument
  that is not optional given, as a dictionary key apart from one of another `Int`, and writes a time the app made as
  the nearest millisecond, reads and writes a list of times, the same in every app, some before the year 1, refuses a
  text where a time goes and a time outside the years -9999 to 9999, and writes no time as no key; what each app
  writes of one list of albums is the text the others' tests read to the same value; a document is written as the
  exact bytes the test holds, the same on Linux and the Mac, and read back, in Kotlin from those bytes too; a known
  value is its constant and in its type's `known`, and one this build does not know is kept and written back; an enum
  of structs is the one case its key names, the same list of bodies read and refused in every app; and every word
  Swift, Kotlin or TypeScript reserves is a field and a known value, so one that is not escaped does not compile. The
  client tests: a function sends its verb, its path and its input's JSON, `/` as it is, reads its output, takes no
  input and returns nothing for a method that has none, and throws each case of `OneRPCCallError`, which prints nothing
  of a body it did not read. The server tests: `oneRPCAnswer` answers each kind of method from its handler, one with no
  input or no output too, writes the same bytes each time, `/` as it is, answers each failure and each unanswered
  request with its status and error body and gives its outcome, a failure's own `response` the same, an unreadable
  input's `why` giving its place, answers each client function given it as the transport, reaches no handler when the
  closure throws, and runs the handler and refuses an input under the task-local the closure sets, who calls known
  after the answer for a signed-in call alone;
- misused-transports: on Linux, a signed-in method called on a signed-out transport, and a signed-out
  method on a signed-in transport, do not compile;
- missing-conformances: on Linux, the tests' handlers without one method's function, and their failure
  without its body of an unanswered request, do not compile;
- reduced: `swift test` in `integration/reduced`, every warning
  an error, on Linux and on macOS: an API that lacks a kind of method builds with an empty handler and transport of
  it, and one module answers the paths of two versions;
- readme: on Linux, the package this README tells a consumer to write, made of its own code blocks: each block
  whose first line is `// <path>.swift`, `Package.swift` with its dependency pointed at this checkout, and the commands
  block, run as it is written. It passes when `swift run generate` wrote the files and the package's one test
  passed. The package stays in `.build/readme/` with its build products;
- kotlin: `./gradlew test` in `integration/kotlin`, the same wire tests and client tests, built with every warning an
  error, with `explicitApi()` and without;
- typescript: `node --test` in `integration/typescript`, the same wire tests and client tests. The standard's check,
  before any step, compiles the files with each strict flag, and holds that each misuse in `test/Misuse.refused.ts`
  does not compile: a method called on the other kind's client, a misspelt known value, a case with no answer. No
  browser runs them.

## Gate

```
gate test          # before each commit, on this machine's system
gate test --all    # before a tag, once on a machine of one's own
gate passed        # before a tag: GitHub's machines passed HEAD, on Linux and on macOS
```

By `gate`, OneGate's command. `gate format` lays out the files as OneGate's standard has them, which `gate test` holds
every file but a generated one to. `gate test` runs every check, and the test steps that have not passed for the files
they read as they are, committed or not; a commit's `Untested:` names the steps it skipped. `gate test --all` runs every
step of this machine's system, and the tree of the files (uncommitted ones included) that passed is recorded in the
clone's git folder: a run on it says so and runs nothing. With `--note` the pass is also a git note on the commit,
pushed to origin, which `gate passed` reads: GitHub's machines run it so on Linux and on macOS for each push to main or
to a branch `mac/…` (`.github/workflows/gate.yml`). The gate's logic is Swift, the package `Gate` (its `gate`, built on
[OneGate](https://github.com/at-least/OneGate)), whose own tests run first. Then the part `onerpc`, on Linux alone,
whose checks end the gate at the first that fails: no `@testable` in `Tests/AcceptanceTests`; the build, every warning
an error; and the Kotlin lint: OneGate's detekt, by the configuration OneGate holds, which leaves the generated Kotlin
out, on the Kotlin written by hand, Runtime.kt whole included, each source set as Gradle compiles it, refusing a run
that left a type unresolved; it must report a planted `println` and platform type, and the jars of its classpath are
fetched once into `~/.cache/onerpc-gate`, each checked by its sha256. Its test step is `swift test`, which fails when no
test ran. Then the part `apps`, the steps above, each run whatever the one before gave. The last line says that every
part run on this system passed, which steps were skipped and which are left to the other system, or names each step that
failed. Every `swift test` it runs has `ONERPC_UPDATE` unset: it checks `integration/` and never rewrites it.
