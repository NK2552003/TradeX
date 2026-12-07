import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.Properties
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.nk2552003.alphajournal"
    compileSdk = maxOf(flutter.compileSdkVersion, 36)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.nk2552003.alphajournal"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                val storeFilePath = keystoreProperties.getProperty("storeFile")
                if (!storeFilePath.isNullOrBlank()) {
                    storeFile = file(storeFilePath)
                }
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }

    buildTypes {
        release {
            isDebuggable = false
            isMinifyEnabled = true
            isShrinkResources = true
            // Keep AGP's default SYMBOL_TABLE for Play Store .aab bundles (required
            // by Flutter's bundleRelease apkanalyzer check; Google Play strips
            // BUNDLE-METADATA before delivering APKs to end-user devices).
            ndk {
                debugSymbolLevel = "SYMBOL_TABLE"
            }
            vcsInfo {
                include = false
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // Require a real production keystore in CI release builds unless
            // explicitly opted into local/beta unsigned debug signing.
            val isCi = System.getenv("CI")?.equals("true", ignoreCase = true) == true
            val allowDebugFallback =
                System.getenv("ALLOW_DEBUG_SIGNED_RELEASE")?.equals("true", ignoreCase = true) == true
            if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
            } else if (!isCi || allowDebugFallback) {
                signingConfig = signingConfigs.getByName("debug")
            } else {
                throw GradleException(
                    "Release signing keystore (android/key.properties) is required in CI release builds.",
                )
            }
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation("androidx.activity:activity-ktx:1.13.0")
    implementation("com.google.android.play:review:2.0.2")
}

// Strip embedded R8 proguard.map from the unsigned release .aab right before
// signReleaseBundle runs so the Java/Kotlin de-obfuscation table never leaks
// inside the public GitHub Release .aab. The full R8 mapping remains at
// build/app/outputs/mapping/release/mapping.txt for private CI archiving.
tasks.configureEach {
    if (name == "packageReleaseBundle") {
        doLast {
            outputs.files.files
                .filter { it.isFile && it.extension.equals("aab", ignoreCase = true) }
                .forEach { aabFile ->
                    val stripped = File(aabFile.parentFile, "${aabFile.name}.stripped")
                    ZipFile(aabFile).use { input ->
                        ZipOutputStream(FileOutputStream(stripped).buffered()).use { out ->
                            val entries = input.entries()
                            while (entries.hasMoreElements()) {
                                val entry = entries.nextElement()
                                val entryName = entry.name
                                if (entryName.startsWith("BUNDLE-METADATA/com.android.tools.build.obfuscation/")) {
                                    continue
                                }
                                val copy = ZipEntry(entryName).apply {
                                    time = entry.time
                                    method = entry.method
                                    if (entry.method == ZipEntry.STORED) {
                                        size = entry.size
                                        compressedSize = entry.compressedSize
                                        crc = entry.crc
                                    }
                                    extra = entry.extra
                                    comment = entry.comment
                                }
                                out.putNextEntry(copy)
                                if (!entry.isDirectory) {
                                    input.getInputStream(entry).use { it.copyTo(out) }
                                }
                                out.closeEntry()
                            }
                        }
                    }
                    if (!aabFile.delete() || !stripped.renameTo(aabFile)) {
                        throw GradleException("Failed to replace stripped bundle at ${aabFile.path}")
                    }
                }
        }
    }
}
