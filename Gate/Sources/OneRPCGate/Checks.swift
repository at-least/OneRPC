import Foundation
import OneGate

extension Repository {
  /// swift-format's lint of the Swift written by hand.
  public func checkSwiftLayout() throws {
    try refuseFilesSwiftFormatWouldChange(swiftFilesWrittenByHand, fix: "make format rewrites it")
  }

  /// Rewrites the layout of the Swift written by hand.
  public func formatSwift() throws {
    try rewriteBySwiftFormat(swiftFilesWrittenByHand)
  }

  /// A test of what is not public is a unit test: the acceptance tests use what a consumer can.
  public func acceptanceTestsUseThePublicAPIAlone() throws {
    for file in try files(under: ["Tests/AcceptanceTests"], endingIn: ".swift", repository: root) {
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
    try passing(["swift", "build", "--build-tests"], fix: "mend the build's errors above")
  }

  /// `swift test`, already built: it fails unless some tests ran and passed.
  public func tests() throws {
    try passing(
      swiftTest(["--skip-build"]), fix: "mend the failing tests above",
      passed: { swiftTestsPassedInAll($0) > 0 })
  }
}
