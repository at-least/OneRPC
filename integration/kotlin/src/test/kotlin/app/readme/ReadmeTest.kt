package app.readme

import kotlinx.serialization.Serializable
import kotlinx.serialization.serializer
import org.junit.Assert.assertEquals
import org.junit.Test

// Each Kotlin block of README.md stands in this file, as it is there but for its indentation, with
// the types of README.md's schema. Tests/OneRPCTests/ReadmeTests.swift compares them.

@Serializable data class StoredNotes(val notes: List<StoredNote>)

@Serializable data class StoredNote(val id: Long, val title: String, val due: Long? = null)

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

    @Test
    fun aDocumentIsReadWithTheRuntimesJson() {
        val text = """{"albums":[{"title":"a"}]}"""
        val catalog = OneRPCJson.decodeFromString(serializer<Catalog>(), text)
        assertEquals(Catalog(albums = listOf(Album(title = "a"))), catalog)
    }

    private fun log(line: String) {
        shown += line
    }

    @Test
    fun whyADocumentIsNotReadIsLogged() {
        val text = """{"albums":[{"title":5}]}"""
        val serializer = serializer<Catalog>()
        val catalog =
            try {
                OneRPCJson.decodeFromString(serializer, text)
            } catch (error: IllegalArgumentException) {
                log("the catalog is not read: ${oneRPCWhyUnread(error, text, serializer)}")
                null
            }
        assertEquals(null, catalog)
        val line = "the catalog is not read: albums[0].title: expected a string, found a number"
        assertEquals(listOf(line), shown)
    }
}
