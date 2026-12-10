import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePath = System.getenv("SOM_ANDROID_KEYSTORE_PATH")?.trim().orEmpty()
val keystorePassword = System.getenv("SOM_ANDROID_KEYSTORE_PASSWORD").orEmpty()
val keyAliasEnv = System.getenv("SOM_ANDROID_KEY_ALIAS")?.trim().orEmpty()
val keyPasswordEnv = System.getenv("SOM_ANDROID_KEY_PASSWORD").orEmpty()

val isCi = System.getenv("CI")?.equals("true", ignoreCase = true) == true
val requireReleaseSigning = System.getenv("SOM_REQUIRE_RELEASE_SIGNING")
    ?.let { it == "1" || it.equals("true", ignoreCase = true) } == true

val missingSigningEnv = buildList {
    if (keystorePath.isEmpty()) add("SOM_ANDROID_KEYSTORE_PATH")
    if (keystorePassword.isEmpty()) add("SOM_ANDROID_KEYSTORE_PASSWORD")
    if (keyAliasEnv.isEmpty()) add("SOM_ANDROID_KEY_ALIAS")
    if (keyPasswordEnv.isEmpty()) add("SOM_ANDROID_KEY_PASSWORD")
}
val keystoreFile = if (keystorePath.isNotEmpty()) file(keystorePath) else null
val hasAllSigningInputs =
    missingSigningEnv.isEmpty() && keystoreFile != null && keystoreFile.isFile

fun verifyReleaseSigningOrThrow() {
    if (missingSigningEnv.isNotEmpty()) {
        throw GradleException(
            "Release signing required (CI=true or SOM_REQUIRE_RELEASE_SIGNING=1), " +
                "but missing environment variables: ${missingSigningEnv.joinToString(", ")}"
        )
    }
    if (keystoreFile == null || !keystoreFile.isFile) {
        throw GradleException(
            "Release signing required, but keystore file not found at SOM_ANDROID_KEYSTORE_PATH=$keystorePath"
        )
    }
}

if (requireReleaseSigning) {
    verifyReleaseSigningOrThrow()
}
if (isCi) {
    gradle.taskGraph.whenReady {
        val runsReleaseTask = allTasks.any { task ->
            task.project == project &&
                task.name.contains("Release") &&
                !task.name.contains("Test")
        }
        if (runsReleaseTask) {
            verifyReleaseSigningOrThrow()
        }
    }
}

android {
    namespace = "io.github.stateofme"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.stateofme"
        minSdk = 26
        targetSdk = 35
        versionCode = 1900
        versionName = "0.19.0"
    }

    signingConfigs {
        if (hasAllSigningInputs) {
            create("release") {
                storeFile = keystoreFile
                storePassword = keystorePassword
                keyAlias = keyAliasEnv
                keyPassword = keyPasswordEnv
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            signingConfig = if (hasAllSigningInputs) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation(project(":collector"))
    implementation("androidx.core:core:1.15.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
}

flutter {
    source = "../.."
}
