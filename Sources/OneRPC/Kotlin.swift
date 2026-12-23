private func kotlinType(_ type: FieldType) -> String {
  switch type {
  // in full: a schema struct may be named Instant
  case .time: "kotlin.time.Instant"
  case .optionalTime: "kotlin.time.Instant?"
  case .value(let value): kotlinType(value)
  }
}

private func kotlinType(_ type: Wire) -> String {
  switch type {
  case .string: "String"
  case .bool: "Boolean"
  case .int, .int64: "Long"
  case .double: "Double"
  case .list(let inner): "List<" + kotlinReader(inner) + kotlinType(inner) + ">"
  case .optional(let inner): kotlinType(inner) + "?"
  case .structure(let name), .known(let name), .choice(let name): name
  }
}

/// The annotation of a type read by a serializer of this file: the library's own takes a number and a boolean in
/// quotes, which Swift refuses, and has no setting against it.
private func kotlinReader(_ type: Wire) -> String {
  switch type {
  case .int, .int64: "@Serializable(with = OneRPCLongSerializer::class) "
  case .double: "@Serializable(with = OneRPCDoubleSerializer::class) "
  case .bool: "@Serializable(with = OneRPCBooleanSerializer::class) "
  case .optional(let inner): kotlinReader(inner)
  case .string, .list, .structure, .known, .choice: ""
  }
}

private func kotlinReader(_ type: FieldType) -> String {
  switch type {
  case .time, .optionalTime: "@Serializable(with = OneRPCTimeSerializer::class) "
  case .value(let value): kotlinReader(value)
  }
}

private func kotlinName(_ name: String) -> String {
  kotlinKeywords.contains(name) ? "`\(name)`" : name
}

let kotlinKeywords: Set<String> = [
  "as", "break", "class", "continue", "do", "else", "false", "for", "fun", "if", "in", "interface",
  "is", "null",
  "object", "package", "return", "super", "this", "throw", "true", "try", "typealias", "typeof",
  "val", "var", "when",
  "while",
]

/// A schema's comment as KDoc. Kotlin ends a block comment at the first */ and nests one at each /*, so a backslash
/// parts the two characters, which Markdown, KDoc's own language, does not show.
func kotlinComment(_ lines: [String], indent: String) -> String {
  blockComment(lines, indent: indent) {
    $0.replacing("/*".unicodeScalars, with: "/\\*".unicodeScalars)
      .replacing("*/".unicodeScalars, with: "*\\/".unicodeScalars)
  }
}

/// A schema's comment as a /** */ block, parting what would end it.
func blockComment(
  _ lines: [String], indent: String,
  parting: (String.UnicodeScalarView) -> String.UnicodeScalarView
) -> String {
  guard !lines.isEmpty else { return "" }
  let written = lines.map { line in
    // a line of the block begins with a *, which a / after it would make the end. Here and in parting the text is read
    // by scalars, as Kotlin reads it: the * of a keycap emoji is no Character of its own
    let spaced = line.isEmpty || line.unicodeScalars.first == " " ? line : " " + line
    return String(parting(spaced.unicodeScalars))
  }
  return written.count == 1
    ? "\(indent)/**\(written[0]) */\n"
    : "\(indent)/**\n" + written.map { "\(indent) *\($0)\n" }.joined() + "\(indent) */\n"
}

/// A top-level declaration is written with the Config's visibility and a member with public, which in an internal
/// type reaches no further than the type.
func kotlinText(
  _ schema: Schema, package: String, visibility: Kotlin.Visibility, pathPrefix: String,
  schemaFolder: String
) -> String {
  let visibility = visibility.rawValue
  // the runtime is written public, as an app module's file is, and a library's declares its own visibility
  let runtime = kotlinRuntime.split(separator: "\n", omittingEmptySubsequences: false)
    .map { $0.hasPrefix("public ") ? visibility + $0.dropFirst("public".count) : $0 }
    .joined(separator: "\n")
  var out =
    header(schemaFolder: schemaFolder) + "\n" + kotlinRuntimeHead + "\n\npackage \(package)\n\n"
  out += runtime + "\n"
  out += """

    /** What every method's path starts with, relative to the server's base URL. */
    private const val ONERPC_PATH_PREFIX = "\(pathPrefix)"

    \(visibility) typealias OneRPCErrorBody = \(schema.errorBody)


    """
  for structure in schema.shared {
    out += declaration(of: structure, visibility: visibility, indent: "") + "\n"
  }
  for known in schema.knownValues {
    out += declaration(of: known, visibility: visibility) + "\n"
  }
  for choice in schema.choices {
    out += declaration(of: choice, visibility: visibility) + "\n"
  }
  for method in schema.methods where !method.structures.isEmpty {
    let declarations = method.structures.map {
      declaration(of: $0, visibility: "public", indent: "    ")
    }
    out +=
      "\(visibility) object \(method.name) {\n" + declarations.joined(separator: "\n") + "}\n\n"
  }
  // each declaration above ends with a blank line, and the functions are parted by one
  var functions: [String] = []
  for method in schema.methods {
    let function = kotlinName(lowercasingFirst(method.name))
    let name = method.name
    let serializer = "serializer<\(method.output.map { "\($0.name)" } ?? "OneRPCNothing")>()"
    let (returned, pad, close) =
      method.output.map { (": \($0.name) =", "    ", "") } ?? (" {", "    ", "}\n")
    let posted = { (body: String) in
      """
      \(pad)answer(
      \(pad)    send(OneRPCRequest(OneRPCVerb.POST, "\(name)", \(body))),
      \(pad)    "\(name)",
      \(pad)    \(serializer),
      \(pad))

      """
    }
    let (parameter, call) =
      switch method.call {
      case .get:
        (
          "",
          "\(pad)answer(send(OneRPCRequest(OneRPCVerb.GET, \"\(name)\", null)), \"\(name)\", \(serializer))\n"
        )
      case .signedOut(let input?), .signedIn(let input?):
        ("input: \(input.name)", posted("body(input, \"\(name)\", serializer<\(input.name)>())"))
      case .signedOut(nil), .signedIn(nil): ("", posted("\"{}\""))
      }
    let transport = method.isSignedIn ? "OneRPCSignedInTransport" : "OneRPCSignedOutTransport"
    functions.append(
      kotlinComment(method.comment, indent: "")
        + "\(visibility) suspend fun \(transport).\(function)(\(parameter))\(returned)\n\(call)\(close)"
    )
  }
  return out + functions.joined(separator: "\n")
}

private func declaration(
  of structure: Structure, visibility: String, indent: String
) -> String {
  let own = structure.name.own
  let comment = kotlinComment(structure.comment, indent: indent)
  if structure.fields.isEmpty {
    return comment + "\(indent)@Serializable \(visibility) data object \(own)\n"
  }
  var out = comment + "\(indent)@Serializable\n\(indent)\(visibility) data class \(own)(\n"
  for field in structure.fields {
    let serializer = kotlinReader(field.type)
    let type = kotlinType(field.type)
    let initial = field.type.isOptional ? " = null" : ""
    let name = kotlinName(field.name)
    out += kotlinComment(field.comment, indent: indent + "    ")
    out +=
      "\(indent)    @SerialName(\"\(field.jsonName)\") \(serializer)public val \(name): \(type)\(initial),\n"
  }
  return out + "\(indent))\n"
}

/// A class, not an enum: a value the schema does not know yet is kept, and a when over it needs an else.
private func declaration(of known: KnownValues, visibility: String) -> String {
  var out = kotlinComment(known.comment, indent: "")
  out += """
    @JvmInline
    @Serializable
    \(visibility) value class \(known.name)(public val rawValue: String) {
        public companion object {

    """
  for value in known.values {
    out += kotlinComment(value.comment, indent: "        ")
    out +=
      "        public val \(kotlinName(value.name)): \(known.name) = \(known.name)(\"\(value.wireValue)\")\n"
  }
  // last: a companion's properties are set in the order they are written
  let constants = known.values.map { kotlinName($0.name) }
  out += """

            /** Every constant above, in the schema's order. */
            public val known: List<\(known.name)> = listOf(\(constants.joined(separator: ", ")))

    """
  return out + "    }\n}\n"
}

/// A case's class has the case's own name, not a capital one, which inside the interface would hide the struct it holds
/// where both have one name. The descriptor is a class's, each case an element, so the decoder's path through it is a
/// field's, and it skips a key that is no case's as it does in a class.
private func declaration(of choice: Choice, visibility: String) -> String {
  let name = choice.name
  var out = kotlinComment(choice.comment, indent: "")
  out +=
    "@Serializable(with = \(name).OneRPCCases::class)\n\(visibility) sealed interface \(name) {\n"
  var elements = ""
  var written = ""
  var read = ""
  for (index, held) in choice.cases.enumerated() {
    let own = "\(name).\(kotlinName(held.name))"
    let serializer = "serializer<\(held.structure)>()"
    out += kotlinComment(held.comment, indent: "    ")
    out +=
      "    public data class \(kotlinName(held.name))(public val value: \(held.structure)) : \(name)\n\n"
    elements += "                element(\"\(held.name)\", \(serializer).descriptor)\n"
    written +=
      "                    is \(own) -> encodeSerializableElement(descriptor, \(index), \(serializer), value.value)\n"
    let key = index == choice.cases.count - 1 ? "else" : "\(index)"
    read +=
      "                \(key) -> \(own)(decodeSerializableElement(descriptor, \(index), \(serializer)))\n"
  }
  return out + """
        /** An object of one key, its case's name; one with none of them or two is refused. */
        public object OneRPCCases : KSerializer<\(name)> {
            override val descriptor: SerialDescriptor =
                buildClassSerialDescriptor("\(name)") {
    \(elements)            }

            override fun serialize(encoder: Encoder, value: \(name)) {
                encoder.encodeStructure(descriptor) {
                    when (value) {
    \(written)                }
                }
            }

            override fun deserialize(decoder: Decoder): \(name) =
                decoder.decodeStructure(descriptor) {
                    var read: \(name)? = null
                    var first = CompositeDecoder.DECODE_DONE
                    var hasAnother = false
                    while (true) {
                        val index = decodeElementIndex(descriptor)
                        if (index == CompositeDecoder.DECODE_DONE) break
                        if (read == null) {
                            first = index
                            read = decodeCase(index)
                        } else {
                            // a key written twice is read at its first, as Swift reads it
                            decodeSerializableElement(descriptor, index, JsonElement.serializer())
                            hasAnother = hasAnother || index != first
                        }
                    }
                    read?.takeUnless { hasAnother }
                        ?: throw decoder.notOneCase(descriptor, hasSeveral = read != null)
                }

            private fun CompositeDecoder.decodeCase(index: Int): \(name) =
                when (index) {
    \(read)            }
        }
    }

    """
}
