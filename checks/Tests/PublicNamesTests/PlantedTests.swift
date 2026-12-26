import Foundation
import Testing

@testable import public_names

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path

/// What is said of the file from last to now, each read by its language's own tool.
private func refusals(_ file: String, last: String, now: String) async throws -> [String] {
  let files = FileManager.default
  let folder = files.temporaryDirectory.appending(path: "public-names-\(UUID().uuidString)")
  defer { try? files.removeItem(at: folder) }
  for (name, text) in [("last", last), ("now", now)] {
    let one = folder.appending(path: "\(name)/\(file)")
    try files.createDirectory(
      at: one.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: one, atomically: true, encoding: .utf8)
  }
  return try await public_names.refusals(
    of: [[file]], last: folder.appending(path: "last").path,
    now: folder.appending(path: "now").path, version: "v1.2.0", root: root)
}

private func start(_ file: String, _ name: String, _ text: String, called: String = "") -> String {
  "\(file): v1.2.0 has \(name), written \(text)\(called), and now it is neither there as it was nor declared as gone with what to write in its place, so a project that moves up is told only that it does not compile."
}

private let displaced =
  " What stands there now under its name leaves no place for such a declaration: keep what was there, and give the new one a name of its own"

private let untold = " No declaration can say that of it: keep it as it was"

private let swiftWords = #"@available(*, unavailable, message: "write <the new call>")"#
private let kotlinWords =
  #"@kotlin.Deprecated("write <the new call>", level = kotlin.DeprecationLevel.ERROR)"#

/// What one of the two alone has, so that a failure prints no more than that.
private func differences(_ refused: [String], _ wanted: Set<String>) -> [String] {
  Set(refused).symmetricDifference(wanted).sorted().map {
    (wanted.contains($0) ? "not refused: " : "refused: ") + $0
  }
}

@Test func aNameOfTheSwiftFileThatIsGoneWithNoWordIsRefused() async throws {
  let file = "Sources/M/API.generated.swift"
  let refused = try await refusals(
    file,
    last: """
      public enum API {
        public enum Word { case one, two(String), three }
        public static func gone(_ a: Int) -> Int { a }
        public static func over(_ a: Int) {}
        public static func over(_ a: String) {}
        public static func told(_ a: Int) {}
        public static func told(_ a: String) {}
        public static func grown(_ a: Int) {}
        public static func defaulted(_ a: Int) {}
        public static func narrowed(a: Int = 1) {}
        public static func another() -> Int { 1 }
        @available(*, unavailable, message: "write x") public static func goneBefore() {}
        public static var value: Int { 1 }
        @available(*, deprecated, message: "write x") public static func old() {}
        public static func split(a: Int = 1) {}
        public static func wordless() {}
        public static func inserted(b: Int) {}
        public static func insertedUnnamed(_ b: Int) {}
        public static let constant = 1
        public static var settable: Int { get { 1 } set {} }
        public static var getter: Int { 1 }
      }
      public protocol Transport { func send(_ a: Int) }
      public struct Renamed { public func member() {} }
      public struct Lost { public func member() {} }
      public struct Held: Equatable { public init() {} }
      public struct HeldTold: Equatable { public init() {} }
      public struct HeldBefore {}
      @available(*, unavailable, message: "write x") extension HeldBefore: Equatable {}
      """,
    now: """
      public enum API {
        public enum Word { case one
          @available(*, unavailable, message: "write one") case three }
        public static func over(_ a: String) {}
        @available(
          *, unavailable, message: "write told(a) with a string")
        public static func told(_ a: Int) {}
        public static func grown(_ a: Int, _ b: Int) {}
        public static func defaulted(_ b: Int, c: Int = 1) {}
        public static func narrowed(a: Int) {}
        public static func another() -> String { "" }
        @available(*, unavailable, message: "write x") public static var value: Int { 1 }
        public static func split(a: Int) {}
        @available(*, unavailable, message: "write split(a: 1)") public static func split() {}
        @available(*, unavailable) public static func wordless() {}
        public static func inserted(a: Int = 1, b: Int) {}
        public static func insertedUnnamed(_ a: String = "", _ b: Int) {}
        public static var constant: Int { 1 }
        public static let settable = 1
        public static var getter: Int { get { 1 } set {} }
      }
      public protocol Transport {}
      public struct New {}
      @available(*, unavailable, renamed: "New") public typealias Renamed = New
      public struct Held { public init() {} }
      public struct HeldTold { public init() {} }
      @available(*, unavailable, message: "write x") extension HeldTold: Equatable {
        public static func == (a: HeldTold, b: HeldTold) -> Bool { fatalError("unavailable") }
      }
      public struct HeldBefore {}
      """)
  func telling(_ declaration: String) -> String {
    " Have it take its calls again, or write in Sources/Runtime/, or where a writer writes it, Sources/OneRPC/Swift.swift or Server.swift:\n@available(*, unavailable, message: \"write <the new call>\")\n\(declaration)"
  }
  func function(_ name: String, _ text: String) -> String {
    start(file, "API.\(name)", text) + telling("public \(text) { fatalError(\"unavailable\") }")
  }
  let wanted: Set<String> = [
    start(file, "API.Word.two", "case two(String)") + telling("case two(String)"),
    start(file, "Held.: Swift.Equatable", "extension Held: Swift.Equatable")
      + telling("extension Held: Swift.Equatable {}"),
    function("gone", "static func gone(_ a: Int) -> Int"),
    function("over", "static func over(_ a: Int)"),
    function("told", "static func told(_ a: String)"),
    function("grown", "static func grown(_ a: Int)"),
    start(
      file, "API.narrowed", "static func narrowed(a: Int = 1)",
      called: ", called as static func narrowed()")
      + telling("public static func narrowed() { fatalError(\"unavailable\") }"),
    function("wordless", "static func wordless()"),
    function("insertedUnnamed", "static func insertedUnnamed(_ b: Int)"),
    start(file, "API.settable", "static var settable: Int { get set }") + displaced,
    start(file, "Transport.send", "func send(_ a: Int)")
      + " Have it take its calls again, or write in Sources/Runtime/, or where a writer writes it, Sources/OneRPC/Swift.swift or Server.swift:\nextension Transport {\n  \(swiftWords)\n  public func send(_ a: Int) { fatalError(\"unavailable\") }\n}",
    function("another", "static func another() -> Int"),
    function("old", "static func old()"),
    start(file, "Lost", "struct Lost") + telling("public struct Lost {}"),
  ]
  #expect(differences(refused, wanted) == [])
}

/// Each test that gives a Kotlin file stands here, one after another: Gradle reads it, and does not keep two runs apart that
/// are in integration/kotlin at once. Where build/ there does not hold the source set publicNames yet, both compile it into
/// one folder, by one daemon of Kotlin's, and one or both may end badly.
@Suite(.serialized) struct NamesThatGradleReads {
  @Test func aNameOfTheKotlinFileThatIsGoneWithNoWordIsRefused() async throws {
    let file = "Api.generated.kt"
    let refused = try await refusals(
      file,
      last: """
        package m
        enum class Word { ONE, TWO, THREE }
        fun gone(a: Int): Int = a
        fun over(a: Int) {}
        fun over(a: String) {}
        fun told(a: Int) {}
        fun told(a: String) {}
        fun grown(a: Int) {}
        fun defaulted(a: Int) {}
        fun narrowed(a: Int = 1) {}
        fun named(first: Int) {}
        @Deprecated("write x", level = DeprecationLevel.ERROR) fun goneBefore() {}
        @Deprecated("write x") fun old() {}
        fun hidden() {}
        class Renamed { fun member() {} }
        class Lost { fun member() {} }
        class Kept : Exception()
        typealias Alias = Kept
        fun interface Transport { fun send(a: Int) }
        fun inserted(b: Int) {}
        fun aliased(error: Exception, a: Int) {}
        fun split(a: Int = 1) {}
        fun another(): Int = 1
        val constant = 1
        var settable = 1
        """,
      now: """
        package m
        enum class Word { ONE, @Deprecated("write ONE", level = DeprecationLevel.ERROR) THREE }
        fun over(a: String) {}
        @Deprecated("write told(a) with a string", level = DeprecationLevel.ERROR) fun told(a: Int) {}
        fun grown(a: Int, b: Int) {}
        fun defaulted(a: Int, b: Int = 1) {}
        fun narrowed(a: Int) {}
        fun named(second: Int) {}
        @Deprecated("write x", level = DeprecationLevel.HIDDEN) fun hidden() {}
        class New
        @Deprecated("write New", ReplaceWith("New"), DeprecationLevel.ERROR) typealias Renamed = New
        class Kept
        interface Transport { fun send(a: Int) }
        fun inserted(a: Int = 1, b: Int) {}
        @Deprecated("write a", level = DeprecationLevel.ERROR) fun aliased(error: Exception, a: Int, b: Int = 1) {}
        fun split(a: Int) {}
        @Deprecated("write split(1)", level = DeprecationLevel.ERROR) fun split() {}
        fun another(): String = ""
        var constant = 1
        val settable = 1
        """)
    func telling(_ declaration: String) -> String {
      " Have it take its calls again, or write in integration/kotlin/src/runtime/kotlin/app/api/Runtime.kt, or where the writer writes it, Sources/OneRPC/Kotlin.swift:\n@kotlin.Deprecated(\"write <the new call>\", level = kotlin.DeprecationLevel.ERROR)\n\(declaration)"
    }
    func top(_ name: String, _ text: String) -> String {
      start(file, name, text) + telling("public \(text) = error(\"no call of it compiles\")")
    }
    let wanted: Set<String> = [
      start(file, "Word.TWO", "TWO") + telling("TWO"),
      top("gone", "fun gone(a: kotlin.Int): kotlin.Int"),
      top("over", "fun over(a: kotlin.Int): kotlin.Unit"),
      top("told", "fun told(a: kotlin.String): kotlin.Unit"),
      top("grown", "fun grown(a: kotlin.Int): kotlin.Unit"),
      start(
        file, "narrowed", "fun narrowed(a: kotlin.Int = …): kotlin.Unit",
        called: ", called as fun narrowed(): kotlin.Unit")
        + telling("public fun narrowed(): kotlin.Unit = error(\"no call of it compiles\")"),
      top("named", "fun named(first: kotlin.Int): kotlin.Unit"),
      top("old", "fun old(): kotlin.Unit"),
      top("hidden", "fun hidden(): kotlin.Unit"),
      top("inserted", "fun inserted(b: kotlin.Int): kotlin.Unit"),
      start(file, "another", "fun another(): kotlin.Int") + displaced,
      start(file, "settable", "var settable: kotlin.Int") + displaced,
      start(file, "Lost", "class Lost") + telling("public class Lost"),
      start(
        file, "Kept.: kotlin.Exception",
        ": kotlin.Exception") + untold,
      start(file, "Transport.: fun", ": fun") + untold,
      start(file, "Alias", "typealias Alias = m.Kept") + telling("public typealias Alias = m.Kept"),
    ]
    #expect(differences(refused, wanted) == [])
  }

  /// Each refusal's own text, written where it says, is what the next run asks for.
  @Test(arguments: [
    (
      "Sources/M/API.generated.swift", "public struct Kept {}\n",
      "public func gone(_ a: Int, b: String = \"\") -> Int { a }\npublic struct Lost { public let a = 1 }\npublic let value = 1\npublic struct Held: Equatable {}\n",
      "public struct Held {}\n"
    ),
    (
      "Api.generated.kt", "package m\nclass Kept\n",
      "suspend fun gone(a: Int): Int = a\nclass Lost { val a = 1 }\nval value = 1\n", ""
    ),
    (
      "src/API.generated.ts", "export type Kept = 1;\n",
      "export function gone(a: number, b?: string): number { return a; }\nexport class Lost { a = 1; }\nexport interface Shape { a: 1; }\n",
      ""
    ),
  ])
  func whatARefusalGivesToWriteIsTaken(file: String, head: String, last: String, now: String)
    async throws
  {
    let refused = try await refusals(file, last: head + last, now: head + now)
    #expect(refused.count >= 3)
    let given = refused.map { refusal in
      refusal[(refusal.firstIndex(of: "\n") ?? refusal.startIndex)...]
    }
    #expect(try await refusals(file, last: head + last, now: head + now + given.joined()) == [])
  }
}

@Test func aNameOfTheTypeScriptFileThatIsGoneWithNoWordIsRefused() async throws {
  let file = "src/API.generated.ts"
  let refused = try await refusals(
    file,
    last: """
      export const Word = { one: "one", two: "two", three: "three" } as const;
      export type Word = "one" | "two";
      export function gone(a: number): number { return a; }
      export declare function over(a: number): void;
      export declare function over(a: string): void;
      export declare function told(a: number): void;
      export declare function told(a: string): void;
      export function grown(a: number): void {}
      export function defaulted(a: number): void {}
      export function narrowed(a?: number): void {}
      export function renamedParameter(first: number): void {}
      export declare function goneBefore(this: "write x"): never;
      export class Renamed { member(): void {} constructor(a: number) {} }
      export class Lost { member(): void {} }
      export class HalfTold { member(): void {} constructor(a: number) {} }
      export class Kept { get read(): number { return 1; } member(a: number): void {} static made(): void {} }
      export interface Shape { readonly kept: number; readonly lost: number; readonly list: readonly (number | undefined)[]; set: number; readonly unset: number; }
      export interface Written { readonly a: number; }
      export class Statics { static made(): void {} constructor(a: number) {} }
      export declare function toldOver(a: number): void;
      export declare function toldOver(a: string): void;
      export function inserted(b: number): void {}
      export namespace Method { export interface Input { readonly a: number; } }
      """,
    now: """
      export const Word: { readonly one: "one"; readonly three: new (renamed: "write one") => never } = { one: "one", three: undefined as never };
      export type Word = "one";
      export declare function over(a: string): void;
      export declare function told(this: "write told(a) with a string", a: number): never;
      export declare function told(a: boolean): void;
      export function grown(a: number, b: number): void {}
      export function defaulted(a: number, b?: number): void {}
      export function narrowed(a: number): void {}
      export function renamedParameter(second: number): void {}
      export declare const Renamed: readonly ["write New"];
      export type Renamed = "write New";
      export declare const HalfTold: readonly ["write New"];
      export class Kept { readonly read: number = 1; member(renamed: "write read"): new (renamed: "write read") => never { throw new Error(renamed); } }
      export interface Shape { readonly kept: number; readonly list?: readonly (number | undefined)[]; readonly set: number; unset: number; }
      export type Written = { readonly a: number };
      export class Statics { made(): void {} constructor(a: number, b: number) {} }
      export declare function toldOver(a: number): void;
      export declare function toldOver(this: "write toldOver(a) with a number", a: string): never;
      export function inserted(a: number | undefined, b: number): void {}
      """)
  func telling(_ declaration: String) -> String {
    " Have it take its calls again, or write in integration/typescript/src/Runtime.ts, or where the writer writes it, Sources/OneRPC/TypeScript.swift:\n\(declaration)"
  }
  func function(_ name: String, _ parameters: String, _ result: String = "void") -> String {
    start(file, name, "function \(name)(\(parameters)): \(result)")
      + telling(
        "export declare function \(name)(this: \"write <the new call>\", \(parameters)): new (renamed: \"write <the new call>\") => never;"
      )
  }
  let over = { (name: String, parameters: String) in
    start(file, name, "function \(name)(\(parameters)): void") + displaced
  }
  let wanted: Set<String> = [
    start(file, "Word.two", #"readonly two: "two""#)
      + telling(#"readonly two: new (renamed: "write <the new name>") => never;"#),
    start(file, "type Word", #"type Word = "one" | "two""#) + displaced,
    function("gone", "a: number", "number"),
    over("over", "a: number"),
    over("told", "a: number"),
    over("told", "a: string"),
    over("toldOver", "a: string"),
    over("grown", "a: number"),
    over("inserted", "b: number"),
    start(
      file, "narrowed", "function narrowed(a?: number): void",
      called: ", called as function narrowed(): void") + displaced,
    start(file, "Lost", "class Lost")
      + telling(#"export declare const Lost: readonly ["write <the new name>"];"#),
    start(file, "type Lost", "type Lost") + telling(#"export type Lost = "write <the new name>";"#),
    start(file, "type HalfTold", "type HalfTold")
      + telling(#"export type HalfTold = "write <the new name>";"#),
    start(file, "Kept.made", "static made(): void")
      + telling(
        #"static made(this: "write <the new call>"): new (renamed: "write <the new call>") => never { throw new Error("no call of it compiles"); }"#
      ),
    start(file, "Statics.made", "static made(): void") + displaced,
    start(file, "Statics.constructor", "constructor(a: number)") + displaced,
    start(file, "type Shape.lost", "readonly lost: number")
      + telling(#"readonly lost: new (renamed: "write <the new name>") => never;"#),
    start(file, "type Shape.list", "readonly list: readonly (number | undefined)[]") + displaced,
    start(file, "type Shape.set", "set: number") + displaced,
    start(file, "namespace Method", "namespace Method") + untold,
  ]
  #expect(differences(refused, wanted) == [])
}

/// Why no overload of TypeScript's is told of beside a live one: should tsc print the words one day, tellsBesideALiveOne
/// may be true of it.
@Test func tscPrintsTheWordsOfANameThatIsGoneAndNotThoseOfAnOverload() async throws {
  let alone = #"export declare function gone(this: "write W", a: number): never;"#
  let refused = await #expect(throws: (any Error).self) {
    try await refusals("a.ts", last: "\(alone)\ngone(1);\n", now: "export {};\n")
  }
  #expect("\(refused.map { "\($0)" } ?? "")".contains("of type '\"write W\"'"))
  for overloads in [
    [alone, "export declare function gone(a: string): void;"],
    ["export declare function gone(a: string): void;", alone],
  ] {
    let text = overloads.joined(separator: "\n") + "\ngone(1);\n"
    let refused = await #expect(throws: (any Error).self) {
      try await refusals("a.ts", last: text, now: "export {};\n")
    }
    #expect("\(refused.map { "\($0)" } ?? "")".contains("of type 'string'"))
    #expect(!"\(refused.map { "\($0)" } ?? "")".contains("write W"))
  }
}

@Test func aNameThatSeveralFilesLostIsOneRefusal() async throws {
  let files = ["A/API.generated.swift", "B/API.generated.swift"]
  let folder = FileManager.default.temporaryDirectory
    .appending(path: "public-names-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: folder) }
  for (name, text) in [("last", "public struct Lost {}\n"), ("now", "\n")] {
    for file in files {
      let one = folder.appending(path: "\(name)/\(file)")
      try FileManager.default.createDirectory(
        at: one.deletingLastPathComponent(), withIntermediateDirectories: true)
      try text.write(to: one, atomically: true, encoding: .utf8)
    }
  }
  let refused = try await public_names.refusals(
    of: files.map { [$0] }, last: folder.appending(path: "last").path,
    now: folder.appending(path: "now").path, version: "v1.2.0", root: root)
  #expect(refused.map { $0.prefix(while: { $0 != ":" }) } == ["\(files[0]), \(files[1])"])
}

/// A shape that is gone, what the refusal gives to write for it, code that uses it, each line of which tsc is to answer
/// with the words, and declarations whose words tsc does not print there, or that refuse code which stays right.
struct GoneShape: CustomTestStringConvertible, Sendable {
  let had: String
  let given: String
  let uses: [String]
  /// Lines that tsc refuses with other words than those of the declaration.
  var refusedWithNoWords: [String] = []
  /// Lines that do not use what is gone, and compile as they did.
  var stillRight: [String] = []
  let untelling: [String]
  var testDescription: String { had }
}

private let goneShapes = [
  GoneShape(
    had: "export interface Gone<T> { readonly a: T; }",
    given: #"export type Gone<_T = never> = "write <the new name>";"#,
    uses: ["export const a = (gone: Gone<number>): number => gone.a;"],
    stillRight: ["export const b = (gone: Gone<number>): void => { console.log(gone); };"],
    untelling: [
      #"export type Gone = "write W";"#, #"export type Gone<_T, _U> = "write W";"#,
      #"export type Gone<_T extends string = never> = "write W";"#,
    ]),
  GoneShape(
    had: "export interface Gone<K extends string, V = number> { readonly a: V; readonly k: K; }",
    given: #"export type Gone<_K = never, _V = never> = "write <the new name>";"#,
    uses: [
      #"export const a = (gone: Gone<"a">): number => gone.a;"#,
      #"export const b = (gone: Gone<"a", string>): string => gone.a;"#,
    ],
    untelling: [
      #"export type Gone<_K> = "write W";"#, #"export type Gone<_K, _V> = "write W";"#,
    ]),
  GoneShape(
    had: "export type Gone<T> = (a: T, b?: string) => Promise<T>;",
    given:
      #"export type Gone<T = never> = "write <the new name>" & ((this: "write <the new name>", a: T, b?: string) => new (renamed: "write <the new name>") => never);"#,
    uses: [
      "export const a = (gone: Gone<number>): unknown => gone(1);",
      #"export const b = (gone: Gone<number>): unknown => gone(1, "b");"#,
      "export const c: Gone<number> = async (a) => a;",
      "export const d = (gone: Gone<number>): ((a: number) => Promise<number>) => gone;",
      "class Client { constructor(readonly send: (a: number) => Promise<number>) {} } export const e = (gone: Gone<number>): Client => new Client(gone);",
    ],
    untelling: [
      #"export type Gone<_T = never> = "write W";"#,
      #"export type Gone<_T = never> = "write W" & ((this: "write W") => new (renamed: "write W") => never);"#,
      #"export type Gone<T = never> = "write W" & ((this: "write W", a: T, b?: string) => unknown);"#,
      #"export type Gone<T = never> = "write W" & ((this: "write W", a: T, b?: string) => never);"#,
      #"export type Gone<T = never> = "write W" & ((this: "write W", a: T, b?: string) => "write W");"#,
      #"export type Gone<_T = never> = new (renamed: "write W") => never;"#,
    ]),
  GoneShape(
    had: "export type Gone = () => readonly string[];",
    given:
      #"export type Gone = "write <the new name>" & ((this: "write <the new name>") => new (renamed: "write <the new name>") => never);"#,
    uses: ["export const a = (gone: Gone): (() => readonly string[]) => gone;"],
    untelling: [
      #"export type Gone = "write W" & ((this: "write W") => readonly ["write W"]);"#
    ]),
  GoneShape(
    had: "export type Gone<K, V extends K> = (v: V) => void;",
    given:
      #"export type Gone<K = never, V extends K = never> = "write <the new name>" & ((this: "write <the new name>", v: V) => new (renamed: "write <the new name>") => never);"#,
    uses: [
      #"export const a = (gone: Gone<string, "a">): void => gone("a");"#,
      #"export const b: Gone<string, "a"> = (v) => { console.log(v); };"#,
    ],
    stillRight: [
      "export const c = (gone: Gone<number, 1>): void => { console.log(gone); };"
    ],
    untelling: [
      #"export type Gone<K = never, V extends string = never> = "write W" & ((this: "write W", v: V | K) => new (renamed: "write W") => never);"#
    ]),
  GoneShape(
    had: "export type Gone<A, B extends A, C extends readonly B[], D> = (c: C) => D | string;",
    given:
      #"export type Gone<A = never, B extends A = never, C extends readonly B[] = never, _D = never> = "write <the new name>" & ((this: "write <the new name>", c: C) => new (renamed: "write <the new name>") => never);"#,
    uses: [
      #"export const a = (gone: Gone<string, "a", "a"[], number>): string | number => gone(["a"]);"#
    ],
    untelling: [#"export type Gone<_A = never, _B = never, _C = never, _D = never> = "write W";"#]),
  GoneShape(
    had: "export class Gone<T> { constructor(readonly a: T) {} }",
    given: #"export declare const Gone: readonly ["write <the new name>"];"#
      + "\n" + #"export type Gone<_T = never> = "write <the new name>";"#,
    uses: [
      "export const a = new Gone<number>(1);", "export const b = new Gone(1);",
      "export const c = (gone: Gone<number>): number => gone.a;",
    ],
    untelling: [
      #"export declare const Gone: new (renamed: "write W") => never; export type Gone<_T = never> = "write W";"#,
      #"export declare const Gone: "write W"; export type Gone<_T = never> = "write W";"#,
      #"export declare const Gone: readonly ["write W"]; export type Gone = "write W";"#,
    ]),
  GoneShape(
    had: "export class Gone { constructor(readonly a: number, readonly b: string) {} }",
    given: #"export declare const Gone: readonly ["write <the new name>"];"#
      + "\n" + #"export type Gone = "write <the new name>";"#,
    uses: [#"export const a = new Gone(1, "b");"#],
    untelling: [
      #"export declare const Gone: new (renamed: "write W") => never; export type Gone = "write W";"#
    ]),
  GoneShape(
    had: "export class Gone { a = 1; }",
    given: #"export declare const Gone: readonly ["write <the new name>"];"#
      + "\n" + #"export type Gone = "write <the new name>";"#,
    uses: ["export const a = new Gone();"],
    untelling: [
      #"export declare const Gone: new (renamed: "write W") => never; export type Gone = "write W";"#
    ]),
  GoneShape(
    had: "export class Gone { static made(): void {} constructor(readonly a: number) {} }",
    given: #"export declare const Gone: readonly ["write <the new name>"];"#
      + "\n" + #"export type Gone = "write <the new name>";"#,
    uses: [
      "export const a = new Gone(1);", "export const b = new Gone();",
      "export class Below extends Gone {}",
      "export class Calling extends Gone { constructor() { super(1); } }",
      "export const c = (): void => Gone.made();",
      "export const d: new (a: number) => object = Gone;",
      "export const e = ((made: new (a: number) => object): object => new made(1))(Gone);",
      "export const f = (gone: Gone): number => gone.a;",
    ],
    refusedWithNoWords: ["export const g = (one: object): boolean => one instanceof Gone;"],
    untelling: [
      #"export declare const Gone: new (renamed: "write W") => never; export type Gone = "write W";"#,
      #"export declare const Gone: "write W"; export type Gone = "write W";"#,
    ]),
  GoneShape(
    had: "export function gone<T extends string>(a: T, b?: number): T { return b === 1 ? a : a; }",
    given:
      #"export declare function gone<T extends string>(this: "write <the new call>", a: T, b?: number): new (renamed: "write <the new call>") => never;"#,
    uses: [
      #"export const a = gone<"a">("a");"#, #"export const b = (): string => gone("a", 1);"#,
      #"export const c: (a: "a") => "a" = gone;"#,
    ],
    untelling: [
      #"export declare function gone(this: "write W", a: string, b?: number): never;"#,
      #"export declare function gone<T extends string>(this: "write W", a: T): never;"#,
      #"export declare function gone<T extends string>(this: "write W"): never;"#,
      #"export declare const gone: "write W";"#,
      #"export declare function gone<T extends string>(this: "write W", a: T, b?: number): never;"#,
    ]),
  GoneShape(
    had: "export const gone = (a: number): number => a;",
    given: #"export declare const gone: new (renamed: "write <the new name>") => never;"#,
    uses: ["export const a = gone(1);"],
    untelling: [#"export declare const gone: "write W";"#]),
]

/// The same of what stands in a type or a class that is still there.
private let goneMembers = [
  GoneShape(
    had:
      "export interface Has { readonly gone: (text: string, nameOfTheWhole: string) => number; }",
    given: #"readonly gone: new (renamed: "write <the new name>") => never;"#,
    uses: [
      #"export const a = (has: Has): number => has.gone("a", "b");"#,
      #"export const b = (has: Has): number[] => ["a"].map(has.gone);"#,
    ],
    untelling: [
      #"readonly gone: "write W";"#,
      #"readonly gone: (this: "write W", text: string) => never;"#,
    ]),
  GoneShape(
    had: "export type Send = (a: number) => string; export interface Has { gone?: Send; }",
    given: #"gone?: new (renamed: "write <the new name>") => never;"#,
    uses: [
      "export const a = (has: Has): string | undefined => has.gone?.(1);",
      #"export const b = (has: Has): void => { has.gone = () => "a"; };"#,
      #"export const c: Has = { gone: () => "a" };"#,
      "export const d = (has: Has): Send | undefined => has.gone;",
    ],
    stillRight: ["export const e: Has = {};"],
    untelling: [
      #"gone?: "write W";"#, #"gone: new (renamed: "write W") => never;"#,
      #"gone: "write W";"#, #"readonly gone: new (renamed: "write W") => never;"#,
    ]),
  GoneShape(
    had: "export interface Has { readonly gone?: Date; }",
    given: #"readonly gone?: new (renamed: "write <the new name>") => never;"#,
    uses: [
      "export const a = (has: Has): number | undefined => has.gone?.getTime();",
      "export const b = (has: Has): Date | undefined => has.gone;",
      "export const c: Has = { gone: new Date() };",
      "export const e = (has: Has): Date => has.gone ?? new Date();",
      "export const f = (has: Has): Date => has.gone!;",
    ],
    stillRight: ["export const d: Has = {};"],
    untelling: [
      #"readonly gone: new (renamed: "write W") => never;"#, #"readonly gone?: "write W";"#,
    ]),
  GoneShape(
    had: "export interface Has { gone: number; }",
    given: #"gone: new (renamed: "write <the new name>") => never;"#,
    uses: [
      "export const a = (has: Has): string => has.gone.toFixed();",
      "export const c = (has: Has): number => has.gone;",
      "export const d = (has: Has): boolean => has.gone > 1;",
      "export const b = (has: Has): void => { has.gone = 1; };",
    ],
    untelling: [#"gone: "write W";"#, #"readonly gone: new (renamed: "write W") => never;"#]),
  GoneShape(
    had: "export interface Has { readonly gone: string; }",
    given: #"readonly gone: new (renamed: "write <the new name>") => never;"#,
    uses: [
      "export const a = (has: Has): string => has.gone;",
      "export const b = (has: Has): string => has.gone.toUpperCase();",
    ],
    untelling: [#"readonly gone: "write W";"#]),
  GoneShape(
    had: "export interface Has { readonly gone: readonly string[]; }",
    given: #"readonly gone: new (renamed: "write <the new name>") => never;"#,
    uses: [
      "export const a = (has: Has): readonly string[] => has.gone;",
      "export const b = (has: Has): number[] => has.gone.map((one) => one.length);",
      "export const c = (has: Has): void => { for (const one of has.gone) console.log(one); };",
    ],
    untelling: [#"readonly gone: "write W";"#, #"readonly gone: readonly ["write W"];"#]),
  GoneShape(
    had: "export class Has { gone?: number; }",
    given: #"declare gone?: new (renamed: "write <the new name>") => never;"#,
    uses: [
      "export const a = (has: Has): string | undefined => has.gone?.toFixed();",
      "export const b = (has: Has): void => { has.gone = 1; };",
      "export const c: Has = { gone: 1 };",
    ],
    stillRight: ["export const d: Has = {};"],
    untelling: [#"declare gone: new (renamed: "write W") => never;"#]),
  GoneShape(
    had: "export interface Has { gone?(a: number): string; }",
    given:
      #"gone?(this: "write <the new call>", a: number): new (renamed: "write <the new call>") => never;"#,
    uses: [
      "export const a = (has: Has): string | undefined => has.gone?.(1);",
      #"export const b = (has: Has): void => { has.gone = () => "a"; };"#,
      #"export const c: Has = { gone() { return "a"; } };"#,
      "export const d = (has: Has): ((a: number) => string) | undefined => has.gone;",
    ],
    stillRight: ["export const e: Has = {};"],
    untelling: [
      #"gone?(this: "write W", a: number): never;"#,
      #"gone(this: "write W", a: number): new (renamed: "write W") => never;"#,
    ]),
  GoneShape(
    had: "export interface Has { gone(a: number): string; }",
    given:
      #"gone(this: "write <the new call>", a: number): new (renamed: "write <the new call>") => never;"#,
    uses: [
      "export const a = (has: Has): string => has.gone(1);",
      #"export const b: Has = { gone() { return "a"; } };"#,
      "export const c = (has: Has): ((a: number) => string) => has.gone;",
    ],
    untelling: [
      #"gone(this: "write W", a: number): never;"#
    ]),
  GoneShape(
    had: "export class Has { gone?(a: number): string; }",
    given:
      #"gone?(this: "write <the new call>", a: number): new (renamed: "write <the new call>") => never { throw new Error("no call of it compiles"); }"#,
    uses: ["export const a = (has: Has): string | undefined => has.gone?.(1);"],
    stillRight: ["export const b: Has = {};"],
    untelling: [
      #"gone(this: "write W", a: number): new (renamed: "write W") => never { throw new Error("W"); }"#
    ]),
  GoneShape(
    had: "export class Has { gone<T extends string>(a: T): T { return a; } }",
    given:
      #"gone<T extends string>(this: "write <the new call>", a: T): new (renamed: "write <the new call>") => never { throw new Error("no call of it compiles"); }"#,
    uses: [
      #"export const a = (has: Has): string => has.gone<"a">("a");"#,
      #"export const b = (has: Has): ((a: "a") => "a") => has.gone;"#,
    ],
    untelling: [
      #"declare readonly gone: "write W";"#,
      #"gone(this: "write W", a: string): never { throw new Error(a); }"#,
    ]),
  GoneShape(
    had: "export class Has { static readonly gone: number = 1; }",
    given: #"declare static readonly gone: new (renamed: "write <the new name>") => never;"#,
    uses: ["export const a = (): string => Has.gone.toFixed();"],
    untelling: [#"declare readonly gone: "write W";"#]),
  GoneShape(
    had: "export class Has { constructor(a: number, b?: string) { console.log(a, b); } }",
    given:
      #"constructor(renamed: "write <the new call>", b?: string) { throw new Error("no call of it compiles"); }"#,
    uses: ["export const a = new Has(1);", #"export const b = new Has(1, "b");"#],
    untelling: [
      #"constructor(a: number, renamed: "write W") { console.log(a, renamed); }"#,
      #"constructor(renamed: "write W") { console.log(renamed); }"#,
    ]),
]

/// What the refusals give to write, by the lines that begin past the first of each.
private func given(by refusals: [String]) -> String {
  refusals.map { $0.split(separator: "\n").dropFirst().joined(separator: "\n") }
    .joined(separator: "\n")
}

/// The uses of the shape that tsc, given the declarations, does not answer as the shape says, and what it says of them and of
/// the declarations.
private func unanswered(_ shape: GoneShape, where declarations: String, words: String) async
  -> [String]
{
  let first = declarations.split(separator: "\n").count + 1
  let uses = shape.uses + shape.refusedWithNoWords + shape.stillRight
  var answer = ""
  do {
    _ = try await refusals(
      "a.ts", last: declarations + "\n" + uses.joined(separator: "\n") + "\n",
      now: "export {};\n")
  } catch { answer = "\(error)" }
  let said = answer.split(separator: /(?m)^a\.ts\(/).dropFirst()
  let atLine = { (line: Int) in said.filter { $0.hasPrefix("\(line),") } }
  return (1..<first).flatMap(atLine).map { "of a declaration: \($0)" }
    + zip(first..., uses).filter { line, use in
      if shape.stillRight.contains(use) { return !atLine(line).isEmpty }
      if shape.refusedWithNoWords.contains(use) { return atLine(line).isEmpty }
      return !atLine(line).contains { $0.contains(words) }
    }
    .map { line, use in "\(use) was answered: \(atLine(line).joined())" }
}

@Test(arguments: goneShapes)
func whatTheRefusalGivesForAShapeOfTypeScriptsHasTscPrintItsWords(shape: GoneShape) async throws {
  let rest = "export const kept = 1;\n"
  let given = given(by: try await refusals("a.ts", last: rest + shape.had, now: rest))
  #expect(given == shape.given)
  #expect(await unanswered(shape, where: given, words: "write <the new") == [])
  #expect(try await refusals("a.ts", last: rest + shape.had, now: rest + given) == [])
  for one in shape.untelling {
    #expect(await unanswered(shape, where: one, words: "write W") != [], "\(one)")
    #expect(try await refusals("a.ts", last: rest + shape.had, now: rest + one) != [], "\(one)")
  }
}

@Test(arguments: goneMembers)
func whatTheRefusalGivesForAMemberOfTypeScriptsHasTscPrintItsWords(shape: GoneShape) async throws {
  let start = try #require(shape.had.range(of: " Has {")).upperBound
  let holding = { (member: String) in "\(shape.had[..<start]) \(member) }" }
  let given = given(by: try await refusals("a.ts", last: shape.had, now: holding("")))
  #expect(given == shape.given)
  #expect(await unanswered(shape, where: holding(given), words: "write <the new") == [])
  #expect(try await refusals("a.ts", last: shape.had, now: holding(given)) == [])
  for one in shape.untelling {
    #expect(await unanswered(shape, where: holding(one), words: "write W") != [], "\(one)")
    #expect(try await refusals("a.ts", last: shape.had, now: holding(one)) != [], "\(one)")
  }
}

/// A constructor has no this, and of a new with no argument tsc says that one is expected.
@Test func ofAConstructorThatTakesNoArgumentTheRefusalSaysThatNoDeclarationTells() async throws {
  for parameters in ["", "a?: number"] {
    let had = "export class Has { b = 1; constructor(\(parameters)) {} }\n"
    let refused = try await refusals(
      "a.ts", last: had, now: "export class Has { b = 1; private constructor() {} }\n")
    #expect(refused.count == 1)
    #expect(refused.first?.hasSuffix(untold) == true, "\(refused)")
  }
}
