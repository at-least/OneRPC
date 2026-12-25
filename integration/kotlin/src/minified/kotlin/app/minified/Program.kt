package app.minified

import app.api.Attachment
import app.api.Catalog
import app.api.DropNote
import app.api.Note
import app.api.NoteApp
import app.api.OneRPCJson
import app.api.OneRPCRefused
import app.api.OneRPCRequest
import app.api.OneRPCResponse
import app.api.OneRPCSignedInTransport
import app.api.OneRPCSignedOutTransport
import app.api.OneRPCTimeSerializer
import app.api.OneRPCUnreadableAnswer
import app.api.OneRPCUnreadableJson
import app.api.OneRPCUnwritableInput
import app.api.Origin
import app.api.Photo
import app.api.PutDraft
import app.api.PutNote
import app.api.Reason
import app.api.Word
import app.api.dropNote
import app.api.listShelves
import app.api.oneRPCRead
import app.api.ping
import app.api.putDraft
import app.api.putNote
import app.api.wake
import dates.UnreadableDate
import java.io.PrintStream
import java.time.LocalDate
import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.coroutines.startCoroutine
import kotlin.time.Instant
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.serializer

// What an app does with the Kotlin file, a line printed for each. MinifiedTest runs it as it was
// compiled and as R8 minified it, and compares the lines. Nothing here is written for R8: what the
// program needs kept, README.md has to say.

/** A transport of both kinds, which prints what it is given to send. */
private class Transport(
    private val out: PrintStream,
    private val status: Int,
    private val body: String,
) : OneRPCSignedOutTransport, OneRPCSignedInTransport {
    override suspend fun send(request: OneRPCRequest): OneRPCResponse {
        out.println("sent: ${request.verb} ${request.path} ${request.body}")
        return OneRPCResponse(status, body)
    }
}

/** An exception of the app's own, whose name its log is searched for. */
private class NotesNotShown(cause: Exception?) : Exception("the notes are not shown", cause)

/** A date as text, whose reading throws an exception of the app, of a library or of the system. */
private object DateSerializer : KSerializer<LocalDate> {
    override val descriptor = PrimitiveSerialDescriptor("Date", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: LocalDate) = encoder.encodeString("$value")

    override fun deserialize(decoder: Decoder): LocalDate =
        when (val text = decoder.decodeString()) {
            "the app's" -> throw NotesNotShown(null)
            "a library's" -> throw UnreadableDate(text)
            else -> LocalDate.parse(text)
        }
}

/** Classes of the app's own, as it stored them. */
@Serializable private data class StoredNotes(val notes: List<StoredNote>)

@Serializable
private data class StoredNote(
    val id: Long,
    val title: String,
    @Serializable(with = OneRPCTimeSerializer::class) val due: Instant? = null,
    @Serializable(with = DateSerializer::class) val day: LocalDate? = null,
)

private val note =
    Note(
        id = "n1",
        body = "milk",
        pinned = true,
        tags = listOf("home"),
        length = 4,
        revision = 1,
        edits = listOf(2),
        flags = listOf(false),
        words = 1,
        marks = emptyList(),
        due = Instant.fromEpochMilliseconds(1_796_976_000_123),
        origin = Origin(NoteApp.notes, listOf(NoteApp.paper), null, Reason(Word.default)),
    )

private const val SHELF =
    """{"name":"inbox","notes":[],"weight":1.5,"heights":[],"rows":[],"slots":[null],""" +
        """"attachment":{"photo":{"width":3}}}"""

private class Program(private val out: PrintStream) {
    /** Each way an exception comes into a log, and its class. */
    private fun show(what: String, error: Exception) {
        out.println("$what, its class: ${error.javaClass.name}")
        out.println("$what, printed: $error")
        out.println("$what, its stack trace: ${error.stackTraceToString().lines().first()}")
        val holder = NotesNotShown(error).stackTraceToString().lines()
        out.println("$what, its holder's stack trace: ${holder.first()}")
        out.println("$what, as a cause: ${holder.single { it.startsWith("Caused by: ") }}")
    }

    private fun call(what: String, work: suspend () -> Any) {
        work.startCoroutine(
            Continuation(EmptyCoroutineContext) { result ->
                try {
                    out.println("$what: ${result.getOrThrow()}")
                } catch (error: OneRPCRefused) {
                    out.println("$what: refused with ${error.status} ${error.error}")
                    show(what, error)
                } catch (error: OneRPCUnreadableAnswer) {
                    out.println("$what: ${error.why.place}, of ${error.response}")
                    show(what, error)
                } catch (error: OneRPCUnwritableInput) {
                    out.println("$what: ${error.why.place}")
                    show(what, error)
                }
            },
        )
    }

    private fun <T> read(what: String, text: String, serializer: KSerializer<T>) {
        try {
            val value = oneRPCRead(text, serializer, "the file")
            out.println("$what: $value, written: ${OneRPCJson.encodeToString(serializer, value)}")
        } catch (error: OneRPCUnreadableJson) {
            out.println("$what: ${error.why}")
        }
    }

    fun makeCalls() {
        val shelf = Transport(out, 200, """{"shelf":$SHELF}""")
        call("a Get method") {
            Transport(
                    out,
                    200,
                    """{"shelves":[$SHELF],"url_path":"/","marker":{},"markers":[{}]}""",
                )
                .listShelves()
        }
        call("a SignedOut method") {
            shelf.putDraft(PutDraft.Input(note, 2.5, Attachment.photo(Photo(width = 3))))
        }
        call("a SignedIn method") { shelf.putNote(PutNote.Input(note, "inbox")) }
        val nothing = Transport(out, 200, "{}")
        call("a Get method with no output") { nothing.wake() }
        call("a SignedOut method with no field") { nothing.ping() }
        call("a SignedIn method with no output") { nothing.dropNote(DropNote.Input("n1")) }
        call("a refusal") {
            Transport(out, 409, """{"code":"taken","message":"m","retryAfter":0}""")
                .putNote(PutNote.Input(note, "inbox"))
        }
        call("an answer that is not read") {
            Transport(out, 200, """{"shelves":[{"name":5}]}""").listShelves()
        }
        call("an input that is not written") {
            nothing.putDraft(PutDraft.Input(note, Double.NaN))
        }
    }

    fun readJson() {
        val catalog = serializer<Catalog>()
        val album = """{"title":"a","rating":1,"isReissue":false}"""
        read("a document", """{"updated":0,"title":"t","albums":[$album]}""", catalog)
        read(
            "a document with a field missing",
            """{"updated":0,"title":"t","albums":[{}]}""",
            catalog,
        )
        read("a document with another kind", """{"updated":0,"title":5,"albums":[]}""", catalog)
        val notes = serializer<StoredNotes>()
        read("a class", """{"notes":[{"id":1,"title":"a","due":5,"day":"2026-12-25"}]}""", notes)
        read("a class with a field missing", """{"notes":[{"id":1}]}""", notes)
        read("a class with another kind", """{"notes":[{"id":1,"title":[]}]}""", notes)
        for (whose in listOf("the app's", "a library's", "the system's")) {
            val text = """{"notes":[{"id":1,"title":"a","day":"$whose"}]}"""
            read("an exception of $whose", text, notes)
        }
        try {
            oneRPCRead("[]", catalog, "the file")
        } catch (error: OneRPCUnreadableJson) {
            show("a JSON that is not read", error)
        }
    }
}

fun main() {
    val program = Program(System.out)
    program.makeCalls()
    program.readJson()
}
