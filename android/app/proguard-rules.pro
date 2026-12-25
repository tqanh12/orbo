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
# the player's error text names the Media3 class that failed (APP_SPEC 6.11)
-keepnames class androidx.media3.**
