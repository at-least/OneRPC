package app.minified

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.ClassRule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * The program of the source set minified, as it was compiled and as R8 minified it, in release and
 * full mode, which are R8's own when it is told of neither.
 */
class MinifiedTest {
    private companion object {
        /** An Android build keeps by itself what the system starts: here the program's main. */
        const val ENTRY =
            "-keep class app.minified.ProgramKt { public static void main(java.lang.String[]); }"

        val FILES_EXCEPTIONS =
            listOf(
                "app.api.OneRPCRefused",
                "app.api.OneRPCUnreadableAnswer",
                "app.api.OneRPCUnwritableInput",
                "app.api.OneRPCUnreadableJson",
            )

        @ClassRule @JvmField val folder = TemporaryFolder()

        val java = File(ProcessHandle.current().info().command().get())

        /** The jars that the task minifiedTestFiles of build.gradle.kts put in a folder. */
        fun jars(folder: String): List<String> {
            val jars = File("build/minified", folder).listFiles().orEmpty().map { it.path }
            check(jars.isNotEmpty()) {
                "build/minified/$folder holds no jar, which Gradle's task minifiedTestFiles puts " +
                    "there: run one-gate gradle integration/kotlin test at the repository's root"
            }
            return jars
        }

        /** The lines that a Java program prints, which has to end well. */
        fun printed(jars: List<String>, vararg words: String): List<String> {
            val classpath = jars.joinToString(File.pathSeparator)
            val command = listOf(java.path, "-Dstdout.encoding=UTF-8", "-cp", classpath, *words)
            val process = ProcessBuilder(command).redirectErrorStream(true).start()
            val output = process.inputStream.bufferedReader().readText()
            val status = process.waitFor()
            assertEquals("${words.first()} ended with $status and printed:\n$output", 0, status)
            return output.trimEnd().lines()
        }

        /** Each rule that README.md tells an app to write, which stands between backquotes. */
        fun rulesOfTheReadme(): List<String> {
            val rules = "`(-keep[^`]+)`".toRegex().findAll(File("../../README.md").readText())
            return rules.map { it.groupValues[1] }.toList()
        }

        /** The minified program, and the name that R8 gave each class, by the name it had. */
        val minified: Pair<File, Map<String, String>> by lazy {
            // one of its own, as each test asks again where R8 ended badly
            val made = folder.newFolder()
            val rules = File(made, "rules.txt")
            rules.writeText((listOf(ENTRY) + rulesOfTheReadme()).joinToString("\n"))
            val jar = File(made, "minified.jar")
            val names = File(made, "names.txt")
            // R8 reads the rules in the libraries' jars by itself, as an Android build has it do
            printed(
                jars("r8"),
                "com.android.tools.r8.R8",
                "--release",
                "--classfile",
                *arrayOf("--lib", java.parentFile.parent),
                *arrayOf("--pg-conf", rules.path),
                *arrayOf("--pg-map-output", names.path),
                *arrayOf("--output", jar.path),
                *jars("program").toTypedArray(),
                *jars("libraries").toTypedArray(),
            )
            val renamed = "^(\\S+) -> (\\S+):$".toRegex(RegexOption.MULTILINE)
            jar to
                renamed.findAll(names.readText()).associate {
                    it.groupValues[1] to it.groupValues[2]
                }
        }

        fun nameInMinified(name: String): String = minified.second[name] ?: name

        /**
         * The lines of the program that name a class which R8 renames, by the names it is given.
         */
        fun linesNamingAClass(name: (String) -> String): List<String> {
            val (refused, unreadable, unwritable, json) = FILES_EXCEPTIONS.map(name)
            val library = name("dates.UnreadableDate").substringAfterLast('.')
            return listOf(
                "a refusal, its class: $refused",
                "an answer that is not read, its class: $unreadable",
                "an input that is not written, its class: $unwritable",
                "an exception of a library's: the file: not read, by an error of type $library, " +
                    "not printed as it may quote a value",
                "a JSON that is not read, its class: $json",
            )
        }
    }

    @Test
    fun aMinifiedProgramPrintsWhatTheCompiledOneDoesButForTheNamesThatR8GaveClasses() {
        val compiled = printed(jars("program") + jars("libraries"), "app.minified.ProgramKt")
        val shrunk = printed(listOf(minified.first.path), "app.minified.ProgramKt")
        val naming = linesNamingAClass { it }
        val expected = naming.zip(linesNamingAClass(::nameInMinified)).toMap()
        assertEquals(
            compiled.joinToString("\n") { expected[it] ?: it },
            shrunk.joinToString("\n"),
        )
        assertEquals("the lines that differ", naming, compiled - shrunk.toSet())
    }

    @Test
    fun r8RenamesTheFilesExceptionsAndTheReadmesRuleKeepsTheNameOfTheAppsOwn() {
        for (name in FILES_EXCEPTIONS) {
            assertNotEquals(name, nameInMinified(name))
        }
        val own = "app.minified.NotesNotShown"
        assertEquals(own, nameInMinified(own))
    }

    @Test
    fun aFolderWithNoJarIsRefusedWithTheCommandThatMakesIt() {
        val refused = assertThrows(IllegalStateException::class.java) { jars("none") }
        assertEquals(
            "build/minified/none holds no jar, which Gradle's task minifiedTestFiles puts there: " +
                "run one-gate gradle integration/kotlin test at the repository's root",
            refused.message,
        )
    }
}
