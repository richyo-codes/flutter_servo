group = "ca.richyoung.flutter_servo"
version = "1.0-SNAPSHOT"

plugins {
    id("com.android.library")
}

val servoAar = providers.environmentVariable("FLUTTER_SERVO_ANDROID_AAR").orNull

android {
    namespace = "ca.richyoung.flutter_servo"
    if (servoAar == null) compileSdk = flutter.compileSdkVersion
    defaultConfig { minSdk = if (servoAar == null) 24 else 29 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

extensions.configure<com.android.build.api.dsl.LibraryExtension> {
    if (servoAar != null) compileSdk { version = release(37) { minorApiLevel = 2 } }
    sourceSets.getByName("main").java.srcDir(
        if (servoAar == null) "src/webview/java" else "src/servo/java"
    )
}

dependencies {
    if (servoAar != null) compileOnly(files(servoAar))
    implementation(project(":webview_flutter_android"))
}
