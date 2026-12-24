#![allow(clippy::missing_safety_doc)]

use crate::engine::EclipseEngine;
use crate::protocol::VideoFrame;
use jni::objects::{JByteArray, JClass, JString};
use jni::sys::{jboolean, jint, jlong, jstring, JNI_FALSE, JNI_TRUE};
use jni::JNIEnv;

unsafe fn engine_ref<'a>(handle: jlong) -> Option<&'a EclipseEngine> {
    if handle == 0 {
        None
    } else {
        Some(&*(handle as *const EclipseEngine))
    }
}

fn get_string(env: &mut JNIEnv, s: JString) -> Option<String> {
    env.get_string(&s).ok().map(|js| js.into())
}

#[no_mangle]
pub extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeInit(
    mut env: JNIEnv,
    _class: JClass,
    storage_dir: JString,
    device_name: JString,
) -> jlong {
    let Some(dir) = get_string(&mut env, storage_dir) else {
        return 0;
    };
    let name = get_string(&mut env, device_name).unwrap_or_else(|| "ECLIPSE Android".to_string());
    match EclipseEngine::new(dir, &name, "android") {
        Ok(eng) => Box::into_raw(Box::new(eng)) as jlong,
        Err(_) => 0,
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeShutdown(
    _env: JNIEnv,
    _class: JClass,
    handle: jlong,
) {
    if handle != 0 {
        let eng = Box::from_raw(handle as *mut EclipseEngine);
        eng.stop_advertising();
        eng.disconnect();
        eng.stop_server();
        drop(eng);
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeGetLocalIdentity(
    env: JNIEnv,
    _class: JClass,
    handle: jlong,
) -> jstring {
    let json = engine_ref(handle)
        .map(|e| e.local_identity_json())
        .unwrap_or_else(|| "{}".to_string());
    env.new_string(json)
        .map(|s| s.into_raw())
        .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeListPairedDevices(
    env: JNIEnv,
    _class: JClass,
    handle: jlong,
) -> jstring {
    let json = engine_ref(handle)
        .and_then(|e| e.list_paired_devices_json().ok())
        .unwrap_or_else(|| "[]".to_string());
    env.new_string(json)
        .map(|s| s.into_raw())
        .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeRevokeDevice(
    mut env: JNIEnv,
    _class: JClass,
    handle: jlong,
    device_id: JString,
) -> jboolean {
    let (Some(eng), Some(id)) = (engine_ref(handle), get_string(&mut env, device_id)) else {
        return JNI_FALSE;
    };
    if eng.revoke_device(&id).unwrap_or(false) {
        JNI_TRUE
    } else {
        JNI_FALSE
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeStartServer(
    _env: JNIEnv,
    _class: JClass,
    handle: jlong,
    preferred_port: jint,
) -> jint {
    let Some(eng) = engine_ref(handle) else {
        return -1;
    };
    let port = if preferred_port <= 0 {
        0
    } else {
        preferred_port as u16
    };
    match eng.start_server(port) {
        Ok(bound) => bound as jint,
        Err(_) => -1,
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeStopServer(
    _env: JNIEnv,
    _class: JClass,
    handle: jlong,
) {
    if let Some(eng) = engine_ref(handle) {
        eng.stop_server();
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeStartAdvertising(
    mut env: JNIEnv,
    _class: JClass,
    handle: jlong,
    port: jint,
    caps_csv: JString,
) -> jboolean {
    let Some(eng) = engine_ref(handle) else {
        return JNI_FALSE;
    };
    let caps = get_string(&mut env, caps_csv).unwrap_or_default();
    if port <= 0 || port > u16::MAX as jint {
        return JNI_FALSE;
    }
    if eng.start_advertising(port as u16, &caps).is_ok() {
        JNI_TRUE
    } else {
        JNI_FALSE
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeStopAdvertising(
    _env: JNIEnv,
    _class: JClass,
    handle: jlong,
) {
    if let Some(eng) = engine_ref(handle) {
        eng.stop_advertising();
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeRespondPairing(
    mut env: JNIEnv,
    _class: JClass,
    handle: jlong,
    device_id: JString,
    accepted: jboolean,
) -> jboolean {
    let Some(eng) = engine_ref(handle) else {
        return JNI_FALSE;
    };
    let id = get_string(&mut env, device_id).unwrap_or_default();
    if eng.confirm_pairing(&id, accepted != JNI_FALSE) {
        JNI_TRUE
    } else {
        JNI_FALSE
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeDisconnect(
    _env: JNIEnv,
    _class: JClass,
    handle: jlong,
) {
    if let Some(eng) = engine_ref(handle) {
        eng.disconnect();
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeSendControl(
    mut env: JNIEnv,
    _class: JClass,
    handle: jlong,
    control_json: JString,
) -> jboolean {
    let (Some(eng), Some(json)) = (engine_ref(handle), get_string(&mut env, control_json)) else {
        return JNI_FALSE;
    };
    if eng.send_control_json(&json).is_ok() {
        JNI_TRUE
    } else {
        JNI_FALSE
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeSendVideoFrame(
    env: JNIEnv,
    _class: JClass,
    handle: jlong,
    codec: jint,
    flags: jint,
    pts_us: jlong,
    width: jint,
    height: jint,
    data: JByteArray,
) -> jboolean {
    let Some(eng) = engine_ref(handle) else {
        return JNI_FALSE;
    };
    let Ok(bytes) = env.convert_byte_array(data) else {
        return JNI_FALSE;
    };
    let frame = VideoFrame {
        codec: codec as u8,
        flags: flags as u8,
        pts_us: pts_us as u64,
        width: width as u16,
        height: height as u16,
        data: bytes,
    };
    if eng.send_video_frame(frame).is_ok() {
        JNI_TRUE
    } else {
        JNI_FALSE
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativeSendFile(
    mut env: JNIEnv,
    _class: JClass,
    handle: jlong,
    transfer_id: JString,
    local_path: JString,
    remote_path: JString,
) -> jboolean {
    let (Some(eng), Some(tid), Some(lpath), Some(rpath)) = (
        engine_ref(handle),
        get_string(&mut env, transfer_id),
        get_string(&mut env, local_path),
        get_string(&mut env, remote_path),
    ) else {
        return JNI_FALSE;
    };
    if eng.send_file(&tid, &lpath, &rpath).is_ok() {
        JNI_TRUE
    } else {
        JNI_FALSE
    }
}

#[no_mangle]
pub unsafe extern "system" fn Java_com_eclipse_app_nativebridge_NativeBridge_nativePollEvent(
    env: JNIEnv,
    _class: JClass,
    handle: jlong,
) -> jstring {
    let Some(eng) = engine_ref(handle) else {
        return std::ptr::null_mut();
    };
    match eng.poll_event() {
        Some(ev) => env
            .new_string(ev)
            .map(|s| s.into_raw())
            .unwrap_or(std::ptr::null_mut()),
        None => std::ptr::null_mut(),
    }
}
