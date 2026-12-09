plugins {
    `kotlin-dsl`
}

kotlin {
    jvmToolchain(libs.versions.jvmToolchain.get().toInt())
}

dependencies {
    // On the classpath of the convention plugins, so that they can apply and configure the
    // Kotlin and Android plugins. The versions come from core/gradle/libs.versions.toml.
    implementation(libs.kotlin.gradlePlugin)
    implementation(libs.android.gradlePlugin)
}
