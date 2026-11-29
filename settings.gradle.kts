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

// innertubex est un sous-module git (.gitmodules) ; il sera branché au build à l'étape 3.
