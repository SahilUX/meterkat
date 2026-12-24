plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
}

val releaseStore = System.getenv("METERKAT_KEYSTORE_PATH")
val signingValues = listOf("METERKAT_STORE_PASSWORD", "METERKAT_KEY_ALIAS", "METERKAT_KEY_PASSWORD")
require(releaseStore == null || signingValues.all { !System.getenv(it).isNullOrBlank() }) {
    "Release signing requires all METERKAT signing environment variables"
}

android {
    sourceSets["main"].java.srcDir("../shared")
    namespace = "com.sahil.meterkat.wear"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.sahil.meterkat.wear"
        minSdk = 30
        targetSdk = 35
        versionCode = 20
        versionName = "2.11.0"
    }
    signingConfigs {
        if (releaseStore != null) {
            create("release") {
                storeFile = file(releaseStore)
                storePassword = System.getenv("METERKAT_STORE_PASSWORD")
                keyAlias = System.getenv("METERKAT_KEY_ALIAS")
                keyPassword = System.getenv("METERKAT_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            if (releaseStore != null) signingConfig = signingConfigs.getByName("release")
            // Shrinks the APK the watch downloads over Bluetooth when it updates itself.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    testOptions { unitTests { isIncludeAndroidResources = true; isReturnDefaultValues = true } }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

// Render tests (Robolectric) write PNG previews only when asked: -PmeterkatRenders=<dir>.
tasks.withType<Test>().configureEach {
    providers.gradleProperty("meterkatRenders").orNull?.let { systemProperty("meterkat.renders", it) }
}

kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    implementation(project(":updater"))
    val composeBom = platform("androidx.compose:compose-bom:2025.08.00")
    implementation(composeBom)
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.core:core-ktx:1.16.0")
    implementation("androidx.wear.compose:compose-material:1.4.1")
    implementation("androidx.wear.compose:compose-foundation:1.4.1")
    implementation("androidx.wear.compose:compose-navigation:1.4.1")
    implementation("androidx.wear:wear-remote-interactions:1.1.0")
    implementation("androidx.wear:wear:1.3.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.2")
    implementation("com.google.android.gms:play-services-wearable:18.2.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.9.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.10.2")
    implementation("androidx.wear.watchface:watchface-complications-data-source-ktx:1.2.1")
    implementation("androidx.wear.tiles:tiles:1.4.1")
    implementation("androidx.wear.protolayout:protolayout:1.2.1")
    implementation("androidx.wear.protolayout:protolayout-expression:1.2.1")
    implementation("androidx.concurrent:concurrent-futures:1.2.0")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.15.1")
    testImplementation("androidx.test:core:1.6.1")
    // Tile render previews (see docs/wear-previews). debugImplementation makes AGP generate the
    // renderer's R class for the unit tests; it is not in release builds.
    testImplementation("androidx.wear.tiles:tiles-renderer:1.4.1")
    debugImplementation("androidx.wear.tiles:tiles-renderer:1.4.1")
    // The renderer pulls in Guava's empty ListenableFuture stub; this restores the real class.
    debugImplementation("com.google.guava:guava:33.4.8-android")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.10.2")
}
