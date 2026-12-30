# Flutter wrapper & JNI bridges
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class top.ojason.joycomic.** { *; }
-dontwarn com.google.android.play.core.**

# media_kit / libmpv native bindings
-keep class com.alexmercerind.media_kit.** { *; }
-keep class com.alexmercerind.media_kit_video.** { *; }
-dontwarn com.alexmercerind.**

# flutter_secure_storage & Tink crypto
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**

# sqlite3 native library loader
-keep class eu.simonbinder.sqlite3_flutter_libs.** { *; }
