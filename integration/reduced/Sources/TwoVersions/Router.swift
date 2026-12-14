public import Foundation
import SignedInAlone
import SignedOutAlone

/// One server's answer to a request of either version: each path goes to the version whose prefix it has.
public func answer(verb: String, path: String, body: Data) async -> (status: Int, body: Data)? {
  if path.hasPrefix("/" + SignedOutAlone.API.pathPrefix) {
    let response = await V1.answer(verb: verb, path: path, body: body, caller: "ann")
    return (response.status, response.body)
  }
  if path.hasPrefix("/" + SignedInAlone.API.pathPrefix) {
    let response = await V2.answer(verb: verb, path: path, body: body, caller: "ann")
    return (response.status, response.body)
  }
  return nil
}

/// A file of both names each type with its module.
func newer(_ older: SignedOutAlone.API.ListNotes.Output) -> SignedInAlone.API.PutNote.Output {
  SignedInAlone.API.PutNote.Output(notes: older.notes)
}
