plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

// Staging only. The default is a reserved `.invalid` host so a build never talks to a real server
// by accident; pass -Pdewee.relayBaseUrl=https://<staging>/api/client/v1/ for a staging build.
// The mobile OAuth client does not exist yet (dewee#4256): the id and redirect stay empty until it
// does, and the sign-in screen says so.
val relayBaseUrl = providers.gradleProperty("dewee.relayBaseUrl")
    .orElse("https://relay.staging.invalid/api/client/v1/")
val oauthClientId = providers.gradleProperty("dewee.oauthClientId").orElse("")
val oauthRedirectUri = providers.gradleProperty("dewee.oauthRedirectUri").orElse("")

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
    }

    buildTypes {
        debug {
            // Unsigned-by-intent debug builds only; release signing is an owner gate (OG-2).
            isMinifyEnabled = false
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
}
