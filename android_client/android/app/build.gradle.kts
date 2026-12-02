import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

val privateSigning = System.getenv("DESKCONTROL_SIGNING_PROPERTIES")?.let(::File)
    ?: rootProject.file("key.properties")
val signing = Properties().apply {
    if (privateSigning.isFile) privateSigning.inputStream().use { load(it) }
}

android {
    namespace = "com.deskcontrol.desk_control"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = JavaVersion.VERSION_17.toString() }
    defaultConfig {
        applicationId = "com.deskcontrol.desk_control"
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }
    if (privateSigning.isFile) {
        signingConfigs.create("production") {
            val store = File(checkNotNull(signing.getProperty("storeFile")))
            storeFile = if (store.isAbsolute) store else File(privateSigning.parentFile, store.path)
            storePassword = checkNotNull(signing.getProperty("storePassword"))
            keyAlias = checkNotNull(signing.getProperty("keyAlias"))
            keyPassword = checkNotNull(signing.getProperty("keyPassword"))
        }
        buildTypes.getByName("release").signingConfig = signingConfigs.getByName("production")
    }
}

dependencies {
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    implementation("com.google.zxing:core:3.5.4")
}

flutter { source = "../.." }
