import org.gradle.api.tasks.testing.logging.TestExceptionFormat

plugins {
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.android.library) apply false
    alias(libs.plugins.kotlin.jvm) apply false
    alias(libs.plugins.kotlin.compose) apply false
    alias(libs.plugins.kotlin.serialization) apply false
}

// Golden fixtures and design tokens are shared with the iOS client; tests read them in place so
// neither platform keeps its own copy.
val conformanceDir: File = rootDir.resolve("../tests/conformance").canonicalFile
val designTokensFile: File = rootDir.resolve("../shared/tokens/dewee-tokens.json").canonicalFile

subprojects {
    tasks.withType<Test>().configureEach {
        inputs.dir(conformanceDir).withPropertyName("conformanceFixtures").withPathSensitivity(PathSensitivity.RELATIVE)
        inputs.file(designTokensFile).withPropertyName("designTokens").withPathSensitivity(PathSensitivity.RELATIVE)
        systemProperty("dewee.conformanceDir", conformanceDir.absolutePath)
        systemProperty("dewee.designTokens", designTokensFile.absolutePath)
        testLogging {
            events("passed", "skipped", "failed")
            exceptionFormat = TestExceptionFormat.FULL
        }
    }
}
