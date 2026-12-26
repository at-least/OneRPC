/// A public declaration of a generated file, as its language's own tool gives it.
struct Declaration: Equatable {
  /// The names it stands in and its own. Overloads share one.
  let path: [String]
  /// What it is written as, on one line.
  let text: String
  /// It is there for the compiler's words alone: no call of it compiles, and it says what to write.
  let isTold: Bool
  /// What a call of it hangs on: the text before the parameters, each of them, and the text after.
  let head: String
  let parameters: [Parameter]?
  let tail: String
  /// It is no constant, and may be given a value: one that no longer may is changed, and one that now may is not.
  let isSettable: Bool
}

struct Parameter: Equatable {
  let text: String
  /// A call may leave it out.
  let isOptional: Bool
  /// One left out may stand before others, as a call names those.
  let isNamed: Bool
}

private let closerOf: [Character: Character] = [
  "(": ")", "[": "]", "{": "}", "<": ">", "\"": "\"",
]

/// What stands in text before its first parenthesis, between the commas in it, and after it. Nil where it has none, or one
/// in quotes or between angle brackets alone.
func parts(_ text: String) -> (head: String, parameters: [String], tail: String)? {
  var closers: [Character] = []
  var head = ""
  var parameters: [String] = []
  var isIn = false
  var parameter = ""
  var before: Character = " "
  for (index, character) in zip(text.indices, text) {
    defer { before = character }
    let isQuoted = closers.last == "\""
    let isArrow = character == ">" && (before == "-" || before == "=")
    var isMark = false
    if character == closers.last {
      closers.removeLast()
      if isIn, closers.isEmpty {
        return (
          head, parameter.isEmpty && parameters.isEmpty ? [] : parameters + [parameter],
          String(text[text.index(after: index)...])
        )
      }
    } else if !isQuoted, !isArrow, let closer = closerOf[character] {
      isMark = closers.isEmpty && character == "("
      closers.append(closer)
    }
    if isMark {
      isIn = true
    } else if !isIn {
      head.append(character)
    } else if character == ",", closers.count == 1 {
      parameters.append(parameter)
      parameter = ""
    } else if character != " " || !parameter.isEmpty {
      parameter.append(character)
    }
  }
  return nil
}

extension Declaration {
  /// Whether each call of old compiles as a call of this. Types are compared as they are written.
  func takes(callsOf old: Declaration) -> Bool {
    head == old.head && tail == old.tail && (isSettable || !old.isSettable)
      && takes(argumentsOf: old)
  }

  func takes(argumentsOf old: Declaration) -> Bool {
    guard let given = old.parameters, let parameters else { return old.parameters == parameters }
    var rest = parameters[...]
    for one in given {
      while let next = rest.first, next.text != one.text || (one.isOptional && !next.isOptional) {
        guard next.isOptional, next.isNamed else { return false }
        rest.removeFirst()
      }
      guard rest.popFirst() != nil else { return false }
    }
    return rest.allSatisfy(\.isOptional)
  }

  /// This for each way to call it, with each parameter that may be left out there or not, as a call of each may be taken by
  /// a declaration of its own. One that has many of them is held as a whole.
  fileprivate var ways: [Declaration] {
    guard let parameters, parameters.count(where: \.isOptional) <= 6 else { return [self] }
    let given = parameters.reduce([[]]) { (ways: [[Parameter]], next) in
      let always = Parameter(text: next.text, isOptional: false, isNamed: next.isNamed)
      return ways.map { $0 + [always] } + (next.isOptional ? ways : [])
    }
    return given.map {
      Declaration(
        path: path, text: text, isTold: isTold, head: head, parameters: $0, tail: tail,
        isSettable: isSettable)
    }
  }
}

/// A declaration of the last version that a project's code can call, and that a call now neither compiles with nor is told of.
struct Gone: Equatable {
  let old: Declaration
  /// The ways to call it that are gone, where others are not.
  let ways: [Declaration]
  /// What is live under its name leaves no declaration a place beside it, or its words no reader.
  let isDisplaced: Bool
}

/// What of last is gone. One whose whole type is gone, or is told of, is left to that type.
func gone(from last: [Declaration], to now: [Declaration], in language: Language) -> [Gone] {
  let live = Dictionary(grouping: now.filter { !$0.isTold }, by: \.path)
  let told = Dictionary(grouping: now.filter(\.isTold), by: \.path)
  let had = Set(last.map(\.path))
  return last.compactMap { old in
    let types = (1..<old.path.count).map { Array(old.path.prefix($0)) }
    let (live, told) = (live[old.path, default: []], told[old.path, default: []])
    guard !old.isTold, !types.contains(where: { had.contains($0) && !isLive($0) }),
      !live.contains(where: { $0.takes(callsOf: old) })
    else { return nil }
    let ways = old.ways
    let missing = ways.filter { way in
      !live.contains { $0.takes(callsOf: way) }
        && !told.contains { told in
          if language == .typeScript {
            return live.isEmpty && told.tells(ofUse: way, of: old, in: last)
          }
          // one of another kind, as a constant for a function, is for every call of a name that nothing else has
          if told.parameters == nil || way.parameters == nil {
            return way.parameters == nil || live.isEmpty
          }
          return told.head == way.head && told.takes(argumentsOf: way)
        }
    }
    guard !missing.isEmpty else { return nil }
    return Gone(
      old: old, ways: missing.count < ways.count ? missing : [],
      isDisplaced: live.contains { live in
        old.parameters == nil || !language.tellsBesideALiveOne
          || (language == .kotlin && live.head == old.head && live.takes(argumentsOf: old))
      })
  }
  func isLive(_ path: [String]) -> Bool { live[path] != nil }
}
