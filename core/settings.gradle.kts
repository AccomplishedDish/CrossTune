@file:Suppress("UnstableApiUsage")

// Standalone build of the Kotlin Multiplatform core. It is separate from the Android app's build
// (../settings.gradle.kts) so that it can use its own Kotlin version; the app can later consume it
// with includeBuild("core").

pluginManagement {
    // Convention plugins (intertune.kmp.library).
    includeBuild("../build-logic")
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "intertune-core"

include(":fondations")
