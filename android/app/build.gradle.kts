import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android Gradle plugin.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}
val storeFileProp = keystoreProperties.getProperty("storeFile")?.trim().orEmpty()
val storePasswordProp = keystoreProperties.getProperty("storePassword")?.trim().orEmpty()
val keyAliasProp = keystoreProperties.getProperty("keyAlias")?.trim().orEmpty()
val keyPasswordProp = keystoreProperties.getProperty("keyPassword")?.trim().orEmpty()
val storeTypeProp = keystoreProperties.getProperty("storeType")?.trim().orEmpty()
val hasReleaseKeystore =
    keystorePropertiesFile.exists() &&
        storeFileProp.isNotEmpty() &&
        storePasswordProp.isNotEmpty() &&
        keyAliasProp.isNotEmpty() &&
        keyPasswordProp.isNotEmpty() &&
        file(storeFileProp).exists()
val resolvedStoreType = when {
    storeTypeProp.isNotEmpty() -> storeTypeProp
    storeFileProp.endsWith(".p12", ignoreCase = true) ||
        storeFileProp.endsWith(".pfx", ignoreCase = true) -> "PKCS12"
    else -> "JKS"
}

android {
    namespace = "com.customservice.custom_service_app"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.customservice.custom_service_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = file(storeFileProp)
                storeType = resolvedStoreType
                storePassword = storePasswordProp
                keyAlias = keyAliasProp
                keyPassword = keyPasswordProp
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                // 未配置 android/key.properties 时回退 debug 签名，确保 CI 无 Secrets 也可打内测 APK
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.core:core:1.13.1")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
