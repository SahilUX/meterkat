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

if (System.getProperty("os.name").startsWith("Linux")) {
    tasks.matching { it.name == "createReleaseDistributable" }.configureEach {
        doLast {
            // Compose's resource copy drops executable modes from the staged interpreter.
            val python = layout.buildDirectory.file(
                "compose/binaries/main-release/app/Meterkat/lib/app/resources/python/bin/python3",
            ).get().asFile
            check(python.isFile && python.setExecutable(true, false)) {
                "The bundled Python interpreter could not be made executable"
            }
        }
    }
}
