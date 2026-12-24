import Foundation
import OneRPC
import ProcessRunner

/// Writes an API's files as this commit's module writes them of the schema that the folder holds, and gives their paths in
/// it.
func write(_ config: Config, ofPackage package: String, in folder: String) throws -> [String] {
  let root = URL(fileURLWithPath: "\(folder)/\(package)/", isDirectory: true)
  return try generate(config, root: root).map { path, text in
    let file = root.appending(path: path).standardizedFileURL
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: file, atomically: true, encoding: .utf8)
    return String(file.path.dropFirst(folder.count + 1))
  }.sorted()
}

/// Each file that the last version generated is compared, or left out with why, which is said; and each compared is one it
/// had.
func refuseAFileNotCompared(
  in last: String, version: String, compared: Set<String>, leftOut: [String: String]
) throws {
  let generated = Set(
    try FileManager.default.subpathsOfDirectory(atPath: last).filter {
      $0.contains(/(^|\/)A(PI|pi)(\.server)?\.generated\.(swift|kt|ts)$/)
    })
  for (file, why) in leftOut.sorted(by: { $0.key < $1.key }) where generated.contains(file) {
    print("public-names: \(file) is not compared: \(why)")
  }
  let unread = generated.subtracting(compared).subtracting(leftOut.keys).sorted()
  guard unread.isEmpty else {
    throw Refused(
      "\(version) has \(unread.joined(separator: ", ")), which this commit's module does not write of that version's schema, so whether their public names are there is not known: have the module write them again; or, where an API or its place in integration/ is new since then, change apis in checks/Sources/public-names/ComparedAPIs.swift to what \(version) has"
    )
  }
  let new = compared.subtracting(generated).sorted()
  guard new.isEmpty else {
    throw Refused(
      "\(version) has no \(new.joined(separator: ", ")) to compare with: apis in checks/Sources/public-names/ComparedAPIs.swift is to name the APIs and the places that \(version) has"
    )
  }
}
