import java.net.URI

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

// The default relay is a reserved `.invalid` host so a build never talks to a real server by
// accident; pass -Pdewee.relayBaseUrl=https://staging.app.dewee.sh/api/client/v1/ for a staging
// build (the redirect must be on the host serving the sign-in). A release build refuses the
// placeholder; its relay and redirect are the owner's to supply and are never committed here.
// The mobile OAuth client is the Gateway's public PKCE client `dewee-android` with the claimed
// https App Link redirect below (nextlevelbuilder/dewee 3629c47, staging only). The server binds
// its tokens to the audience `dewee-client:dewee-android`; tokens are opaque to the app, which never
// sends or checks the audience. The signing certificate fingerprint belongs to the server's
// assetlinks.json (owner-configured, 404 until then) and to release signing, never to this file.
val relayBaseUrlSetting = providers.gradleProperty("dewee.relayBaseUrl")
    .orElse("https://relay.staging.invalid/api/client/v1/")
val oauthClientIdSetting = providers.gradleProperty("dewee.oauthClientId").orElse("dewee-android")
val oauthRedirectUriSetting = providers.gradleProperty("dewee.oauthRedirectUri")
    .orElse("https://staging.app.dewee.sh/oauth/client/android/callback")
// The App Link intent filter in AndroidManifest.xml claims exactly the redirect's host and path.
val oauthRedirect: URI? = oauthRedirectUriSetting.get().takeIf { it.isNotBlank() }?.let(::URI)

val uploadKey: Map<String, String?> = listOf("KEYSTORE_FILE", "KEYSTORE_PASSWORD", "KEY_ALIAS", "KEY_PASSWORD")
    .associateWith { providers.environmentVariable("DEWEE_ANDROID_UPLOAD_$it").orNull }

android {
    namespace = "com.nextlevelbuilder.dewee"
    compileSdk {
        // Compose 1.13 needs the 37.1 minor SDK.
        version = release(37) { minorApiLevel = 1 }
    }

    defaultConfig {
        applicationId = "com.nextlevelbuilder.dewee"
        minSdk = 26
        targetSdk = 37
        // Two digits each for minor, patch and upload: 1.0.0 upload 1. Raise it for every upload;
        // Play refuses a version code it has seen.
        versionCode = 1_00_00_01
        versionName = "1.0.0"

        buildConfigField("String", "RELAY_BASE_URL", "\"${relayBaseUrlSetting.get()}\"")
        buildConfigField("String", "OAUTH_CLIENT_ID", "\"${oauthClientIdSetting.get()}\"")
        buildConfigField("String", "OAUTH_REDIRECT_URI", "\"${oauthRedirectUriSetting.get()}\"")
        // Without a redirect the filter points at a reserved host that never verifies.
        manifestPlaceholders["oauthRedirectHost"] = oauthRedirect?.host ?: "app-link.invalid"
        manifestPlaceholders["oauthRedirectPath"] = oauthRedirect?.path?.takeIf { it.isNotEmpty() } ?: "/unused"
    }

    // Staging signing: a staging-only key (never Play's upload or app-signing key) whose SHA-256 the
    // staging assetlinks.json names. CI supplies it from GitHub environment secrets; locally it comes
    // from the owner's vault. Without these variables the staging build stays unsigned, so PR and
    // local builds need no secrets.
    val stagingKeystore = providers.environmentVariable("DEWEE_ANDROID_STAGING_KEYSTORE_FILE").orNull
    val stagingKeystorePassword = providers.environmentVariable("DEWEE_ANDROID_STAGING_KEYSTORE_PASSWORD").orNull
    val stagingSigning = if (!stagingKeystore.isNullOrBlank() && !stagingKeystorePassword.isNullOrBlank()) {
        signingConfigs.create("staging") {
            storeFile = file(stagingKeystore)
            storeType = "pkcs12"
            storePassword = stagingKeystorePassword
            keyAlias = "dewee-staging"
            keyPassword = stagingKeystorePassword
        }
    } else {
        null
    }

    // Play upload signing, from environment variables only. Without them a release stays unsigned; a
    // partial set, or the staging key, stops the build (checkReleaseConfiguration).
    val uploadSigning = if (uploadKey.values.all { !it.isNullOrBlank() }) {
        signingConfigs.create("upload") {
            storeFile = file(uploadKey.getValue("KEYSTORE_FILE")!!)
            storePassword = uploadKey.getValue("KEYSTORE_PASSWORD")
            keyAlias = uploadKey.getValue("KEY_ALIAS")
            keyPassword = uploadKey.getValue("KEY_PASSWORD")
        }
    } else {
        null
    }

    buildTypes {
        debug {
            isMinifyEnabled = false
        }
        release {
            isDebuggable = false
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = uploadSigning
        }
        create("staging") {
            // Release-like build for staging devices; Play release signing stays separate.
            isDebuggable = false
            isMinifyEnabled = false
            signingConfig = stagingSigning
            matchingFallbacks += listOf("release")
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        // Robolectric draws the real screens with the app's own resources.
        unitTests.isIncludeAndroidResources = true
    }

    lint {
        abortOnError = true
        warningsAsErrors = false
        checkDependencies = true
    }
}

/** Stops a release build whose server settings or signing cannot work. Prints no secret. */
abstract class CheckReleaseConfiguration : DefaultTask() {
    @get:Input abstract val relayBaseUrl: Property<String>
    @get:Input abstract val oauthClientId: Property<String>
    @get:Input abstract val oauthRedirectUri: Property<String>
    @get:Input abstract val allowPlaceholderRelay: Property<Boolean>
    @get:Input abstract val missingUploadVariables: ListProperty<String>
    @get:Input abstract val signsForUpload: Property<Boolean>
    @get:Input abstract val usesStagingKey: Property<Boolean>

    @TaskAction
    fun check() {
        val problems = mutableListOf<String>()
        val relay = runCatching { URI(relayBaseUrl.get()) }.getOrNull()
        val redirect = runCatching { URI(oauthRedirectUri.get()) }.getOrNull()
        val relayHost = relay?.host?.lowercase()?.trimEnd('.')
        // The app refuses to start on a base URL without the final slash.
        if (relay?.scheme != "https" || relayHost == null || relay.rawPath != "/api/client/v1/" ||
            relay.rawUserInfo != null || relay.rawQuery != null || relay.rawFragment != null
        ) {
            problems += "dewee.relayBaseUrl must be https://<host>/api/client/v1/ with the final slash."
        }
        // The only path the server accepts for this client.
        if (redirect?.scheme != "https" || redirect.host == null || redirect.rawPath != "/oauth/client/android/callback" ||
            redirect.rawUserInfo != null || redirect.rawQuery != null || redirect.rawFragment != null
        ) {
            problems += "dewee.oauthRedirectUri must be https://<host>/oauth/client/android/callback."
        }
        if (oauthClientId.get().isBlank()) problems += "dewee.oauthClientId is empty."
        if (relayHost == "invalid" || relayHost?.endsWith(".invalid") == true) {
            if (allowPlaceholderRelay.get() && signsForUpload.get()) {
                problems += "A release signed for upload cannot keep the placeholder relay."
            } else if (allowPlaceholderRelay.get()) {
                logger.warn("This release keeps the placeholder relay and cannot reach any server. Never distribute it.")
            } else {
                problems += "The relay is still the .invalid placeholder. Pass -Pdewee.relayBaseUrl and " +
                    "-Pdewee.oauthRedirectUri, or -Pdewee.allowPlaceholderRelay=true for a local check."
            }
        } else if (relayHost != null && relayHost != redirect?.host?.lowercase()) {
            problems += "The relay host and the sign-in redirect host differ, so sign-in cannot return to the app."
        } else if (relayHost?.startsWith("staging.") == true) {
            logger.warn("This release talks to a staging server.")
        }
        if (missingUploadVariables.get().isNotEmpty()) {
            problems += "Upload signing is only partly configured. Missing: ${missingUploadVariables.get().joinToString()}."
        }
        if (usesStagingKey.get()) problems += "A release is never signed with the staging key."
        if (problems.isNotEmpty()) throw GradleException("Release configuration:\n- " + problems.joinToString("\n- "))
    }
}

val checkReleaseConfiguration = tasks.register<CheckReleaseConfiguration>("checkReleaseConfiguration") {
    group = "verification"
    description = "Checks the relay, sign-in redirect and upload signing of a release build."
    relayBaseUrl = relayBaseUrlSetting
    oauthClientId = oauthClientIdSetting
    oauthRedirectUri = oauthRedirectUriSetting
    allowPlaceholderRelay = providers.gradleProperty("dewee.allowPlaceholderRelay").map { it == "true" }.orElse(false)
    val missing = uploadKey.filterValues { it.isNullOrBlank() }.keys.map { "DEWEE_ANDROID_UPLOAD_$it" }
    missingUploadVariables.set(if (missing.size == uploadKey.size) emptyList() else missing)
    signsForUpload.set(missing.isEmpty())
    val stagingKeystore = providers.environmentVariable("DEWEE_ANDROID_STAGING_KEYSTORE_FILE").orNull
    val uploadKeystore = uploadKey["KEYSTORE_FILE"]
    usesStagingKey.set(
        uploadKey["KEY_ALIAS"] == "dewee-staging" || (!uploadKeystore.isNullOrBlank() && uploadKeystore == stagingKeystore),
    )
}

// Only the steps that make a release artifact are guarded, so lint and unit tests of the release
// variant still run on a plain checkout.
tasks.configureEach {
    if (name in setOf("minifyReleaseWithR8", "packageRelease", "packageReleaseBundle", "assembleRelease", "bundleRelease")) {
        dependsOn(checkReleaseConfiguration)
    }
}

val robolectricAndroid = configurations.create("robolectricAndroid") {
    isCanBeConsumed = false
    isTransitive = false
}

dependencies {
    implementation(project(":auth"))
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material3.window.size)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.core.ktx)
    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(platform(libs.androidx.compose.bom))
    testImplementation(libs.androidx.compose.ui.test.junit4)
    testImplementation(libs.robolectric)
    testImplementation(libs.roborazzi)
    robolectricAndroid(libs.robolectric.android)
}

// Robolectric would download the Android image it runs on while the tests run. Resolving it here
// keeps it behind Gradle's repositories and cache, and the tests themselves off the network.
val robolectricImage = tasks.register<Sync>("robolectricImage") {
    from(robolectricAndroid)
    into(layout.buildDirectory.dir("robolectric-image"))
}
val screenshotDirs = listOf("dewee.screenshotDir", "dewee.storeScreenshotDir").associateWith { providers.gradleProperty(it) }
tasks.withType<Test>().configureEach {
    dependsOn(robolectricImage)
    // Android 16 and later images need Java 21; the app itself is still compiled for 17.
    javaLauncher = javaToolchains.launcherFor { languageVersion = JavaLanguageVersion.of(21) }
    maxHeapSize = "2g"
    systemProperty("robolectric.offline", "true")
    systemProperty("robolectric.dependency.dir", robolectricImage.get().destinationDir.absolutePath)
    // Where the screens are written as images for a person to look at; nothing is written without it.
    screenshotDirs.forEach { (name, dir) -> dir.orNull?.let { systemProperty(name, it) } }
}
