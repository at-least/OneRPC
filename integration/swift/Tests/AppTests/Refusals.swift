import App
import Foundation

/// Reads any JSON and looks at no part of it: what a decoder finds only in what it is asked for is then no cause of a
/// refusal.
struct AnyJSON: Decodable {}

/// The misfit that a call of OneRPCWire.read or OneRPCWire.json(of:nameOfTheWhole:) throws, or nil where it throws none.
func refusal(by call: () throws(OneRPCMisfit) -> Void) -> OneRPCMisfit? {
  do throws(OneRPCMisfit) { try call() } catch { return error }
  return nil
}

/// A type of a project's own whose encode(to:) throws.
struct Throwing: Encodable {
  let error: any Error

  func encode(to encoder: any Encoder) throws { throw error }
}

func refusal(ofWhatThrows error: any Error) -> OneRPCMisfit? {
  refusal { () throws(OneRPCMisfit) in
    _ = try OneRPCWire.json(of: Throwing(error: error), nameOfTheWhole: "the body")
  }
}

/// A type of a project's own whose init(from:) throws. The error is a task-local, as a decoder makes the value.
struct ThrowingAsItIsRead: Decodable {
  @TaskLocal static var error: (any Error)?

  init(from decoder: any Decoder) throws {
    if let error = Self.error { throw error }
  }
}

/// What read says of a JSON where the init(from:) of its type throws an error.
func refusal(of json: String, whoseTypeThrows error: any Error) -> OneRPCMisfit? {
  ThrowingAsItIsRead.$error.withValue(error) {
    refusal { () throws(OneRPCMisfit) in
      _ = try OneRPCWire.read(
        ThrowingAsItIsRead.self, from: Data(json.utf8), nameOfTheWhole: "the body")
    }
  }
}
