plugins {
    id("com.android.application")
}

android {
    namespace = "com.litebridge.android"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.litebridge.android"
        minSdk = 33
        targetSdk = 36
        versionCode = 9
        versionName = "0.6.1"
    }

    // Release builds sign with the key named by LITEBRIDGE_KEYSTORE (password in LITEBRIDGE_KEYSTORE_PASSWORD).
    // Without it they fall back to the debug key, which is fine for local testing but not for a release.
    val releaseKeystore = System.getenv("LITEBRIDGE_KEYSTORE")?.let(::file)
    signingConfigs {
        if (releaseKeystore != null) {
            create("release") {
                storeFile = releaseKeystore
                storePassword = System.getenv("LITEBRIDGE_KEYSTORE_PASSWORD")
                keyAlias = "litebridge"
                keyPassword = System.getenv("LITEBRIDGE_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    buildFeatures {
        aidl = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("dev.rikka.shizuku:api:13.1.5")
    implementation("dev.rikka.shizuku:provider:13.1.5")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
