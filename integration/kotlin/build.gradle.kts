import org.jetbrains.kotlin.gradle.plugin.getKotlinPluginVersion

plugins {
    kotlin("jvm") version "2.4.10"
    kotlin("plugin.serialization") version "2.4.10"
}

repositories {
    mavenCentral()
    // R8 alone is taken from Google's, and from nowhere else
    exclusiveContent {
        forRepository { maven("https://dl.google.com/dl/android/maven2") }
        filter { includeGroup("com.android.tools") }
    }
}

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.11.0")
    testImplementation("junit:junit:4.13.2")
}

// main again, with no explicitApi(), as an app module compiles the generated file
val app = sourceSets.create("app") { kotlin.srcDir("src/main/kotlin") }

configurations[app.implementationConfigurationName].extendsFrom(configurations.implementation.get())

// Runtime.kt, written into every Kotlin file as it is, with a small API's part below it: an
// API that lacks a shape leaves a private part of it uncalled, which this build, taking warnings as
// errors, shows warns of nothing
val runtime = sourceSets.create("runtime")

configurations[runtime.implementationConfigurationName].extendsFrom(
    configurations.implementation.get(),
)

// the program that lists the public declarations of a generated file, which the gate's step
// public-names runs on the last version's and on this commit's. It compiles them itself, as each is
// of an API of its own, and the one of the last version need not build without a warning
val publicNames = sourceSets.create("publicNames")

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

// a program that uses the generated file as an app does, which MinifiedTest runs as it was compiled
// and as R8 minified it with all it uses
val minified = sourceSets.create("minified")

val r8 = configurations.create("r8")

dependencies {
    minified.implementationConfigurationName(sourceSets.main.get().output)
    r8("com.android.tools:r8:9.6.3")
}

configurations[minified.implementationConfigurationName].extendsFrom(
    configurations.implementation.get(),
)

// R8 takes jars and no folder of classes
val programJar =
    tasks.register<Jar>("programJar") {
        archiveClassifier = "program"
        from(minified.output, sourceSets.main.get().output)
    }

// what MinifiedTest runs, each kind in a folder of its own under build/minified
val minifiedTestFiles =
    tasks.register<Sync>("minifiedTestFiles") {
        into(layout.buildDirectory.dir("minified"))
        into("program") { from(programJar) }
        into("libraries") { from(configurations.runtimeClasspath) }
        into("r8") { from(r8) }
    }

tasks.test {
    dependsOn(app.classesTaskName, runtime.classesTaskName)
    // and README.md, whose rules for R8 MinifiedTest gives it
    inputs.files(minifiedTestFiles, "../../README.md")
}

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
