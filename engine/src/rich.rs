//! Whether a workbook file formats parts of a cell's text differently ("rich text"). GridCraft
//! reads such a cell as plain text, so saving would drop that formatting; the UI warns first.
//! To be removed once the engine keeps the runs.

use std::io::{Cursor, Read};


/// Most of a package part that is searched.
const MAX_PART: u64 = 256 * 1024 * 1024;

/// False for anything that is not an Excel package, or cannot be read.
pub fn file_has_rich_text(path: &str, password: Option<&str>) -> bool {
    let Ok(mut bytes) = std::fs::read(path) else { return false };
    if let Some(password) = password
        && !bytes.starts_with(b"PK")
        && let Ok(plain) = gridcraft_xlsx::decrypt(&bytes, password)
    {
        bytes = plain;
    }
    has_rich_text(&bytes)
}

fn has_rich_text(bytes: &[u8]) -> bool {
    let Ok(mut zip) = zip::ZipArchive::new(Cursor::new(bytes)) else { return false };
    let parts: Vec<String> = zip
        .file_names()
        .filter_map(Result::ok)
        .filter(|n| n.ends_with("sharedStrings.xml") || (n.starts_with("xl/worksheets/") && n.ends_with(".xml")))
        .map(|n| n.into_owned())
        .collect();
    parts.iter().any(|name| {
        let mut xml = Vec::new();
        let read = zip.by_name(name).ok().is_some_and(|f| f.take(MAX_PART).read_to_end(&mut xml).is_ok());
        read && has_run(&xml)
    })
}

/// A `<r>` element, with or without a namespace prefix: a run with its own formatting.
fn has_run(xml: &[u8]) -> bool {
    xml.split(|&b| b == b'<').skip(1).any(|tag| {
        let name = tag.split(|&b| b == b'>' || b == b' ').next().unwrap_or_default();
        !name.starts_with(b"/") && (name == b"r" || name.ends_with(b":r"))
    })
}

#[cfg(test)]
mod tests {
    use super::has_run;

    #[test]
    fn only_runs_count() {
        assert!(has_run(b"<si><r><t>.</t></r></si>"));
        assert!(has_run(b"<x:si><x:r><x:t>.</x:t></x:r></x:si>"));
        assert!(!has_run(b"<si><t>a</t><rPh sb=\"0\" eb=\"1\"><t>b</t></rPh></si><row r=\"1\"/></r>"));
    }
}
