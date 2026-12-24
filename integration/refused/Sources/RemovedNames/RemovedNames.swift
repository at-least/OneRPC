import App
import Foundation

struct Settings: Codable {}

/// Each name that was taken out of OneRPCWire, called as it was written at 0.24.0, the last version that had it.
func called(json: Data, text: String, settings: Settings) throws {
  _ = OneRPCWire.encoder
  _ = try OneRPCWire.json(of: settings)
  _ = OneRPCWire.whyUnwritten(CocoaError(.coderInvalidValue))
  _ = OneRPCWire.whyCostly(json: json)
  _ = OneRPCWire.whyCostly(json: text)
  _ = OneRPCWire.whyCostly(text: text)
  _ = OneRPCWire.whyUnread(CocoaError(.coderReadCorrupt), of: json)
}
