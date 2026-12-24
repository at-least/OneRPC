import org.jetbrains.kotlin.gradle.plugin.getKotlinPluginVersion

plugins {
    kotlin("jvm") version "2.4.10"
    kotlin("plugin.serialization") version "2.4.10"
}

repositories {
    mavenCentral()
}

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.11.0")
    testImplementation("junit:junit:4.13.2")
}

// main again, with no explicitApi(), as an app module compiles the generated file
val app by sourceSets.creating { kotlin.srcDir("src/main/kotlin") }

configurations[app.implementationConfigurationName].extendsFrom(configurations.implementation.get())

// Runtime.kt, written into every Kotlin file as it is, with a small API's part below it: an
// API that lacks a shape leaves a private part of it uncalled, which this build, taking warnings as
// errors, shows warns of nothing
val runtime by sourceSets.creating

configurations[runtime.implementationConfigurationName].extendsFrom(
    configurations.implementation.get(),
)

// calls of what was taken out of the generated file: it does not build, no other task asks for it,
// and the gate's step removed-names-kotlin holds the errors it fails with
val removedNames by sourceSets.creating

configurations[removedNames.implementationConfigurationName].extendsFrom(
    configurations.implementation.get(),
)

dependencies { removedNames.implementationConfigurationName(sourceSets.main.get().output) }

// the program that lists the public declarations of a generated file, which the gate's step
// public-names runs on the last version's and on this commit's. It compiles them itself, as each is
// of an API of its own, and the one of the last version need not build without a warning
val publicNames by sourceSets.creating

val serializationPlugin = configurations.create("serializationPlugin")

dependencies {
    val kotlinVersion = getKotlinPluginVersion()
    publicNames.implementationConfigurationName(
        "org.jetbrains.kotlin:kotlin-compiler-embeddable:$kotlinVersion",
    )
    publicNames.implementationConfigurationName(
        "org.jetbrains.kotlin:kotlin-metadata-jvm:$kotlinVersion",
    )
    publicNames.implementationConfigurationName(
        "org.jetbrains.kotlin:kotlin-reflect:$kotlinVersion",
    )
    // what a generated file imports
    publicNames.runtimeOnlyConfigurationName(
        "org.jetbrains.kotlinx:kotlinx-serialization-json:1.11.0",
    )
    serializationPlugin(
        "org.jetbrains.kotlin:kotlin-serialization-compiler-plugin-embeddable:$kotlinVersion",
    )
}

// -PpublicNames=<file.kt>,<list to write>,…, the paths absolute
tasks.register<JavaExec>("listPublicNames") {
    classpath = publicNames.runtimeClasspath.filter { it.exists() }
    mainClass = "names.PublicNamesKt"
    args(serializationPlugin.files.single { "serialization" in it.name }.path)
    args(providers.gradleProperty("publicNames").get().split(","))
}

tasks.test { dependsOn(app.classesTaskName, runtime.classesTaskName) }

kotlin {
    jvmToolchain(21)
    // the generated file declares its own visibility, so a library module that holds it builds
    // with explicitApi()
    explicitApi()
    compilerOptions {
        allWarningsAsErrors = true
        extraWarnings = true
    }
}
