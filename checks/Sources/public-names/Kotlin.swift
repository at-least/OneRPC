/// The declarations of a list that integration/kotlin's listPublicNames wrote.
func kotlinDeclarations(list: String) -> [Declaration] {
  list.split(separator: "\n").map { line in
    let fields = line.split(separator: "\t", maxSplits: 2).map(String.init)
    // a property that may be set is read as one that may not
    let isSettable = fields[2].hasPrefix("var ")
    let written = isSettable ? "val \(fields[2].dropFirst(4))" : fields[2]
    let read = parts(written)
    // a trait, as a supertype, has dots of its own
    let names = fields[0].split(separator: ".:", maxSplits: 1)
    return Declaration(
      path: names[0].split(separator: ".").map(String.init) + names.dropFirst().map { ": \($0)" },
      text: fields[2], isTold: fields[1] == "told", head: read?.head ?? written,
      parameters: read?.parameters.map {
        let halves = $0.split(separator: " = ", maxSplits: 1)
        return Parameter(text: String(halves[0]), isOptional: halves.count == 2, isNamed: false)
      }, tail: read?.tail ?? "", isSettable: isSettable)
  }
}
