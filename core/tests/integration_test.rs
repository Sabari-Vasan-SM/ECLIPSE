use eclipse_core::engine::EclipseEngine;
use eclipse_core::ffi::{
    eclipse_engine_free, eclipse_engine_new, eclipse_free_string, eclipse_get_local_identity,
    eclipse_list_paired_devices, eclipse_poll_event,
};
use eclipse_core::protocol::{ControlMessage, VideoFrame, CODEC_H264, VIDEO_FLAG_KEYFRAME};
use serde_json::Value;
use std::ffi::{CStr, CString};
use std::time::{Duration, Instant};
use tempfile::TempDir;

fn poll_until<F>(engine: &EclipseEngine, timeout: Duration, mut pred: F) -> Value
where
    F: FnMut(&Value) -> bool,
{
    let deadline = Instant::now() + timeout;
    while Instant::now() < deadline {
        if let Some(raw) = engine.poll_event() {
            let val: Value = serde_json::from_str(&raw).expect("valid event json");
            if pred(&val) {
                return val;
            }
        }
        std::thread::sleep(Duration::from_millis(15));
    }
    panic!("Timed out waiting for matching engine event");
}

#[test]
fn loopback_pairing_control_video_file_and_revocation() {
    let android_dir = TempDir::new().unwrap();
    let desktop_dir = TempDir::new().unwrap();

    let android = EclipseEngine::new(android_dir.path(), "Pixel 9 Pro", "android").unwrap();
    let desktop = EclipseEngine::new(desktop_dir.path(), "MacBook Pro", "desktop").unwrap();

    let port = android.start_server(0).expect("start quic server");
    assert!(port > 0);

    desktop
        .connect("127.0.0.1", port, Some(&android.identity().device_id))
        .expect("connect");

    // Both sides should emit pairing_required with matching 6-digit SAS code
    let android_pair_ev = poll_until(&android, Duration::from_secs(5), |v| {
        v["event"] == "pairing_required"
    });
    let desktop_pair_ev = poll_until(&desktop, Duration::from_secs(5), |v| {
        v["event"] == "pairing_required"
    });

    let sas_android = android_pair_ev["data"]["sas_code"].as_str().unwrap();
    let sas_desktop = desktop_pair_ev["data"]["sas_code"].as_str().unwrap();
    assert_eq!(sas_android.len(), 6);
    assert_eq!(sas_android, sas_desktop);

    // Approve pairing on both Android and Desktop
    let desktop_id = desktop.identity().device_id.clone();
    let android_id = android.identity().device_id.clone();
    assert!(android.confirm_pairing(&desktop_id, true));
    assert!(desktop.confirm_pairing(&android_id, true));

    // Both sides transition to connected
    poll_until(&android, Duration::from_secs(5), |v| v["event"] == "connected");
    poll_until(&desktop, Duration::from_secs(5), |v| v["event"] == "connected");

    // Verify SQLite persistence on both sides
    let android_paired: Value =
        serde_json::from_str(&android.list_paired_devices_json().unwrap()).unwrap();
    let desktop_paired: Value =
        serde_json::from_str(&desktop.list_paired_devices_json().unwrap()).unwrap();
    assert_eq!(android_paired.as_array().unwrap().len(), 1);
    assert_eq!(desktop_paired.as_array().unwrap().len(), 1);

    // Control message (Desktop -> Android)
    let clipboard_msg = ControlMessage::ClipboardUpdate {
        mime_type: "text/plain".into(),
        text: "hello from desktop".into(),
        ts_ms: 1735030000000,
        origin: "desktop".into(),
    };
    desktop
        .send_control_json(&serde_json::to_string(&clipboard_msg).unwrap())
        .unwrap();

    let ctrl_ev = poll_until(&android, Duration::from_secs(5), |v| v["event"] == "control");
    assert_eq!(ctrl_ev["data"]["type"], "ClipboardUpdate");
    assert_eq!(ctrl_ev["data"]["text"], "hello from desktop");

    // Video frame (Android -> Desktop)
    let nal = vec![0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x21];
    let frame = VideoFrame {
        codec: CODEC_H264,
        flags: VIDEO_FLAG_KEYFRAME,
        pts_us: 42_000,
        width: 1920,
        height: 1080,
        data: nal.clone(),
    };
    android.send_video_frame(frame).unwrap();

    let deadline = Instant::now() + Duration::from_secs(5);
    let mut got_frame = None;
    while Instant::now() < deadline {
        if let Some(f) = desktop.poll_video_frame() {
            got_frame = Some(f);
            break;
        }
        std::thread::sleep(Duration::from_millis(15));
    }
    let received_frame = got_frame.expect("desktop received video frame");
    assert_eq!(received_frame.codec, CODEC_H264);
    assert_eq!(received_frame.width, 1920);
    assert_eq!(received_frame.height, 1080);
    assert_eq!(received_frame.data, nal);

    // Chunked P2P file transfer (Desktop -> Android, 150 KiB > 2 chunks)
    let src_file_path = desktop_dir.path().join("sample.bin");
    let payload = vec![0xABu8; 150 * 1024];
    std::fs::write(&src_file_path, &payload).unwrap();

    desktop
        .send_file(
            "xfer-1",
            src_file_path.to_str().unwrap(),
            "Download/sample.bin",
        )
        .unwrap();

    let xfer_done = poll_until(&android, Duration::from_secs(5), |v| {
        v["event"] == "file_progress"
            && v["data"]["transfer_id"] == "xfer-1"
            && v["data"]["completed"] == true
    });
    assert_eq!(
        xfer_done["data"]["bytes_transferred"].as_u64().unwrap(),
        payload.len() as u64
    );

    // Revocation on Android disconnects and removes from active paired list
    assert!(android.revoke_device(&desktop_id).unwrap());
    let after_revoke: Value =
        serde_json::from_str(&android.list_paired_devices_json().unwrap()).unwrap();
    assert_eq!(after_revoke.as_array().unwrap().len(), 0);

    desktop.disconnect();
    android.stop_server();
}

#[test]
fn c_abi_ffi_lifecycle_smoke_test() {
    let dir = TempDir::new().unwrap();
    let c_dir = CString::new(dir.path().to_str().unwrap()).unwrap();
    let c_name = CString::new("FFI Desktop").unwrap();

    unsafe {
        let engine = eclipse_engine_new(c_dir.as_ptr(), c_name.as_ptr());
        assert!(!engine.is_null());

        let id_ptr = eclipse_get_local_identity(engine);
        assert!(!id_ptr.is_null());
        let id_str = CStr::from_ptr(id_ptr).to_str().unwrap().to_string();
        let id_json: Value = serde_json::from_str(&id_str).unwrap();
        assert_eq!(id_json["device_name"], "FFI Desktop");
        assert_eq!(id_json["device_id"].as_str().unwrap().len(), 32);
        eclipse_free_string(id_ptr);

        let paired_ptr = eclipse_list_paired_devices(engine);
        assert!(!paired_ptr.is_null());
        let paired_str = CStr::from_ptr(paired_ptr).to_str().unwrap();
        assert_eq!(paired_str, "[]");
        eclipse_free_string(paired_ptr);

        let ev_ptr = eclipse_poll_event(engine);
        assert!(ev_ptr.is_null());

        eclipse_engine_free(engine);
    }
}
