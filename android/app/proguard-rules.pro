# Keep Room & WorkManager classes used by home_widget / glance in release R8 builds
-keep class androidx.work.** { *; }
-keep class * extends androidx.work.ListenableWorker { *; }
-keep class * extends androidx.room.RoomDatabase { *; }
-keep class androidx.room.** { *; }
-keep class androidx.glance.** { *; }
-keepclassmembers class * extends androidx.room.RoomDatabase {
    public <init>();
}

# Firebase discovers App Check registrars by name and calls their no-arg constructors.
-keep class com.google.firebase.appcheck.** implements com.google.firebase.components.ComponentRegistrar {
    <init>();
}
