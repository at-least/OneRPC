@file:Suppress("REDUNDANT_VISIBILITY_MODIFIER")
@file:OptIn(kotlin.time.ExperimentalTime::class)

package app.api

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.CompositeDecoder
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.encoding.decodeStructure
import kotlinx.serialization.encoding.encodeStructure
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.serializer

/**
 * The one Json of the wire format: a key it does not know is skipped, a missing or null key is null
 * for a nullable field and refused for any other, and a null writes no key.
 */
public val ApiJson: Json = Json { ignoreUnknownKeys = true }

/**
 * A time as its one text, 2026-12-15T09:25:43.123Z: in UTC, to the millisecond, a finer time
 * written as the nearest. Another text is refused, and so is a time outside [API_TIMES].
 */
public object ApiTimeSerializer : KSerializer<kotlin.time.Instant> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ApiTime", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: kotlin.time.Instant) {
        val milliseconds = value.toEpochMilliseconds()
        val pastTheHalf = value.nanosecondsOfSecond % 1_000_000 >= 500_000
        val nearest = if (pastTheHalf) milliseconds + 1 else milliseconds
        require(nearest in API_TIMES) { "a time is outside the years 1 to 9999" }
        encoder.encodeString(text(nearest))
    }

    override fun deserialize(decoder: Decoder): kotlin.time.Instant =
        decoder.literal(isTime = true) { written ->
            instant(written)?.takeIf {
                val milliseconds = it.toEpochMilliseconds()
                milliseconds in API_TIMES && text(milliseconds) == written
            }
        }

    /** An Instant writes a fraction of no, three, six or nine digits: of a whole second, none. */
    private fun text(milliseconds: Long): String {
        val second = kotlin.time.Instant.fromEpochSeconds(milliseconds.floorDiv(1000L))
        val fraction = milliseconds.mod(1000L).toString().padStart(3, '0')
        return second.toString().removeSuffix("Z") + ".${fraction}Z"
    }

    private fun instant(text: String): kotlin.time.Instant? =
        try {
            kotlin.time.Instant.parse(text)
        } catch (expected: IllegalArgumentException) {
            null
        }
}

private object ApiLongSerializer : KSerializer<Long> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ApiLong", PrimitiveKind.LONG)

    override fun serialize(encoder: Encoder, value: Long) {
        encoder.encodeLong(value)
    }

    override fun deserialize(decoder: Decoder): Long = decoder.literal { whole(it) }
}

private object ApiDoubleSerializer : KSerializer<Double> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ApiDouble", PrimitiveKind.DOUBLE)

    override fun serialize(encoder: Encoder, value: Double) {
        encoder.encodeDouble(value)
    }

    override fun deserialize(decoder: Decoder): Double = decoder.literal {
        it.takeIf(API_NUMBER::matches)?.toDouble()?.takeIf { read ->
            read.isFinite() && (read != 0.0 || isZero(it))
        }
    }

    /** False for 1e-400, which is no zero and too small for a Double: Swift refuses it. */
    private fun isZero(number: String) = number.takeWhile { it !in "eE" }.none { it in '1'..'9' }
}

private object ApiBooleanSerializer : KSerializer<Boolean> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ApiBoolean", PrimitiveKind.BOOLEAN)

    override fun serialize(encoder: Encoder, value: Boolean) {
        encoder.encodeBoolean(value)
    }

    override fun deserialize(decoder: Decoder): Boolean = decoder.literal {
        it.toBooleanStrictOrNull()
    }
}

/**
 * What [value] makes of a JSON number, true or false, or, where [isTime], of a string. A number in
 * quotes is a string and refused, as Swift refuses it, though kotlinx.serialization's own
 * decodeLong, decodeDouble and decodeBoolean take it.
 */
private fun <T : Any> Decoder.literal(
    isTime: Boolean = false,
    value: (text: String) -> T?,
): T {
    val element = (this as JsonDecoder).decodeJsonElement() as? JsonPrimitive
    val read = element?.takeIf { it.isString == isTime }?.content?.let(value)
    if (read != null) return read
    require(!isTime) { API_NOT_A_TIME + pathOfTheValueRead() }
    // refuses what follows the value, in a message with the value's path, which a message from here
    // has not
    decodeLong()
    throw IllegalArgumentException("not the number, true or false that goes here")
}

/**
 * " at path: $.updated", in the library's words, which [place] reads; nothing where it has none.
 */
private fun Decoder.pathOfTheValueRead(): String =
    try {
        decodeLong()
        ""
    } catch (expected: IllegalArgumentException) {
        val message = expected.message.orEmpty().substringBefore("\nJSON input:")
        message.lastIndexOf(" at path: $").takeIf { it >= 0 }?.let(message::substring).orEmpty()
    }

/** What a value that is no time is told. */
private const val API_NOT_A_TIME =
    "expected a time as 2026-12-15T09:25:43.123Z, in UTC and the years 1 to 9999"

/** A number as JSON spells it: toDouble takes 1f and toBigDecimal +1. */
private val API_NUMBER = "-?(0|[1-9][0-9]*)([.][0-9]+)?([eE][+-]?[0-9]+)?".toRegex()

/**
 * 5, and 5.0 and 5e0, which are the same JSON number and which Swift reads as 5 too. Swift reads a
 * number as a Double first, so 5.0000000000000001 is 5; from 2^53 on, where a Double skips whole
 * numbers, it reads the digits.
 */
private fun whole(text: String): Long? {
    val near = text.takeIf(API_NUMBER::matches)?.toDouble() ?: return null
    val twoTo53 = 9007199254740992.0
    if (near > -twoTo53 && near < twoTo53) {
        return near.toLong().takeIf { it.toDouble() == near }
    }
    return try {
        text.toBigDecimalOrNull()?.longValueExact()
    } catch (expected: ArithmeticException) {
        null
    }
}

/**
 * The milliseconds since 1970 of the years 1 to 9999 in UTC, which a time is in, as in Swift: its
 * text has four digits of a year.
 */
private val API_TIMES = -62_135_596_800_000L..253_402_300_799_999L

public enum class ApiVerb {
    GET,
    POST,
}

/**
 * One request of the API: [name] is its method's, and [body] is the JSON a POST carries, null for a
 * GET.
 */
public data class ApiRequest(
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
public data class ApiResponse(public val status: Int, public val body: String) {
    /** Its body's length alone, as the body may hold a token. */
    override fun toString(): String = "ApiResponse($status, ${body.length} characters)"
}

/**
 * Sends one request, its verb, path and body, and returns the answer, whatever the status; send
 * throws when it has no answer to return. Its requests are the Get and SignedOut methods', called
 * before sign-in: they take no token.
 */
public fun interface ApiSignedOutTransport {
    public suspend fun send(request: ApiRequest): ApiResponse
}

/**
 * Sends one request, its verb, path and body, and returns the answer, whatever the status; send
 * throws when it has no answer to return. Its requests are the SignedIn methods': each carries what
 * tells the server who calls.
 */
public fun interface ApiSignedInTransport {
    public suspend fun send(request: ApiRequest): ApiResponse
}

/** What a method's client function throws, besides what send threw. */
public sealed class ApiCallException(message: String) : Exception(message)

/**
 * The input is one JSON cannot hold (a Double that is no number, a time outside the years 1 to
 * 9999); nothing was sent.
 */
public class ApiUnwritableInput(public val method: String) :
    ApiCallException(
        "$method's input is not written as JSON: a Double in it is no number, or a time is outside the years 1 to 9999",
    )

/**
 * The server answered with another status than 200 and the schema's error body. The message quotes
 * nothing of [error], which may hold a phone or an email.
 */
public class ApiRefused(
    public val method: String,
    public val status: Int,
    public val error: ApiErrorBody,
) : ApiCallException("$method was answered $status")

/**
 * The body is not JSON of what its status says it holds: a 200's the method's output, another's the
 * error body. [place] is where reading stopped, by the body's JSON keys: note.tags[1], or the body
 * itself, and [expected] what goes there, where it is a time. Whatever its status, a 200 too, the
 * method is not known to have run: a proxy may have answered for the server. The message quotes
 * nothing of the body, which may hold a token.
 */
public class ApiUnreadableAnswer(
    public val method: String,
    public val response: ApiResponse,
    public val place: String,
    public val expected: String? = null,
) :
    ApiCallException(
        "$method's answer of status ${response.status} is not read at $place" +
            expected?.let { ": $it" }.orEmpty(),
    )

private val apiErrorBodySerializer = serializer<ApiErrorBody>()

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
        val expected = API_NOT_A_TIME.takeIf { e.message.orEmpty().startsWith(it) }
        throw ApiUnreadableAnswer(method, response, place(e, serializer), expected)
    }

/**
 * The decoder's message quotes the body, so it is no cause, and of the path in it only the schema's
 * own names and the indices are taken: a value can hold a text that looks like a path.
 */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
private fun place(e: IllegalArgumentException, serializer: KSerializer<*>): String {
    var rest =
        e.message.orEmpty().substringBefore("\nJSON input:").substringAfterLast("at path: $", "")
    var type = serializer.descriptor
    var place = ""
    while (rest.isNotEmpty()) {
        val index = "^\\[[0-9]+]".toRegex().find(rest)?.value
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

/** What the answer of a method with no output is read as: a JSON object, whatever its keys. */
@Serializable private data object ApiNothing

// OneRPC writes what is above into every Kotlin file as it is, with the file's package, and for a
// library internal in place of each top-level public. Below is what it writes for the schema of
// kotlinStubSchema in Tests/OneRPCTests/IntegrationTests.swift, which ONERPC_UPDATE=1 swift test
// writes here: one method, one enum of structs and the error body, so that each part above is
// called.

/** What every method's path starts with, relative to the server's base URL. */
private const val API_PATH_PREFIX = "v1/"

public typealias ApiErrorBody = E

@Serializable
public data class E(
    @SerialName("code") public val code: String,
)

@Serializable(with = C.ApiCases::class)
public sealed interface C {
    public data class e(public val value: E) : C

    /** An object of one key, its case's name; one with none of them or two is refused. */
    public object ApiCases : KSerializer<C> {
        override val descriptor: SerialDescriptor =
            buildClassSerialDescriptor("C") {
                element("e", serializer<E>().descriptor)
            }

        override fun serialize(encoder: Encoder, value: C) {
            encoder.encodeStructure(descriptor) {
                when (value) {
                    is C.e -> encodeSerializableElement(descriptor, 0, serializer<E>(), value.value)
                }
            }
        }

        override fun deserialize(decoder: Decoder): C =
            decoder.decodeStructure(descriptor) {
                var read: C? = null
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
                read?.takeUnless { hasAnother } ?: decoder.literal { null }
            }

        private fun CompositeDecoder.decodeCase(index: Int): C =
            when (index) {
                else -> C.e(decodeSerializableElement(descriptor, 0, serializer<E>()))
            }
    }
}

public object Ping {
    @Serializable
    public data class Output(
        @SerialName("stub") public val stub: C,
    )
}

public suspend fun ApiSignedOutTransport.ping(): Ping.Output =
    answer(send(ApiRequest(ApiVerb.GET, "Ping", null)), "Ping", serializer<Ping.Output>())
