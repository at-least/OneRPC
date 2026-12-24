public import Foundation

/// The whole of a project's generate program. With no word, as `swift run generate`, it writes each Config's files;
/// with the one word release it writes each schema's wire down as released, before a build that ships, and nothing while
/// a file of any Config is not what its schema generates. It says what it began with, of each version whether a record
/// holds it, of each file whether it wrote it or left it unchanged, of a release what is released now and was not
/// before, and how it ended. A file that holds the same already is not written, so its date stays and a build does not
/// take it for a change. Any other word is refused, and so is a fault of any Config, before a file is written: a misspelt
/// release that wrote the files alone would leave what ships free to change.
public func generateMain(_ configs: [Config], root: URL) -> Never {
  let start = ContinuousClock.now
  do {
    try carryOut(
      Array(CommandLine.arguments.dropFirst()), of: configs, root: root,
      elapsed: { ContinuousClock.now - start },
      // written at once, as print would hold a line back until after a refusal, or for good where the run is killed
      say: { FileHandle.standardOutput.write(Data("\($0)\n".utf8)) })
    exit(0)
  } catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
  }
}

private enum Asked {
  case generate
  case release
}

private func asked(by words: [String]) throws(Refusal) -> Asked {
  switch words {
  case []: return .generate
  case ["release"]: return .release
  default:
    throw Refusal(
      "the generate program does not take \"\(words.joined(separator: " "))\", and wrote nothing; give it no word to write the files, or the one word release, before a build that ships, to write the schema's wire down as released"
    )
  }
}

/// Writes what the words ask, in the order of the Configs, then of the paths, so a write that fails leaves the same
/// files replaced each time. Whatever is read is read before a file is written.
func carryOut(
  _ words: [String], of configs: [Config], root: URL, elapsed: () -> Duration,
  say: (String) -> Void
) throws {
  guard !configs.isEmpty else {
    throw Refusal("generateMain is given no Config; give it one for each version of the API")
  }
  let checked = try configs.map { try checked($0) }
  // one version's files may be written for two modules, and its record is one file
  var versions: [CheckedConfig] = []
  for config in checked where !versions.contains(where: { $0.version == config.version }) {
    versions.append(config)
  }
  try refuseOneFolderOfTwo(versions)
  try refuseOneFileOfTwo(checked, root: root)
  let asked = try asked(by: words)
  say(
    "OneRPC: \(asked) begins, of \(versions.map(\.version).joined(separator: ", ")), under the root \(root.absoluteURL.path)"
  )
  let read = try checked.map { (config: $0, wire: try readSchema($0, root: root)) }
  let ofVersions = versions.compactMap { version in
    read.first { $0.config.version == version.version }
  }
  let files = read.flatMap { $0.config.files(of: $0.wire.schema) }
  let toWrite: [(file: GeneratedFile, released: String?)]
  switch asked {
  case .generate: toWrite = files.map { ($0, nil) }
  case .release:
    try refuseStale(try files.filter { try !holds($0.text, at: $0.path, root: root) }.map(\.path))
    toWrite = ofVersions.map { config, wire in
      let new = newlyReleased(of: wire.schema, beside: wire.released)
      let what =
        new.isEmpty
        ? "nothing is released that was not before"
        : "released now and not before, which cannot be taken back: \(new.joined(separator: ", "))"
      return (config.record(of: wire.schema), "OneRPC: \(config.version): \(what)")
    }
  }
  let isHeld = try toWrite.map { try holds($0.file.text, at: $0.file.path, root: root) }
  for (config, wire) in ofVersions {
    say(
      wire.released == nil
        ? "OneRPC: \(config.version) has no record \(config.recordPath), so nothing of it was released before, and any change of it passes until the word release writes one"
        : "OneRPC: \(config.version) is held to its record \(config.recordPath), and a change of what that has is refused"
    )
  }
  for ((file, released), isHeld) in zip(toWrite, isHeld) {
    if !isHeld {
      try write(file, root: root)
    }
    say("OneRPC: \(isHeld ? "unchanged" : "wrote") \(file.path)")
    if let released {
      say(released)
    }
  }
  let unchanged = isHeld.count { $0 }
  say(
    "OneRPC: \(asked) is done in \(Int(elapsed() / .milliseconds(1))) ms: wrote \(isHeld.count - unchanged), unchanged \(unchanged)"
  )
}

private func write(_ generated: GeneratedFile, root: URL) throws(Refusal) {
  let file = fileWritten(at: generated.path, root: root)
  do {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(generated.text.utf8).write(to: file, options: .atomic)
  } catch {
    throw Refusal(
      "\(generated.path) cannot be written, \(error); the files named above it are new, or were so already, and it and those after it are as they were; mend what the error names and run the same command again, which writes the rest"
    )
  }
}

/// A record made while the files are of another schema would hold a wire that no build has.
private func refuseStale(_ paths: [String]) throws(Refusal) {
  guard !paths.isEmpty else { return }
  throw Refusal(
    "release wrote nothing, as \(paths.joined(separator: " and ")) \(paths.count == 1 ? "is" : "are") not what the schema generates, and the apps and the server are built of the files as they are, not of what would be released; run the generate program with no word (swift run generate), commit what it wrote, then run it with the word release again (swift run generate release)"
  )
}

/// Asked on every system, as is the next: a project is generated on Linux too, and built on a Mac.
private func refuseOneFolderOfTwo(_ versions: [CheckedConfig]) throws(Refusal) {
  var found: [String: CheckedConfig] = [:]
  for config in versions {
    if let first = found.updateValue(config, forKey: nameOnAMac(config.version)) {
      throw Refusal(
        "two Configs have the versions \(first.version) and \(config.version), which differ in capitals alone, so a Mac holds \(first.schemaFolder) and \(config.schemaFolder) as one folder; give one another version"
      )
    }
  }
}

/// By the file each path is of: one that leaves the root and comes back, or goes through a link, names a file by another
/// path.
private func refuseOneFileOfTwo(_ configs: [CheckedConfig], root: URL) throws(Refusal) {
  var found: [String: (path: String, file: String)] = [:]
  for path in configs.flatMap({ $0.plannedFiles.map(\.path) }) {
    let file = fileWritten(at: path, root: root).path
    guard let first = found.updateValue((path, file), forKey: nameOnAMac(file)) else { continue }
    let own =
      "and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own"
    if first.path.utf8.elementsEqual(path.utf8) {
      throw Refusal("two Configs write \(path), \(own)")
    }
    if first.file.utf8.elementsEqual(file.utf8) {
      throw Refusal(
        "two Configs write \(first.path) and \(path), which are one file, \(file), \(own)")
    }
    let two =
      nameOnAMac(first.path) == nameOnAMac(path)
      ? "which" : "whose files, \(first.file) and \(file),"
    throw Refusal(
      "two Configs write \(first.path) and \(path), \(two) differ in capitals or in the spelling of an accent alone, so a Mac holds them as one file, \(own), whose name differs in more"
    )
  }
}
