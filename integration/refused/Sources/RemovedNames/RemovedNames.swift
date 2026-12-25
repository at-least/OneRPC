import App
import Foundation

struct Settings: Codable {}

/// Each name that was taken out of OneRPCWire, called as it was written at the last version that had it: the last at 0.28.0,
/// the others at 0.24.0.
func called(json: Data, text: String, settings: Settings) throws {
  _ = OneRPCWire.encoder
  _ = try OneRPCWire.json(of: settings)
  _ = OneRPCWire.whyUnwritten(CocoaError(.coderInvalidValue))
  _ = OneRPCWire.whyCostly(json: json)
  _ = OneRPCWire.whyCostly(json: text)
  _ = OneRPCWire.whyCostly(text: text)
  _ = OneRPCWire.whyUnread(CocoaError(.coderReadCorrupt), of: json)
  _ = OneRPCWire.decodingError(at: [], problemQuotingNoValue: "has no text in en")
}
