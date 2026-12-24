package app.api

import app.readme.StoredNote
import app.readme.StoredNotes
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.builtins.nullable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.serializer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test

/** A JSON that an app reads besides a method's body. */
class ReadTest {
    /** A class of the app's own that holds itself through a list, so its text says how deep. */
    @Serializable
    private data class Folder(val name: String = "", val folders: List<Folder> = emptyList())

    @Serializable private data class Loose(val limit: Long = 0, val extra: JsonElement = JsonNull)

    @Serializable
    private sealed interface Event {
        @Serializable @SerialName("opened") data class Opened(val at: Long = 0) : Event
    }

    private fun refusal(
        text: String,
        serializer: DeserializationStrategy<*>,
        nameOfTheWhole: String = "the file",
    ): OneRPCUnreadableJson =
        assertThrows(text.take(100), OneRPCUnreadableJson::class.java) {
            onTheSmallestStack { oneRPCRead(text, serializer, nameOfTheWhole) }
        }

    private fun assertIsNestedTooDeep(text: String, serializer: DeserializationStrategy<*>) {
        val thrown = refusal(text, serializer)
        val why = OneRPCMisfit(null, "nested deeper than 64", "the file")
        assertEquals(text.take(100), why, thrown.why)
        assertEquals("the file: nested deeper than 64", thrown.message)
    }

    private val open = "[".repeat(200_000)

    /** The decoder refuses albums, and what looks for the reason reads the text once more. */
    @Test
    fun aTextRefusedBeforeItsDepthIsReachedIsToldAsNestedTooDeep() {
        assertIsNestedTooDeep("""{"albums":5,"x":$open""", serializer<Catalog>())
    }

    @Test
    fun aTextOfATypeThatHoldsItselfThroughAListIsToldAsNestedTooDeep() {
        assertIsNestedTooDeep("""{"folders":[""".repeat(100_000), serializer<Folder>())
        val shelves = """{"attachment":{"shelves":{"shelves":[""".repeat(50_000)
        assertIsNestedTooDeep(shelves, serializer<Shelf>())
    }

    @Test
    fun aTextOfAJsonElementIsToldAsNestedTooDeep() {
        assertIsNestedTooDeep(open, JsonElement.serializer())
        assertIsNestedTooDeep("""{"extra":$open""", serializer<Loose>())
    }

    /** The library and the runtime read each of these as a JsonElement, which its type has not. */
    @Test
    fun aTextWhoseTypeHasNoJsonElementAndIsReadAsOneIsToldAsNestedTooDeep() {
        // where a number goes
        assertIsNestedTooDeep("""{"rating":$open""", serializer<Album>())
        // under the second key of an enum of structs
        val second = """{"link":{"url":"u"},"photo":$open"""
        assertIsNestedTooDeep(second, serializer<Attachment>())
        // in a sealed class whose type is not its first key
        assertIsNestedTooDeep("""{"at":$open""", serializer<Event>())
    }

    @Test
    fun aJsonElementAt64LevelsIsReadAndOneAt65IsRefusedOnTheSmallestStack() {
        fun nested(levels: Int) = "[".repeat(levels) + "]".repeat(levels)
        val read = onTheSmallestStack {
            oneRPCRead(nested(64), JsonElement.serializer(), "the file")
        }
        val expected =
            (1 until 64).fold(JsonArray(emptyList())) { inner, _ -> JsonArray(listOf(inner)) }
        assertEquals(expected, read)
        assertIsNestedTooDeep(nested(65), JsonElement.serializer())
    }

    /** 1 level for each folder and 1 for its list, so the last folder is the 63rd level. */
    @Test
    fun atTheBoundOfDepthThePlaceAtTheBottomIsToldOnTheSmallestStack() {
        val text = """{"folders":[""".repeat(31) + """{"name":5}""" + "]}".repeat(31)
        val place = "folders[0].".repeat(31) + "name"
        val why = OneRPCMisfit(place, "expected a string, found a number", "the file")
        assertEquals(why, refusal(text, serializer<Folder>()).why)
    }

    @Test
    fun aTextIsReadByEachKindOfSerializer() {
        val catalog = """{"updated":0,"title":"t","albums":[],"unknown":[1]}"""
        assertEquals(
            OneRPCJson.decodeFromString(serializer<Catalog>(), catalog),
            oneRPCRead(catalog, serializer<Catalog>(), "the catalog"),
        )
        val notes = """{"notes":[{"id":5,"title":"a"}]}"""
        assertEquals(
            StoredNotes(listOf(StoredNote(id = 5, title = "a"))),
            oneRPCRead(notes, serializer<StoredNotes>(), "the stored notes"),
        )
        assertEquals(
            listOf("a", "b"),
            oneRPCRead("""["a","b"]""", serializer<List<String>>(), "the names"),
        )
        assertEquals(
            OneRPCJson.parseToJsonElement(notes),
            oneRPCRead(notes, JsonElement.serializer(), "the stored notes"),
        )
        assertEquals(
            null,
            oneRPCRead("null", serializer<StoredNotes>().nullable, "the stored notes"),
        )
    }

    @Test
    fun aTextThatDoesNotFitIsToldByTheNameItsCallerGives() {
        val whys =
            mapOf(
                "[]" to "the stored notes: expected an object, found an array",
                """{"notes":[{"id":1}]}""" to "notes[0].title: missing",
            )
        for ((text, printed) in whys) {
            val thrown = refusal(text, serializer<StoredNotes>(), "the stored notes")
            assertEquals(printed, thrown.message)
            assertEquals("the stored notes", thrown.why.nameOfTheWhole)
        }
        val noJson = refusal("""["912345678",""", JsonElement.serializer(), "the stored notes")
        assertEquals("the stored notes: not JSON of what goes there", noJson.message)
    }

    /** What the library's own errors are, so a place that caught those catches this. */
    @Test
    fun aPlaceThatCatchesTheLibrarysErrorsGoesOn() {
        assertThrows(IllegalArgumentException::class.java) {
            oneRPCRead("", serializer<StoredNotes>(), "the stored notes")
        }
        assertThrows(SerializationException::class.java) {
            oneRPCRead("", serializer<StoredNotes>(), "the stored notes")
        }
    }

    /** A serializer that the app wrote itself, which throws an error of the app's own. */
    private class Throwing(private val error: Exception) : KSerializer<String> {
        override val descriptor = PrimitiveSerialDescriptor("Throwing", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: String) = error("not written")

        override fun deserialize(decoder: Decoder): String {
            decoder.decodeString()
            throw error
        }
    }

    @Test
    fun whatASerializerOfTheAppsOwnThrowsIsToldOnlyWhereItIsAnIllegalArgument() {
        val quoting = IllegalArgumentException("no day: 912345678")
        val thrown = refusal("\"912345678\"", Throwing(quoting))
        assertEquals("the file: a value the field cannot hold", thrown.message)
        val printed = thrown.stackTraceToString()
        assertFalse(printed, printed.contains("912345678"))
        // a text that is JSON is not told as none
        for (own in listOf(IllegalStateException("own"), StringIndexOutOfBoundsException("own"))) {
            val passed =
                assertThrows(own.javaClass) { oneRPCRead("\"a\"", Throwing(own), "the file") }
            assertEquals(own, passed)
        }
    }

    /** README.md says both, of what oneRPCRead does not give. */
    @Test
    fun anErrorOfASerializersOwnIsCaughtByItsTypeAndADeepJsonIsReadByTheDecoderAlone() {
        val text = "\"five\""
        oneRPCRead(text, JsonElement.serializer(), "the file")
        assertThrows(NumberFormatException::class.java) {
            OneRPCJson.decodeFromString(Throwing(NumberFormatException("own")), text)
        }
        val deep = """{"folders":[""".repeat(50) + "{}" + "]}".repeat(50)
        assertIsNestedTooDeep(deep, serializer<Folder>())
        val read = OneRPCJson.decodeFromString(serializer<Folder>(), deep)
        assertEquals(
            (0 until 50).fold(Folder()) { inner, _ -> Folder(folders = listOf(inner)) },
            read,
        )
    }
}
