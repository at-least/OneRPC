package app.api

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.AbstractDecoder
import kotlinx.serialization.encoding.AbstractEncoder
import kotlinx.serialization.encoding.CompositeDecoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.modules.EmptySerializersModule
import kotlinx.serialization.serializer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

/** Writes a value as the values in it, in their order and with no name, as a binary format does. */
@OptIn(ExperimentalSerializationApi::class)
private class ValuesEncoder : AbstractEncoder() {
    val values = mutableListOf<Any>()
    override val serializersModule = EmptySerializersModule()

    override fun encodeValue(value: Any) {
        values += value
    }
}

/** Reads what [ValuesEncoder] wrote. */
@OptIn(ExperimentalSerializationApi::class)
private class ValuesDecoder(private val values: Iterator<Any>) : AbstractDecoder() {
    private var next = 0
    override val serializersModule = EmptySerializersModule()

    override fun decodeValue(): Any = values.next()

    override fun beginStructure(descriptor: SerialDescriptor) = ValuesDecoder(values)

    override fun decodeElementIndex(descriptor: SerialDescriptor): Int =
        if (next < descriptor.elementsCount) next++ else CompositeDecoder.DECODE_DONE
}

/**
 * An app may try to store a type of the schema in another format than JSON. Its numbers, booleans,
 * times and enums of structs are read from JSON alone, so their write is refused too.
 */
class AnotherFormatTest {
    private fun <T> written(value: T, serializer: KSerializer<T>): List<Any> =
        ValuesEncoder().also { it.encodeSerializableValue(serializer, value) }.values

    private fun <T> read(values: List<Any>, serializer: KSerializer<T>): T =
        ValuesDecoder(values.iterator()).decodeSerializableValue(serializer)

    private fun <T> isRefused(value: T, serializer: KSerializer<T>, stored: List<Any>) {
        fun words(format: String) =
            "a type of OneRPC's is written and read as JSON alone, and app.api.$format is of another format: use OneRPCJson"
        val notWritten =
            assertThrows("$value", SerializationException::class.java) {
                written(value, serializer)
            }
        assertEquals(words("ValuesEncoder"), notWritten.message)
        val notRead =
            assertThrows("$stored", SerializationException::class.java) { read(stored, serializer) }
        assertEquals(words("ValuesDecoder"), notRead.message)
    }

    @Test
    fun aNumberABooleanAndATimeAreRefusedAtTheWriteAndAtTheReadOfAnotherFormat() {
        isRefused(CountShelves.Output(count = 2), serializer<CountShelves.Output>(), listOf(2L))
        val time = kotlin.time.Instant.fromEpochMilliseconds(5)
        isRefused(time, OneRPCTimeSerializer, listOf(5L))
        val note =
            Note(
                id = "",
                body = "",
                pinned = true,
                tags = emptyList(),
                length = 1,
                revision = 2,
                edits = emptyList(),
                flags = emptyList(),
                words = 3,
                marks = emptyList(),
            )
        // of a note and an album the first that is refused is a boolean and a double
        isRefused(note, serializer<Note>(), listOf("", "", true))
        isRefused(
            Album(title = "", rating = 0.5, isReissue = false),
            serializer<Album>(),
            listOf("", 0.5),
        )
        // the format is told also of a value that JSON cannot hold
        isRefused(kotlin.time.Instant.DISTANT_PAST, OneRPCTimeSerializer, listOf(5L))
        isRefused(
            Album(title = "", rating = Double.NaN, isReissue = false),
            serializer<Album>(),
            listOf("", 0.5),
        )
    }

    /** A format that writes no name tells no case from another. */
    @Test
    fun anEnumOfStructsIsRefusedAtTheWriteAndAtTheReadOfAnotherFormat() {
        isRefused(Inheritance.valueOf(Extra), serializer<Inheritance>(), emptyList())
    }

    /** README.md says each of these. */
    @Test
    fun aJsonOfTheAppsOwnWritesReadsAndRefusesANumberABooleanAndATimeAsOneRPCJsonDoes() {
        val own = Json {
            allowSpecialFloatingPointValues = true
            prettyPrint = true
        }
        val album =
            Album(
                title = "a",
                rating = 0.5,
                isReissue = true,
                released = kotlin.time.Instant.fromEpochMilliseconds(5),
            )
        val texts =
            mapOf(
                OneRPCJson to """{"title":"a","rating":0.5,"isReissue":true,"released":5}""",
                own to
                    """
                    {
                        "title": "a",
                        "rating": 0.5,
                        "isReissue": true,
                        "released": 5
                    }
                    """
                        .trimIndent(),
            )
        for ((json, text) in texts) {
            assertEquals(text, json.encodeToString(serializer<Album>(), album))
            assertEquals(album, json.decodeFromString(serializer<Album>(), text))
            val notWritten =
                assertThrows(text, SerializationException::class.java) {
                    json.encodeToString(serializer<Album>(), album.copy(rating = Double.NaN))
                }
            val noNumber = "expected a number JSON can hold, found NaN or an infinity"
            assertEquals(noNumber, notWritten.message)
            val endless = album.copy(released = kotlin.time.Instant.DISTANT_FUTURE)
            val timeNotWritten =
                assertThrows(text, SerializationException::class.java) {
                    json.encodeToString(serializer<Album>(), endless)
                }
            assertEquals("a time outside the years -9999 to 9999", timeNotWritten.message)
            val time = "a time as the milliseconds since 1970, in the years -9999 to 9999"
            val refused =
                mapOf(
                    text.replace("0.5", "NaN") to
                        "expected a number a Double holds, found something that is no JSON at path: $.rating",
                    text.replace("true", "\"true\"") to
                        "expected true or false, found a string at path: $.isReissue",
                    text.replace("5(?=\\s*})".toRegex(), "\"5\"") to
                        "expected $time, found a string at path: $.released",
                )
            for ((body, message) in refused) {
                val notRead =
                    assertThrows(body, SerializationException::class.java) {
                        json.decodeFromString(serializer<Album>(), body)
                    }
                assertEquals(message, notRead.message)
            }
        }
    }

    /** A type that holds strings alone is written and read by the library's own serializers. */
    @Test
    fun aTypeOfStringsAloneIsWrittenAndReadByAnotherFormat() {
        val get = GET(path = "notes")
        assertEquals(get, read(written(get, serializer<GET>()), serializer<GET>()))
    }
}
