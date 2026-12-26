import Dispatch
public import Foundation

/// The whole of a project's generate program, which ends the process and never returns. With no word, as
/// `swift run generate`, it writes each Config's files; with the one word release it writes each schema's wire down as
/// released, before a build that ships. Any other word is refused, and so is a fault of any Config, before a file is
/// written: a misspelt release that wrote the files alone would leave what ships free to change.
public func generateMain(_ configs: [Config], root: URL) -> Never {
  runGenerateProgram(Array(CommandLine.arguments.dropFirst()), of: configs, root: root)
}

/// generateMain with the words given, as a process's own cannot be set by a test.
func runGenerateProgram(_ words: [String], of configs: [Config], root: URL) -> Never {
  let start = ContinuousClock.now
  let elapsed = { ContinuousClock.now - start }
  do throws(Refusal) {
    try carryOut(words, of: configs, root: root, elapsed: elapsed, say: print(line:))
    exit(0)
  } catch {
    let status: Int32 = 1
    let end =
      "OneRPC: \(askedName(of: words)) failed after \(milliseconds(elapsed())) ms, exit status \(status)"
    do {
      try FileHandle.standardError.write(contentsOf: Data("\(error)\n\(asOneLine(end))\n".utf8))
    } catch {
      // nowhere is left to say it, and the exit status tells of the failure all the same
    }
    exit(status)
  }
}

/// Written at once, as Swift's print would hold a line back until after a refusal, or for good where the run is killed.
/// So one that reads the output and stops early kills the run at the next line, perhaps between two files, and the next
/// run writes the rest.
///
/// Linux sends the signal of such a write to the thread that wrote, a Mac to the process: another thread may take it,
/// and this one comes back with the error before it has. So the run is then ended here, by endBySIGPIPE.
private func print(line: String) throws(Refusal) {
  do {
    try FileHandle.standardOutput.write(contentsOf: Data("\(asOneLine(line))\n".utf8))
  } catch {
    if ((error as? CocoaError)?.underlying as? POSIXError)?.code == .EPIPE {
      endBySIGPIPE()
    }
    throw Refusal(
      "standard output does not take the line \"\(line)\", \(error), and the run stopped there; mend what the error names, or send the output elsewhere, and run the same command again, which writes what is not written yet"
    )
  }
}

/// Comes back only where the run was started with the signal ignored or blocked, and the refusal is said then. A thread
/// made for it sends the signal to itself, as a Mac sends none to a thread of Dispatch's, in which this may be called:
/// raise would send it to the process there, and come back before a thread has taken it.
private func endBySIGPIPE() {
  let isSent = DispatchSemaphore(value: 0)
  Thread {
    raise(SIGPIPE)
    isSent.signal()
  }.start()
  isSent.wait()
}

private enum Asked: String {
  case generate
  case release

  /// nil for words the program does not take.
  init?(_ words: [String]) {
    switch words {
    case []: self = .generate
    case ["release"]: self = .release
    default: return nil
    }
  }
}

/// What the first line and the last of a run call what it was asked: words it does not take stand as they were given.
private func askedName(of words: [String]) -> String {
  Asked(words)?.rawValue ?? "\"\(words.joined(separator: " "))\""
}

private func milliseconds(_ duration: Duration) -> Int {
  Int(duration / .milliseconds(1))
}

/// The first Config of each version, in their order.
private func firstOfEachVersion<Of>(_ configs: [Of], version: (Of) -> String) -> [Of] {
  var found: [Of] = []
  for config in configs where !found.contains(where: { version($0) == version(config) }) {
    found.append(config)
  }
  return found
}

/// Writes what the words ask, in the order of the Configs, then of the paths, so a write that fails leaves the same
/// files replaced each time. Whatever is read is read before a file is written. The line that says what began stands
/// before every check, so that each refusal is read beside the versions and the root it is of.
func carryOut(
  _ words: [String], of configs: [Config], root: URL, elapsed: () -> Duration,
  say: (String) throws(Refusal) -> Void
) throws(Refusal) {
  let named = firstOfEachVersion(configs, version: \.version)
    .map { $0.version.isEmpty ? "\"\"" : $0.version }
  try say(
    "OneRPC: \(askedName(of: words)) begins, of \(named.isEmpty ? "no version" : named.joined(separator: ", ")), under the root \(root.absoluteURL.path)"
  )
  guard !configs.isEmpty else {
    throw Refusal("generateMain is given no Config; give it one for each version of the API")
  }
  let checked = try configs.map { config throws(Refusal) in try checked(config) }
  // one version's files may be written for two modules, and its record is one file
  let versions = firstOfEachVersion(checked, version: \.version)
  try refuseOneFolderOfTwo(versions)
  try refuseOneFileOfTwo(checked, root: root)
  guard let asked = Asked(words) else {
    throw Refusal(
      "the generate program does not take \"\(words.joined(separator: " "))\", and wrote nothing; give it no word to write the files, or the one word release, before a build that ships, to write the schema's wire down as released"
    )
  }
  let read = try versions.map { config throws(Refusal) in
    (config: config, wire: try readSchema(config, root: root))
  }
  let files = checked.flatMap { config in
    read.filter { $0.config.version == config.version }.flatMap {
      config.files(of: $0.wire.schema, runtimes: .built)
    }
  }
  let toWrite: [(file: GeneratedFile, released: String?)]
  switch asked {
  case .generate: toWrite = files.map { ($0, nil) }
  case .release:
    try refuseStale(try pathsOfStale(files, root: root))
    toWrite = read.map { config, wire in
      let new = newlyReleased(of: wire.schema, beside: wire.released)
      let what =
        new.isEmpty
        ? "nothing is released that was not before"
        : "released now and not before, which cannot be taken back: \(new.joined(separator: ", "))"
      return (config.record(of: wire.schema), "OneRPC: \(config.version): \(what)")
    }
  }
  // followed here and not by the write: a folder that the first write makes may have a later path refused on its way
  let writes = try toWrite.map { generated, released throws(Refusal) in
    let followed = try fileWritten(at: generated.path, root: root)
    return (
      text: generated.text, followed: followed, isHeld: try holds(generated.text, in: followed),
      released: released
    )
  }
  for (config, wire) in read {
    try say(
      wire.released == nil
        ? "OneRPC: \(config.version) has no record \(config.recordPath), so nothing of it was released before, and any change of it passes until the word release writes one"
        : "OneRPC: \(config.version) is held to its record \(config.recordPath), and a change of what that has is refused"
    )
  }
  for (text, followed, isHeld, released) in writes {
    if !isHeld {
      try write(text, to: followed)
    }
    try say("OneRPC: \(isHeld ? "unchanged" : "wrote") \(followed.path)")
    if let released {
      try say(released)
    }
  }
  let unchanged = writes.count { $0.isHeld }
  try say(
    "OneRPC: \(asked) is done in \(milliseconds(elapsed())) ms: wrote \(writes.count - unchanged), unchanged \(unchanged)"
  )
}

/// Whole or not at all: who reads the file meanwhile has its text of before or this one.
func write(_ text: String, to followed: FollowedPath) throws(Refusal) {
  do {
    try FileManager.default.createDirectory(
      at: followed.file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: followed.file, options: .atomic)
  } catch {
    throw Refusal(
      "\(followed.path) cannot be written, \(error); each file that a line wrote or unchanged names holds what is generated, and this one and those after it are as they were; mend what the error names and run the same command again, which writes the rest"
    )
  }
}

/// A record made while the files are of another schema would hold a wire that no build has.
private func refuseStale(_ paths: [String]) throws(Refusal) {
  guard !paths.isEmpty else { return }
  throw Refusal(
    paths.map { Fault("\($0) is not what the schema generates") } + [
      Fault(
        "release wrote nothing, as the apps and the server are built of the files as they are, and not of what would be released; run the generate program with no word (swift run generate), commit what it wrote, then run it with the word release again (swift run generate release)"
      )
    ])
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
/// path. Paths that differ in capitals or an accent alone are told as such first, as a system may give their files as one
/// path or as two.
private func refuseOneFileOfTwo(_ configs: [CheckedConfig], root: URL) throws(Refusal) {
  var found: [String: (path: String, file: String)] = [:]
  for path in configs.flatMap({ $0.plannedFiles.map(\.path) }) {
    let file = try fileWritten(at: path, root: root).file.path
    guard let first = found.updateValue((path, file), forKey: nameOnAMac(file)) else { continue }
    let own =
      "and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own"
    if first.path.utf8.elementsEqual(path.utf8) {
      throw Refusal("two Configs write \(path), \(own)")
    }
    let areOnePathOnAMac = nameOnAMac(first.path) == nameOnAMac(path)
    if !areOnePathOnAMac, first.file.utf8.elementsEqual(file.utf8) {
      throw Refusal(
        "two Configs write \(first.path) and \(path), which are one file, \(file), \(own)")
    }
    let two = areOnePathOnAMac ? "which" : "whose files, \(first.file) and \(file),"
    throw Refusal(
      "two Configs write \(first.path) and \(path), \(two) differ in capitals or in the spelling of an accent alone, so a Mac holds them as one file, \(own), whose name differs in more"
    )
  }
}
