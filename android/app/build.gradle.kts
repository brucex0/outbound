import com.google.firebase.crashlytics.buildtools.gradle.CrashlyticsExtension
import com.google.gms.googleservices.GoogleServicesPlugin.MissingGoogleServicesStrategy
import com.google.gms.googleservices.GoogleServicesTask
import groovy.json.JsonOutput
import java.nio.file.Files

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.google.services)
    alias(libs.plugins.firebase.crashlytics)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.hilt)
    alias(libs.plugins.ksp)
}

val phoneApplicationId = "com.plainstride.outbound"
val firebaseApplicationId = providers.gradleProperty("PLAINSTRIDE_FIREBASE_APPLICATION_ID").orElse("").get()
val debugFirebaseApplicationId = providers.gradleProperty("PLAINSTRIDE_FIREBASE_DEBUG_APPLICATION_ID")
    .orElse("1:186140050970:android:37ef5d92b7cbcc67a033a3").get()
val firebaseApiKey = providers.gradleProperty("PLAINSTRIDE_FIREBASE_API_KEY").orElse("").get()
val firebaseProjectId = providers.gradleProperty("PLAINSTRIDE_FIREBASE_PROJECT_ID").orElse("").get()
val firebaseMessagingSenderId = providers.gradleProperty("PLAINSTRIDE_FIREBASE_MESSAGING_SENDER_ID")
    .orElse("186140050970").get()
val releaseFirebaseReady = listOf(firebaseApplicationId, firebaseApiKey, firebaseProjectId, firebaseMessagingSenderId)
    .all(String::isNotBlank)
val debugFirebaseReady = listOf(debugFirebaseApplicationId, firebaseApiKey, firebaseProjectId, firebaseMessagingSenderId)
    .all(String::isNotBlank)
val skipCrashlyticsMappingUpload = providers.gradleProperty("PLAINSTRIDE_SKIP_CRASHLYTICS_MAPPING_UPLOAD")
    .map(String::toBooleanStrict).getOrElse(false)
val crashlyticsTestEnabled = providers.gradleProperty("PLAINSTRIDE_CRASHLYTICS_TEST")
    .map(String::toBooleanStrict).getOrElse(false)

check(!crashlyticsTestEnabled || debugFirebaseReady) { "The Crashlytics test needs the Debug Firebase configuration." }

googleServices {
    missingGoogleServicesStrategy = MissingGoogleServicesStrategy.IGNORE
}

// The release upload task uses the app ID emitted by Google Services. Generate its input from
// the same properties as the existing Firebase setup so the runtime and mapping IDs stay aligned.
val releaseGoogleServicesFile = layout.buildDirectory.file("generated/firebase/release/google-services.json")
val generateReleaseGoogleServices = tasks.register("generateReleaseGoogleServices") {
    val destination = releaseGoogleServicesFile
    val configuration = JsonOutput.toJson(
        mapOf(
            "project_info" to mapOf("project_number" to firebaseMessagingSenderId, "project_id" to firebaseProjectId),
            "client" to listOf(
                mapOf(
                    "client_info" to mapOf(
                        "mobilesdk_app_id" to firebaseApplicationId,
                        "android_client_info" to mapOf("package_name" to phoneApplicationId),
                    ),
                    "api_key" to listOf(mapOf("current_key" to firebaseApiKey)),
                ),
            ),
        ),
    )
    inputs.property("configuration", configuration)
    outputs.file(destination)
    doLast {
        val output = destination.get().asFile
        output.parentFile.mkdirs()
        output.writeText(configuration)
    }
}

androidComponents {
    onVariants { variant ->
        val variantName = variant.name.replaceFirstChar(Char::uppercaseChar)
        tasks.named<GoogleServicesTask>("process${variantName}GoogleServices") {
            if (variant.buildType == "release" && releaseFirebaseReady) {
                dependsOn(generateReleaseGoogleServices)
                googleServicesJsonFiles.set(listOf(releaseGoogleServicesFile.get().asFile))
            } else {
                // Google Services leaves old outputs in place when it ignores a missing config.
                googleServicesJsonFiles.set(emptyList())
                val generatedResources = outputDirectory
                val generatedAppId = gmpAppId
                doLast {
                    check(generatedResources.get().asFile.deleteRecursively()) { "Could not clear generated Firebase resources." }
                    Files.deleteIfExists(generatedAppId.get().asFile.toPath())
                }
            }
        }
    }
}

android {
    namespace = "com.plainstride.outbound"
    compileSdk = 36
    compileSdkMinor = 1

    defaultConfig {
        applicationId = phoneApplicationId
        minSdk = 26
        targetSdk = 36
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        versionCode = providers.environmentVariable("PLAINSTRIDE_VERSION_CODE").orElse("1").get().toInt()
        versionName = providers.environmentVariable("PLAINSTRIDE_VERSION_NAME").orElse("1.0").get()
        buildConfigField("String", "API_BASE_URL", "\"https://outbound-api-186140050970.us-central1.run.app\"")
        buildConfigField("boolean", "DEBUG_IDENTITY_ENABLED", "false")
        val googleServerClientId = providers.gradleProperty("PLAINSTRIDE_GOOGLE_SERVER_CLIENT_ID").orElse("")
        buildConfigField("String", "GOOGLE_SERVER_CLIENT_ID", "\"${googleServerClientId.get()}\"")
        buildConfigField("String", "FIREBASE_APPLICATION_ID", "\"$firebaseApplicationId\"")
        buildConfigField("String", "FIREBASE_API_KEY", "\"$firebaseApiKey\"")
        buildConfigField("String", "FIREBASE_PROJECT_ID", "\"$firebaseProjectId\"")
        manifestPlaceholders["crashlyticsCollectionEnabled"] = false
        val spotifyClientId = providers.gradleProperty("PLAINSTRIDE_SPOTIFY_CLIENT_ID").orElse("")
        buildConfigField("String", "SPOTIFY_CLIENT_ID", "\"${spotifyClientId.get()}\"")
        buildConfigField("String", "SPOTIFY_REDIRECT_URI", "\"com.plainstride.outbound://spotify-callback\"")
        val revenueCatPublicSdkKey = providers.gradleProperty("PLAINSTRIDE_REVENUECAT_PUBLIC_SDK_KEY").orElse("")
        buildConfigField("String", "REVENUECAT_PUBLIC_SDK_KEY", "\"${revenueCatPublicSdkKey.get()}\"")
        manifestPlaceholders["usesCleartextTraffic"] = "false"
        manifestPlaceholders["appLabel"] = "Plainstride"
        manifestPlaceholders["appAuthRedirectScheme"] = "com.plainstride.outbound"
        val mapsApiKey = providers.gradleProperty("PLAINSTRIDE_MAPS_API_KEY").orElse("")
        manifestPlaceholders["mapsApiKey"] = mapsApiKey.get()
    }

    val releaseStoreFile = providers.environmentVariable("PLAINSTRIDE_ANDROID_KEYSTORE_PATH")
    val releaseStorePassword = providers.environmentVariable("PLAINSTRIDE_ANDROID_KEYSTORE_PASSWORD")
    val releaseKeyAlias = providers.environmentVariable("PLAINSTRIDE_ANDROID_KEY_ALIAS")
    val releaseKeyPassword = providers.environmentVariable("PLAINSTRIDE_ANDROID_KEY_PASSWORD")
    val releaseSigningReady = listOf(releaseStoreFile, releaseStorePassword, releaseKeyAlias, releaseKeyPassword).all { it.isPresent && it.get().isNotBlank() } && file(releaseStoreFile.orNull.orEmpty()).isFile
    signingConfigs {
        if (releaseSigningReady) create("release") {
            storeFile = file(releaseStoreFile.get())
            storePassword = releaseStorePassword.get()
            keyAlias = releaseKeyAlias.get()
            keyPassword = releaseKeyPassword.get()
            enableV1Signing = true
            enableV2Signing = true
            enableV3Signing = true
            enableV4Signing = true
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
            val debugApiBaseUrl = providers.gradleProperty("PLAINSTRIDE_DEBUG_API_BASE_URL")
                .orElse("https://outbound-api-186140050970.us-central1.run.app")
            buildConfigField("String", "API_BASE_URL", "\"${debugApiBaseUrl.get()}\"")
            buildConfigField("boolean", "DEBUG_IDENTITY_ENABLED", "true")
            buildConfigField("String", "FIREBASE_APPLICATION_ID", "\"$debugFirebaseApplicationId\"")
            resValue("string", "google_app_id", debugFirebaseApplicationId)
            resValue("string", "google_api_key", firebaseApiKey)
            resValue("string", "project_id", firebaseProjectId)
            resValue("string", "gcm_defaultSenderId", firebaseMessagingSenderId)
            manifestPlaceholders["crashlyticsCollectionEnabled"] = debugFirebaseReady
            manifestPlaceholders["crashlyticsTestEnabled"] = crashlyticsTestEnabled
            val debugRevenueCatPublicSdkKey = providers.gradleProperty("PLAINSTRIDE_REVENUECAT_DEBUG_PUBLIC_SDK_KEY")
                .orElse("test_MnITpspzmjJgKDrvApGBIsSKlWs")
            buildConfigField("String", "REVENUECAT_PUBLIC_SDK_KEY", "\"${debugRevenueCatPublicSdkKey.get()}\"")
            manifestPlaceholders["usesCleartextTraffic"] = "true"
            manifestPlaceholders["appLabel"] = "PlainstrideD"
        }
        create("navigationTest") {
            initWith(getByName("debug"))
            matchingFallbacks += "debug"
            applicationIdSuffix = ".navigationtest"
            buildConfigField("String", "API_BASE_URL", "\"http://127.0.0.1:18787/\"")
            listOf("FIREBASE_APPLICATION_ID", "FIREBASE_API_KEY", "FIREBASE_PROJECT_ID", "REVENUECAT_PUBLIC_SDK_KEY").forEach {
                buildConfigField("String", it, "\"\"")
            }
            listOf("google_app_id", "google_api_key", "project_id", "gcm_defaultSenderId").forEach { resValue("string", it, "") }
            manifestPlaceholders["crashlyticsCollectionEnabled"] = false
            manifestPlaceholders["appLabel"] = "Plainstride Navigation Fixtures"
            manifestPlaceholders["mapsApiKey"] = ""
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            manifestPlaceholders["crashlyticsCollectionEnabled"] = releaseFirebaseReady
            configure<CrashlyticsExtension> {
                mappingFileUploadEnabled = releaseFirebaseReady && !skipCrashlyticsMappingUpload
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            if (releaseSigningReady) signingConfig = signingConfigs.getByName("release")
            isDebuggable = false
            isJniDebuggable = false
        }
    }

    testBuildType = "navigationTest"

    buildFeatures {
        buildConfig = true
        compose = true
        resValues = true
    }

    packaging.resources.excludes += "/META-INF/{AL2.0,LGPL2.1}"
}

tasks.register("verifyPlayReleaseConfiguration") {
    group = "verification"
    val firebaseReady = releaseFirebaseReady
    val mappingUploadEnabled = !skipCrashlyticsMappingUpload
    doLast {
        val versionCode = providers.environmentVariable("PLAINSTRIDE_VERSION_CODE").orNull?.toIntOrNull()
        check(versionCode != null && versionCode > 0) { "A positive PLAINSTRIDE_VERSION_CODE is required for Play artifacts." }
        check(!providers.environmentVariable("PLAINSTRIDE_VERSION_NAME").orNull.isNullOrBlank()) { "PLAINSTRIDE_VERSION_NAME is required for Play artifacts." }
        check(listOf("PLAINSTRIDE_ANDROID_KEYSTORE_PATH", "PLAINSTRIDE_ANDROID_KEYSTORE_PASSWORD", "PLAINSTRIDE_ANDROID_KEY_ALIAS", "PLAINSTRIDE_ANDROID_KEY_PASSWORD").all { !providers.environmentVariable(it).orNull.isNullOrBlank() }) { "All Plainstride Android upload-signing variables are required for Play artifacts." }
        check(file(providers.environmentVariable("PLAINSTRIDE_ANDROID_KEYSTORE_PATH").get()).isFile) { "PLAINSTRIDE_ANDROID_KEYSTORE_PATH must point to a readable keystore." }
        check(!providers.gradleProperty("PLAINSTRIDE_MAPS_API_KEY").orNull.isNullOrBlank()) { "PLAINSTRIDE_MAPS_API_KEY is required for Play artifacts." }
        check(!providers.gradleProperty("PLAINSTRIDE_GOOGLE_SERVER_CLIENT_ID").orNull.isNullOrBlank()) { "PLAINSTRIDE_GOOGLE_SERVER_CLIENT_ID is required for Play artifacts." }
        check(firebaseReady) { "Firebase application ID, API key, project ID, and sender ID are required for Play artifacts." }
        check(mappingUploadEnabled) { "Crashlytics mapping upload is required for Play artifacts." }
        val revenueCatKey = providers.gradleProperty("PLAINSTRIDE_REVENUECAT_PUBLIC_SDK_KEY").orNull
        check(!revenueCatKey.isNullOrBlank() && !revenueCatKey.startsWith("test_")) { "A production Google RevenueCat SDK key is required for Play artifacts." }
    }
}

tasks.matching { it.name == "bundleRelease" }.configureEach {
    dependsOn("verifyPlayReleaseConfiguration")
}

dependencies {
    implementation("com.google.android.play:review:2.0.2")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.10.2")
    implementation(project(":core:analytics"))
    implementation(project(":core:assistant"))
    implementation(project(":core:auth"))
    implementation(project(":core:database"))
    implementation(project(":core:data"))
    implementation(project(":core:designsystem"))
    implementation(project(":core:location"))
    implementation(project(":core:media"))
    implementation(project(":core:music"))
    implementation(project(":core:model"))
    implementation(project(":core:network"))
    implementation(project(":core:weather"))
    implementation(project(":feature:onboarding"))
    implementation(project(":feature:activity"))
    implementation(project(":feature:assistant"))
    implementation(project(":feature:community"))
    implementation(project(":feature:health"))
    implementation(project(":feature:livecoach"))
    implementation(project(":feature:recording"))
    implementation(project(":feature:progress"))
    implementation(project(":feature:social"))
    implementation(project(":feature:safety"))
    implementation(project(":feature:settings"))
    implementation(project(":feature:today"))

    implementation(platform(libs.compose.bom))
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.hilt.navigation.compose)
    implementation(libs.androidx.navigation.compose)
    implementation(libs.hilt.android)
    ksp(libs.hilt.compiler)
    implementation(libs.compose.material3)
    implementation(libs.compose.material.icons.extended)
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.tooling.preview)
    implementation(libs.androidx.credentials)
    implementation(libs.androidx.credentials.play.services.auth)
    implementation(libs.googleid)
    implementation(libs.retrofit.core)
    implementation(libs.okhttp)
    implementation(libs.okhttp.logging)
    implementation(libs.play.services.wearable)
    implementation(libs.kotlinx.coroutines.play.services)
    implementation(libs.play.services.location)
    implementation(platform(libs.firebase.bom))
    implementation(libs.firebase.analytics)
    debugImplementation(libs.firebase.crashlytics)
    releaseImplementation(libs.firebase.crashlytics)
    implementation(libs.firebase.messaging)
    implementation(libs.appauth)
    implementation(libs.revenuecat.purchases)
    implementation(libs.revenuecat.purchases.ui)
    implementation(libs.androidx.work.runtime)
    implementation(libs.androidx.health.connect)
    implementation(libs.androidx.hilt.work)
    ksp(libs.androidx.hilt.compiler)
    androidTestImplementation(platform(libs.compose.bom))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation(libs.androidx.test.uiautomator)
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.espresso:espresso-core:3.7.0")
    androidTestImplementation("androidx.test:core-ktx:1.7.0")
    androidTestImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
    debugImplementation(libs.compose.ui.tooling)
}
