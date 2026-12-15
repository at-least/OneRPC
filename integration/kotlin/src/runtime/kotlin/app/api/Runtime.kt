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
public val OneRPCJson: Json = Json { ignoreUnknownKeys = true }

/**
 * A time as the milliseconds since 1970, a finer time written as the nearest. One outside
 * [ONERPC_TIMES] is refused, read and written.
 */
public object OneRPCTimeSerializer : KSerializer<kotlin.time.Instant> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("OneRPCTime", PrimitiveKind.LONG)

    override fun serialize(encoder: Encoder, value: kotlin.time.Instant) {
        val milliseconds = value.toEpochMilliseconds()
        // a half goes away from 1970, as Swift rounds it
        val half = if (milliseconds < 0) 500_001 else 500_000
        val pastTheHalf = value.nanosecondsOfSecond % 1_000_000 >= half
        val nearest = if (pastTheHalf) milliseconds + 1 else milliseconds
        require(nearest in ONERPC_TIMES) { "a time is outside the years -9999 to 9999" }
        encoder.encodeLong(nearest)
    }

    override fun deserialize(decoder: Decoder): kotlin.time.Instant =
        kotlin.time.Instant.fromEpochMilliseconds(
            decoder.literal(ONERPC_NOT_A_TIME) { text ->
                whole(text)?.takeIf { it in ONERPC_TIMES }
            },
        )
}

private object OneRPCLongSerializer : KSerializer<Long> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("OneRPCLong", PrimitiveKind.LONG)

    override fun serialize(encoder: Encoder, value: Long) {
        encoder.encodeLong(value)
    }

    override fun deserialize(decoder: Decoder): Long = decoder.literal { whole(it) }
}

private object OneRPCDoubleSerializer : KSerializer<Double> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("OneRPCDouble", PrimitiveKind.DOUBLE)

    override fun serialize(encoder: Encoder, value: Double) {
        encoder.encodeDouble(value)
    }

    override fun deserialize(decoder: Decoder): Double = decoder.literal {
        it.takeIf(ONERPC_NUMBER::matches)?.toDouble()?.takeIf { read ->
            read.isFinite() && (read != 0.0 || isZero(it))
        }
    }

    /** False for 1e-400, which is no zero and too small for a Double: Swift refuses it. */
    private fun isZero(number: String) = number.takeWhile { it !in "eE" }.none { it in '1'..'9' }
}

private object OneRPCBooleanSerializer : KSerializer<Boolean> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("OneRPCBoolean", PrimitiveKind.BOOLEAN)

    override fun serialize(encoder: Encoder, value: Boolean) {
        encoder.encodeBoolean(value)
    }

    override fun deserialize(decoder: Decoder): Boolean = decoder.literal {
        it.toBooleanStrictOrNull()
    }
}

/**
 * What [value] makes of a JSON number, true or false, refused in the words of [refusal] where it
 * has some. A number in quotes is a string and refused, as Swift refuses it, though
 * kotlinx.serialization's own decodeLong, decodeDouble and decodeBoolean take it.
 */
private fun <T : Any> Decoder.literal(
    refusal: String? = null,
    value: (text: String) -> T?,
): T {
    val element = (this as JsonDecoder).decodeJsonElement() as? JsonPrimitive
    val read = element?.takeUnless { it.isString }?.content?.let(value)
    if (read != null) return read
    require(refusal == null) { refusal + pathOfTheValueRead() }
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
private const val ONERPC_NOT_A_TIME =
    "expected a time as the milliseconds since 1970, in the years -9999 to 9999"

/** A number as JSON spells it: toDouble takes 1f and toBigDecimal +1. */
private val ONERPC_NUMBER = "-?(0|[1-9][0-9]*)([.][0-9]+)?([eE][+-]?[0-9]+)?".toRegex()

/**
 * 5, and 5.0 and 5e0, which are the same JSON number and which Swift reads as 5 too. Swift reads a
 * number as a Double first, so 5.0000000000000001 is 5; from 2^53 on, where a Double skips whole
 * numbers, it reads the digits.
 */
private fun whole(text: String): Long? {
    val near = text.takeIf(ONERPC_NUMBER::matches)?.toDouble() ?: return null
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
 * The milliseconds since 1970 of the years -9999 to 9999 in UTC, which a time is in, as in Swift: a
 * server that counts them in microseconds in a Long has room for it.
 */
private val ONERPC_TIMES = -377_705_116_800_000L..253_402_300_799_999L

public enum class OneRPCVerb {
    GET,
    POST,
}

/**
 * One request of the API: [name] is its method's, and [body] is the JSON a POST carries, null for a
 * GET.
 */
public data class OneRPCRequest(
    public val verb: OneRPCVerb,
    public val name: String,
    public val body: String?,
) {
    /** Relative to the server's base URL. */
    public val path: String
        get() = ONERPC_PATH_PREFIX + name

    /** Its body's length alone, as the body may hold a token. */
    override fun toString(): String = "OneRPCRequest($verb $path, ${body?.length ?: 0} characters)"
}

/** What the server answered, whatever its status. */
public data class OneRPCResponse(public val status: Int, public val body: String) {
    /** Its body's length alone, as the body may hold a token. */
    override fun toString(): String = "OneRPCResponse($status, ${body.length} characters)"
}

/**
 * Sends one request, its verb, path and body, and returns the answer, whatever the status; send
 * throws when it has no answer to return. Its requests are the Get and SignedOut methods', called
 * before sign-in: they take no token.
 */
public fun interface OneRPCSignedOutTransport {
    public suspend fun send(request: OneRPCRequest): OneRPCResponse
}

/**
 * Sends one request, its verb, path and body, and returns the answer, whatever the status; send
 * throws when it has no answer to return. Its requests are the SignedIn methods': each carries what
 * tells the server who calls.
 */
public fun interface OneRPCSignedInTransport {
    public suspend fun send(request: OneRPCRequest): OneRPCResponse
}

/** What a method's client function throws, besides what send threw. */
public sealed class OneRPCCallException(message: String) : Exception(message)

/**
 * The input is one JSON cannot hold (a Double that is no number, a time outside the years -9999 to
 * 9999); nothing was sent.
 */
public class OneRPCUnwritableInput(public val method: String) :
    OneRPCCallException(
        "$method's input is not written as JSON: a Double in it is no number, or a time is outside the years -9999 to 9999",
    )

/**
 * The server answered with another status than 200 and the schema's error body. The message quotes
 * nothing of [error], which may hold a phone or an email.
 */
public class OneRPCRefused(
    public val method: String,
    public val status: Int,
    public val error: OneRPCErrorBody,
) : OneRPCCallException("$method was answered $status")

/**
 * The body is not JSON of what its status says it holds: a 200's the method's output, another's the
 * error body. [place] is where reading stopped, by the body's JSON keys: note.tags[1], or the body
 * itself, and [expected] what goes there, where it is a time. Whatever its status, a 200 too, the
 * method is not known to have run: a proxy may have answered for the server. The message quotes
 * nothing of the body, which may hold a token.
 */
public class OneRPCUnreadableAnswer(
    public val method: String,
    public val response: OneRPCResponse,
    public val place: String,
    public val expected: String? = null,
) :
    OneRPCCallException(
        "$method's answer of status ${response.status} is not read at $place" +
            expected?.let { ": $it" }.orEmpty(),
    )

private val oneRPCErrorBodySerializer = serializer<OneRPCErrorBody>()

private fun <O> answer(response: OneRPCResponse, method: String, serializer: KSerializer<O>): O {
    if (response.status != 200) {
        throw OneRPCRefused(
            method,
            response.status,
            read(response, method, oneRPCErrorBodySerializer),
        )
    }
    return read(response, method, serializer)
}

private fun <T> read(response: OneRPCResponse, method: String, serializer: KSerializer<T>): T =
    try {
        OneRPCJson.decodeFromString(serializer, response.body)
    } catch (e: IllegalArgumentException) {
        val expected = ONERPC_NOT_A_TIME.takeIf { e.message.orEmpty().startsWith(it) }
        throw OneRPCUnreadableAnswer(method, response, place(e, serializer), expected)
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
        OneRPCJson.encodeToString(serializer, input)
    } catch (expected: IllegalArgumentException) {
        // no cause: an older kotlinx.serialization quotes the input in its message
        throw OneRPCUnwritableInput(method)
    }

/** What the answer of a method with no output is read as: a JSON object, whatever its keys. */
@Serializable private data object OneRPCNothing

// The names these had until 0.19.0: each is refused where it is used,
// with the name to write, and goes with 0.20.0.

@Deprecated(
    "Write OneRPCTimeSerializer.",
    ReplaceWith("OneRPCTimeSerializer"),
    DeprecationLevel.ERROR,
)
public typealias ApiTimeSerializer = OneRPCTimeSerializer

@Deprecated("Write OneRPCVerb.", ReplaceWith("OneRPCVerb"), DeprecationLevel.ERROR)
public typealias ApiVerb = OneRPCVerb

@Deprecated("Write OneRPCRequest.", ReplaceWith("OneRPCRequest"), DeprecationLevel.ERROR)
public typealias ApiRequest = OneRPCRequest

@Deprecated("Write OneRPCResponse.", ReplaceWith("OneRPCResponse"), DeprecationLevel.ERROR)
public typealias ApiResponse = OneRPCResponse

@Deprecated(
    "Write OneRPCSignedOutTransport.",
    ReplaceWith("OneRPCSignedOutTransport"),
    DeprecationLevel.ERROR,
)
public typealias ApiSignedOutTransport = OneRPCSignedOutTransport

@Deprecated(
    "Write OneRPCSignedInTransport.",
    ReplaceWith("OneRPCSignedInTransport"),
    DeprecationLevel.ERROR,
)
public typealias ApiSignedInTransport = OneRPCSignedInTransport

@Deprecated(
    "Write OneRPCCallException.",
    ReplaceWith("OneRPCCallException"),
    DeprecationLevel.ERROR,
)
public typealias ApiCallException = OneRPCCallException

@Deprecated(
    "Write OneRPCUnwritableInput.",
    ReplaceWith("OneRPCUnwritableInput"),
    DeprecationLevel.ERROR,
)
public typealias ApiUnwritableInput = OneRPCUnwritableInput

@Deprecated("Write OneRPCRefused.", ReplaceWith("OneRPCRefused"), DeprecationLevel.ERROR)
public typealias ApiRefused = OneRPCRefused

@Deprecated(
    "Write OneRPCUnreadableAnswer.",
    ReplaceWith("OneRPCUnreadableAnswer"),
    DeprecationLevel.ERROR,
)
public typealias ApiUnreadableAnswer = OneRPCUnreadableAnswer

@Deprecated("Write OneRPCErrorBody.", ReplaceWith("OneRPCErrorBody"), DeprecationLevel.ERROR)
public typealias ApiErrorBody = OneRPCErrorBody

@Deprecated("Write OneRPCJson.", ReplaceWith("OneRPCJson"), DeprecationLevel.ERROR)
public val ApiJson: Json
    get() = OneRPCJson

// OneRPC writes what is above into every Kotlin file as it is, with the file's package, and for a
// library internal in place of each top-level public. Below is what it writes for the schema of
// stubSchema in Tests/OneRPCTests/IntegrationTests.swift, which ONERPC_UPDATE=1 swift test
// writes here: a method of each kind of caller, one enum of structs and the error body, so that
// each part above is called.

/** What every method's path starts with, relative to the server's base URL. */
private const val ONERPC_PATH_PREFIX = "v1/"

public typealias OneRPCErrorBody = E

@Serializable
public data class E(
    @SerialName("code") public val code: String,
)

@Serializable(with = C.OneRPCCases::class)
public sealed interface C {
    public data class e(public val value: E) : C

    public data class f(public val value: E) : C

    /** An object of one key, its case's name; one with none of them or two is refused. */
    public object OneRPCCases : KSerializer<C> {
        override val descriptor: SerialDescriptor =
            buildClassSerialDescriptor("C") {
                element("e", serializer<E>().descriptor)
                element("f", serializer<E>().descriptor)
            }

        override fun serialize(encoder: Encoder, value: C) {
            encoder.encodeStructure(descriptor) {
                when (value) {
                    is C.e -> encodeSerializableElement(descriptor, 0, serializer<E>(), value.value)
                    is C.f -> encodeSerializableElement(descriptor, 1, serializer<E>(), value.value)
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
                0 -> C.e(decodeSerializableElement(descriptor, 0, serializer<E>()))
                else -> C.f(decodeSerializableElement(descriptor, 1, serializer<E>()))
            }
    }
}

public object Ping {
    @Serializable
    public data class Output(
        @SerialName("stub") public val stub: C,
    )
}

public suspend fun OneRPCSignedOutTransport.ping(): Ping.Output =
    answer(send(OneRPCRequest(OneRPCVerb.GET, "Ping", null)), "Ping", serializer<Ping.Output>())

public suspend fun OneRPCSignedInTransport.pong() {
    answer(
        send(OneRPCRequest(OneRPCVerb.POST, "Pong", "{}")),
        "Pong",
        serializer<OneRPCNothing>(),
    )
}
