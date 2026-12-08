plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}
android {
    namespace = "io.github.lianghsun.slidepen"
    compileSdk = 35
    defaultConfig {
        applicationId = "io.github.lianghsun.slidepen"
        minSdk = 30
        targetSdk = 35
        versionCode = 2
        versionName = "0.2.0"
    }
    // Release signing comes from env vars (CI secrets). Without them, release builds use the debug key.
    val ks = System.getenv("SLIDEPEN_KEYSTORE")
    signingConfigs {
        if (ks != null) create("release") {
            storeFile = file(ks)
            storePassword = System.getenv("SLIDEPEN_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("SLIDEPEN_KEY_ALIAS") ?: "slidepen"
            keyPassword = System.getenv("SLIDEPEN_KEY_PASSWORD") ?: System.getenv("SLIDEPEN_KEYSTORE_PASSWORD")
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = if (ks != null) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}
dependencies {
    implementation("androidx.graphics:graphics-core:1.0.2")
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
}
