# R8 runs in full mode (the Android Gradle plugin's default). The app adds no keep rule: nothing is
# looked up by name at run time. kotlinx.serialization, Coroutines, OkHttp and Compose ship their own
# consumer rules, and AAPT keeps the classes AndroidManifest.xml names. Add a rule only for a failure
# seen in a minified build, scoped to the classes that need it.

# Crash reports stay readable with the release's mapping.txt.
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
