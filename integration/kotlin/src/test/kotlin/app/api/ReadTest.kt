package app.api

import app.readme.StoredNote
import app.readme.StoredNotes
import java.text.ParseException
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import kotlinx.serialization.Contextual
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.InternalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.nullable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.StructureKind
import kotlinx.serialization.descriptors.buildSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.modules.SerializersModule
import kotlinx.serialization.serializer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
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

        @Serializable
        @SerialName("marked")
        data class Marked(val i: Int = 0, val s: Short = 0, val b: Byte = 0, val c: Char = 'c') :
            Event
    }

    private fun refusal(
        text: String,
        serializer: DeserializationStrategy<*>,
        nameOfTheWhole: String = "the file",
    ): OneRPCUnreadableJson =
        assertThrows(text.take(100), OneRPCUnreadableJson::class.java) {
            onTheSmallestStack { oneRPCRead(text, serializer, nameOfTheWhole) }
        }

    /** Why a text is refused, and the message that says it. */
    private fun whyAndMessage(text: String, serializer: DeserializationStrategy<*>) =
        refusal(text, serializer).let { it.why to it.message }

    private val nestedTooDeep =
        OneRPCMisfit(null, "nested deeper than 64", "the file") to "the file: nested deeper than 64"

    private val open = "[".repeat(200_000)

    /** The decoder refuses albums, and what looks for the reason reads the text once more. */
    @Test
    fun aTextRefusedBeforeItsDepthIsReachedIsToldAsNestedTooDeep() {
        assertEquals(
            nestedTooDeep,
            whyAndMessage("""{"albums":5,"x":$open""", serializer<Catalog>()),
        )
    }

    @Test
    fun aTextOfATypeThatHoldsItselfThroughAListIsToldAsNestedTooDeep() {
        assertEquals(
            nestedTooDeep,
            whyAndMessage("""{"folders":[""".repeat(100_000), serializer<Folder>()),
        )
        val shelves = """{"attachment":{"shelves":{"shelves":[""".repeat(50_000)
        assertEquals(nestedTooDeep, whyAndMessage(shelves, serializer<Shelf>()))
    }

    @Test
    fun aTextOfAJsonElementIsToldAsNestedTooDeep() {
        assertEquals(nestedTooDeep, whyAndMessage(open, JsonElement.serializer()))
        assertEquals(nestedTooDeep, whyAndMessage("""{"extra":$open""", serializer<Loose>()))
    }

    /** The library and the runtime read each of these as a JsonElement, which its type has not. */
    @Test
    fun aTextWhoseTypeHasNoJsonElementAndIsReadAsOneIsToldAsNestedTooDeep() {
        // where a number goes
        assertEquals(nestedTooDeep, whyAndMessage("""{"rating":$open""", serializer<Album>()))
        // under the second key of an enum of structs
        val second = """{"link":{"url":"u"},"photo":$open"""
        assertEquals(nestedTooDeep, whyAndMessage(second, serializer<Attachment>()))
        // in a sealed class whose type is not its first key
        assertEquals(nestedTooDeep, whyAndMessage("""{"at":$open""", serializer<Event>()))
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
        assertEquals(nestedTooDeep, whyAndMessage(nested(65), JsonElement.serializer()))
    }

    /** 1 level for each folder and 1 for its list, so the last folder is the 63rd level. */
    @Test
    fun atTheBoundOfDepthThePlaceAtTheBottomIsToldOnTheSmallestStack() {
        val text = """{"folders":[""".repeat(31) + """{"name":5}""" + "]}".repeat(31)
        val place = "folders[0].".repeat(31) + "name"
        val why = OneRPCMisfit(place, "expected a string, found a number", "the file")
        assertEquals(why, refusal(text, serializer<Folder>()).why)
    }

    private enum class Theme {
        DARK,
    }

    @Serializable
    private data class Shop(
        val sold: Map<String, Long> = emptyMap(),
        val theme: Theme = Theme.DARK,
        @Serializable(with = Quoting::class) val day: String = "",
        val shops: List<Shop> = emptyList(),
    )

    /** A serializer of the app's own, whose error quotes what it read. */
    private object Quoting : KSerializer<String> {
        override val descriptor = PrimitiveSerialDescriptor("Quoting", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: String) = error("not written")

        override fun deserialize(decoder: Decoder): String =
            throw IllegalArgumentException("no day: ${decoder.decodeString()}")
    }

    /** A path that the text supplies: no text that is read is as deep as it says. */
    @Test
    fun aPathOfMoreStepsThanATextNestsIsNoPlaceOnTheSmallestStack() {
        val why = OneRPCMisfit(null, "a value the field cannot hold", "the file")
        val path = "at path: $" + ".shops[0]".repeat(10_000)
        val texts =
            mapOf(
                "a key of a Map" to """{"sold":{"$path":"x"}}""",
                "a constant" to """{"theme":"$path"}""",
                "a value that a serializer quotes" to """{"day":"$path"}""",
            )
        for ((from, text) in texts) {
            assertEquals(from, why, refusal(text, serializer<Shop>()).why)
        }
    }

    /** Whose names let one path be read in many ways: each a is one step, and each two are one. */
    @Serializable
    private data class Twig(
        val sold: Map<String, Long> = emptyMap(),
        val a: Twig? = null,
        @SerialName("a.a") val both: Twig? = null,
        val name: String = "",
    )

    @Test
    fun aPathThatManyFieldsMayBeginIsFollowedInATimeThatGrowsWithTheTextAlone() {
        // deep, and a path that the text has
        val deep = """{"a":""".repeat(62) + """{"name":5}""" + "}".repeat(62)
        val found = "expected a string, found a number"
        assertEquals(
            OneRPCMisfit("a.".repeat(62) + "name", found, "the file"),
            inTime { refusal(deep, serializer<Twig>()).why },
        )
        // each way there is in the text
        fun twig(steps: Int): String =
            when (steps) {
                0 -> """{"name":5}"""
                1 -> """{"a":${twig(0)}}"""
                else -> """{"a":${twig(steps - 1)},"a.a":${twig(steps - 2)}}"""
            }
        assertEquals(
            OneRPCMisfit("a.".repeat(20) + "name", found, "the file"),
            inTime { refusal(twig(20), serializer<Twig>()).why },
        )
    }

    /** The path of 40 fields a.a is also one of 80 fields a, more than a text nests. */
    @Test
    fun aPathThatFitsTheBoundInOneOfItsWaysKeepsItsPlace() {
        val place = "a.a.".repeat(40) + "name"
        val open = """{"a.a":""".repeat(40) + """{"name":5"""
        assertEquals(
            OneRPCMisfit(place, "expected a string, found a number", "the file"),
            refusal(open + "}".repeat(41), serializer<Twig>()).why,
        )
        // of a text that is no JSON no value is known, on either way
        assertEquals(
            OneRPCMisfit(place, "not JSON of what goes there", "the file"),
            refusal(open + "}".repeat(41) + "]", serializer<Twig>()).why,
        )
    }

    /** The path a.b.c is each of its fields': last alone, in first, and in a. */
    @Serializable
    private data class Page(
        @SerialName("a.b") val first: Leaf? = null,
        val a: Stem? = null,
        @SerialName("a.b.c") val last: String = "",
    ) {
        @Serializable data class Leaf(val c: String = "")

        @Serializable data class Stem(@SerialName("b.c") val both: String = "")
    }

    /** The refused value is in the first a; no way but that through a has a key written twice. */
    @Test
    fun ofAKeyWrittenTwiceOnOneOfSeveralWaysWithNoValueAtTheirEndNoKindIsTold() {
        val text = """{"a":{"b.c":5},"a":{},"a.b":{},"a.b.c":true}"""
        val why = OneRPCMisfit("a.b.c", "a value the field cannot hold", "the file")
        assertEquals(why, refusal(text, serializer<Page>()).why)
    }

    /** A list's index as the library writes it has no zero before it. */
    @Test
    fun anIndexThatTheLibraryDoesNotWriteIsNoneOfThePlace() {
        val why = OneRPCMisfit("shops", "a value the field cannot hold", "the file")
        for (index in listOf("007", "00", "0".repeat(1_000_000), "", "-1", "+1")) {
            val text = """{"sold":{"at path: $.shops[$index]":"x"}}"""
            assertEquals(index.take(10), why, refusal(text, serializer<Shop>()).why)
        }
    }

    /** 32 folders, each a field and an index: as many steps as a text nests levels. */
    @Test
    fun aPlaceOfAsManyStepsAsATextNestsIsToldAndOneOfOneMoreIsNot() {
        val place = List(32) { "folders[0]" }.joinToString(".")
        val open = """{"folders":[""".repeat(32) + "5"
        assertEquals(
            OneRPCMisfit(place, "expected an object, found a number", "the file"),
            refusal(open + "]}".repeat(32), serializer<Folder>()).why,
        )
        // of a text that is no JSON no value is known, so its path alone is followed
        assertEquals(
            OneRPCMisfit(place, "not JSON of what goes there", "the file"),
            refusal(open + "]}".repeat(32) + "]", serializer<Folder>()).why,
        )
        val supplied = ".shops[0]".repeat(32)
        val places = mapOf(supplied to supplied.drop(1), "$supplied.shops[0]" to null)
        for ((path, told) in places) {
            val why = refusal("""{"sold":{"at path: $$path":"x"}}""", serializer<Shop>()).why
            assertEquals(OneRPCMisfit(told, "a value the field cannot hold", "the file"), why)
        }
    }

    /** What [work] gives, which takes less than a tenth of the bound. */
    private fun <T> inTime(work: () -> T): T {
        val given = CompletableFuture.supplyAsync(work)
        return given.get(5, TimeUnit.SECONDS)
    }

    private data class Day(val text: String)

    @Serializable private data class Hour(val of: Long)

    /** Whose class has a serializer of its own, which the library takes where a Json names none. */
    @Serializable private data class Shift(@Contextual val hour: Hour? = null)

    /** A class that OneRPCJson has no serializer for a field of. */
    @Serializable private data class Visit(@Contextual val day: Day? = null, val id: Long = 0)

    /** README.md says it, of what oneRPCRead does not give. */
    @Test
    fun aClassThatOnlyAJsonOfTheAppsOwnReadsIsReadByThatJsonOnceItsDepthIsKnown() {
        val text = """{"id":1,"day":"monday"}"""
        val why = OneRPCMisfit(null, "a value the field cannot hold", "the file")
        assertEquals(why, refusal(text, serializer<Visit>()).why)
        val shift = """{"hour":{"of":9}}"""
        assertEquals(Shift(Hour(9)), oneRPCRead(shift, serializer<Shift>(), "the file"))
        val days =
            object : KSerializer<Day> {
                override val descriptor = PrimitiveSerialDescriptor("Day", PrimitiveKind.STRING)

                override fun serialize(encoder: Encoder, value: Day) = error("not written")

                override fun deserialize(decoder: Decoder) = Day(decoder.decodeString())
            }
        val own = Json { serializersModule = SerializersModule { contextual(Day::class, days) } }
        oneRPCRead(text, JsonElement.serializer(), "the file")
        assertEquals(
            Visit(Day("monday"), 1),
            own.decodeFromString(serializer<Visit>(), text),
        )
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
                """{"notes":[{"id":1}]}""" to "the stored notes: notes[0].title: missing",
            )
        for ((text, printed) in whys) {
            val thrown = refusal(text, serializer<StoredNotes>(), "the stored notes")
            assertEquals(printed, thrown.message)
            assertEquals("the stored notes", thrown.why.nameOfTheWhole)
        }
        val noJson = refusal("""["912345678",]""", JsonElement.serializer(), "the stored notes")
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
    private class Throwing(private val error: Throwable) : KSerializer<String> {
        override val descriptor = PrimitiveSerialDescriptor("Throwing", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: String) = error("not written")

        override fun deserialize(decoder: Decoder): String {
            decoder.decodeString()
            throw error
        }
    }

    @Test
    fun whatASerializerOfTheAppsOwnThrowsIsToldWithNoWordOfItAndByItsTypeWhereItIsNoIllegalArgument() {
        val quoting = IllegalArgumentException("no day: 912345678")
        val thrown = refusal("\"912345678\"", Throwing(quoting))
        assertEquals("the file: a value the field cannot hold", thrown.message)
        val printed = thrown.stackTraceToString()
        assertFalse(printed, printed.contains("912345678"))
        val others =
            mapOf(
                IllegalStateException("912345678") to "IllegalStateException",
                StringIndexOutOfBoundsException("912345678") to "StringIndexOutOfBoundsException",
                // a checked one, of which Kotlin's compiler does not tell who writes the serializer
                ParseException("912345678", 0) to "ParseException",
                object : RuntimeException("912345678") {} to null,
            )
        for ((own, type) in others) {
            val told = refusal("\"912345678\"", Throwing(own))
            val name = type ?: own.javaClass.name
            assertEquals(
                "the file: not read, by an error of type $name, not printed as it may quote a value",
                told.message,
            )
            assertEquals(null, told.cause)
            val trace = told.stackTraceToString()
            assertFalse("$name: $trace", "912345678" in trace)
            // where the text is no JSON, that is told
            val ofNoJson = refusal("[\"a\" 1]", ListSerializer(Throwing(own)))
            assertEquals("the file: not JSON of what goes there", ofNoJson.message)
            // which a word with no quotes does not make it, as the library reads that as a value
            val ofAWord = refusal("[\"a\", nope]", ListSerializer(Throwing(own)))
            assertEquals(told.message, ofAWord.message)
        }
    }

    /** Reads a list, whose descriptor says that it is one and nothing of its items. */
    private object Undescribed : KSerializer<List<Long>> {
        @OptIn(InternalSerializationApi::class)
        override val descriptor = buildSerialDescriptor("Undescribed", StructureKind.LIST)

        override fun serialize(encoder: Encoder, value: List<Long>) = error("not written")

        override fun deserialize(decoder: Decoder): List<Long> =
            serializer<List<Long>>().deserialize(decoder)
    }

    /** What goes at a place is asked of the descriptors, and one of the app's own may throw. */
    @Test
    fun aTextAtWhichADescriptorThrowsWhileThePlaceIsLookedForIsToldByTheTypeOfTheFirstError() {
        assertEquals(listOf(1L), oneRPCRead("[1]", Undescribed, "the file"))
        val thrown = refusal("""[1,"912345678x"]""", Undescribed)
        val message = thrown.message.orEmpty()
        assertTrue(message, message.startsWith("the file: not read, by an error of type Json"))
        assertTrue(message, message.endsWith(", not printed as it may quote a value"))
        val trace = thrown.stackTraceToString()
        assertFalse(trace, "912345678" in trace)
    }

    @Test
    fun anErrorThatIsNoExceptionIsThrownAsItIs() {
        val error = OutOfMemoryError("own")
        val thrown =
            assertThrows(OutOfMemoryError::class.java) {
                oneRPCRead("\"a\"", Throwing(error), "the file")
            }
        assertEquals(error, thrown)
    }

    /**
     * What a sealed class holds, where its type is not its first key, the library reads by a reader
     * of its own over the content of each string: a number past the end of one that begins with a
     * quote, and a Char as the only one of none.
     */
    @Test
    fun aTextAtWhichTheLibraryThrowsAnErrorThatIsNotItsOwnIsToldByThatErrorsTypeAlone() {
        fun unprinted(type: String) =
            "the file: not read, by an error of type $type, not printed as it may quote a value"
        val pastTheEnd = unprinted("StringIndexOutOfBoundsException")
        val texts =
            mapOf(
                """{"at":"\"1","type":"opened"}""" to pastTheEnd,
                """{"at":"\"1","type":"opened"}]""" to "the file: not JSON of what goes there",
                """{"i":"\"1","type":"marked"}""" to pastTheEnd,
                """{"s":"\"1","type":"marked"}""" to pastTheEnd,
                """{"b":"\"1","type":"marked"}""" to pastTheEnd,
                """{"c":"","type":"marked"}""" to unprinted("NoSuchElementException"),
            )
        for ((text, message) in texts) {
            val alone =
                assertThrows(text, RuntimeException::class.java) {
                    OneRPCJson.decodeFromString(serializer<Event>(), text)
                }
            assertFalse("$text: $alone", alone is IllegalArgumentException)
            val thrown = refusal(text, serializer<Event>())
            assertEquals(text, message, thrown.message)
            assertEquals(text, null, thrown.cause)
        }
    }

    /** A class of the app's own that holds a JSON in a string. */
    private object InAString : KSerializer<StoredNotes> {
        override val descriptor = PrimitiveSerialDescriptor("InAString", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: StoredNotes) = error("not written")

        override fun deserialize(decoder: Decoder): StoredNotes =
            oneRPCRead(decoder.decodeString(), serializer<StoredNotes>(), "the row's notes")
    }

    /** The library does not tell where in the outer JSON the string stands. */
    @Test
    fun whatIsWrongWithAJsonInAStringIsToldAsOfThatJson() {
        val rows =
            mapOf(
                """{\"notes\":[{\"id\":1}]}""" to "the row's notes: notes[0].title: missing",
                "[]" to "the row's notes: expected an object, found an array",
                """{\"notes\":[""" to "the row's notes: not JSON: it ends too early",
            )
        for ((row, problem) in rows) {
            val thrown =
                refusal("""["{\"notes\":[]}","$row"]""", ListSerializer(InAString), "the table")
            assertEquals(OneRPCMisfit(null, problem, "the table"), thrown.why)
            assertEquals("the table: $problem", thrown.message)
        }
    }

    @Test
    fun aMisfitIsPrintedWithTheNameOfTheWholeThenThePlaceWhereOneIsKnownThenTheProblem() {
        val inner = OneRPCMisfit("notes[0].id", "missing", "the row's notes")
        assertEquals("the row's notes: notes[0].id: missing", "$inner")
        assertEquals("the body: missing", "${OneRPCMisfit(null, "missing", "the body")}")
        val outer = OneRPCMisfit("rows[1]", "$inner", "the table")
        assertEquals("the table: rows[1]: the row's notes: notes[0].id: missing", "$outer")
    }

    /** README.md says it: neither its message nor its trace quotes the text. */
    @Test
    fun anUnreadableJsonIsTheCauseOfAnExceptionOfTheAppsOwnWithNothingOfTheText() {
        val text = """{"notes":[{"id":"912345678x","title":"a"}]}"""
        val librarys =
            assertThrows(IllegalArgumentException::class.java) {
                OneRPCJson.decodeFromString(serializer<StoredNotes>(), text)
            }
        assertTrue("$librarys", "912345678" in "$librarys")
        val cause = refusal(text, serializer<StoredNotes>())
        val printed = IllegalStateException("no notes", cause).stackTraceToString()
        assertTrue(printed, "the file: notes[0].id: expected a number, found a string" in printed)
        assertFalse(printed, "912345678" in printed)
        assertEquals(null, cause.cause)
    }

    @Test
    fun aTextThatEndsWithSomethingOpenIsToldAsEndingTooEarly() {
        val texts =
            mapOf(
                "an object" to """{"notes":[{"id":1,"title":"a"}]""",
                "an object, after a key" to """{"notes"""" + ":",
                "a list" to """{"notes":[{"id":1,"title":"a"},""",
                "a value" to """{"notes":[{"id":1,"title":"a""",
                "a value, in an escape" to """{"notes":[{"id":1,"title":"a\""",
                "a key" to """{"notes":[{"id":1,"tit""",
                "a key that no class names" to """{"notes":[],"x":{"a":[1""",
                "a number in quotes at a Long" to """{"notes":[{"id":"1""",
                "a word" to """{"notes":[{"id":1,"title":nul""",
            )
        for ((open, text) in texts) {
            for (serializer in listOf(serializer<StoredNotes>(), JsonElement.serializer())) {
                val thrown = refusal(text, serializer)
                assertEquals(open, "the file: not JSON: it ends too early", thrown.message)
            }
        }
        val others =
            listOf(
                """{"notes":[]}}""",
                """{"notes":[]]""",
                """{"notes":[}""",
                """{"notes":nope}""",
                "nope",
                "",
            )
        for (text in others) {
            val thrown = refusal(text, serializer<StoredNotes>())
            val problem = thrown.why.problem
            assertFalse("$text: $problem", "too early" in problem)
        }
    }

    @Serializable private data class Kept(val authToken: String = "", val a: String = "")

    /**
     * The same texts stand in Swift's WhatIsJSONTests and in TypeScript's APIClient.test.ts.
     * Nothing was cut off of such a text: a quote is missing before a word, or stands in a string
     * with no escape, or a comma or a colon is missing, or white space that JSON has not stands
     * before it. The place is that which the decoder gives.
     */
    @Test
    fun aTextWithAQuoteWhereNoStringBeginsIsToldAsTheDecoderFindsItAndNotAsEndingTooEarly() {
        val noJson = "not JSON of what goes there"
        val newLine = "\n"
        val places =
            mapOf(
                """{"authToken":tok"}""" to "authToken",
                """{"a":"b"c"}""" to "a",
                """{"a" "b""" to null,
                """{"a"$newLine"b""" to null,
                """{"a":"b" "c""" to "a",
                """["a""""" to null,
                """{"a":1"""" to "a",
                """{"a":{}"b""" to "a",
                """[[]"b""" to null,
                """"a" "b""" to null,
                "[\u000C\"b" to null,
            )
        for ((text, place) in places) {
            val why = refusal(text, serializer<Kept>()).why
            assertEquals(text, OneRPCMisfit(place, noJson, "the file"), why)
            val ofAny = refusal(text, JsonElement.serializer()).why
            assertEquals(text, OneRPCMisfit(null, noJson, "the file"), ofAny)
        }
    }

    /**
     * The same texts stand in Swift's WhatIsJSONTests and in TypeScript's APIClient.test.ts.
     * Nothing was cut off of such a text: an object or a list stands after a value, a word or a
     * key's {, where JSON has none.
     */
    @Test
    fun aTextWithABracketWhereNoValueBeginsIsToldAsTheDecoderFindsItAndNotAsEndingTooEarly() {
        val noJson = "not JSON of what goes there"
        val newLine = "\n"
        val places =
            mapOf(
                """{"a":1}{"b":""" to "a",
                """["a"{""" to null,
                """["a"[""" to null,
                """{"a":"b"[""" to "a",
                """{"a"{""" to null,
                "{{" to null,
                "{[" to null,
                "[1[" to null,
                "[] {" to null,
                "[tru{" to null,
                "{}$newLine[" to null,
                "[\u000C{" to null,
            )
        val told =
            places.keys.associateWith {
                val ofAny = refusal(it, JsonElement.serializer())
                listOf(refusal(it, serializer<Kept>()).message, ofAny.message)
            }
        val wanted = places.mapValues { (_, place) ->
            listOf(place, null).map { "${OneRPCMisfit(it, noJson, "the file")}" }
        }
        assertEquals(wanted, told)
    }

    /** README.md says it: the decoder steps over the key x, and a is the last that it was asked. */
    @Test
    fun thePlaceInATextThatIsNoJSONIsTheLastFieldOfTheTypeThatWasReached() {
        val why = refusal("""{"a":"b","x":tok"}""", serializer<Kept>()).why
        assertEquals(OneRPCMisfit("a", "not JSON of what goes there", "the file"), why)
    }

    @Test
    fun aQuoteThatIsMissingBeforeANumberOfTheSchemaIsToldWithTheKind() {
        val why = refusal("""{"rating":tok"}""", serializer<Album>()).why
        val problem = "expected a number a Double holds, found something that is no JSON"
        assertEquals(OneRPCMisfit("rating", problem, "the file"), why)
    }

    @Test
    fun aTextThatWasCutOffWithWhiteSpaceInItIsToldAsEndingTooEarly() {
        val space = " \t\r\n"
        for (text in
            listOf(
                """{"a":"b""",
                """{"a":""",
                """{"a":"b",""",
                """{"a":"b",$space""",
                """{"a":$space""",
                """$space"b""",
                """[$space"b""",
                """{$space"a""",
                """{"a" :$space"b""",
                """[1,$space"b""",
                "$space{",
                "$space[",
                """{"a":$space{""",
                """{"a":$space[""",
                "[$space{",
                "[$space[",
                "[1,$space{",
                "[1,$space[",
            )) {
            for (serializer in listOf(serializer<Kept>(), JsonElement.serializer())) {
                val thrown = refusal(text, serializer)
                assertEquals(text, "the file: not JSON: it ends too early", thrown.message)
            }
        }
    }

    /** The decoder is given a text that has such a quote, so what it recurses over is counted. */
    @Test
    fun aTextWithAQuoteWhereNoStringBeginsIsReadWhereItWasAndRefusedPastTheBoundOfDepth() {
        // Kotlin's decoder asks for no comma between two fields
        val read = oneRPCRead("""{"authToken":"t" "a":"b"}""", serializer<Kept>(), "the file")
        assertEquals(Kept("t", "b"), read)
        assertEquals(
            nestedTooDeep,
            whyAndMessage("""{"authToken":"t" "x":$open""", serializer<Kept>()),
        )
        assertEquals(
            nestedTooDeep,
            whyAndMessage("""{"authToken":"t" "x":$open""", JsonElement.serializer()),
        )
    }

    /** Holds a value of each kind that the library reads in a way of its own. */
    @Serializable
    private data class Kinds(
        val l: List<Long> = emptyList(),
        val s: String = "",
        val b: Boolean = false,
        val c: Char = 'c',
    )

    /**
     * Of each text of these pieces: none that the decoder reads is told as ending too early, and no
     * error but a OneRPCUnreadableJson leaves oneRPCRead, though the decoder alone throws others.
     */
    @Test
    fun noTextThatIsReadIsToldAsEndingTooEarlyAndEachThatIsNotIsToldAsAMisfit() {
        val pieces =
            """{ } [ ] , : " \ "a" "l": "s": "b": "c": "x": 1 - "1 true nul \u "\"1" """
                .trim()
                .split(" ")
        val serializers =
            listOf(
                serializer<Kinds>(),
                serializer<Long>(),
                serializer<Event>(),
                JsonElement.serializer(),
            )
        var texts = listOf("")
        var read = 0
        var early = 0
        var byType = 0
        repeat(3) {
            texts = texts.flatMap { text -> pieces.map { piece -> text + piece } }
            val inAList = texts.map { value -> "{\"l\":$value}" }
            // a sealed class whose type is not its first key
            val inAnEvent = texts.map { value -> """{"at":$value,"type":"opened"}""" }
            for (text in texts + inAList + inAnEvent) {
                for (serializer in serializers) {
                    val problem =
                        try {
                            oneRPCRead(text, serializer, "the file")
                            null
                        } catch (error: OneRPCUnreadableJson) {
                            error.why.problem
                        }
                    if (problem == null) read += 1
                    if (problem != null && "by an error of type" in problem) byType += 1
                    if (problem != "not JSON: it ends too early") continue
                    early += 1
                    assertThrows(text, RuntimeException::class.java) {
                        OneRPCJson.decodeFromString(serializer, text)
                    }
                }
            }
        }
        assertTrue("$read", read > 100)
        assertTrue("$early", early > 1000)
        assertTrue("$byType", byType > 0)
    }

    /** README.md says both, of what oneRPCRead does not give. */
    @Test
    fun anErrorOfASerializersOwnIsCaughtByItsTypeAndADeepJsonIsReadByTheDecoderAlone() {
        val text = "\"five\""
        oneRPCRead(text, JsonElement.serializer(), "the file")
        for (own in listOf(NumberFormatException("own"), IllegalStateException("own"))) {
            assertThrows(own.javaClass) { OneRPCJson.decodeFromString(Throwing(own), text) }
        }
        val deep = """{"folders":[""".repeat(50) + "{}" + "]}".repeat(50)
        assertEquals(nestedTooDeep, whyAndMessage(deep, serializer<Folder>()))
        val read = OneRPCJson.decodeFromString(serializer<Folder>(), deep)
        assertEquals(
            (0 until 50).fold(Folder()) { inner, _ -> Folder(folders = listOf(inner)) },
            read,
        )
    }
}
