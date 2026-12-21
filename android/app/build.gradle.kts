import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// android/release.properties: your own upload key (see below), git-ignored.
// An environment variable set from a missing GitHub secret is empty, not
// absent, so empty counts as not set.
fun env(name: String): String? = System.getenv(name)?.takeIf { it.isNotBlank() }
val releaseProps = Properties().apply {
    val f = rootProject.file("release.properties")
    if (f.exists()) f.inputStream().use { stream -> load(stream) }
}

android {
    namespace = "com.backslash.echo"
    // flutter_local_notifications and androidx.core need API 37 to compile
    // against; this doesn't change which phones Echo runs on.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications needs newer Java APIs on old Android.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.backslash.echo"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // An upload key: android/release.properties and the keystore it names
    // (both git-ignored), or the LOCAL_AI_UPLOAD_* environment variables,
    // which win if they're set. Without either, release builds fall back to
    // the debug key: fine for sideloading, refused by Play.
    val uploadStoreFile = env("LOCAL_AI_UPLOAD_STORE_FILE")
        ?: releaseProps.getProperty("storeFile")?.let { rootProject.file(it).path }
    signingConfigs {
        if (uploadStoreFile != null) {
            create("upload") {
                storeFile = file(uploadStoreFile)
                storePassword = env("LOCAL_AI_UPLOAD_STORE_PASSWORD")
                    ?: releaseProps.getProperty("storePassword")
                keyAlias = env("LOCAL_AI_UPLOAD_KEY_ALIAS")
                    ?: releaseProps.getProperty("keyAlias")
                keyPassword = env("LOCAL_AI_UPLOAD_KEY_PASSWORD")
                    ?: releaseProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("upload")
                ?: signingConfigs.getByName("debug")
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
