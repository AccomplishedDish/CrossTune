// lrclib : premier module Kotlin Multiplatform (KMP) de CrossTune.
//
// Un seul code source (src/commonMain) est compilé pour plusieurs plateformes : la JVM (pour les
// tests rapides et le reste du build) et iOS (appareil réel et simulateur sur Mac Apple Silicon).
// Voir la section « Comment est fait un module KMP » de CLAUDE.md.
plugins {
    kotlin("multiplatform")
    alias(libs.plugins.kotlin.serialization)
}

kotlin {
    jvmToolchain(21)

    // Les cibles : chacune produit sa propre version compilée du module.
    jvm()
    iosArm64() // iPhone réel
    iosSimulatorArm64() // simulateur iOS sur Mac Apple Silicon

    sourceSets {
        // Code et dépendances communs à toutes les cibles : seulement des bibliothèques
        // multiplateformes (Ktor, kotlinx.serialization), jamais java.*.
        commonMain.dependencies {
            implementation(libs.ktor.client.core)
            implementation(libs.ktor.client.content.negotiation)
            implementation(libs.ktor.serialization.json)
            implementation(libs.ktor.client.encoding)
        }
        // Chaque plateforme apporte son moteur HTTP (la partie qui parle vraiment au réseau).
        jvmMain.dependencies {
            implementation(libs.ktor.client.okhttp)
        }
        // « iosMain » regroupe iosArm64 et iosSimulatorArm64 (hiérarchie par défaut de Kotlin).
        iosMain.dependencies {
            implementation(libs.ktor.client.darwin)
        }
        // Les tests communs tournent sur chaque cible : jvmTest et iosSimulatorArm64Test.
        commonTest.dependencies {
            implementation(kotlin("test"))
            implementation(libs.ktor.client.mock)
            implementation(libs.kotlinx.coroutines.test)
        }
    }
}
