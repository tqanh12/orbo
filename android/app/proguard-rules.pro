# R8 shrinking for the release (TV) build. Libraries bring their own consumer rules; these only silence optional references.
-dontwarn org.slf4j.**
-dontwarn javax.annotation.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**
# readable crash reports (Settings > About shows the last stack trace)
-keepattributes SourceFile,LineNumberTable
-keepnames class app.orbo.**
# libVLC is driven through JNI by class / method name
-keep class org.videolan.** { *; }
-dontwarn org.videolan.**
