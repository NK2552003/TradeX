# Enable aggressive R8 Full Mode class repackaging & access widening for higher
# DEX shrinking, obfuscation, and inlining percentages on Google Play.
-repackageclasses ''
-allowaccessmodification

# Keep only the exact reflection/JNI entrypoints that are not already covered
# by AndroidX, Google Play Services, RevenueCat, or Flutter AAR consumer rules.
# (AAPT2 automatically keeps MainActivity from AndroidManifest.xml, and
# flutter_embedding / play-review / gms-tasks bundle their own consumer rules.)
-keep class io.flutter.plugins.GeneratedPluginRegistrant {
    public static void registerWith(io.flutter.embedding.engine.FlutterEngine);
}
-keepclassmembers class io.flutter.embedding.engine.FlutterJNI {
    <methods>;
}

-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
# Flutter embedding includes optional Play Store deferred-component hooks that
# reference Play Core classes not bundled unless deferred components are used.
-dontwarn com.google.android.play.core.**

# Strip verbose/debug/info/warning Android runtime logs in release builds.
-assumenosideeffects class android.util.Log {
    public static boolean isLoggable(java.lang.String, int);
    public static int v(...);
    public static int d(...);
    public static int i(...);
    public static int w(...);
    public static int println(...);
}
