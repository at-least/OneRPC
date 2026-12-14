public import APIRuntime
import Foundation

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
    var body: APIErrorBody { get }
    /// What the caller is told when apiAnswer answers the request itself, under that case's own status.
    static func body(of unanswered: APIUnanswered) -> APIErrorBody
}

extension APIFailure {
    /// The response apiAnswer gives when this is thrown, for a request the server refuses before apiAnswer is called.
    public var response: APIResponse { written.response }

    fileprivate var written: (response: APIResponse, unwritableErrorBody: String?) {
        writtenError(body, status: status == 200 ? 500 : status)
    }
}

/// 500 and {} for a body JSON cannot hold, and why.
private func writtenError(_ body: APIErrorBody, status: Int) -> (response: APIResponse, unwritableErrorBody: String?) {
    do {
        return (APIResponse(status: status, body: try APIWire.encoder.encode(body)), nil)
    } catch {
        return (APIResponse(status: 500, body: Data("{}".utf8)), APIWire.whyUnwritten(error))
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
        /// What the method's handler or signedInCall threw, answered 500 when its status is 200.
        case failed(method: String, Failure)
        /// A request apiAnswer answered itself.
        case unanswered(APIUnanswered)
    }
}

extension APIAnswer: Equatable where Failure: Equatable {}
extension APIAnswer.Outcome: Equatable where Failure: Equatable {}

private enum APIAnswerError<Failure: APIFailure>: Error {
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

    static func input<Input: Decodable>(_ body: Data, of method: String) throws(Self) -> Input {
        do {
            return try JSONDecoder().decode(Input.self, from: body)
        } catch {
            throw .unanswered(.unreadableInput(method: method, why: APIWire.whyUnread(error)))
        }
    }

    static func output<Output: Encodable>(_ output: Output, of method: String) throws(Self) -> Data {
        do {
            return try APIWire.encoder.encode(output)
        } catch {
            throw .unanswered(.unwritableOutput(method: method, why: APIWire.whyUnwritten(error)))
        }
    }
}
