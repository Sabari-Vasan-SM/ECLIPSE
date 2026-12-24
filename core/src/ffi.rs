#![allow(clippy::missing_safety_doc)]

use crate::engine::EclipseEngine;
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::ptr;

#[repr(C)]
pub struct EclipseVideoFrame {
    pub codec: u8,
    pub flags: u8,
    pub width: u16,
    pub height: u16,
    pub pts_us: u64,
    pub data_len: u32,
    pub data_ptr: *mut u8,
}

unsafe fn cstr_to_str<'a>(ptr: *const c_char) -> Option<&'a str> {
    if ptr.is_null() {
        return None;
    }
    CStr::from_ptr(ptr).to_str().ok()
}

fn to_c_string(s: String) -> *mut c_char {
    match CString::new(s) {
        Ok(cs) => cs.into_raw(),
        Err(_) => ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_engine_new(
    storage_dir: *const c_char,
    device_name: *const c_char,
) -> *mut EclipseEngine {
    let Some(dir) = cstr_to_str(storage_dir) else {
        return ptr::null_mut();
    };
    let name = cstr_to_str(device_name).unwrap_or("ECLIPSE Desktop");
    match EclipseEngine::new(dir, name, "desktop") {
        Ok(engine) => Box::into_raw(Box::new(engine)),
        Err(_) => ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_engine_free(engine: *mut EclipseEngine) {
    if !engine.is_null() {
        let eng = Box::from_raw(engine);
        eng.stop_discovery();
        eng.stop_advertising();
        eng.disconnect();
        eng.stop_server();
        drop(eng);
    }
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_get_local_identity(engine: *mut EclipseEngine) -> *mut c_char {
    if engine.is_null() {
        return ptr::null_mut();
    }
    let eng = &*engine;
    to_c_string(eng.local_identity_json())
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_list_paired_devices(engine: *mut EclipseEngine) -> *mut c_char {
    if engine.is_null() {
        return ptr::null_mut();
    }
    let eng = &*engine;
    match eng.list_paired_devices_json() {
        Ok(json) => to_c_string(json),
        Err(_) => to_c_string("[]".to_string()),
    }
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_revoke_device(
    engine: *mut EclipseEngine,
    device_id: *const c_char,
) -> bool {
    if engine.is_null() {
        return false;
    }
    let Some(id) = cstr_to_str(device_id) else {
        return false;
    };
    let eng = &*engine;
    eng.revoke_device(id).unwrap_or(false)
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_start_discovery(engine: *mut EclipseEngine) -> bool {
    if engine.is_null() {
        return false;
    }
    let eng = &*engine;
    eng.start_discovery().is_ok()
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_stop_discovery(engine: *mut EclipseEngine) {
    if !engine.is_null() {
        let eng = &*engine;
        eng.stop_discovery();
    }
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_connect(
    engine: *mut EclipseEngine,
    host: *const c_char,
    port: u16,
    expected_device_id: *const c_char,
) -> bool {
    if engine.is_null() {
        return false;
    }
    let Some(host_str) = cstr_to_str(host) else {
        return false;
    };
    let expected = cstr_to_str(expected_device_id);
    let eng = &*engine;
    eng.connect(host_str, port, expected).is_ok()
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_disconnect(engine: *mut EclipseEngine) {
    if !engine.is_null() {
        let eng = &*engine;
        eng.disconnect();
    }
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_confirm_pairing(
    engine: *mut EclipseEngine,
    device_id: *const c_char,
    accepted: bool,
) -> bool {
    if engine.is_null() {
        return false;
    }
    let id = cstr_to_str(device_id).unwrap_or("");
    let eng = &*engine;
    eng.confirm_pairing(id, accepted)
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_send_control(
    engine: *mut EclipseEngine,
    control_json: *const c_char,
) -> bool {
    if engine.is_null() {
        return false;
    }
    let Some(json) = cstr_to_str(control_json) else {
        return false;
    };
    let eng = &*engine;
    eng.send_control_json(json).is_ok()
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_send_file(
    engine: *mut EclipseEngine,
    transfer_id: *const c_char,
    local_path: *const c_char,
    remote_path: *const c_char,
) -> bool {
    if engine.is_null() {
        return false;
    }
    let (Some(tid), Some(lpath), Some(rpath)) = (
        cstr_to_str(transfer_id),
        cstr_to_str(local_path),
        cstr_to_str(remote_path),
    ) else {
        return false;
    };
    let eng = &*engine;
    eng.send_file(tid, lpath, rpath).is_ok()
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_poll_event(engine: *mut EclipseEngine) -> *mut c_char {
    if engine.is_null() {
        return ptr::null_mut();
    }
    let eng = &*engine;
    match eng.poll_event() {
        Some(ev) => to_c_string(ev),
        None => ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_poll_video_frame(
    engine: *mut EclipseEngine,
) -> *mut EclipseVideoFrame {
    if engine.is_null() {
        return ptr::null_mut();
    }
    let eng = &*engine;
    let Some(frame) = eng.poll_video_frame() else {
        return ptr::null_mut();
    };
    let mut boxed_data = frame.data.into_boxed_slice();
    let data_len = boxed_data.len() as u32;
    let data_ptr = boxed_data.as_mut_ptr();
    std::mem::forget(boxed_data);

    Box::into_raw(Box::new(EclipseVideoFrame {
        codec: frame.codec,
        flags: frame.flags,
        width: frame.width,
        height: frame.height,
        pts_us: frame.pts_us,
        data_len,
        data_ptr,
    }))
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

#[no_mangle]
pub unsafe extern "C" fn eclipse_free_video_frame(frame: *mut EclipseVideoFrame) {
    if !frame.is_null() {
        let boxed = Box::from_raw(frame);
        if !boxed.data_ptr.is_null() && boxed.data_len > 0 {
            let slice_ptr =
                std::ptr::slice_from_raw_parts_mut(boxed.data_ptr, boxed.data_len as usize);
            drop(Box::from_raw(slice_ptr));
        }
        drop(boxed);
    }
}
