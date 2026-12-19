//! C ABI for Cellmere. Opaque handles and JSON strings only; no engine types cross the boundary.
//!
//! Threading: a `CmSession` is not thread-safe. The UI creates, uses and frees it on one worker
//! thread.
//!
//! Every entry point is wrapped in `catch_unwind`: a panic inside the engine becomes an error
//! code plus a message from `cm_session_error`, never an abort of the host application.

pub mod filter;
pub mod macros;
pub mod objects;
pub mod region;
pub mod save;
pub mod session;
pub mod view;

use std::ffi::c_char;

use oculus_craft_ffi::ffi::{self, Slot, json_arg, text};
use serde_json::Value;
use session::Workbench;

pub const CM_OK: i32 = ffi::OK;
/// Bad argument (null pointer, not UTF-8, not JSON).
pub const CM_EINVAL: i32 = ffi::EINVAL;
/// The engine reported an error; see `cm_session_error`.
pub const CM_EENGINE: i32 = ffi::EENGINE;
/// The engine panicked; the session is still usable but the operation did not happen.
pub const CM_EPANIC: i32 = ffi::EPANIC;

pub struct CmSession {
    bench: Workbench,
    slot: Slot,
}

oculus_craft_ffi::handle_exports!(CmSession, free: cm_session_free, error: cm_session_error, result: cm_session_result, string_free: cm_string_free);

/// Runs `f` on the session, turning an error or panic into a status code.
fn guard(s: &mut CmSession, f: impl FnOnce(&mut Workbench) -> Result<Option<Value>, String>) -> i32 {
    let CmSession { bench, slot } = s;
    slot.guard(|| f(bench))
}

/// A new session with no workbook, or NULL on failure.
#[unsafe(no_mangle)]
pub extern "C" fn cm_session_new() -> *mut CmSession {
    std::panic::catch_unwind(|| Box::into_raw(Box::new(CmSession { bench: Workbench::new(), slot: Slot::default() }))).unwrap_or(std::ptr::null_mut())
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
            s.slot.fail(e);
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
            s.slot.fail(e);
            return CM_EINVAL;
        }
    };
    guard(s, |b| b.run(command, params).map(Some))
}

/// Returns the string a query produced, or NULL after recording why.
fn query(session: *mut CmSession, f: impl FnOnce(&mut Workbench) -> Result<Value, String>) -> *mut c_char {
    // SAFETY: callers pass a valid or null pointer.
    let Some(CmSession { bench, slot }) = (unsafe { session.as_mut() }) else { return std::ptr::null_mut() };
    slot.query(|| f(bench))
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
