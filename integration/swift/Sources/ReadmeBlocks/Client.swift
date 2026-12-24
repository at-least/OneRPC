import Foundation
import Readme

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

// The Swift blocks of README.md that an app copies, each as it is there but for its indentation, with the types of
// README.md's schema: Tests/OneRPCTests/ReadmeTests.swift compares them. What a block takes from the app that has it is
// declared here around it.

private func show(_ message: String) {}
private func log(_ line: String) {}

struct Screen {
  private(set) var shown: [String] = []

  private mutating func showGoogle() { shown.append("Google") }
  private mutating func showApple() { shown.append("Apple") }
  private mutating func showOther(_ rawValue: String) { shown.append(rawValue) }

  mutating func show(provider: API.Provider) {
    switch provider {
    case .google: showGoogle()
    case .apple: showApple()
    default: showOther(provider.rawValue)
    }
  }
}

func written(albums: [API.Album]) throws -> Data {
  let bytes = try API.Catalog(albums: albums).json()
  return bytes
}

func read(bytes: Data) throws -> API.Catalog? {
  if let why = OneRPCWire.whyCostly(json: bytes, nameOfTheWhole: "the file catalog.json") {
    log("the catalog is not read: \(why)")
    return nil
  }
  let catalog = try JSONDecoder().decode(API.Catalog.self, from: bytes)
  return catalog
}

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

func called(server: URL, token: String, note: API.Note) async throws -> [API.Note] {
  let notes = try await Guest(server: server).listNotes()
  let output = try await Session(server: server, token: token).putNote(
    API.PutNote.Input(note: note))
  return notes.notes + [output.note]
}

func refused(session: Session, input: API.PutNote.Input) async throws {
  do {
    _ = try await session.putNote(input)
  } catch .refused(_, 409, let error) {
    show(error.message)
  }
}
