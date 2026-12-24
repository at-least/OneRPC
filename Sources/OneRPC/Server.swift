/// The parameter of a case's closure that the body is read as.
private func bodyParameter(_ input: Structure?) -> String {
  input.map { "input: API.\($0.name)" } ?? "_: OneRPCWire.Nothing"
}

func serverText(_ schema: Schema, module: String, schemaFolder: String, runtime: String) -> String {
  let methods = schema.methods
  var signedOut = ""
  var signedIn = ""
  var answers = ""
  for method in methods {
    let function = swiftName(lowercasingFirst(method.name))
    let name = method.name
    let comment = swiftComment(method.comment, indent: "  ")
    let returned = method.output.map { " -> API.\($0.name)" } ?? ""
    /// The method's case: what the runtime's answer is given after the name, and the closure that calls the handler. The
    /// closure names each of its types, so that none is left to the compiler to infer.
    func answer(
      arguments: String, closureParameters: String, handler: String, handlerCall: String
    ) -> String {
      let (output, end) =
        method.output.map { ("API.\($0.name)", "") }
        ?? ("OneRPCNoOutput", "\n        return OneRPCNoOutput()")
      return """
            case "\(name)":
              return try await Failed.answer("\(name)", \(arguments)) {
                (\(closureParameters)) throws(\(handler).Failure) -> \(output) in
                try await \(lowercasingFirst(handler)).\(handlerCall)\(end)
              }

        """
    }
    switch method.call {
    case .get:
      signedOut += comment + "  func \(function)() async throws(Failure)\(returned)\n"
      answers += answer(
        arguments: ".get, sent: verb", closureParameters: "", handler: "SignedOut",
        handlerCall: "\(function)()")
    case .signedOut(let input):
      let parameter = input.map { "_ input: API.\($0.name)" } ?? ""
      signedOut += comment + "  func \(function)(\(parameter)) async throws(Failure)\(returned)\n"
      answers += answer(
        arguments: ".post, sent: verb, body", closureParameters: bodyParameter(input),
        handler: "SignedOut",
        handlerCall: "\(function)(\(input == nil ? "" : "input"))")
    case .signedIn(let input):
      let parameter = input.map { "_ input: API.\($0.name), " } ?? ""
      signedIn +=
        comment
        + "  func \(function)(\(parameter)as identity: Identity) async throws(Failure)\(returned)\n"
      answers += answer(
        arguments: ".post, sent: verb, body, signedInCall",
        closureParameters: bodyParameter(input) + ", caller: SignedIn.Identity",
        handler: "SignedIn",
        handlerCall: "\(function)(\(input == nil ? "" : "input, ")as: caller)")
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
        switch Failed.method(at: path, under: API.pathPrefix) {
    \(answers)    default:
          throw .unanswered(.noSuchMethod(path: path))
        }
      } catch {
        return error.answer
      }
    }

    """
  return out + runtime
}
