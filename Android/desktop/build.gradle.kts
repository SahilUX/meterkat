import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("org.jetbrains.kotlin.jvm")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.compose")
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }

dependencies {
    implementation(project(":usage"))
    implementation(compose.desktop.currentOs)
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-swing:1.10.2")
}

sourceSets.main {
    resources.srcDir("../app/src/main/res/font")
}

compose.desktop {
    application {
        mainClass = "com.sahil.meterkat.desktop.MainKt"
        jvmArgs += listOf("-Xms16m", "-Xmx96m", "-XX:+UseSerialGC")
        nativeDistributions {
            packageName = "Meterkat"
            packageVersion = "0.1.0"
            modules("java.desktop", "java.logging", "jdk.unsupported")
            appResourcesRootDir.set(layout.buildDirectory.dir("bundled-resources"))
        }
    }
}
