pluginManagement {
    repositories { gradlePluginPortal(); mavenCentral() }
    plugins { kotlin("multiplatform") version "2.2.21" }
}
dependencyResolutionManagement { repositories { mavenCentral() } }
rootProject.name = "xnotes-shared"
