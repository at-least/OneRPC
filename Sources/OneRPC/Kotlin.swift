/// What each Kotlin transport's doc comment says it carries, as the Swift runtime's transports say it.
let signedOutRequests =
  "Its requests are the Get and SignedOut methods', called before sign-in: they take no token."
let signedInRequests =
  "Its requests are the SignedIn methods': each carries what tells the server who calls."

private func kotlinType(_ type: FieldType) -> String {
  switch type {
  // in full: a schema struct may be named Instant
  case .time: "kotlin.time.Instant?"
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
  case .int, .int64: "@Serializable(with = ApiLongSerializer::class) "
  case .double: "@Serializable(with = ApiDoubleSerializer::class) "
  case .bool: "@Serializable(with = ApiBooleanSerializer::class) "
  case .optional(let inner): kotlinReader(inner)
  case .string, .list, .structure, .known, .choice: ""
  }
}

private func kotlinReader(_ type: FieldType) -> String {
  switch type {
  case .time: "@Serializable(with = ApiTimeSerializer::class) "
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
  guard !lines.isEmpty else { return "" }
  let written = lines.map { line in
    // a line of the block begins with a *, which a / after it would make the end
    let spaced = line.isEmpty || line.hasPrefix(" ") ? line : " " + line
    // by scalars, as Kotlin reads them: the * of a keycap emoji is no Character of its own
    return String(
      spaced.unicodeScalars
        .replacing("/*".unicodeScalars, with: "/\\*".unicodeScalars)
        .replacing("*/".unicodeScalars, with: "*\\/".unicodeScalars))
  }
  return written.count == 1
    ? "\(indent)/**\(written[0]) */\n"
    : "\(indent)/**\n" + written.map { "\(indent) *\($0)\n" }.joined() + "\(indent) */\n"
}

/// A top-level declaration is written with the Config's visibility and a member with public, which in an internal
/// type reaches no further than the type.
///
/// The error body's serializer is a property outside answer, where a type parameter's name would hide a struct of
/// the same name. read catches IllegalArgumentException: a SerializationException is one, and literal throws
/// one.
func kotlinText(
  _ schema: Schema, package: String, visibility: Kotlin.Visibility, pathPrefix: String,
  schemaFolder: String
) -> String {
  let visibility = visibility.rawValue
  let structures = schema.structures
  let methods = schema.methods
  let hasTime = structures.contains(where: \.hasTime)
  let readers = Set(structures.flatMap(\.fields).flatMap { readers(in: $0.type) })
  let hasChoice = !schema.choices.isEmpty
  let readsLiterals = hasTime || hasChoice || !readers.isEmpty
  var out = header(schemaFolder: schemaFolder)
  // a library's explicitApi() wants the public that an app module, or an internal type's member, has no need of
  out += "\n@file:Suppress(\"REDUNDANT_VISIBILITY_MODIFIER\")\n"
  if hasTime {
    out += "@file:OptIn(kotlin.time.ExperimentalTime::class)\n"
  }
  out += "\npackage " + package + "\n\n"
  out += """
    import kotlinx.serialization.KSerializer
    import kotlinx.serialization.SerialName
    import kotlinx.serialization.Serializable

    """
  if hasTime || !readers.isEmpty {
    out += """
      import kotlinx.serialization.descriptors.PrimitiveKind
      import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor

      """
  }
  if readsLiterals {
    out += "import kotlinx.serialization.descriptors.SerialDescriptor\n"
  }
  if hasChoice {
    out += """
      import kotlinx.serialization.descriptors.buildClassSerialDescriptor
      import kotlinx.serialization.encoding.CompositeDecoder

      """
  }
  if readsLiterals {
    out += """
      import kotlinx.serialization.encoding.Decoder
      import kotlinx.serialization.encoding.Encoder

      """
  }
  if hasChoice {
    out += """
      import kotlinx.serialization.encoding.decodeStructure
      import kotlinx.serialization.encoding.encodeStructure

      """
  }
  out += "import kotlinx.serialization.json.Json\n"
  if readsLiterals {
    out += """
      import kotlinx.serialization.json.JsonDecoder

      """
  }
  if hasChoice {
    out += "import kotlinx.serialization.json.JsonElement\n"
  }
  if readsLiterals {
    out += "import kotlinx.serialization.json.JsonPrimitive\n"
  }
  out += """

    /**
     * The one Json of the wire format: a key it does not know is skipped, a missing or null key is
     * null for a nullable field and refused for any other, and a null writes no key.
     */
    \(visibility) val ApiJson: Json = Json { ignoreUnknownKeys = true }


    """
  if hasTime {
    out += kotlinTimeSerializer(visibility: visibility)
  }
  if readers.contains(kotlinReader(.int)) {
    out += kotlinSerializer(of: "Long", reading: "whole(it)")
  }
  if readers.contains(kotlinReader(.double)) {
    out += kotlinSerializer(
      of: "Double",
      reading: "it.takeIf(API_NUMBER::matches)?.toDouble()?.takeIf(Double::isFinite)")
  }
  if readers.contains(kotlinReader(.bool)) {
    out += kotlinSerializer(of: "Boolean", reading: "it.toBooleanStrictOrNull()")
  }
  if readsLiterals {
    out += kotlinLiteral(
      hasWhole: hasTime || readers.contains(kotlinReader(.int)),
      hasNumber: hasTime || !readers.subtracting([kotlinReader(.bool)]).isEmpty)
  }
  for structure in schema.shared {
    out += declaration(
      of: structure, visibility: visibility, indent: "")
    out += "\n"
  }
  for known in schema.knownValues {
    out += declaration(of: known, visibility: visibility) + "\n"
  }
  for choice in schema.choices {
    out += declaration(of: choice, visibility: visibility) + "\n"
  }
  for method in methods where !method.structures.isEmpty {
    let declarations = method.structures.map {
      declaration(
        of: $0, visibility: "public", indent: "  ")
    }
    out +=
      "\(visibility) object \(method.name) {\n" + declarations.joined(separator: "\n") + "}\n\n"
  }
  let answersNothing = methods.contains { $0.output == nil }
  var transports = ""
  // one for each kind of caller, as the Swift client has, an API with no method of a kind too
  for (name, what) in [
    ("ApiSignedOutTransport", signedOutRequests), ("ApiSignedInTransport", signedInRequests),
  ] {
    transports += """
      /**
       * Sends one request, its verb, path and body, and returns the answer, whatever the status;
       * send throws when it has no answer to return.
       * \(what)
       */
      \(visibility) fun interface \(name) {
        public suspend fun send(request: ApiRequest): ApiResponse
      }


      """
  }
  out += """
    /** What every method's path starts with, relative to the server's base URL. */
    private const val API_PATH_PREFIX = "\(pathPrefix)"

    \(visibility) enum class ApiVerb {
      GET,
      POST,
    }

    /**
     * One request of the API: [name] is its method's, and [body] is the JSON a POST carries, null for
     * a GET.
     */
    \(visibility) data class ApiRequest(
        public val verb: ApiVerb,
        public val name: String,
        public val body: String?,
    ) {
      /** Relative to the server's base URL. */
      public val path: String
        get() = API_PATH_PREFIX + name

      /** Its body's length alone, as the body may hold a token. */
      override fun toString(): String = "ApiRequest($verb $path, ${body?.length ?: 0} characters)"
    }

    /** What the server answered, whatever its status. */
    \(visibility) data class ApiResponse(public val status: Int, public val body: String) {
      /** Its body's length alone, as the body may hold a token. */
      override fun toString(): String = "ApiResponse($status, ${body.length} characters)"
    }

    \(transports)/** What a method's client function throws, besides what send threw. */
    \(visibility) sealed class ApiCallException(message: String) : Exception(message)

    /** The input is one JSON cannot hold (a Double that is no number); nothing was sent. */
    \(visibility) class ApiUnwritableInput(public val method: String) :
        ApiCallException("$method's input is not written as JSON: a Double in it is no number")

    /**
     * The server answered with another status than 200 and the schema's error body. The message quotes
     * nothing of [error], which may hold a phone or an email.
     */
    \(visibility) class ApiRefused(
        public val method: String,
        public val status: Int,
        public val error: \(schema.errorBody),
    ) : ApiCallException("$method was answered $status")

    /**
     * The body is not JSON of what its status says it holds: a 200's the method's output, another's
     * the error body. [place] is where reading stopped, by the body's JSON keys: note.tags[1], or the body
     * itself. Whatever its status, a 200 too, the method is not known to have run: a proxy may have answered
     * for the server. The message quotes nothing of the body, which may hold a token.
     */
    \(visibility) class ApiUnreadableAnswer(
        public val method: String,
        public val response: ApiResponse,
        public val place: String,
    ) : ApiCallException("$method's answer of status ${response.status} is not read at $place")

    private val apiErrorBodySerializer = \(schema.errorBody).serializer()

    private fun <O> answer(response: ApiResponse, method: String, serializer: KSerializer<O>): O {
      if (response.status != 200) {
        throw ApiRefused(method, response.status, read(response, method, apiErrorBodySerializer))
      }
      return read(response, method, serializer)
    }

    private fun <T> read(response: ApiResponse, method: String, serializer: KSerializer<T>): T =
        try {
          ApiJson.decodeFromString(serializer, response.body)
        } catch (e: IllegalArgumentException) {
          throw ApiUnreadableAnswer(method, response, place(e, serializer))
        }

    /**
     * The decoder's message quotes the body, so it is no cause, and of the path in it only the schema's
     * own names and the indices are taken: a value can hold a text that looks like a path.
     */
    @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
    private fun place(e: IllegalArgumentException, serializer: KSerializer<*>): String {
      var rest = e.message.orEmpty().substringBefore("\\nJSON input:").substringAfterLast("at path: $", "")
      var type = serializer.descriptor
      var place = ""
      while (rest.isNotEmpty()) {
        val index = "^\\\\[[0-9]+]".toRegex().find(rest)?.value
        val isList = type.kind == kotlinx.serialization.descriptors.StructureKind.LIST
        val names = (0 until type.elementsCount).map { type.getElementName(it) }
        val name = names.filter { rest.startsWith(".$it") }.maxByOrNull { it.length }
        val key = if (isList) index else name?.let { ".$it" }
        if (key == null) break
        place += key
        rest = rest.removePrefix(key)
        type = type.getElementDescriptor(if (isList) 0 else names.indexOf(name))
      }
      // the path of a missing key is its holder's
      val missing = (e as? kotlinx.serialization.MissingFieldException)?.missingFields?.firstOrNull()
      if (missing != null) place += ".$missing"
      return place.removePrefix(".").ifEmpty { "the body" }
    }

    private fun <I> body(input: I, method: String, serializer: KSerializer<I>): String =
        try {
          ApiJson.encodeToString(serializer, input)
        } catch (expected: IllegalArgumentException) {
          // no cause: an older kotlinx.serialization quotes the input in its message
          throw ApiUnwritableInput(method)
        }

    """
  if answersNothing {
    out += """

      /** What the answer of a method with no output is read as: a JSON object, whatever its keys. */
      @Serializable private data object ApiNothing

      """
  }
  for method in methods {
    let function = kotlinName(lowercasingFirst(method.name))
    let name = method.name
    let serializer = "\(method.output.map { "\($0.name)" } ?? "ApiNothing").serializer()"
    let (returned, pad, close) =
      method.output.map { (": \($0.name) =", "    ", "") } ?? (" {", "  ", "}\n")
    let posted = { (body: String) in
      """
      \(pad)answer(
      \(pad)    send(ApiRequest(ApiVerb.POST, "\(name)", \(body))),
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
          "\(pad)answer(send(ApiRequest(ApiVerb.GET, \"\(name)\", null)), \"\(name)\", \(serializer))\n"
        )
      case .signedOut(let input?), .signedIn(let input?):
        ("input: \(input.name)", posted("body(input, \"\(name)\", \(input.name).serializer())"))
      case .signedOut(nil), .signedIn(nil): ("", posted("\"{}\""))
      }
    let transport = method.isSignedIn ? "ApiSignedInTransport" : "ApiSignedOutTransport"
    out +=
      "\n" + kotlinComment(method.comment, indent: "")
      + "\(visibility) suspend fun \(transport).\(function)(\(parameter))\(returned)\n\(call)\(close)"
  }
  return out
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
    out += kotlinComment(value.comment, indent: "    ")
    out +=
      "    public val \(kotlinName(value.name)): \(known.name) = \(known.name)(\"\(value.wireValue)\")\n"
  }
  // last: a companion's properties are set in the order they are written
  let constants = known.values.map { kotlinName($0.name) }
  out += """

        /** Every constant above, in the schema's order. */
        public val known: List<\(known.name)> = listOf(\(constants.joined(separator: ", ")))

    """
  return out + "  }\n}\n"
}

/// A case's class has the case's own name, not a capital one, which inside the interface would hide the struct it holds
/// where both have one name. The descriptor is a class's, each case an element, so the decoder's path through it is a
/// field's, and it skips a key that is no case's as it does in a class.
private func declaration(of choice: Choice, visibility: String) -> String {
  let name = choice.name
  var out = kotlinComment(choice.comment, indent: "")
  out += "@Serializable(with = \(name).ApiCases::class)\n\(visibility) sealed interface \(name) {\n"
  var elements = ""
  var written = ""
  var read = ""
  for (index, held) in choice.cases.enumerated() {
    let own = "\(name).\(kotlinName(held.name))"
    let serializer = "\(held.structure).serializer()"
    out += kotlinComment(held.comment, indent: "  ")
    out +=
      "  public data class \(kotlinName(held.name))(public val value: \(held.structure)) : \(name)\n\n"
    elements += "          element(\"\(held.name)\", \(serializer).descriptor)\n"
    written +=
      "          is \(own) -> encodeSerializableElement(descriptor, \(index), \(serializer), value.value)\n"
    let key = index == choice.cases.count - 1 ? "else" : "\(index)"
    read +=
      "                    \(key) -> \(own)(decodeSerializableElement(descriptor, \(index), \(serializer)))\n"
  }
  return out + """
      /** Reads and writes an object of one key, its case's name; one with none of them or two is refused. */
      public object ApiCases : KSerializer<\(name)> {
        override val descriptor: SerialDescriptor =
            buildClassSerialDescriptor("\(name)") {
    \(elements)        }

        override fun serialize(encoder: Encoder, value: \(name)) {
          encoder.encodeStructure(descriptor) {
            when (value) {
    \(written)        }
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
                  read =
                      when (index) {
    \(read)                  }
                } else {
                  // a key written twice is read at its first, as Swift reads it
                  decodeSerializableElement(descriptor, index, JsonElement.serializer())
                  hasAnother = hasAnother || index != first
                }
              }
              read?.takeUnless { hasAnother } ?: decoder.literal { null }
            }
      }
    }

    """
}

private func readers(in type: FieldType) -> [String] {
  guard case .value(let value) = type else { return [] }
  return readers(in: value)
}

private func readers(in type: Wire) -> [String] {
  switch type {
  case .list(let inner), .optional(let inner): readers(in: inner)
  case .int, .int64, .double, .bool: [kotlinReader(type)]
  case .string, .structure, .known, .choice: []
  }
}

private func kotlinSerializer(of type: String, reading: String) -> String {
  """
  private object Api\(type)Serializer : KSerializer<\(type)> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("Api\(type)", PrimitiveKind.\(type.uppercased()))

    override fun serialize(encoder: Encoder, value: \(type)) {
      encoder.encode\(type)(value)
    }

    override fun deserialize(decoder: Decoder): \(type) = decoder.literal { \(reading) }
  }


  """
}

/// The element is read whole, and what follows a wrong one is then read as a number, which it is not: that refusal is
/// the decoder's own, and its message alone tells the path.
private func kotlinLiteral(hasWhole: Bool, hasNumber: Bool) -> String {
  var out = """
    /**
     * What [value] makes of a JSON number, true or false. One in quotes is a string and refused, as Swift
     * refuses it, though kotlinx.serialization's own decodeLong, decodeDouble and decodeBoolean take it.
     */
    private fun <T : Any> Decoder.literal(value: (text: String) -> T?): T {
      val element = (this as JsonDecoder).decodeJsonElement() as? JsonPrimitive
      val read = element?.takeUnless { it.isString }?.content?.let(value)
      if (read != null) return read
      // refuses what follows the value, in a message with the value's path, which a message from here has not
      decodeLong()
      throw IllegalArgumentException("not the number, true or false that goes here")
    }


    """
  if hasNumber {
    out += """
      /** A number as JSON spells it: toDouble takes 1f and toBigDecimal +1. */
      private val API_NUMBER = "-?(0|[1-9][0-9]*)([.][0-9]+)?([eE][+-]?[0-9]+)?".toRegex()


      """
  }
  if hasWhole {
    out += """
      /** 5, and 5.0 and 5e0, which are the same JSON number and which Swift reads as 5 too. */
      private fun whole(text: String): Long? =
          try {
            text.takeIf(API_NUMBER::matches)?.toBigDecimalOrNull()?.longValueExact()
          } catch (expected: ArithmeticException) {
            null
          }


      """
  }
  return out
}

private func kotlinTimeSerializer(visibility: String) -> String {
  """
  /** A time as the server writes it: the milliseconds since 1970, a finer time written as the nearest. */
  \(visibility) object ApiTimeSerializer : KSerializer<kotlin.time.Instant> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ApiTime", PrimitiveKind.LONG)

    override fun serialize(encoder: Encoder, value: kotlin.time.Instant) {
      val milliseconds = value.toEpochMilliseconds()
      val pastTheHalf = value.nanosecondsOfSecond % 1_000_000 >= 500_000
      encoder.encodeLong(if (pastTheHalf) milliseconds + 1 else milliseconds)
    }

    override fun deserialize(decoder: Decoder): kotlin.time.Instant {
      return kotlin.time.Instant.fromEpochMilliseconds(decoder.literal { whole(it) })
    }
  }


  """
}
