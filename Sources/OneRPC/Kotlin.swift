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
  case .list(let inner): "List<" + kotlinType(inner) + ">"
  case .optional(let inner): kotlinType(inner) + "?"
  case .structure(let name), .known(let name): name
  }
}

private func kotlinDefault(_ type: FieldType, emptyStructures: Set<StructName>) -> String {
  switch type {
  case .value(.string): "\"\""
  case .value(.bool): "false"
  case .value(.int), .value(.int64): "0L"
  case .value(.double): "0.0"
  case .value(.list): "emptyList()"
  case .value(.optional), .time: "null"
  case .value(.structure(let name)): emptyStructures.contains(.shared(name)) ? name : name + "()"
  case .value(.known(let name)): name + "(\"\")"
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
/// the same name. read catches IllegalArgumentException: a SerializationException is one, and the time serializer
/// refuses a text with one.
func kotlinText(
  _ schema: Schema, package: String, visibility: Kotlin.Visibility, pathPrefix: String,
  schemaFolder: String
) -> String {
  let visibility = visibility.rawValue
  let structures = schema.structures
  let methods = schema.methods
  let hasTime = structures.contains(where: \.hasTime)
  let emptyStructures = Set(structures.filter(\.fields.isEmpty).map(\.name))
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
  if hasTime {
    out += """
      import kotlinx.serialization.descriptors.PrimitiveKind
      import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
      import kotlinx.serialization.descriptors.SerialDescriptor
      import kotlinx.serialization.encoding.Decoder
      import kotlinx.serialization.encoding.Encoder

      """
  }
  out += "import kotlinx.serialization.json.Json\n"
  if hasTime {
    out += """
      import kotlinx.serialization.json.JsonDecoder
      import kotlinx.serialization.json.JsonPrimitive
      import kotlinx.serialization.json.longOrNull

      """
  }
  out += """

    /**
     * The one Json of the wire format: a key it does not know is skipped, and a missing or null key
     * reads as the field's zero value, and is refused for a field the schema writes @Always.
     */
    \(visibility) val ApiJson: Json = Json {
      ignoreUnknownKeys = true
      coerceInputValues = true
      encodeDefaults = true
    }


    """
  if hasTime {
    out += kotlinTimeSerializer(visibility: visibility)
  }
  for structure in schema.shared {
    out += declaration(
      of: structure, visibility: visibility, indent: "", emptyStructures: emptyStructures)
    out += "\n"
  }
  for known in schema.knownValues {
    out += declaration(of: known, visibility: visibility) + "\n"
  }
  for method in methods where !method.structures.isEmpty {
    let declarations = method.structures.map {
      declaration(
        of: $0, visibility: "public", indent: "  ", emptyStructures: emptyStructures)
    }
    out +=
      "\(visibility) object \(method.name) {\n" + declarations.joined(separator: "\n") + "}\n\n"
  }
  let answersNothing = methods.contains { $0.output == nil }
  out += """
    /** What every method's path starts with, relative to the server's base URL. */
    private const val API_PATH_PREFIX = "\(pathPrefix)"
    \(hasTime ? "\nprivate const val API_NO_TIME = \"a time is not the milliseconds since 1970\"\n" : "")
    \(visibility) enum class ApiVerb {
      GET,
      POST,
    }

    /**
     * One request of the API: [path] is relative to the server's base URL, and [body] is the JSON a
     * POST carries, null for a GET.
     */
    \(visibility) data class ApiRequest(
        public val verb: ApiVerb,
        public val path: String,
        public val body: String?,
    ) {
      /** Its body's length alone, as the body may hold a token. */
      override fun toString(): String = "ApiRequest($verb $path, ${body?.length ?: 0} characters)"
    }

    /** What the server answered, whatever its status. */
    \(visibility) data class ApiResponse(public val status: Int, public val body: String) {
      /** Its body's length alone, as the body may hold a token. */
      override fun toString(): String = "ApiResponse($status, ${body.length} characters)"
    }

    /**
     * Sends one request to the server, its verb, path and body, and returns the answer, whatever the
     * status; send throws when it has no answer to return.
     */
    \(visibility) fun interface ApiTransport {
      public suspend fun send(request: ApiRequest): ApiResponse
    }

    /** What a method's client function throws, besides what send threw. */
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
     * the error body. [place] is where reading stopped, by the body's JSON keys: note.tags[1], the body
     * itself, or a time. The message quotes nothing of the body, which may hold a token.
     */
    \(visibility) class ApiUnreadableAnswer(
        public val method: String,
        public val response: ApiResponse,
        public val place: String,
    ) : ApiCallException("$method's answer of status ${response.status} is not read at $place")

    private val apiErrorBodySerializer = \(schema.errorBody).serializer()

    private suspend fun <O> ApiTransport.answer(
        request: ApiRequest,
        method: String,
        serializer: KSerializer<O>,
    ): O {
      val response = send(request)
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
    \(hasTime ? "  if (e.message == API_NO_TIME) return \"a time\"\n" : "")  var rest = e.message.orEmpty().substringBefore("\\nJSON input:").substringAfterLast("at path: $", "")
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
    let path = "API_PATH_PREFIX + \"\(method.name)\""
    let name = method.name
    let serializer = "\(method.output.map { "\($0.name)" } ?? "ApiNothing").serializer()"
    let (returned, pad, close) =
      method.output.map { (": \($0.name) =", "    ", "") } ?? (" {", "  ", "}\n")
    let posted = { (body: String) in
      """
      \(pad)answer(
      \(pad)    ApiRequest(ApiVerb.POST, \(path), \(body)),
      \(pad)    "\(name)",
      \(pad)    \(serializer),
      \(pad))

      """
    }
    let (parameter, call) =
      switch method.call {
      case .get:
        ("", "\(pad)answer(ApiRequest(ApiVerb.GET, \(path), null), \"\(name)\", \(serializer))\n")
      case .signedOut(let input?), .signedIn(let input?):
        ("input: \(input.name)", posted("body(input, \"\(name)\", \(input.name).serializer())"))
      case .signedOut(nil), .signedIn(nil): ("", posted("\"{}\""))
      }
    out +=
      "\n" + kotlinComment(method.comment, indent: "")
      + "\(visibility) suspend fun ApiTransport.\(function)(\(parameter))\(returned)\n\(call)\(close)"
  }
  return out
}

private func declaration(
  of structure: Structure, visibility: String, indent: String, emptyStructures: Set<StructName>
) -> String {
  let own = structure.name.own
  let comment = kotlinComment(structure.comment, indent: indent)
  if structure.fields.isEmpty {
    return comment + "\(indent)@Serializable \(visibility) data object \(own)\n"
  }
  var out = comment + "\(indent)@Serializable\n\(indent)\(visibility) data class \(own)(\n"
  for field in structure.fields {
    let serializer = field.type == .time ? "@Serializable(with = ApiTimeSerializer::class) " : ""
    let type = kotlinType(field.type)
    let initial =
      field.isAlways ? "" : " = " + kotlinDefault(field.type, emptyStructures: emptyStructures)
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

/// It reads the JSON element, not decodeLong, which takes a text of digits too.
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
      val number = (decoder as JsonDecoder).decodeJsonElement() as? JsonPrimitive
      val milliseconds = number?.takeUnless { it.isString }?.longOrNull
      requireNotNull(milliseconds) { API_NO_TIME }
      return kotlin.time.Instant.fromEpochMilliseconds(milliseconds)
    }
  }


  """
}
