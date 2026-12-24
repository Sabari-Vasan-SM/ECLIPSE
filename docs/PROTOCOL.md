# Project ECLIPSE (NEBULA) — Wire Protocol, FFI & JNI Specification

> **Status:** Canonical Source of Truth (Phase 1)  
> **Scope:** `core/` (Rust), `android/` (Kotlin), `desktop/` (Flutter/Dart)  
> **Constraint:** Strictly serverless, local-network P2P only. No cloud relays, no central auth, no telemetry, no internet required.

---

## 1. Local Discovery (mDNS / DNS-SD)

All peers advertise and browse on the local link (LAN, Android Hotspot, Desktop Hotspot) using standard mDNS/DNS-SD (RFC 6762 / RFC 6763).

- **Service Type:** `_eclipse._udp.local.`
- **Transport:** UDP (QUIC)
- **Instance Name:** `<sanitized_device_name>-<short_id>` (e.g., `Pixel-8-a1b2c3d4`), max 63 bytes UTF-8.
- **Port:** Ephemeral or preferred `42420` (UDP). Peers MUST use the port resolved from the SRV record, not hardcode `42420`.

### 1.1 TXT Record Fields

| Key | Required | Example | Description |
| :--- | :--- | :--- | :--- |
| `v` | Yes | `1` | Protocol major version (`"1"`). |
| `id` | Yes | `a1b2c3d4e5f60718...` | 32-char lowercase hex device ID (first 16 bytes of SHA-256 of device Ed25519 SPKI DER). |
| `name` | Yes | `Pixel 8 Pro` | Human-readable device name (UTF-8, max 64 bytes). |
| `role` | Yes | `android` | `"android"` or `"desktop"`. |
| `fp` | Yes | `9f8e7d6c5b4a3210` | First 16 hex chars of TLS leaf cert SPKI SHA-256 for quick UI display. |
| `os` | No | `android-15` | OS identifier (`android-14`, `android-15`, `macos-15`, `windows-11`). |
| `caps` | No | `h264,h265,files,clipboard,notif,input` | Comma-separated capability flags. |

---

## 2. Transport, Identity & Pairing (QUIC + TLS 1.3)

### 2.1 QUIC & TLS 1.3 Parameters
- **ALPN:** `eclipse/1`
- **Cipher Suites:** TLS 1.3 standard (`TLS_AES_256_GCM_SHA384`, `TLS_CHACHA20_POLY1305_SHA256`, `TLS_AES_128_GCM_SHA256`).
- **Device Identity:** Each device generates a persistent Ed25519 keypair and self-signed X.509 certificate on first launch, stored in local app storage.
  - `device_id` = lowercase hex of first 16 bytes of `SHA-256(SPKI_DER)`.
  - `fingerprint` = lowercase hex of full 32 bytes of `SHA-256(SPKI_DER)`.
- **Keepalive & Idle Timeout:**
  - QUIC `max_idle_timeout`: `15_000 ms` (configurable; session lock/idle disconnect handled at application layer).
  - QUIC `keep_alive_interval`: `4_000 ms`.

### 2.2 Mutual Authentication & Pairing Flow
1. **Trusted Connection (Already Paired):**
   - Both sides verify the peer's TLS certificate SPKI SHA-256 against their local SQLite `paired_devices` table.
   - If the peer's `device_id` is unknown or marked revoked, the connection is rejected (`DISCONNECT_UNPAIRED` / TLS alert).
2. **First-Time Pairing (Explicit User Approval):**
   - Desktop connects to Android over TLS 1.3 (accepting the self-signed cert in *pairing mode* only, recording the peer's `SPKI_SHA256`).
   - Both peers compute a **6-digit Short Authentication String (SAS)**:
     ```text
     sorted_fps = min(fp_local, fp_peer) || max(fp_local, fp_peer)  // raw 32-byte digests
     digest     = SHA256("eclipse-pairing-v1" || sorted_fps)
     code       = (u32_be(digest[0..4]) % 1_000_000)  // formatted as "%06d"
     ```
     *(If TLS exporter `EXPORTER-eclipse-pairing-v1` is available, implementations MAY mix 32 bytes of exporter secret into `digest` on both sides for channel binding.)*
   - Desktop sends `PairRequest` on the Control Stream.
   - Android displays an explicit approval dialog showing `desktop_name`, `desktop_fp` prefix, and the 6-digit `code`.
   - Desktop displays the same 6-digit `code` for the user to visually verify.
   - User taps **Approve** on Android -> Android persists Desktop in local SQLite `paired_devices` and sends `PairResponse { accepted: true }`.
   - Desktop receives `PairResponse { accepted: true }`, persists Android in local SQLite `paired_devices`, and transitions to `Connected` state.
3. **Device Revocation:**
   - Removing a device from `paired_devices` in SQLite immediately closes any active QUIC connection to that `device_id` and rejects all future connections until re-paired.

---

## 3. QUIC Streams & Framing

### 3.1 Stream Allocation
| Stream | Type | Initiator | Purpose |
| :--- | :--- | :--- | :--- |
| **Control Stream** | Bidirectional (`stream 0` / first bi-stream) | Desktop | Handshake, pairing, input, app list/launch, clipboard, notifications, video feedback, file metadata. |
| **Video Stream** | Unidirectional | Android | Continuous H.264 / H.265 Annex-B NAL unit frames. |
| **File Transfer Stream(s)** | Bidirectional (1 per active transfer) | Requester | Chunked binary file payload transfer. |

### 3.2 Control Stream Framing (Length-Prefixed JSON)
Every message on the Control Stream uses:
```text
+-------------------+-----------------------------------+
| length (4B u32BE) | UTF-8 JSON Payload (length bytes) |
+-------------------+-----------------------------------+
```
- **Max frame size:** `1_048_576` bytes (1 MiB). Frames exceeding this MUST close the connection.
- **Envelope:** Tagged JSON object with `"type"` field:

#### 3.2.1 Handshake, Pairing & Session
```json
{ "type": "Hello", "protocol_version": 1, "device_id": "...", "device_name": "...", "role": "desktop", "caps": ["h264","h265","files","clipboard","notif","input"] }
{ "type": "HelloAck", "protocol_version": 1, "device_id": "...", "device_name": "...", "paired": true, "caps": ["h264","files","clipboard","notif","input"] }
{ "type": "PairRequest", "device_id": "...", "device_name": "...", "fingerprint": "...", "sas_code": "482910" }
{ "type": "PairResponse", "accepted": true, "reason": null }
{ "type": "SessionLock", "locked": true }
{ "type": "Ping", "ts_ms": 1735030000000 }
{ "type": "Pong", "ts_ms": 1735030000000 }
{ "type": "Disconnect", "reason": "user_requested" }
```

#### 3.2.2 Input Events (Desktop -> Android)
Coordinates `x`, `y` are normalized `[0.0, 1.0]` relative to the active Android display dimensions.
```json
{ "type": "MouseEvent", "action": "move|down|up|scroll", "x": 0.5, "y": 0.5, "button": "left|right|middle|none", "dx": 0.0, "dy": -3.0 }
{ "type": "KeyEvent", "action": "down|up|text", "key_code": 66, "modifiers": 0, "text": "a" }
{ "type": "NavAction", "action": "back|home|recents|notifications|power_dialog|lock_screen|volume_up|volume_down" }
```
- `modifiers` bitmask: `1` = Shift, `2` = Ctrl, `4` = Alt, `8` = Meta/Super.

#### 3.2.3 Application Launcher
```json
{ "type": "AppListRequest", "include_icons": true }
{ "type": "AppListResponse", "apps": [ { "package_name": "com.android.chrome", "label": "Chrome", "version": "131.0", "icon_png_base64": "..." } ] }
{ "type": "LaunchAppRequest", "package_name": "com.android.chrome" }
{ "type": "LaunchAppResponse", "package_name": "com.android.chrome", "ok": true, "error": null }
```

#### 3.2.4 Clipboard Sync (Bidirectional)
```json
{ "type": "ClipboardUpdate", "mime_type": "text/plain", "text": "hello world", "ts_ms": 1735030000000, "origin": "desktop|android" }
```

#### 3.2.5 Notifications (Android -> Desktop, Actions Desktop -> Android)
```json
{ "type": "NotificationEvent", "action": "posted|removed", "key": "0|com.whatsapp|123|null|10123", "package_name": "com.whatsapp", "app_name": "WhatsApp", "title": "Alice", "text": "Hey!", "ts_ms": 1735030000000, "actions": [ { "id": "reply", "title": "Reply" } ] }
{ "type": "NotificationAction", "key": "0|com.whatsapp|123|null|10123", "action_id": "dismiss" }
```

#### 3.2.6 Video Configuration & Adaptive Bitrate Feedback
```json
{ "type": "VideoConfig", "codec": "h264|h265", "width": 1920, "height": 1080, "fps": 60, "bitrate_bps": 8000000 }
{ "type": "VideoFeedback", "target_bitrate_bps": 6000000, "request_keyframe": false, "packet_loss_pct": 0.5, "rtt_ms": 12 }
```

#### 3.2.7 File Transfer Control
```json
{ "type": "FileListRequest", "path": "" }
{ "type": "FileListResponse", "path": "", "entries": [ { "name": "Download", "path": "Download", "is_dir": true, "size_bytes": 0, "modified_ms": 1735030000000 } ], "error": null }
{ "type": "FileTransferRequest", "transfer_id": "uuid-v4", "direction": "download|upload", "remote_path": "Download/photo.jpg", "size_bytes": 1048576, "sha256": null }
{ "type": "FileTransferAck", "transfer_id": "uuid-v4", "accepted": true, "error": null }
```

---

### 3.3 Video Stream Framing (Binary, Unidirectional Android -> Desktop)
Each video frame on the Video Stream is prefixed with a 19-byte header:
```text
+------------------+------------+----------+----------+---------------+-------------+--------------+----------------------+
| frame_len (u32BE)| tag (u8=1) | codec(u8)| flags(u8)| pts_us (u64BE)| width(u16BE)| height(u16BE)| NAL bytes (Annex-B)  |
+------------------+------------+----------+----------+---------------+-------------+--------------+----------------------+
```
- `frame_len`: `15 + nal_bytes.len()` (covers `tag` through end of `NAL bytes`).
- `tag`: `0x01` (Video NAL).
- `codec`: `0x01` = H.264 Annex-B, `0x02` = H.265/HEVC Annex-B.
- `flags`: Bit `0` (`0x01`) = Keyframe (IDR), Bit `1` (`0x02`) = Codec Config (SPS/PPS/VPS).
- `pts_us`: Presentation timestamp in microseconds.

---

### 3.4 File Transfer Stream Framing (Binary, 1 QUIC Stream per Transfer)
When a `FileTransferRequest` is accepted via `FileTransferAck`:
1. Sender opens a dedicated QUIC stream and writes the header:
   ```text
   +-----------+---------------+------------------------+--------------------+
   | tag(u8=2) | id_len(u16BE) | transfer_id (UTF-8)    | total_size (u64BE) |
   +-----------+---------------+------------------------+--------------------+
   ```
2. Sender streams raw file bytes in 64 KiB (`65536` byte) chunks and finishes the stream (FIN).
3. Receiver emits progress events locally and verifies `bytes_received == total_size`.

---

## 4. C-ABI / FFI Contract (`desktop/` Dart FFI -> `core/` Rust)

Library name: `libeclipse_core.dylib` (macOS), `eclipse_core.dll` (Windows), `libeclipse_core.so` (Linux).

All strings returned by Rust are null-terminated UTF-8 (`*mut c_char`) and MUST be freed by calling `eclipse_free_string(ptr)`. Non-blocking polling (`eclipse_poll_event`, `eclipse_poll_video_frame`) is used so Dart isolates never block or suffer cross-thread callback crashes.

```c
#include <stdint.h>
#include <stdbool.h>

typedef struct EclipseEngine EclipseEngine;

typedef struct {
    uint8_t codec;      // 1 = H.264, 2 = H.265
    uint8_t flags;      // bit 0 = keyframe, bit 1 = config
    uint16_t width;
    uint16_t height;
    uint64_t pts_us;
    uint32_t data_len;
    uint8_t* data_ptr;  // freed via eclipse_free_video_frame
} EclipseVideoFrame;

// Lifecycle
EclipseEngine* eclipse_engine_new(const char* storage_dir, const char* device_name);
void eclipse_engine_free(EclipseEngine* engine);

// Identity & Pairing Store
char* eclipse_get_local_identity(EclipseEngine* engine); // JSON: {device_id, device_name, fingerprint}
char* eclipse_list_paired_devices(EclipseEngine* engine); // JSON array
bool eclipse_revoke_device(EclipseEngine* engine, const char* device_id);

// Discovery (mDNS)
bool eclipse_start_discovery(EclipseEngine* engine);
void eclipse_stop_discovery(EclipseEngine* engine);

// Connection & Pairing
bool eclipse_connect(EclipseEngine* engine, const char* host, uint16_t port, const char* expected_device_id);
void eclipse_disconnect(EclipseEngine* engine);
bool eclipse_confirm_pairing(EclipseEngine* engine, const char* device_id, bool accepted);

// Messaging & File Transfer
bool eclipse_send_control(EclipseEngine* engine, const char* control_json);
bool eclipse_send_file(EclipseEngine* engine, const char* transfer_id, const char* local_path, const char* remote_path);

// Event & Video Polling (non-blocking; returns NULL if queue empty)
// Event JSON envelope: { "event": "device_discovered|pairing_required|connected|disconnected|control|file_progress|error", "data": { ... } }
char* eclipse_poll_event(EclipseEngine* engine);
EclipseVideoFrame* eclipse_poll_video_frame(EclipseEngine* engine);

// Memory Deallocation
void eclipse_free_string(char* ptr);
void eclipse_free_video_frame(EclipseVideoFrame* frame);
```

---

## 5. JNI Contract (`android/` Kotlin -> `core/` Rust)

Kotlin class: `com.eclipse.app.nativebridge.NativeBridge`  
Shared library: `System.loadLibrary("eclipse_core")`

```kotlin
package com.eclipse.app.nativebridge

object NativeBridge {
    init { System.loadLibrary("eclipse_core") }

    external fun nativeInit(storageDir: String, deviceName: String): Long
    external fun nativeShutdown(handle: Long)

    external fun nativeGetLocalIdentity(handle: Long): String
    external fun nativeListPairedDevices(handle: Long): String
    external fun nativeRevokeDevice(handle: Long, deviceId: String): Boolean

    external fun nativeStartServer(handle: Long, preferredPort: Int): Int // returns bound UDP port or -1
    external fun nativeStopServer(handle: Long)

    external fun nativeStartAdvertising(handle: Long, port: Int, capsCsv: String): Boolean
    external fun nativeStopAdvertising(handle: Long)

    external fun nativeRespondPairing(handle: Long, deviceId: String, accepted: Boolean): Boolean
    external fun nativeDisconnect(handle: Long)

    external fun nativeSendControl(handle: Long, controlJson: String): Boolean
    external fun nativeSendVideoFrame(
        handle: Long,
        codec: Int,
        flags: Int,
        ptsUs: Long,
        width: Int,
        height: Int,
        data: ByteArray
    ): Boolean

    external fun nativeSendFile(handle: Long, transferId: String, localPath: String, remotePath: String): Boolean
    external fun nativePollEvent(handle: Long): String? // JSON event or null
}
```

### 5.1 Event JSON Payloads (`eclipse_poll_event` / `nativePollEvent`)
- `device_discovered`: `{"event":"device_discovered","data":{"device_id":"...","name":"...","host":"192.168.1.42","port":42420,"role":"android","fp":"...","caps":["h264"]}}`
- `pairing_required`: `{"event":"pairing_required","data":{"device_id":"...","device_name":"...","fingerprint":"...","sas_code":"482910"}}`
- `connected`: `{"event":"connected","data":{"device_id":"...","device_name":"..."}}`
- `disconnected`: `{"event":"disconnected","data":{"device_id":"...","reason":"..."}}`
- `control`: `{"event":"control","data":{ ...ControlMessage JSON... }}`
- `file_progress`: `{"event":"file_progress","data":{"transfer_id":"...","bytes_transferred":65536,"total_bytes":1048576,"completed":false,"error":null}}`
- `error`: `{"event":"error","data":{"code":"...","message":"..."}}`
