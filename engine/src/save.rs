//! Saving and exporting, including to online accounts through the document portal.
//!
//! The engine saves safely: a temporary file beside the workbook, renamed over it. For a file the
//! portal exports from a GVfs mount that fails with "Operation not supported", while writing into
//! the file itself works. For those the workbook is encoded in memory and written into the
//! destination, keeping the old bytes to put back on failure. (Not by saving to a staging path:
//! GridCraft records where a workbook was saved, and rewrites its links for that folder.)

use std::ffi::{CString, c_char, c_void};
use std::io::Write;
use std::os::unix::ffi::OsStrExt;
use std::path::Path;

use gridcraft_engine::Session;
use gridcraft_engine::io::{self, FileKind};
use serde_json::{Value, json};

unsafe extern "C" {
    fn getxattr(path: *const c_char, name: *const c_char, value: *mut c_void, size: usize) -> isize;
}

/// Where the document portal says `path` really lives, if it is a portal file.
fn host_path(path: &Path) -> Option<Vec<u8>> {
    let path = CString::new(path.as_os_str().as_bytes()).ok()?;
    let name = CString::new("user.document-portal.host-path").ok()?;
    let mut buf = vec![0u8; 4096];
    // SAFETY: both strings are NUL-terminated and `buf` is writable for the length passed.
    let n = unsafe { getxattr(path.as_ptr(), name.as_ptr(), buf.as_mut_ptr().cast(), buf.len()) };
    buf.truncate(usize::try_from(n).ok()?);
    Some(buf)
}

fn is_online_account(path: &str) -> bool {
    host_path(Path::new(path)).is_some_and(|p| p.windows(6).any(|w| w == b"/gvfs/"))
}

fn unsupported(error: &str) -> bool {
    error.contains("(os error 95)")
}

fn is_text(kind: Option<FileKind>) -> bool {
    matches!(kind, Some(FileKind::Csv | FileKind::Tsv))
}

/// Saves the workbook as `path`; the format follows the extension.
pub fn save(session: &mut Session, path: &str) -> Result<Value, String> {
    let result = if is_online_account(path) {
        save_in_place(session, path)?
    } else {
        match session.execute("file.saveAs", json!({"path": path})).map_err(|e| e.to_string()) {
            Err(e) if unsupported(&e) => save_in_place(session, path)?,
            other => other?,
        }
    };
    // The engine keeps a CSV or TSV save "unsaved" because it drops formatting. The UI has asked
    // about that already, so here the file is the workbook's own.
    if is_text(FileKind::from_path(path)) {
        let doc = session.doc_mut().map_err(|e| e.to_string())?;
        doc.saved = doc.wb.clone();
        doc.path = Some(path.to_owned());
    }
    if let Ok(doc) = session.doc_mut()
        && doc.path.as_deref() == Some(path)
        && let Some(name) = Path::new(path).file_name()
    {
        doc.title = name.to_string_lossy().into_owned();
    }
    Ok(result)
}

/// Writes into the destination itself.
pub fn save_in_place(session: &mut Session, path: &str) -> Result<Value, String> {
    let doc = session.doc_mut().map_err(|e| e.to_string())?;
    let kind = FileKind::from_path(path).ok_or("Unknown file format. Save as .xlsx, .xlsm, .csv or .tsv.")?;
    if doc.read_only_source.as_deref() == Some(path) {
        return Err("This file is reserved by its author and open read-only. Save As to another file.".to_owned());
    }
    let bytes = io::save_bytes_as(&doc.wb, path, kind).map_err(|e| e.to_string())?;
    write_into(Path::new(path), &bytes).map_err(|e| format!("{path}: {e}"))?;
    if matches!(kind, FileKind::Xlsx | FileKind::Json) {
        doc.saved = doc.wb.clone();
        doc.path = Some(path.to_owned());
    }
    Ok(json!({"path": path, "bytes": bytes.len()}))
}

/// Writes a PDF of the active sheet; the workbook and its file are left alone.
pub fn export_pdf(session: &mut Session, path: &str) -> Result<Value, String> {
    if !is_online_account(path) {
        match session.execute("file.exportPdf", json!({"path": path})).map_err(|e| e.to_string()) {
            Err(e) if unsupported(&e) => {}
            other => return other,
        }
    }
    let made = session.execute("file.exportPdf", json!({})).map_err(|e| e.to_string())?;
    let bytes = made.get("base64").and_then(Value::as_str).and_then(io::base64_decode).ok_or("the PDF could not be produced")?;
    write_into(Path::new(path), &bytes).map_err(|e| format!("{path}: {e}"))?;
    Ok(json!({"path": path, "bytes": bytes.len()}))
}

/// Replaces the contents of `target` in place, putting the old contents back if that fails.
fn write_into(target: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let old = match std::fs::read(target) {
        Ok(old) => Some(old),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
        Err(e) => return Err(e),
    };
    let write = |bytes: &[u8]| {
        let mut file = std::fs::File::create(target)?;
        file.write_all(bytes)?;
        file.sync_all()
    };
    write(bytes).inspect_err(|_| {
        if let Some(old) = &old {
            let _ = write(old);
        }
    })
}
