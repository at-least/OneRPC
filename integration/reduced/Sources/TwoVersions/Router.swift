import Foundation
import GetAndSignedInAPI
import SignedOutAndSignedInAPI

/// One server's answer to a request of either version: each path goes to the version whose prefix it has.
public func answer(verb: String, path: String, body: Data) async -> (status: Int, body: Data)? {
  if path.hasPrefix("/" + GetAndSignedInAPI.API.pathPrefix) {
    let response = await V1.answer(verb: verb, path: path, body: body, caller: "ann")
    return (response.status, response.body)
  }
  if path.hasPrefix("/" + SignedOutAndSignedInAPI.API.pathPrefix) {
    let response = await V2.answer(verb: verb, path: path, body: body, caller: "ann")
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
