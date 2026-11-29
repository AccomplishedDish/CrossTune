@file:Suppress("UnstableApiUsage")
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)

    repositories {
        google()
        mavenCentral()
        // NewPipe Extractor (utilisé par :innertube côté JVM) est publié sur JitPack.
        maven { setUrl("https://jitpack.io") }
    }
}

rootProject.name = "CrossTune"

// Modules à porter en Kotlin Multiplatform (voir docs/analyse-intertune.md, section 8).
include(":innertube")
include(":kugou")
include(":lrclib")
include(":lastfm")
include(":fingerprint")
include(":shared")

// innertubex est un sous-module git (.gitmodules) qui appartient à Metrolist : on ne modifie aucun de
// ses fichiers. « includeBuild » le branche tel quel, comme un build Gradle à part entière (une
// « composite build ») : il garde ses propres réglages, ses plugins et sa version de Kotlin.
// Quand un module demande la dépendance « com.github.MetrolistGroup:innertubex », Gradle la remplace
// automatiquement par ce dossier, compilé depuis les sources.
// Ses tâches se lancent depuis CrossTune avec le préfixe :innertubex, par exemple
// ./gradlew :innertubex:iosSimulatorArm64Test
includeBuild("innertubex")
