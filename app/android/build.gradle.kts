buildscript {
    if (file("app/google-services.json").exists()) {
        repositories {
            google()
            mavenCentral()
        }
        dependencies {
            classpath("com.google.gms:google-services:4.4.2")
        }
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Some plugins pin their own compileSdk below what the androidx libraries they
// pull in require (fluttertoast 8.2.14 pins 33; androidx needs 34+), failing the
// AAR metadata check. Bump any such plugin module to the app's compileSdk 36.
// Must be registered before evaluationDependsOn(":app") below: that call
// evaluates :app immediately, and Gradle 9 rejects afterEvaluate on an
// already-evaluated project.
subprojects {
    afterEvaluate {
        val androidExt = extensions.findByName("android")
        if (androidExt is com.android.build.gradle.LibraryExtension &&
            (androidExt.compileSdk ?: 0) < 34
        ) {
            androidExt.compileSdk = 36
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
