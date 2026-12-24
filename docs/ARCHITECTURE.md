# Project ECLIPSE (NEBULA) — System Architecture

> **Vision:** A universal, strictly serverless, wireless Android desktop experience for macOS and Windows—delivering low-latency screen mirroring, full keyboard/mouse control, app launching, notifications, clipboard sync, and P2P file transfer over local Wi-Fi or hotspots without Samsung hardware, root, cloud backends, user accounts, or internet access.

---

## 1. Architectural Principles

1. **Strictly Serverless & Local-Only:** Zero cloud relays, zero signaling servers, zero user accounts, zero analytics/telemetry. Every packet travels directly between the Android phone and the Desktop over the local IP network.
2. **Shared Rust Core Engine (`core/`):** A single Rust + Tokio + Quinn + `rustls` + SQLite engine powers networking, discovery, pairing, framing, and persistence on *both* Desktop (via C-ABI `dart:ffi`) and Android (via JNI). This guarantees identical cryptography, wire framing, and state machines across all platforms.
3. **Official Android APIs Only:** No root, no `adb` daemon dependency, no hidden APIs, and no OEM-specific SDKs (such as Samsung DeX). Built strictly on `MediaProjection`, `MediaCodec`, `AccessibilityService`, `NotificationListenerService`, and `PackageManager`.

---

## 2. High-Level System Topology

```text
+-----------------------------------+           Local Wi-Fi / Hotspot           +-----------------------------------+
|         ANDROID DEVICE            | <=======================================> |         DESKTOP (macOS/Win)       |
|                                   |     mDNS (_eclipse._udp.local.)           |                                   |
|  +-----------------------------+  |     QUIC + TLS 1.3 (ALPN: eclipse/1)      |  +-----------------------------+  |
|  | Kotlin Services & Compose   |  |                                           |  | Flutter / Dart Desktop UI   |  |
|  | - ScreenCaptureService      |  |  Control Stream (Length-Prefixed JSON)    |  | - Discovery & Pairing View  |  |
|  |   (MediaProjection+Codec)   |  |  - Handshake, Pairing, Input, Apps,       |  | - Low-Latency Mirror Canvas |  |
|  | - EclipseAccessibilitySvc   |  |    Clipboard, Notifications, File Ctrl    |  | - App Launcher & File Mgr   |  |
|  | - EclipseNotificationSvc    |  |                                           |  | - Notifications & Settings  |  |
|  | - AppManager & FileManager  |  |  Video Stream (Unidirectional Binary)     |  +--------------+--------------+  |
|  +--------------+--------------+  |  - H.264 / H.265 Annex-B NAL Units        |                 | dart:ffi        |
|                 | JNI             |                                           |  +--------------v--------------+  |
|  +--------------v--------------+  |  File Transfer Streams (Bi/Uni Binary)    |  | Rust Core Engine (core/)    |  |
|  | Rust Core Engine (core/)    |  |  - 64 KiB Chunked P2P Streams             |  | - Tokio + Quinn + rustls    |  |
|  | - QUIC Server + mDNS Adv    |  |                                           |  | - mDNS Browser + SQLite     |  |
|  | - SQLite Paired Store       |  |                                           |  | - C-ABI Polling Queue       |  |
|  +-----------------------------+  |                                           |  +-----------------------------+  |
+-----------------------------------+                                           +-----------------------------------+
```

---

## 3. Component Responsibilities

### 3.1 Core Engine (`core/` — Rust)
- **Async Runtime:** `tokio` multi-threaded runtime driving QUIC endpoints and mDNS tasks.
- **Discovery:** `mdns-sd` advertises `_eclipse._udp.local.` on Android and browses `_eclipse._udp.local.` on Desktop.
- **Transport:** `quinn` (QUIC) + `rustls` (TLS 1.3) with `eclipse/1` ALPN, keepalives (`4s`), and idle timeout (`15s`).
- **Identity & Trust Store:** Local SQLite (`rusqlite`) stores the device's own Ed25519 keypair/X.509 cert and the `paired_devices` table (`device_id`, `device_name`, `spki_sha256`, `role`, `paired_at`, `last_seen`).
- **FFI & JNI Bridges:** Thread-safe non-blocking event queues (`eclipse_poll_event` / `nativePollEvent`) and video frame queues (`eclipse_poll_video_frame`) prevent cross-thread GC or isolate panics.

### 3.2 Android App (`android/` — Kotlin + Jetpack Compose)
- **ScreenCaptureService:** Foreground service (`foregroundServiceType="mediaProjection"`) capturing a `VirtualDisplay` into a hardware `MediaCodec` (`video/avc` or `video/hevc`) configured for low-latency CBR/VBR (`BITRATE_MODE_CBR` / `KEY_LATENCY=0`) emitting Annex-B NAL units to JNI `nativeSendVideoFrame`. Dynamically adjusts bitrate via `MediaCodec.setParameters(PARAMETER_KEY_VIDEO_BITRATE)` on `VideoFeedback`.
- **EclipseAccessibilityService:** Receives `MouseEvent`, `KeyEvent`, and `NavAction` from the Control Stream and translates them into `dispatchGesture` (tap, drag/swipe, scroll) and `performGlobalAction` (`GLOBAL_ACTION_BACK`, `HOME`, `RECENTS`, `NOTIFICATIONS`, `LOCK_SCREEN`, `POWER_DIALOG`), plus text/focus injection (`ACTION_SET_TEXT`).
- **EclipseNotificationListener:** Extends `NotificationListenerService` to stream posted/removed notifications and invoke `PendingIntent` actions or `cancelNotification(key)` remotely.
- **AppManager & FileTransferManager:** Uses `PackageManager` (`ACTION_MAIN` + `CATEGORY_LAUNCHER`) to list/launch apps and SAF/shared-storage APIs to browse and stream local files.
- **Jetpack Compose UI:** Onboarding checklist for permissions, local device identity & 6-digit SAS pairing approval dialog, paired device revocation list, and live session status/disconnect controls.

### 3.3 Desktop App (`desktop/` — Flutter / Dart for macOS & Windows)
- **NativeBridge (`dart:ffi`):** Loads `libeclipse_core.dylib` / `eclipse_core.dll`, polls events and video frames on a lightweight ticker, and dispatches user actions.
- **Mirroring Surface:** Renders decoded video frames, captures pointer move/click/drag/scroll (normalized `0.0..1.0`), keyboard events, and quick Android navigation bar actions.
- **Workspace Panels:** App Launcher grid, P2P File Manager (upload/download with progress), bidirectional Clipboard sync, live Notification feed with inline actions, and Performance/Timeout settings.

---

## 4. Local Discovery, Pairing & Security Lifecycle

1. **Discovery:** Android starts its QUIC server on an ephemeral or preferred UDP port (`42420`) and advertises `_eclipse._udp.local.` with TXT metadata (`v`, `id`, `name`, `role`, `fp`, `caps`). Desktop discovers nearby Android devices automatically.
2. **TLS 1.3 + Identity:** Every device has a self-signed Ed25519 X.509 certificate. Its `device_id` is derived from `SHA-256(SPKI_DER)[0..16]`.
3. **Explicit Pairing:**
   - Unpaired peers connect in *pairing mode* and compute a 6-digit Short Authentication String (SAS) from `SHA-256("eclipse-pairing-v1" || sorted(fp_a, fp_b))`.
   - Android prompts the user with an explicit approval dialog showing the Desktop name and 6-digit code.
   - Only after explicit approval do both sides persist the peer's `spki_sha256` in SQLite.
4. **Revocation & Session Lock:**
   - Revoking a device deletes its row from `paired_devices`, immediately terminates any active QUIC connection, and rejects future handshakes.
   - Configurable idle timeout sends `SessionLock` / disconnects the stream when the desktop is unattended.

---

## 5. Wireless Topologies & Feasibility

| Topology | How It Works | Latency / Throughput | Notes |
| :--- | :--- | :--- | :--- |
| **Same Local Wi-Fi (LAN)** | Both devices on the same router/AP. mDNS multicast works out of the box. | 10–25 ms RTT, 20–100+ Mbps (5 GHz / Wi-Fi 6). | **Primary recommended mode.** Ensure AP client isolation is disabled. |
| **Android Portable Hotspot** | Phone creates Wi-Fi hotspot; Desktop joins it. | 8–18 ms RTT, direct 1-hop link. | **Best for travel / no router.** Android acts as gateway (`192.168.43.1` or `192.168.x.1`); mDNS works directly on the hotspot interface. |
| **Desktop Hotspot (macOS/Win)** | Desktop shares Wi-Fi/Mobile Hotspot; Phone joins it. | 8–18 ms RTT, direct 1-hop link. | Works cleanly when macOS Internet Sharing or Windows Mobile Hotspot is enabled. |
| **Wi-Fi Direct (`WifiP2pManager`)** | Direct P2P group without AP. | Low latency, but complex UX. | **Deferred / Not Primary:** Requires `NEARBY_WIFI_DEVICES` / `ACCESS_FINE_LOCATION`, breaks concurrent Wi-Fi on older chipsets, and mDNS over `p2p0` requires interface-specific socket binding. Standard hotspot covers the routerless use case with far better reliability. |

---

## 6. Why `MediaProjection + MediaCodec + AccessibilityService` (vs. `scrcpy` / Samsung DeX)

| Approach | Pros | Cons / Why ECLIPSE Avoids or Chooses It |
| :--- | :--- | :--- |
| **Samsung DeX** | True multi-window desktop mode, deep WindowManager integration. | **Proprietary:** Locked to select Samsung Galaxy devices and Samsung-signed system privileges. Violates universal OEM support. |
| **`scrcpy` (`adb` + `app_process`)** | High performance, `SurfaceControl` access, `InputManager` injection without Accessibility. | **Requires USB Debugging (`adb`):** Users must enable Developer Options, pair `adb` over TCP/IP, and re-authorize after reboots. Not a consumer-friendly standalone mobile app. |
| **ECLIPSE (`MediaProjection` + `MediaCodec` + `AccessibilityService`)** | **100% Official Android APIs, zero root, zero `adb`, zero OEM lock-in.** Works on Pixel, Samsung, OnePlus, Xiaomi, Motorola out of the box. | Subject to Android's per-session `MediaProjection` consent, `FLAG_SECURE` blackouts, and OEM background-kill policies (documented in [ANDROID_LIMITATIONS.md](file:///Users/sabarivasan/Projects/ECLIPSE/docs/ANDROID_LIMITATIONS.md)). |
