# Project ECLIPSE (NEBULA) — Android Platform Limitations & OEM Compatibility Matrix

> **Purpose:** Document the real-world constraints of building a zero-root, official-API wireless desktop platform across Android 13–15 and major OEMs (Google Pixel, Samsung, OnePlus, Xiaomi MIUI/HyperOS, Motorola).

---

## 1. Screen Capture (`MediaProjection` & `MediaCodec`)

### 1.1 Per-Session User Consent (Android 14 / 15)
- **Constraint:** Android requires an explicit system consent dialog (`MediaProjectionManager.createScreenCaptureIntent()`) before every capture session. The `Intent` result token **cannot** be persisted across app restarts or process kills.
- **Android 14+ Partial Screen Sharing:** Android 14 introduced a spinner in the consent dialog allowing users to choose **"A single app"** vs **"Entire screen"**. If the user selects a single app, switching apps or viewing the launcher produces a black frame.
  - *Mitigation:* Onboarding copy instructs the user to select **"Entire screen"**.
- **Android 14+ Foreground Service Rules:**
  - `ScreenCaptureService` MUST declare `android:foregroundServiceType="mediaProjection"` in `AndroidManifest.xml` and hold `FOREGROUND_SERVICE_MEDIA_PROJECTION`.
  - `startForeground(id, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)` MUST be called **only after** the user grants `MediaProjection` consent, otherwise Android 14+ throws `SecurityException`.
- **Android 15 (`targetSdk 35`) MediaProjection Callback:**
  - `MediaProjection.Callback.onCapturedContentResize()` and `onStop()` must be registered to handle rotation and system-initiated projection termination cleanly.

### 1.2 `FLAG_SECURE` & DRM Black Screens
- **Constraint:** Any window with `WindowManager.LayoutParams.FLAG_SECURE` (banking apps, password managers, incognito tabs, Widevine DRM video like Netflix/Prime) renders as **solid black** in `MediaProjection` without root or `adb` shell privileges.
- **Mitigation:** Expected OS security boundary; desktop UI can display a subtle indicator when a black/empty frame is detected or inform the user in documentation.

### 1.3 Hardware Encoder (`MediaCodec`) Quirks
- **Resolution Alignment:** Many Qualcomm/Exynos/MediaTek hardware encoders require width and height to be multiples of **16** (or **32**). Odd dimensions cause `MediaCodec.configure()` to throw `IllegalArgumentException` or produce green-bar artifacts.
  - *Mitigation:* Round virtual display dimensions down to the nearest multiple of 16.
- **Bitrate Mode:** `BITRATE_MODE_CBR` is preferred for consistent Wi-Fi throughput, but some MediaTek/Exynos chips ignore CBR and spike. Use `KEY_MAX_B_FRAMES = 0` and `KEY_LATENCY = 0` (API 30+) to minimize encode buffering.

---

## 2. Input Injection (`AccessibilityService`)

### 2.1 Capabilities & Official Limits
- **What Works:**
  - `dispatchGesture(GestureDescription)` for taps, long-presses, drags/swipes, and pinch/scroll gestures (Android 7.0+).
  - `performGlobalAction()` for `BACK`, `HOME`, `RECENTS`, `NOTIFICATIONS`, `QUICK_SETTINGS`, `POWER_DIALOG`, `LOCK_SCREEN` (Android 9+).
  - `AccessibilityNodeInfo.ACTION_SET_TEXT` for inserting text into focused `EditText` fields.
- **What Does NOT Work (Without Root/`adb`):**
  - **Raw `KeyEvent` Injection:** Third-party `AccessibilityService`s cannot inject arbitrary `KeyEvent`s (like `Ctrl+C`, `Alt+Tab`, `Escape`, or arrow keys) into other apps. `ACTION_SET_TEXT` works for standard text input, while IME-based solutions (a bundled optional `InputMethodService` keyboard) are required for true key-by-key / shortcut forwarding in games or terminals.
  - **Secure / System Windows:** Android blocks synthetic accessibility touches on certain security-sensitive overlays (e.g., permission grant dialogs, `SYSTEM_ALERT_WINDOW` overlays, or banking apps with `setFilterTouchesWhenObscured(true)`).
  - **Hover Events:** `dispatchGesture` dispatches touch down/move/up, not true mouse hover (`ACTION_HOVER_MOVE`).

### 2.2 Android 13–15 Restricted Settings (Sideloaded APKs)
- **Constraint:** On Android 13+, if ECLIPSE is installed via APK sideloading (outside Play Store / session-based installer), the system blocks enabling `AccessibilityService` and `NotificationListenerService` with **"Restricted setting: For your security, this setting is currently unavailable"**.
- **Mitigation:** Users must tap **App Info -> ⋮ (top right) -> Allow restricted settings**, or install via Play Store / `adb` session installer. Onboarding UI should detect this and guide the user.

---

## 3. Notifications (`NotificationListenerService`)

- **Constraint:** Requires user navigation to *Settings -> Notification access*.
- **Capabilities:** Can read active notifications (`StatusBarNotification`), forward title/text/app name, trigger `Notification.Action.actionIntent.send()` for quick actions, and dismiss via `cancelNotification(key)`.
- **Limitations:** Inline `RemoteInput` replies (e.g., replying directly to a WhatsApp message) require constructing a `RemoteInput.addResultsToIntent()` bundle and firing the `PendingIntent`—supported on most messaging apps, though some apps restrict background `PendingIntent` launches on Android 14+.

---

## 4. Storage & File Transfer

- **Scoped Storage (Android 11+):** Standard apps cannot traverse `/sdcard/` freely.
- **Options:**
  - **`MANAGE_EXTERNAL_STORAGE` (All Files Access):** Gives full `/storage/emulated/0/` browsing for P2P File Manager, but Google Play restricts this permission to dedicated file-manager apps.
  - **Storage Access Framework (SAF / `ACTION_OPEN_DOCUMENT_TREE`):** Play-Store compliant, allows user to grant access to specific folders (e.g., `Downloads`, `Documents`), though slightly slower for deep directory traversal.
  - *Recommended Strategy:* Support SAF folder grants by default, with optional `MANAGE_EXTERNAL_STORAGE` support for direct/sideloaded builds.

---

## 5. Background Execution & OEM Battery Kill Matrix

Aggressive OEM power managers kill background foreground services (`ScreenCaptureService`) and unbind `AccessibilityService` / `NotificationListenerService` even when a QUIC session is active.

| OEM / Skin | Known Aggressive Behaviors | Required User / App Mitigation |
| :--- | :--- | :--- |
| **Google Pixel (AOSP)** | Strict Android 14/15 foreground service timeouts & Doze mode network throttling. | Request `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` (or guide user to *Unrestricted* battery usage). Keep `mediaProjection` foreground notification active. |
| **Samsung (One UI)** | *Sleeping Apps* / *Deep Sleeping Apps* kills background sockets; *Auto Blocker* (One UI 6+) blocks sideloaded APKs and restricts accessibility. | Add ECLIPSE to *Never auto sleeping apps* (`Battery -> Background usage limits`). |
| **OnePlus (OxygenOS / ColorOS)** | Aggressive task-killer clears background services when recents are swiped; kills AccessibilityService after idle. | Enable *Allow background activity* and *Lock app in Recents*. |
| **Xiaomi (MIUI / HyperOS)** | **Most restrictive:** Blocks background start, kills `AccessibilityService` on screen-off, blocks mDNS multicast on some builds, and shows a 10-second countdown warning when enabling Accessibility/USB permissions. | Enable **Autostart**, set Battery Saver to **No restrictions**, and lock app in Recents. |
| **Motorola (MyUX / Hello UI)** | Close to AOSP, but *Adaptive Battery* and *Background App Management* can throttle UDP/QUIC packets when screen is locked. | Set Battery usage to **Unrestricted**. |

---

## 6. Wi-Fi & Multicast Limitations

- **Multicast Lock (`WifiManager.MulticastLock`):** Android's Wi-Fi driver drops incoming mDNS multicast packets (`224.0.0.251:5353`) by default to save power. The Android app **must** acquire `WifiManager.createMulticastLock("eclipse_mdns")` (and hold `CHANGE_WIFI_MULTICAST_STATE`) while advertising or browsing.
- **AP Client Isolation:** Public/hotel/university Wi-Fi networks often enable **Client Isolation**, blocking peer-to-peer UDP/QUIC traffic between two devices on the same SSID.
  - *Mitigation:* Recommend **Android Portable Hotspot** as the instant fallback when on restricted networks.
- **Wi-Fi Direct (`WifiP2pManager`):** Requires `ACCESS_FINE_LOCATION` (Android < 13) or `NEARBY_WIFI_DEVICES` (Android 13+), cannot easily coexist with standard Wi-Fi on single-radio devices, and exposes a `p2p-wlan0-*` interface where standard mDNS libraries often fail to bind without explicit interface enumeration. Standard Wi-Fi + Hotspot is significantly more reliable.
