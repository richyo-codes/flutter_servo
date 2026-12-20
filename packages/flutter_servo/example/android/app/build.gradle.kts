plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val servoAar = providers.environmentVariable("FLUTTER_SERVO_ANDROID_AAR").orNull

dependencies {
    if (servoAar != null) implementation(files(servoAar))
}

android {
    namespace = "ca.richyoung.flutter_servo_browser"
    if (servoAar == null) compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "ca.richyoung.flutter_servo_browser"
        if (servoAar != null) {
            applicationIdSuffix = ".servopreview"
            ndk.abiFilters.clear()
            ndk.abiFilters.add("arm64-v8a")
        }
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Match the native WebView backend's Android API floor explicitly.
        minSdk = if (servoAar == null) 24 else 29
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

extensions.configure<com.android.build.api.dsl.ApplicationExtension> {
    if (servoAar != null) compileSdk { version = release(37) { minorApiLevel = 2 } }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
