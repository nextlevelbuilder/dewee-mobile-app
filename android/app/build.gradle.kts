import java.net.URI

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

// Staging only. The default relay is a reserved `.invalid` host so a build never talks to a real
// server by accident; pass -Pdewee.relayBaseUrl=https://staging.app.dewee.sh/api/client/v1/ for a
// staging build (the redirect must be on the host serving the sign-in).
// The mobile OAuth client is the Gateway's public PKCE client `dewee-android` with the claimed
// https App Link redirect below (nextlevelbuilder/dewee 3629c47, staging only). The server binds
// its tokens to the audience `dewee-client:dewee-android`; tokens are opaque to the app, which never
// sends or checks the audience. The signing certificate fingerprint belongs to the server's
// assetlinks.json (owner-configured, 404 until then) and to release signing, never to this file.
val relayBaseUrl = providers.gradleProperty("dewee.relayBaseUrl")
    .orElse("https://relay.staging.invalid/api/client/v1/")
val oauthClientId = providers.gradleProperty("dewee.oauthClientId").orElse("dewee-android")
val oauthRedirectUri = providers.gradleProperty("dewee.oauthRedirectUri")
    .orElse("https://staging.app.dewee.sh/oauth/client/android/callback")
// The App Link intent filter in AndroidManifest.xml claims exactly the redirect's host and path.
val oauthRedirect: URI? = oauthRedirectUri.get().takeIf { it.isNotBlank() }?.let(::URI)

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
        versionCode = 1
        versionName = "0.0.1-m0"

        buildConfigField("String", "RELAY_BASE_URL", "\"${relayBaseUrl.get()}\"")
        buildConfigField("String", "OAUTH_CLIENT_ID", "\"${oauthClientId.get()}\"")
        buildConfigField("String", "OAUTH_REDIRECT_URI", "\"${oauthRedirectUri.get()}\"")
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

    buildTypes {
        debug {
            // Unsigned-by-intent debug builds only; release signing needs owner approval.
            isMinifyEnabled = false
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

    lint {
        abortOnError = true
        warningsAsErrors = false
        checkDependencies = true
    }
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
}
