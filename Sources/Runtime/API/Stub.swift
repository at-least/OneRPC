// What the generated part of an API file declares and Runtime.swift reads: a schema's own, here one that compiles.
// OneRPC writes Runtime.swift into each API file and none of this.

public enum API: Sendable {
  public struct ErrorBody: Codable, Hashable, Sendable {
    public var code: String
  }

  public static let pathPrefix = "v1/"
}

public typealias OneRPCErrorBody = API.ErrorBody
