func serverText(_ schema: Schema, module: String, schemaFolder: String) -> String {
  let methods = schema.methods
  var signedOut = ""
  var signedIn = ""
  var answers = ""
  for method in methods {
    let function = swiftName(lowercasingFirst(method.name))
    let name = method.name
    let comment = swiftComment(method.comment, indent: "  ")
    let returned = method.output.map { " -> API.\($0.name)" } ?? ""
    // a catch inside a closure, or around a call given one, has its error as any Error unless the do names the type
    let handled = { (handler: String, call: String) in
      let (declared, bound, body) =
        method.output.map {
          (
            "      let output: API.\($0.name)\n", "output = ",
            "try Failed.output(output, of: \"\(name)\")"
          )
        } ?? ("", "", "Data(\"{}\".utf8)")
      return """
        \(declared)      do throws(\(handler).Failure) { \(bound)try await \(lowercasingFirst(handler)).\(call) } catch { throw .failed(method: "\(name)", error) }
              let response = OneRPCResponse(status: 200, body: \(body))
              return OneRPCAnswer(response: response, outcome: .output(method: "\(name)"), unwritableErrorBody: nil)

        """
    }
    switch method.call {
    case .get:
      signedOut += comment + "  func \(function)() async throws(Failure)\(returned)\n"
      answers += "    case \"\(name)\":\n"
      answers += "      try Failed.allow(.get, sent: verb, to: \"\(name)\")\n"
      answers += handled("SignedOut", "\(function)()")
    case .signedOut(let input), .signedIn(let input):
      answers += "    case \"\(name)\":\n"
      answers += "      try Failed.allow(.post, sent: verb, to: \"\(name)\")\n"
      let read =
        "      let \(input.map { "input: API.\($0.name)" } ?? "_: OneRPCWire.Nothing") = try Failed.input(body, of: \"\(name)\")\n"
      let (parameter, argument) = input.map { ("_ input: API.\($0.name)", "input") } ?? ("", "")
      if case .signedIn = method.call {
        let comma = input == nil ? "" : ", "
        signedIn +=
          comment
          + "  func \(function)(\(parameter)\(comma)as identity: Identity) async throws(Failure)\(returned)\n"
        let call = read + handled("SignedIn", "\(function)(\(argument)\(comma)as: caller)")
        answers += """
                do throws(SignedIn.Failure) {
                  return try await signedInCall { caller in
                    do throws(Failed) {
          \(call.split(separator: "\n").map { "      \($0)" }.joined(separator: "\n"))
                    } catch {
                      return error.answer
                    }
                  }
                } catch {
                  throw .failed(method: "\(name)", error)
                }

          """
      } else {
        signedOut +=
          comment + "  func \(function)(\(parameter)) async throws(Failure)\(returned)\n"
        answers += read + handled("SignedOut", "\(function)(\(argument))")
      }
    }
  }
  var out = header(schemaFolder: schemaFolder)
  out += """

    \(["Foundation", module].sorted().map { "public import \($0)" }.joined(separator: "\n"))


    """
  out += """
    /// The methods a caller has before it signs in. An API with none has it too, empty, so a server's call of
    /// oneRPCAnswer is the same whatever kinds of method the API has.
    public protocol OneRPCSignedOutHandler: Sendable {
      /// What a method throws: a OneRPCFailure, answered as its status and body.
      associatedtype Failure: OneRPCFailure
    \(signedOut.isEmpty ? "" : "\n" + signedOut)}


    /// The methods of a signed-in caller, each given who calls. An API with none has it too, empty.
    public protocol OneRPCSignedInHandler: Sendable {
      /// Who calls, as the server knows them.
      associatedtype Identity: Sendable
      /// What a method throws: a OneRPCFailure, answered as its status and body.
      associatedtype Failure: OneRPCFailure
    \(signedIn.isEmpty ? "" : "\n" + signedIn)}


    """
  out += """
    @available(*, unavailable, renamed: "OneRPCSignedOutHandler")
    public typealias APISignedOutHandler = OneRPCSignedOutHandler

    @available(*, unavailable, renamed: "OneRPCSignedInHandler")
    public typealias APISignedInHandler = OneRPCSignedInHandler

    @available(*, unavailable, renamed: "oneRPCAnswer")
    public func apiAnswer<SignedOut: OneRPCSignedOutHandler, SignedIn: OneRPCSignedInHandler>(
      verb: String, path: String, body: Data, signedOut: SignedOut, signedIn: SignedIn,
      isolation: isolated (any Actor)? = #isolation,
      signedInCall: (_ call: @Sendable (SignedIn.Identity) async -> OneRPCAnswer<SignedIn.Failure>) async throws(SignedIn.Failure) -> OneRPCAnswer<SignedIn.Failure>
    ) async -> OneRPCAnswer<SignedIn.Failure> { fatalError("apiAnswer is oneRPCAnswer") }

    /// The answer to one HTTP request, whatever comes of it. verb is the request's method as it was sent, and path its
    /// path below the server's base URL, with the slash before it and without the query: "/" + API.pathPrefix and a
    /// method's name. The answer is 200 and the JSON of the method's output, its keys sorted, from the handler the
    /// request names; the status and the JSON of the body of what was thrown; or, for a request it answers itself, an
    /// OneRPCUnanswered's status and the JSON of Failure.body(of:).
    ///
    /// signedInCall stands around each call of a signed-in method, and is called for no other: it finds who calls, or
    /// throws, and returns what call, the rest of it from reading the input on, answers:
    /// { call throws(Failure) in await call(try await userID()) }. It runs on the caller's actor, so it may read
    /// what that actor holds.
    public func oneRPCAnswer<SignedOut: OneRPCSignedOutHandler, SignedIn: OneRPCSignedInHandler>(
      verb: String, path: String, body: Data, signedOut: SignedOut, signedIn: SignedIn,
      isolation: isolated (any Actor)? = #isolation,
      signedInCall: (_ call: @Sendable (SignedIn.Identity) async -> OneRPCAnswer<SignedIn.Failure>) async throws(SignedIn.Failure) -> OneRPCAnswer<SignedIn.Failure>
    ) async -> OneRPCAnswer<SignedIn.Failure> where SignedOut.Failure == SignedIn.Failure {
      typealias Failed = OneRPCAnswerError<SignedIn.Failure>
      do throws(Failed) {
        let prefix = "/" + API.pathPrefix
        switch path.hasPrefix(prefix) ? path.dropFirst(prefix.count) : "" {
    \(answers)    default:
          throw .unanswered(.noSuchMethod(path: path))
        }
      } catch {
        return error.answer
      }
    }

    """
  return out + serverRuntime
}
