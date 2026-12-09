// Convention plugin shared by every module of the core (core/<module>/build.gradle.kts applies it
// with `plugins { id("intertune.kmp.library") }`). It declares the targets, the source set
// hierarchy and the toolchain once, so that a module only lists its own dependencies.
//
// Source set hierarchy:
//
//                 commonMain
//               /            \
//       jvmCommonMain       appleMain        (appleMain and iosMain come from the default template)
//        /       \              |
//    android   desktop       iosMain
//                             /      \
//                      iosArm64   iosSimulatorArm64
//
// Each `expect` in commonMain has its `actual` in jvmCommonMain and in appleMain.

import org.jetbrains.kotlin.gradle.ExperimentalKotlinGradlePluginApi
import org.jetbrains.kotlin.gradle.plugin.KotlinPlatformType
import org.jetbrains.kotlin.gradle.targets.native.tasks.KotlinNativeSimulatorTest

plugins {
    id("org.jetbrains.kotlin.multiplatform")
    id("com.android.kotlin.multiplatform.library")
}

val libs = the<VersionCatalogsExtension>().named("libs")
fun version(name: String): String = libs.findVersion(name).get().requiredVersion

kotlin {
    jvmToolchain(version("jvmToolchain").toInt())

    androidLibrary {
        // One Android namespace per module, e.g. core/fondations -> com.dd3boh.outertune.fondations
        namespace = "com.dd3boh.outertune.${project.name.replace('-', '.')}"
        compileSdk = version("compileSdk").toInt()
        minSdk = version("minSdk").toInt()
    }
    jvm("desktop")
    iosArm64()
    iosSimulatorArm64()

    @OptIn(ExperimentalKotlinGradlePluginApi::class)
    applyDefaultHierarchyTemplate {
        common {
            group("jvmCommon") {
                withCompilations {
                    it.platformType == KotlinPlatformType.jvm || it.platformType == KotlinPlatformType.androidJvm
                }
            }
        }
    }

    compilerOptions {
        freeCompilerArgs.add("-Xexpect-actual-classes")
    }

    sourceSets {
        commonTest.dependencies {
            implementation(kotlin("test"))
        }
    }
}

// The simulator the iOS tests run on. KGP's default device name may not exist in the installed
// Xcode, so it is set here and can be overridden: -Pintertune.ios.simulator="iPhone 17 Pro"
tasks.withType<KotlinNativeSimulatorTest>().configureEach {
    device.set(providers.gradleProperty("intertune.ios.simulator").orElse("iPhone 17"))
}
