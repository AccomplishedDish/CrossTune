// shared : le « cœur » Kotlin Multiplatform de CrossTune, celui qu'appelle l'app SwiftUI.
//
// Il dépend d'innertubex (client YouTube de Metrolist) et de lrclib (paroles), et produit le
// framework iOS « Shared.xcframework ». Construit sur le modèle de lrclib (voir CLAUDE.md).
import org.jetbrains.kotlin.gradle.plugin.mpp.apple.XCFramework

plugins {
    kotlin("multiplatform")
    // SKIE ajoute une couche Swift au framework : les fonctions suspend deviennent des fonctions
    // Swift « async », les Flow des AsyncSequence, les classes sealed des enum. Voir CLAUDE.md.
    alias(libs.plugins.skie)
}

kotlin {
    jvmToolchain(21)

    jvm()

    // Un XCFramework regroupe plusieurs versions compilées du même framework, une par « tranche » :
    // ios-arm64 (iPhone réel) et ios-arm64-simulator (simulateur sur Mac Apple Silicon). Xcode
    // choisit tout seul la bonne tranche selon la destination de la compilation.
    val xcFramework = XCFramework("Shared")
    listOf(iosArm64(), iosSimulatorArm64()).forEach { target ->
        target.binaries.framework {
            // Le nom du module côté Swift : « import Shared ».
            baseName = "Shared"
            // Identifiant du framework dans son Info.plist (sinon Kotlin avertit qu'il le devine).
            binaryOption("bundleId", "dev.accomplished.crosstune.shared")
            // Framework statique : le code Kotlin est copié dans l'exécutable de l'app au moment
            // de l'édition de liens. Pas de bibliothèque à embarquer ni à signer à part dans le
            // .ipa, et un démarrage un peu plus rapide. Voir CLAUDE.md, « Pont Kotlin vers Swift ».
            isStatic = true
            xcFramework.add(this)
        }
    }

    sourceSets {
        commonMain.dependencies {
            // innertubex : remplacé par le sous-module innertubex/ (includeBuild). On ne l'« exporte »
            // pas vers Swift : seule l'API publique de shared apparaît dans le framework.
            implementation(libs.innertubex)
            implementation(project(":lrclib"))
            // innertube (InterTune, porté en KMP à l'étape 5) : la recherche et ses parseurs.
            implementation(project(":innertube"))
            implementation(libs.ktor.client.core)
        }
        jvmMain.dependencies {
            implementation(libs.ktor.client.okhttp)
        }
        iosMain.dependencies {
            implementation(libs.ktor.client.darwin)
        }
        commonTest.dependencies {
            implementation(kotlin("test"))
            implementation(libs.kotlinx.coroutines.test)
        }
    }
}

skie {
    // Par défaut, SKIE envoie à Touchlab des statistiques anonymes sur la machine et le build
    // (modèle du Mac, versions, durées). CrossTune n'envoie rien à personne : on les coupe.
    analytics {
        enabled.set(false)
        disableUpload.set(true)
    }
}
