plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.galla_pro"

    compileSdk = 36

    ndkVersion = flutter.ndkVersion

    defaultConfig {
        applicationId = "com.example.galla_pro"

        // Firebase auth 6 / local_auth need 23+. Phone is Android 8.1, so this is fine.
        minSdk = 23

        targetSdk = 36

        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // No abiFilters on purpose: Flutter includes armeabi-v7a, arm64-v8a and x86_64 itself.
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    buildTypes {
        release {
            // Local release APK build works with debug signing
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

flutter {
    source = "../.."
}