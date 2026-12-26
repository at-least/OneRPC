package app.api

import app.readme.StoredNote
import app.readme.StoredNotes
import java.io.File
import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.coroutines.startCoroutine
import kotlin.time.Instant
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.encoding.CompositeDecoder
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.encoding.decodeStructure
import kotlinx.serialization.serializer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** A transport of both kinds, so one test double answers every method. */
private class Transport(private val answer: suspend (OneRPCRequest) -> OneRPCResponse) :
    OneRPCSignedOutTransport, OneRPCSignedInTransport {
    override suspend fun send(request: OneRPCRequest): OneRPCResponse = answer(request)
}

class ApiClientTest {
    private val sent = mutableListOf<OneRPCRequest>()

    private fun transport(status: Int, body: String) = Transport { request ->
        sent += request
        OneRPCResponse(status, body)
    }

    private fun <T> result(call: suspend () -> T): T {
        var result: Result<T>? = null
        call.startCoroutine(Continuation(EmptyCoroutineContext) { result = it })
        return checkNotNull(result) { "the call waited" }.getOrThrow()
    }

    private fun note(id: String) =
        Note(
            id = id,
            body = "",
            pinned = false,
            tags = emptyList(),
            length = 0,
            revision = 0,
            edits = emptyList(),
            flags = emptyList(),
            words = 0,
            marks = emptyList(),
        )

    private val shelf =
        Shelf(
            name = "inbox",
            notes = emptyList(),
            weight = 0.0,
            heights = emptyList(),
            rows = emptyList(),
            slots = emptyList(),
        )

    private val noteJson = OneRPCJson.encodeToString(serializer<Note>(), note("n1"))

    /** The answer of a listShelves whose one shelf holds these notes. */
    private fun answerHolding(notes: String): String =
        OneRPCJson.encodeToString(
                serializer<ListShelves.Output>(),
                ListShelves.Output(listOf(shelf), "shelves", Extra, markers = emptyList()),
            )
            .replace(""""notes":[]""", """"notes":$notes""")

    /**
     * An app that sends from a thread of its own, with no coroutine library, has the answer in
     * place.
     */
    @Test
    fun aCallWhoseSendDoesNotSuspendHasRunWholeOnItsCallersThreadWhenItsStartReturns() {
        val threads = mutableListOf<Thread>()
        val answers =
            listOf(
                200 to "{}",
                200 to "",
                409 to """{"code":"c","message":"m"}""",
                502 to "no JSON",
            )
        for ((status, body) in answers) {
            val transport = Transport {
                threads += Thread.currentThread()
                OneRPCResponse(status, body)
            }
            var ended = false
            val call: suspend () -> Unit = { transport.ping() }
            call.startCoroutine(
                Continuation(EmptyCoroutineContext) {
                    threads += Thread.currentThread()
                    ended = true
                },
            )
            assertTrue("$status $body has not ended", ended)
        }
        assertEquals(List(2 * answers.size) { Thread.currentThread() }, threads)
    }

    @Test
    fun aPostIsSentAsItsInputsJsonToItsMethodsPathAndItsOutputIsRead() {
        val input = PutNote.Input(note = note("n1"), shelf = "inbox")
        val output = result {
            transport(
                    200,
                    OneRPCJson.encodeToString(
                        serializer<PutNote.Output>(),
                        PutNote.Output(shelf = shelf),
                    ),
                )
                .putNote(input)
        }
        assertEquals(PutNote.Output(shelf = shelf), output)
        assertEquals(1, sent.size)
        assertEquals(OneRPCVerb.POST, sent[0].verb)
        assertEquals("PutNote", sent[0].name)
        assertEquals("v1/PutNote", sent[0].path)
        val body = checkNotNull(sent[0].body) { "the post was sent with no body" }
        assertEquals(input, OneRPCJson.decodeFromString(serializer<PutNote.Input>(), body))
        sent.clear()
        val draft = PutDraft.Input(note = note("n1"), weight = 2.0)
        val answer = PutDraft.Output(shelf = shelf)
        val answerJson = OneRPCJson.encodeToString(serializer<PutDraft.Output>(), answer)
        assertEquals(answer, result { transport(200, answerJson).putDraft(draft) })
        val draftJson = OneRPCJson.encodeToString(serializer<PutDraft.Input>(), draft)
        assertEquals(listOf(OneRPCRequest(OneRPCVerb.POST, "PutDraft", draftJson)), sent)
    }

    @Test
    fun aGetIsSentToItsMethodsPathWithNoBody() {
        val output = result { transport(200, answerHolding("[]")).listShelves() }
        assertEquals("shelves", output.urlPath)
        assertEquals(listOf(OneRPCRequest(OneRPCVerb.GET, "ListShelves", null)), sent)
        assertEquals(listOf("v1/ListShelves"), sent.map { it.path })
        sent.clear()
        result { transport(200, "{}").wake() }
        assertEquals(listOf(OneRPCRequest(OneRPCVerb.GET, "Wake", null)), sent)
    }

    @Test
    fun anAnswerOfAnotherStatusThan200IsThrownWithItsStatusAndTheErrorBody() {
        for (status in listOf(404, 204)) {
            val thrown =
                assertThrows(OneRPCRefused::class.java) {
                    result {
                        transport(status, """{"code":"912345678","message":"","retryAfter":0}""")
                            .listShelves()
                    }
                }
            assertEquals("ListShelves", thrown.method)
            assertEquals(status, thrown.status)
            assertEquals(
                ErrorBody(code = "912345678", message = "", retryAfter = 0.0),
                thrown.error,
            )
            assertEquals("ListShelves was answered $status", thrown.message)
            assertFalse(printed(thrown), printed(thrown).contains("912345678"))
        }
    }

    /** A proxy's 401 does not sign the user out, nor is its 200 an answer. */
    @Test
    fun aJsonObjectWithoutAFieldThatIsNotOptionalIsThrownAsUnreadable() {
        val answers =
            listOf(
                OneRPCResponse(401, "{}") to misfit("code", "missing"),
                OneRPCResponse(502, """{"message":"bad gateway"}""") to misfit("code", "missing"),
                OneRPCResponse(401, """{"code":null}""") to
                    misfit("code", "expected a string, found null"),
                OneRPCResponse(200, "{}") to misfit("shelves", "missing"),
                OneRPCResponse(200, """{"message":"sign in"}""") to misfit("shelves", "missing"),
                OneRPCResponse(200, answerHolding("""[$noteJson,{"origin":{}}]""")) to
                    misfit("shelves[0].notes[1].origin.app", "missing"),
            )
        for ((answer, why) in answers) {
            val thrown =
                assertThrows(answer.body, OneRPCUnreadableAnswer::class.java) {
                    result { transport(answer.status, answer.body).listShelves() }
                }
            assertEquals(answer, thrown.response)
            assertEquals(why, thrown.why)
        }
    }

    @Test
    fun anotherStatusWhoseBodyIsNoJsonObjectIsThrownAsUnreadableWithTheAnswer() {
        val bodies =
            mapOf(
                "a proxy's page" to "not JSON of what goes there",
                "" to "empty, where a JSON object goes",
                "[]" to "expected an object, found an array",
                "7" to "expected an object, found a number",
                "null" to "expected an object, found null",
                "\"gone\"" to "expected an object, found a string",
            )
        for ((body, problem) in bodies) {
            val thrown =
                assertThrows(OneRPCUnreadableAnswer::class.java) {
                    result { transport(502, body).listShelves() }
                }
            assertEquals("ListShelves", thrown.method)
            assertEquals(OneRPCResponse(502, body), thrown.response)
            assertEquals(misfit(null, problem), thrown.why)
        }
    }

    @Test
    fun aNullWhereATimeGoesIsToldAsFoundNull() {
        val thrown =
            assertThrows(OneRPCUnreadableAnswer::class.java) {
                result { transport(200, """{"name":"ann","since":null}""").whoAmI() }
            }
        val problem =
            "expected a time as the milliseconds since 1970, in the years -9999 to 9999, found null"
        assertEquals(misfit("since", problem), thrown.why)
    }

    @Test
    fun a200WithNoTimeWhereATimeGoesIsThrownAsUnreadableWithItsPlaceAndQuotesNothingOfIt() {
        val times =
            mapOf(
                "\"912345678\"" to "a string",
                "912345678.5" to "another number",
                "91234567800000000000" to "another number",
                "{\"a\":912345678}" to "an object",
                "[912345678]" to "an array",
                "true" to "true or false",
            )
        for ((time, found) in times) {
            val answer = """{"shelves":[{"opened":$time}]}"""
            val thrown =
                assertThrows(answer, OneRPCUnreadableAnswer::class.java) {
                    result { transport(200, answer).listShelves() }
                }
            assertEquals(OneRPCResponse(200, answer), thrown.response)
            assertEquals("shelves[0].opened", thrown.why.place)
            assertEquals(
                "ListShelves's answer of status 200 is not read: the body: shelves[0].opened: " +
                    "expected a time as the milliseconds since 1970, in the years -9999 to 9999, " +
                    "found $found",
                thrown.message,
            )
            assertFalse(printed(thrown), printed(thrown).contains("912345678"))
        }
    }

    /** A token or a phone in a body is not in what an app or its crash reporter logs. */
    private fun printed(thrown: OneRPCCallException) = thrown.stackTraceToString()

    /**
     * How a log has it, by itself, at the head of its trace and as the cause of another. R8 renames
     * the class in a minified app, and leaves a name that is written out.
     */
    private fun inLogs(thrown: Exception): List<String> {
        val holder = IllegalStateException("the notes are not shown", thrown)
        val causes = holder.stackTraceToString().lines().filter { it.startsWith("Caused by: ") }
        return listOf("$thrown", thrown.stackTraceToString().lines().first()) + causes
    }

    @Test
    fun anUnwritableInputIsPrintedWithItsNameWrittenOut() {
        val printed =
            "OneRPCUnwritableInput: PutNote's input is not written as JSON: the body: due: missing"
        val thrown = OneRPCUnwritableInput("PutNote", misfit("due", "missing"))
        assertEquals(listOf(printed, printed, "Caused by: $printed"), inLogs(thrown))
    }

    @Test
    fun aRefusalIsPrintedWithItsNameWrittenOut() {
        val body = ErrorBody(code = "taken", message = "", retryAfter = 0.0)
        val printed = "OneRPCRefused: PutNote was answered 409"
        val thrown = OneRPCRefused("PutNote", 409, body)
        assertEquals(listOf(printed, printed, "Caused by: $printed"), inLogs(thrown))
    }

    @Test
    fun anUnreadableAnswerIsPrintedWithItsNameWrittenOut() {
        val printed =
            "OneRPCUnreadableAnswer: PutNote's answer of status 502 is not read: the body: code: missing"
        val thrown =
            OneRPCUnreadableAnswer("PutNote", OneRPCResponse(502, "{}"), misfit("code", "missing"))
        assertEquals(listOf(printed, printed, "Caused by: $printed"), inLogs(thrown))
    }

    @Test
    fun anUnreadableJsonIsPrintedWithItsNameWrittenOut() {
        val why = OneRPCMisfit(null, "not JSON: it ends too early", "the file catalog.json")
        val printed = "OneRPCUnreadableJson: the file catalog.json: not JSON: it ends too early"
        val thrown = OneRPCUnreadableJson(why)
        assertEquals(listOf(printed, printed, "Caused by: $printed"), inLogs(thrown))
    }

    @Test
    fun a200WhoseBodyIsNotTheOutputIsThrownWithItsPlaceAndQuotesNothingOfIt() {
        val bodies =
            listOf(
                "912345678, a proxy's page" to null,
                """["912345678"]""" to null,
                """{"url_path":"912345678",""" to null,
                """{"shelves":[{"weight":"at path: ${'$'}912345678\nJSON input:"}]}""" to
                    "shelves[0].weight",
                """{"shelves":[{"weight":"912345678\nJSON input:"}]}""" to "shelves[0].weight",
                """{"shelves":[{"weight":"912345678" 912345678}]}""" to "shelves[0].weight",
                """{"shelves":[{"weight":"912345678"{912345678}]}""" to "shelves[0].weight",
                """{"shelves":[{"heights":[1,"912345678"]}]}""" to "shelves[0].heights[1]",
                """{"url_path":{"912345678":1}}""" to "url_path",
                """{"shelves":[{"attachment":{"912345678":{"url":"912345678"}}}]}""" to
                    "shelves[0].attachment",
                """{"shelves":[{"attachment":{}}]}""" to "shelves[0].attachment",
                """{"shelves":[{"attachment":{"link":{"url":912345678}}}]}""" to
                    "shelves[0].attachment.link.url",
                """{"shelves":[{"attachment":{"link":{}}}]}""" to "shelves[0].attachment.link.url",
                """{"shelves":[{"attachment":{"link":{"url":"912345678"},"photo":912345678}}]}""" to
                    "shelves[0].attachment",
                """{"shelves":[{"weight":"NT 912345678"}]}""" to "shelves[0].weight",
                """{"shelves":[{"notes":[{"words":"NT 912345678"}]}]}""" to
                    "shelves[0].notes[0].words",
                """{"shelves":[{"notes":[{"pinned":"912345678"}]}]}""" to
                    "shelves[0].notes[0].pinned",
            )
        for ((body, place) in bodies) {
            val thrown =
                assertThrows(body, OneRPCUnreadableAnswer::class.java) {
                    result { transport(200, body).listShelves() }
                }
            assertEquals("ListShelves", thrown.method)
            assertEquals(OneRPCResponse(200, body), thrown.response)
            assertEquals(place, thrown.why.place)
            assertEquals(
                "ListShelves's answer of status 200 is not read: ${thrown.why}",
                thrown.message,
            )
            assertFalse(printed(thrown), printed(thrown).contains("912345678"))
        }
    }

    @Test
    fun aFieldIsToldByItsWholePathWhereAnotherFieldsJsonNameIsTheStartOfThatPath() {
        val places =
            mapOf(
                """{"shelf":{"notes":[{"id":1}]}}""" to "shelf.notes[0].id",
                """{"shelf":{"notes":[{}]}}""" to "shelf.notes[0].id",
                """{"shelf.notes":"one"}""" to "shelf.notes",
            )
        for ((body, place) in places) {
            val thrown =
                assertThrows(body, OneRPCUnreadableAnswer::class.java) {
                    result {
                        transport(200, body).putNote(PutNote.Input(note = note("n1"), shelf = ""))
                    }
                }
            assertEquals(body, place, thrown.why.place)
        }
    }

    /** PutNote's answer has a field shelf.notes, a number, beside notes in shelf, a list. */
    @Test
    fun ofTwoFieldsOfOnePathTheOneWhoseValueWasRefusedIsTold() {
        val list = misfit("shelf.notes", "expected an array, found a string")
        val number = "expected a whole number from -2^63 to 2^63 - 1, found a string"
        val whys =
            mapOf(
                // what a server sends that writes no key for an absent value
                """{"shelf":{"name":"s","notes":"912345678"}}""" to list,
                """{"shelf.notes":null,"shelf":{"name":"s","notes":"912345678"}}""" to list,
                """{"shelf.notes":1,"shelf":{"name":"s","notes":"912345678"}}""" to list,
                // the list is refused before the number is read, which the runtime would refuse
                """{"shelf":{"name":"s","notes":"912345678"},"shelf.notes":"one"}""" to list,
                """{"shelf.notes":"912345678","shelf":{"name":"s","notes":[]}}""" to
                    misfit("shelf.notes", number),
            )
        for ((body, why) in whys) {
            val thrown =
                assertThrows(body, OneRPCUnreadableAnswer::class.java) {
                    result {
                        transport(200, body).putNote(PutNote.Input(note = note("n1"), shelf = ""))
                    }
                }
            assertEquals(body, why, thrown.why)
        }
    }

    /**
     * A class the app wrote itself, each of whose first two fields has the path of one in shelf.
     */
    @Serializable
    private data class Sign(
        @SerialName("shelf.title") val title: String? = null,
        @SerialName("shelf.gain") val gain: Gain? = null,
        val shelf: Shelf = Shelf(),
    ) {
        @Serializable
        data class Shelf(
            val title: List<String> = emptyList(),
            val gain: List<String> = emptyList(),
        )
    }

    @Test
    fun ofTwoFieldsOfOnePathANullThatMayStandAtTheFirstIsNotToldAsTheRefusedValue() {
        val found = "expected an array, found a number"
        val whys =
            mapOf(
                """{"shelf.title":null,"shelf":{"title":912345678}}""" to
                    misfit("shelf.title", found),
                """{"shelf.gain":null,"shelf":{"gain":912345678}}""" to misfit("shelf.gain", found),
            )
        for ((text, why) in whys) {
            assertEquals(text, why, whyUnread(text, serializer<Sign>()))
        }
    }

    /** The library's error does not say which of the two it refused. */
    @Test
    fun ofTwoFieldsOfOnePathTheFirstDeclaredIsToldWhereBothValuesAreOfAnotherKind() {
        val text = """{"shelf":{"title":true},"shelf.title":912345678}"""
        assertEquals(
            misfit("shelf.title", "expected a string, found a number"),
            whyUnread(text, serializer<Sign>()),
        )
    }

    /** Whose fields that have one path are numbers, the one in shelf declared last and first. */
    @Serializable
    private data class Label(
        @SerialName("shelf.size") val size: Long = 0,
        val shelf: Shelf = Shelf(),
    ) {
        @Serializable data class Shelf(val size: Byte = 0)
    }

    @Serializable
    private data class LabelOfAShelf(
        val shelf: Label.Shelf = Label.Shelf(),
        @SerialName("shelf.size") val size: Long = 0,
    )

    /**
     * A bound of oneRPCRead, which the comment of OneRPCPath.starts tells: the library reads the
     * number in quotes, and refuses the other.
     */
    @Test
    fun aNumberInQuotesIsToldInPlaceOfANumberTooLargeAtAnotherFieldOfItsPath() {
        val text = """{"shelf.size":"5","shelf":{"size":912345678}}"""
        val why = misfit("shelf.size", "expected a number, found a string")
        assertEquals(why, whyUnread(text, serializer<Label>()))
        assertEquals(why, whyUnread(text, serializer<LabelOfAShelf>()))
        // with none in quotes, no kind is another than goes there
        assertEquals(
            misfit("shelf.size", "a value the field cannot hold"),
            whyUnread(text.replace("\"5\"", "5"), serializer<Label>()),
        )
    }

    /**
     * What goes there and the kind of what was found are both said, and the value never: it may be
     * a token. An app reads JSON of its own with OneRPCJson, from a text or from a JsonElement.
     */
    @Test
    fun aRefusedNumberTimeOrBooleanIsToldWithWhatGoesThereTheKindFoundAndItsPath() {
        val kinds =
            mapOf(
                "\"912345678\"" to "a string",
                "null" to "null",
                "{\"912345678\":1}" to "an object",
                "[912345678]" to "an array",
            )
        val fraction = mapOf("912345678.5" to "another number")
        val tooLarge = mapOf("91234567800000000000" to "another number")
        val outOfADouble = mapOf("912345678e400" to "another number")
        val flag = mapOf("true" to "true or false")
        val whole = "a whole number from -2^63 to 2^63 - 1"
        val time = "a time as the milliseconds since 1970, in the years -9999 to 9999"
        val fields =
            listOf(
                Refused(serializer<Photo>(), "width", whole, kinds + flag + fraction + tooLarge),
                Refused(
                    serializer<Album>(),
                    "rating",
                    "a number a Double holds",
                    kinds + flag + outOfADouble,
                ),
                Refused(
                    serializer<Album>(),
                    "isReissue",
                    "true or false",
                    kinds + ("912345678" to "a number"),
                ),
                Refused(serializer<Catalog>(), "updated", time, kinds + flag + fraction + tooLarge),
            )
        for ((type, field, wanted, values) in fields) {
            for ((value, found) in values) {
                val json = """{"$field":$value}"""
                val told = "expected $wanted, found $found at path: $.$field"
                val fromText =
                    assertThrows(json, SerializationException::class.java) {
                        OneRPCJson.decodeFromString(type, json)
                    }
                val element = OneRPCJson.parseToJsonElement(json)
                val fromElement =
                    assertThrows(json, SerializationException::class.java) {
                        OneRPCJson.decodeFromJsonElement(type, element)
                    }
                assertEquals(json, told, fromText.message)
                assertEquals(json, told, fromElement.message)
            }
        }
    }

    private data class Refused(
        val type: KSerializer<*>,
        val field: String,
        val wanted: String,
        val found: Map<String, String>,
    )

    /** What goes there and the kind of what was found are both said, and the value never. */
    @Test
    fun anAnswersWhySaysWhatGoesThereAndTheKindFoundInItsPlace() {
        val kinds =
            mapOf(
                "\"912345678\"" to "a string",
                "912345678" to "a number",
                "true" to "true or false",
                "null" to "null",
                "{\"912345678\":1}" to "an object",
                "[912345678]" to "an array",
                "bad912345678" to "something that is no JSON",
            )
        val time = "a time as the milliseconds since 1970, in the years -9999 to 9999"
        val shelf =
            mapOf(
                "name" to "a string",
                "weight" to "a number a Double holds",
                "notes" to "an array",
                "opened" to time,
                "attachment" to "an object",
            )
        val note =
            mapOf(
                "words" to "a whole number from -2^63 to 2^63 - 1",
                "pinned" to "true or false",
                "origin" to "an object",
            )
        val optional = setOf("opened", "attachment", "origin")
        fun told(field: String, wanted: String) = kinds.filter { (value, found) ->
            val isNumber = found == "a number" && ("number" in wanted || "a time" in wanted)
            found != wanted && !isNumber && !(value == "null" && field in optional)
        }
        val whys =
            mutableMapOf(
                """{"notes":[{"words":912345678.5}]}""" to
                    "notes[0].words: expected a whole number from -2^63 to 2^63 - 1, found another number",
                """{"notes":[912345678]}""" to "notes[0]: expected an object, found a number",
                """{"notes":[{"origin":{"app":912345678}}]}""" to
                    "notes[0].origin.app: expected a string, found a number",
            )
        for ((field, wanted) in shelf) {
            for ((value, found) in told(field, wanted)) {
                whys["""{"$field":$value}"""] = "$field: expected $wanted, found $found"
            }
        }
        for ((field, wanted) in note) {
            for ((value, found) in told(field, wanted)) {
                whys["""{"notes":[{"$field":$value}]}"""] =
                    "notes[0].$field: expected $wanted, found $found"
            }
        }
        for ((text, why) in whys) {
            val thrown = refusalOfAnAnswer(text)
            assertEquals(text, "the body: shelves[0].$why", "${thrown.why}")
            assertFalse(printed(thrown), printed(thrown).contains("912345678"))
        }
    }

    @Test
    fun anEnumOfStructsWithNotOneCaseIsToldWithTheKeysOfItsCases() {
        val wanted =
            "attachment: expected an object with one of the keys (link, photo, shelves, in, init, " +
                "val, hashValue, serializer, descriptor, value, encode), found"
        val whys =
            mapOf(
                """{"attachment":{}}""" to "none of them",
                """{"attachment":{"912345678":{}}}""" to "none of them",
                """{"attachment":{"link":{"url":"912345678"},"photo":{"width":1}}}""" to
                    "more than one of them",
            )
        for ((shelf, found) in whys) {
            val thrown = refusalOfAnAnswer(shelf)
            assertEquals(shelf, "the body: shelves[0].$wanted $found", "${thrown.why}")
            assertFalse(printed(thrown), printed(thrown).contains("912345678"))
        }
    }

    /** What a call throws whose answer has [shelf] as its first shelf, one that is not read. */
    private fun refusalOfAnAnswer(shelf: String): OneRPCUnreadableAnswer =
        assertThrows(shelf, OneRPCUnreadableAnswer::class.java) {
            result { transport(200, """{"shelves":[$shelf]}""").listShelves() }
        }

    /** The one call reads a text of the app's own and a call's answer. */
    @Test
    fun whyATextOfTheAppsOwnIsNotReadIsWhatACallSaysOfAnAnswerOfThatText() {
        val time = "a time as the milliseconds since 1970, in the years -9999 to 9999"
        val whys =
            mapOf(
                // refused by kotlinx.serialization
                """{"url_path":{"912345678":1}}""" to
                    misfit("url_path", "expected a string, found an object"),
                """{"shelves":"912345678"}""" to
                    misfit("shelves", "expected an array, found a string"),
                """{"shelves":[["912345678"]]}""" to
                    misfit("shelves[0]", "expected an object, found an array"),
                """["912345678"]""" to misfit(null, "expected an object, found an array"),
                """{"shelves":[{"attachment":{"link":{"912345678":1}}}]}""" to
                    misfit("shelves[0].attachment.link.url", "missing"),
                "912345678, a proxy's page" to misfit(null, "not JSON of what goes there"),
                """{"url_path":"912345678",""" to misfit(null, "not JSON: it ends too early"),
                """{"url_path":"912345678","shelves":[{"weight":""" to
                    misfit(null, "not JSON: it ends too early"),
                "" to misfit(null, "empty, where a JSON object goes"),
                // refused by the runtime
                """{"shelves":[{"weight":"912345678"}]}""" to
                    misfit(
                        "shelves[0].weight",
                        "expected a number a Double holds, found a string",
                    ),
                """{"shelves":[{"opened":"912345678"}]}""" to
                    misfit("shelves[0].opened", "expected $time, found a string"),
                """{"shelves":[{"notes":[{"pinned":912345678}]}]}""" to
                    misfit(
                        "shelves[0].notes[0].pinned",
                        "expected true or false, found a number",
                    ),
            )
        for ((text, why) in whys) {
            val told = whyUnread(text, serializer<ListShelves.Output>())
            assertEquals(text, why, told)
            assertFalse("$told", "$told".contains("912345678"))
            val thrown =
                assertThrows(text, OneRPCUnreadableAnswer::class.java) {
                    result { transport(200, text).listShelves() }
                }
            assertEquals(text, thrown.why, told)
        }
    }

    /**
     * What an app is told of a text of its own that is refused, and how what is thrown is printed.
     */
    private fun whyUnread(text: String, serializer: KSerializer<*>): OneRPCMisfit {
        val thrown =
            assertThrows(text, OneRPCUnreadableJson::class.java) {
                oneRPCRead(text, serializer, "the body")
            }
        // the library's own message quotes the text, so it is no cause either
        assertEquals(text, "${thrown.why}", thrown.message)
        assertEquals(text, null, thrown.cause)
        return thrown.why
    }

    /** What a document or a file of the app's own is, only the caller knows. */
    @Test
    fun whatNoPlaceIsKnownOfIsPrintedByTheNameItsCallerGives() {
        val texts =
            mapOf(
                "[]" to "the catalog: expected an object, found an array",
                "" to "the catalog: empty, where a JSON object goes",
                "no JSON" to "the catalog: not JSON of what goes there",
                "{}" to "the catalog: updated: missing",
            )
        for ((text, printed) in texts) {
            val thrown =
                assertThrows(text, OneRPCUnreadableJson::class.java) {
                    oneRPCRead(text, serializer<Catalog>(), "the catalog")
                }
            assertEquals(printed, thrown.message)
            assertEquals("the catalog", thrown.why.nameOfTheWhole)
        }
    }

    private enum class Theme {
        DARK,
        LIGHT,
    }

    @JvmInline @Serializable private value class Gain(val level: ULong)

    @JvmInline @Serializable private value class Room(val size: Size)

    @Serializable private data class Size(val seats: Int)

    @Serializable
    private sealed interface Sound {
        @Serializable
        @SerialName("tone")
        data class Tone(val pitch: Double, val length: Int = 0) : Sound
    }

    /** A class the app wrote itself: the library reads its number and boolean, not the runtime. */
    @Serializable
    private data class Settings(
        val volume: Byte = 0,
        val muted: Boolean = false,
        val title: String = "",
        val theme: Theme = Theme.DARK,
        val mark: Char = ' ',
        val gain: Gain = Gain(0u),
        val room: Room = Room(Size(seats = 0)),
        val plays: Map<String, Long> = emptyMap(),
        val sound: Sound? = null,
        val pitch: String = "",
    )

    /** Swift tells the first with the range of its type, and the next three in the same words. */
    @Test
    fun ofAClassTheAppWroteWhatGoesThereAndTheKindFoundAreToldWithNoRange() {
        val aNumber = "expected a number, found a string"
        val whys =
            mapOf(
                """{"volume":"912345678"}""" to misfit("volume", aNumber),
                """{"volume":1,"muted":"912345678"}""" to
                    misfit("muted", "expected true or false, found a string"),
                """{"title":[912345678]}""" to misfit("title", "expected a string, found an array"),
                """{"theme":912345678}""" to misfit("theme", "expected a string, found a number"),
                """{"mark":912345678}""" to misfit("mark", "expected a string, found a number"),
                // a value class is written as what it holds
                """{"gain":"loud"}""" to misfit("gain", aNumber),
                """{"room":{"seats":"many"}}""" to misfit("room.seats", aNumber),
                """{"plays":912345678}""" to misfit("plays", "expected an object, found a number"),
            )
        for ((text, why) in whys) {
            assertEquals(text, why, whyUnread(text, serializer<Settings>()))
        }
    }

    /**
     * README.md says each of these. The library writes the path of a value an enum class does not
     * know in another way, and the path of what stands in a sealed class begins there where the
     * class's type is not its first key.
     */
    @Test
    fun aTextThatIsJsonIsNeverToldAsNoneWhereNoMoreIsKnownOfTheValueRefused() {
        val places =
            mapOf(
                """{"volume":912345678}""" to "volume",
                """{"volume":1.5}""" to "volume",
                """{"mark":"912345678"}""" to "mark",
                """{"plays":{"912345678":"many"}}""" to "plays",
                """{"sound":912345678}""" to "sound",
                """{"sound":{"type":"tone","pitch":"high"}}""" to "sound",
                """{"theme":"912345678"}""" to null,
                """{"sound":{"length":"long","type":"tone","pitch":1}}""" to null,
                """{"sound":{"pitch":"high","type":"tone"}}""" to "pitch",
            )
        for ((text, place) in places) {
            val why = misfit(place, "a value the field cannot hold")
            assertEquals(text, why, whyUnread(text, serializer<Settings>()))
        }
        // the library's own reader of such a number runs past the end of the string
        val pastTheEnd = """{"sound":{"length":"\"1","type":"tone","pitch":1}}"""
        val type = "StringIndexOutOfBoundsException"
        assertEquals(
            misfit(
                null,
                "not read, by an error of type $type, not printed as it may quote a value",
            ),
            whyUnread(pastTheEnd, serializer<Settings>()),
        )
    }

    /**
     * README.md says it: the library's path of the refused pitch begins in the sealed class, and is
     * that of the field beside it, which is told.
     */
    @Test
    fun ofASealedClassWhoseTypeIsNotItsFirstKeyTheKindToldIsOfAFieldOfTheSameNameOutsideIt() {
        val text = """{"sound":{"pitch":"high","type":"tone"},"pitch":912345678}"""
        assertEquals(
            misfit("pitch", "expected a string, found a number"),
            whyUnread(text, serializer<Settings>()),
        )
    }

    /** README.md says both. */
    @Test
    fun aTextTheLibraryCannotReadIsToldAsNoJsonAndAWordWithNoQuotesAsAValue() {
        val whys =
            mapOf(
                """{"mark":"ab",}""" to misfit("mark", "not JSON of what goes there"),
                """{"title":tru}""" to
                    misfit("title", "expected a string, found something that is no JSON"),
                // where no kind is told
                """{"sound":tru}""" to misfit("sound", "a value the field cannot hold"),
                """{"plays":{"a":tru}}""" to misfit("plays", "a value the field cannot hold"),
            )
        for ((text, why) in whys) {
            assertEquals(text, why, whyUnread(text, serializer<Settings>()))
        }
    }

    /**
     * The first value is the one refused, and the last is the one the function finds there. The
     * runtime's own refusal says what it found, and the library's does not.
     */
    @Test
    fun ofAKeyWrittenTwiceWhoseLastValueMayStandThereTheRuntimesRefusalTellsTheKindAndTheLibrarysNone() {
        val whys =
            mapOf(
                """{"notes":[{"title":912345678,"title":null}]}""" to
                    "notes[0].title: a value the field cannot hold",
                """{"name":912345678,"name":"inbox"}""" to "name: a value the field cannot hold",
                """{"attachment":912345678,"attachment":null}""" to
                    "attachment: a value the field cannot hold",
                """{"notes":[{"id":912345678}],"notes":[]}""" to
                    "notes[0].id: a value the field cannot hold",
                """{"weight":"912345678","weight":1.5}""" to
                    "weight: expected a number a Double holds, found a string",
            )
        for ((shelf, why) in whys) {
            val thrown = refusalOfAnAnswer(shelf)
            assertEquals(shelf, "the body: shelves[0].$why", "${thrown.why}")
            assertFalse(printed(thrown), printed(thrown).contains("912345678"))
        }
    }

    /**
     * The kind told is never one that was not refused: of the last value of a key, of one below a
     * key written twice, or of the other of two fields of one path.
     */
    @Test
    fun ofAKeyWrittenTwiceNoKindIsToldThatWasNotRefused() {
        val shelves =
            mapOf(
                """{"name":912345678,"name":true}""" to "name",
                """{"name":912345678,"name":[1]}""" to "name",
                """{"name":912345678,"n\u0061me":true}""" to "name",
                """{"notes":[{"id":912345678}],"notes":[{"id":true}]}""" to "notes[0].id",
                """{"notes":[{"id":912345678,"id":true}]}""" to "notes[0].id",
                """{"attachment":null,"attachment":{"link":{"url":912345678}}}""" to
                    "attachment.link.url",
            )
        for ((shelf, place) in shelves) {
            val thrown = refusalOfAnAnswer(shelf)
            assertEquals(
                shelf,
                "the body: shelves[0].$place: a value the field cannot hold",
                "${thrown.why}",
            )
            assertFalse(printed(thrown), printed(thrown).contains("912345678"))
        }
        val signs =
            listOf(
                """{"shelf.title":5,"shelf.title":"a","shelf":{"title":true}}""",
                """{"shelf":{"title":5},"shelf":{},"shelf.title":true}""",
            )
        for (text in signs) {
            val why = misfit("shelf.title", "a value the field cannot hold")
            assertEquals(text, why, whyUnread(text, serializer<Sign>()))
        }
        assertEquals(
            misfit("title", "a value the field cannot hold"),
            whyUnread("""{"name":5,"title":true}""", serializer<Renamed>()),
        )
    }

    /** Nor does a field of the same path hide it, whose way the text does not have. */
    @Test
    fun ofAKeyWrittenOnceTheKindIsToldWhateverIsWrittenTwiceBesideIt() {
        val thrown =
            refusalOfAnAnswer(
                """{"weight":1.5,"weight":2.5,"notes":[{"title":"a","title":"b","id":912345678}]}""",
            )
        assertEquals(
            "the body: shelves[0].notes[0].id: expected a string, found a number",
            "${thrown.why}",
        )
        assertFalse(printed(thrown), printed(thrown).contains("912345678"))
        val text = """{"shelf.title":5,"shelf":null}"""
        assertEquals(
            misfit("shelf.title", "expected a string, found a number"),
            whyUnread(text, serializer<Sign>()),
        )
    }

    /** A field with an older name that the library reads as the same key. */
    @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
    @Serializable
    private data class Renamed(
        @kotlinx.serialization.json.JsonNames("name") val title: String = "",
    )

    @Serializable private data class Track(val title: String)

    @Serializable
    private data class Library(
        val tracks: Map<String, Track> = emptyMap(),
        val name: String = "",
    )

    /** The library's path goes on in the Map, and a Map has no field of the missing key's name. */
    @Test
    fun aKeyMissingInsideAMapIsToldAtTheFieldThatHoldsTheMap() {
        val problem = "a value the field cannot hold"
        assertEquals(
            misfit("tracks", problem),
            whyUnread("""{"tracks":{"x":{}}}""", serializer<Library>()),
        )
        assertEquals(
            misfit(null, problem),
            whyUnread("""{"x":{}}""", serializer<Map<String, Track>>()),
        )
        // the refused key is in the first Map, and what the last is was not refused
        assertEquals(
            misfit("tracks", problem),
            whyUnread("""{"tracks":{"x":{}},"tracks":5}""", serializer<Library>()),
        )
    }

    @Serializable private data class Folder(val notes: Map<String, Note> = emptyMap())

    /** README.md says it. */
    @Test
    fun ofANumberABooleanAndATimeOfASchemasTypeInAMapTheKindFoundIsToldAtTheFieldThatHoldsTheMap() {
        val problems =
            mapOf(
                """"words":"912345678"""" to
                    "expected a whole number from -2^63 to 2^63 - 1, found a string",
                """"words":912345678.5""" to
                    "expected a whole number from -2^63 to 2^63 - 1, found another number",
                """"pinned":912345678""" to "expected true or false, found a number",
                """"due":"912345678"""" to
                    "expected a time as the milliseconds since 1970, in the years -9999 to 9999, " +
                        "found a string",
            )
        for ((field, problem) in problems) {
            val text = """{"notes":{"n1":{$field}}}"""
            assertEquals(text, misfit("notes", problem), whyUnread(text, serializer<Folder>()))
        }
    }

    /**
     * A bound of oneRPCRead, which its comment tells: such a key in a Map<String, …> can name the
     * place alone, where what is refused is no enum class's constant.
     */
    @Test
    fun aStringKeyOfAMapWrittenAsTheLibrarysPathNamesNoKindAndNoMissingKey() {
        for (end in listOf("[", """\n""", """\nJSON input:""")) {
            for (value in listOf("5", "{}")) {
                val text = """{"tracks":{"x at path: $.name$end":$value},"name":7}"""
                val why = misfit("name", "a value the field cannot hold")
                assertEquals(text, why, whyUnread(text, serializer<Library>()))
            }
        }
        // nor is told what the generated file itself refuses a value with
        for (end in listOf("[", """\n""", """\nJSON input:""")) {
            val text = """{"times":{"x at path: $.name$end":{"at":"many"}},"name":7}"""
            val why = misfit("name", "a value the field cannot hold")
            assertEquals(text, why, whyUnread(text, serializer<Diary>()))
        }
        // a value that holds the start of a path takes nothing from what is told of it, but where
        // a [' after it makes it look like a key
        for ((value, problem) in
            listOf(
                "at path: $" to "expected a number, found a string",
                "at path: $['" to "a value the field cannot hold",
            )) {
            val text = """{"rate":"$value"}"""
            assertEquals(text, misfit("rate", problem), whyUnread(text, serializer<Prices>()))
        }
    }

    /**
     * Lists an app reads by hand, whose descriptors have one element: the library's own have any.
     */
    private class ByHand<T>(private val item: KSerializer<T>) : KSerializer<List<T>> {
        @OptIn(
            kotlinx.serialization.InternalSerializationApi::class,
            kotlinx.serialization.ExperimentalSerializationApi::class,
        )
        override val descriptor =
            kotlinx.serialization.descriptors.buildSerialDescriptor(
                "ByHand",
                kotlinx.serialization.descriptors.StructureKind.LIST,
            ) {
                element("item", item.descriptor)
            }

        override fun serialize(encoder: Encoder, value: List<T>) = error("not written")

        override fun deserialize(decoder: Decoder): List<T> =
            decoder.decodeStructure(descriptor) {
                val read = mutableListOf<T>()
                while (true) {
                    val index = decodeElementIndex(descriptor)
                    if (index == CompositeDecoder.DECODE_DONE) break
                    read += decodeSerializableElement(descriptor, index, item)
                }
                read
            }
    }

    @Test
    fun anItemOfAListTheAppReadsByHandIsToldAsAnyListsIs() {
        val texts = ByHand(serializer<String>())
        assertEquals(
            misfit("[1]", "expected a string, found a number"),
            whyUnread("""["a",5]""", texts),
        )
        val sizes = ByHand(serializer<StoredFolder>())
        val whys =
            mapOf(
                """[{"name":"a"},{"name":"b","color":5}]""" to "expected a string, found a number",
                """[{"name":"a"},{"color":"red"}]""" to "missing",
                """[{"name":"a"},{"name":"b","color":5,"color":true}]""" to
                    "a value the field cannot hold",
            )
        for ((text, problem) in whys) {
            val place = if (problem == "missing") "[1].name" else "[1].color"
            assertEquals(text, misfit(place, problem), whyUnread(text, sizes))
        }
    }

    @Serializable
    private sealed interface Shape {
        @Serializable
        @SerialName("bars")
        data class Bars(val values: List<Int>, val typeface: String = "") : Shape

        @Serializable @SerialName("track") data class Tracked(val track: Track) : Shape
    }

    @Serializable private data class Drawing(val shape: Shape)

    /** The library names a sealed class's elements type and value. */
    @Test
    fun aFieldInsideASealedClassIsToldAtTheFieldThatHoldsItThoughItsNameBeginsWithTypeOrValue() {
        val why = misfit("shape", "a value the field cannot hold")
        for (shape in
            listOf(
                """{"type":"bars","values":"many"}""",
                """{"type":"bars","values":["many"]}""",
                """{"type":"bars","typeface":5,"values":[]}""",
                """{"type":"track","track":{}}""",
            )) {
            val text = """{"shape":$shape}"""
            assertEquals(text, why, whyUnread(text, serializer<Drawing>()))
        }
        assertEquals(
            misfit("shape.values", "missing"),
            whyUnread("""{"shape":{"type":"bars"}}""", serializer<Drawing>()),
        )
    }

    /**
     * Whose classes have a field of the name that the library gives an element of the interface.
     */
    @Serializable
    private sealed interface Widget {
        @Serializable @SerialName("box") data class Box(val value: Crate) : Widget

        @Serializable @SerialName("dial") data class Dial(val value: Int) : Widget

        @Serializable @SerialName("disc") data class Disc(val value: Album) : Widget
    }

    @Serializable private data class Crate(val box: String)

    @Serializable private data class Panel(val widget: Widget)

    /** README.md says it. The library has the subclasses as elements of the element value. */
    @Test
    fun aFieldNamedValueOfAClassInASealedOneIsToldAtTheFieldThatHoldsTheSealedOne() {
        val why = misfit("widget", "a value the field cannot hold")
        for (widget in
            listOf(
                """{"type":"box","value":{"box":5}}""",
                """{"type":"box","value":{}}""",
                """{"type":"box","value":5}""",
                """{"type":"dial","value":"many"}""",
                """{"type":"dial","value":{"dial":"many"}}""",
            )) {
            val text = """{"widget":$widget}"""
            assertEquals(text, why, whyUnread(text, serializer<Panel>()))
        }
        assertEquals(
            misfit("widget.value", "missing"),
            whyUnread("""{"widget":{"type":"box"}}""", serializer<Panel>()),
        )
        // the runtime's own refusal says the kind itself
        val album = """{"type":"disc","value":{"rating":"5"}}"""
        assertEquals(
            misfit("widget", "expected a number a Double holds, found a string"),
            whyUnread("""{"widget":$album}""", serializer<Panel>()),
        )
        // a text that is no JSON has no values to follow, and its path alone is
        assertEquals(
            misfit("widget", "not JSON of what goes there"),
            whyUnread("""{"widget":{"type":"box","value":{"box":5}}}]""", serializer<Panel>()),
        )
    }

    /** README.md says each of these. */
    @Test
    fun anOldShapeReadByAClassOfTheAppsOwnIsToldWithThePlaceAndTheKind() {
        val notAValueItHolds = misfit("notes[0].id", "a value the field cannot hold")
        val whys =
            mapOf(
                """{"notes":[{"id":"one","title":"a"}]}""" to
                    misfit("notes[0].id", "expected a number, found a string"),
                """{"notes":[{"title":"a"}]}""" to misfit("notes[0].id", "missing"),
                """{"notes":[{"id":1,"title":null}]}""" to
                    misfit("notes[0].title", "expected a string, found null"),
                """{"notes":[{"id":1.5,"title":"a"}]}""" to notAValueItHolds,
                // which a type of the schema reads as 5
                """{"notes":[{"id":5.0,"title":"a"}]}""" to notAValueItHolds,
                // the refused one is the first, which the last hides
                """{"notes":[{"id":"one","id":"two","title":"a"}]}""" to notAValueItHolds,
            )
        for ((text, why) in whys) {
            assertEquals(text, why, whyUnread(text, serializer<StoredNotes>()))
        }
    }

    /** README.md says each of these. */
    @Test
    fun aClassOfTheAppsOwnReadsANumberInQuotesAndSkipsAKeyItDoesNotName() {
        for (due in listOf("", ""","due":null""")) {
            for (unknown in listOf("5", """"red"""", "null", """["red"]""", """{"red":[1]}""")) {
                val text = """{"notes":[{"id":"5","title":"a","color":$unknown$due}]}"""
                val read = OneRPCJson.decodeFromString(serializer<StoredNotes>(), text)
                assertEquals(text, StoredNotes(listOf(StoredNote(id = 5, title = "a"))), read)
            }
        }
    }

    /**
     * The library's own reader of a number in quotes looks past the end of the text, with an error
     * that is no IllegalArgumentException. Where it no longer does, the first assertion of each
     * fails: it goes then, with what the comment of oneRPCRead says of that error.
     */
    @Test
    fun aTextThatEndsInsideANumberInQuotesIsToldAsEndingTooEarlyAtAClassOfTheAppsOwnAndAtASchemasType() {
        val cutOff =
            mapOf(
                """{"notes":[{"id":"1""" to serializer<StoredNotes>(),
                """{"seats":"1""" to serializer<Size>(),
            )
        for ((text, serializer) in cutOff) {
            assertThrows(text, StringIndexOutOfBoundsException::class.java) {
                OneRPCJson.decodeFromString(serializer, text)
            }
            val why = misfit(null, "not JSON: it ends too early")
            assertEquals(text, why, whyUnread(text, serializer))
        }
        assertEquals(
            misfit(null, "not JSON: it ends too early"),
            whyUnread("""{"notes":[{"length":"1""", serializer<Shelf>()),
        )
    }

    /** The first field is nullable and has no default; the second has one and is not nullable. */
    @Serializable private data class StoredFolder(val name: String?, val color: String = "red")

    @Test
    fun aNullableFieldWithNoDefaultIsRefusedWhereItsKeyIsMissingAndOneThatOnlyHasADefaultWhereItIsNull() {
        val whys =
            mapOf(
                """{"color":"blue"}""" to misfit("name", "missing"),
                """{"name":"a","color":null}""" to misfit("color", "expected a string, found null"),
            )
        for ((text, why) in whys) {
            assertEquals(text, why, whyUnread(text, serializer<StoredFolder>()))
        }
        val read = OneRPCJson.decodeFromString(serializer<StoredFolder>(), """{"name":null}""")
        assertEquals(StoredFolder(name = null), read)
    }

    @Serializable
    private data class Prices(
        val rate: Double = 0.0,
        val items: List<String> = emptyList(),
        val sold: Map<String, Long> = emptyMap(),
    )

    @Serializable
    private data class Entry(
        @Serializable(with = OneRPCTimeSerializer::class) val at: kotlin.time.Instant,
    )

    @Serializable
    private data class Diary(
        val times: Map<String, Entry> = emptyMap(),
        val name: String = "",
    )

    /**
     * A bound of oneRPCRead, which its comment tells, and nothing wanted: the library quotes the
     * value before the path, or the key in it, and what follows "JSON input:" is not looked at. Of
     * such a value a kind there is told too, though it was not refused, and of such a key where an
     * enum class's constant is refused, the key itself or a value under it.
     */
    @Test
    fun ofAClassTheAppWroteAValueOrAKeyWrittenAsTheLibrarysPathNamesThePlace() {
        val why = misfit("items[912345678]", "a value the field cannot hold")
        for (text in
            listOf(
                """{"rate":"at path: $.items[912345678]\nJSON input:","items":[]}""",
                """{"sold":{"at path: $.items[912345678]":"many"}}""",
            )) {
            assertEquals(text, why, whyUnread(text, serializer<Prices>()))
        }
        assertEquals(
            misfit("items", "expected an array, found a number"),
            whyUnread(
                """{"rate":"at path: $.items\nJSON input:","items":5}""",
                serializer<Prices>(),
            ),
        )
        // the library's own path has no colon where it refuses a constant: the 7 was not refused
        for (text in
            listOf(
                """{"names":{"at path: $.name\n":"a"},"name":7}""",
                """{"themes":{"at path: $.name\n":"GREY"},"name":7}""",
            )) {
            val notRefused = misfit("name", "expected a string, found a number")
            assertEquals(text, notRefused, whyUnread(text, serializer<Palette>()))
        }
    }

    /** An enum class's constants are the keys of one Map and the values of the other. */
    @Serializable
    private data class Palette(
        val names: Map<Theme, String> = emptyMap(),
        val themes: Map<String, Theme> = emptyMap(),
        val name: String = "",
    )

    @Test
    fun aJsonElementsPathIsTheLibrarysWhichBeginsAtTheInnermostObject() {
        val catalog = """{"albums":[{"rating":"5"}]}"""
        val thrown =
            assertThrows(IllegalArgumentException::class.java) {
                val element = OneRPCJson.parseToJsonElement(catalog)
                OneRPCJson.decodeFromJsonElement(serializer<Catalog>(), element)
            }
        val told = "expected a number a Double holds, found a string at path: $.rating"
        assertEquals(told, thrown.message)
    }

    /**
     * It ended in an IndexOutOfBoundsException, which an app that reads its own JSON does not
     * catch.
     */
    @Test
    fun aJsonElementThatIsAnEnumOfStructsWithNoCaseIsRefused() {
        val nothing = OneRPCJson.parseToJsonElement("{}")
        assertThrows(IllegalArgumentException::class.java) {
            OneRPCJson.decodeFromJsonElement(serializer<Attachment>(), nothing)
        }
    }

    /**
     * Swift says each in the same words: the same rows stand in its test
     * eachFaultOfAnInputIsToldWithItsPlaceAndTheFirstWrittenIsToldFirst, in APIClientTests.swift.
     * The place is the same too, but of a number in a `[Double]`: Foundation's encoder names the
     * list alone, heights, and Kotlin the item, heights[1].
     */
    @Test
    fun anInputJsonCannotHoldIsThrownWithItsPlaceAndNothingIsSent() {
        val noNumber = "expected a number JSON can hold, found NaN or an infinity"
        val noTime = "a time outside the years -9999 to 9999"
        val note = note("912345678")
        val endless = note.copy(due = kotlin.time.Instant.DISTANT_FUTURE)
        fun holding(shelf: Shelf) =
            PutDraft.Input(note, 1.0, Attachment.shelves(Clipping(listOf(shelf))))
        val held = "attachment.shelves.shelves[0]"
        val inputs =
            mapOf(
                PutDraft.Input(note = note, weight = Double.NaN) to misfit("weight", noNumber),
                PutDraft.Input(note = endless, weight = 1.0) to misfit("note.due", noTime),
                // the first is told, in the order that they are written
                PutDraft.Input(note = endless, weight = Double.NaN) to misfit("note.due", noTime),
                holding(shelf.copy(heights = listOf(1.0, Double.POSITIVE_INFINITY))) to
                    misfit("$held.heights[1]", noNumber),
                holding(shelf.copy(rating = -Double.NaN)) to misfit("$held.rating", noNumber),
                holding(shelf.copy(rows = listOf(emptyList(), listOf(note, endless)))) to
                    misfit("$held.rows[1][1].due", noTime),
                // each list and object before it is closed
                holding(shelf.copy(opened = kotlin.time.Instant.DISTANT_PAST)) to
                    misfit("$held.opened", noTime),
            )
        for ((input, why) in inputs) {
            val thrown =
                assertThrows(OneRPCUnwritableInput::class.java) {
                    result { transport(200, "{}").putDraft(input) }
                }
            assertEquals(why, thrown.why)
            assertEquals("PutDraft", thrown.method)
            assertEquals("PutDraft's input is not written as JSON: $why", thrown.message)
            assertFalse(printed(thrown), printed(thrown).contains("912345678"))
        }
        assertEquals(emptyList<OneRPCRequest>(), sent)
    }

    @Test
    fun aMethodWithNoInputIsPostedAnEmptyObjectAndOneWithNoOutputReturnsUnit() {
        val pinged: Unit = result { transport(200, "{}").ping() }
        val dropped: Unit = result { transport(200, "{}").dropNote(DropNote.Input(id = "n1")) }
        assertEquals(pinged, dropped)
        val output = result { transport(200, """{"name":"ann","since":1500}""").whoAmI() }
        assertEquals(
            WhoAmI.Output(name = "ann", since = Instant.fromEpochMilliseconds(1500L)),
            output,
        )
        val counted = result { transport(200, """{"count":2}""").countShelves() }
        assertEquals(CountShelves.Output(count = 2), counted)
        result { transport(200, "{}").keep() }
        result { transport(200, "{}").`is`(Is.Input(default = "d", `val` = "v", `class` = "c")) }
        assertEquals(
            listOf(
                OneRPCRequest(OneRPCVerb.POST, "Ping", "{}"),
                OneRPCRequest(OneRPCVerb.POST, "DropNote", """{"id":"n1"}"""),
                OneRPCRequest(OneRPCVerb.POST, "WhoAmI", "{}"),
                OneRPCRequest(OneRPCVerb.POST, "CountShelves", "{}"),
                OneRPCRequest(OneRPCVerb.POST, "Keep", "{}"),
                OneRPCRequest(OneRPCVerb.POST, "Is", """{"default":"d","val":"v","class":"c"}"""),
            ),
            sent,
        )
    }

    @Test
    fun aStructAndAMethodNamedAsTheVerbsAreWrittenAndRead() {
        val get = GET(path = "notes")
        val output = result {
            transport(200, """{"got":[{"path":"notes"}]}""").pOST(POST.Input(get = get))
        }
        assertEquals(POST.Output(got = listOf(get)), output)
        val body = """{"get":{"path":"notes"}}"""
        assertEquals(listOf(OneRPCRequest(OneRPCVerb.POST, "POST", body)), sent)
    }

    @Test
    fun aMethodWithNoOutputReadsAJsonObjectAndThrowsAnotherBodyAsUnreadable() {
        for (body in listOf("{}", """{"name":"ann"}""")) {
            result { transport(200, body).ping() }
        }
        for (body in listOf("[]", "7", "no JSON", "")) {
            val thrown =
                assertThrows(body, OneRPCUnreadableAnswer::class.java) {
                    result { transport(200, body).ping() }
                }
            assertEquals("Ping", thrown.method)
            assertEquals(OneRPCResponse(200, body), thrown.response)
        }
    }

    @Test
    fun whatSendThrowsIsThrownAsItIs() {
        val offline = IllegalStateException("offline")
        val thrown =
            assertThrows(IllegalStateException::class.java) {
                result { Transport { throw offline }.listShelves() }
            }
        assertEquals(offline, thrown)
    }

    @Test
    fun aRequestAndAResponsePrintTheirBodysLengthAlone() {
        assertEquals("OneRPCResponse(200, 9 characters)", "${OneRPCResponse(200, "912345678")}")
        val request = OneRPCRequest(OneRPCVerb.POST, "PutNote", "912345678")
        assertEquals("OneRPCRequest(POST v1/PutNote, 9 characters)", "$request")
    }

    // From here on is what README.md says Kotlin's decoder does apart from the others.
    @Test
    fun whatStandsUnderAnUnknownKeyIsSkippedWithNoLookAtWhetherItIsJson() {
        val body = """{"name":"ann","since":1500,"extra":{bad}}"""
        assertEquals("ann", result { transport(200, body).whoAmI() }.name)
        result { transport(200, """{"x": unquoted}""").ping() }
    }

    @Test
    fun aWordWithNoQuotesPassesForAValueUnderACaseWrittenASecondTimeAndOtherTextThatIsNoJsonIsRefused() {
        fun board(second: String) =
            """{"first":{"link":{"url":"u"},"link":$second},"all":[],"slots":[]}"""
        for (second in listOf("bad", "123abc", """{"url":[bad]}""")) {
            val read = OneRPCJson.decodeFromString(serializer<Board>(), board(second))
            assertEquals(second, Attachment.link(Link("u")), read.first)
        }
        for (second in listOf("{bad}", "[1 2]", """{"url" 1}""")) {
            assertThrows(second, IllegalArgumentException::class.java) {
                OneRPCJson.decodeFromString(serializer<Board>(), board(second))
            }
        }
    }

    /** README.md says it, and that Swift reads the key as the field's. */
    @Test
    fun aKeyThatIsCanonicallyEqualToAFieldsIsSkipped() {
        for (key in listOf("api\u212Aey", "api\\u212Aey")) {
            val read = OneRPCJson.decodeFromString(serializer<Words>(), """{"id":"a","$key":"b"}""")
            assertEquals(key, Words(id = "a"), read)
        }
    }

    @Test
    fun aControlCharacterWithNoEscapeInAStringIsReadAsItIs() {
        for (character in listOf("\n", "\t", "\u0001")) {
            val body = """{"name":"a${character}b","since":0}"""
            assertEquals("a${character}b", result { transport(200, body).whoAmI() }.name)
        }
    }

    @Test
    fun anObjectWithNoCommaBetweenTwoFieldsIsRead() {
        for (body in listOf("""{"name":"ann" "since":0}""", """{"since":0"name":"ann"}""")) {
            assertEquals(body, "ann", result { transport(200, body).whoAmI() }.name)
        }
    }

    @Test
    fun aStringWithHalfOfACharacterIsReadAsItIs() {
        val body = """{"name":"hi \uD83D","since":0}"""
        assertEquals("hi \uD83D", result { transport(200, body).whoAmI() }.name)
    }

    @Test
    fun anEnumOfStructsWithTwoCaseKeysIsToldByTheFirstsPlaceWhereThatIsNotReadEither() {
        val places =
            mapOf(
                """{"shelves":[{"attachment":{"link":null,"photo":{"width":1}}}]}""" to
                    "shelves[0].attachment.link",
                """{"shelves":[{"attachment":{"link":{"url":123},"photo":{"width":1}}}]}""" to
                    "shelves[0].attachment.link.url",
            )
        for ((body, place) in places) {
            val thrown =
                assertThrows(body, OneRPCUnreadableAnswer::class.java) {
                    result { transport(200, body).listShelves() }
                }
            assertEquals(body, place, thrown.why.place)
        }
    }

    /**
     * A Mac's usual file system holds two such files as one, and a class would be lost with no
     * word: the compiler has to tell the classes of keep's and kEEP's functions apart.
     */
    @Test
    fun noTwoClassFilesHaveNamesThatDifferInCapitalsAlone() {
        val folder = File(Note::class.java.protectionDomain.codeSource.location.toURI())
        val files = folder.walk().filter(File::isFile).map { it.relativeTo(folder).path }.toList()
        val functions = files.filter { "generatedkt\$keep\$" in it.lowercase() }
        // of keep and of kEEP, in app.api and in app.library, whose file has the same functions
        assertEquals("$functions", 4, functions.size)
        assertEquals(
            emptyList<List<String>>(),
            files.groupBy(String::lowercase).values.filter { it.size > 1 },
        )
    }
}
