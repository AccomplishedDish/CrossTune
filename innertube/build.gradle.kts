// innertube : le client YouTube Music d'InterTune, porté en Kotlin Multiplatform (étape 5).
//
// Même modèle que lrclib (voir CLAUDE.md, « Comment est fait un module KMP ») :
// - commonMain : les requêtes (InnerTube.kt, YouTube.kt), les modèles JSON (models/) et les
//   parseurs de pages (pages/), pour toutes les cibles ;
// - jvmMain : ce qui dépend de la JVM, d'OkHttp ou de NewPipe (NewPipe.kt, IpFamily.kt…) ;
// - iosMain : le moteur HTTP d'Apple (Darwin) et SHA-1 par CommonCrypto.
// La liste des fichiers déplacés en jvmMain est dans CLAUDE.md, pour reporter les correctifs.
plugins {
    kotlin("multiplatform")
    alias(libs.plugins.kotlin.serialization)
}

kotlin {
    jvmToolchain(21)

    // PlatformFile et Synchronized sont des classes expect/actual (voir Platform.kt), une
    // fonctionnalité encore « Beta » de Kotlin : ce drapeau dit qu'on l'utilise en connaissance de cause.
    compilerOptions {
        freeCompilerArgs.add("-Xexpect-actual-classes")
    }

    jvm()
    iosArm64()
    iosSimulatorArm64()

    sourceSets {
        commonMain.dependencies {
            implementation(libs.ktor.client.core)
            implementation(libs.ktor.client.content.negotiation)
            implementation(libs.ktor.serialization.json)
            implementation(libs.ktor.client.encoding)
        }
        jvmMain.dependencies {
            implementation(libs.ktor.client.okhttp)
            implementation(libs.brotli)
            implementation(libs.newpipe.extractor)
        }
        iosMain.dependencies {
            implementation(libs.ktor.client.darwin)
        }
        // Tests communs, sans réseau : réponses enregistrées et MockEngine.
        commonTest.dependencies {
            implementation(kotlin("test"))
            implementation(libs.ktor.client.mock)
            implementation(libs.kotlinx.coroutines.test)
        }
        // Les anciens tests d'InterTune (JUnit, parfois avec réseau) restent sur la JVM.
        jvmTest.dependencies {
            implementation(libs.junit)
        }
    }
}

// Les réponses enregistrées (src/commonTest/resources) doivent être lisibles par les tests sur la
// JVM comme sur le simulateur iOS, où il n'y a pas d'accès commun aux fichiers. Cette tâche les
// recopie donc dans du code Kotlin généré (build/generated/fixtures) : fixture("search/x.json")
// renvoie le texte du fichier. Les textes sont coupés en morceaux, car la JVM limite chaque
// chaîne constante à 64 Ko.
val generateFixtures by tasks.registering {
    val input = layout.projectDirectory.dir("src/commonTest/resources")
    val output = layout.buildDirectory.dir("generated/fixtures/kotlin")
    inputs.dir(input)
    outputs.dir(output)
    doLast {
        val root = input.asFile
        val files = root.walkTopDown().filter { it.isFile && it.extension == "json" }.sortedBy { it.path }.toList()
        // Une chaîne Kotlin entre guillemets : tout ce qui n'est pas ASCII imprimable devient \uXXXX.
        fun literal(text: String) = buildString {
            append('"')
            for (c in text) when {
                c == '\\' -> append("\\\\")
                c == '"' -> append("\\\"")
                c == '$' -> append("\\$")
                c.code in 0x20..0x7E -> append(c)
                else -> append("\\u").append(c.code.toString(16).padStart(4, '0'))
            }
            append('"')
        }
        val code = buildString {
            appendLine("// Généré par la tâche generateFixtures (innertube/build.gradle.kts). Ne pas modifier.")
            appendLine("package com.zionhuang.innertube")
            appendLine()
            appendLine("internal fun fixture(path: String): String = when (path) {")
            for (file in files) {
                val name = file.relativeTo(root).invariantSeparatorsPath
                val chunks = file.readText().chunked(10_000).joinToString(",\n        ") { literal(it) }
                appendLine("    \"$name\" -> listOf(\n        $chunks,\n    ).joinToString(\"\")")
            }
            appendLine("    else -> error(\"Réponse enregistrée inconnue : \$path\")")
            appendLine("}")
        }
        val dir = output.get().asFile
        dir.deleteRecursively()
        dir.mkdirs()
        dir.resolve("Fixtures.kt").writeText(code)
    }
}

kotlin.sourceSets.commonTest {
    kotlin.srcDir(generateFixtures)
}
