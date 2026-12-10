# Keep State of Me native collector, services, and app entrypoints
-keep class io.github.stateofme.** { *; }
-keepclassmembers class io.github.stateofme.** { *; }

# Preserve generic signatures, annotations, and Kotlin metadata
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
-keep class kotlin.Metadata { *; }
