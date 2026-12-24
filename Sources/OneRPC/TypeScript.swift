/// A field's type, undefined where it may have no value.
private func typeScriptType(_ type: FieldType) -> String {
  let value =
    switch type.value {
    case .time: "Date"
    case .wire(let wire): typeScriptType(wire)
    }
  return type.isOptional ? value + " | undefined" : value
}

private func typeScriptType(_ type: Wire) -> String {
  switch type {
  case .string: "string"
  case .bool: "boolean"
  case .int, .int64, .double: "number"
  case .list(let item):
    switch (item.type, item.isOptional) {
    case (_, true): "readonly (" + typeScriptType(item.type) + " | undefined)[]"
    case (.list, false): "readonly (" + typeScriptType(item.type) + ")[]"
    case (_, false): "readonly " + typeScriptType(item.type) + "[]"
    }
  case .structure(let name), .known(let name), .choice(let name): name
  }
}

/// The two directions of a type's JSON, each an object of functions in the runtime.
private enum Direction: String {
  case read, write
}

/// The function that reads or writes a value of type, which is not missing: an optional's is its own type's.
private func present(_ type: FieldType, _ direction: Direction) -> String {
  switch type.value {
  case .time: "\(direction).time"
  case .wire(let wire): function(wire, direction)
  }
}

private func function(_ type: Wire, _ direction: Direction) -> String {
  switch type {
  case .string: "\(direction).text"
  case .bool: "\(direction).flag"
  case .int, .int64: "\(direction).whole"
  case .double: "\(direction).double"
  case .list(let item):
    item.isOptional
      ? "\(direction).list(\(direction).optional(\(function(item.type, direction))))"
      : "\(direction).list(\(function(item.type, direction)))"
  case .known(let name):
    switch direction {
    case .read: "read.known(\(name).known)"
    case .write: "write.known"
    }
  case .structure(let name), .choice(let name): "\(name)$\(direction)"
  }
}

/// A $ is in no name of a schema, so no struct's function is another's or the runtime's.
private func function(_ name: StructName, _ direction: Direction) -> String {
  "\(name)".replacing(".", with: "$") + "$\(direction)"
}

func typeScriptText(
  _ schema: Schema, pathPrefix: String, schemaFolder: String, runtime: String
) -> String {
  var out = header(schemaFolder: schemaFolder) + "\n" + runtime + "\n\n"
  out += typeScriptSchema(schema, pathPrefix: pathPrefix)
  return out
}

/// The width of a line of the standard's layout, which Runtime.ts, the schema's part it ends with too, is held to.
private let typeScriptWidth = 120

/// What is the schema's own, below the runtime.
func typeScriptSchema(_ schema: Schema, pathPrefix: String) -> String {
  var parts = [
    """
    /** What every method's path starts with, relative to the server's base URL. */
    const ONERPC_PATH_PREFIX = "\(pathPrefix)";

    """,
    """
    export type OneRPCErrorBody = \(schema.errorBody);

    function OneRPCErrorBody$read(json: unknown): OneRPCErrorBody {
      return \(schema.errorBody)$read(json);
    }

    """,
  ]
  parts += schema.shared.map { declaration(of: $0, indent: "") }
  parts += schema.knownValues.map(declaration(of:))
  parts += schema.choices.map(declaration(of:))
  for method in schema.methods where !method.structures.isEmpty {
    // of types alone, so it is no code where the types are stripped
    let types = method.structures.map { declaration(of: $0, indent: "  ") }
    parts.append("export namespace \(method.name) {\n\(types.joined(separator: "\n"))}\n")
  }
  parts += (schema.shared + schema.methods.flatMap(\.structures)).flatMap(functions(of:))
  parts += schema.choices.flatMap(functions(of:))
  parts.append(types(of: schema))
  for isSignedIn in [false, true] {
    // with no method too, so that an app makes its clients the same whatever kinds of method the API has
    parts.append(
      client(of: schema.methods.filter { $0.isSignedIn == isSignedIn }, isSignedIn: isSignedIn))
  }
  return parts.joined(separator: "\n")
}

private func declaration(of structure: Structure, indent: String) -> String {
  let comment = typeScriptComment(structure.comment, indent: indent)
  let own = structure.name.own
  if structure.fields.isEmpty {
    // an interface with no field is any value's type
    return comment + "\(indent)export type \(own) = { readonly [key: string]: never };\n"
  }
  var out = comment + "\(indent)export interface \(own) {\n"
  for field in structure.fields {
    out += typeScriptComment(field.comment, indent: indent + "  ")
    out +=
      "\(indent)  readonly \(field.name)\(field.type.isOptional ? "?" : ""): \(typeScriptType(field.type));\n"
  }
  return out + "\(indent)}\n"
}

/// A union of the values themselves, so a misspelt one does not compile; one of a later server is no plain string.
private func declaration(of known: KnownValues) -> String {
  var out = typeScriptComment(known.comment, indent: "") + "export type \(known.name) =\n"
  for value in known.values {
    out += typeScriptComment(value.comment, indent: "  ") + "  | \"\(value.wireValue)\"\n"
  }
  let values = known.values.map { "\"\($0.wireValue)\"" }.joined(separator: ", ")
  return out + """
      | OneRPCUnknown;

    export const \(known.name) = {
      /** Every value above, in the schema's order. */
      known: [\(values)],
    } as const;

    """
}

private func declaration(of choice: Choice) -> String {
  let types = choice.cases.map {
    "{ readonly kind: \"\($0.name)\"; readonly value: \($0.structure) }"
  }
  let comment = typeScriptComment(choice.comment, indent: "")
  let line = "export type \(choice.name) = \(types.joined(separator: " | "));"
  if choice.cases.allSatisfy(\.comment.isEmpty), line.count <= typeScriptWidth {
    return comment + line + "\n"
  }
  let cases = zip(choice.cases, types).map {
    typeScriptComment($0.comment, indent: "  ") + "  | \($1)"
  }
  return comment + "export type \(choice.name) =\n" + cases.joined(separator: "\n") + ";\n"
}

private func functions(of structure: Structure) -> [String] {
  let (name, read, write) = (
    structure.name, function(structure.name, .read), function(structure.name, .write)
  )
  if structure.fields.isEmpty {
    return [
      """
      function \(read)(json: unknown): \(name) {
        read.fields(json);
        return {};
      }

      """,
      """
      function \(write)(value: \(name)): string {
        write.object(value);
        return write.nothing();
      }

      """,
    ]
  }
  var reads = ""
  var writes: [String] = []
  for field in structure.fields {
    let one = field.type.isOptional ? "optionalField" : "field"
    reads +=
      "    \(field.name): read.\(one)(fields, \"\(field.jsonName)\", \(present(field.type, .read))),\n"
    writes.append(
      "write.\(one)(\"\(field.jsonName)\", value.\(field.name), \(present(field.type, .write)))")
  }
  let line = "  return write.fields([\(writes.joined(separator: ", "))]);"
  let written =
    line.count <= typeScriptWidth
    ? line : "  return write.fields([\n" + writes.map { "    \($0),\n" }.joined() + "  ]);"
  return [
    """
    function \(read)(json: unknown): \(name) {
      const fields = read.fields(json);
      return {
    \(reads)  };
    }

    """,
    """
    function \(write)(value: \(name)): string {
      write.object(value);
    \(written)
    }

    """,
  ]
}

private func functions(of choice: Choice) -> [String] {
  let name = choice.name
  let keys = choice.cases.map { "\"\($0.name)\"" }.joined(separator: ", ")
  var (reads, writes) = ("", "")
  for held in choice.cases {
    reads += """
          case "\(held.name)":
            return { kind, value: read.field(fields, kind, \(held.structure)$read) };

      """
    writes += """
          case "\(held.name)":
            return write.fields([write.field(value.kind, value.value, \(held.structure)$write)]);

      """
  }
  return [
    """
    function \(name)$read(json: unknown): \(name) {
      const fields = read.fields(json);
      const kind = read.oneOf(fields, [\(keys)]);
      switch (kind) {
    \(reads)  }
    }

    """,
    """
    function \(name)$write(value: \(name)): string {
      write.object(value);
      switch (value.kind) {
    \(writes)    default:
          throw write.noneOf([\(keys)]);
      }
    }

    """,
  ]
}

private func types(of schema: Schema) -> String {
  func type(_ name: StructName) -> String {
    "oneRPCType<\(name)>(\(function(name, .read)), \(function(name, .write)))"
  }
  var out = """
    /** Each type as JSON text, for a document, or a cache of the app's own: OneRPCJson.\(schema.errorBody).read(text, "the stored text"). */
    export const OneRPCJson = {

    """
  out += schema.shared.map { "  \($0.name): \(type($0.name)),\n" }.joined()
  for method in schema.methods where !method.structures.isEmpty {
    let parts = method.structures.map { "    \($0.name.own): \(type($0.name)),\n" }.joined()
    out += "  \(method.name): {\n\(parts)  },\n"
  }
  return out + "};\n"
}

/// A class, so that a method may have a name JavaScript reserves, and no method of one is called on the other.
private func client(of methods: [Method], isSignedIn: Bool) -> String {
  let (name, whose) =
    isSignedIn
    ? (
      "OneRPCSignedInClient",
      "the SignedIn methods': each carries what tells the server who calls"
    )
    : (
      "OneRPCSignedOutClient",
      "the Get and SignedOut methods', called before sign-in: they take no token"
    )
  var out = """
    /**
     * Calls a method over send, whose requests are
     * \(whose).
     */
    export class \(name) {

    """
  guard !methods.isEmpty else {
    // a #send no method reads is an error under noUnusedLocals
    return out + "  constructor(_send: OneRPCSend) {}\n}\n"
  }
  out += """
      readonly #send: OneRPCSend;

      constructor(send: OneRPCSend) {
        this.#send = send;
      }

    """
  for method in methods {
    let answer = method.output.map { function($0.name, .read) } ?? "read.nothing"
    let returned = method.output.map { "\($0.name)" } ?? "void"
    let (parameter, call) =
      switch method.call {
      case .get: ("", "client.get(this.#send, \"\(method.name)\", \(answer))")
      case .signedOut(let input?), .signedIn(let input?):
        (
          "input: \(input.name)",
          "client.post(this.#send, \"\(method.name)\", input, \(function(input.name, .write)), \(answer))"
        )
      case .signedOut(nil), .signedIn(nil):
        ("", "client.post(this.#send, \"\(method.name)\", undefined, write.nothing, \(answer))")
      }
    out += "\n" + typeScriptComment(method.comment, indent: "  ")
    out += """
        async \(lowercasingFirst(method.name))(\(parameter)): Promise<\(returned)> {
          return \(call);
        }

      """
  }
  return out + "}\n"
}

/// A schema's comment as JSDoc, which ends at the first */ and nests none; tsc obeys an @ts-ignore in one.
private func typeScriptComment(_ lines: [String], indent: String) -> String {
  blockComment(lines, indent: indent) {
    $0.replacing("*/".unicodeScalars, with: "*\\/".unicodeScalars)
      .replacing("@ts-".unicodeScalars, with: "@ ts-".unicodeScalars)
  }
}
