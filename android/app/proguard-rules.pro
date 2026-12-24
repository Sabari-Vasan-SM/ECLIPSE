# Keep JNI native methods and callbacks invoked by Rust core (libeclipse_core.so)
-keep class com.eclipse.android.bridge.NativeBridge {
    native <methods>;
    <methods>;
}
-keep class com.eclipse.android.bridge.** { *; }
-keepattributes Signature,InnerClasses,EnclosingMethod
