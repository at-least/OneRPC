package app.api

import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.coroutines.startCoroutine
import kotlin.time.Instant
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
    }

    @Test
    fun aGetIsSentToItsMethodsPathWithNoBody() {
        val output = result { transport(200, answerHolding("[]")).listShelves() }
        assertEquals("shelves", output.urlPath)
        assertEquals(listOf(OneRPCRequest(OneRPCVerb.GET, "ListShelves", null)), sent)
        assertEquals(listOf("v1/ListShelves"), sent.map { it.path })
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
                OneRPCResponse(401, "{}") to OneRPCMisfit("code", "missing"),
                OneRPCResponse(502, """{"message":"bad gateway"}""") to
                    OneRPCMisfit("code", "missing"),
                OneRPCResponse(401, """{"code":null}""") to
                    OneRPCMisfit("code", "not JSON of what goes there"),
                OneRPCResponse(200, "{}") to OneRPCMisfit("shelves", "missing"),
                OneRPCResponse(200, """{"message":"sign in"}""") to
                    OneRPCMisfit("shelves", "missing"),
                OneRPCResponse(200, answerHolding("""[$noteJson,{"origin":{}}]""")) to
                    OneRPCMisfit("shelves[0].notes[1].origin.app", "missing"),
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
        for (body in listOf("a proxy's page", "", "[]", "7", "null", "\"gone\"")) {
            val thrown =
                assertThrows(OneRPCUnreadableAnswer::class.java) {
                    result { transport(502, body).listShelves() }
                }
            assertEquals("ListShelves", thrown.method)
            assertEquals(OneRPCResponse(502, body), thrown.response)
            val problem =
                if (body.isEmpty()) {
                    "empty, where a JSON object goes"
                } else {
                    "not JSON of what goes there"
                }
            assertEquals(OneRPCMisfit(null, problem), thrown.why)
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
        assertEquals(OneRPCMisfit("since", problem), thrown.why)
    }

    @Test
    fun a200WithNoTimeWhereATimeGoesIsThrownAsUnreadableWithItsPlaceAndQuotesNothingOfIt() {
        for (time in
            listOf(
                "\"912345678\"",
                "912345678.5",
                "91234567800000000000",
                "{\"a\":912345678}",
                "[912345678]",
                "true",
            )) {
            val answer = """{"shelves":[{"opened":$time}]}"""
            val thrown =
                assertThrows(answer, OneRPCUnreadableAnswer::class.java) {
                    result { transport(200, answer).listShelves() }
                }
            assertEquals(OneRPCResponse(200, answer), thrown.response)
            assertEquals("shelves[0].opened", thrown.why.place)
            assertEquals(
                "ListShelves's answer of status 200 is not read: shelves[0].opened: " +
                    "expected a time as the milliseconds since 1970, in the years -9999 to 9999",
                thrown.message,
            )
            assertFalse(printed(thrown), printed(thrown).contains("912345678"))
        }
    }

    /** A token or a phone in a body is not in what an app or its crash reporter logs. */
    private fun printed(thrown: OneRPCCallException) = thrown.stackTraceToString()

    @Test
    fun a200WhoseBodyIsNotTheOutputIsThrownWithItsPlaceAndQuotesNothingOfIt() {
        val bodies =
            listOf(
                "912345678, a proxy's page" to null,
                """["912345678"]""" to null,
                """{"url_path":"912345678",""" to "url_path",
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

    /** What an app reads of its own with OneRPCJson, from a text or from a JsonElement it holds. */
    @Test
    fun aNumberATimeOrABooleanThatIsRefusedIsToldWithItsPathFromATextAndFromAJsonElement() {
        val time = "expected a time as the milliseconds since 1970, in the years -9999 to 9999"
        val value = "a value the field cannot hold"
        val refused =
            listOf(
                Triple(serializer<Catalog>(), """{"updated":"1500"}""", "$time at path: $.updated"),
                Triple(
                    serializer<Catalog>(),
                    """{"updated":253402300800000}""",
                    "$time at path: $.updated",
                ),
                Triple(serializer<Photo>(), """{"width":"5"}""", "$value at path: $.width"),
                Triple(serializer<Photo>(), """{"width":1.5}""", "$value at path: $.width"),
                Triple(
                    serializer<Photo>(),
                    """{"width":null}""",
                    "$value, found null at path: $.width",
                ),
                Triple(serializer<Photo>(), """{"width":{}}""", "$value at path: $.width"),
                Triple(serializer<Album>(), """{"rating":"5"}""", "$value at path: $.rating"),
                Triple(serializer<Album>(), """{"isReissue":1}""", "$value at path: $.isReissue"),
                Triple(
                    serializer<Album>(),
                    """{"isReissue":"true"}""",
                    "$value at path: $.isReissue",
                ),
            )
        for ((type, json, told) in refused) {
            val fromText =
                assertThrows(json, IllegalArgumentException::class.java) {
                    OneRPCJson.decodeFromString(type, json)
                }
            val element = OneRPCJson.parseToJsonElement(json)
            val fromElement =
                assertThrows(json, IllegalArgumentException::class.java) {
                    OneRPCJson.decodeFromJsonElement(type, element)
                }
            assertEquals(json, told, fromText.message)
            assertEquals(json, told, fromElement.message)
        }
    }

    @Test
    fun aJsonElementsPathIsTheLibrarysWhichBeginsAtTheInnermostObject() {
        val catalog = """{"albums":[{"rating":"5"}]}"""
        val thrown =
            assertThrows(IllegalArgumentException::class.java) {
                val element = OneRPCJson.parseToJsonElement(catalog)
                OneRPCJson.decodeFromJsonElement(serializer<Catalog>(), element)
            }
        assertEquals("a value the field cannot hold at path: $.rating", thrown.message)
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

    @Test
    fun anInputJsonCannotHoldIsThrownAndNothingIsSent() {
        val endless = note("912345678").copy(due = kotlin.time.Instant.DISTANT_FUTURE)
        for (input in
            listOf(
                PutDraft.Input(note = note("912345678"), weight = Double.NaN),
                PutDraft.Input(note = endless, weight = 1.0),
            )) {
            val thrown =
                assertThrows(OneRPCUnwritableInput::class.java) {
                    result { transport(200, "{}").putDraft(input) }
                }
            assertEquals("PutDraft", thrown.method)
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
        assertEquals(
            listOf(
                OneRPCRequest(OneRPCVerb.POST, "Ping", "{}"),
                OneRPCRequest(OneRPCVerb.POST, "DropNote", """{"id":"n1"}"""),
                OneRPCRequest(OneRPCVerb.POST, "WhoAmI", "{}"),
            ),
            sent,
        )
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
    fun whatStandsUnderAnUnknownKeyIsSkippedWithNoLookAtWhetherItIsJSON() {
        val body = """{"name":"ann","since":1500,"extra":{bad}}"""
        assertEquals("ann", result { transport(200, body).whoAmI() }.name)
        result { transport(200, """{"x": unquoted}""").ping() }
    }

    @Test
    fun aWordWithNoQuotesPassesForAValueUnderACaseWrittenASecondTimeAndOtherTextThatIsNoJSONIsRefused() {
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
}
