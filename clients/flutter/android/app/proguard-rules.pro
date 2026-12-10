# Keep State of Me native collector, services, and Flutter bridge classes
-keep class io.github.stateofme.** { *; }
-keepclassmembers class io.github.stateofme.** { *; }

# Keep Flutter engine & embedding classes
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.embedding.** { *; }
-dontwarn io.flutter.embedding.**

# Keep AndroidX Window / sidecar classes referenced by Flutter embedding
-keep class androidx.window.** { *; }
-dontwarn androidx.window.**

# Preserve generic signatures, annotations, and Kotlin metadata for reflection/channels
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
-keep class kotlin.Metadata { *; }
