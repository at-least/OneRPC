import App
import AppServer
import Foundation
import Testing

// A request to a server and an answer to an app, as deep and as large as a stranger makes them.

/// Reads any JSON and looks at no part of it.
private struct AnyJSON: Decodable {}

/// Why OneRPCWire.read gives no value of a JSON, or nil where it gives one.
private func refusal(of json: String) -> OneRPCMisfit? {
  do throws(OneRPCMisfit) {
    _ = try OneRPCWire.read(AnyJSON.self, from: Data(json.utf8), nameOfTheWhole: "the body")
    return nil
  } catch {
    return error
  }
}

/// Runs each piece of a task on a thread of its own with 512 KB of stack: what macOS gives the threads that Swift's
/// concurrency runs on, and the least that a caller of the generated files has. Linux gives them 8 MB.
private final class SmallStacks: TaskExecutor {
  func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    let thread = Thread { [self] in
      unsafe job.runSynchronously(on: asUnownedTaskExecutor())
    }
    thread.stackSize = 512 << 10
    thread.start()
  }
}

private func onSmallStacks<Result: Sendable>(
  _ work: @escaping @Sendable () async throws -> Result
) async throws -> Result {
  try await Task(executorPreference: SmallStacks(), operation: work).value
}

private enum Refused: OneRPCFailure {
  case byOneRPC

  var status: Int { 409 }
  var body: API.ErrorBody { API.ErrorBody(code: "", message: "", retryAfter: 0) }
  static func body(of unanswered: OneRPCUnanswered) -> API.ErrorBody { Self.byOneRPC.body }
}

private struct SignedOut: OneRPCSignedOutHandler {
  /// The shelves that a listShelves answers.
  var shelves: [API.Shelf] = []

  func listShelves() async throws(Refused) -> API.ListShelves.Output {
    API.ListShelves.Output(
      shelves: shelves, urlPath: "", marker: API.Extra(), lastMarker: nil, markers: [])
  }

  func putDraft(_ input: API.PutDraft.Input) async throws(Refused) -> API.PutDraft.Output {
    API.PutDraft.Output(shelf: shelf(notes: [input.note]))
  }

  func ping() async throws(Refused) {}

  func wake() async throws(Refused) {}

  func countShelves() async throws(Refused) -> API.CountShelves.Output {
    API.CountShelves.Output(count: 0)
  }

  func `is`(_ input: API.Is.Input) async throws(Refused) {}
}

private struct SignedIn: OneRPCSignedInHandler {
  func putNote(_ input: API.PutNote.Input, as identity: Int) async throws(Refused)
    -> API.PutNote.Output
  {
    throw .byOneRPC
  }

  func dropNote(_ input: API.DropNote.Input, as identity: Int) async throws(Refused) {}

  func whoAmI(as identity: Int) async throws(Refused) -> API.WhoAmI.Output { throw .byOneRPC }

  func keep(as identity: Int) async throws(Refused) {}

  func kEEP(as identity: Int) async throws(Refused) {}

  func pOST(_ input: API.POST.Input, as identity: Int) async throws(Refused) -> API.POST.Output {
    throw .byOneRPC
  }
}

private func answered(to request: OneRPCRequest, by signedOut: SignedOut = SignedOut()) async
  -> OneRPCAnswer<Refused>
{
  await oneRPCAnswer(
    verb: request.verb.rawValue, path: "/" + request.path, body: request.body ?? Data(),
    signedOut: signedOut, signedIn: SignedIn()
  ) { call throws(Refused) in await call(1) }
}

private func answered(toPutDraft body: String) async -> OneRPCAnswer<Refused> {
  await answered(to: .post(name: "PutDraft", body: Data(body.utf8)))
}

private struct Answering: OneRPCSignedOutTransport {
  let answer: OneRPCResponse

  init(_ body: String, status: Int = 200) {
    answer = OneRPCResponse(status: status, body: Data(body.utf8))
  }

  func send(_ request: OneRPCRequest) async throws(Never) -> OneRPCResponse { answer }
}

private func noteJSON(words: String = "0") -> String {
  #"{"id":"","body":"","pinned":false,"tags":[],"length":0,"revision":0,"edits":[],"flags":[],"words":\#(words),"marks":[]}"#
}

private func shelfJSON(
  notes: String = "", weight: String = "0", rows: String = "", attachment: String? = nil
) -> String {
  #"{"name":"","notes":[\#(notes)],"weight":\#(weight),"heights":[],"rows":[\#(rows)],"slots":[]"#
    + (attachment.map { #","attachment":\#($0)"# } ?? "") + "}"
}

/// Shelves inside shelves, four levels of JSON for each, around the innermost.
private func shelvesJSON(_ count: Int, around innermost: String) -> String {
  (0..<count).reduce(innermost) { inner, _ in
    shelfJSON(attachment: #"{"shelves":{"shelves":[\#(inner)]}}"#)
  }
}

private func shelf(notes: [API.Note] = [], rows: [[API.Note]] = []) -> API.Shelf {
  API.Shelf(name: "", notes: notes, weight: 0, heights: [], rows: rows, slots: [])
}

private func shelves(_ count: Int, around innermost: API.Shelf) -> API.Shelf {
  (0..<count).reduce(innermost) { inner, _ in
    var outer = shelf()
    outer.attachment = .shelves(API.Clipping(shelves: [inner]))
    return outer
  }
}

/// An answer to listShelves. A shelf in it stands under two levels, and holds one more, its empty lists.
private func output(_ shelf: String) -> String {
  #"{"shelves":[\#(shelf)],"url_path":"","marker":{},"markers":[]}"#
}

/// A putDraft's input. A shelf in it stands under four levels.
private func input(_ shelf: String, note: String = noteJSON()) -> String {
  #"{"note":\#(note),"weight":0,"attachment":{"shelves":{"shelves":[\#(shelf)]}}}"#
}

/// 480 levels, which overflow 512 KB where they are decoded.
private let shelvesOf480Levels = shelvesJSON(120, around: shelfJSON())
private let aMegabyteOfBrackets = String(repeating: "[", count: 1 << 20)

private let misfit = OneRPCMisfit(
  place: nil, problem: "nested deeper than 64", nameOfTheWhole: "the body")
private let problemOfALongExponentNumber = "a number with an exponent and more than 100 characters"

struct WhatArrivesTests {
  @Test func anAnswerAtTheBoundOfDepthIsReadOnTheSmallestStackAndADeeperOneIsRefused() async throws
  {
    let atTheBound = output(shelvesJSON(15, around: shelfJSON()))
    let read = try await onSmallStacks { try await Answering(atTheBound).listShelves() }
    #expect(read.shelves == [shelves(15, around: shelf())])
    let aLevelDeeper = output(shelvesJSON(15, around: shelfJSON(rows: "[]")))
    for body in [aLevelDeeper, output(shelvesOf480Levels), aMegabyteOfBrackets] {
      for status in [200, 409] {
        let why = try await onSmallStacks { () -> OneRPCMisfit? in
          do throws(OneRPCCallError<Never>) {
            _ = try await Answering(body, status: status).listShelves()
          } catch .unreadableAnswer(_, _, let why) {
            return why
          } catch {}
          return nil
        }
        #expect(why == misfit, "\(body.count) bytes, \(status)")
      }
    }
    #expect(misfit.description == "the body: nested deeper than 64")
  }

  @Test func aRequestAtTheBoundOfDepthIsReadOnTheSmallestStackAndADeeperOneIsRefused() async throws
  {
    let atTheBound = input(shelvesJSON(14, around: shelfJSON(notes: noteJSON())))
    let read = try await onSmallStacks { await answered(toPutDraft: atTheBound) }
    #expect(read.outcome == .output(method: "PutDraft"))
    let aLevelDeeper = input(shelvesJSON(14, around: shelfJSON(rows: "[\(noteJSON())]")))
    for bad in [aLevelDeeper, input(shelvesOf480Levels), aMegabyteOfBrackets] {
      let answer = try await onSmallStacks { await answered(toPutDraft: bad) }
      #expect(answer.response.status == 400)
      #expect(answer.outcome == .unanswered(.unreadableInput(method: "PutDraft", why: misfit)))
    }
  }

  /// The number is in the innermost shelf, whose empty lists are the last levels that the bound lets a body have.
  @Test func aNumberInABodyAtTheBoundOfDepthIsToldOnTheSmallestStack() async throws {
    let shelf = shelfJSON(weight: "1e400")
    func why(_ place: String) -> OneRPCMisfit {
      OneRPCMisfit(
        place: place + ".weight",
        problem: "expected a number a Double holds, found another number",
        nameOfTheWhole: "the body")
    }
    let answer = output(shelvesJSON(15, around: shelf))
    let unread = try await onSmallStacks { () -> OneRPCMisfit? in
      do throws(OneRPCCallError<Never>) {
        _ = try await Answering(answer).listShelves()
      } catch .unreadableAnswer(_, _, let why) {
        return why
      } catch {}
      return nil
    }
    let inner = ".attachment.shelves.shelves[0]"
    #expect(unread == why("shelves[0]" + String(repeating: inner, count: 15)))

    let request = input(shelvesJSON(14, around: shelf))
    let answered = try await onSmallStacks { await answered(toPutDraft: request) }
    #expect(
      answered.outcome
        == .unanswered(
          .unreadableInput(
            method: "PutDraft", why: why(String(String(repeating: inner, count: 15).dropFirst())))))
  }

  /// What the other side would refuse is told where it is made.
  @Test func aValueAtTheBoundOfDepthIsWrittenOnTheSmallestStackAndADeeperOneIsRefused()
    async throws
  {
    let (good, bad) = (
      shelves(15, around: shelf()), shelves(15, around: shelf(rows: [[]] as [[API.Note]]))
    )
    let list = OneRPCRequest.get(name: "ListShelves")
    let written = try await onSmallStacks {
      await answered(to: list, by: SignedOut(shelves: [good]))
    }
    #expect(written.response.status == 200)
    let output = try JSONDecoder().decode(API.ListShelves.Output.self, from: written.response.body)
    #expect(output.shelves == [good])
    let refused = try await onSmallStacks {
      await answered(to: list, by: SignedOut(shelves: [bad]))
    }
    #expect(refused.response.status == 500)
    #expect(
      refused.outcome == .unanswered(.unwritableOutput(method: "ListShelves", why: misfit)))

    let held = API.Note(
      id: "", body: "", pinned: false, tags: [], length: 0, revision: 0, edits: [], flags: [],
      words: 0, marks: [])
    func input(_ innermost: API.Shelf) -> API.PutDraft.Input {
      API.PutDraft.Input(
        note: held, weight: 0,
        attachment: .shelves(API.Clipping(shelves: [shelves(14, around: innermost)])))
    }
    let transport = Answering(#"{"shelf":\#(shelfJSON())}"#)
    let (sent, unsent) = (input(shelf(notes: [held])), input(shelf(rows: [[held]])))
    _ = try await onSmallStacks { try await transport.putDraft(sent) }
    await #expect(
      throws: OneRPCCallError<Never>.unwritableInput(method: "PutDraft", why: misfit)
    ) {
      try await transport.putDraft(unsent)
    }

    func board(_ innermost: API.Shelf) -> API.Board {
      API.Board(
        first: .shelves(API.Clipping(shelves: [shelves(14, around: innermost)])), all: [],
        slots: [])
    }
    _ = try board(shelf(notes: [held])).json()
    let error = try #require(throws: OneRPCMisfit.self) {
      try board(shelf(rows: [[held]])).json()
    }
    #expect(error.description == "the document Board: nested deeper than 64")
  }

  /// What stands beside another is no deeper, and a bracket in a string opens nothing.
  @Test func onlyWhatIsOpenAtOnceCountsAsDepth() {
    let lists = String(repeating: "[", count: 64) + String(repeating: "]", count: 64)
    #expect(refusal(of: lists) == nil)
    #expect(refusal(of: "[\(lists)]") == misfit)
    let objects = String(repeating: #"{"a":"#, count: 64) + "1" + String(repeating: "}", count: 64)
    #expect(refusal(of: objects) == nil)
    #expect(refusal(of: #"{"a":\#(objects)}"#) == misfit)
    #expect(
      refusal(of: "[\(String(repeating: "[],{},", count: 1000))1]") == nil)
    let brackets = String(repeating: "[{", count: 1000)
    #expect(
      refusal(of: #"{"\#(brackets)":"\"\#(brackets)\\","a":[]}"#) == nil)
  }

  /// Each takes less than a tenth of the bound.
  @Test func anAnswerAndARequestOf100_000StructsAreRead() async throws {
    let notes = Array(repeating: noteJSON(), count: 100_000).joined(separator: ",")
    let answer = output(shelfJSON(notes: notes))
    let (read, time) = try await timed { try await Answering(answer).listShelves() }
    #expect(read.shelves[0].notes.count == 100_000)
    #expect(time < .seconds(60))
    let request = input(shelfJSON(notes: notes))
    let (answered, timeOfARequest) = try await timed { await answered(toPutDraft: request) }
    #expect(answered.outcome == .output(method: "PutDraft"))
    #expect(timeOfARequest < .seconds(60))
  }

  /// Each takes less than a tenth of the bound, and digits taken at the square of their number ten times it.
  @Test func aNumberOfAMillionDigitsWhereAnIntGoesIsRefusedInATimeThatGrowsWithItsSizeAlone()
    async throws
  {
    let digits = String(repeating: "9", count: 1_000_000)
    let isNoInt = "expected a whole number from -2^63 to 2^63 - 1, found another number"
    for (number, place, problem) in [
      (digits, "words", isNoInt), ("1.5" + digits, "words", isNoInt),
      ("0.5" + digits, "words", isNoInt), ("1e" + digits, nil, problemOfALongExponentNumber),
    ] {
      func why(at note: String) -> OneRPCMisfit {
        OneRPCMisfit(
          place: place.map { "\(note).\($0)" }, problem: problem, nameOfTheWhole: "the body")
      }
      let answer = output(shelfJSON(notes: noteJSON(words: number)))
      let (refused, time) = try await timed { () -> OneRPCMisfit? in
        do throws(OneRPCCallError<Never>) {
          _ = try await Answering(answer).listShelves()
        } catch .unreadableAnswer(_, _, let why) {
          return why
        } catch {}
        return nil
      }
      #expect(refused == why(at: "shelves[0].notes[0]"), "\(number.prefix(4))")
      #expect(time < .seconds(3), "\(number.prefix(4))")
      let request = input(shelfJSON(), note: noteJSON(words: number))
      let (answered, timeOfARequest) = try await timed { await answered(toPutDraft: request) }
      #expect(
        answered.outcome
          == .unanswered(.unreadableInput(method: "PutDraft", why: why(at: "note"))),
        "\(number.prefix(4))")
      #expect(timeOfARequest < .seconds(3), "\(number.prefix(4))")
    }
  }

  /// longestWithExponent in Sources/Runtime/API/Runtime.swift says why. Of the numbers below, the one with 38 nines has an
  /// exponent that a Decimal holds, and ends the process all the same where it is decoded.
  @Test func aNumberWithAnExponentIsReadIn100CharactersAndRefusedInMore() async throws {
    func words(_ number: String) async throws -> Int {
      try await Answering(output(shelfJSON(notes: noteJSON(words: number)))).listShelves()
        .shelves[0].notes[0].words
    }
    func zeros(_ count: Int) -> String { String(repeating: "0", count: count) }
    let whole = 9_007_199_254_740_993
    for number in ["\(whole)\(zeros(80))e-80", "\(whole).\(zeros(1_000_000))", "\(whole)E0"] {
      #expect(try await words(number) == whole, "\(number.prefix(30))")
    }
    let why = OneRPCMisfit(
      place: nil, problem: problemOfALongExponentNumber, nameOfTheWhole: "the body")
    #expect(why.description == "the body: a number with an exponent and more than 100 characters")
    let nines = String(repeating: "9", count: 38)
    for number in [
      "\(whole)\(zeros(81))e-81", "\(whole)\(zeros(200))E-200", "0.\(zeros(115))\(whole)e131",
      "0.\(zeros(91))\(nines)e107",
      "\(whole)\(zeros(1_000_000))e-1000000",
    ] {
      let body = output(shelfJSON(notes: noteJSON(words: number)))
      await #expect(
        throws: OneRPCCallError<Never>.unreadableAnswer(
          method: "ListShelves", response: OneRPCResponse(status: 200, body: Data(body.utf8)),
          why: why)
      ) {
        try await Answering(body).listShelves()
      }
      let request = await answered(
        toPutDraft: input(shelfJSON(), note: noteJSON(words: number)))
      #expect(request.outcome == .unanswered(.unreadableInput(method: "PutDraft", why: why)))
    }
    // under a key that no type names, in what is JSON
    #expect(
      refusal(of: #"{"extra":1\#(zeros(97))e1}"#) == nil)
    #expect(
      refusal(of: #"{"extra":1\#(zeros(98))e1}"#) == why)
    // a line of dashes after a word, as in a page of text, is no number: the decoder refuses that as no JSON
    #expect(
      refusal(of: "three\(String(repeating: "-", count: 101))")?.problem
        == "not JSON")
    // what stands in a string or beside another number is no part of one
    let digits = String(repeating: "1e1", count: 100)
    #expect(
      refusal(of: #"{"\#(digits)":"\#(digits)"}"#) == nil
    )
    #expect(
      refusal(of: "[\(String(repeating: "1e1,", count: 100))1]") == nil)
  }
}
