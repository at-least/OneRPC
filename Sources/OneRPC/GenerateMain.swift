public import Foundation

/// The whole of a project's generate program. With no word, as `swift run generate`, it writes each Config's files;
/// with the one word release it writes each schema's wire down as released, before a build that ships. It says each file
/// it wrote. Any other word is refused, and so is a fault of any Config, before a file is written: a misspelt release
/// that wrote the files alone would leave what ships free to change.
public func generateMain(_ configs: [Config], root: URL) -> Never {
  do {
    try carryOut(Array(CommandLine.arguments.dropFirst()), of: configs, root: root) { print($0) }
    exit(0)
  } catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
  }
}

/// Writes what the words ask, in the order of the Configs, then of the paths, so a write that fails leaves the same
/// files replaced each time.
func carryOut(
  _ words: [String], of configs: [Config], root: URL, say: (String) -> Void
) throws {
  for (path, text) in try files(for: words, of: configs, root: root) {
    let file = root.appending(path: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    // an atomic write puts a file in a link's place, and what the link names would stay as it was
    try Data(text.utf8).write(to: file.resolvingSymlinksInPath(), options: .atomic)
    say("OneRPC: wrote \(path)")
  }
}

private func files(
  for words: [String], of configs: [Config], root: URL
) throws -> [(path: String, text: String)] {
  guard !configs.isEmpty else {
    throw Refusal("generateMain is given no Config; give it one for each version of the API")
  }
  let checked = try configs.map { try checked($0) }
  try refuseOneFileOfTwo(checked, root: root)
  switch words {
  case []:
    return try checked.flatMap { config in
      try generate(config, root: root).sorted { $0.key < $1.key }
        .map { (path: $0.key, text: $0.value) }
    }
  case ["release"]:
    return try checked.map { try record(of: $0, root: root) }
  default:
    throw Refusal(
      "the generate program does not take \"\(words.joined(separator: " "))\", and wrote nothing; give it no word to write the files, or the one word release, before a build that ships, to write the schema's wire down as released"
    )
  }
}

/// By the file each path is of: one that leaves the root and comes back names a file by another path.
private func refuseOneFileOfTwo(_ configs: [CheckedConfig], root: URL) throws {
  var found: Set<String> = []
  for path in configs.flatMap({ $0.paths.sorted() }) {
    guard found.insert(root.appending(path: path).standardizedFileURL.path).inserted else {
      throw Refusal(
        "two Configs write \(path), and one's would be lost; give each a module, a Kotlin package and a TypeScript folder of its own"
      )
    }
  }
}

// these two go with 0.23.0

@available(
  *, unavailable,
  message:
    "end the generate program with generateMain([config()], root: root()), which reads its words itself"
)
public func write(_ config: Config, root: URL) throws {
  fatalError("unavailable")
}

@available(
  *, unavailable,
  message:
    "end the generate program with generateMain([config()], root: root()), which reads its words itself"
)
public func release(_ config: Config, root: URL) throws {
  fatalError("unavailable")
}
