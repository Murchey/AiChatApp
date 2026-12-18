plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.aichat.ai_chat"
    // file_picker 等插件要求 compile against API 36，显式指定
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications 需要 core library desugaring
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.aichat.ai_chat"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Public debug identity retained for updates over existing debug installations.
    // 仓库内固定的公开 debug 密钥库，本地与 GitHub Actions 共用同一签名，
    // 保证 CI 产物可以覆盖安装历史 debug 包。
    signingConfigs.getByName("debug") {
        storeFile = rootProject.file("../signing/public-debug.keystore")
        storePassword = "android"
        keyAlias = "androiddebugkey"
        keyPassword = "android"
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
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
    // Android 12+ 启动屏兼容层：避免系统默认图标在 Flutter 自定义开屏前闪现。
    implementation("androidx.core:core-splashscreen:1.0.1")
    // core library desugaring（flutter_local_notifications 依赖 java.time 等 API）
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    
}
