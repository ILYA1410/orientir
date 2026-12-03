import java.util.Base64

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val testVariant = providers.gradleProperty("dart-defines").orNull
    ?.split(",")
    ?.filter { it.isNotEmpty() }
    ?.map { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }
    ?.firstOrNull { it.startsWith("ORIENTIR_ANDROID_TEST_VARIANT=") }
    ?.substringAfter("=")
require(testVariant == null || testVariant in setOf("alpha", "live"))

android {
    namespace = "com.example.cam_preview"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "app.orientir.local"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["orientirLabel"] = when (testVariant) {
            "alpha" -> "Ориентир (тест)"
            "live" -> "Ориентир Live (тест)"
            else -> "@string/app_name"
        }
    }

    buildTypes {
        release {
            if (testVariant != null) applicationIdSuffix = ".$testVariant"
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles("proguard-rules.pro")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("com.alphacephei:vosk-android:0.3.75")
    implementation("net.java.dev.jna:jna:5.18.1@aar")
    implementation("com.cloudflare.realtimekit.android-vad:webrtc:2.0.10-cf.6")
}
