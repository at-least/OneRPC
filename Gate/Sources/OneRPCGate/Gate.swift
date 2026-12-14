public import OneGate

extension Repository {
  /// The gate: OneRPC's checks, each ending it, and its tests; then every app's tests.
  public func parts(mac: String) -> [Part] {
    [
      Part("onerpc") { (steps) throws(PartStopped) in
        try steps.check("format") { try checkSwiftLayout() }
        try steps.check("acceptance") { try acceptanceTestsUseThePublicAPIAlone() }
        try steps.check("build") { try build() }
        try steps.check("kotlin-lint") { try lintKotlin() }
        try steps.step("test") { try tests() }
      },
      appsPart(mac: mac),
    ]
  }
}
