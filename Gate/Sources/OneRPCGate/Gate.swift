public import GateRun

extension Repository {
  /// The gate: OneRPC's checks, each ending it, and its tests; then every app's tests.
  public func parts(mac: String, say: @escaping @Sendable (Line) -> Void) -> [Part] {
    [
      Part("onerpc", holds: "the module's layout, build, Kotlin lint and tests") { steps in
        try checkSwiftLayout()
        try acceptanceTestsUseThePublicAPIAlone()
        try build()
        try lintKotlin()
        try steps.step("test") { try tests() }
      },
      appsPart(mac: mac, say: say),
    ]
  }
}
