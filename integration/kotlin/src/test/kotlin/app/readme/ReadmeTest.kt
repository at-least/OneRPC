package app.readme

import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.serializer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

// Each Kotlin block of README.md stands in this file, as it is there but for its indentation, with
// the types of README.md's schema. Tests/OneRPCTests/ReadmeTests.swift compares them.

@Serializable data class StoredNotes(val notes: List<StoredNote>)

@Serializable
data class StoredNote(
    val id: Long,
    val title: String,
    @Serializable(with = OneRPCTimeSerializer::class) val due: Instant? = null,
)

class ReadmeTest {
    private val shown = mutableListOf<String>()

    private fun showGoogle() {
        shown += "Google"
    }

    private fun showApple() {
        shown += "Apple"
    }

    private fun showOther(rawValue: String) {
        shown += rawValue
    }

    private fun show(provider: Provider) {
        when (provider) {
            Provider.google -> showGoogle()
            Provider.apple -> showApple()
            else -> showOther(provider.rawValue)
        }
    }

    @Test
    fun aKnownValueWithNoBranchOfItsOwnTakesTheElse() {
        for (provider in Provider.known + Provider("a later server's")) {
            show(provider)
        }
        assertEquals(listOf("Google", "Apple", "LINE Login", "a later server's"), shown)
    }

    private fun showGoogle(login: GoogleLogin) {
        shown += login.idToken
    }

    private fun showApple(login: AppleLogin) {
        shown += login.idToken + login.authorizationCode
    }

    @Test
    fun anEnumOfStructsGivesItsCasesStruct() {
        val idToken = "token"
        val authorizationCode = " and code"
        val credential: Credential = Credential.apple(AppleLogin(idToken, authorizationCode))
        when (credential) {
            is Credential.google -> showGoogle(credential.value)
            is Credential.apple -> showApple(credential.value)
        }
        assertEquals(listOf("token and code"), shown)
    }

    private fun log(line: String) {
        shown += line
    }

    private fun catalog(text: String): Catalog? {
        val catalog =
            try {
                oneRPCRead(text, serializer<Catalog>(), "the file catalog.json")
            } catch (error: OneRPCUnreadableJson) {
                log("not read: ${error.why}")
                null
            }
        return catalog
    }

    @Test
    fun aDocumentIsReadAndWhyOneIsNotIsLogged() {
        val read = catalog("""{"albums":[{"title":"a"}]}""")
        assertEquals(Catalog(albums = listOf(Album(title = "a"))), read)
        assertEquals(emptyList<String>(), shown)
        assertEquals(null, catalog("""{"albums":[{"title":5}]}"""))
        val line =
            "not read: the file catalog.json: albums[0].title: expected a string, found a number"
        assertEquals(listOf(line), shown)
    }

    @Test
    fun aTimeInAClassOfTheAppsOwnIsReadAndWrittenAsOneOfTheSchemas() {
        val text = """{"notes":[{"id":1,"title":"a","due":1796976000123},{"id":2,"title":"b"}]}"""
        val due = Instant.fromEpochMilliseconds(1796976000123)
        val stored = StoredNotes(listOf(StoredNote(1, "a", due), StoredNote(2, "b")))
        assertEquals(stored, oneRPCRead(text, serializer<StoredNotes>(), "the stored notes"))
        assertEquals(text, OneRPCJson.encodeToString(serializer<StoredNotes>(), stored))
        val bad = text.replace("1796976000123", "\"2026-12-15\"")
        val thrown =
            assertThrows(OneRPCUnreadableJson::class.java) {
                oneRPCRead(bad, serializer<StoredNotes>(), "the stored notes")
            }
        assertEquals(
            "the stored notes: notes[0].due: expected a time as the milliseconds since 1970, in the years -9999 to 9999, found a string",
            thrown.message,
        )
        val endless = StoredNotes(listOf(StoredNote(1, "a", Instant.DISTANT_FUTURE)))
        val notWritten =
            assertThrows(IllegalArgumentException::class.java) {
                OneRPCJson.encodeToString(serializer<StoredNotes>(), endless)
            }
        assertEquals("a time outside the years -9999 to 9999", notWritten.message)
    }
}
