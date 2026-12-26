// Which declaration of TypeScript's says what to write in the place of one that is gone. tsc prints the words of some
// uses alone: of a call with another number of arguments or type arguments than are taken it says the number, of a call of
// a text that it is a String, and of a call of an alias the alias's name. So the declaration hangs on how the old one is
// used, and one whose words are not printed of a use is no word of it.

private let callWords = #""write <the new call>""#
private let nameWords = #""write <the new name>""#

/// A type that tsc prints whole of each call and of each use as a value, but of new with another number of arguments than
/// one, or with a type argument.
private func newForm(_ words: String) -> String { "new (renamed: \(words)) => never" }
/// A type that tsc prints whole of each new too.
private func tuple(_ words: String) -> String { "readonly [\(words)]" }

private func isNewForm(_ type: String) -> Bool {
  type.contains(#/^new \(renamed: "write [^"]*"\) => never$/#)
}
private func isTuple(_ type: String) -> Bool { type.contains(#/^readonly \["write [^"]*"\]$/#) }

private struct TypeParameter {
  let written: String
  let name: String
  /// What stands after extends.
  let bound: String?
  let hasDefault: Bool

  init(_ text: String) {
    written = text
    let halves = text.split(separator: " = ", maxSplits: 1)
    let named = halves[0].split(separator: " extends ", maxSplits: 1)
    name = String(named[0])
    bound = named.count == 2 ? String(named[1]) : nil
    hasDefault = halves.count == 2
  }
}

/// The type parameters that stand after a declaration's name, and the type after them where it is a property, a constant
/// or an alias.
private func read(_ text: String) -> (parameters: [TypeParameter], type: String?) {
  let words = #/^((abstract|class|const|declare|function|interface|readonly|static|type) )*/#
  let own = text.replacing(words, with: "")
  guard let name = own.prefixMatch(of: #/"[^"]*"|[^ (:?=<]+/#) else { return ([], nil) }
  var rest = own[name.range.upperBound...]
  var parameters: [TypeParameter] = []
  if rest.first == "<" {
    var depth = 0
    var before: Character = " "
    for (index, character) in zip(rest.indices, rest) {
      if "<([{".contains(character) { depth += 1 }
      if ")]}".contains(character) || (character == ">" && before != "=") { depth -= 1 }
      before = character
      guard depth == 0 else { continue }
      let inner = rest[rest.index(after: rest.startIndex)..<index]
      parameters = (parts("(\(inner))")?.parameters ?? []).map(TypeParameter.init)
      rest = rest[rest.index(after: index)...]
      break
    }
  }
  let type = rest.prefixMatch(of: #/\??(:| =) /#).map { String(rest[$0.range.upperBound...]) }
  return (parameters, type)
}

/// The list of type parameters after the declaration's name as it is written, empty where there is none.
func typeScriptTypeParameters(_ text: String) -> String {
  let all = read(text).parameters
  return all.isEmpty ? "" : "<\(all.map(\.written).joined(separator: ", "))>"
}

/// The text with no _ before a type parameter's name, which it has where nothing uses it, as tsc asks for.
func typeScriptWithPlainTypeParameters(_ text: String) -> String {
  read(text).parameters.map(\.name).filter { $0.hasPrefix("_") }.reduce(text) { text, name in
    text.replacing(#/[\w$]+/#) { $0.0 == name ? name.dropFirst() : $0.0 }
  }
}

/// The type of a function as a declaration of a function that has no name. Nil where it is another type.
private func function(ofType type: String) -> Declaration? {
  guard let read = parts(type), read.head.isEmpty || read.head.hasPrefix("<"),
    read.tail.hasPrefix(" => ")
  else { return nil }
  return typeScriptDeclaration([""], type)
}

/// Whether code calls what has this type, by the type itself or by an alias of last's that stands in it. One that holds a
/// function and is not called itself, as a list of them, is taken for one that is.
private func isCalled(_ type: String, in last: [Declaration]) -> Bool {
  if type.contains("=>") { return true }
  let named = Set(type.matches(of: #/[\w$]+/#).map { String($0.0) })
  return last.contains { one in
    guard let name = one.path.last, name.hasPrefix("type ") else { return false }
    return named.contains(String(name.dropFirst(5))) && read(one.text).type?.contains("=>") == true
  }
}

extension Declaration {
  private var isAClass: Bool { text.contains(#/^(abstract )?class /#) }
  private var isStatic: Bool { text.hasPrefix("static ") }

  /// Whether each new of this class gives one argument and no type argument. One that writes no constructor takes none, or
  /// what the class above it takes.
  private func takesOneArgument(in last: [Declaration]) -> Bool {
    let made = last.filter { $0.path == path + ["constructor"] }
    return read(text).parameters.isEmpty && !made.isEmpty
      && made.allSatisfy { $0.parameters?.map(\.isOptional) == [false] }
  }

  /// Whether tsc prints the words of this, a declaration that has them, of each call that way makes of old, or of each use
  /// of an old that is not called. last is what the file held.
  func tells(ofUse way: Declaration, of old: Declaration, in last: [Declaration]) -> Bool {
    let name = old.path.last ?? ""
    let (had, has) = (read(old.text), read(text))
    if name.hasPrefix("namespace ") { return false }
    if name.hasPrefix("type ") {
      let isTaken =
        has.parameters.count >= had.parameters.count
        && has.parameters.dropFirst(had.parameters.count).allSatisfy(\.hasDefault)
        && zip(has.parameters, had.parameters).allSatisfy { $0.hasDefault || !$1.hasDefault }
      guard isTaken, had.type?.contains("=>") == true else { return isTaken }
      // of a value given for one the words alone are printed, and of a call those of the function's this
      let plain = { (text: String) in read(typeScriptWithPlainTypeParameters(text)).type ?? "" }
      let both = plain(text).wholeMatch(of: #/"write [^"]*" & \((.*)\)/#)
      guard let told = both.flatMap({ function(ofType: String($0.1)) }),
        let called = function(ofType: plain(old.text))
      else { return false }
      return told.tells(ofCall: called)
    }
    // code finds a static one at the class, and another at what is made of it
    guard isStatic == old.isStatic else { return false }
    let isPrintedOfACall = has.type.map { isNewForm($0) || isTuple($0) }
    if old.isAClass {
      return has.type.map { isTuple($0) || (isNewForm($0) && old.takesOneArgument(in: last)) }
        ?? false
    }
    if let type = had.type {
      return (isSettable || !old.isSettable)
        && (!isCalled(type, in: last) || isPrintedOfACall == true)
    }
    return isPrintedOfACall ?? tells(ofCall: way)
  }

  private func tells(ofCall way: Declaration) -> Bool {
    guard head == way.head, let parameters, let given = way.parameters else { return false }
    // the number of arguments is looked at first, then this, then each argument
    if text.contains(#/\(this: "write /#) { return takes(argumentsOf: way) }
    guard let words = parameters.firstIndex(where: { $0.text.hasPrefix(#""write "#) }) else {
      return false
    }
    return given.count > words && given.count <= parameters.count
      && !given[words].isOptional && parameters.dropFirst(given.count).allSatisfy(\.isOptional)
      && parameters[..<words] == given[..<words]
  }

  /// The declaration to write in the place of this, which is gone, in the scope it stood in. Nil where none tells of it.
  func typeScriptTelling(in scope: Declaration?, of last: [Declaration]) -> String? {
    let name = path.last ?? ""
    let had = read(text)
    if name.hasPrefix("namespace ") { return nil }
    if name.hasPrefix("type ") {
      var type = nameWords
      if let old = had.type, old.contains("=>") {
        guard function(ofType: old) != nil, let read = parts(old) else { return nil }
        let given = ["this: \(nameWords)"] + read.parameters
        type += " & (\(read.head)(\(given.joined(separator: ", "))) => unknown)"
      }
      let used = Set(type.matches(of: #/[\w$]+/#).map { String($0.0) })
      let parameters = had.parameters.map { one in
        used.contains(one.name)
          ? "\(one.name)\(one.bound.map { " extends \($0)" } ?? "") = never"
          : "\(one.name.hasPrefix("_") ? "" : "_")\(one.name) = never"
      }
      let list = parameters.isEmpty ? "" : "<\(parameters.joined(separator: ", "))>"
      return "export \(name)\(list) = \(type);"
    }
    let isInAClass = scope?.isAClass == true
    let ending = #"{ throw new Error("no call of it compiles"); }"#
    if !isAClass, had.type == nil, let read = parts(text) {
      if name == "constructor" {
        // it has no this, so the words are its first argument's, and of a call with none nothing is printed
        guard let first = parameters?.first, !first.isOptional else { return nil }
        let given = ["renamed: \(callWords)"] + read.parameters.dropFirst()
        let body =
          scope?.text.contains(" extends ") == true ? "{ super(<what it takes now>); }" : ending
        return "constructor(\(given.joined(separator: ", "))) \(body)"
      }
      let given = ["this: \(callWords)"] + read.parameters
      let head = read.head.replacing(#/^abstract /#, with: "")
      let call = "\(head)(\(given.joined(separator: ", "))): never"
      return scope == nil
        ? "export declare \(call);" : isInAClass ? "\(call) \(ending)" : "\(call);"
    }
    if scope == nil {
      let isMadeInOtherWays = isAClass && !takesOneArgument(in: last)
      return
        "export declare const \(name): \(isMadeInOtherWays ? tuple(nameWords) : newForm(nameWords));"
    }
    let isCalled = had.type.map { public_names.isCalled($0, in: last) } ?? true
    let words = isCalled ? newForm(callWords) : nameWords
    return
      "\(isInAClass ? "declare " : "")\(isStatic ? "static " : "")\(isSettable ? "" : "readonly ")\(name): \(words);"
  }
}
