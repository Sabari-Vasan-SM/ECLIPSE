# Keep JNI native methods and callbacks invoked by Rust core (libeclipse_core.so)
-keep class com.eclipse.app.nativebridge.NativeBridge {
    native <methods>;
    <methods>;
}
-keep class com.eclipse.app.nativebridge.** { *; }
-keepattributes Signature,InnerClasses,EnclosingMethod
