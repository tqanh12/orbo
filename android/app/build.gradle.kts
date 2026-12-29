plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

fun env(name: String) = System.getenv(name) ?: ""

android {
    namespace = "app.orbo.android"
    compileSdk = 34
    defaultConfig {
        applicationId = "app.orbo.android"
        minSdk = 24
        targetSdk = 34
        versionCode = (System.getenv("ORBO_VERSION_CODE")?.ifEmpty { null } ?: System.getenv("GITHUB_RUN_NUMBER") ?: "1").toInt()   // official releases pass the test build's number + 1: a test install can be updated by the official one
        versionName = env("ORBO_VERSION").ifEmpty { "1.0" }
        // Update from inside the app (Update.kt, APP_SPEC 2.5): the GitHub release this build follows, set by the workflow that publishes it. Empty = never asks.
        buildConfigField("String", "UPDATE_TAG", "\"${env("ORBO_UPDATE_TAG")}\"")
        buildConfigField("String", "UPDATE_API", "\"${env("ORBO_UPDATE_API").ifEmpty { "https://api.github.com/repos/tqanh12/orbo/releases/tags/" }}\"")
        buildConfigField("String", "UPDATE_FILES", "\"${env("ORBO_UPDATE_FILES").ifEmpty { "https://github.com/tqanh12/orbo/releases/download/" }}\"")
        // Same public project values as the iOS and web builds (CI passes them from GitHub secrets).
        buildConfigField("String", "SUPABASE_URL", "\"${env("SUPABASE_URL").trim().trimEnd('/')}\"")
        buildConfigField("String", "TMDB_KEY", "\"${env("TMDB_KEY").trim()}\"")
        buildConfigField("String", "WETRAKR_CLIENT_ID", "\"${env("WETRAKR_CLIENT_ID").trim()}\"")
        buildConfigField("String", "GOOGLE_WEB_CLIENT_ID", "\"139353072678-go1nm5i7ipcbjem5kbat5n9jrm46v6hv.apps.googleusercontent.com\"")
        buildConfigField("int", "BUILD_NUMBER", (System.getenv("ORBO_VERSION_CODE")?.ifEmpty { null } ?: System.getenv("GITHUB_RUN_NUMBER") ?: "0"))
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }   // no x86 / x86_64 native libs (ML Kit, ...): smaller APK, every phone / TV box is ARM
        buildConfigField("String", "SUPABASE_ANON_KEY", "\"${env("SUPABASE_ANON_KEY").trim()}\"")
    }
    // Two apps from one code base: "phone" (phones + tablets, app.orbo.android) and "tv" (Android TV / Google TV, app.orbo.tv).
    // All logic (account, profiles, add-ons, player, trackers, debrid) lives in src/main; src/tv only holds the 10-foot UI (APP_SPEC 16).
    flavorDimensions += "form"
    productFlavors {
        create("phone") { dimension = "form" }
        create("tv") { dimension = "form"; applicationId = "app.orbo.tv" }
        // Meta Quest 3 / 3S (sideload): the phone app on a big screen in a dark room via Meta Spatial SDK (src/quest)
        create("quest") { dimension = "form"; applicationId = "app.orbo.quest"; minSdk = 34; ndk { abiFilters.clear(); abiFilters += "arm64-v8a" } }
    }
    buildFeatures { compose = true; buildConfig = true }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
    // Signing key comes from the environment (CI: GitHub Secrets). Never commit a keystore or password.
    // Without ORBO_KEYSTORE_FILE (local compile checks) the build falls back to the default debug key.
    val orboKeystore = System.getenv("ORBO_KEYSTORE_FILE")
    if (orboKeystore != null) {
        signingConfigs { create("orbo") { storeFile = file(orboKeystore); storePassword = System.getenv("ORBO_KEYSTORE_PASSWORD"); keyAlias = System.getenv("ORBO_KEY_ALIAS"); keyPassword = System.getenv("ORBO_KEYSTORE_PASSWORD") } }
    }
    lint { checkReleaseBuilds = false; abortOnError = false }   // the TV APK is built as release (smooth); lint must not block it
    buildTypes { debug { signingConfig = signingConfigs.findByName("orbo") }; release { isMinifyEnabled = true; isShrinkResources = true; proguardFiles(getDefaultProguardFile("proguard-android.txt"), "proguard-rules.pro"); signingConfig = signingConfigs.findByName("orbo") } }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.09.00")
    implementation(composeBom)
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.activity:activity-compose:1.9.2")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("androidx.media3:media3-exoplayer:1.4.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.4.1")
    implementation("androidx.media3:media3-ui:1.4.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("androidx.security:security-crypto:1.1.0-alpha06")
    implementation("androidx.work:work-runtime-ktx:2.9.1")
    implementation("androidx.browser:browser:1.8.0")
    implementation("androidx.credentials:credentials:1.3.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.3.0")
    implementation("com.google.android.libraries.identity.googleid:googleid:1.1.1")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.6")
    implementation("dev.chrisbanes.haze:haze:1.0.2")
    implementation("androidx.media3:media3-exoplayer-dash:1.4.1")
    implementation("androidx.media3:media3-datasource-okhttp:1.4.1")
    // Google Cast to Chromecast / Android TV (APP_SPEC 17.5); device list is our own Compose sheet (no AppCompat dialogs)
    implementation("com.google.android.gms:play-services-cast-framework:21.5.0")
    implementation("com.google.mlkit:face-detection:16.1.7")   // hero / picker focal point: faces like iOS Vision
    implementation("androidx.mediarouter:mediarouter:1.7.0")
    // QR codes for the TV sign-in / linking screens
    "tvImplementation"("com.google.zxing:core:3.5.3")
    // Quest: immersive cinema room + panels (Meta Spatial SDK)
    "questImplementation"("com.meta.spatial:meta-spatial-sdk:0.10.1")
    "questImplementation"("com.meta.spatial:meta-spatial-sdk-vr:0.10.1")
    "questImplementation"("com.meta.spatial:meta-spatial-sdk-compose:0.10.1")
    "questImplementation"("com.meta.spatial:meta-spatial-sdk-toolkit:0.10.1")
    "questImplementation"("com.meta.spatial:meta-spatial-sdk-isdk:0.10.1")
    // Android TV home screen "Continue watching" (Watch Next)
    "tvImplementation"("androidx.tvprovider:tvprovider:1.0.0")
}
