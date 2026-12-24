package names

import java.io.File
import java.net.URLClassLoader
import kotlin.jvm.internal.Reflection
import kotlin.metadata.KmAnnotationArgument
import kotlin.metadata.KmClassifier
import kotlin.metadata.Visibility
import kotlin.metadata.jvm.KotlinClassMetadata
import kotlin.metadata.visibility
import kotlin.reflect.KCallable
import kotlin.reflect.KClass
import kotlin.reflect.KFunction
import kotlin.reflect.KMutableProperty
import kotlin.reflect.KParameter
import kotlin.reflect.KTypeParameter
import kotlin.reflect.KVisibility
import kotlin.reflect.full.declaredMembers
import kotlin.system.exitProcess
import org.jetbrains.kotlin.cli.common.ExitCode
import org.jetbrains.kotlin.cli.jvm.K2JVMCompiler

/**
 * Compiles a Kotlin file and writes its public declarations as Kotlin's reflection has them, one a
 * line: its dotted name, whether it is live or told, which one deprecated as an error is, and what
 * it is written as, with tabs between. A name that begins with a colon is a trait of what it stands
 * in. The arguments are the serialization plugin's jar, then of each file its path and that of the
 * list to write, beside which the classes go.
 */
internal fun main(arguments: Array<String>) {
    for ((source, list) in arguments.drop(1).chunked(2)) {
        val classes = File("$list.classes")
        classes.deleteRecursively()
        val path = System.getProperty("java.class.path")
        val options = arrayOf("-Xplugin=${arguments[0]}", "-no-stdlib", "-cp", path, "-d")
        val end = K2JVMCompiler().exec(System.err, *options, classes.path, source)
        if (end != ExitCode.OK) exitProcess(end.code)
        File(list).writeText(Names(classes).lines.sorted().joinToString("") { "$it\n" })
    }
}

private class Names(classes: File) {
    val lines = mutableListOf<String>()

    init {
        val loader = URLClassLoader(arrayOf(classes.toURI().toURL()))
        // a nested class is reached from its outer one
        for (file in classes.walk().filter { it.extension == "class" && '$' !in it.name }) {
            val name = file.relativeTo(classes).path.removeSuffix(".class").replace('/', '.')
            val type = loader.loadClass(name)
            val metadata = KotlinClassMetadata.readStrict(type.getAnnotation(Metadata::class.java))
            if (metadata is KotlinClassMetadata.FileFacade) {
                Reflection.getOrCreateKotlinPackage(type).members.forEach { member("", it) }
                // which reflection does not have
                for (alias in metadata.kmPackage.typeAliases) {
                    if (alias.visibility != Visibility.PUBLIC) continue
                    val of = (alias.expandedType.classifier as? KmClassifier.Class)?.name
                    val given = alias.annotations.find { it.className == "kotlin/Deprecated" }
                    val level = given?.arguments?.get("level") as? KmAnnotationArgument.EnumValue
                    val state = level?.let { DeprecationLevel.valueOf(it.enumEntryName) }
                    add(alias.name, "typealias ${alias.name} = ${of?.replace('/', '.')}", state)
                }
            } else {
                type(type.kotlin, "")
            }
        }
    }

    private fun type(type: KClass<*>, scope: String) {
        val level = level(type.annotations)
        if (!isPublic(type.visibility) || level == DeprecationLevel.HIDDEN) return
        val name = "$scope${type.simpleName}"
        val kind = if (type.java.isInterface) "interface" else "class"
        add(name, "$kind ${type.simpleName}${parameters(type.typeParameters)}", level)
        val isOpen = !type.java.isInterface && (type.isOpen || type.isAbstract)
        val traits =
            listOf("fun" to type.isFun, "sealed" to type.isSealed, "open" to isOpen) +
                type.supertypes.map { "$it" to ("$it" != "kotlin.Any") }
        for ((trait, _) in traits.filter { it.second }) add("$name.:$trait", ": $trait", null)
        for (entry in type.java.fields.filter { it.isEnumConstant }) {
            add(
                "$name.${entry.name}",
                entry.name,
                entry.getAnnotation(Deprecated::class.java)?.level,
            )
        }
        type.constructors.forEach { member("$name.", it) }
        type.declaredMembers.forEach { member("$name.", it) }
        type.nestedClasses.forEach { type(it, "$name.") }
    }

    private fun member(scope: String, member: KCallable<*>) {
        if (!isPublic(member.visibility)) return
        val name = if (member.name == "<init>") "constructor" else member.name
        val level = level(member.annotations)
        val kinds = member.parameters.groupBy { it.kind }
        val on = kinds[KParameter.Kind.EXTENSION_RECEIVER]?.let { "${it[0].type}." }.orEmpty()
        if (member !is KFunction<*>) {
            val isSet = member is KMutableProperty<*> && isPublic(member.setter.visibility)
            val text = "${if (isSet) "var" else "val"} $on$name: ${member.returnType}"
            return add("$scope$name", text, level)
        }
        val given =
            kinds[KParameter.Kind.VALUE].orEmpty().joinToString(", ") {
                val words = if (it.isVararg) "vararg " else ""
                "$words${it.name}: ${it.type}${if (it.isOptional) " = …" else ""}"
            }
        val own = parameters(member.typeParameters).let { if (it.isEmpty()) "" else "$it " }
        val head = "${if (member.isSuspend) "suspend " else ""}fun $own$on$name"
        val text =
            if (name == "constructor") "$name($given)" else "$head($given): ${member.returnType}"
        add("$scope$name", text, level)
        if (member.isOperator) add("$scope$name.:operator", ": operator", null)
        if (member.isInfix) add("$scope$name.:infix", ": infix", null)
    }

    private fun add(name: String, text: String, level: DeprecationLevel?) {
        // no call finds a hidden one, nor is it told anything
        if (level == DeprecationLevel.HIDDEN) return
        val state = if (level == DeprecationLevel.ERROR) "told" else "live"
        // reflection writes an alias of a type as "Name /* = what it stands for */"
        lines += "$name\t$state\t$text".replace(Regex(" /\\* = .*? \\*/"), "")
    }
}

private fun level(annotations: List<Annotation>): DeprecationLevel? =
    annotations.filterIsInstance<Deprecated>().firstOrNull()?.level

private fun isPublic(visibility: KVisibility?): Boolean =
    visibility == KVisibility.PUBLIC || visibility == KVisibility.PROTECTED

private fun parameters(declared: List<KTypeParameter>): String {
    if (declared.isEmpty()) return ""
    return declared.joinToString(", ", "<", ">") { "$it : ${it.upperBounds.joinToString(" & ")}" }
}
