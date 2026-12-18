//! C ABI for Cellmere. Opaque handles and JSON strings only; no engine types cross the boundary.
//!
//! Threading: a `CmSession` is not thread-safe. The UI creates, uses and frees it on one worker
//! thread.
//!
//! Every entry point is wrapped in `catch_unwind`: a panic inside the engine becomes an error
//! code plus a message from `cm_session_error`, never an abort of the host application.

pub mod macros;
pub mod save;
pub mod session;
pub mod view;

use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};

use serde_json::Value;
use session::Workbench;

pub const CM_OK: i32 = 0;
/// Bad argument (null pointer, not UTF-8, not JSON).
pub const CM_EINVAL: i32 = 1;
/// The engine reported an error; see `cm_session_error`.
pub const CM_EENGINE: i32 = 2;
/// The engine panicked; the session is still usable but the operation did not happen.
pub const CM_EPANIC: i32 = 3;

pub struct CmSession {
    bench: Workbench,
    error: Option<CString>,
    /// JSON result of the last successful call that has one.
    result: Option<CString>,
}

fn c_string(s: impl Into<Vec<u8>>) -> Option<CString> {
    let bytes: Vec<u8> = s.into().into_iter().filter(|b| *b != 0).collect();
    CString::new(bytes).ok()
}

fn into_raw(s: String) -> *mut c_char {
    c_string(s).map_or(std::ptr::null_mut(), CString::into_raw)
}

fn panic_message(p: &Box<dyn std::any::Any + Send>) -> String {
    p.downcast_ref::<&str>()
        .map(|s| (*s).to_owned())
        .or_else(|| p.downcast_ref::<String>().cloned())
        .unwrap_or_else(|| "internal engine error".to_owned())
}

/// # Safety
/// `p` is NULL or a NUL-terminated string that outlives the returned borrow.
unsafe fn text<'a>(p: *const c_char) -> Option<&'a str> {
    if p.is_null() {
        return None;
    }
    // SAFETY: non-null and NUL-terminated per the caller's contract.
    unsafe { CStr::from_ptr(p) }.to_str().ok()
}

/// NULL or empty means `{}`.
///
/// # Safety
/// As [`text`].
unsafe fn json_arg(p: *const c_char) -> Result<Value, String> {
    if p.is_null() {
        return Ok(Value::Object(Default::default()));
    }
    // SAFETY: forwarded from the caller.
    match unsafe { text(p) } {
        Some("") => Ok(Value::Object(Default::default())),
        Some(s) => serde_json::from_str(s).map_err(|e| format!("invalid JSON: {e}")),
        None => Err("parameters are not valid UTF-8".to_owned()),
    }
}

/// Runs `f` on the session, turning an error or panic into a status code.
fn guard(s: &mut CmSession, f: impl FnOnce(&mut Workbench) -> Result<Option<Value>, String>) -> i32 {
    s.error = None;
    s.result = None;
    match catch_unwind(AssertUnwindSafe(|| f(&mut s.bench))) {
        Ok(Ok(value)) => {
            s.result = value.and_then(|v| c_string(v.to_string()));
            CM_OK
        }
        Ok(Err(e)) => {
            s.error = c_string(e);
            CM_EENGINE
        }
        Err(p) => {
            s.error = c_string(panic_message(&p));
            CM_EPANIC
        }
    }
}

/// A new session with no workbook, or NULL on failure.
#[unsafe(no_mangle)]
pub extern "C" fn cm_session_new() -> *mut CmSession {
    catch_unwind(|| Box::into_raw(Box::new(CmSession { bench: Workbench::new(), error: None, result: None }))).unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// `session` must come from `cm_session_new` and not be used afterwards.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_free(session: *mut CmSession) {
    if !session.is_null() {
        // SAFETY: from Box::into_raw, freed once. A panic while dropping must not unwind into C.
        let _ = catch_unwind(AssertUnwindSafe(|| drop(unsafe { Box::from_raw(session) })));
    }
}

/// The last error message, or NULL. Owned by the session; valid until the next call on it.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_error(session: *const CmSession) -> *const c_char {
    // SAFETY: valid or null per the contract.
    unsafe { session.as_ref() }.and_then(|s| s.error.as_deref()).map_or(std::ptr::null(), CStr::as_ptr)
}

/// The JSON result of the last call, or NULL. Owned by the session; valid until the next call.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_result(session: *const CmSession) -> *const c_char {
    // SAFETY: valid or null per the contract.
    unsafe { session.as_ref() }.and_then(|s| s.result.as_deref()).map_or(std::ptr::null(), CStr::as_ptr)
}

/// # Safety
/// `s` must be NULL or a string returned by this library.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_string_free(s: *mut c_char) {
    if !s.is_null() {
        // SAFETY: from CString::into_raw.
        drop(unsafe { CString::from_raw(s) });
    }
}

/// Opens a workbook, replacing the current one only on success. `options_json` may carry
/// `password`, `readOnly` and `csvAsText`.
///
/// # Safety
/// `session` must be valid; the strings NUL-terminated or (options) NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_open(session: *mut CmSession, path: *const c_char, options_json: *const c_char) -> i32 {
    // SAFETY: pointers are valid or null per the contract.
    let (Some(s), Some(path)) = (unsafe { session.as_mut() }, unsafe { text(path) }) else { return CM_EINVAL };
    // SAFETY: as above.
    let options = match unsafe { json_arg(options_json) } {
        Ok(v) => v,
        Err(e) => {
            s.error = c_string(e);
            return CM_EINVAL;
        }
    };
    guard(s, |b| b.open(path, options).map(Some))
}

/// Replaces the workbook with a new untitled one: blank when `sample` is NULL, else the named built-in
/// sample (`budget`, `sales`, `grades`).
///
/// # Safety
/// `session` must be valid; `sample` NULL or NUL-terminated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_new_workbook(session: *mut CmSession, sample: *const c_char) -> i32 {
    // SAFETY: valid or null per the contract.
    let Some(s) = (unsafe { session.as_mut() }) else { return CM_EINVAL };
    // SAFETY: NULL or NUL-terminated per the contract.
    let sample = if sample.is_null() { None } else { unsafe { text(sample) } };
    guard(s, |b| b.new_workbook(sample).map(|()| None))
}

/// Runs an engine command (`cell.set`, `home.bold`) or one of Cellmere's `cm.*` commands.
///
/// # Safety
/// `session` must be valid; `command` NUL-terminated; `params_json` NUL-terminated or NULL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_run(session: *mut CmSession, command: *const c_char, params_json: *const c_char) -> i32 {
    // SAFETY: pointers are valid or null per the contract.
    let (Some(s), Some(command)) = (unsafe { session.as_mut() }, unsafe { text(command) }) else { return CM_EINVAL };
    // SAFETY: as above.
    let params = match unsafe { json_arg(params_json) } {
        Ok(v) => v,
        Err(e) => {
            s.error = c_string(e);
            return CM_EINVAL;
        }
    };
    guard(s, |b| b.run(command, params).map(Some))
}

/// Returns the string a query produced, or NULL after recording why.
fn query(session: *mut CmSession, f: impl FnOnce(&mut Workbench) -> Result<Value, String>) -> *mut c_char {
    // SAFETY: callers pass a valid or null pointer.
    let Some(s) = (unsafe { session.as_mut() }) else { return std::ptr::null_mut() };
    match catch_unwind(AssertUnwindSafe(|| f(&mut s.bench))) {
        Ok(Ok(v)) => into_raw(v.to_string()),
        Ok(Err(e)) => {
            s.error = c_string(e);
            std::ptr::null_mut()
        }
        Err(p) => {
            s.error = c_string(panic_message(&p));
            std::ptr::null_mut()
        }
    }
}

/// Document state as JSON (see `session::Workbench::state`). Free with `cm_string_free`.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_state(session: *mut CmSession) -> *mut c_char {
    query(session, |b| Ok(b.state()))
}

/// What the engine asked the UI to do since the last call, as a JSON array.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_take_requests(session: *mut CmSession) -> *mut c_char {
    query(session, |b| Ok(b.take_requests()))
}

/// Row or column sizes of a sheet. Free with `cm_string_free`.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_axis(session: *mut CmSession, sheet: i32, columns: i32) -> *mut c_char {
    query(session, |b| view::axis(b, usize::try_from(sheet).map_err(|_| "no such sheet".to_owned())?, columns != 0))
}

/// The cells inside the requested rectangles (see `view::viewport`). Free with `cm_string_free`.
///
/// # Safety
/// `session` must be valid; `request_json` NUL-terminated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_viewport(session: *mut CmSession, request_json: *const c_char) -> *mut c_char {
    // SAFETY: forwarded from the caller.
    let request = unsafe { json_arg(request_json) };
    query(session, |b| view::viewport(b, &request?))
}

/// Drawing instructions for a chart at `width` x `height` pixels. Free with `cm_string_free`.
///
/// # Safety
/// `session` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cm_session_chart(session: *mut CmSession, sheet: i32, id: u32, width: f32, height: f32) -> *mut c_char {
    query(session, |b| view::chart(b, usize::try_from(sheet).map_err(|_| "no such sheet".to_owned())?, id, width, height))
}
