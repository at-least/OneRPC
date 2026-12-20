import App
import Foundation

private struct Guest: OneRPCSignedOutTransport {
  func send(_ request: OneRPCRequest) async -> OneRPCResponse {
    OneRPCResponse(status: 200, body: Data())
  }
}

private struct Session: OneRPCSignedInTransport {
  func send(_ request: OneRPCRequest) async -> OneRPCResponse {
    OneRPCResponse(status: 200, body: Data())
  }
}

/// Each transport is asked for a method of the other's callers.
func misused() async throws {
  _ = try await Guest().whoAmI()
  _ = try await Session().listShelves()
}
