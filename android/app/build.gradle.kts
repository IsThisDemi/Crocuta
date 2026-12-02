plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.riccardo.crocuta"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // The same identifier as the iPhone app.
        applicationId = "dev.riccardo.demuslike"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // media_kit, ONNX Runtime and the PO Token WebView: Android 7 and up.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // arm64 only: every phone of recent years. The native libraries
    // (ONNX Runtime from Maven, libmpv) would also arrive for armv7 and
    // x86_64, and on their own were worth a third of the APK. Excluded here
    // and not with abiFilters, which Flutter's plugin overwrites.
    packaging {
        jniLibs {
            excludes += listOf("lib/armeabi-v7a/**", "lib/x86_64/**", "lib/x86/**")
        }
    }

    buildTypes {
        release {
            // Signed with the debug keys: the app is installed by hand (adb,
            // or the APK copied to the phone), it doesn't go through a store.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // The embossed covers: the subject lifted off the background
    // (SubjectLifter.kt). The model is downloaded by Google Play services,
    // it doesn't weigh on the APK.
    implementation("com.google.android.gms:play-services-mlkit-subject-segmentation:16.0.0-beta1")
    // Notification, lock screen and headphone buttons (NowPlaying.kt).
    implementation("androidx.media3:media3-session:1.8.0")
}
