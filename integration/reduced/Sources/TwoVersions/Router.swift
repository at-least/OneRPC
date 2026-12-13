import Foundation
import GetAndSignedInAPI
import SignedOutAndSignedInAPI

/// One server's answer to a POST of either version: each path goes to the version whose prefix it has.
func answer(path: String, body: Data) async -> (status: Int, body: Data)? {
  if let name = path.name(under: "v1/") {
    let response = await V1.answer(.post(name: name, body: body), caller: "ann")
    return (response.status, response.body)
  }
  if let name = path.name(under: "v2/") {
    let response = await V2.answer(.post(name: name, body: body), caller: "ann")
    return (response.status, response.body)
  }
  return nil
}

/// A file of both names each type with its module.
func newer(_ older: GetAndSignedInAPI.API.PutNote.Input)
  -> SignedOutAndSignedInAPI.API.PutNote.Input
{
  SignedOutAndSignedInAPI.API.PutNote.Input(note: older.note)
}

extension String {
  fileprivate func name(under prefix: String) -> String? {
    hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
  }
}
