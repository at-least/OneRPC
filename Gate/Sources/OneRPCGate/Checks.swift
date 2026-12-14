import Foundation
import GateRun

extension Repository {
  /// swift-format's lint of the Swift written by hand.
  public func checkSwiftLayout() throws {
    let (end, output) = try attempt(
      ["swift", "format", "lint", "--strict", "--parallel"] + swiftFilesWrittenByHand)
    guard end == .exited(0), output.isEmpty else {
      throw Refused("\(output)\nthe layout is not .swift-format's: make format rewrites it")
    }
  }

  /// Rewrites the layout of the Swift written by hand.
  public func formatSwift() throws {
    let (end, output) = try attempt(
      ["swift", "format", "format", "--in-place", "--parallel"] + swiftFilesWrittenByHand)
    guard end == .exited(0) else {
      throw Refused("\(output)\nswift format did not rewrite the files")
    }
  }

  /// A test of what is not public is a unit test: the acceptance tests use what a consumer can.
  public func acceptanceTestsUseThePublicAPIAlone() throws {
    for file in try files(under: ["Tests/AcceptanceTests"], endingIn: ".swift") {
      let lines = try text(file).split(separator: "\n", omittingEmptySubsequences: false)
        .enumerated()
      for (index, line) in lines where line.contains("@testable") {
        throw Refused(
          "\(file):\(index + 1) imports with @testable: a test that needs what is not public is a unit test, in "
            + "Tests/OneRPCTests")
      }
    }
  }

  public func build() throws {
    let (end, output) = try attempt(["swift", "build", "--build-tests"])
    guard end == .exited(0) else { throw Refused("\(why(output))\nthe build failed") }
  }

  /// `swift test`, already built: it fails unless some tests ran and passed.
  public func tests() throws {
    try swiftTestPassing(
      swiftTest(["--skip-build"]), what: "the module's tests did not run and pass"
    ) {
      !$0.contains("Test run with 0 tests") && swiftTestsRan($0) > 0
    }
  }
}
