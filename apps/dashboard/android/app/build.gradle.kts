plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    // The Flutter Gradle Plugin must be applied after the Android Gradle plugin.
    id("dev.flutter.flutter-gradle-plugin")
}

import java.io.FileInputStream
import java.util.Properties

val droidSim = providers.gradleProperty("droidSim").orNull == "true"
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.example.dashboard"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    defaultConfig {
        applicationId = "org.openci.dashboard.prod"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        if (droidSim) {
            testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        } else {
            testInstrumentationRunner = "pl.leancode.patrol.PatrolJUnitRunner"
            testInstrumentationRunnerArguments["clearPackageData"] = "true"
        }
    }

    if (droidSim) {
        testBuildType = "release"
        sourceSets.getByName("androidTest").java.setSrcDirs(listOf("src/droidsim/java"))
    } else {
        testOptions.execution = "ANDROIDX_TEST_ORCHESTRATOR"
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        release {
            if (droidSim) {
                isMinifyEnabled = false
                isShrinkResources = false
            }
            signingConfig = if (!droidSim && keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11
    }
}

flutter {
    source = "../.."
}

dependencies {
    if (droidSim) {
        implementation("androidx.test:runner:1.7.0")
        implementation("androidx.test:rules:1.7.0")
    } else {
        androidTestUtil("androidx.test:orchestrator:1.5.1")
    }
}
