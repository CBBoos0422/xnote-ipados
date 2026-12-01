plugins { kotlin("multiplatform") }

// Android 根构建和独立 Apple 构建使用同一源码；正式路径不生成 Kotlin 文件。
layout.buildDirectory.set(file("../tmp/shared-core-build"))
tasks.withType<JavaCompile>().configureEach {
    sourceCompatibility = "17"
    targetCompatibility = "17"
}
kotlin {
    jvmToolchain(21)
    jvm { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }
    macosArm64 { binaries.framework { baseName = "XNotesCore"; isStatic = true } }
    macosX64 { binaries.framework { baseName = "XNotesCore"; isStatic = true } }
    iosArm64 { binaries.framework { baseName = "XNotesCore"; isStatic = true } }
    iosSimulatorArm64 { binaries.framework { baseName = "XNotesCore"; isStatic = true } }
    iosX64 { binaries.framework { baseName = "XNotesCore"; isStatic = true } }
    sourceSets { commonTest.dependencies { implementation(kotlin("test")) } }
}
