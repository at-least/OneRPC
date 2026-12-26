package app.api

import java.lang.management.ManagementFactory
import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.coroutines.startCoroutine
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.nanoseconds
import kotlin.time.Duration.Companion.seconds
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** Why a method's body does not fit. */
internal fun misfit(place: String?, problem: String) = OneRPCMisfit(place, problem, "the body")

/** On a thread with the 1 MB of stack that Java gives one where nothing is said. */
internal fun <T> onTheSmallestStack(work: () -> T): T {
    var result: Result<T>? = null
    val thread = Thread(null, { result = runCatching(work) }, "1 MB of stack", 1L shl 20)
    thread.start()
    thread.join()
    return checkNotNull(result) { "the thread ended with no result" }.getOrThrow()
}

/** An answer to an app, as deep and as large as a stranger makes it. */
class WhatArrivesTest {
    private class Answering(private val body: String, private val status: Int) :
        OneRPCSignedOutTransport {
        val sent = mutableListOf<String?>()

        override suspend fun send(request: OneRPCRequest): OneRPCResponse {
            sent += request.body
            return OneRPCResponse(status, body)
        }
    }

    private fun <T> result(call: suspend () -> T): T {
        var result: Result<T>? = null
        call.startCoroutine(Continuation(EmptyCoroutineContext) { result = it })
        return checkNotNull(result) { "the call waited" }.getOrThrow()
    }

    private fun listShelves(body: String, status: Int = 200) = result {
        Answering(body, status).listShelves()
    }

    /**
     * What work gives and the processor's time it took of this thread, as a clock on the wall
     * measures how busy the machine is too.
     */
    private fun <T> timed(work: () -> T): Pair<T, Duration> {
        val clock = ManagementFactory.getThreadMXBean()
        val start = clock.currentThreadCpuTime
        val result = work()
        return result to (clock.currentThreadCpuTime - start).nanoseconds
    }

    private fun noteJson(words: String = "0") =
        """{"id":"","body":"","pinned":false,"tags":[],"length":0,"revision":0,"edits":[],"flags":[],"words":$words,"marks":[]}"""

    private fun shelfJson(notes: String = "", rows: String = "", attachment: String = "null") =
        """{"name":"","notes":[$notes],"weight":0,"heights":[],"rows":[$rows],"slots":[],"attachment":$attachment}"""

    /** Shelves inside shelves, four levels of JSON for each, around the innermost. */
    private fun shelvesJson(count: Int, innermost: String) =
        (0 until count).fold(innermost) { inner, _ ->
            shelfJson(attachment = """{"shelves":{"shelves":[$inner]}}""")
        }

    /**
     * An answer to listShelves. A shelf in it stands under two levels, and holds one more, its
     * empty lists.
     */
    private fun output(shelf: String) =
        """{"shelves":[$shelf],"url_path":"","marker":{},"markers":[]}"""

    /** The only item of a list, whose name a failure tells with all that the list held. */
    private fun <T> onlyOne(name: String, items: List<T>): T {
        check(items.size == 1) { "$name held ${items.size} items, where one goes: $items" }
        return items.single()
    }

    /** The note of an answer that holds one. */
    private fun readNote(words: String = "0"): Note {
        val shelf = onlyOne("shelves", listShelves(output(shelfJson(noteJson(words)))).shelves)
        return onlyOne("shelves[0].notes", shelf.notes)
    }

    private fun shelf(rows: List<List<Note>> = emptyList(), attachment: Attachment? = null) =
        Shelf(
            name = "",
            notes = emptyList(),
            weight = 0.0,
            heights = emptyList(),
            rows = rows,
            slots = emptyList(),
            attachment = attachment,
        )

    private fun shelves(count: Int, innermost: Shelf) =
        (0 until count).fold(innermost) { inner, _ ->
            shelf(attachment = Attachment.shelves(Clipping(listOf(inner))))
        }

    @Test
    fun anAnswerAtTheBoundOfDepthIsReadOnTheSmallestStackAndADeeperOneIsRefused() {
        val atTheBound = output(shelvesJson(15, shelfJson()))
        val read = onTheSmallestStack { listShelves(atTheBound) }
        assertEquals(listOf(shelves(15, shelf())), read.shelves)
        val deeper =
            listOf(
                output(shelvesJson(15, shelfJson(rows = "[]"))),
                output(shelvesJson(5000, shelfJson())),
                "[".repeat(1 shl 20),
            )
        for (body in deeper) {
            for (status in listOf(200, 409)) {
                val thrown =
                    assertThrows(OneRPCUnreadableAnswer::class.java) {
                        onTheSmallestStack { listShelves(body, status) }
                    }
                assertEquals(misfit(null, "nested deeper than 64"), thrown.why)
                assertEquals("the body: nested deeper than 64", "${thrown.why}")
            }
        }
    }

    /** What the server would refuse is told where it is made. */
    @Test
    fun anInputAtTheBoundOfDepthIsSentAndADeeperOneIsRefused() {
        val note = readNote()
        val transport = Answering("""{"shelf":${shelfJson()}}""", 200)
        fun put(innermost: Shelf) = result {
            val attachment = Attachment.shelves(Clipping(listOf(shelves(14, innermost))))
            transport.putDraft(PutDraft.Input(note, 0.0, attachment))
        }
        // under 60 levels: the shelf, its notes, the note and the lists of the note
        put(shelf().copy(notes = listOf(note)))
        assertEquals(1, transport.sent.size)
        val thrown =
            assertThrows(OneRPCUnwritableInput::class.java) {
                put(shelf(rows = listOf(listOf(note))))
            }
        assertEquals(misfit(null, "nested deeper than 64"), thrown.why)
        assertEquals(
            "PutDraft's input is not written as JSON: the body: nested deeper than 64",
            thrown.message,
        )
        assertEquals(1, transport.sent.size)
    }

    /** The place is looked for once the write has failed, on what stack the caller has left. */
    @Test
    fun ofAValueAtTheBoundOfDepthThePlaceAtItsBottomIsToldOnTheSmallestStack() {
        val note = readNote()
        val endless = note.copy(due = kotlin.time.Instant.DISTANT_FUTURE)
        val transport = Answering("""{"shelf":${shelfJson()}}""", 200)
        val bottom =
            "attachment" + ".shelves.shelves[0].attachment".repeat(14) + ".shelves.shelves[0]"
        // the lists of a note in the innermost shelf are the deepest that are written
        val atTheBound = shelf().copy(notes = listOf(note))
        val whys =
            mapOf(
                atTheBound.copy(heights = listOf(Double.NaN)) to
                    misfit(
                        "$bottom.heights[0]",
                        "expected a number JSON can hold, found NaN or an infinity",
                    ),
                atTheBound.copy(notes = listOf(endless)) to
                    misfit("$bottom.notes[0].due", "a time outside the years -9999 to 9999"),
            )
        fun put(innermost: Shelf) = onTheSmallestStack {
            val attachment = Attachment.shelves(Clipping(listOf(shelves(14, innermost))))
            result { transport.putDraft(PutDraft.Input(note, 0.0, attachment)) }
        }
        put(atTheBound)
        assertEquals(1, transport.sent.size)
        for ((innermost, why) in whys) {
            val thrown = assertThrows(OneRPCUnwritableInput::class.java) { put(innermost) }
            assertEquals(why, thrown.why)
        }
        assertEquals(1, transport.sent.size)
    }

    /** What stands beside another is no deeper, and a bracket in a string opens nothing. */
    @Test
    fun onlyWhatIsOpenAtOnceCountsAsDepth() {
        val brackets = "[{".repeat(1000)
        val beside = "[],{},".repeat(1000)
        val known = output(shelfJson()).dropLast(1)
        for (more in
            listOf(""""$brackets":1""", """"x":"\"$brackets\\"""", """"x":[${beside}1]""")) {
            assertEquals(listOf(shelf()), listShelves("$known,$more}").shelves)
        }
    }

    private fun words(number: String) = readNote(number).words

    /**
     * A BigDecimal of a million digits takes more than ten times the bound, and each here a tenth.
     */
    @Test
    fun aNumberOfAMillionDigitsWhereAnIntGoesIsRefusedInATimeThatGrowsWithItsSizeAlone() {
        val (nines, zeros) = "9".repeat(1_000_000) to "0".repeat(1_000_000)
        val past = listOf(nines, "-$nines", "1e$nines")
        // whole numbers that a Long holds, each spelled at length
        val held = listOf("9007199254740993.$zeros", "9007199254740993${zeros}e-1000000")
        for (number in past + held + "9007199254740993.$nines") {
            val (thrown, time) =
                timed {
                    assertThrows(OneRPCUnreadableAnswer::class.java) { words(number) }
                }
            assertEquals(
                misfit(
                    "shelves[0].notes[0].words",
                    "expected a whole number from -2^63 to 2^63 - 1, found another number",
                ),
                thrown.why,
            )
            assertTrue("${number.take(20)} took $time", time < 500.milliseconds)
        }
    }

    @Test
    fun aWholeNumberFrom2To53OnIsReadExactlyInEachSpellingOfNoMoreThan100Characters() {
        val longest = "9007199254740993.".padEnd(100, '0')
        for ((number, read) in
            listOf(
                longest to 9007199254740993,
                "9007199254740993e0" to 9007199254740993,
                "9223372036854775807.0" to Long.MAX_VALUE,
                "92233720368547758.07e2" to Long.MAX_VALUE,
                "-9223372036854775808e0" to Long.MIN_VALUE,
            )) {
            assertEquals(read, words(number))
        }
        for (number in
            listOf("${longest}0", "9223372036854775808", "-9223372036854775809", "1e19")) {
            assertThrows(number, OneRPCUnreadableAnswer::class.java) { words(number) }
        }
    }

    /** It takes less than a tenth of the bound. */
    @Test
    fun anAnswerOf100000StructsIsRead() {
        val body = output(shelfJson(notes = List(100_000) { noteJson() }.joinToString(",")))
        val (read, time) = timed { listShelves(body) }
        val counts = read.shelves.map { it.notes.size }
        assertEquals("the number of notes of each of shelves", listOf(100_000), counts)
        assertTrue("$time", time < 5.seconds)
    }
}
