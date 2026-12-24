import ProcessRunner

/// The newest tag v<numbers> that this commit descends from.
func lastVersion(in repository: String) throws -> String {
  let tags = try answer(
    ["git", "tag", "--merged", "HEAD", "--list", "v*", "--sort=-version:refname"], in: repository)
  guard
    let last = tags.split(separator: "\n").first(where: { $0.wholeMatch(of: /v[0-9.]+/) != nil })
  else {
    throw Refused(
      "no tag v<version> is on a commit that HEAD descends from, so no last version is known to compare the public names with: this clone was made without its tags or its history. Run git fetch --tags origin, or git fetch --tags --unshallow origin where git rev-parse --is-shallow-repository prints true"
    )
  }
  return String(last)
}

/// README.md's manifest is to name a version that is not older than the last one, tag.
func refuseAnOlderManifest(readme: String, than tag: String) throws(Refused) {
  let named = readme.firstMatch(of: /one-rpc\.git", \.upToNextMinor\(from: "([0-9.]+)"\)/)?.1
  let numbers = { (version: Substring) in version.split(separator: ".").compactMap { Int($0) } }
  guard let named, !numbers(named).lexicographicallyPrecedes(numbers(tag.dropFirst())) else {
    throw Refused(
      "README.md's manifest names \(named.map { "version \($0)" } ?? "no version") of OneRPC, and the last version is \(tag): write .upToNextMinor(from: \"\(tag.dropFirst())\") there, or the version that is tagged next"
    )
  }
}
