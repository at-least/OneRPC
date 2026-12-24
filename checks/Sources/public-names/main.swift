import Foundation
import ProcessRunner

// Refuses a public name of a generated file that the last version has and this commit neither has nor tells of. The last
// version's files are read from its tag, and this commit's are written by the module from that version's schema, so that a
// change of the schema that integration/ is tested on is no change of a name. Run from the repository's root.

func publicNamesAreKept(root: String) async throws {
  let version = try lastVersion(in: root)
  print(
    "public-names: this commit is compared with \(version), the newest tag that it descends from")
  try refuseAnOlderManifest(
    readme: try String(contentsOfFile: "\(root)/README.md", encoding: .utf8), than: version)

  let folder = "\(root)/.build/public-names"
  let (last, now) = ("\(folder)/last", "\(folder)/now")
  let files = FileManager.default
  if files.fileExists(atPath: folder) { try files.removeItem(atPath: folder) }
  for one in [last, now] {
    try files.createDirectory(atPath: one, withIntermediateDirectories: true)
    let archive = "\(one).tar"
    _ = try answer(
      ["git", "archive", "--output", archive, version, "integration"], in: root)
    _ = try answer(["tar", "-xf", archive, "-C", one])
  }
  let modules = try apis.map { try write($0.config, ofPackage: $0.folder, in: now) }
  try refuseAFileNotCompared(
    in: last, version: version, compared: Set(modules.joined()), leftOut: leftOut)
  let refusals = try await refusals(
    of: modules, last: last, now: now, version: version, root: root)
  guard refusals.isEmpty else { throw Refused(refusals.joined(separator: "\n\n")) }
}

do {
  try await publicNamesAreKept(root: FileManager.default.currentDirectoryPath)
} catch {
  FileHandle.standardError.write(Data("public-names: error: \(error)\n".utf8))
  exit(1)
}
