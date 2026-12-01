# Pertahankan kelas Kotlin & JNI untuk shared_preferences_android / Pigeon
-keep class kotlin.Unit { *; }
-keep class kotlin.Result { *; }
-keep class kotlin.Result$Failure { *; }
-keep class kotlin.coroutines.Continuation { *; }
-keep class kotlin.coroutines.intrinsics.CoroutineSingletons { *; }
-keep class kotlin.coroutines.intrinsics.IntrinsicsKt { *; }
-keep class io.flutter.plugins.sharedpreferences.** { *; }

# Pertahankan flutter_secure_storage, AndroidX Security Crypto, dan Tink
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-dontwarn com.it_nomads.fluttersecurestorage.**
-keep class androidx.security.crypto.** { *; }
-dontwarn androidx.security.crypto.**
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**

# Pertahankan receiver & plugin flutter_local_notifications
-keep class com.dexterous.flutterlocalnotifications.** { *; }
