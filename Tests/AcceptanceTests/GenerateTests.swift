import Foundation
import OneRPC
import Testing

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()

private let fixtureFolder = "Tests/OneRPCTests/Fixtures/"

private let apiFile = "ios/App/API.generated.swift"
private let kotlinFile = "android/app/src/main/java/app/api/Api.generated.kt"
private let serverFile = "Sources/Server/API.server.generated.swift"

private func withKotlin() -> Config {
  Config(
    pathPrefix: "v1/", schemaFolder: fixtureFolder,
    swiftFolder: "ios/App/",
    kotlin: Kotlin(sourceRoot: "android/app/src/main/java/", package: "app.api"), server: nil)
}

private func reaching(_ held: [String]) -> [String: String] {
  let fields = held.enumerated().map { "var r\($0): [\($1)]" }.joined(separator: "; ")
  return ["ZZReach.swift": "enum Reach: SignedOut { struct Input { \(fields) }; struct Output {} }"]
}

private let emptyTypes = "{ struct Input {}; struct Output {} }"
private let heldTypes = "{ struct Input { var id: String }; struct Output { var id: String } }"

private func generate(_ config: Config, schema: [String: String], errorBody: Bool = true) throws
  -> [String: String]
{
  var schema = schema
  if errorBody {
    schema["ZZZError.swift"] = "struct ZZZError: Error { var code: String }"
  }
  let folder = FileManager.default.temporaryDirectory.appending(
    path: "OneRPC-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: folder) }
  let schemaFolder = folder.appending(path: config.schemaFolder)
  try FileManager.default.createDirectory(at: schemaFolder, withIntermediateDirectories: true)
  for (path, text) in schema {
    let file = schemaFolder.appending(path: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }
  return try generate(config, root: folder)
}

private func refusal(of config: Config, schema: [String: String] = [:], errorBody: Bool = false)
  -> String
{
  do {
    _ = try generate(config, schema: schema, errorBody: errorBody)
    return "generate refused nothing"
  } catch {
    return "\(error)"
  }
}

private func kotlin(held: [String], _ schema: [String: String]) -> String {
  do {
    let sources = schema.merging(reaching(held)) { written, _ in written }
    return try generate(withKotlin(), schema: sources)[kotlinFile] ?? "no Kotlin file"
  } catch {
    return "\(error)"
  }
}

private func fields(of name: String, in kotlin: String) -> String {
  guard let start = kotlin.range(of: "data class \(name)(\n"),
    let end = kotlin.range(of: ")\n", range: start.upperBound..<kotlin.endIndex)
  else { return "no data class \(name)" }
  return String(kotlin[start.upperBound..<end.lowerBound])
}

struct GenerateTests {
  @Test func aGetMethodHasAClientFunctionWithNoInputInSwiftAndInKotlin() throws {
    let config = withKotlin()
    let put = "enum PutNote: SignedIn \(heldTypes)\n"
    let post = try generate(
      config, schema: ["A.swift": put + "enum ListShelves: SignedOut \(heldTypes)"])
    let get = try generate(
      config,
      schema: ["A.swift": put + "enum ListShelves: Get { struct Output { var id: String } }"])
    let (swiftPost, swiftGet) = (
      try #require(post[apiFile]), try #require(get[apiFile])
    )
    let (kotlinPost, kotlinGet) = (try #require(post[kotlinFile]), try #require(get[kotlinFile]))
    let thrown = "async throws(APICallError<Failure>)"
    let listByPost =
      "    public func listShelves(_ input: API.ListShelves.Input) \(thrown) -> API.ListShelves.Output {\n        try await APICallError.answer(posting: input, to: \"ListShelves\", send: send)\n"
    let listByGet =
      "    public func listShelves() \(thrown) -> API.ListShelves.Output {\n        try await APICallError.answer(to: .get(name: \"ListShelves\"), send: send)\n"
    let putByPost =
      "    public func putNote(_ input: API.PutNote.Input) \(thrown) -> API.PutNote.Output {\n        try await APICallError.answer(posting: input, to: \"PutNote\", send: send)\n"
    #expect(swiftPost.contains(listByPost))
    #expect(swiftPost.contains(putByPost))
    #expect(swiftGet.contains(listByGet))
    #expect(swiftGet.contains(putByPost))
    #expect(
      kotlinPost.contains(
        "suspend fun ApiSignedOutTransport.listShelves(input: ListShelves.Input): ListShelves.Output =\n    answer(\n        send(ApiRequest(ApiVerb.POST, \"ListShelves\", body(input, \"ListShelves\", ListShelves.Input.serializer()))),\n        \"ListShelves\",\n        ListShelves.Output.serializer(),\n    )\n"
      ))
    #expect(
      kotlinGet.contains(
        "suspend fun ApiSignedOutTransport.listShelves(): ListShelves.Output =\n    answer(send(ApiRequest(ApiVerb.GET, \"ListShelves\", null)), \"ListShelves\", ListShelves.Output.serializer())\n"
      ))
    #expect(!swiftGet.contains(listByPost))
  }

  @Test func aLibrarysKotlinFileDeclaresNothingAnAppCanName() throws {
    var config = withKotlin()
    let open = try #require(try generate(config, root: root)[kotlinFile])
    config.kotlin?.visibility = .internal
    let closed = try #require(try generate(config, root: root)[kotlinFile])
    let declaration =
      #/^(?:@Serializable )?(?:(public|internal|private) )?(?:(?:data|enum|sealed|fun|suspend|const|value) )*(?:class|interface|object|fun|val) /#
    let visibilities = { (text: String) in
      text.split(separator: "\n").compactMap { $0.firstMatch(of: declaration) }
        .map { $0.output.1.map(String.init) ?? "none" }
    }
    #expect(Set(visibilities(open)) == ["public", "private"])
    #expect(
      visibilities(closed) == visibilities(open).map { $0 == "public" ? "internal" : $0 })
  }

  @Test func aConfigWithNoKotlinWritesNoKotlinFile() throws {
    var config = withKotlin()
    config.kotlin = nil
    #expect(try generate(config, root: root).keys.sorted() == [apiFile])
  }

  @Test func aMissingKeyIsNilForAnOptionalFieldAndRefusedForAnyOther() throws {
    let config = withKotlin()
    let schema = reaching(["A"]).merging([
      "A.swift": """
      import Foundation
      struct A {
        var s: String; var b: Bool; var i: Int; var l: Int64; var d: Double; var t: Date?; var o: String?
        var list: [Int]; var e: E; var n: N
      }
      struct E {}
      struct N { var x: Int }
      """
    ]) { written, _ in written }
    let written = try generate(config, schema: schema)
    let swift = try #require(written[apiFile])
    let kotlin = try #require(written[kotlinFile])
    for line in [
      "        self.s = try c.decode(String.self, forKey: .s)\n",
      "        self.b = try c.decode(Bool.self, forKey: .b)\n",
      "        self.i = try c.decode(Int.self, forKey: .i)\n",
      "        self.l = try c.decode(Int64.self, forKey: .l)\n",
      "        self.d = try c.decode(Double.self, forKey: .d)\n",
      "        self.t = try c.time(forKey: .t)\n",
      "        self.o = try c.decodeIfPresent(String.self, forKey: .o)\n",
      "        self.list = try c.decode([Int].self, forKey: .list)\n",
      "        self.e = try c.decode(API.E.self, forKey: .e)\n",
      "        self.n = try c.decode(API.N.self, forKey: .n)\n",
      "        _ = try decoder.container(keyedBy: CodingKeys.self)\n",
    ] {
      #expect(swift.contains(line), "the Swift file has no \(line)")
    }
    #expect(!swift.contains("extension API.N "), "Swift writes the coding of a type with no time")
    for line in [
      "val s: String,\n", "val b: Boolean,\n", "val i: Long,\n",
      "val l: Long,\n",
      "val d: Double,\n", "val t: kotlin.time.Instant? = null,\n", "val o: String? = null,\n",
      "val list: List<@Serializable(with = ApiLongSerializer::class) Long>,\n", "val e: E,\n",
      "val n: N,\n",
      "\n@file:OptIn(kotlin.time.ExperimentalTime::class)\n\npackage ",
    ] {
      #expect(kotlin.contains(line), "the Kotlin file has no \(line)")
    }
  }

  @Test func aSwiftTypesInitTakesEachFieldThatIsNotOptionalAndAnOptionalOneDefaultsToNil() throws {
    let schema = reaching(["A"]).merging([
      "A.swift": """
      import Foundation
      struct A {
        var s: String; var b: Bool; var i: Int; var l: Int64; var d: Double; var t: Date?; var o: String?
        var list: [Int]; var e: E; var n: N; var top: N?
      }
      struct E {}
      struct N { var x: Int }
      """
    ]) { written, _ in written }
    let swift = try #require(try generate(withKotlin(), schema: schema)[apiFile])
    let want = """
              public init(
                  s: String,
                  b: Bool,
                  i: Int,
                  l: Int64,
                  d: Double,
                  t: Foundation.Date? = nil,
                  o: String? = nil,
                  list: [Int],
                  e: E,
                  n: N,
                  top: N? = nil
              ) {

      """
    #expect(swift.contains(want), "the Swift file is\n\(swift)")
    #expect(!swift.contains("init() {}\n        }"), "the Swift file is\n\(swift)")
  }

  /// Code that holds a transport of one kind has no function of the other's methods, and send knows from its
  /// protocol whether to send a token.
  @Test func eachKindOfCallerHasATransportOfItsOwnAndAKindWithNoMethodHasAnEmptyOne() throws {
    let config = withKotlin()
    let signedIn = "enum PutNote: SignedIn \(heldTypes)\n"
    let signedOut = "enum ListShelves: Get { struct Output { var id: String } }\n"
    let both = try generate(config, schema: ["A.swift": signedIn + signedOut])
    let swift = try #require(both[apiFile])
    let kotlin = try #require(both[kotlinFile])
    #expect(swift.contains("extension APISignedOutTransport {\n    public func listShelves("))
    #expect(swift.contains("extension APISignedInTransport {\n    public func putNote("))
    #expect(kotlin.contains("suspend fun ApiSignedOutTransport.listShelves("))
    #expect(kotlin.contains("suspend fun ApiSignedInTransport.putNote("))
    // neither inherits the other: a signed-out transport would have the signed-in functions too
    #expect(swift.contains("public protocol APISignedOutTransport: Sendable {\n"))
    #expect(swift.contains("public protocol APISignedInTransport: Sendable {\n"))
    #expect(kotlin.contains("public fun interface ApiSignedOutTransport {\n"))
    #expect(kotlin.contains("public fun interface ApiSignedInTransport {\n"))
    // so an app's transport is written the same whatever kinds of method the API has
    for (schema, empty) in [(signedIn, "SignedOut"), (signedOut, "SignedIn")] {
      let written = try generate(config, schema: ["A.swift": schema])
      let swift = try #require(written[apiFile])
      #expect(
        swift.contains("public protocol API\(empty)Transport: Sendable {\n"),
        "the Swift file of \(schema)")
      #expect(!swift.contains("extension API\(empty)Transport"), "the Swift file of \(schema)")
      #expect(
        try #require(written[kotlinFile]).contains("public fun interface Api\(empty)Transport {\n"),
        "the Kotlin file of \(schema)")
    }
  }

  /// A server's handlers and its call of apiAnswer are written the same whatever kinds of method the API has.
  @Test func aServerOfAnAPIWithNoMethodOfAKindHasAnEmptyHandlerOfItAndTheSameApiAnswer() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let signedIn = "enum PutNote: SignedIn \(heldTypes)\n"
    let signedOut = "enum ListShelves: Get { struct Output { var id: String } }\n"
    let apiAnswer = """
      public func apiAnswer<SignedOut: APISignedOutHandler, SignedIn: APISignedInHandler>(
          verb: String, path: String, body: Data, signedOut: SignedOut, signedIn: SignedIn,
          isolation: isolated (any Actor)? = #isolation,
          signedInCall:
      """
    for (schema, empty) in [
      (
        signedIn,
        "public protocol APISignedOutHandler: Sendable {\n    /// What a method throws: an APIFailure, answered as its status and body.\n    associatedtype Failure: APIFailure\n}\n"
      ),
      (
        signedOut,
        "    associatedtype Identity: Sendable\n    /// What a method throws: an APIFailure, answered as its status and body.\n    associatedtype Failure: APIFailure\n}\n"
      ),
    ] {
      let server = try #require(try generate(config, schema: ["A.swift": schema])[serverFile])
      #expect(
        server.contains(empty), "the server's file of \(schema) has no\n\(empty)in\n\(server)")
      #expect(
        server.contains(apiAnswer),
        "the server's file of \(schema) has no\n\(apiAnswer)in\n\(server)")
    }
  }

  @Test func aMethodTakesNoInputWithNoFieldAndAnswersNothingWithAnOutputWithNoField() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let source = """
      enum Put: SignedIn { struct Input { var id: String }; struct Output { var id: String } }
      enum Drop: SignedIn { struct Input { var id: String }; struct Output {} }
      enum Next: SignedIn { struct Input {}; struct Output { var id: String } }
      enum Ping: SignedOut { struct Input {}; struct Output {} }
      enum Wake: Get { struct Output {} }
      """
    let written = try generate(config, schema: ["A.swift": source])
    let thrown = "async throws(APICallError<Failure>)"
    let swift = [
      """
          public func put(_ input: API.Put.Input) \(thrown) -> API.Put.Output {
              try await APICallError.answer(posting: input, to: "Put", send: send)
          }

      """,
      """
          public func drop(_ input: API.Drop.Input) \(thrown) {
              let _: APIWire.Nothing = try await APICallError.answer(posting: input, to: "Drop", send: send)
          }

      """,
      """
          public func next() \(thrown) -> API.Next.Output {
              try await APICallError.answer(to: .post(name: "Next", body: Data("{}".utf8)), send: send)
          }

      """,
      """
          public func ping() \(thrown) {
              let _: APIWire.Nothing = try await APICallError.answer(to: .post(name: "Ping", body: Data("{}".utf8)), send: send)
          }

      """,
      """
          public func wake() \(thrown) {
              let _: APIWire.Nothing = try await APICallError.answer(to: .get(name: "Wake"), send: send)
          }

      """,
      "    public enum Drop {\n        public struct Input: Codable, Hashable, Sendable {\n",
      "    public enum Next {\n        public struct Output: Codable, Hashable, Sendable {\n",
    ]
    let kotlin = [
      """
      suspend fun ApiSignedInTransport.put(input: Put.Input): Put.Output =
          answer(
              send(ApiRequest(ApiVerb.POST, "Put", body(input, "Put", Put.Input.serializer()))),
              "Put",
              Put.Output.serializer(),
          )

      """,
      """
      suspend fun ApiSignedInTransport.drop(input: Drop.Input) {
        answer(
            send(ApiRequest(ApiVerb.POST, "Drop", body(input, "Drop", Drop.Input.serializer()))),
            "Drop",
            ApiNothing.serializer(),
        )
      }

      """,
      """
      suspend fun ApiSignedInTransport.next(): Next.Output =
          answer(
              send(ApiRequest(ApiVerb.POST, "Next", "{}")),
              "Next",
              Next.Output.serializer(),
          )

      """,
      """
      suspend fun ApiSignedOutTransport.ping() {
        answer(
            send(ApiRequest(ApiVerb.POST, "Ping", "{}")),
            "Ping",
            ApiNothing.serializer(),
        )
      }

      """,
      """
      suspend fun ApiSignedOutTransport.wake() {
        answer(send(ApiRequest(ApiVerb.GET, "Wake", null)), "Wake", ApiNothing.serializer())
      }

      """,
      "public object Drop {\n  @Serializable\n  public data class Input(\n",
      "public object Next {\n  @Serializable\n  public data class Output(\n",
    ]
    let server = [
      """
          func ping() async throws(Failure)
          func wake() async throws(Failure)
      }

      """,
      """
          func put(_ input: API.Put.Input, as identity: Identity) async throws(Failure) -> API.Put.Output
          func drop(_ input: API.Drop.Input, as identity: Identity) async throws(Failure)
          func next(as identity: Identity) async throws(Failure) -> API.Next.Output
      }

      """,
    ]
    for (file, wants) in [(apiFile, swift), (kotlinFile, kotlin), (serverFile, server)] {
      let text = try #require(written[file])
      for want in wants {
        #expect(text.contains(want), "\(file) has no\n\(want)in\n\(text)")
      }
      for gone in ["Ping {", "Wake {", "Drop.Output", "Next.Input", "discardableResult"] {
        #expect(!text.contains(gone), "\(file) has \(gone)")
      }
    }
  }

  @Test func theServersClosureStandsAroundASignedInCallAndReturnsWhatCallAnswersAlone() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let written = try generate(
      config, schema: ["A.swift": "enum Put: SignedIn \(heldTypes)"])
    let server = try #require(written[serverFile])
    for want in [
      "signedInCall: (_ call: @Sendable (SignedIn.Identity) async -> APIAnswer<SignedIn.Failure>) async throws(SignedIn.Failure) -> APIAnswer<SignedIn.Failure>\n",
      "    fileprivate init(response: APIResponse, outcome: Outcome, unwritableErrorBody: String?) {\n",
      """
              case "Put":
                  try Failed.allow(.post, sent: verb, to: "Put")
                  do throws(SignedIn.Failure) {
                      return try await signedInCall { caller in
                          do throws(Failed) {
                              let input: API.Put.Input = try Failed.input(body, of: "Put")
                              let output: API.Put.Output
                              do throws(SignedIn.Failure) { output = try await signedIn.put(input, as: caller) } catch { throw .failed(method: "Put", error) }
                              let response = APIResponse(status: 200, body: try Failed.output(output, of: "Put"))
                              return APIAnswer(response: response, outcome: .output(method: "Put"), unwritableErrorBody: nil)
                          } catch {
                              return error.answer
                          }
                      }
                  } catch {
                      throw .failed(method: "Put", error)
                  }

      """,
    ] {
      #expect(server.contains(want), "the server's file has no\n\(want)in\n\(server)")
    }
  }

  @Test func everyGeneratedFileSaysWhereItsWireFormatIsTested() throws {
    let header = """
      // Code generated by OneRPC from \(fixtureFolder). DO NOT EDIT.
      // To change it, change \(fixtureFolder) and generate again. Its wire format (JSON names,
      // missing and null keys, number precision, times) is tested in github.com/newlix/OneRPC on every shape it writes:
      // add no test of it here.

      """
    let written = try generate(withKotlin(), root: root)
    #expect(written.count == 2)
    for (path, text) in written {
      #expect(text.hasPrefix(header), "\(path)")
    }
  }

  @Test func aKotlinFileWithNoTimeHoldsNoTimeCodeAndASwiftStructWithNoTimeCodesNone() throws {
    let schema = [
      "A.swift": "struct Label { var code: String; var message: String }\nstruct Extra {}"
    ]
    let written = kotlin(held: ["Label", "Extra"], schema)
    for timeCode in [
      "ApiTimeSerializer", "Instant", "JsonDecoder", "import kotlinx.serialization.descriptors",
      "@file:OptIn", "API_NUMBER", "literal",
    ] {
      #expect(!written.contains(timeCode), "\(timeCode)")
    }
    #expect(
      fields(of: "Label", in: written)
        == "    @SerialName(\"code\") public val code: String,\n    @SerialName(\"message\") public val message: String,\n"
    )
    #expect(written.contains("@Serializable public data object Extra\n"))
    let config = withKotlin()
    let sources = schema.merging(reaching(["Label", "Extra"])) { written, _ in written }
    let swift = try #require(try generate(config, schema: sources)[apiFile])
    // the runtime every Swift file ends with declares the time helpers whether a field has a time or not
    for timeCode in ["encode(to encoder", "c.time(forKey"] {
      #expect(!swift.contains(timeCode), "\(timeCode)")
    }
  }

  @Test func aFieldIsAVarByTheNameItsBackticksHold() {
    let source = "struct Card { var title: String; var `in`: String }"
    let want = """
          @SerialName("title") public val title: String,
          @SerialName("in") public val `in`: String,

      """
    #expect(fields(of: "Card", in: kotlin(held: ["Card"], ["A.swift": source])) == want)
  }

  @Test func anOptionalOfAnOptionalIsRefusedWithTheOneOptionalToWrite() {
    let source = """
      import Foundation
      struct A {
        var a: String??
        var b: [Int??]
        var c: A???
        var d: Date??
      }
      """
    let why = "an optional of an optional, which JSON cannot tell from an optional"
    #expect(
      kotlin(held: ["A"], ["A.swift": source]) == """
        OneRPC: \(fixtureFolder)A.swift:3: A.a has type String??, \(why); write String?
        OneRPC: \(fixtureFolder)A.swift:4: A.b has type [Int??], \(why); write [Int?]
        OneRPC: \(fixtureFolder)A.swift:5: A.c has type A???, \(why); write A?
        OneRPC: \(fixtureFolder)A.swift:6: A.d has type Date??, \(why); write Date?
        """)
  }

  @Test func aFieldsJSONNameIsItsPropertysNameLetterForLetter() throws {
    let config = withKotlin()
    let source = "struct A { var createdAt: String; var urlPath: String; var page_size: Int }"
    let written = try generate(
      config, schema: reaching(["A"]).merging(["A.swift": source]) { written, _ in written })
    let want = """
          @SerialName("createdAt") public val createdAt: String,
          @SerialName("urlPath") public val urlPath: String,
          @SerialName("page_size") @Serializable(with = ApiLongSerializer::class) public val page_size: Long,

      """
    #expect(fields(of: "A", in: try #require(written[kotlinFile])) == want)
    let swift = try #require(written[apiFile])
    for line in [
      "            case createdAt = \"createdAt\"\n", "            case urlPath = \"urlPath\"\n",
      "            case page_size = \"page_size\"\n",
    ] {
      #expect(swift.contains(line), "the Swift file has no \(line)")
    }
  }

  @Test func aStructIsFoundByItsNameInAnyFileOfTheSchemaFolder() {
    let sources = [
      "Wire/A.swift": "struct Outer { var inner: Inner }",
      "Wire/Deep/B.swift":
        "struct Inner { var object: String\n enum CodingKeys: String, CodingKey { case object = \"the_object\" } }",
    ]
    let written = kotlin(held: ["Outer"], sources)
    #expect(
      fields(of: "Inner", in: written)
        == "    @SerialName(\"the_object\") public val `object`: String,\n")
    #expect(
      fields(of: "Outer", in: written)
        == "    @SerialName(\"inner\") public val inner: Inner,\n"
    )
  }

  @Test func aStructInsideAnEnumWithNoMarkerIsRefusedAndSoIsTheEnum() {
    let sources = [
      "A.swift": "struct Outer { var inner: Inner }",
      "B.swift": "enum Scope {\n  struct Inner { var object: String }\n}",
    ]
    #expect(
      kotlin(held: ["Outer"], sources) == """
        OneRPC: \(fixtureFolder)B.swift:1: Scope is written enum Scope; \(Self.wrongEnum("Scope"))
        OneRPC: \(fixtureFolder)B.swift:2: Inner is declared inside Scope; declare it at the top level
        """)
  }

  @Test func aStructNamedByARefusedFieldIsReached() {
    let source = "struct A {\n  var b: B??\n  @Clamped var c: [C]\n  var c: D\n}\n"
    #expect(
      kotlin(held: ["A"], ["A.swift": source + "struct B {}\nstruct C {}\nstruct D {}"]) == """
        OneRPC: \(fixtureFolder)A.swift:2: A.b has type B??, an optional of an optional, which JSON cannot tell from an optional; write B?
        OneRPC: \(fixtureFolder)A.swift:3: A.c is declared here and at \(fixtureFolder)A.swift:4; take one out
        OneRPC: \(fixtureFolder)A.swift:3: A.c has the attribute @Clamped; a field is written var c: Type alone
        """)
  }

  @Test func anEnumOfCasesAloneHidesNoStructThatNothingReaches() {
    let source = "struct A { var kind: Kind }\nenum Kind { case a }\nstruct Helper {}"
    #expect(
      kotlin(held: ["A"], ["A.swift": source]) == """
        OneRPC: \(fixtureFolder)A.swift:2: Kind is written enum Kind; \(Self.wrongEnum("Kind"))
        OneRPC: \(fixtureFolder)A.swift:3: Helper \(Self.unreached("Helper"))
        """)
  }

  @Test func aStructInsideAStructIsRefusedWithWhereToDeclareIt() {
    let source = "struct Outer {\n  var inner: Inner\n  struct Inner { var count: Int }\n}"
    #expect(
      kotlin(held: ["Outer"], ["A.swift": source])
        == "OneRPC: \(fixtureFolder)A.swift:3: Inner is declared inside Outer; declare it at the top level"
    )
  }

  @Test func aStructInsideAMethodsInputOrOutputIsRefusedWithWhereToDeclareIt() {
    let source = """
      enum Put: SignedIn {
        struct Input { struct Body { var n: Int }; var body: Body }
        struct Output {
          var kept: [Kept]
          struct Kept {}
        }
      }
      """
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": source], errorBody: true) == """
        OneRPC: \(fixtureFolder)A.swift:2: Body is declared inside Put.Input; declare it at the top level
        OneRPC: \(fixtureFolder)A.swift:5: Kept is declared inside Put.Output; declare it at the top level
        """)
  }

  @Test(arguments: [
    ("enum Kind: String, Codable { case a, b }", "enum Kind: String, Codable"),
    ("enum Kind: Int { case a, b }", "enum Kind: Int"),
    ("enum Kind { case a }", "enum Kind"),
    ("enum Kind: Codable {}", "enum Kind: Codable"),
  ])
  func anEnumThatIsNeitherAMethodNorOfStringsAloneIsRefused(source: String, written: String) {
    #expect(
      kotlin(held: ["A"], ["A.swift": "struct A { var kind: Kind }\n\(source)"])
        == "OneRPC: \(fixtureFolder)A.swift:2: Kind is written \(written); \(Self.wrongEnum("Kind"))"
    )
  }

  private static func wrongEnum(_ name: String) -> String {
    "an enum is a method, enum \(name): SignedIn (or : SignedOut, or : Get), a field's known values, enum \(name): String { case a, b }, : String alone, or an enum of structs, enum \(name) { case a(Struct), b(Other) }, which inherits nothing"
  }

  private static let topRule =
    "the schema's top level holds import lines, schema structs, struct Name { var field: Type }, enums of known values, enum Name: String { case a, b }, enums of structs, enum Name { case a(Struct), b(Other) }, and methods, enum Name: SignedIn (or : SignedOut, or : Get)"

  @Test(arguments: [
    ("final class Put: Get {}", "a class", "Get"),
    ("class Put: SignedIn { struct Input {}; struct Output {} }", "a class", "SignedIn"),
    ("actor Put: SignedOut {}", "an actor", "SignedOut"),
    ("protocol Put: SignedIn, Sendable {}", "a protocol", "SignedIn, Sendable"),
  ])
  func aClassActorOrProtocolWithAMarkerIsRefusedWithTheEnumAMethodIs(
    source: String, kind: String, inherited: String
  ) {
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": "\n" + source], errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:2: Put is \(kind) written : \(inherited); a method is an enum, enum Put: SignedIn (or : SignedOut, or : Get)"
    )
  }

  @Test(arguments: [
    ("class Note { var id: String = \"\" }", "a class"), ("actor Note {}", "an actor"),
    ("protocol Note { var id: String { get } }", "a protocol"),
  ])
  func aClassActorOrProtocolWithNoMarkerIsRefusedWithTheStructToWrite(source: String, kind: String)
  {
    #expect(
      kotlin(held: ["A"], ["A.swift": "struct A { var note: Note }\n\(source)"])
        == "OneRPC: \(fixtureFolder)A.swift:2: Note is \(kind); \(Self.topRule); write it as a schema struct, struct Note { var field: Type }, or take it out"
    )
  }

  @Test func aClassWrittenErrorIsRefusedWithTheStructTheErrorBodyIs() {
    #expect(
      refusal(
        of: withKotlin(), schema: ["A.swift": "class E: Error {}\nenum Put: SignedIn \(emptyTypes)"]
      )
        == "OneRPC: \(fixtureFolder)A.swift:1: E is a class written : Error; the schema's error body is a struct, struct E: Error { var code: String }"
    )
  }

  @Test(arguments: [
    ("let limit = 10", "let limit"), ("var count: Int = 0, total = 1", "var count, total"),
    ("func helper() -> Int { 1 }", "the function helper"),
    ("typealias Name = String", "the typealias Name"),
    ("#if DEBUG\nstruct Extra {}\n#endif", "the code `#if DEBUG`"),
    ("print(1)", "the code `print(1)`"),
  ])
  func whatTheTopLevelDoesNotHoldIsRefusedWithWhatItHolds(source: String, what: String) {
    #expect(
      kotlin(held: ["A"], ["A.swift": "struct A { var a: String }\n\(source)"])
        == "OneRPC: \(fixtureFolder)A.swift:2: \(what) is at the schema's top level, where nothing reads it; \(Self.topRule); take it out"
    )
  }

  @Test func anExtensionIsRefusedWithWhereACodingKeysEnumGoes() {
    let source =
      "struct A { var a: String }\nextension A { enum CodingKeys: String, CodingKey { case a } }"
    #expect(
      kotlin(held: ["A"], ["A.swift": source])
        == "OneRPC: \(fixtureFolder)A.swift:2: the extension of A is at the schema's top level, where nothing reads it; \(Self.topRule); take it out, and declare a CodingKeys enum inside its struct"
    )
  }

  @Test func everyFaultOfASchemaIsRefusedOnALineOfItsOwnByItsFilesPathThenItsLine() {
    let sources = [
      "B.swift": "struct Note: Codable {\n  var id: UUID\n}",
      "A.swift":
        "\n\nenum PutNote: SignedIn {\n  struct Input { var note: Note }\n}\nfunc helper() {}",
    ]
    #expect(
      refusal(of: withKotlin(), schema: sources) == """
        OneRPC: \(fixtureFolder)A.swift:3: PutNote declares no struct Output; a method's answer is written struct Output { … } inside it, with no fields when it answers nothing
        OneRPC: \(fixtureFolder)A.swift:6: the function helper is at the schema's top level, where nothing reads it; \(Self.topRule); take it out
        OneRPC: \(fixtureFolder)B.swift:1: Note is written : Codable; \(Self.inheritsNothing)
        OneRPC: \(fixtureFolder)B.swift:2: Note.id has type UUID, and no schema struct or enum UUID is declared; \(Self.typeRule)
        OneRPC: no error body is declared under \(fixtureFolder); declare the one schema struct written : Error, which a response of another status than 200 holds: struct ErrorBody: Error { var code: String }
        """)
  }

  @Test func aFileThatDoesNotParseIsRefusedOnceAndNothingIsSaidToBeMissingFromTheSchema() {
    let sources = [
      "A.swift": "struct A { var a: [String: Int }\nenum Put: SignedIn { struct Input {} }",
      "B.swift": "struct B {\n  var a: A\n  var a: Int\n}",
    ]
    #expect(
      refusal(of: withKotlin(), schema: sources) == """
        OneRPC: \(fixtureFolder)A.swift:1:31: expected ']' to end dictionary type
        OneRPC: \(fixtureFolder)B.swift:2: B.a is declared here and at \(fixtureFolder)B.swift:3; take one out
        """)
  }

  @Test func everyFaultOfAConfigIsRefusedInTheOrderOfItsValuesAndNoSchemaIsRead() {
    let config = Config(
      pathPrefix: "/v1", schemaFolder: "Missing", swiftFolder: "",
      kotlin: Kotlin(sourceRoot: "android", package: "app.in"),
      server: Server(folder: "", apiModule: "my-api"))
    #expect(
      refusal(of: config) == """
        OneRPC: pathPrefix "/v1" is written "v1/": relative to the server's base URL, each folder ending in a slash
        OneRPC: schemaFolder "Missing" does not end in /; write the schema's folder, "Schema/"
        OneRPC: swiftFolder is ""; write the folder API.generated.swift goes to, "Sources/API/"
        OneRPC: kotlin.sourceRoot "android" does not end in /; write the Kotlin source root, "android/app/src/main/java/"
        OneRPC: kotlin.package "app.in" is not names joined by dots, "app.api", each a letter then letters, digits and _, and no word Kotlin reserves
        OneRPC: server.folder is ""; write the folder API.server.generated.swift goes to, "Sources/Server/"
        OneRPC: server.apiModule "my-api" is not a module's name, a letter then letters, digits and _; write the module that compiles API.generated.swift, "API"
        """)
  }

  @Test(arguments: ["class", "import", "struct"])
  func anAPIModuleThatIsAWordSwiftReservesIsRefused(module: String) {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: module)
    #expect(
      refusal(of: config)
        == "OneRPC: server.apiModule \"\(module)\" is a word Swift reserves; write the module that compiles API.generated.swift, \"API\""
    )
  }

  @Test func aStructDeclaredTwiceIsRefusedAndSoIsOneNothingReaches() {
    #expect(
      kotlin(
        held: ["A"],
        [
          "Wire/A.swift": "struct A { var b: String }",
          "Wire/B.swift": "\nstruct A {}",
        ]
      )
        == "OneRPC: \(fixtureFolder)Wire/A.swift:1: the schema struct A is declared here and at \(fixtureFolder)Wire/B.swift:2; take one out"
    )
    #expect(
      kotlin(held: ["A"], ["Wire/A.swift": "struct A { var b: String }\nstruct Helper {}"])
        == "OneRPC: \(fixtureFolder)Wire/A.swift:2: Helper \(Self.unreached("Helper"))"
    )
  }

  @Test(arguments: [
    (
      "struct Inner { var m: Int }\nstruct Outer: Codable { var inner: Inner }",
      "OneRPC: \(fixtureFolder)A.swift:2: Outer is written : Codable; \(inheritsNothing)"
    ),
    (
      "struct Outer: Codable { var inner: Inner }\nstruct Inner { var m: Int }",
      "OneRPC: \(fixtureFolder)A.swift:1: Outer is written : Codable; \(inheritsNothing)"
    ),
    (
      "struct Inner { var m: Missing }\nstruct Outer: Codable { var inner: Inner }",
      "OneRPC: \(fixtureFolder)A.swift:1: Inner.m has type Missing, and no schema struct or enum Missing is declared; \(typeRule)\nOneRPC: \(fixtureFolder)A.swift:2: Outer is written : Codable; \(inheritsNothing)"
    ),
    (
      "struct Outer: Codable { var inner: Inner }\nstruct Inner { var m: Missing }",
      "OneRPC: \(fixtureFolder)A.swift:1: Outer is written : Codable; \(inheritsNothing)\nOneRPC: \(fixtureFolder)A.swift:2: Inner.m has type Missing, and no schema struct or enum Missing is declared; \(typeRule)"
    ),
  ])
  func aStructThatInheritsReachesWhatItHoldsWhereverEitherIsDeclared(source: String, want: String) {
    let schema = ["A.swift": source, "B.swift": "enum Put: SignedIn \(emptyTypes)"]
    #expect(refusal(of: withKotlin(), schema: schema, errorBody: true) == want)
  }

  @Test func aMethodDeclaredAgainIsCheckedOnlyForHowItsTextIsWrittenAndReachesWhatItsFieldsName() {
    let source = """
      enum put: SignedIn { struct Input { var x: Missing }; struct Output {} }
      enum put: Get { struct Input { let note: Note; var y: Missing } }
      struct Note {}
      """
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": source], errorBody: true) == """
        OneRPC: \(fixtureFolder)A.swift:1: the method put is declared here and at \(fixtureFolder)A.swift:2; take one out
        OneRPC: \(fixtureFolder)A.swift:1: a method is named put; begin its name with a capital letter A to Z, Put
        OneRPC: \(fixtureFolder)A.swift:1: put.Input.x has type Missing, and no schema struct or enum Missing is declared; \(Self.typeRule)
        OneRPC: \(fixtureFolder)A.swift:2: put.Input.note is written with let; a field is written var note: Type
        """)
  }

  @Test func aStructInsideAFunctionIsNotReadAndTheFunctionIsRefused() {
    #expect(
      kotlin(held: ["A"], ["Wire/A.swift": "struct A {}\n\nfunc f() { struct Local {} }"])
        == "OneRPC: \(fixtureFolder)Wire/A.swift:3: the function f is at the schema's top level, where nothing reads it; \(Self.topRule); take it out"
    )
  }

  @Test func theStructsAreWrittenFirstThenTheMethodsByTheirFilesPathsAndTheirLines() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let written = try generate(
      config,
      schema: [
        "B.swift": "enum Zed: SignedOut \(heldTypes)\nenum Alpha: SignedIn \(heldTypes)",
        "A.swift": "enum Mid_2: Get { struct Output { var notes: [Note] } }\nstruct Note {}",
      ])
    let swift = try #require(written[apiFile])
    let kotlin = try #require(written[kotlinFile])
    let server = try #require(written[serverFile])
    let inSwift = [
      "public struct Note:", "public enum Mid_2 {", "public enum Zed {", "public enum Alpha {",
    ].map { swift.range(of: $0)?.lowerBound }
    #expect(inSwift.compactMap(\.self).count == 4, "the Swift file is\n\(swift)")
    #expect(inSwift.compactMap(\.self) == inSwift.compactMap(\.self).sorted())
    let inKotlin = ["data object Note", "object Mid_2 {", "object Zed {", "object Alpha {"].map {
      kotlin.range(of: $0)?.lowerBound
    }
    #expect(inKotlin.compactMap(\.self).count == 4, "the Kotlin file is\n\(kotlin)")
    #expect(inKotlin.compactMap(\.self) == inKotlin.compactMap(\.self).sorted())
    for want in [
      "    func mid_2() async throws(Failure) -> API.Mid_2.Output\n    func zed(_ input: API.Zed.Input) async throws(Failure) -> API.Zed.Output\n}",
      "    func alpha(_ input: API.Alpha.Input, as identity: Identity) async throws(Failure) -> API.Alpha.Output\n}",
    ] {
      #expect(server.contains(want), "the server's file is\n\(server)")
    }
  }

  private static let memberRule =
    "a schema struct holds fields (var name: Type) and a CodingKeys enum, nothing else"

  private static let keysRule =
    "a CodingKeys enum holds cases alone, each written case name or case name = \"json_name\""

  private static let typeRule =
    "a field's type is String, Bool, Int, Int64, Double, Date?, T?, [T], a schema struct, an enum of known values, enum Name: String { case a, b }, or an enum of structs, enum Name { case a(Struct), b(Other) }"

  @Test(arguments: [
    (
      "struct A { var a: String\n init(a: String) { self.a = a } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A has an init; \(memberRule); take it out"
    ),
    (
      "struct A { var a: String; var shout: String { a } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A has the computed property shout; \(memberRule); take it out"
    ),
    (
      "struct A { var a: String; static let limit: Int = 1 }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A has the static property limit; \(memberRule); take it out"
    ),
    (
      "struct A { var a: String; enum Kind { case a } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: Kind is declared inside A; declare it at the top level, enum Kind: String { case a, b }"
    ),
    (
      "struct A { var a: String; var a: Int }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a is declared here and at \(fixtureFolder)Wire/A.swift:1; take one out"
    ),
    (
      "struct A { var CodingKeys: String }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.CodingKeys begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case codingKeys = \"CodingKeys\")"
    ),
    (
      "struct A { var String: String; var Int: Int }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.String begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case string = \"String\")\nOneRPC: \(fixtureFolder)Wire/A.swift:1: A.Int begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case int = \"Int\")"
    ),
    (
      "struct A { var a: Empty; var Empty: String }\nstruct Empty {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.Empty begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case empty = \"Empty\")"
    ),
    (
      "struct A { var a: String; var hashValue: String }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.hashValue is a property; the generated type is Hashable, which has a hashValue of its own, so give it another name"
    ),
    (
      "struct A {\n  var a: String\n  var `self`: String\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.self is a property; Swift reads a value's .self as the value, so give it another name"
    ),
    (
      "struct A { var a: String; var b: String; enum CodingKeys: String, CodingKey { case a = \"x\"; case b = \"x\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a and A.b have one JSON name, \"x\"; give one another raw value in CodingKeys"
    ),
    (
      "struct A { var next: A? }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A holds A with no list between, and a Swift struct cannot hold itself; hold it in a list"
    ),
    (
      "struct A { var kids: [B]; var b: B }\nstruct B { var a: A? }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: B holds A holds B with no list between, and a Swift struct cannot hold itself; hold it in a list"
    ),
    (
      "struct A { var a: `class` }\nstruct `class` {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: a schema struct is named `class`, a word Swift reserves; give it another name"
    ),
    (
      "struct A { var count: Int = 0 }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.count has an initial value; take it out: a missing key is never read as a value, and a field that may be left out is T?"
    ),
    (
      "struct A { var api: API }\nstruct API {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: a schema struct is named API, a name the generated files use; give it another name"
    ),
    (
      "struct A { var tags: [String: [String]] }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.tags has type [String: [String]], which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var any: Any }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.any has type Any, and no schema struct or enum Any is declared; \(typeRule)"
    ),
    (
      "struct A { var n: Int32 }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.n has type Int32, and no schema struct or enum Int32 is declared; \(typeRule)"
    ),
    (
      "enum Kind { case a }\nstruct A { var kind: [Kind] }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: Kind is written enum Kind; \(wrongEnum("Kind"))"
    ),
    (
      "typealias Name = String\nstruct A { var name: Name }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: the typealias Name is at the schema's top level, where nothing reads it; \(topRule); take it out"
    ),
    (
      "struct A { var pair: (Int, Int) }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.pair has type (Int, Int), which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var name: Optional<String> }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.name has type Optional<String>, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var name: Swift.String }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.name has type Swift.String, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var name: String! }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.name has type String!, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var count }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.count has no type written after its own name; write it (var count: Int)"
    ),
    (
      "struct A { @Clamped var count: Int }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.count has the attribute @Clamped; a field is written var count: Type alone"
    ),
    (
      "struct A<T> { var item: String }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A is written with generic parameters, A<T>; take <T> out and write each field's own type"
    ),
    (
      "struct A { lazy var name: String = \"\" }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.name is written with lazy; a field is written var name: Type, and the generated type makes it public"
    ),
    (
      "struct A {\n#if DEBUG\nvar name: String\n#endif\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A has members under #if; \(memberRule); write what it holds with no #if"
    ),
    (
      "struct A { var a: String }\nextension A { init(from decoder: Decoder) throws { a = \"\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: the extension of A is at the schema's top level, where nothing reads it; \(topRule); take it out, and declare a CodingKeys enum inside its struct"
    ),
    (
      "struct A { var a: String\n func encode(to encoder: Encoder) throws {} }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A has the function encode; \(memberRule); take it out"
    ),
    (
      "struct A { var a: String; typealias CodingKeys = Keys }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A names its CodingKeys by a typealias; declare enum CodingKeys: String, CodingKey in the struct"
    ),
    (
      "struct A { var a: String; enum CodingKeys: Int, CodingKey { case a = 1 } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A's CodingKeys is not an enum of String raw values; write enum CodingKeys: String, CodingKey"
    ),
    (
      "import Foundation\nstruct A { var at: Date }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type Date; a time is a field of type Date?, nil for no time"
    ),
    (
      "import Foundation\nstruct A { var at: Foundation.Date }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type Foundation.Date, which the apps cannot read; \(typeRule)"
    ),
    (
      "import Foundation\nstruct A { var at: [Date?] }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type [Date?], a list of times, which the apps cannot read; write a list of a schema struct that holds the Date?"
    ),
    (
      "import Foundation\nstruct A { var at: [Date]? }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type [Date]?, a list of times, which the apps cannot read; write a list of a schema struct that holds the Date?"
    ),
    (
      "import Foundation\nstruct A { var at: Date?? }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type Date??, an optional of an optional, which JSON cannot tell from an optional; write Date?"
    ),
    (
      "struct A { var a: String; var b: String; enum CodingKeys: String, CodingKey { case a } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.b has no case in A's CodingKeys, so it is not on the wire; give it a case, or take it out of the schema struct"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a; case b } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A's CodingKeys has a case b, and A has no field b; take the case out or declare var b"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"a\\(1)\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a's case in CodingKeys has the raw value \"a\\(1)\"; write one string literal with no backslash and no interpolation"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"a\\tb\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a's case in CodingKeys has the raw value \"a\\tb\"; write one string literal with no backslash and no interpolation"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"$a\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a's JSON name \"$a\" is empty or holds a quote or a dollar sign; write a name that is not empty and holds neither"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a's JSON name \"\" is empty or holds a quote or a dollar sign; write a name that is not empty and holds neither"
    ),
    (
      "struct A { var long: Long }\nstruct Long {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: a schema struct is named Long, a name the generated files use; give it another name"
    ),
    (
      "struct A { var a: [String: Int }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1:31: expected ']' to end dictionary type"
    ),
    (
      "struct A { let kind: String }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.kind is written with let; a field is written var kind: Type"
    ),
    (
      "struct A { private var secret: Bool }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.secret is written with private; a field is written var secret: Type, and the generated type makes it public"
    ),
    (
      "struct A { var count: Int { didSet { print(count) } } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.count has an observer, which the generated type would not have; write var count: Type alone"
    ),
    (
      "import Foundation\nstruct A { var at: Foundation.Date? }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type Foundation.Date?, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var b: B }\nstruct B {\n  var a: String\n  var n: Int32\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:4: B.n has type Int32, and no schema struct or enum Int32 is declared; \(typeRule)"
    ),
    (
      "struct A { var count: Int { willSet { print(newValue) } } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.count has an observer, which the generated type would not have; write var count: Type alone"
    ),
    (
      "struct A {\n  var a: String\n  private(set) var b: String\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b is written with private(set); a field is written var b: Type, and the generated type makes it public"
    ),
    (
      "struct A {\n  var a: String\n  let b: String\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b is written with let; a field is written var b: Type"
    ),
    (
      "struct A {\n  var a: String\n  var b: String = \"\"\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b has an initial value; take it out: a missing key is never read as a value, and a field that may be left out is T?"
    ),
    (
      "struct A {\n  var a: String\n  static var b: String\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A has the static property b; \(memberRule); take it out"
    ),
    (
      "struct A {\n  var a: String\n  var b: String { a }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A has the computed property b; \(memberRule); take it out"
    ),
    (
      "struct A {\n  var a: String,\n    b: Missing\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b has type Missing, and no schema struct or enum Missing is declared; \(typeRule)"
    ),
    (
      "struct A {\n  var a: String\n  var a: Int\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.a is declared here and at \(fixtureFolder)Wire/A.swift:3; take one out"
    ),
    (
      "struct A {\n  var a: String\n  var CodingKeys: Int\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.CodingKeys begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case codingKeys = \"CodingKeys\")"
    ),
    (
      "struct A {\n  var a: String\n  @Clamped var b: Int\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b has the attribute @Clamped; a field is written var b: Type alone"
    ),
    (
      "struct A {\n  var a: String\n  var b\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b has no type written after its own name; write it (var b: Int)"
    ),
    (
      "struct A {\n  var a: String\n  var b: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"x\"\n    case b = \"x\"\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:6: A.a and A.b have one JSON name, \"x\"; give one another raw value in CodingKeys"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a\n    case b\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:5: A's CodingKeys has a case b, and A has no field b; take the case out or declare var b"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"$\"\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:4: A.a's JSON name \"$\" is empty or holds a quote or a dollar sign; write a name that is not empty and holds neither"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"\\(1)\"\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:4: A.a's case in CodingKeys has the raw value \"\\(1)\"; write one string literal with no backslash and no interpolation"
    ),
    (
      "\n@frozen\nstruct A<T> {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A is written with generic parameters, A<T>; take <T> out and write each field's own type"
    ),
    (
      "struct A { var kind: Kind }\nstruct Kind {}\nextension A {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: the extension of A is at the schema's top level, where nothing reads it; \(topRule); take it out, and declare a CodingKeys enum inside its struct"
    ),
    (
      "struct A { var kind: Kind }\n\nstruct Kind {}\nstruct Kind {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: the schema struct Kind is declared here and at \(fixtureFolder)Wire/A.swift:4; take one out"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a; var stringValue: String { \"x\" } } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A's CodingKeys has the member `var stringValue: String`; \(keysRule)"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a\n#if DEBUG\n    case a = \"debug_a\"\n#endif\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:5: A's CodingKeys has members under #if; \(keysRule)"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a(Int)\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:4: A's CodingKeys has the case a with an associated value; \(keysRule)"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey { case a = \"x\" }\n  enum CodingKeys: String, CodingKey { case a = \"y\" }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A declares CodingKeys here and at \(fixtureFolder)Wire/A.swift:4; take one out"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"x\"\n    case a = \"y\"\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:4: A's CodingKeys declares case a here and at \(fixtureFolder)Wire/A.swift:5; take one out"
    ),
    (
      "struct A { var prefix: API_PATH_PREFIX }\nstruct API_PATH_PREFIX {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: a schema struct is named API_PATH_PREFIX, a name the generated files use; give it another name"
    ),
    (
      "struct A { var prefix: pathPrefix }\nstruct pathPrefix {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: a schema struct is named pathPrefix; begin its name with a capital letter A to Z, PathPrefix"
    ),
  ])
  func generateRefusesWhatTheAppsCannotRead(source: String, want: String) {
    #expect(kotlin(held: ["A"], ["Wire/A.swift": source]) == want)
  }

  @Test func aFieldNamedAsASwiftKeywordHasBackticksWhereSwiftNeedsThem() throws {
    let config = withKotlin()
    let schema = [
      "ZZReach.swift": "enum Reach: SignedOut { struct Input { var a: [A] }; struct Output {} }",
      "A.swift":
        "import Foundation\nstruct A { var `in`: String; var `do`: String?; var `for`: Date?; var c: Int; var await: Bool; var `inout`: Int }",
    ]
    let written = try #require(try generate(config, schema: schema)[apiFile])
    for line in [
      "        public var `in`: String\n", "            `in`: String,\n",
      "            self.`in` = `in`\n",
      "            case `in` = \"in\"\n",
      "        self.`in` = try c.decode(String.self, forKey: .`in`)\n",
      "        public var `await`: Bool\n", "            self.`await` = `await`\n",
      "        self.`await` = try c.decode(Bool.self, forKey: .`await`)\n",
      "            `inout`: Int\n",
      "        self.`inout` = try c.decode(Int.self, forKey: .`inout`)\n",
      "        try c.encode(self.`in`, forKey: .`in`)\n",
      "        try c.encodeIfPresent(self.`do`, forKey: .`do`)\n",
      "        try c.encode(time: self.`for`, forKey: .`for`)\n",
      "        try c.encode(self.c, forKey: .c)\n",
    ] {
      #expect(written.contains(line), "\(line)")
    }
  }

  @Test(arguments: [
    ("Is", "`is`", "`is`"), ("Default", "`default`", "default"), ("Init", "`init`", "init"),
    ("When", "when", "`when`"), ("Get", "get", "get"),
  ])
  func aMethodNamedAsAReservedWordHasItsFunctionBetweenBackticks(
    method: String, swift: String, kotlin: String
  ) throws {
    let config = withKotlin()
    let written = try generate(
      config, schema: ["A.swift": "enum \(method): SignedIn \(heldTypes)"])
    let swiftText = try #require(written[apiFile])
    let kotlinText = try #require(written[kotlinFile])
    #expect(
      swiftText.contains(
        "    public func \(swift)(_ input: API.\(method).Input) async throws(APICallError<Failure>) -> API.\(method).Output {\n        try await APICallError.answer(posting: input, to: \"\(method)\","
      ))
    #expect(
      kotlinText.contains(
        "suspend fun ApiSignedInTransport.\(kotlin)(input: \(method).Input): \(method).Output =\n    answer(\n"
      )
    )
  }

  @Test func generateRefusesAnIncompleteConfig() {
    var noFolder = withKotlin()
    noFolder.schemaFolder = ""
    var noSwift = withKotlin()
    noSwift.swiftFolder = ""
    var inSchema = withKotlin()
    inSchema.swiftFolder = fixtureFolder
    var noSourceRoot = withKotlin()
    noSourceRoot.kotlin?.sourceRoot = ""
    var noPackage = withKotlin()
    noPackage.kotlin?.package = ""
    let noSwiftRefusal =
      "OneRPC: swiftFolder is \"\"; write the folder API.generated.swift goes to, \"Sources/API/\""
    #expect(
      refusal(of: noFolder)
        == "OneRPC: schemaFolder is \"\"; write the schema's folder, \"Schema/\"")
    #expect(refusal(of: noSwift) == noSwiftRefusal)
    #expect(
      refusal(of: noSourceRoot)
        == "OneRPC: kotlin.sourceRoot is \"\"; write the Kotlin source root, \"android/app/src/main/java/\""
    )
    #expect(
      refusal(of: noPackage)
        == "OneRPC: kotlin.package is \"\"; write the package Api.generated.kt declares, \"app.api\""
    )
    #expect(
      refusal(of: inSchema)
        == "OneRPC: swiftFolder \"\(fixtureFolder)\" is inside schemaFolder \"\(fixtureFolder)\", where its file would be read as schema; write a folder the server and the apps compile"
    )
    var missing = withKotlin()
    missing.schemaFolder = "Missing/"
    #expect {
      _ = try generate(missing, root: root)
    } throws: { error in
      "\(error)"
        == "OneRPC: schemaFolder \"Missing/\" is no folder under root \(root.path); write the schema's folder relative to root"
    }
    var missingAndNoSwift = missing
    missingAndNoSwift.swiftFolder = ""
    #expect {
      _ = try generate(missingAndNoSwift, root: root)
    } throws: { error in
      "\(error)" == noSwiftRefusal
    }
    var noSlash = withKotlin()
    noSlash.schemaFolder = "Schema"
    #expect(
      refusal(of: noSlash)
        == "OneRPC: schemaFolder \"Schema\" does not end in /; write the schema's folder, \"Schema/\""
    )
    var dotted = withKotlin()
    dotted.swiftFolder = "./" + fixtureFolder
    #expect(
      refusal(of: dotted)
        == "OneRPC: swiftFolder \"./\(fixtureFolder)\" is inside schemaFolder \"\(fixtureFolder)\", where its file would be read as schema; write a folder the server and the apps compile"
    )
  }

  @Test func aSwiftFolderInAFolderOfTheSchemaFolderIsRefusedAsInsideIt() {
    var config = withKotlin()
    config.swiftFolder = fixtureFolder + "Generated/"
    #expect(
      refusal(of: config)
        == "OneRPC: swiftFolder \"\(fixtureFolder)Generated/\" is inside schemaFolder \"\(fixtureFolder)\", where its file would be read as schema; write a folder the server and the apps compile"
    )
  }

  @Test func aServerFolderInsideTheSchemaFolderIsRefused() {
    var config = withKotlin()
    config.server = Server(folder: fixtureFolder + "Server/", apiModule: "API")
    #expect(
      refusal(of: config)
        == "OneRPC: server.folder \"\(fixtureFolder)Server/\" is inside schemaFolder \"\(fixtureFolder)\", where its file would be read as schema; write a folder the server alone compiles"
    )
  }

  @Test(arguments: ["ios/App/", "./ios/App/", "ios/Server/../App/"])
  func aServerFolderThatIsTheSwiftFolderIsRefused(folder: String) {
    var config = withKotlin()
    config.server = Server(folder: folder, apiModule: "NotesAPI")
    #expect(
      refusal(of: config)
        == "OneRPC: server.folder \"\(folder)\" is swiftFolder, which the apps compile; write the folder of a server's module that imports NotesAPI"
    )
  }

  @Test(arguments: ["ios/App/Server/", "ios/App/./Generated/Server/", "ios/Other/../App/Server/"])
  func aServerFolderInsideTheSwiftFolderIsRefused(folder: String) {
    var config = withKotlin()
    config.server = Server(folder: folder, apiModule: "NotesAPI")
    #expect(
      refusal(of: config)
        == "OneRPC: server.folder \"\(folder)\" is inside swiftFolder \"ios/App/\", which the apps compile with its subfolders; write the folder of a server's module that imports NotesAPI"
    )
  }

  @Test(arguments: ["ios/", "./", "ios/App/../"])
  func aSwiftFolderInsideTheServerFolderIsRefused(folder: String) {
    var config = withKotlin()
    config.server = Server(folder: folder, apiModule: "NotesAPI")
    #expect(
      refusal(of: config)
        == "OneRPC: swiftFolder \"ios/App/\" is inside server.folder \"\(folder)\", whose module would compile API.generated.swift a second time; write the folder of the module NotesAPI, which the server and the apps compile"
    )
  }

  @Test(arguments: ["ios/AppServer/", "ios/Server/", "ios/App/../Server/"])
  func aServerFolderBesideTheSwiftFolderIsTaken(folder: String) throws {
    var config = withKotlin()
    config.server = Server(folder: folder, apiModule: "NotesAPI")
    let schema = ["A.swift": "enum PutNote: SignedIn \(heldTypes)"]
    let files = try generate(config, schema: schema)
    #expect(files.keys.contains(folder + "API.server.generated.swift"))
  }

  @Test func aSchemaFolderOfDotDotAloneHoldsAFolderThatLeavesRootByAsManyDotDot() {
    var config = withKotlin()
    config.schemaFolder = "../"
    config.swiftFolder = "../API/"
    #expect(
      refusal(of: config)
        == "OneRPC: swiftFolder \"../API/\" is inside schemaFolder \"../\", where its file would be read as schema; write a folder the server and the apps compile"
    )
  }

  @Test func aServerWritesItsFileBesideTheOthersAndNilWritesNone() throws {
    let schema = [
      "A.swift": "enum PutNote: SignedIn \(heldTypes)\nenum ListShelves: SignedOut \(heldTypes)"
    ]
    var config = withKotlin()
    #expect(try generate(config, schema: schema).keys.sorted() == [kotlinFile, apiFile])
    config.server = Server(folder: "Sources/Server/", apiModule: "NotesAPI")
    let files = try generate(config, schema: schema)
    #expect(files.keys.sorted() == [serverFile, kotlinFile, apiFile])
    let server = try #require(files[serverFile])
    #expect(server.contains("\npublic import NotesAPI\n"), "the server's file is\n\(server)")
    for function in ["putNote", "listShelves"] {
      #expect(
        server.contains("    func \(function)(_ input: API."), "the server's file is\n\(server)")
    }
  }

  @Test(arguments: [
    ("/v1/", "v1/"), ("v1", "v1/"), ("/v1", "v1/"), ("v1//", "v1/"), ("api//v1/", "api/v1/"),
  ])
  func generateRefusesAPathPrefixWithTheOneWayToWriteIt(prefix: String, written: String) {
    var config = withKotlin()
    config.pathPrefix = prefix
    #expect(
      refusal(of: config)
        == "OneRPC: pathPrefix \"\(prefix)\" is written \"\(written)\": relative to the server's base URL, each folder ending in a slash"
    )
  }

  @Test(arguments: [("v\"1/", "v\"1"), ("a/../b/", ".."), ("./", "."), ("v 1/", "v 1")])
  func generateRefusesAPathPrefixWithAFolderThatIsNoName(prefix: String, folder: String) {
    var config = withKotlin()
    config.pathPrefix = prefix
    #expect(
      refusal(of: config)
        == "OneRPC: pathPrefix \"\(prefix)\" has the folder \"\(folder)\"; a folder of it is letters, digits, - _ and ."
    )
  }

  private static let methodRule =
    "a method is written enum Name: SignedIn (or : SignedOut, or : Get), and holds struct Input and struct Output, nothing else"

  private static let whoCalls =
    "a method says who calls it, enum Put: SignedIn (or : SignedOut, or : Get)"

  private static let methodsOwn =
    "a method or a method's own Input or Output, which no field holds; declare what two methods hold as a schema struct at the top level"

  private static let inheritsNothing =
    "write : Error alone on the error body, : Document alone on a document and nothing on another struct, as the generated type is Codable, Hashable and Sendable already"

  private static let partInheritsNothing =
    "take it out, a method's own Input and Output inherit nothing, as the generated type is Codable, Hashable and Sendable already"

  private static func unreached(_ name: String) -> String {
    "is declared and no method or document reaches it; hold it in a field of a method's Input or Output or of a document, write it struct \(name): Document if it is a JSON document of its own, or take it out"
  }

  @Test(arguments: [
    (
      "struct A {}",
      "OneRPC: no method is declared under \(fixtureFolder); a method is written enum Name: SignedIn { struct Input { … }; struct Output { … } }, or SignedOut, or Get with an Output alone"
    ),
    (
      "enum Put { struct Input {}; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put is written enum Put; \(whoCalls)"
    ),
    (
      "\nenum Put: String { case a }",
      "OneRPC: no method is declared under \(fixtureFolder); a method is written enum Name: SignedIn { struct Input { … }; struct Output { … } }, or SignedOut, or Get with an Output alone"
    ),
    (
      "enum Put: SignedIn, Get \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: Put is written enum Put: SignedIn, Get; \(whoCalls)"
    ),
    (
      "enum Put: SignedIn { struct Input {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put declares no struct Output; a method's answer is written struct Output { … } inside it, with no fields when it answers nothing"
    ),
    (
      "enum Put: SignedOut { struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put declares no struct Input; what a method takes is written struct Input { … } inside it, with no fields when it takes nothing"
    ),
    (
      "enum Put: Get {\n  struct Input {}\n  struct Output {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:2: Put is a Get, which is sent with no body, and declares struct Input; take the Input out, or write enum Put: SignedOut"
    ),
    (
      "enum Put: SignedIn {\n  struct Input {}\n  struct Output {}\n  struct Extra {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:4: Extra is declared inside Put; declare it at the top level"
    ),
    (
      "enum Put: SignedIn {\n  case draft\n  struct Input {}\n  struct Output {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:2: Put has a case; \(methodRule); take it out"
    ),
    (
      "enum Put: SignedIn {\n  struct Input {}\n  struct Input {}\n  struct Output {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:2: Put declares struct Input here and at \(fixtureFolder)A.swift:3; take one out"
    ),
    (
      "enum Put<T>: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: Put is written with generic parameters, Put<T>; take <T> out"
    ),
    (
      "enum Put: SignedIn \(emptyTypes)\nenum Put: SignedOut \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: the method Put is declared here and at \(fixtureFolder)A.swift:2; take one out"
    ),
    (
      "enum put: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: a method is named put; begin its name with a capital letter A to Z, Put"
    ),
    (
      "enum API: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: a method is named API, a name the generated files use; give it another name"
    ),
    (
      "enum `Self`: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: a method is named `Self`, a word Swift reserves; give it another name"
    ),
    (
      "struct Put {}\nenum Put: SignedIn { struct Input { var p: [Put] }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:2: Put is a method here and a schema struct at \(fixtureFolder)A.swift:1; the generated files hold both under one name, so give one another name"
    ),
    (
      "enum Put: SignedIn {\n  struct Input: Error {}\n  struct Output {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:2: Put.Input is written : Error; \(partInheritsNothing)"
    ),
    (
      "struct A: Error {}\nstruct B: Error {}\nenum Put: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: A is written : Error here and another schema struct at \(fixtureFolder)A.swift:2 and at \(fixtureFolder)ZZZError.swift:1; the schema has one error body, so take : Error off one"
    ),
    (
      "enum Put: SignedIn { struct Input { var o: Put.Output }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put.Input.o has type Put.Output, \(methodsOwn)"
    ),
    (
      "enum Put: SignedIn { struct Input { var o: [String: Put.Output] }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put.Input.o has type [String: Put.Output], \(methodsOwn)"
    ),
    (
      "enum Put: SignedIn { struct Input { var o: Other.Inputs }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put.Input.o has type Other.Inputs, which the apps cannot read; \(typeRule)"
    ),
    (
      "enum Put: SignedIn { struct Input { var o: [Foo.InputStream] }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put.Input.o has type [Foo.InputStream], which the apps cannot read; \(typeRule)"
    ),
    (
      "enum Put: SignedIn { struct Input { var o: Output }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put.Input.o has type Output, \(methodsOwn)"
    ),
    (
      "enum Put: SignedIn { struct Input { var next: [Put] }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put.Input.next has type [Put], \(methodsOwn)"
    ),
    (
      "enum Put: SignedIn \(emptyTypes)\nextension Put.Input { enum CodingKeys: String, CodingKey { case a } }",
      "OneRPC: \(fixtureFolder)A.swift:2: the extension of Put.Input is at the schema's top level, where nothing reads it; \(topRule); take it out, and declare a CodingKeys enum inside its struct"
    ),
    (
      "enum Put: SignedIn \(emptyTypes)\n\nextension Put {}",
      "OneRPC: \(fixtureFolder)A.swift:3: the extension of Put is at the schema's top level, where nothing reads it; \(topRule); take it out, and declare a CodingKeys enum inside its struct"
    ),
    (
      "enum Café: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: a method is named Café; its name is its path, so it is ASCII letters, digits and _"
    ),
    (
      "enum Scope {\n  enum Put: SignedIn \(emptyTypes)\n}",
      "OneRPC: \(fixtureFolder)A.swift:1: Scope is written enum Scope; \(wrongEnum("Scope"))\nOneRPC: \(fixtureFolder)A.swift:2: Put is declared inside Scope; declare it at the top level"
    ),
    (
      "struct Put: SignedIn { var a: String }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put is a struct written : SignedIn; a method is an enum, enum Put: SignedIn (or : SignedOut, or : Get)"
    ),
    (
      "struct E: Swift.Error {}\nenum Put: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: E is written : Swift.Error; \(inheritsNothing)"
    ),
    (
      "struct A: Codable {}\nenum Put: SignedIn { struct Input { var a: [A] }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: A is written : Codable; \(inheritsNothing)"
    ),
    (
      "enum Put: SignedIn {\n  struct Input {\n    struct Body: Error {}\n    var b: [Body]\n  }\n  struct Output {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:3: Body is declared inside Put.Input; declare it at the top level"
    ),
  ])
  func generateRefusesAMethodThatIsNotWrittenAsOne(source: String, want: String) {
    #expect(refusal(of: withKotlin(), schema: ["A.swift": source], errorBody: true) == want)
  }

  @Test func aMethodsTypesAreWrittenInsideItAndAStructTheyHoldBesideIt() throws {
    let source = """
      struct Note { var id: String }
      struct Refused: Error { var code: String }
      enum PutNote: SignedIn {
        struct Input { var note: Note }
        struct Output {}
      }
      """
    let written = try generate(withKotlin(), schema: ["A.swift": source], errorBody: false)
    let swift = try #require(written[apiFile])
    let kotlin = try #require(written[kotlinFile])
    let nested = """
          public enum PutNote {
              public struct Input: Codable, Hashable, Sendable {
                  public var note: Note

                  public init(
                      note: Note
                  ) {
                      self.note = note
                  }

                  enum CodingKeys: String, CodingKey {
                      case note = "note"
                  }
              }
          }

      """
    #expect(swift.contains(nested), "the Swift file is\n\(swift)")
    for want in [
      "    public struct Note: Codable, Hashable, Sendable {\n",
      "    public struct Refused: Codable, Hashable, Sendable {\n",
    ] {
      #expect(swift.contains(want), "the Swift file is\n\(swift)")
    }
    let object = """
      public object PutNote {
        @Serializable
        public data class Input(
            @SerialName("note") public val note: Note,
        )
      }

      """
    #expect(kotlin.contains(object), "the Kotlin file is\n\(kotlin)")
    #expect(kotlin.contains("\n@Serializable\npublic data class Refused(\n"))
  }

  @Test func theStructWrittenErrorIsWhatAClientThrowsAndWhatAServersFailureGives() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let source = "struct Refused: Error { var code: String }\nenum Put: SignedIn \(emptyTypes)"
    let written = try generate(config, schema: ["A.swift": source], errorBody: false)
    for (file, want) in [
      (apiFile, "public typealias APIErrorBody = API.Refused\n"),
      (
        kotlinFile,
        "public class ApiRefused(\n    public val method: String,\n    public val status: Int,\n    public val error: Refused,\n) :"
      ),
      (kotlinFile, "private val apiErrorBodySerializer = Refused.serializer()\n"),
    ] {
      let text = try #require(written[file])
      #expect(text.contains(want), "\(file) is\n\(text)")
    }
  }

  @Test func aSchemaWithTwoErrorBodiesIsRefusedWithWhereTheOtherIs() {
    let source = "struct Gone: Error { var code: String }\nenum Put: SignedIn \(emptyTypes)"
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": source], errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:1: Gone is written : Error here and another schema struct at \(fixtureFolder)ZZZError.swift:1; the schema has one error body, so take : Error off one"
    )
  }

  @Test func aFaultOfTheSchemaAsAWholeIsToldAfterEveryFaultOfAFile() {
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": "struct A {\n  var id: UUID\n}"]) == """
        OneRPC: \(fixtureFolder)A.swift:2: A.id has type UUID, and no schema struct or enum UUID is declared; \(Self.typeRule)
        OneRPC: no method is declared under \(fixtureFolder); a method is written enum Name: SignedIn { struct Input { … }; struct Output { … } }, or SignedOut, or Get with an Output alone
        OneRPC: no error body is declared under \(fixtureFolder); declare the one schema struct written : Error, which a response of another status than 200 holds: struct ErrorBody: Error { var code: String }
        """)
  }

  @Test func aSchemaWithNoErrorBodyIsRefused() {
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": "enum Put: SignedIn \(emptyTypes)"])
        == "OneRPC: no error body is declared under \(fixtureFolder); declare the one schema struct written : Error, which a response of another status than 200 holds: struct ErrorBody: Error { var code: String }"
    )
  }

  @Test func anErrorBodyWithNoFieldIsRefusedAndSoIsOneWrittenAsAnEnum() {
    #expect(
      refusal(
        of: withKotlin(),
        schema: ["A.swift": "struct E: Error {}\nenum Put: SignedIn \(emptyTypes)"])
        == "OneRPC: \(fixtureFolder)A.swift:1: E is the schema's error body and has no field that is always there; give it one, var code: String, so the {} of a proxy is not read as it"
    )
    #expect(
      refusal(
        of: withKotlin(),
        schema: ["A.swift": "enum E: Error { case gone }\nenum Put: SignedIn \(emptyTypes)"])
        == "OneRPC: \(fixtureFolder)A.swift:1: E is an enum written : Error; the schema's error body is a struct, struct E: Error { var code: String }"
    )
  }

  private static let noField =
    "is a document and has no field that is always there; give it one, var id: String, so {} is not read as it"

  private static let documentIsAStruct =
    "a document is a struct, struct D: Document { var field: Type }"

  @Test(arguments: [
    ("struct D: Document {}", "D \(noField)"),
    ("struct D: Document { var a: Int? }", "D \(noField)"),
    (
      "struct D: Document, Error { var a: Int }",
      "D is written : Document, Error; \(inheritsNothing)"
    ),
    (
      "struct D: Document, Codable { var a: Int }",
      "D is written : Document, Codable; \(inheritsNothing)"
    ),
    (
      "struct D: Document { var json: String }",
      "D.json is a property; the generated document has a function json() of its own, so give it another name"
    ),
    ("enum D: Document { case a }", "D is an enum written : Document; \(documentIsAStruct)"),
    ("class D: Document {}", "D is a class written : Document; \(documentIsAStruct)"),
    ("struct D { var a: Int }", "D \(unreached("D"))"),
  ])
  func aDocumentThatIsNotAStructWrittenDocumentAloneWithAFieldIsRefused(
    source: String, want: String
  ) {
    let schema = ["A.swift": source, "B.swift": "enum Put: SignedIn \(emptyTypes)"]
    #expect(
      refusal(of: withKotlin(), schema: schema, errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:1: \(want)")
  }

  @Test(arguments: ["Input", "Output"])
  func aMethodsOwnInputOrOutputWrittenDocumentIsRefused(part: String) {
    let other = part == "Input" ? "Output" : "Input"
    let source =
      "enum Put: SignedIn { struct \(part): Document { var a: Int }; struct \(other) {} }"
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": source], errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:1: Put.\(part) is written : Document; \(Self.partInheritsNothing)"
    )
  }

  @Test func aSchemaOfDocumentsAloneIsRefusedAsOneWithNoMethod() {
    #expect(
      refusal(
        of: withKotlin(), schema: ["A.swift": "struct D: Document { var a: Int }"], errorBody: true)
        == "OneRPC: no method is declared under \(fixtureFolder); a method is written enum Name: SignedIn { struct Input { … }; struct Output { … } }, or SignedOut, or Get with an Output alone"
    )
  }

  /// What a document holds is written as the structs a method holds are, and only a document has json().
  @Test func aDocumentIsWrittenWithWhatItHoldsAndWithNoMethod() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let source =
      "struct Catalog: Document { var albums: [Album] }\nstruct Album { var json: String }\nenum Put: SignedIn \(emptyTypes)"
    let written = try generate(config, schema: ["A.swift": source])
    let swift = try #require(written[apiFile])
    let kotlin = try #require(written[kotlinFile])
    let server = try #require(written[serverFile])
    for want in [
      "    public struct Catalog: Codable, Hashable, Sendable {\n",
      "    public struct Album: Codable, Hashable, Sendable {\n",
      """
      extension API.Catalog {
          /// The document as JSON, its keys sorted: the same bytes for the same value each time. It throws an
          /// EncodingError for a value JSON cannot hold, a Double or a time that is no number.
          public func json() throws -> Foundation.Data {
              try APIWire.encoder.encode(self)
          }
      }

      """,
    ] {
      #expect(swift.contains(want), "the Swift file is\n\(swift)")
    }
    #expect(swift.components(separatedBy: "func json()").count == 2)
    #expect(kotlin.contains("\npublic data class Catalog(\n"), "the Kotlin file is\n\(kotlin)")
    #expect(kotlin.contains("\npublic data class Album(\n"), "the Kotlin file is\n\(kotlin)")
    #expect(!server.contains("Catalog"), "the server's file is\n\(server)")
  }

  /// The markers name no type of the generated files, so a struct may take their names.
  @Test func aDocumentIsHeldByAMethodAndByAnotherDocumentAndAStructMayBeNamedDocument() throws {
    let source = """
      enum Put: SignedIn { struct Input { var page: Page }; struct Output {} }
      struct Page: Document { var id: String }
      struct Document: Document { var pages: [Page] }
      """
    let swift = try #require(generate(withKotlin(), schema: ["A.swift": source])[apiFile])
    for name in ["Page", "Document"] {
      let function = "extension API.\(name) {\n    /// The document as JSON"
      #expect(swift.contains(function), "the Swift file is\n\(swift)")
    }
  }

  @Test(arguments: ["Document", "Get", "SignedIn"])
  func aStructOrAMethodMayHaveAMarkersName(name: String) throws {
    let page = "struct Page: Document { var id: String }\n"
    let held = "struct \(name) { var id: String }\n"
    let holder = "enum Put: SignedIn { struct Input { var held: \(name) }; struct Output {} }"
    let ofStruct = try #require(
      generate(withKotlin(), schema: ["A.swift": page + held + holder])[apiFile])
    #expect(ofStruct.contains("    public struct \(name): Codable, Hashable, Sendable {\n"))
    let method = "enum \(name): SignedIn \(heldTypes)"
    let ofMethod = try #require(
      generate(withKotlin(), schema: ["A.swift": page + method])[apiFile])
    #expect(ofMethod.contains("    public enum \(name) {\n"))
    for swift in [ofStruct, ofMethod] {
      #expect(swift.contains("extension API.Page {\n    /// The document as JSON"))
    }
  }

  @Test func anEnumOfKnownValuesIsATypeThatKeepsAnyStringWithAConstantForEachCase() throws {
    let source = """
      /// Who signs the caller in.
      enum Provider: String {
        /// The default.
        case google, apple
        case line = "LINE Login"
        // Not in a generated file.
        case `default` = #"none yet"#, `in`
      }
      struct Link {
        var provider: Provider
        var others: [Provider]
        var last: Provider?
        var rows: [[Provider?]]?
        var at: Date?
      }
      """
    let schema = reaching(["Link"]).merging(["A.swift": source]) { $1 }
    var config = withKotlin()
    let written = try generate(config, schema: schema)
    let (swift, kotlin) = (try #require(written[apiFile]), try #require(written[kotlinFile]))
    for want in [
      """
          /// Who signs the caller in.
          public struct Provider: RawRepresentable, Codable, Hashable, Sendable {
              public let rawValue: String

              public init(rawValue: String) {
                  self.rawValue = rawValue
              }

              /// The default.
              public static let google = Provider(rawValue: "google")
              /// The default.
              public static let apple = Provider(rawValue: "apple")
              public static let line = Provider(rawValue: "LINE Login")
              public static let `default` = Provider(rawValue: "none yet")
              public static let `in` = Provider(rawValue: "in")

              /// Every constant above, in the schema's order.
              public static let known: [Provider] = [.google, .apple, .line, .`default`, .`in`]
          }

      """,
      "            provider: Provider,\n            others: [Provider],\n            last: Provider? = nil,\n            rows: [[Provider?]]? = nil,\n",
      "        self.provider = try c.decode(API.Provider.self, forKey: .provider)\n",
      "        self.others = try c.decode([API.Provider].self, forKey: .others)\n",
      "        self.last = try c.decodeIfPresent(API.Provider.self, forKey: .last)\n",
      "        self.rows = try c.decodeIfPresent([[API.Provider?]].self, forKey: .rows)\n",
      "        try c.encode(self.provider, forKey: .provider)\n",
    ] {
      #expect(swift.contains(want), "the Swift file has no\n\(want)in\n\(swift)")
    }
    let provider = """
      /** Who signs the caller in. */
      @JvmInline
      @Serializable
      public value class Provider(public val rawValue: String) {
        public companion object {
          /** The default. */
          public val google: Provider = Provider("google")
          /** The default. */
          public val apple: Provider = Provider("apple")
          public val line: Provider = Provider("LINE Login")
          public val default: Provider = Provider("none yet")
          public val `in`: Provider = Provider("in")

          /** Every constant above, in the schema's order. */
          public val known: List<Provider> = listOf(google, apple, line, default, `in`)
        }
      }

      """
    #expect(kotlin.contains(provider), "the Kotlin file is\n\(kotlin)")
    for want in [
      "val provider: Provider,\n",
      "val others: List<Provider>,\n", "val last: Provider? = null,\n",
      "val rows: List<List<Provider?>>? = null,\n",
    ] {
      #expect(kotlin.contains(want), "the Kotlin file has no \(want)")
    }
    config.kotlin?.visibility = .internal
    let closed = try #require(try generate(config, schema: schema)[kotlinFile])
    #expect(
      closed.contains(provider.replacing("public value class", with: "internal value class")),
      "the Kotlin file is\n\(closed)")
  }

  @Test(arguments: [
    "enum Put: SignedIn { struct Input { var kind: Kind }; struct Output {} }",
    "enum Put: SignedIn { struct Input {}; struct Output { var kinds: [Kind] } }",
    "struct Page: Document { var kind: Kind }\nenum Put: SignedIn \(emptyTypes)",
    "struct E: Error { var kind: Kind }\nenum Put: SignedIn \(emptyTypes)",
  ])
  func anEnumOfKnownValuesIsHeldByAMethodADocumentAndTheErrorBody(source: String) throws {
    let written = try generate(
      withKotlin(), schema: ["A.swift": "enum Kind: String { case a }\n" + source],
      errorBody: !source.contains(": Error"))
    let swift = try #require(written[apiFile])
    #expect(swift.contains("    public struct Kind: RawRepresentable, "))
  }

  private static func written(_ extra: String) -> String {
    "Kind is written with \(extra); an enum of known values is written enum Kind: String { case a, b } alone, and the generated type is public"
  }

  private static let casesAlone =
    "an enum of known values holds cases alone, each written case name or case name = \"wire_value\""

  private static func noConstant(_ example: String) -> String {
    "is no name of a constant in both languages; begin it with a small letter a to z, then ASCII letters, digits and _, and write its wire value beside it (\(example))"
  }

  private static let onePlainString =
    "write one string literal with no backslash and no interpolation"

  @Test(arguments: [
    (
      "enum Kind: String {}",
      "Kind has no case; give it one for each value known today, case name or case name = \"wire_value\", or write its fields as String and take it out"
    ),
    (
      "enum Kind: String { case a(Int) }",
      "Kind is written enum Kind: String and its case a holds a value; known values hold none, enum Kind: String { case a, b }, and an enum of structs is written with no : String, enum Kind { case a(Struct), b(Other) }"
    ),
    (
      "enum Kind: String { case a, a }",
      "Kind declares case a here and at \(fixtureFolder)A.swift:1; take one out"
    ),
    (
      "enum Kind: String { case a, b = \"a\" }",
      "Kind.a and Kind.b have one wire value, \"a\"; take one out"
    ),
    ("enum Kind: String { case a; func f() {} }", "Kind has the function f; \(casesAlone)"),
    (
      "enum Kind: String { case a; static let b = 1 }",
      "Kind has the member `static let b = 1`; \(casesAlone)"
    ),
    (
      "enum Kind: String { case a; @available(*, deprecated) case b }",
      "Kind has a case written with @available(*, deprecated); \(casesAlone)"
    ),
    (
      "enum Kind: String { case a; struct Held {} }",
      "Held is declared inside Kind; declare it at the top level"
    ),
    ("enum Kind<T>: String { case a }", written("<T>")),
    ("@frozen enum Kind: String { case a }", written("@frozen")),
    ("public enum Kind: String { case a }", written("public")),
    (
      "enum Kind: String, Codable { case a }",
      "Kind is written enum Kind: String, Codable; \(wrongEnum("Kind"))"
    ),
    ("enum Kind: Int { case a }", "Kind is written enum Kind: Int; \(wrongEnum("Kind"))"),
    (
      "enum Kind: String { case a = \"\" }",
      "Kind.a has the wire value \"\", which is no value; take the case out, and write a field that may have none as Kind?"
    ),
    (
      "enum Kind: String { case a = \"$a\" }",
      "Kind.a has the wire value \"$a\", which holds a quote or a dollar sign; take the case out: a value with no case is read and kept all the same"
    ),
    (
      "enum Kind: String { case a = \"a\\tb\" }",
      "Kind.a has the raw value \"a\\tb\"; \(onePlainString)"
    ),
    (
      "enum Kind: String { case a = \"a\\(1)\" }",
      "Kind.a has the raw value \"a\\(1)\"; \(onePlainString)"
    ),
    ("enum Kind: String { case Google }", "Kind.Google \(noConstant("case google = \"Google\""))"),
    (
      "enum Kind: String { case `2fa` }", "Kind.2fa \(noConstant("case name = \"2fa\""))"
    ),
    ("enum Kind: String { case 筆記 }", "Kind.筆記 \(noConstant("case name = \"筆記\""))"),
    (
      "enum Kind: String { case rawValue }",
      "Kind.rawValue is a case; the generated type has a rawValue of its own, so give it another name and write its wire value beside it (case name = \"rawValue\")"
    ),
    (
      "enum Kind: String { case known }",
      "Kind.known is a case; the generated type has a list known of its own, so give it another name and write its wire value beside it (case name = \"known\")"
    ),
    (
      "enum Kind: String { case `self` }",
      "Kind.self is a case; Swift reads a type's .self as the type, so give it another name and write its wire value beside it (case name = \"self\")"
    ),
    (
      "enum Kind: String { case none }",
      "Kind.none is a case; Swift reads .none of an optional field as the optional's own, so give it another name and write its wire value beside it (case name = \"none\")"
    ),
    (
      "enum Kind: String { case some = \"x\" }",
      "Kind.some is a case; Swift reads .some of an optional field as the optional's own, so give it another name and write its wire value beside it (case name = \"x\")"
    ),
  ])
  func anEnumOfKnownValuesThatIsNotCasesOfPlainStringsIsRefused(source: String, want: String) {
    #expect(
      kotlin(held: ["Kind"], ["A.swift": source]) == "OneRPC: \(fixtureFolder)A.swift:1: \(want)")
  }

  @Test(arguments: [
    (
      "enum Put: SignedIn {\n  struct Input { var kind: Kind }\n  enum Kind: String { case a }\n  struct Output {}\n}",
      "3: Kind is declared inside Put; declare it at the top level, enum Kind: String { case a, b }"
    ),
    (
      "enum Put: SignedIn {\n  struct Input {\n    var kind: Kind\n    enum Kind { case a }\n  }\n  struct Output {}\n}",
      "4: Kind is declared inside Put.Input; declare it at the top level, enum Kind: String { case a, b }"
    ),
    (
      "enum Put: SignedIn \(emptyTypes)\nenum Kind: String { case a }",
      "2: Kind is declared and no method or document reaches it; hold it in a field of a method's Input or Output or of a document, or take it out"
    ),
    (
      "enum Put: SignedIn { struct Input { var kind: Kind }; struct Output {} }\nenum Kind: String { case a }\nstruct Kind {}",
      "2: the enum Kind is declared here and at \(fixtureFolder)A.swift:3; take one out"
    ),
    (
      "enum Put: SignedIn { struct Input { var put: [Put] }; struct Output {} }\nenum Put: String { case a }",
      "1: Put is a method here and an enum at \(fixtureFolder)A.swift:2; the generated files hold both under one name, so give one another name"
    ),
    (
      "enum Put: SignedIn { struct Input { var long: Long }; struct Output {} }\nenum Long: String { case a }",
      "2: an enum is named Long, a name the generated files use; give it another name"
    ),
    (
      "enum Put: SignedIn { struct Input { var kind: kind }; struct Output {} }\nenum kind: String { case a }",
      "2: an enum is named kind; begin its name with a capital letter A to Z, Kind"
    ),
    (
      "enum Put: SignedIn { struct Input { var kind: Kind }; struct Output {} }\nenum Kind: String {\n  case a\n#if DEBUG\n  case b\n#endif\n}",
      "4: Kind has members under #if; \(casesAlone)"
    ),
  ])
  func anEnumOfKnownValuesIsDeclaredNamedAndReachedAsASchemaStructIs(source: String, want: String) {
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": source], errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:\(want)")
  }

  @Test func theAPIFileWritesJSONWithOneEncoderWhichTheServersFileUses() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let written = try generate(config, schema: ["A.swift": "enum Put: SignedIn \(heldTypes)"])
    let swift = try #require(written[apiFile])
    #expect(swift.components(separatedBy: " JSONEncoder()\n").count == 2, "\(apiFile) is\n\(swift)")
    #expect(swift.contains("outputFormatting = [.sortedKeys, .withoutEscapingSlashes]\n"))
    let server = try #require(written[serverFile])
    #expect(!server.contains("JSONEncoder"), "\(serverFile) is\n\(server)")
    #expect(server.contains("try APIWire.encoder.encode(output)"), "\(serverFile) is\n\(server)")
  }

  @Test func anErrorBodyNamedAsAKotlinTypeParameterIsReadByItsOwnSerializer() throws {
    let source = "struct O: Error { var code: String }\nenum Put: SignedIn \(emptyTypes)"
    let written = try generate(withKotlin(), schema: ["A.swift": source], errorBody: false)
    let kotlin = try #require(written[kotlinFile])
    #expect(
      kotlin.contains("\nprivate val apiErrorBodySerializer = O.serializer()\n"),
      "the Kotlin file is\n\(kotlin)")
    #expect(kotlin.components(separatedBy: "O.serializer()").count == 2)
  }

  @Test func anEmptyPathPrefixIsTaken() throws {
    var config = withKotlin()
    config.pathPrefix = ""
    let swift = try #require(try generate(config, root: root)[apiFile])
    #expect(swift.contains("public static let pathPrefix = \"\"\n"))
  }

  @Test func theGeneratedFilesHoldThePathPrefixAsTheConfigWritesIt() throws {
    let written = try generate(withKotlin(), root: root)
    #expect(
      try #require(written[apiFile]).contains(
        "public static let pathPrefix = \"v1/\"\n"))
    #expect(
      try #require(written[kotlinFile]).contains(
        "\nprivate const val API_PATH_PREFIX = \"v1/\"\n"))
  }

  @Test func generateRefusesAPackageThatIsNoName() {
    var badPackage = withKotlin()
    badPackage.kotlin?.package = "app-api.1x"
    var reserved = withKotlin()
    reserved.kotlin?.package = "app.in"
    #expect(
      refusal(of: badPackage)
        == "OneRPC: kotlin.package \"app-api.1x\" is not names joined by dots, \"app.api\", each a letter then letters, digits and _, and no word Kotlin reserves"
    )
    #expect(
      refusal(of: reserved)
        == "OneRPC: kotlin.package \"app.in\" is not names joined by dots, \"app.api\", each a letter then letters, digits and _, and no word Kotlin reserves"
    )
  }

  @Test func writePutsTheThreeFilesAtTheirFixedNamesAndTheKotlinFileUnderItsPackagesFolders()
    throws
  {
    var config = withKotlin()
    config.kotlin = Kotlin(sourceRoot: "android/src/", package: "com.example.api")
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    try write(config, root: folder)
    let written = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
      .filter { $0.contains(".generated.") }.sorted()
    #expect(
      written == [
        "Sources/Server/API.server.generated.swift",
        "android/src/com/example/api/Api.generated.kt",
        "ios/App/API.generated.swift",
      ])
    let kotlin = try String(
      contentsOf: folder.appending(path: "android/src/com/example/api/Api.generated.kt"),
      encoding: .utf8)
    #expect(kotlin.contains("\npackage com.example.api\n"))
  }

  @Test func writeLeavesAHandWrittenFileOfTheSwiftFolderAsItIs() throws {
    let config = withKotlin()
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    let handWritten = folder.appending(path: "ios/App/Placeholder.swift")
    try FileManager.default.createDirectory(
      at: handWritten.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("// written by hand\n".utf8).write(to: handWritten)
    try write(config, root: folder)
    #expect(try String(contentsOf: handWritten, encoding: .utf8) == "// written by hand\n")
    #expect(FileManager.default.fileExists(atPath: folder.appending(path: apiFile).path))
  }

  @Test func staleFilesNamesAMissingFileAndOneThatDiffers() throws {
    let config = withKotlin()
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder + "Deep")
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    try Data("this is no Swift {".utf8).write(to: sources.appending(path: "notes.txt"))
    #expect(try staleFiles(config, root: folder) == [kotlinFile, apiFile])
    try write(config, root: folder)
    #expect(try staleFiles(config, root: folder) == [])
    try Data("// edited by hand\n".utf8).write(to: folder.appending(path: kotlinFile))
    #expect(try staleFiles(config, root: folder) == [kotlinFile])
    var swift = try Data(contentsOf: folder.appending(path: apiFile))
    swift[swift.count - 2] = UInt8(ascii: "!")
    try swift.write(to: folder.appending(path: apiFile))
    #expect(try staleFiles(config, root: folder) == [kotlinFile, apiFile])
  }

  @Test func staleFilesNamesEveryFileThatHoldsACommentTheSchemaChanged() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let schema = folder.appending(path: fixtureFolder + "A.swift")
    try FileManager.default.createDirectory(
      at: schema.deletingLastPathComponent(), withIntermediateDirectories: true)
    let source = { (comment: String) in
      Data(
        "/// \(comment)\nenum Put: SignedIn \(heldTypes)\nstruct E: Error { var code: String }".utf8
      )
    }
    try source("Puts it.").write(to: schema)
    try write(config, root: folder)
    #expect(try staleFiles(config, root: folder) == [])
    try source("Puts it twice.").write(to: schema)
    #expect(try staleFiles(config, root: folder) == [serverFile, kotlinFile, apiFile])
  }

  @Test func aSchemasCommentIsOnEachDeclarationAnAgentReadsForWhatItIsOn() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let written = try generate(
      config,
      schema: [
        "A.swift": """
        /// A note.
        ///
        ///   Indented, and it ends with a \\
        struct Note {
          /// The id, not */ and /*.
          var id: String
        }
        /// Puts it.
        // Not in a generated file.
        /// Twice is once.
        enum Put: SignedIn {
          /// What Put takes.
          struct Input {
            /// The one put.
            var note: Note
          }
          /// What Put answers.
          struct Output { var note: Note }
        }
        /// Lists them.
        enum ListAll: Get { struct Output { var notes: [Note] } }
        /// Tells it is there.
        enum Ping: SignedOut \(emptyTypes)
        /// A document.
        struct Page: Document { var top: Note }
        /// A refused call.
        struct Refused: Error { var code: String }
        """
      ], errorBody: false)
    let (swift, kotlin, server) = (
      try #require(written[apiFile]), try #require(written[kotlinFile]),
      try #require(written[serverFile])
    )
    for text in [
      """
          /// A note.
          ///
          ///   Indented, and it ends with a \\
          public struct Note: Codable, Hashable, Sendable {
              /// The id, not */ and /*.
              public var id: String

      """,
      """
          public enum Put {
              /// What Put takes.
              public struct Input: Codable, Hashable, Sendable {
                  /// The one put.
                  public var note: Note

      """,
      "        /// What Put answers.\n        public struct Output: ",
      "    /// A document.\n    public struct Page: ",
      "    /// A refused call.\n    public struct Refused: ",
      "\n    /// Puts it.\n    /// Twice is once.\n    public func put(",
      "\n    /// Lists them.\n    public func listAll(",
      "\n    /// Tells it is there.\n    public func ping(",
    ] {
      #expect(swift.contains(text), "the Swift file has no \(text)")
    }
    for text in [
      """
      /**
       * A note.
       *
       *   Indented, and it ends with a \\
       */
      @Serializable
      public data class Note(
          /** The id, not *\\/ and /\\*. */
          @SerialName("id") public val id: String,

      """,
      """
      public object Put {
        /** What Put takes. */
        @Serializable
        public data class Input(
            /** The one put. */
            @SerialName("note") public val note: Note,

      """,
      "  /** What Put answers. */\n  @Serializable\n  public data class Output(",
      "/** A document. */\n@Serializable\npublic data class Page(",
      "/** A refused call. */\n@Serializable\npublic data class Refused(",
      "\n/**\n * Puts it.\n * Twice is once.\n */\npublic suspend fun ApiSignedInTransport.put(",
      "\n/** Lists them. */\npublic suspend fun ApiSignedOutTransport.listAll(",
      "\n/** Tells it is there. */\npublic suspend fun ApiSignedOutTransport.ping(",
    ] {
      #expect(kotlin.contains(text), "the Kotlin file has no \(text)")
    }
    for text in [
      "    /// Puts it.\n    /// Twice is once.\n    func put(",
      "    /// Lists them.\n    func listAll(", "    /// Tells it is there.\n    func ping(",
    ] {
      #expect(server.contains(text), "the server's file has no \(text)")
    }
    #expect(!written.values.contains { $0.contains("Not in a generated file") })
    for (path, text) in written {
      #expect(
        text.components(separatedBy: "Twice is once.").count == 2,
        "\(path) holds the method's comment at another place than its function")
    }
  }

  @Test func eachFieldOfOneVarHasItsComment() throws {
    let schema = ["A.swift": "struct A {\n  /// Of both.\n  var a: Int, b: Int\n}"]
    let text = fields(of: "A", in: kotlin(held: ["A"], schema))
    #expect(text.split(separator: "\n").filter { $0 == "    /** Of both. */" }.count == 2)
  }

  @Test func aCommentOfASchemaWithWindowsLineEndsIsReadAsTheSameComment() throws {
    let source = "/// A.\n///\n/// B.\nstruct A { var a: Int }"
    let read = kotlin(held: ["A"], ["A.swift": source.replacing("\n", with: "\r\n")])
    #expect(read.contains("/**\n * A.\n *\n * B.\n */\n"))
    #expect(read == kotlin(held: ["A"], ["A.swift": source]))
  }

  @Test(arguments: [
    ("/// x\nimport Foundation", 1),
    ("/// x\n\nstruct A { var a: Int }", 1),
    ("struct A { /// x\n  var a: Int\n}", 1),
    ("struct A {\n  var a: Int /// x\n  /// Of b.\n  var b: Int\n}", 2),
    ("struct A {\n  var a: Int,\n  /// x\n  b: Int\n}", 3),
    ("struct A {\n  var a: Int\n  /// x\n  /// more\n}", 3),
    ("struct A {\n  var a: Int\n  /// x\n  enum CodingKeys: String, CodingKey { case a }\n}", 3),
    (
      "struct A {\n  var a: Int\n  enum CodingKeys: String, CodingKey {\n    /// x\n    case a\n  }\n}",
      4
    ),
    ("struct A { var a: Int }\n/// x", 2),
    ("struct A { var k: K }\nenum K: String {\n  case a,\n  /// x\n  b\n}", 4),
    ("struct A { var k: K }\nenum K: String {\n  case a /// x\n}", 3),
  ])
  func aCommentOnNothingAGeneratedFileHoldsIsRefused(source: String, line: Int) {
    let schema = reaching(source.contains("struct A") ? ["A"] : []).merging(["A.swift": source]) {
      $1
    }
    #expect(
      refusal(of: withKotlin(), schema: schema, errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:\(line): the comment `/// x` is on no struct, field or method, and no enum or case of one, so no generated file holds it; write it on the lines right above one, with no blank line between, or with // for a note the schema alone holds"
    )
  }

  @Test func aCommentOnAnInputOrOutputWithNoFieldIsRefusedWithTheMethodToWriteItOn() {
    let source =
      "enum Ping: SignedOut {\n  /// Nothing.\n  struct Input {}\n  /// Nothing.\n  struct Output {}\n}"
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": source], errorBody: true) == """
        OneRPC: \(fixtureFolder)A.swift:3: Ping.Input has a comment and no field, so no type is generated to hold it; write it on Ping
        OneRPC: \(fixtureFolder)A.swift:5: Ping.Output has a comment and no field, so no type is generated to hold it; write it on Ping
        """)
  }

  @Test(arguments: [
    ("/** x */\nstruct A { var a: Int }", 1), ("struct A {\n  var a: Int /** x */\n}", 2),
  ])
  func aBlockCommentIsRefusedWithTheLinesToWrite(source: String, line: Int) {
    let schema = reaching(["A"]).merging(["A.swift": source]) { $1 }
    #expect(
      refusal(of: withKotlin(), schema: schema, errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:\(line): a comment is written /** */; write each line of it with ///, or with // for a note the schema alone holds"
    )
  }

  @Test func aCommentOnARefusedDeclarationIsNoFaultOfItsOwn() {
    #expect(
      refusal(
        of: withKotlin(), schema: reaching([]).merging(["A.swift": "/// x\nfunc a() {}"]) { $1 },
        errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:2: the function a is at the schema's top level, where nothing reads it; \(Self.topRule); take it out"
    )
  }

  @Test func aSchemaFileThatIsNotUTF8IsRefusedByItsPath() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data([0xFF, 0xFE, 0x41]).write(to: sources.appending(path: "Bad.swift"))
    #expect {
      _ = try generate(withKotlin(), root: folder)
    } throws: { error in
      "\(error)"
        == "OneRPC: \(fixtureFolder)Bad.swift:1: the file is not UTF-8 text; save it as UTF-8"
    }
  }

  @Test func aSchemaFolderThatIsAFileIsRefusedAsNoFolder() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let schema = folder.appending(path: String(fixtureFolder.dropLast()))
    let holder = schema.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: true)
    try Data("struct A {}".utf8).write(to: schema)
    let refusal = #expect(throws: Refusal.self) {
      _ = try generate(withKotlin(), root: folder)
    }
    #expect(
      refusal?.description
        == "OneRPC: schemaFolder \"\(fixtureFolder)\" is no folder under root \(folder.path); write the schema's folder relative to root"
    )
  }

  @Test func everyFileThatIsNotUTF8IsRefusedInTheOrderOfItsPath() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    for number in 10..<50 {
      try Data([0xFF, 0xFE, 0x41]).write(to: sources.appending(path: "Bad\(number).swift"))
    }
    let want = (10..<50).map {
      "OneRPC: \(fixtureFolder)Bad\($0).swift:1: the file is not UTF-8 text; save it as UTF-8"
    }
    #expect {
      _ = try generate(withKotlin(), root: folder)
    } throws: { error in
      "\(error)" == want.joined(separator: "\n")
    }
  }

  @Test func aFolderNamedAsASwiftFileIsReadForTheFilesUnderIt() {
    let written = kotlin(held: ["A"], ["Wire.swift/A.swift": "struct A { var a: String }"])
    #expect(fields(of: "A", in: written) == "    @SerialName(\"a\") public val a: String,\n")
  }

  @Test func aGeneratedFileMayBeOutsideRoot() throws {
    var config = withKotlin()
    config.kotlin?.sourceRoot = "../android/"
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let packageRoot = folder.appending(path: "server")
    let sources = packageRoot.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    try write(config, root: packageRoot)
    #expect(
      FileManager.default.fileExists(
        atPath: folder.appending(path: "android/app/api/Api.generated.kt").path))
    #expect(try staleFiles(config, root: packageRoot) == [])
    try FileManager.default.removeItem(at: folder.appending(path: "android"))
    #expect(try staleFiles(config, root: packageRoot) == ["../android/app/api/Api.generated.kt"])
  }

  private func fixture() throws -> String {
    try String(contentsOf: root.appending(path: fixtureFolder + "Wire.swift"), encoding: .utf8)
  }

  /// A login is Google's or Apple's: each struct under its case's name, and no third thing.
  @Test func anEnumOfStructsIsGeneratedAsAnEnumAndASealedInterface() throws {
    let schema = [
      "A.swift": """
      /// Who proves it.
      enum Credential {
        /// Google's.
        case google(GoogleLogin)
        case `in`(AppleLogin)
      }
      struct GoogleLogin { var idToken: String }
      struct AppleLogin { var idToken: String; var code: String }
      enum SignIn: SignedOut { struct Input { var credential: Credential }; struct Output {} }
      """
    ]
    var config = withKotlin()
    let written = try generate(config, schema: schema)
    let swift = try #require(written[apiFile])
    for want in [
      """
          /// Who proves it.
          public enum Credential: Codable, Hashable, Sendable {
              /// Google's.
              case google(GoogleLogin)
              case `in`(AppleLogin)
          }

      """, "        public var credential: Credential\n",
    ] {
      #expect(swift.contains(want), "the Swift file has no\n\(want)in\n\(swift)")
    }
    let kotlin = try #require(written[kotlinFile])
    let type = """
      /** Who proves it. */
      @Serializable(with = Credential.ApiCases::class)
      public sealed interface Credential {
        /** Google's. */
        public data class google(public val value: GoogleLogin) : Credential

        public data class `in`(public val value: AppleLogin) : Credential

      """
    #expect(kotlin.contains(type), "the Kotlin file has no\n\(type)in\n\(kotlin)")
    #expect(kotlin.contains("public val credential: Credential,\n"))
    config.kotlin?.visibility = .internal
    let closed = try #require(try generate(config, schema: schema)[kotlinFile])
    #expect(closed.contains("internal sealed interface Credential {"))
  }

  @Test(arguments: [
    "enum Put: SignedIn { struct Input { var either: Either }; struct Output {} }",
    "enum Put: SignedIn { struct Input {}; struct Output { var all: [Either] } }",
    "struct Page: Document { var either: Either }\nenum Put: SignedIn \(emptyTypes)",
    "struct E: Error { var either: Either }\nenum Put: SignedIn \(emptyTypes)",
  ])
  func anEnumOfStructsReachesItsStructsFromAMethodADocumentAndTheErrorBody(source: String) throws {
    let written = try generate(
      withKotlin(), schema: ["A.swift": "enum Either { case a(A) }\nstruct A {}\n" + source],
      errorBody: !source.contains(": Error"))
    let swift = try #require(written[apiFile])
    #expect(swift.contains("    public enum Either: Codable, "))
    #expect(swift.contains("    public struct A: Codable, "))
  }

  private static let structsAlone =
    "an enum of structs holds cases alone, each written case name(Struct)"

  private static func structsWritten(_ extra: String) -> String {
    "Either is written with \(extra); an enum of structs is written enum Either { case a(Struct), b(Other) } alone, and the generated type is public"
  }

  @Test(arguments: [
    (
      "case a(A), b",
      "Either.b holds nothing; each case holds one schema struct, case b(Struct), one with no fields where there is nothing to say"
    ),
    (
      "case a(A, A)",
      "Either.a holds 2 values; hold them in the fields of one schema struct, case a(Struct)"
    ),
    (
      "case a(of: A)",
      "Either.a is written with more than its struct's type; write case a(A) alone"
    ),
    (
      "case a([A])",
      "Either.a holds [A], which is no schema struct; hold it in a field of one, case a(Struct)"
    ),
    (
      "case a(A?)",
      "Either.a holds A?, which is no schema struct; hold it in a field of one, case a(Struct)"
    ),
    (
      "case a(A), b(String)",
      "Either.b holds String, which is no schema struct; hold it in a field of one, case b(Struct)"
    ),
    (
      "case a(A), b(Kind)",
      "Either.b holds Kind, which is an enum; hold it in a field of a schema struct, case b(Struct)"
    ),
    (
      "case a(A), b(Put)",
      "Either.b holds Put, a method or a method's own Input or Output, which no field holds; declare what two methods hold as a schema struct at the top level"
    ),
    (
      "case a(A), b(B)",
      "Either.b holds B, and no schema struct B is declared; declare struct B { var field: Type }"
    ),
    (
      "case a(A), b(Input)",
      "Either.b holds Input, a method or a method's own Input or Output, which no field holds; declare what two methods hold as a schema struct at the top level"
    ),
    (
      "case a(A), b(Put.Input)",
      "Either.b holds Put.Input, a method or a method's own Input or Output, which no field holds; declare what two methods hold as a schema struct at the top level"
    ),
    (
      "case `in`(A = A())",
      "Either.in is written with more than its struct's type; write case `in`(A) alone"
    ),
    (
      "case a(isolated A)",
      "Either.a is written with more than its struct's type; write case a(A) alone"
    ),
    (
      "case a(A) = \"x\"",
      "Either.a has the raw value \"x\"; its JSON key is its name, so take the raw value out"
    ),
    (
      "case a(A), B(A)",
      "Either.B is no name of a case in both languages; begin it with a small letter a to z, then ASCII letters, digits and _"
    ),
    (
      "case a(A), none(A)",
      "Either.none is a case; Swift reads .none of an optional field as the optional's own, so give it another name"
    ),
    (
      "case a(A), a(A)",
      "Either declares case a here and at \(fixtureFolder)A.swift:1; take one out"
    ),
    ("indirect case a(A)", "Either has a case written with indirect; \(structsAlone)"),
    ("case a(A); var b: Int", "Either has the member `var b: Int`; \(structsAlone)"),
  ])
  func anEnumOfStructsHoldsCasesOfOneStructEach(cases: String, want: String) {
    let source = """
      enum Either { \(cases) }
      struct A {}
      enum Kind: String { case k }
      enum Put: SignedIn { struct Input { var either: Either; var kind: Kind; var a: A }; struct Output {} }
      """
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": source], errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:1: \(want)")
  }

  @Test(arguments: [
    ("indirect enum Either { case a(A) }", structsWritten("indirect")),
    ("public enum Either { case a(A) }", structsWritten("public")),
    ("enum Either<T> { case a(A) }", structsWritten("<T>")),
    (
      "enum Either: Codable { case a(A) }",
      "Either is written enum Either: Codable; \(wrongEnum("Either"))"
    ),
    (
      "enum Either: Error { case a(A) }",
      "Either is an enum written : Error; the schema's error body is a struct, struct Either: Error { var code: String }"
    ),
    ("enum Either { case a, b }", "Either is written enum Either; \(wrongEnum("Either"))"),
    (
      "enum Either: SignedOut { case a(A) }",
      "Either is written enum Either: SignedOut and its case a holds a value; a method holds struct Input and struct Output, enum Either: SignedIn (or : SignedOut, or : Get), and an enum of structs inherits nothing, enum Either { case a(Struct), b(Other) }"
    ),
  ])
  func anEnumOfStructsIsWrittenWithItsCasesAlone(source: String, want: String) {
    // A is held by the enum alone: a refused one may hold it, and no second fault says to take it out
    let held = source.contains("(A)") ? "\nstruct A {}" : ""
    let put = "\nenum Put: SignedIn { struct Input { var either: Either }; struct Output {} }"
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": source + held + put], errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:1: \(want)")
  }

  @Test(arguments: [
    ("enum Either {\n#if DEBUG\ncase a(A)\n#endif\n}", 1),
    ("enum Either { case b(B)\n#if DEBUG\ncase a(A)\n#endif\n}\nstruct B {}", 2),
    ("struct Either { var b: String\n#if DEBUG\nvar a: A\n#endif\n}", 2),
  ])
  func aStructHeldUnderAnIfIsNotToldAsUnreachedToo(source: String, line: Int) {
    let put =
      "\nstruct A {}\nenum Put: SignedIn { struct Input { var either: Either }; struct Output {} }"
    let refused = refusal(of: withKotlin(), schema: ["A.swift": source + put], errorBody: true)
    #expect(refused.hasPrefix("OneRPC: \(fixtureFolder)A.swift:\(line): Either "), "\(refused)")
    #expect(!refused.contains("\n"), "\(refused)")
  }

  @Test func anEnumOfStructsInsideADeclarationIsRefusedWithWhereItGoes() {
    let source =
      "struct Note { var either: Either; enum Either { case a(A) } }\nstruct A {}\nenum Put: SignedIn { struct Input { var note: Note }; struct Output {} }"
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": source], errorBody: true)
        == "OneRPC: \(fixtureFolder)A.swift:1: Either is declared inside Note; declare it at the top level, enum Either { case a(Struct), b(Other) }"
    )
  }

  @Test func anEnumOfStructsNothingReachesIsRefused() {
    #expect(
      refusal(
        of: withKotlin(),
        schema: [
          "A.swift": "enum Either { case a(A) }\nstruct A {}\nenum Put: SignedIn \(emptyTypes)"
        ],
        errorBody: true
      ).contains(
        "A.swift:1: Either is declared and no method or document reaches it; hold it in a field of a method's Input or Output or of a document, or take it out"
      ))
  }

  /// A Swift enum holds its struct in place, as a struct does: without a list between, neither has an end.
  @Test func aStructThatHoldsItselfThroughAnEnumIsRefusedAndThroughAListIsNot() throws {
    let source = { (field: String) in
      "struct A { var either: \(field) }\nenum Either { case a(A) }\nenum Put: SignedIn { struct Input { var a: A }; struct Output {} }"
    }
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": source("Either?")], errorBody: true)
        .contains("with no list between, and a Swift struct cannot hold itself; hold it in a list"))
    _ = try generate(withKotlin(), schema: ["A.swift": source("[Either]")])
  }

  /// Of an API with no number, no true or false and no time, nothing but the enum asks for the code that reads it.
  @Test func anAPIWhoseOnlyReaderIsAnEnumOfStructsHasWhatItNeedsAndNoMore() throws {
    let source =
      "enum Either { case a(A) }\nstruct A { var id: String }\nenum Put: SignedIn { struct Input { var either: Either }; struct Output {} }"
    let kotlin = try #require(try generate(withKotlin(), schema: ["A.swift": source])[kotlinFile])
    for want in [
      "descriptors.SerialDescriptor", "descriptors.buildClassSerialDescriptor",
      "encoding.CompositeDecoder", "encoding.Decoder", "encoding.Encoder",
      "encoding.decodeStructure", "encoding.encodeStructure", "json.JsonDecoder",
      "json.JsonElement", "json.JsonPrimitive",
    ] {
      #expect(kotlin.contains("\nimport kotlinx.serialization.\(want)\n"), "\(want)")
    }
    #expect(kotlin.contains("Decoder.literal("))
    for unused in ["PrimitiveKind", "API_NUMBER", "whole("] {
      #expect(!kotlin.contains(unused), "\(unused)")
    }
  }

  /// The enum beside it may hold B, whatever the fault of the file that would declare it.
  @Test func aCaseOfAStructThatARefusedDeclarationMayBeIsNotRefusedToo() {
    let source =
      "enum Either { case a(B) }\nclass B {}\nenum Put: SignedIn { struct Input { var either: Either }; struct Output {} }"
    let refused = refusal(of: withKotlin(), schema: ["A.swift": source], errorBody: true)
    #expect(refused.contains("A.swift:2: B is a class"))
    #expect(!refused.contains("Either"), "\(refused)")
  }
}
