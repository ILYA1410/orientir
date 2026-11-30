# Vosk calls JNA's JNI bridge by Java class, field and method names.
-keep class com.sun.jna.** { *; }
-keep class org.vosk.** { *; }
# JNA also contains desktop window helpers that the Android app never calls.
-dontwarn java.awt.Component
-dontwarn java.awt.GraphicsEnvironment
-dontwarn java.awt.HeadlessException
-dontwarn java.awt.Window
