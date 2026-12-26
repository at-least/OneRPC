# OneRPC

Agents write this project entirely, and it is fully optimized for agent vibe coding and debugging.

OneRPC writes both sides' code of an API from one schema, written in Swift:

| File | Who compiles it | What it holds |
| --- | --- | --- |
| `API.generated.swift` | a Swift server and its Swift apps | the API's types, and a client function for each method |
| `API.server.generated.swift` | the server | a function for each method, for the server to write |
| `Api.generated.kt` | an Android app | the types and the client functions, in Kotlin |
| `API.generated.ts` | a web app | the types and the client functions, in TypeScript |

The first is always written, each of the others when the `Config` asks for it ([Config](#config)). Where the two sides
do not fit, a compiler or a refusal says so:

- A method the server does not handle does not compile.
- A field added to the schema is an argument every place that builds the type gives, or the place does not compile. One
  written `T?` is nil where a place does not give it, and no compiler says so.
- A body without a field of the schema is not read, in either direction, unless the field is written `T?`
  ([Required](#required)).
- What a released app calls cannot be changed in the schema ([Versions](#versions)).

Contents, in the order they are needed: [Quick start](#quick-start), [Schema](#schema), [Config](#config),
[Refusals](#refusals), [Versions](#versions), [Client](#client), [TypeScript](#typescript), [Server](#server),
[Why a body does not fit](#why-a-body-does-not-fit), [The generated files](#the-generated-files). How OneRPC itself is
built and tested is in `AGENTS.md`.

## Quick start

A package of four files: the schema, the manifest, a program that writes the generated files, and a test that fails
while they are stale.

1. The schema is plain Swift in a folder no target compiles, which OneRPC reads as syntax:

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

2. Only the `generate` program depends on OneRPC:

```swift
// swift-tools-version: 6.2
// Package.swift: only the generate executable depends on OneRPC, which brings swift-syntax; the test target
// depends on generate, and no target the server or an app links depends on either
import PackageDescription

let package = Package(
  name: "server",
  platforms: [.macOS(.v15)],
  dependencies: [.package(url: "https://github.com/at-least/one-rpc.git", .upToNextMinor(from: "0.29.1"))],
  targets: [
    .target(name: "API"),
    .target(name: "APIServer", dependencies: ["API"]),
    .executableTarget(name: "generate", dependencies: [.product(name: "OneRPC", package: "one-rpc")]),
    .testTarget(name: "GenerateTests", dependencies: ["generate"]),
  ]
)
```

3. The program says what to write and where ([Config](#config)):

```swift
// Sources/generate/main.swift
import Foundation
import OneRPC

func config() -> Config {
  Config(
    version: "v1", module: "API",
    kotlin: Kotlin(sourceRoot: "android/app/src/main/java/", package: "app.api"),
    typeScript: nil, server: Server(sourceRoot: "Sources/"))
}

/// The package's folder. A function: a global of main.swift is not initialized when the test imports it.
func root() -> URL {
  URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}

generateMain([config()], root: root())
```

   `generateMain` is the whole program. With no word it writes the files; with the one word `release` it writes the
   schema's wire down as released ([Versions](#versions)). Each line it prints begins with `OneRPC: `, those that quote
   an error of the system too. The first says what it was asked, `generate` or `release`, of which versions and under
   which root, as a whole path, and stands before every check: a word it does not take is there as it was given, in
   quotes, and the versions as the `Config`s have them. Then it says of each version whether a record of a release holds
   it; of each file `OneRPC: wrote <path>`, or `OneRPC: unchanged <path>` for one that holds the same already, which is
   not written, so its date stays and a build does not take it for a change.

   The last line says how the run ended:

```text
OneRPC: generate is done in 44 ms: wrote 4, unchanged 0
OneRPC: generate failed after 41 ms, exit status 1
```

   The second is on standard error, behind the lines that say why, and so is every refusal. A run has neither in two
   cases: it was killed, as it usually is at its next line where a program reads its output and stops early, such as
   `head -1`; or it failed and its standard error cannot be written, where its exit status 1 alone tells of it. Any
   other word than `release`, any fault of a `Config` or a schema, and whatever cannot be read is refused before a file
   is written, so a misspelt `release` does not pass for one. A write that fails is told there too: each file that a
   line `wrote` or `unchanged` names holds what is generated, the one it tells of and those after it are as they were,
   and the same command, run again, writes the rest.

4. A test reads the same `config()` and `root()` and fails while a generated file differs from what the schema
   generates. It binds the paths first, so its failure prints them:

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

5. With the four files written, `swift run generate` writes the API's files and makes the folders they are in:

```sh
# once, before the first run: SwiftPM refuses a target whose folder is missing
mkdir -p Sources/API Sources/APIServer
swift run generate
swift test
```

The apps then call the methods ([Client](#client), [TypeScript](#typescript)) and the server answers them
([Server](#server)).

## Schema

### Methods and structs

A method is an enum that says who calls it and holds what it takes and what it answers. A struct two methods share is
declared beside them, and so is an enum, of a field's known values ([Known values](#known-values)) or of structs
([Enums of structs](#enums-of-structs)). Each struct's `var` properties are its fields, and a field's JSON name is its
property's own name, or its raw value in a `CodingKeys` enum the struct declares.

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
- No struct, enum, method or field is written with an attribute or a modifier (`@available`, `private`): no generated
  file would hold it, and each generated type is public.
- A file's top level holds `import` lines, schema structs, the two kinds of enum and methods, nothing else: a struct
  or an enum inside another declaration is refused, and so is an enum that inherits anything but `String` or a
  method's kind.
- A method's name begins with a capital letter and is ASCII letters, digits and `_`, as its path is; it is no struct's
  or enum's name. Its `Input` and `Output` are its own: no field holds them.

### Fields

A field is written `var name: Type`.

- The name begins with no capital letter, no digit and no `_`, is letters, digits and `_`, and is free
  ([Names](#names)). A JSON name of another spelling is a case's raw value in `CodingKeys`, one string literal
  on one line, with no more than 30 combining marks in a row.
- The type is one of those below, each found by its own name, which begins with a capital letter:

  | Type | Note |
  | --- | --- |
  | `String`, `Bool`, `Double` | |
  | `Int`, `Int64` | 64 bits on every server and phone these run on: Kotlin's `Long` for both, and a `number` in [TypeScript](#typescript) |
  | `Date` | a time ([Time](#time)) |
  | `T?` | a field that may have no value ([Required](#required)); never `T??` |
  | `[T]` | a list |
  | a schema struct | |
  | an enum | of known values ([Known values](#known-values)) or of structs ([Enums of structs](#enums-of-structs)) |

- A schema struct holds fields and a `CodingKeys` enum, nothing else, and its `CodingKeys` holds cases alone, one for
  each field.
- A field named by a word Swift reserves is written between backticks in the schema; one named by a word Kotlin
  reserves is written plain, and the generated Kotlin file puts it between backticks.

### Required

A field of type `T` is always in the JSON: a body where its key is missing or null is not read, the same in each
language, for an input, an output, an error body and a document. `T?` is the one way to write a field that may have
no value, and it reads as nil when its key is missing or null. A key the schema does not name is skipped.

- So what another machine answers (a proxy's 200 with `{}`, a captive portal's 401 with `{"message": …}`) is neither an
  output nor a refusal. A client function throws `.unreadableAnswer`, its `why` `the body: account: missing` (in Kotlin
  `OneRPCUnreadableAnswer`, the same `why`), with the status on its `response`; `oneRPCAnswer` answers such an input as
  `.unreadableInput`.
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
  number is read in each of JSON's spellings, so an `Int` takes `5`, `5.0` and `5e0` and not `5.5`; only some zeros with
  an exponent, as `0e1` and `0.00e5`, Foundation refuses for a `Double`, and it reads others, as `0e10` and `0.0e5`.
  Both read it as Foundation does, by way of a `Double`, so one nearer to 5 than a `Double` can tell is 5, and a
  `Double` takes no `1e-400`, which it could hold only as 0. From 2^53 on Kotlin reads an `Int` exactly in each spelling
  of no more than 100 characters and refuses a longer one, and Foundation (Swift 6.4) reads exactly only one written as
  digits alone: with a fraction or an exponent it refuses some near the ends of `Int64` and drops some fractions. Swift
  reads no body with a number that has an exponent and more than 100 characters, whether or not the schema names its
  key: `the body: a number with an exponent and more than 100 characters`. Foundation ends the process at some of them.
  Neither app writes such a spelling.
- A body is UTF-8. Swift refuses one in UTF-16 or UTF-32 as `not JSON`, though Foundation's decoder would read it. It
  looks at each string and each number of a body too, under a key the schema does not name and under a key written a
  second time as well, where Foundation's decoder does not look: an escape that JSON does not have, a control character
  with no escape, bytes that are no UTF-8 and a number such as `01` are `not JSON` there, and an escape of half of a
  character (`"\uD83D"`) is `a string with half of a character`.
- A body that ends with an object, an array or a string still open, as one that was cut off on its way, is told so in
  each language: `the body: not JSON: it ends too early`. One whose brackets or quotes no more text could make JSON is
  not told so: one that closes another bracket than is open, and one with a quote or an opening bracket where none
  begins, as each is the first thing or stands after `[`, a comma or a colon, and a quote after `{` too. Of
  `{"authToken":tok"}`, whose value lacks its first quote, of `{"authToken":"t"k"}`, with a quote in a string and no
  escape, and of `{"a":1}{"b":`, Swift and TypeScript say `not JSON`, and Kotlin what its decoder finds, of the first
  two `the body: authToken: not JSON of what goes there`. A text with a quote too many where a string may stand,
  `{"id":"a","}`, and one whose last quote is missing, `{"authToken":"tok}`, are told as ending too early, as nothing in
  them says that they were not cut off.
  - Swift says `not JSON` too where its look meets another fault before the end: a zero byte, a control character in a
    string and an `N` outside a string at once, and a wrong escape, a number such as `01` or one with an exponent and
    more than 100 characters once that string or number has ended. So `{"id":"\q` and `{"x":01` end too early, and
    `{"id":"\q",` and `{"x":01,` are `not JSON`.
- A body has no more than 64 objects and arrays open at once, those under a key the schema does not name too. One that
  nests deeper is not read, in each language, whatever its status: `the body: nested deeper than 64`. A type that holds
  itself through a list lets a body nest as deep as its sender likes, and each language's reader recurses, on a stack of
  512 KB where Swift's concurrency runs on Apple's systems. A struct with a list of itself takes two levels, so some
  thirty stand in one another, and an enum of structs whose struct has a list of the enum takes three.
  - An input, an output, an error body and a document that nest deeper are refused where they are written, in the same
    words, as one JSON cannot hold is.
  - The writer recurses too, and is done before what it wrote is counted: a value several times as deep overflows the
    stack. In a debug build, whose functions take more of it, Swift's writer may overflow it within the bound: an enum
    of twenty structs with twenty fields each, written at about 50 levels, overflows 512 KB. A tree that callers make
    deeper one request at a time, as answers to answers, is bounded by the handler that adds to it.
  - A JSON that a project reads or writes itself is counted by TypeScript's `OneRPCJson`, in Swift by `OneRPCWire.read`
    ([Texts a stranger sent](#texts-a-stranger-sent)) and `OneRPCWire.json(of:nameOfTheWhole:)`, and in Kotlin, where it
    is read, by `oneRPCRead` ([The app's own JSON](#the-apps-own-json)). Kotlin's `OneRPCJson.encodeToString` and
    `OneRPCJson.decodeFromString` count nothing: what the first writes may be refused where it is read, and a text or a
    value nested past the thread's stack is a `StackOverflowError`, which is no `Exception`.
- Swift reads no body with a key of more than 30 combining marks in a row, those written as escapes too, whether or not
  the schema names it: `the body: a key with more than 30 combining marks in a row`. No writing has more, and Foundation
  takes the square of their number to look such a key up. A value may hold any number of them, but a known value
  ([Known values](#known-values)). Kotlin and TypeScript compare strings by their code units, at no such cost, and read
  a body with such a key and one with such a known value.
- Each language reads with its platform's decoder, and these differ on what none of OneRPC's files writes. Kotlin reads
  some bodies that neither Swift nor TypeScript reads: what stands under a key the schema does not name is skipped with
  no look at whether it is JSON (`{"extra":{bad}}`); in what stands under the case of an enum of structs a second time, a
  word with no quotes passes for a value (`{"link":{"url":"u"},"link":bad}`); a string with half of a character
  (`"\uD83D"`) is read as it is; so is one with a control character that has no escape, as a line break, a tab or U+0001
  itself between the quotes; and between two fields of an object the comma may be missing (`{"name":"a" "since":0}`).
  Swift skips a byte order mark before the body, and a comma after the last field or item (`{"tags":["a",],}`), which
  Kotlin and TypeScript refuse. Swift reads a key that is
  canonically equal to a field's as the field's, as `apiKey` with U+212A, the Kelvin sign, for its K, and Kotlin and
  TypeScript skip it as one the schema does not name. What TypeScript's does is under [TypeScript](#typescript).

### Time

A time is a field of type `Date`, or `Date?` for one that may be none. `[Date]` is refused, a list of a struct that
holds the `Date` being its one form, and so are `Date??` and `Foundation.Date`.

On the wire it is the Unix epoch's time in milliseconds, a whole number: `1796976000123`, and before 1970 a number
below zero. JavaScript's `Date.getTime()` gives it and `new Date(ms)` takes it. The apps hold a Swift `Date`, a Kotlin
`kotlin.time.Instant` and a JavaScript `Date`. A `Date?` with no time writes no key, and a missing key and `null` are
read as no time; a body that lacks a `Date` is not read. Every Kotlin file starts with
`@file:OptIn(kotlin.time.ExperimentalTime::class)`, so the app needs no opt-in of its own.

- A text in a body is refused, of digits too, and so is a fraction of a millisecond. The refusal says what goes there,
  in each language: `the body: note.due: expected a time as the milliseconds since 1970, in the years -9999 to 9999,
  found a string`. The seconds since 1970 are such a number too and are read, as a day of January 1970: a body written
  by hand takes milliseconds.
- A time is in the years -9999 to 9999 in UTC, the year 0 being 1 BC: both refuse to read or write one outside them,
  so a server that counts it in microseconds, or takes its `Date` back to an `Int64`, has room for each it is given.
  Swift's `Date.distantPast` and `Date.distantFuture` are inside, and Kotlin's `DISTANT_PAST` and `DISTANT_FUTURE`
  outside; no time is nil, not one of these. A database may hold less: PostgreSQL's times start at 4713 BC.
- The generated types read and write the number themselves, so the client's and the server's coders need no date
  strategy, and in Swift a coder of the app's own (a cache on disk) reads and writes the same whatever its date
  strategy. Kotlin's types are read and written as JSON alone ([The app's own JSON](#the-apps-own-json)).
- A time the app made is written as the nearest millisecond by both: a Swift `Date` holds seconds as a `Double`, a hair
  under some whole milliseconds, so dropping what is finer would write the millisecond before. So a time the app made is
  not equal to the same time read back, and one it compares later is the one the server answered.
- A calendar day (`2026-12-15`) is no time: it is a `String` the handler checks.

### Known values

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
- A case of `""` is refused: a field that may have no value is written `Provider?`. So is one with more than 30
  combining marks in a row, and Swift reads no body with such a value, as a comparison with a constant could take the
  square of their number: `the body: provider: more than 30 combining marks in a row`.
- The enum holds cases alone, at least one, no two of one value. A case's name begins with a small letter and is ASCII
  letters, digits and `_`; a raw value of any other spelling is written beside it, one string literal on one line with
  no backslash, quote, dollar sign or tab. No case is named `rawValue` or `known`, which the generated type has, or
  `self`, `none` or `some`, which Swift reads as something else. One named by a word Swift reserves is written between
  backticks in the schema, as Swift wants it.

### Enums of structs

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
- A body with no key of a case, only a key that is none, or the keys of two is not read: the place is the field's (`the
  body: credential: expected an object with one of the keys (google, apple), found none of them`). With the keys of two,
  of which the first's struct is not read either, Kotlin gives the place in that struct (`credential.apple.idToken`). A
  key that is no case's beside the one that is is skipped, as in a struct.
- Each case holds one schema struct, with no label. One with nothing to say holds a struct with no fields, `struct
  Skipped {}`, and is `{"skipped":{}}`. Two values, a `String`, a list or another enum go in a field of a struct.
- A case's name is its JSON key. It begins with a small letter and is ASCII letters, digits and `_`, and is not
  `self`, `none` or `some`, which Swift reads as something else. One named by a word Swift reserves is written between
  backticks.
- The enum inherits nothing: `: String` is the known values of a field, which hold nothing and may gain a value after
  a release. An enum of structs gains a case only while released inputs alone hold it ([Versions](#versions)): an
  installed app that reads one has no type for what a new case holds.
- A struct that holds itself through an enum holds it in a list, as it would through a struct.

### Document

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
same bytes for the same value each time, the keys sorted and `/` as it is, and throws a `OneRPCMisfit` ([Why a body
does not fit](#why-a-body-does-not-fit)) for a value JSON cannot hold, a `Double` that is no number or a time outside
the years -9999 to 9999, and for one that nests too deep ([Required](#required)). Its `nameOfTheWhole` is `the document
Catalog`. The name the document is stored under and its md5 are the server's business. No field of a document is named
`json`: the function has the name.

```swift
let bytes = try API.Catalog(albums: albums).json()
```

It is read with no function of its own: in Swift by `OneRPCWire.read` and never by a `JSONDecoder`, which may end the app
([Texts a stranger sent](#texts-a-stranger-sent)), and in Kotlin by `oneRPCRead` and never by `OneRPCJson.decodeFromString`,
for the same reason ([The app's own JSON](#the-apps-own-json)):

```swift
do throws(OneRPCMisfit) {
  return try OneRPCWire.read(
    API.Catalog.self, from: bytes, nameOfTheWhole: "the file catalog.json")
} catch {
  log("not read: \(error)")
  return nil
}
```

An app skips a key it does not know, and does not read a document that lacks a field of its schema's. Kotlin only
reads a document: it sorts no keys, so its bytes are others. So are those TypeScript writes, in the schema's order.

### Names

A name that a language the files are written in would take for its own is refused by `generate` or escaped in the file,
never changed, so an API's names are the same in every language. This holds whatever files the `Config` asks for: a
released name is never changed, and the language may be asked for later.

- Escaped: a word one language reserves, as a field, a case or a method's function (`default`, `when`, `delete`).
- Refused as the name of a struct, an enum or a method: a name of a language's or of an imported library's that the
  files use by its short name (`String`, `Promise`, `Date`, `Json`); one that a language has for a type's own (`Type`,
  `Protocol` and `RawValue` in Swift, `Companion` in Kotlin); of the files' own names `API`, which holds the types in
  Swift, `Input`, `Output` and `Api_generatedKt`; and each that begins with `OneRPC`, in capitals or not, as the other
  types of the files' own do, used now or not, so that a later version of OneRPC adds one without meeting a schema's.
- Refused as the name of a struct, an enum or a method: one that differs from another's in capitals alone, `Note` and
  `NOTE`, and so for the cases of one enum of structs, where `companion` and `oneRPCCases` are refused too. Kotlin's
  compiler writes each class into a file by its name, and a Mac's usual file system holds the two as one, so a class
  would be lost with no word. A method with no field has no class of its own name, and the classes of two functions the
  compiler numbers apart, so such a method is free of this. A name that a release's record holds ([Versions](#versions))
  is never refused for this, as it can be changed no more; of a new name and a released one, the new one is refused,
  wherever the two stand. The Kotlin of a pair that a record holds is built where the file system tells capitals apart,
  as Linux's does.
- Refused as a field: what a value has of its own, `self` and `hashValue` in Swift and the names every JavaScript
  object has, `toString`, `constructor` and `valueOf` among them, where a field with no value would be read as
  JavaScript's function; a document's `json`, as its Swift type has `json()`; and each that begins with `_`, as
  `__proto__` does, kept for members that JavaScript or a later version of OneRPC gives a value. Each is free as a JSON
  name, written in `CodingKeys`.
- Refused as a method: one whose function every Kotlin object has, `Equals` and `HashCode`, as a call would reach
  Kotlin's and send nothing; and one whose function JavaScript would call with no one asking, `Then`, `ToJSON` and those
  every JavaScript object has.

### Comments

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

## Config

A `Config` names the API's version and its module, which give the paths of the schema and of `API.generated.swift`
under the root given, the source roots the Kotlin file and the server's go under, and the TypeScript file's folder:

- `version`: a folder's name of letters, digits, `-`, `_` and `.`, and not `.` or `..`: `"v1"`. The schema is
  `Schema/v1/`, read with its subfolders, and every method's path starts with `v1/`, which the Swift file holds as
  `API.pathPrefix`. A link in the folder is refused, as each version has files of its own, and so is a folder or a file
  in it that cannot be read.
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
- Each of the folders is written from root, never from `/`: one outside root begins with `../`. It is written one way,
  with no `.`, no empty step and no `..` after a name; root itself is `./`.
- The files' names are fixed, so tools and agents can tell a generated file by its name, and generating overwrites no
  other file.
- A generated file that no `Config` names any more, after a changed module, package or folder or a server taken out, is
  deleted with that change: it compiles as before and drifts from the schema, and neither the program nor `staleFiles`
  looks at it.
- Two `Config`s that would write one file are refused, by a link too, and on every system those whose paths differ in
  capitals alone (`API` and `Api`) or in the spelling of `é`, as a Mac's usual file system holds the two as one.
- A link on the way to a generated file is followed, and the file it leads to is written. A path that cannot be followed
  is refused before a file is written: one through a folder this user may not look into, through a link that leads to
  itself, or through more than 40 links.

## Refusals

What cannot be written is refused: `generateMain` prints why and ends with exit status 1, and `staleFiles` and
`generate`, which gives the files' texts by their paths, throw a `Refusal`. Each has every fault on a line of its own: the
`Config`'s by its values' order, and with one the schema is not read; else the schema's by file path then line, each with
the way to write it:

```text
OneRPC: Schema/v1/Notes.swift:6: Note.due has type Date??, an optional of an optional, which JSON cannot tell from an optional; write Date?
OneRPC: Schema/v1/Notes.swift:11: Body is declared inside PutNote.Input; declare it at the top level
```

A file that cannot be read is refused by its path, with the system's error and what to do. Where a file of the schema
cannot be read, no fault of what the schema declares is told, as it may come of what was not read. A link in the
schema's folder is told before a file is read.

## Versions

An app stays installed for years, so what a released one calls never changes: a change is a new version beside the
old, not one endpoint that takes what every version sends. `swift run generate release` writes the schema's wire to
`Schema/v1/API.released.txt`, which is committed; from then on `generate` refuses a schema that changes a line of it:

```text
OneRPC: Schema/v1/Notes.swift:5: Note.id is Int and is released as String; put it back, as installed apps hold Note as Schema/v1/API.released.txt has it, and write the change as a method or a document of another name, or in a new version, a Config of a new version, whose schema is a folder of its own under Schema/
```

- The step that ships an app runs it before the build, every time, and commits the file: what is released already
  stays as it is and what is new joins it. With no such file nothing is released, and the schema changes freely.
- `release` writes no record of any version while a generated file of any `Config` is not what its schema generates, as
  the app and the server are built of the files and the record would hold a wire that no build has. It names each such
  file on a line of its own: `swift run generate`, commit what it wrote, then `swift run generate release`.
- It says of each version what is released now and was not before: each new method, document, struct and enum by its line
  of the record, and each other new line; or that nothing is. That cannot be taken back.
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
func configs() -> [Config] {
  ["v1", "v2"].map { version in
    Config(
      version: version, module: "API" + version,
      kotlin: Kotlin(sourceRoot: "android/app/src/main/java/", package: "app.api." + version),
      typeScript: TypeScript(folder: "web/src/api/" + version + "/"),
      server: Server(sourceRoot: "Sources/"))
  }
}

generateMain(configs(), root: root())
```

The test of the generated files then asks `staleFiles` for each of `configs()`. `release` writes each version's record.
Two versions whose names differ in capitals alone are refused, as a Mac holds their folders as one.

The server gives a path to the version whose prefix it has. Each version's handlers are in a file that imports that
version's two modules alone, and names `API.Note` and `oneRPCAnswer` as they are; a file of both, which turns one
version's type into the other's, names each with its module, `APIv1.API.Note`. An app links the one version it calls.

## Client

This is the client in Swift and Kotlin; a web app's is under [TypeScript](#typescript).

### Transports

Each method is a function on a transport of its kind of caller, as the server's handlers are split. The two have the
same names in Swift and in Kotlin:

- `OneRPCSignedOutTransport` holds the `Get` and `SignedOut` methods, `OneRPCSignedInTransport` the `SignedIn` ones.
  Code that holds no signed-in transport, a screen before sign-in, has no signed-in method to call. Code signed in that
  calls a signed-out method holds a transport of each.
- The app implements each with `send` alone: it sends the request's verb, path and body and returns the status and body
  the server answered, whatever the status. Each `send` knows from its protocol alone whether to send a token: the
  signed-out one sends none, the signed-in one always does.
- An API with no method of a kind has that transport all the same, with no function, so an app's transports are written
  the same whatever kinds of method the API has.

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
```

A call is then a function of the transport's:

```swift
let notes = try await Guest(server: server).listNotes()
let output = try await Session(server: server, token: token).putNote(
  API.PutNote.Input(note: note))
```

- `send` reads the request's `verb`, `path` and `body`, and `name`, its method's, for a log.
- The function writes its input and reads its output itself, so the wire format is no coder of the app's.
- A method whose `Input` has no field has a function that takes no input, `ping()`, and posts `{}`; one whose `Output`
  has no field has a function that returns nothing, and reads any JSON object as its answer. No `Input` or `Output` is
  generated for either.

Where `send` has no answer to return, what it does decides the error the caller gets:

- No answer came (offline, a timeout, the app's own transport that found the device locked), one came that is not HTTP's,
  with no status, or one that `send` would not read, as one of more bytes than it takes: `send` throws the app's own
  error. In Swift the call throws `.sendFailed` with it, and in Kotlin that error as it is.
- `send` returns a `OneRPCResponse` only for a status and a body a server answered. One made up in its place, a 502 with
  an empty body, is read as a server's answer: the call throws `.unreadableAnswer`, in Kotlin `OneRPCUnreadableAnswer`,
  which hides the reason `send` knew.

A Kotlin client function suspends in `send` alone, starts no thread and needs no coroutine library. With a `send` that
blocks and never suspends, a call made by the standard library's `startCoroutine` with an `EmptyCoroutineContext` has
run whole on the caller's thread when `startCoroutine` returns, so an app that sends from a thread of its own needs no
second client.

### Errors of a call

A Swift function throws `OneRPCCallError<Failure>`, `Failure` being what `send` throws, each case with the method's
name. In Kotlin each is a `OneRPCCallException`, but what `send` threw, which is thrown as it is:

| Swift | Kotlin | When |
| --- | --- | --- |
| `.unwritableInput` | `OneRPCUnwritableInput` | the input is one JSON cannot hold, or nests too deep ([Required](#required)); `why` says which, and the field where one is known; nothing is sent |
| `.sendFailed` | what `send` threw | `send` threw; the server may have run the method, as a timeout comes after the request reached it too, and so does an answer that `send` would not read, as one of more bytes than it takes |
| `.refused` | `OneRPCRefused` | the server answered another status than 200: the error has the status and the schema's error body |
| `.unreadableAnswer` | `OneRPCUnreadableAnswer` | the body is not JSON of what its status says it holds, or nests too deep ([Required](#required)); in Swift also one that has a known value with more than 30 combining marks in a row, or that `OneRPCWire.read` refuses before it decodes it, for something else ([Texts a stranger sent](#texts-a-stranger-sent)) |

```swift
do {
  _ = try await session.putNote(input)
} catch .refused(_, 409, let error) {
  show(error.message)
}
```

- The schema's error body, `error` in Swift and in Kotlin, is a `OneRPCErrorBody`: the schema's own type by a name that
  is the same in every API.
- A JSON object another machine answered with (a proxy's 502) lacks the error body's fields and is `.unreadableAnswer`,
  and so is the `{}` that `oneRPCAnswer` gives for an error body JSON cannot hold.
- The `why` of each unwritable input and each unreadable answer, in Swift and in Kotlin, is a `OneRPCMisfit`
  ([Why a body does not fit](#why-a-body-does-not-fit)).
- An answer can hold a token or a phone, so an error printed or logged, its cause and stack trace too, quotes nothing of
  a body that is not read, nor of an input. The body itself is the error's `response`, for the app to read; a
  `OneRPCResponse` and Kotlin's `OneRPCRequest` and `OneRPCResponse` print its length alone.
- Each exception of the Kotlin file, `OneRPCUnreadableJson` ([The app's own JSON](#the-apps-own-json)) too, prints
  itself with its name written out and no package, `OneRPCRefused: PutNote was answered 409`, also as the cause of
  another in a stack trace. So a log has the same name in each build of a minified app, whose classes R8 renames, and
  the app keeps no name for it. Where a tool shows the class itself, as a crash report does, the app's mapping file
  gives the name back. An app that keeps the names of its own exceptions, to search its logs for them, leaves the file's
  package out of the rule: `-keepnames class !app.api.**,app.** extends java.lang.Throwable`.
- The Kotlin file needs no rule for R8, in full mode either: its code names each serializer and looks none up by
  reflection, and the rules that kotlinx.serialization has for its own lookups are in that library's jar, where R8 finds
  them by itself.
- A refusal's message is its method and status alone (`PutNote was answered 409`): an app that logs why writes the field
  it wants of the error's `error`, its `code`.

### The app's own JSON

An app that reads JSON itself, a document or what it stored, reads it by one call: in Swift `OneRPCWire.read` ([Texts a
stranger sent](#texts-a-stranger-sent)), in Kotlin `oneRPCRead(text, serializer, nameOfTheWhole)`. Of one that is not
read it says why as a `OneRPCMisfit` ([Why a body does not fit](#why-a-body-does-not-fit)), in the words of a call's
unreadable answer, by the name that the app gives in place of `the body`: `nameOfTheWhole`, what the app calls the JSON,
`"the file catalog.json"`. The misfit is printed with that name, then the place where one is known, then what is wrong
there: `the file catalog.json: albums[0].title: missing`, or `the file catalog.json: expected an object, found an
array`. So a log line or a message that has the misfit in it does not name the JSON once more. Swift's throws the
misfit, and Kotlin's a `OneRPCUnreadableJson`, whose `why` it is:

```kotlin
val catalog =
  try {
    oneRPCRead(text, serializer<Catalog>(), "the file catalog.json")
  } catch (error: OneRPCUnreadableJson) {
    log("not read: ${error.why}")
    null
  }
```

It logs `not read: the file catalog.json: albums[0].title: expected a string, found a number`. A `OneRPCUnreadableJson`
is an `IllegalArgumentException` whose message is `why` as it is printed and, of a text read as a type of the schema,
quotes no value: so it can be logged or thrown on as it is, its stack trace too, as it has no cause. An exception of the
app's own is for one that has more to say, and may have it as its cause. Of a text read as a class of the app's own one
value can stand in the message: a value or a key of a `Map` that is written like a path in the library's errors, `at
path: $.name`, can be told as the place.

The errors of `OneRPCJson.decodeFromString` are of the same type, `SerializationException`, which is an
`IllegalArgumentException`, but their messages may hold the JSON, a phone or a token in it.

`oneRPCRead` refuses a text that nests too deep and one that ends too early before it reads it ([Required](#required)),
and takes any serializer: of a type of the schema, of a class of the app's own, or `JsonElement.serializer()` for JSON
that the app looks through by hand. What it does not give is had by `decodeFromString`, of whose error a log takes the
type alone:

- In two steps, `oneRPCRead` with `JsonElement.serializer()`, which refuses what nests too deep and reads any other JSON,
  and then `decodeFromString` of the same text:
  - `OneRPCJson`'s, for an error that a serializer of the app's own throws, to be caught by its type.
  - That of a `Json` of the app's own, for a class that it alone reads, as one with a `@Contextual` field whose class has
    no serializer of its own: `OneRPCJson` finds none for the field, so `oneRPCRead` refuses each text with a value for
    it, as `a value the field cannot hold`.
- A JSON that nests deeper than 64 objects and arrays, as a crash report's stack does: `decodeFromString` alone, on a
  thread whose stack holds the depth that the app lets in. Why one was not read is not told.

No text makes `oneRPCRead` throw another exception than a `OneRPCUnreadableJson`. One of a serializer of the app's own,
or of the library, which throws some of other types at a string in a sealed class, is told by its type and none of its
words, `the file catalog.json: not read, by an error of type DateTimeException, not printed as it may quote a value`, or
where the text is no JSON as `not JSON of what goes there`, but for a word with no quotes, which Kotlin's decoder reads
as a value; of an `IllegalArgumentException` the place is told too, where one is known. The type is told by the name
that its class has in that build. In a minified app a class of the system, as `DateTimeException`, has the name it has
in the code, and one of the app or of a library has another, which the app's mapping file gives back, unless a rule of
the app keeps it. An `Error`, as an `OutOfMemoryError`, is thrown as it is. A `OneRPCUnreadableJson` that such a
serializer throws, of a JSON that it reads by `oneRPCRead` out of a string, is told as it is printed, and at which field
that string stands is not told: `the table: the settings: limit: missing`.

In Kotlin, nothing can be told of what is looked through by hand, key by key: the errors of a `JsonElement`
(`jsonObject`, `jsonPrimitive`, `long`) name no key and no place and may quote the value. JSON of another shape than the
schema's, as an older version of the app stored it, gets a class of the app's own with the fields the app needs, and is
read by `oneRPCRead` with that class's serializer:

```kotlin
@Serializable data class StoredNotes(val notes: List<StoredNote>)

@Serializable
data class StoredNote(
  val id: Long,
  val title: String,
  @Serializable(with = OneRPCTimeSerializer::class) val due: Instant? = null,
)
```

A time, a `kotlin.time.Instant`, is written with `OneRPCTimeSerializer`, as here: it is then read, written and refused as
a time of the schema is ([Time](#time)).

Of `{"notes":[{"id":"one","title":"a"}]}`, `oneRPCRead` with `serializer<StoredNotes>()` then says `the file notes.json:
notes[0].id: expected a number, found a string`. A field whose key may be missing or null is nullable and has a default,
as `due`: without the default a missing key is refused, and a null is refused where the type is not nullable. A key the
class does not name is skipped, whatever kind of value stands under it. At a `Long`, a number in quotes is read as the
number and `5.0` is refused, both unlike in a type of the schema.

A file that was cut off, `{"notes":[{"id":"1`, is told as `the file notes.json: not JSON: it ends too early`, wherever
after its first bracket the end is, and with no place.

In Kotlin, of a class the app wrote itself, a number or a boolean that is not read is told with the kind found and no
range, `expected a number, found a string`. Where the library reads the text and no more can be told, the problem is `a
value the field cannot hold`, as:

- of a number its field cannot hold, and of a string of several characters at a `Char`
- of a value an enum class does not know, which has no place either: `the file catalog.json: a value
  the field cannot hold`
- of a value inside a `Map`, a key missing there too, at the field that holds the `Map`: `the file catalog.json: tracks:
  a value the field cannot hold`, or with no place where the text itself was read as a `Map`. A number, a boolean or a
  time of a type of the schema, as one in a `Map<String, Album>`, is told with the kind found, at that field too
- of a sealed class or a value inside one, whatever its fields are named, at the field that holds the class: `the file
  catalog.json: cover: a value the field cannot hold`. A key of the class's own that is missing is told by its name,
  `cover.width: missing`, and a number, a boolean or a time of a type of the schema in one with the kind found, at the
  field that holds the class. This is so where the class's `type` is its first key. Where another key stands before it,
  neither the place nor the kind told is to be relied on: the library reads such a class as a `JsonElement`, and its
  path in one begins at the innermost object, so the place is wrong, and the kind is that of what stands at the wrong
  place

Kotlin's types are for `OneRPCJson` alone. Another `Json` is not refused. A number, a boolean and a time of the schema
are written, read and refused by it as by `OneRPCJson`, NaN too where `allowSpecialFloatingPointValues` is set; the rest
is by its own settings, which may not be the wire's. In any other format of kotlinx.serialization (a binary one, a
`Bundle`) a number, a boolean, a time and an enum of structs of the schema are refused, at the write as at the read,
with a `SerializationException` that names the format's class: `a type of OneRPC's is written and read as JSON alone,
and … is of another format: use OneRPCJson`. A store of another format is given the text that
`OneRPCJson.encodeToString` writes.

The Swift file also declares `OneRPCWire`, which the server's file uses too:

- `read`, which gives the value of a JSON, and `whyCostly(text:)`, which tells a text that is not to be compared, both
  under [Texts a stranger sent](#texts-a-stranger-sent).
- `json(of:nameOfTheWhole:)`, which gives a value's JSON as a call sends it, and throws a `OneRPCMisfit` for a value
  that JSON cannot hold and for one whose JSON `read` refuses before it decodes it: `the settings: nested deeper than
  64`. A project may store its own JSON with it, and a change of how it writes is a change of the wire. Of an error that
  a type's own `encode(to:)` throws, an `EncodingError` is told by its place and none of its words, a `OneRPCMisfit` as
  it is printed, with the name of its own whole, and any other by its type alone. What is written by another encoder, a
  property list or an indented JSON, has that encoder's error, which may quote the value: a log takes the error's type
  alone, or what `json(of:nameOfTheWhole:)` throws of the same value.
- `Nothing`, what a body with no field is read as.

## TypeScript

`API.generated.ts` imports nothing and runs in any browser or runtime with `Object.hasOwn` (2022 on). It compiles with
`strict` and each stricter flag of TypeScript 7, `erasableSyntaxOnly` too, and holds no `any`, no cast and no default
export. A web app makes a client of each kind of caller from a function that sends one request:

```ts
import {
  type Note,
  OneRPCRefused,
  type OneRPCRequest,
  type OneRPCResponse,
  OneRPCSignedInClient,
  OneRPCSignedOutClient,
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
  `OneRPCUnwritableInput`, each a `OneRPCCallError`, the last two with a `why`, one text in the form that Swift and
  Kotlin print theirs in, `the body: note.due: a time outside the years -9999 to 9999`, and what `send` threw as it is.
  Printed or given to `JSON.stringify`, none shows the answer's body or the error body, which may hold a token or a
  phone; nor does a request its body.
- `OneRPCJson` reads and writes each struct and each method's input and output as text, for a document or a cache of the
  app's own: `OneRPCJson.Catalog.read(text, "the stored catalog")`, `OneRPCJson.Note.write(note, "the note")`,
  `OneRPCJson.PutNote.Input.write(input, "the draft")`. They throw `OneRPCWireError`. The last argument is what the app
  calls the whole text or value, with which the error's message begins: `the stored catalog: albums[0].title: missing`,
  or `the stored catalog: not JSON`. `JSON.stringify` of a value is not the API's JSON.
- It parses with the engine's `JSON.parse`, which hides two things that no server of OneRPC's writes. A number too small
  for a `Double`, `1e-400`, is read as 0, where Swift and Kotlin refuse it. A key written twice is read at its last, as
  Kotlin reads a struct's field; Swift reads its first, and so does Kotlin for the case of an enum of structs.
- A string with half of a character, as `"😀".slice(0, 1)` gives, is refused, read and written, as Swift does not read
  one. Kotlin sends `?` in its place.
- A web app's linter leaves the file out, as any generated file: an enum of one struct is a `switch` of one case.
  OneGate does by its first line.

## Server

The server's file holds `oneRPCAnswer`, `OneRPCAnswer`, `OneRPCFailure`, `OneRPCUnanswered` and the two handler
protocols. It imports Foundation and the `module` alone. The server writes three things: a failure type, the handlers,
and the call of `oneRPCAnswer`.

### The failure

The server chooses one error type, `Failure`, for both handler protocols and for the `signedInCall` closure. It is a
`OneRPCFailure`: it gives the `status` and the `body`, the schema's error body, of the response it is answered as, and
the body of a request `oneRPCAnswer` answers itself.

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

  var body: API.ErrorBody {
    switch self {
    case .notSignedIn: API.ErrorBody(code: "notSignedIn", message: "")
    case .noSuchNote(let id): API.ErrorBody(code: "noSuchNote", message: id)
    case .bodyTooLarge: API.ErrorBody(code: "bodyTooLarge", message: "")
    }
  }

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

A request the server refuses before it calls `oneRPCAnswer` (a body over the server's bound) is answered with a
failure's `response`: `Refused.bodyTooLarge.response` is the `OneRPCResponse` `oneRPCAnswer` gives for that failure
thrown, its status and its body as JSON, 500 and `{}` for a body JSON cannot hold.

### The handlers

`OneRPCSignedOutHandler` and `OneRPCSignedInHandler` each have one function per method of their kind. The signed-in
one's functions also take who calls, a type the server chooses as `Identity`.

```swift
struct SignedIn: OneRPCSignedInHandler {
  func putNote(_ input: API.PutNote.Input, as identity: UserID) async throws(Refused)
    -> API.PutNote.Output
  {
    guard await keep(input.note, of: identity) else { throw .noSuchNote(id: input.note.id) }
    return API.PutNote.Output(note: input.note)
  }
}
```

- A method whose `Input` has no field has a function that takes no input (a signed-in one, who calls alone: `func
  signOut(as identity: Identity)`), and one whose `Output` has no field has a function that returns nothing.
- An API with no method of one kind has that protocol all the same, empty, and the server's handler of it names its
  types alone: an empty signed-out one `typealias Failure = Refused`, and an empty signed-in one `Identity` too
  (`typealias Identity = UserID`). So the server's call of `oneRPCAnswer` is the same whatever kinds of method the API
  has.
- A handler gets no input with a value the caller did not send: a missing or null key of a field that is no `T?` is
  `.unreadableInput`, its `why` `the body: id: missing` or `the body: id: expected a string, found null`. What the value
  may be (a name that is not `""`) the handler checks, and throws its own `Failure` naming the field.

### The call of oneRPCAnswer

`oneRPCAnswer` answers one HTTP request, and finds the method from what the server gives it:

- `verb`: the request's verb as it was sent;
- `path`: its path below the server's base URL with the slash before it and without the query (`/v1/PutNote`);
- `body`: the bytes the server read and bounded;
- `signedOut` and `signedIn`: the two handlers;
- a trailing closure, `signedInCall`, that stands around each call of a signed-in method and is called for no other.

```swift
enum Log {
  @TaskLocal static var caller: UserID?
}
```

```swift
// received: the HTTP request the server read
var caller: UserID?
let answer = await oneRPCAnswer(
  verb: received.verb, path: received.path, body: received.body, signedOut: SignedOut(),
  signedIn: SignedIn()
) { call throws(Refused) in
  let id = try await userID(of: received)
  caller = id
  return await Log.$caller.withValue(id) { await call(id) }
}
log(answer.outcome, caller: caller)
```

- The closure is given `call`, the rest of the call: it finds who calls, or throws when nobody is signed in, and returns
  what `call` answers for them. A `OneRPCAnswer` is made by `oneRPCAnswer` alone, so a closure has no other answer to
  return.
- `call` reads the input, runs the handler and writes the output, so what the closure sets around it (a task-local the
  log reads) holds for all three.
- The closure names its error type, `call throws(Refused) in`, even one that throws nothing: the compiler refuses it
  without.
- `oneRPCAnswer` starts no task of its own, and runs on the caller's actor, so the closure may read what that actor
  holds, and set a variable of the function around it.
- The task-local is for the lines logged during the call and ends with it. The request's own line is logged after
  `oneRPCAnswer`, with `caller`: who called for a signed-in call, its input refused or not, and nil for a signed-out
  one, one nobody is signed in for and a request no method answers.
- A server that logs neither writes the closure
  `{ call throws(Refused) in await call(try await userID(of: received)) }`.

### Texts a stranger sent

Swift compares and hashes a `String` by its normalized form, which sorts each run of combining marks and takes the
square of the run's length: seconds for 100 kB of them. `oneRPCAnswer` refuses a body that would cost that, and
compares the path and the verb by their bytes. Any other text a stranger sent is the server's to hold, by the same
rule:

- `OneRPCWire.whyCostly(text:)`, before a text is compared, sorted, hashed or looked up in a `Dictionary` or a `Set`: a
  header, a path (the request's own and the one in `.noSuchMethod`), a `String` of an input, which reaches the handler
  as it was sent. A generated struct is `Hashable`, so `==` of two inputs, and a `Set` or a `Dictionary` of them,
  compares or hashes each `String` in them: ask of each of those first. A type's own `init(from:)` may ask it of a
  field and throw what it says with `decodingError(at:problemThatMayBeLogged:)`, as `Story` does below: the misfit then
  has the field as its place.
- `OneRPCWire.read(Settings.self, from: json, nameOfTheWhole:)`, for a JSON besides a method's body: one in a `String`
  of an input, given as `Data(text.utf8)`, or in a header, a webhook's body, a document. It is in place of a
  `JSONDecoder`, which may end the process at one that nests too deep and at some numbers spelled at length, takes a
  time that grows as the square of the number of a key's marks, and throws an error that may quote what it read.

Each also takes `nameOfTheWhole`, what the server calls the text or the JSON, `"the header alg"`, and says why as a
`OneRPCMisfit` ([Why a body does not fit](#why-a-body-does-not-fit)): `whyCostly(text:)` returns it, or nil where the
work may go on, and `read` throws it. Of a text it is `the header alg: more than 30 combining marks in a row`.

`read` looks at the whole JSON before it decodes it, under a key that the type does not name too, and refuses `a key
with more than 30 combining marks in a row`, one `nested deeper than 64`, `a number with an exponent and more than 100
characters`, `a string with half of a character`, as `not JSON: it ends too early` one that was cut off, and as `not
JSON` a string or a number that JSON does not spell so and a zero byte ([Required](#required)). What does not fit the
type is told as of a method's body. In a string that is a value it counts no marks: one that is compared once it is
decoded is asked of `whyCostly(text:)`.

An `init(from:)` of the project's own does nothing but read. `read` may call it a second time for the same JSON, to find
a number that does not fit ([Why a body does not fit](#why-a-body-does-not-fit)): one that counts or registers what it
read would do so twice.

A type of the project's own may refuse a value in its `init(from:)`. What it throws there says what `read` tells:

- `OneRPCWire.decodingError(at:problemThatMayBeLogged:)`, for a value that does not fit: the place and the words, `the
  library: collections[0].stories[3]: has no text in en`. The words are printed and logged as they are given, for which
  the type vouches: so they quote nothing that may be a secret or that a stranger may have made long. Of a file that is
  public the value may stand in them, `catalog version 7 is not one of [5, 6]`. Any other decoder gives it as a
  `DecodingError` with those words: printed, it has them once.
- A `OneRPCMisfit`, which `read` threw of a JSON that the type holds in a string: that misfit as it is printed, and no
  place of the type itself, `the table: the row's settings: a[0]: expected a string, found a number`. The type may give
  the misfit to `decodingError(at: decoder.codingPath, problemThatMayBeLogged: "\(misfit)")` instead, and its place is
  told too: `the table: rows[1]: the row's settings: a[0]: expected a string, found a number`.
- Any other error, one of a decoder's too: of a `DecodingError` the place and none of its words, which may quote the
  value, and of any other its type alone. For a JSON that the type holds, as in a string, it calls `read` and no
  `JSONDecoder`: the error of one has its place in the inner JSON, which would be told as a place in the outer one with
  the kind of what stands there in that, and for a text that is no JSON it would be told as `a number its field cannot
  hold`.

```swift
/// A story: its text by language, and a tag that is looked up in a Set.
struct Story: Decodable {
  private enum CodingKeys: CodingKey { case tag, text }

  let tag: String
  let text: [String: String]

  init(from decoder: any Decoder) throws {
    let fields = try decoder.container(keyedBy: CodingKeys.self)
    tag = try fields.decode(String.self, forKey: .tag)
    if let why = OneRPCWire.whyCostly(text: tag, nameOfTheWhole: "the tag") {
      throw OneRPCWire.decodingError(
        at: fields.codingPath + [CodingKeys.tag], problemThatMayBeLogged: why.problem)
    }
    text = try fields.decode([String: String].self, forKey: .text)
    guard text["en"] != nil else {
      throw OneRPCWire.decodingError(
        at: decoder.codingPath, problemThatMayBeLogged: "has no text in en")
    }
  }
}
```

This is a server's use of `whyCostly(text:)` and `read`:

```swift
// client: a header's value; settings: a String of the input that holds a JSON
if let why = OneRPCWire.whyCostly(text: client, nameOfTheWhole: "the header client") {
  throw Refused.unreadable(why)  // one case more of the server's own
}
let limit = limits[client] ?? 10
let read: Settings
do throws(OneRPCMisfit) {
  read = try OneRPCWire.read(
    Settings.self, from: Data(settings.utf8), nameOfTheWhole: "the field settings")
} catch {
  throw Refused.unreadable(error)
}
```

`read` with an empty struct as the type says whether a text is a JSON that `read` takes: it refuses what is said above
and what is no JSON, and nothing for its shape. Of what is no JSON it takes two things, for this type as for any: a byte
order mark before the JSON, and a comma after the last field or item.

What `read` does not give has one way: `read` with that empty struct, and then a `JSONDecoder` of the project's own over
the same bytes. It is for a decoder with settings, as for a type of another module whose times are ISO 8601, and for a
caller that is to catch an error of its type's own `init(from:)` by its type. A log takes the type of that decoder's
error alone, as its words may quote what it read. A type of the project's own needs no settings: its `CodingKeys` and
its `init(from:)` say what a key strategy or a date strategy would.

```swift
/// Reads any JSON and looks at no part of it.
struct AnyJSON: Decodable {}

func release(from json: Data) -> Release? {
  do throws(OneRPCMisfit) {
    _ = try OneRPCWire.read(AnyJSON.self, from: json, nameOfTheWhole: "the file release.json")
  } catch {
    log("not read: \(error)")
    return nil
  }
  let decoder = JSONDecoder()
  decoder.dateDecodingStrategy = .iso8601
  do { return try decoder.decode(Release.self, from: json) } catch {
    log("not read: the file release.json, by an error of type \(type(of: error))")
    return nil
  }
}
```

Two kinds of JSON are not for `read`, in either way:

- One that nests deeper than 64 objects and arrays, as a crash report's stack does. The project decodes it by a
  `JSONDecoder` of its own, and holds by itself what `read` holds for it:
  - No field that the outside fills is an integer of 64 bits or more: `Int`, `Int64`, `UInt`, `UInt64`, `Int128`,
    `UInt128`, an enum with such a raw value, or a type that reads one, as a `Duration`, a `Range<Int>` or a struct of
    the schema with an `Int` or a `Date`. Each ends the process at some numbers. An integer of 32 bits or fewer, a
    `Double`, a `Float`, a `Decimal`, a `String` and a `Bool` end it at none.
  - A whole number is read as a `Decimal` and made by `UInt64(decimal.description)` or `Int64(decimal.description)`,
    which is nil for a fraction and for one out of range. A fraction that begins past the 38 or 39 digits a `Decimal`
    holds is dropped. A `Double` made one by `Int(exactly:)` is right below 2^53 in size alone, and gives no error
    above it: `9007199254740993` becomes 9007199254740992. Below it a fraction finer than a `Double` holds is lost too:
    `4503599627370497.5` becomes a whole number.
  - The depth it lets in fits the stack of the thread that decodes, 512 KB where Swift's concurrency runs on Apple's
    systems.
  - The size it lets in is one whose longest key may be combining marks alone: 100 kB of them take seconds.
  - A log takes the type of the error alone, as a `JSONDecoder`'s may quote what it read.
- JSON5, whose keys may be spelled in ways that `read` does not see before it decodes. It is decoded by a `JSONDecoder`
  of the project's own, which then holds all of the above.

### The answer

`oneRPCAnswer` throws nothing: every request gets a `OneRPCAnswer<Refused>`. The server sends its `response`, the status
and body of a `OneRPCResponse`, as they are, and logs its `outcome`, what the response was answered from:

| `outcome` | When | Status | Body |
| --- | --- | --- | --- |
| `.output(method:)` | the handler returned | 200 | the output as JSON, `{}` for a method with no output |
| `.failed(method:_:)` | the handler or the closure threw | the failure's `status`; 500 for one that gives a status with no error body: 200, which is an output's alone, 1xx, 204, 205 or 304, which HTTP gives no body, or a number below 100 or above 599 | the failure's `body` |
| `.unanswered(.noSuchMethod)` | the path is not `/`, `API.pathPrefix` and a method's name letter for letter, whatever its verb | 404 | `Failure.body(of:)` |
| `.unanswered(.wrongVerb)` | a method is sent with any verb but its own, a `HEAD` and an `OPTIONS` too | 405 | `Failure.body(of:)` |
| `.unanswered(.unreadableInput)` | the body is not the method's input, or for a method with no input no JSON object; or it has a known value with more than 30 combining marks in a row, or `OneRPCWire.read` refuses it before it decodes it ([Texts a stranger sent](#texts-a-stranger-sent)) | 400 | `Failure.body(of:)` |
| `.unanswered(.unwritableOutput)` | the output is one JSON cannot hold: a `Double` that is no number, or a time outside the years -9999 to 9999; or it nests too deep | 500 | `Failure.body(of:)` |

- A method's path is `API.PutNote.path`, `v1/PutNote`, for a server that treats one method apart before it reads the
  body (a larger bound, a compressed body): it compares the bytes of the request's path,
  `path.utf8.elementsEqual(("/" + API.PutNote.path).utf8)`, or asks `whyCostly(text:)` of it first
  ([Texts a stranger sent](#texts-a-stranger-sent)).
- An output's keys are sorted and `/` is written as it is, the same bytes each time.
- `allowedVerb` is what the server sends as the `Allow` header of a 405, and nil for every other answer.
- The `why` of `.unreadableInput` and `.unwritableOutput` is a `OneRPCMisfit`.
- An error body JSON cannot hold, or that nests too deep, is answered 500 with `{}`, under the outcome it was the body
  of, and `unwritableErrorBody` is its `OneRPCMisfit`, nil for every other answer.

## Why a body does not fit

A `OneRPCMisfit` says why a body does not fit the schema, to the server and to the app, in parts that quote no value of
the body. Of a JSON that a type of the project's own reads, a value may stand in the words that the type vouches for.
Printed, it is the name of the whole, the place and the problem, `the body: note.title: expected a string, found a
number`, or where there is no place the name and the problem, `the body: expected an object, found an array`.

- `place` is the field by the body's JSON keys, an index in brackets, `note.marks[1]`, so a server whose error body
  names the field fills it with `why.place`. In Swift the key of a dictionary, which a type of the project's own may
  hold, stands there as the sender wrote it, `the file: text.912345678: expected a string, found a number`: it is no
  value, but it is a text of the sender's, and a log that takes the misfit takes it. Kotlin tells no more than the field
  that holds the `Map`, and TypeScript reads no such type. `place` is nil for a fault of the body itself, for an error
  that is told by its type alone, for a key with too many combining marks, for a number whose place is not found, for a
  body that nests too deep, ends too early, has too long a number with an exponent or a string with half of a character,
  and of a text that `whyCostly(text:)` was asked. It is nil too in Swift where a type of the project's own threw a
  `OneRPCMisfit` from its `init(from:)` or `encode(to:)`, as of a JSON that it holds in a string: at which field that
  type stands, as `rows[1]`, is not told. So it is in Kotlin where a serializer of the app's own threw a
  `OneRPCUnreadableJson`.
- `problem` is what is wrong there: `missing`, or what goes there and the kind of what was found, never its value. What
  goes there is named by its range too, `expected a whole number from -2^63 to 2^63 - 1, found a string`; a number that
  does not fit what goes there, as a fraction for an `Int` or one that is no time, is `found another number`, but for a
  `Float16` of a type of the project's own: a number too large for it that a `Float` holds, as `1000000`, is `a value
  the field cannot hold`. A body of no bytes is `empty, where a JSON object goes`, one that nests too deep `nested
  deeper than 64`, and one that ends with an object, an array or a string still open `not JSON: it ends too early`. Of a
  value that a type of the project's own refuses with `decodingError(at:problemThatMayBeLogged:)` it is the words that
  the type gave. Swift alone says `the body: a key with more than 30 combining marks in a row`, `the body: a number with
  an exponent and more than 100 characters`, and of a known value, at its place, `the body: provider: more than 30
  combining marks in a row`. Of the misfit that a type of the project's own threw, in Swift and in Kotlin, it is that
  one as it is printed, with the name of its own whole: `the table: the row's settings: a[0]: expected a string, found a
  number`, or `the table: the row's settings: nested deeper than 64`.
- `nameOfTheWhole` is what the place is a field of: `the body` in a misfit of a call or of `oneRPCAnswer`, and what the
  caller of Swift's `whyCostly(text:)`, `read` or `json(of:nameOfTheWhole:)` or of Kotlin's `oneRPCRead` gave for a
  header's value, a document or what the app stored; of a document's `json()` it is `the document Catalog`. The misfit
  is printed with it, so words put before a misfit do not say it once more: `not read: the file catalog.json: not JSON`.

A body that is no JSON, and does not end too early, is `the body: not JSON` in Swift. The texts are the same on Linux
and the Mac.

Foundation's decoder does not say where a number stands that its field cannot hold, a fraction for an `Int`, a number
past `Int64` or `1e400` for a `Double`. So Swift reads such a body once more to find it, and tells it as any other
field, `the body: note.words: expected a whole number from -2^63 to 2^63 - 1, found another number`; of two such numbers
in one dictionary it tells either. It says the same of a number that would fit in a spelling that Foundation refuses,
`0e1` for a `Double` or `9223372036854775807.0` for an `Int`. Of a type of the schema the place is always told. Of a
type of the project's own the second reading may not come to the number. Then no place is told, `the file: a number its
field cannot hold`, or that of another number that does not fit, which it came to instead:

- where an `init(from:)` reads otherwise the second time than the first
- where one decodes a JSON that it holds, as in a string, by a `JSONDecoder` of its own
- where a dictionary holds such a number beside a value of another kind, `{"a":1.5,"b":"x"}` as `[String: Int]`:
  Foundation takes the keys in an order that may be another in each reading, so the second may meet the other fault
  first

Kotlin and TypeScript say the same words, but for these. A body that is not JSON for another reason than an early end is
`not JSON of what goes there` in Kotlin and `not JSON` in TypeScript as in Swift. Kotlin's place there is the last field
of the type that its decoder reached, where there is one, and need not be the one at fault: of `{"a":"b","x":tok"}`,
read as a class that has `a` and no `x`, it is `a`. Kotlin's decoder reads a word with no quotes as a value, and tells
one as `found something that is no JSON`, or as `a value the field cannot hold` where no kind can be told. Where a
string, an array or an object goes, or a number or a boolean of a class the app wrote itself, Kotlin tells a value of
another kind as `a value the field cannot hold` if its key, or one above it, is written twice; what stands where a
number, a boolean or a time of the schema goes is told as of a key written once. In TypeScript a whole number is `a
whole number from -(2^53 - 1) to 2^53 - 1, which is all a number here holds`. A string with half of a character is told
with its place, `the body: name: a string with half of a character`, where Swift says `the body: a string with half of a
character`. Of a number to write that JSON cannot hold, in a `[Double]`, Kotlin and TypeScript give the place of the
item, `heights[1]`, and Swift that of the list, `heights`, as Foundation's encoder does. Of a value to write that is of
another kind than goes there TypeScript says what it says of one it reads, but `a number JSON can hold` where a `Double`
goes and `a Date` where a time goes, `the note: due: expected a Date, found a number`. It says `found no value` for
`undefined`, `found a bigint` or the like by the value's `typeof`, and `an item never set` for a hole in an array. A
text to read that is no string, as untyped code may give one and a `send` an answer's body, is told so too: `the body:
expected a string, found no value`. An enum of structs whose `kind` is none of its cases is `expected an object with one
of the kinds (google, apple), found none of them`. TypeScript's `why` is one text, the name of the whole, the place and
the problem.

## The generated files

- The Swift types are public, `Codable`, `Hashable` and `Sendable`, with a public memberwise init that takes each field,
  an optional one (`T?`) defaulting to nil.
- The Swift files compile in a target with warnings as errors, strict memory safety, a library's
  `.treatWarning("ExplicitSendable", as: .error)` and the upcoming features `ExistentialAny`, `MemberImportVisibility`
  and `InternalImportsByDefault`, and in a target with none of them.
- Every declaration of the Kotlin file writes its visibility, `public` or, for a library's own use, `internal`, so an
  Android library module built with `explicitApi()` takes it, and an app module with extra warnings as errors does too.
- What the TypeScript file compiles with is under [TypeScript](#typescript).
