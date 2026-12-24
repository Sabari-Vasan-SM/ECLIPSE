# ECLIPSE Android Application (`android/`)

Kotlin + Jetpack Compose Android client for **Project ECLIPSE** — a strictly serverless, local-network wireless Android desktop platform.

## Compliance & Architecture
- **100% Official Android APIs:** `MediaProjection` + `VirtualDisplay` + `MediaCodec` (`ScreenCaptureService`), `AccessibilityService` (`EclipseAccessibilityService`), `NotificationListenerService` (`EclipseNotificationListener`), `PackageManager` (`AppManager`), `ClipboardManager` (`ClipboardSyncManager`), and scoped local file access (`FileTransferManager`).
- **No Root, No OEM SDKs, No Cloud:** Zero root checks, zero Samsung DeX/Knox SDKs, zero Firebase/Supabase/telemetry, zero internet required.
- **JNI Bridge:** `com.eclipse.app.nativebridge.NativeBridge` loads `libeclipse_core.so` (built from `../core/`) and implements the canonical JNI contract in `../docs/PROTOCOL.md`.

## Requirements to Build & Run Tests
- **JDK:** 17 (required by AGP 8.7.3 & Kotlin 2.0.21)
- **Android SDK:** Compile/Target SDK 35 (`minSdk = 29` / Android 10+)
- **Gradle Wrapper:** Generate `gradlew` / `gradle-wrapper.jar` in `android/` using a local Gradle 8.10.2 installation (`gradle wrapper`) or open `android/` directly in Android Studio Ladybug+ (which provisions the wrapper and SDK automatically).
- **Rust Native Library (for device/emulator builds):** Cross-compile `../core` with `cargo-ndk` for `arm64-v8a`, `armeabi-v7a`, and `x86_64` into `app/src/main/jniLibs/<abi>/libeclipse_core.so`.

## Running JVM Unit Tests
Once JDK 17 + Gradle wrapper are available:
```bash
./gradlew testDebugUnitTest
```
The unit tests in `app/src/test/java/com/eclipse/android/` run purely on the JVM without an Android emulator or `libeclipse_core.so`.
