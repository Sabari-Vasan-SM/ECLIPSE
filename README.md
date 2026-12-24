# Project ECLIPSE

**Universal, strictly serverless, wireless Android desktop experience for macOS and Windows.**

ECLIPSE lets you mirror and control your Android smartphone from your computer over a local Wi-Fi network or hotspot — with **no cloud backend, no user accounts, no external relay servers, and no root access**.

---

## Key Features

- **Strictly Serverless P2P**: Local-network device discovery via mDNS/DNS-SD (`_eclipse._udp.local.`) and direct QUIC + TLS 1.3 (`ALPN eclipse/1`) communication.
- **Explicit Local Pairing**: Ed25519 self-signed device identities, 6-digit SAS verification code confirmation on both devices, SQLite trust store, and one-click device revocation.
- **Low-Latency Screen Mirroring**: Android `MediaProjection` + `MediaCodec` H.264/H.265 hardware encoding with adaptive bitrate, decoded on macOS via Apple `VideoToolbox` + `FlutterTexture`.
- **Remote Device Control**: Mouse click, drag, scroll, keyboard typing/shortcuts, and Android navigation controls (Back, Home, Recents, Power) via Android's official `AccessibilityService`.
- **Cross-Device Integration**: Installed app launcher (`PackageManager`), direct P2P file browsing and chunked transfer, bidirectional clipboard sync, and Android notification forwarding (`NotificationListenerService`).

---

## Technology Stack

| Layer | Technology |
|---|---|
| **Core Communication Engine** (`core/`) | Rust, Tokio, Quinn (QUIC), Rustls (TLS 1.3), `mdns-sd`, SQLite (`rusqlite`), C-ABI FFI & JNI |
| **Desktop Application** (`desktop/`) | Flutter, Dart (`dart:ffi`), Swift + Apple `VideoToolbox` (macOS) |
| **Android Application** (`android/`) | Kotlin, Jetpack Compose, `MediaProjection`, `MediaCodec`, `AccessibilityService`, `NotificationListenerService` |

---

## Repository Structure

```text
ECLIPSE/
├── docs/          # Architecture, Android OEM limitations, and shared wire/FFI/JNI protocol
├── core/          # Rust P2P engine (mDNS, QUIC/TLS, SQLite trust store, C-ABI FFI, JNI)
├── android/       # Kotlin + Jetpack Compose Android host app
└── desktop/       # Flutter macOS & Windows desktop client
```

- [Architecture Overview](docs/ARCHITECTURE.md)
- [Android Platform & OEM Limitations](docs/ANDROID_LIMITATIONS.md)
- [Wire Protocol, C-ABI FFI & JNI Contract](docs/PROTOCOL.md)

---

## Build & Test

### 1. Rust Core Engine (`core/`)

```bash
cd core
cargo test
cargo clippy --all-targets -- -D warnings
cargo build --release
```

### 2. Desktop Application (`desktop/`)

```bash
cd desktop
flutter analyze
flutter test
flutter run -d macos   # or -d windows
```

> On macOS release builds, bundle `core/target/release/libeclipse_core.dylib` into `Contents/Frameworks/`.

### 3. Android Application (`android/`)

Requires **JDK 17**, **Android SDK (API 35)**, **NDK**, and **`cargo-ndk`**:

```bash
# Cross-compile Rust JNI libraries
cd core
cargo ndk -t arm64-v8a -t armeabi-v7a -o ../android/app/src/main/jniLibs build --release

# Build debug APK
cd ../android
gradle assembleDebug
```

> **Android 13+ Sideloading Note**: When installing the APK directly, open **Settings → Apps → ECLIPSE → ⋮ → Allow restricted settings** once before enabling **Accessibility** and **Notification Access**.
