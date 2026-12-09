# Protect youtubedl-android, FFmpeg, Aria2c and reflection dependencies from R8
-keep class com.yausername.** { *; }
-dontwarn com.yausername.**

-keep class org.apache.commons.compress.** { *; }
-keepclassmembers class org.apache.commons.compress.** { *; }
-dontwarn org.apache.commons.compress.**

-keep class org.apache.commons.io.** { *; }
-dontwarn org.apache.commons.io.**

-keep class com.fasterxml.jackson.** { *; }
-dontwarn com.fasterxml.jackson.**
