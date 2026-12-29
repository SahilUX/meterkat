import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.multiplatform")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
}

kotlin {
    androidTarget { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }
    jvm("desktop") { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }

    sourceSets {
        androidMain {
            kotlin.srcDir("src/shared/kotlin")
            dependencies {
                implementation(project.dependencies.platform("androidx.compose:compose-bom:2025.08.00"))
                api("androidx.compose.material3:material3")
                api("org.jetbrains.kotlinx:kotlinx-serialization-json:1.9.0")
            }
        }
        val desktopMain by getting {
            kotlin.srcDir("src/shared/kotlin")
            dependencies {
                api("org.jetbrains.compose.material3:material3:1.9.0")
                api("org.jetbrains.kotlinx:kotlinx-serialization-json:1.9.0")
            }
        }
    }
}

android {
    namespace = "com.sahil.meterkat.usage"
    compileSdk = 36
    defaultConfig { minSdk = 26 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
