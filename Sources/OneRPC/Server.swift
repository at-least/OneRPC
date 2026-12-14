func serverText(_ schema: Schema, apiModule: String, schemaFolder: String) -> String {
  let methods = schema.methods
  let errorBody = schema.errorBody
  var signedOut = ""
  var signedIn = ""
  var answers = ""
  for method in methods {
    let function = swiftName(lowercasingFirst(method.name))
    let name = method.name
    let comment = swiftComment(method.comment, indent: "    ")
    let returned = method.output.map { " -> API.\($0.name)" } ?? ""
    // a catch inside a closure, or around a call given one, has its error as any Error unless the do names the type
    let handled = { (handler: String, call: String) in
      let (declared, bound, body) =
        method.output.map {
          (
            "            let output: API.\($0.name)\n", "output = ",
            "try Failed.output(output, of: \"\(name)\")"
          )
        } ?? ("", "", "Data(\"{}\".utf8)")
      return """
        \(declared)            do throws(\(handler).Failure) { \(bound)try await \(lowercasingFirst(handler)).\(call) } catch { throw .failed(method: "\(name)", error) }
                    let response = APIResponse(status: 200, body: \(body))
                    return APIAnswer(response: response, outcome: .output(method: "\(name)"), unwritableErrorBody: nil)

        """
    }
    switch method.call {
    case .get:
      signedOut += comment + "    func \(function)() async throws(Failure)\(returned)\n"
      answers += "        case \"\(name)\":\n"
      answers += "            try Failed.allow(.get, sent: verb, to: \"\(name)\")\n"
      answers += handled("SignedOut", "\(function)()")
    case .signedOut(let input), .signedIn(let input):
      answers += "        case \"\(name)\":\n"
      answers += "            try Failed.allow(.post, sent: verb, to: \"\(name)\")\n"
      let read =
        "            let \(input.map { "input: API.\($0.name)" } ?? "_: APINothing") = try Failed.input(body, of: \"\(name)\")\n"
      let (parameter, argument) = input.map { ("_ input: API.\($0.name)", "input") } ?? ("", "")
      if case .signedIn = method.call {
        let comma = input == nil ? "" : ", "
        signedIn +=
          comment
          + "    func \(function)(\(parameter)\(comma)as identity: Identity) async throws(Failure)\(returned)\n"
        let call = read + handled("SignedIn", "\(function)(\(argument)\(comma)as: caller)")
        answers += """
                      do throws(SignedIn.Failure) {
                          return try await signedInCall { caller in
                              do throws(Failed) {
          \(call.split(separator: "\n").map { "            \($0)" }.joined(separator: "\n"))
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
          comment + "    func \(function)(\(parameter)) async throws(Failure)\(returned)\n"
        answers += read + handled("SignedOut", "\(function)(\(argument))")
      }
    }
  }
  var out = header(schemaFolder: schemaFolder)
  out += """

    \(["Foundation", apiModule].sorted().map { "public import \($0)" }.joined(separator: "\n"))


    """
  var generics: [String] = []
  var handlers: [String] = []
  if !signedOut.isEmpty {
    out += """
      /// The methods a caller has before it signs in.
      public protocol APISignedOutHandler: Sendable {
          /// What a method throws: an APIFailure, answered as its status and body.
          associatedtype Failure: APIFailure

      \(signedOut)}


      """
    generics.append("SignedOut: APISignedOutHandler")
    handlers.append("signedOut: SignedOut")
  }
  if !signedIn.isEmpty {
    out += """
      /// The methods of a signed-in caller, each given who calls.
      public protocol APISignedInHandler: Sendable {
          /// Who calls, as the server knows them.
          associatedtype Identity: Sendable
          /// What a method throws: an APIFailure, answered as its status and body.
          associatedtype Failure: APIFailure

      \(signedIn)}


      """
    generics.append("SignedIn: APISignedInHandler")
    handlers.append("signedIn: SignedIn")
    handlers.append(
      "signedInCall: (_ call: @Sendable (SignedIn.Identity) async -> APIAnswer<SignedIn.Failure>) async throws(SignedIn.Failure) -> APIAnswer<SignedIn.Failure>"
    )
    // without it the closure is sent off the caller's actor, and one that reads the actor's state does not compile
    handlers.append("isolation: isolated (any Actor)? = #isolation")
  }
  let failure = signedIn.isEmpty ? "SignedOut.Failure" : "SignedIn.Failure"
  let oneFailure =
    signedOut.isEmpty || signedIn.isEmpty ? "" : " where SignedOut.Failure == SignedIn.Failure"
  let hasPost = methods.contains { if case .get = $0.call { false } else { true } }
  let takesNothing = methods.contains {
    switch $0.call {
    case .signedOut(nil), .signedIn(nil): true
    case .get, .signedOut, .signedIn: false
    }
  }
  out += """
    /// A request apiAnswer answers itself, with neither a handler's output nor what one threw, and why.
    public enum APIUnanswered: Hashable, Sendable {
        /// The API has no method at this path.
        case noSuchMethod(path: String)
        /// The method is sent with another verb than allowed, the one it has.
        case wrongVerb(method: String, allowed: APIVerb)
        /// The body is not the method's input as JSON.
        case unreadableInput(method: String, why: String)
        /// The handler's output is one JSON cannot hold (a Double that is no number): the server's fault.
        case unwritableOutput(method: String, why: String)

        /// The status apiAnswer answers it with.
        public var status: Int {
            switch self {
            case .noSuchMethod: 404
            case .wrongVerb: 405
            case .unreadableInput: 400
            case .unwritableOutput: 500
            }
        }
    }

    /// What a handler throws: the response the caller is answered with in place of the method's output.
    public protocol APIFailure: Error {
        /// The status of its response. 200 is an output's alone: a failure that gives it is answered 500.
        var status: Int { get }
        var body: API.\(errorBody) { get }
        /// What the caller is told when apiAnswer answers the request itself, under that case's own status.
        static func body(of unanswered: APIUnanswered) -> API.\(errorBody)
    }

    extension APIFailure {
        /// The response apiAnswer gives when this is thrown, for a request the server refuses before apiAnswer is called.
        public var response: APIResponse { written.response }

        fileprivate var written: (response: APIResponse, unwritableErrorBody: String?) {
            writtenError(body, status: status == 200 ? 500 : status)
        }
    }

    /// 500 and {} for a body JSON cannot hold, and why.
    private func writtenError(_ body: API.\(errorBody), status: Int) -> (response: APIResponse, unwritableErrorBody: String?) {
        do {
            return (APIResponse(status: status, body: try JSONEncoder.wire.encode(body)), nil)
        } catch {
            return (APIResponse(status: 500, body: Data("{}".utf8)), error.whyUnwritten)
        }
    }

    /// What apiAnswer gives for one request: the response to send, and what it was answered from.
    public struct APIAnswer<Failure: APIFailure>: Sendable {
        /// The status and body the server sends as they are.
        public let response: APIResponse
        public let outcome: Outcome
        /// Why the outcome's error body is one JSON cannot hold, the response then 500 and {}; nil when it was written.
        public let unwritableErrorBody: String?

        // without it the server's module has Swift's own init, and an answer apiAnswer never gave compiles there
        fileprivate init(response: APIResponse, outcome: Outcome, unwritableErrorBody: String?) {
            self.response = response
            self.outcome = outcome
            self.unwritableErrorBody = unwritableErrorBody
        }

        /// What the response's Allow header holds, which a 405 has and no other response does.
        public var allowedVerb: APIVerb? {
            if case .unanswered(.wrongVerb(_, let allowed)) = outcome { allowed } else { nil }
        }

        /// What a response was answered from.
        public enum Outcome: Sendable {
            /// The handler's output of this method, answered 200.
            case output(method: String)
            /// What the method's handler\(signedIn.isEmpty ? "" : " or signedInCall") threw, answered 500 when its status is 200.
            case failed(method: String, Failure)
            /// A request apiAnswer answered itself.
            case unanswered(APIUnanswered)
        }
    }

    extension APIAnswer: Equatable where Failure: Equatable {}
    extension APIAnswer.Outcome: Equatable where Failure: Equatable {}

    /// The answer to one HTTP request, whatever comes of it. verb is the request's method as it was sent, and path its
    /// path below the server's base URL, with the slash before it and without the query: "/" + API.pathPrefix and a
    /// method's name. The answer is 200 and the JSON of the method's output, its keys sorted, from the handler the
    /// request names; the status and the JSON of the body of what was thrown; or, for a request it answers itself, an
    /// APIUnanswered's status and the JSON of Failure.body(of:).\(signedIn.isEmpty ? "" : "\n///\n/// signedInCall stands around each call of a signed-in method, and is called for no other: it finds who calls, or\n/// throws, and returns what call, the rest of it from reading the input on, answers:\n/// { call throws(Failure) in await call(try await userID()) }.")
    public func apiAnswer<\(generics.joined(separator: ", "))>(
        verb: String, path: String, body: Data, \(handlers.joined(separator: ", "))
    ) async -> APIAnswer<\(failure)>\(oneFailure) {
        typealias Failed = APIAnswerError<\(failure)>
        do throws(Failed) {
            let prefix = "/" + API.pathPrefix
            switch path.hasPrefix(prefix) ? path.dropFirst(prefix.count) : "" {
    \(answers)        default:
                throw .unanswered(.noSuchMethod(path: path))
            }
        } catch {
            return error.answer
        }
    }

    \(takesNothing ? nothingType(readAs: "the body of a method with no input") : "")private enum APIAnswerError<Failure: APIFailure>: Error {
        case unanswered(APIUnanswered)
        case failed(method: String, Failure)

        var answer: APIAnswer<Failure> {
            let written: (response: APIResponse, unwritableErrorBody: String?)
            let outcome: APIAnswer<Failure>.Outcome
            switch self {
            case .unanswered(let unanswered):
                written = writtenError(Failure.body(of: unanswered), status: unanswered.status)
                outcome = .unanswered(unanswered)
            case .failed(let method, let failure):
                written = failure.written
                outcome = .failed(method: method, failure)
            }
            return APIAnswer(response: written.response, outcome: outcome, unwritableErrorBody: written.unwritableErrorBody)
        }

        static func allow(_ allowed: APIVerb, sent verb: String, to method: String) throws(Self) {
            if verb != allowed.rawValue {
                throw .unanswered(.wrongVerb(method: method, allowed: allowed))
            }
        }

    \(hasPost ? serverInput : "")    static func output<Output: Encodable>(_ output: Output, of method: String) throws(Self) -> Data {
            do {
                return try JSONEncoder.wire.encode(output)
            } catch {
                throw .unanswered(.unwritableOutput(method: method, why: error.whyUnwritten))
            }
        }
    }

    \(swiftEncoder)
    """
  return out + "\n" + swiftWhyUnwritten + (hasPost ? "\n" + swiftWhyUnread : "")
}

private let serverInput = #"""
      static func input<Input: Decodable>(_ body: Data, of method: String) throws(Self) -> Input {
          do {
              return try JSONDecoder().decode(Input.self, from: body)
          } catch {
              throw .unanswered(.unreadableInput(method: method, why: error.whyUnread))
          }
      }


  """#
