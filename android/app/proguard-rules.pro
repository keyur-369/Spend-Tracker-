# Keep Room & WorkManager classes used by home_widget / glance in release R8 builds
-keep class androidx.work.** { *; }
-keep class * extends androidx.work.ListenableWorker { *; }
-keep class * extends androidx.room.RoomDatabase { *; }
-keep class androidx.room.** { *; }
-keep class androidx.glance.** { *; }
-keepclassmembers class * extends androidx.room.RoomDatabase {
    public <init>();
}
