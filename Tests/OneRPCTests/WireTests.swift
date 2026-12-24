import Foundation
import SwiftParser
import SwiftSyntax
import Testing

@testable import OneRPC

private final class UnqualifiedTypeNames: SyntaxVisitor {
  var found: Set<String> = []

  override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
    found.insert(node.name.text)
    return .visitChildren
  }

  override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
    let isMember = node.parent?.as(MemberAccessExprSyntax.self)?.declName.id == node.id
    if !isMember, node.baseName.text.first?.isUppercase == true {
      found.insert(node.baseName.text)
    }
    return .visitChildren
  }
}

private func swiftNames(in text: String) -> (names: Set<String>, unread: [String]) {
  var names: Set<String> = []
  var unread: [String] = []
  func addUnqualified(under node: some SyntaxProtocol) {
    let visitor = UnqualifiedTypeNames(viewMode: .sourceAccurate)
    visitor.walk(node)
    names.formUnion(visitor.found)
  }
  for statement in Parser.parse(source: text).statements {
    let item = statement.item
    if let imported = item.as(ImportDeclSyntax.self) {
      names.insert(imported.path.trimmedDescription)
    } else if let declared = item.as(EnumDeclSyntax.self) {
      names.insert(declared.name.text)
      // the other enums are not read: no struct of `enum API` is in scope there
      if declared.name.text == "API" {
        addUnqualified(under: declared)
      }
    } else if let declared = item.as(TypeAliasDeclSyntax.self) {
      names.insert(declared.name.text)
    } else if let declared = item.as(StructDeclSyntax.self) {
      names.insert(declared.name.text)
    } else if let declared = item.as(ProtocolDeclSyntax.self) {
      names.insert(declared.name.text)
    } else if let added = item.as(ExtensionDeclSyntax.self) {
      if added.extendedType.trimmedDescription.hasPrefix("API.") {
        addUnqualified(under: added)
      }
    } else {
      unread.append(String(item.trimmedDescription.prefix(60)))
    }
  }
  return (names, unread)
}

/// An enum's constants are no names of types: they stand in it, and outside it behind its name and a dot.
private func kotlinNames(in text: String) -> Set<String> {
  let code = text.replacing(/\/\*(.|\n)*?\*\//, with: "").replacing(/\/\/.*/, with: "")
    .replacing(/"[^"\n]*"/, with: "\"\"")
    .replacing(/(enum class [A-Za-z0-9_]+) \{[A-Z0-9_,\s]*\}/) { String($0.output.1) }
  var names: Set<String> = []
  var typeParameters: Set<String> = []
  for line in code.split(separator: "\n") {
    if line.hasPrefix("import ") {
      if let last = line.split(separator: ".").last, last.first?.isUppercase == true {
        names.insert(String(last))
      }
      continue
    }
    for declared in line.matches(of: /fun <([^>]*)>/) {
      typeParameters.formUnion(
        declared.1.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }
    for name in line.matches(of: /(^|[^.A-Za-z0-9_`])([A-Z][A-Za-z0-9_]*)/) {
      names.insert(String(name.2))
    }
  }
  return names.subtracting(typeParameters)
}

/// The names a TypeScript file declares or uses that a schema's type may have. One with a $ is none, and a type
/// parameter, one letter, hides a schema's type of its name in its own function alone.
private func typeScriptNames(in text: String) -> Set<String> {
  let code = text.replacing(/\/\*(.|\n)*?\*\//, with: "").replacing(/\/\/.*/, with: "")
    .replacing(/"[^"\n]*"/, with: "\"\"")
  let names = code.matches(of: /(^|[^.A-Za-z0-9_$])([A-Z][A-Za-z0-9_$]*)/).map { String($0.2) }
  return Set(names.filter { $0.count > 1 && !$0.contains("$") })
}

struct WireTests {
  @Test func theConstantsOfAKotlinEnumAreNoNamesOfTypes() {
    let code =
      "enum class Verb {\n    GET,\n    POST,\n}\n\nval verb: Verb = Verb.GET\nval path: Path"
    #expect(kotlinNames(in: code) == ["Verb", "Path"])
    let more = "enum class Verb {\n    GET;\n\n    val path: Path\n}"
    #expect(kotlinNames(in: more).isSuperset(of: ["Verb", "Path"]))
  }

  @Test func theNamesAStructCannotTakeAreTheGeneratedFilesOwn() throws {
    let written = try generated(integration(), under: integrationFolder)
    let swift = try #require(written[integrationAPIFile])
    let kotlin = try #require(written[integrationKotlinFile])
    let typeScript = try #require(written[integrationTypeScriptFile])
    let found = try integrationSchema()
    let structures = found.structures
    let hasTime = structures.contains(where: \.hasTime)
    let hasEmptyStruct = structures.contains(where: \.fields.isEmpty)
    #expect(hasTime, "no struct of the integration schema has a time")
    #expect(hasEmptyStruct, "no struct of the integration schema has no fields")
    let schemaNames = Set(
      found.shared.map(\.name.own) + found.knownValues.map(\.name) + found.choices.map(\.name)
        + found.methods.map(\.name))
    let (swiftNames, unread) = swiftNames(in: swift)
    #expect(
      unread == [],
      "the Swift file has these at top level, kinds of declaration swiftNames does not read: read their names there"
    )
    // a Kotlin file's functions are in a JVM class named by the file, which its text does not name
    let kotlinFile = try #require(integrationKotlinFile.split(separator: "/").last)
    let kotlinClass = kotlinFile.replacing(".kt", with: "Kt").replacing(".", with: "_")
    let used = swiftNames.union(kotlinNames(in: kotlin)).union([String(kotlinClass)])
      .union(typeScriptNames(in: typeScript))
      .subtracting(schemaNames)
    #expect(
      used.subtracting(takenNames).filter { !isOwnName($0) }.sorted() == [],
      "the generated files use these names, and a schema struct may take them: begin one of OneRPC's own with OneRPC, write a library's in full, and add to takenNames in Wire.swift only what neither can mend, as that forbids the name to every schema"
    )
    #expect(
      takenNames.subtracting(used).sorted() == ["Companion", "Protocol", "RawValue", "Type"],
      "takenNames holds names no template uses; beside Companion, which a Kotlin type has of its own, RawValue, which a Swift type of known values has, and Protocol and Type, Swift's own syntax, take each out of takenNames"
    )
  }
}
