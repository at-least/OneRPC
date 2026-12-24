import ProcessRunner
import Testing

@testable import readme_package

@Test func whatACommandPrintsToEitherIsOneTextInTheOrderItWasWritten() throws {
  let shown = try passing(
    ["sh", "-c", "echo one; echo two >&2; echo three"], in: ".", stoppingAfter: .seconds(60),
    fix: "mend it")
  #expect(shown == "one\ntwo\nthree")
}

@Test func aCommandThatFailsIsRefusedWithTheFixAndItsEndLast() {
  let refused = #expect(throws: Refused.self) {
    try passing(["sh", "-c", "exit 3"], in: ".", stoppingAfter: .seconds(60), fix: "mend it")
  }
  #expect(refused?.description == "mend it: sh -c exit 3 ended with exit status 3")
}

@Test func aCommandPastTheBoundOfItsCallIsEndedAndRefusedWithThatBound() {
  let refused = #expect(throws: Refused.self) {
    try passing(["sleep", "60"], in: ".", stoppingAfter: .seconds(1), fix: "mend it")
  }
  let said = refused?.description ?? "nothing"
  #expect(
    said.hasPrefix("mend it: sleep 60 ended with its stop past its bound of 1 s: "),
    "it said: \(said)")
}
