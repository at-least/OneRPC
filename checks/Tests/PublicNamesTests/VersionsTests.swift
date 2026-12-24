import Foundation
import ProcessRunner
import Testing

@testable import public_names

/// A repository of commits one, two on main and three beside them, whose tags are those given, by commit.
private func withRepository(tags: [(String, String)], _ test: (String) throws -> Void) throws {
  let files = FileManager.default
  let folder = files.temporaryDirectory.appending(path: "public-names-\(UUID().uuidString)").path
  try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
  defer { try? files.removeItem(atPath: folder) }
  func git(_ words: String...) throws {
    let own = [
      "-c", "user.name=a", "-c", "user.email=a@example.com", "-c", "tag.gpgSign=false", "-c",
      "commit.gpgSign=false",
    ]
    _ = try answer(["git"] + own + words, in: folder)
  }
  try git("init", "--quiet", "--initial-branch=main")
  func commit(_ name: String) throws {
    try git("commit", "--quiet", "--allow-empty", "--message", name)
    for (tag, _) in tags where tags.contains(where: { $0 == (tag, name) }) { try git("tag", tag) }
  }
  try commit("one")
  try git("checkout", "--quiet", "-b", "beside")
  try commit("three")
  try git("checkout", "--quiet", "main")
  try commit("two")
  try test(folder)
}

@Test func theLastVersionIsTheNewestTagThatHeadDescendsFrom() throws {
  let tags = [
    ("v0.10.0", "one"), ("v0.9.0", "two"), ("v0.11.0", "three"), ("vigil", "two"),
  ]
  try withRepository(tags: tags) { folder in
    let last = try lastVersion(in: folder)
    #expect(last == "v0.10.0")
  }
}

@Test func aCloneWithoutTheTagsIsRefusedWithTheCommandThatFetchesThem() throws {
  try withRepository(tags: [("v0.11.0", "three")]) { folder in
    let refused = #expect(throws: Refused.self) { try lastVersion(in: folder) }
    #expect(
      refused?.description
        == "no tag v<version> is on a commit that HEAD descends from, so no last version is known to compare the public names with: this clone was made without its tags or its history. Run git fetch --tags origin, or git fetch --tags --unshallow origin where git rev-parse --is-shallow-repository prints true"
    )
  }
}

@Test func theReadmesManifestNamesNoVersionBeforeTheLast() throws {
  let manifest = { (version: String) in
    #".package(url: "https://github.com/at-least/one-rpc.git", .upToNextMinor(from: "\#(version)"))"#
  }
  for version in ["0.10.0", "0.10.1", "0.11.0"] {
    try refuseAnOlderManifest(readme: manifest(version), than: "v0.10.0")
  }
  let refused = #expect(throws: Refused.self) {
    try refuseAnOlderManifest(readme: manifest("0.9.2"), than: "v0.10.0")
  }
  #expect(
    refused?.description
      == "README.md's manifest names version 0.9.2 of OneRPC, and the last version is v0.10.0: write .upToNextMinor(from: \"0.10.0\") there, or the version that is tagged next"
  )
  #expect(throws: Refused.self) { try refuseAnOlderManifest(readme: "", than: "v0.10.0") }
}
