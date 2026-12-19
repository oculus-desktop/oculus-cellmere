//! What the dialogs for objects on a sheet need to read: the list around the active cell, a
//! chart's current title and data, and a picture's bytes.

use gridcraft_engine::DocState;
use gridcraft_engine::core::{CellRef, RangeRef};
use gridcraft_engine::selection::current_region;
use serde_json::{Value, json};

/// The block of data around the active cell, in A1 form; null if it is a single cell.
pub fn region(doc: &DocState) -> Value {
    let Some(sheet) = doc.wb.active() else { return Value::Null };
    let region = current_region(sheet, doc.selection.active);
    if region.width() < 2 && region.height() < 2 { Value::Null } else { region.a1().into() }
}

/// `{title, range}` of a chart on the active sheet: `range` covers everything its series read.
pub fn chart(doc: &DocState, id: u64) -> Result<Value, String> {
    let sheet = doc.wb.active().ok_or("no sheet")?;
    let chart = sheet.charts.iter().find(|c| u64::from(c.id) == id).ok_or("no such chart")?;
    let mut bounds: Option<(&str, RangeRef)> = None;
    let parts = chart.series.iter().flat_map(|s| [s.name.as_deref(), s.categories.as_deref(), Some(s.values.as_str())]);
    for formula in parts.flatten() {
        let Some((on, cells)) = formula.rsplit_once('!') else { continue };
        let cells = cells.replace('$', "");
        let Some(range) = RangeRef::parse(&cells).or_else(|| CellRef::parse(&cells).map(|c| RangeRef::new(c, c))) else {
            continue;
        };
        bounds = Some(match bounds {
            Some((first, all)) if first == on => {
                let start = CellRef::new(all.start.row.min(range.start.row), all.start.col.min(range.start.col));
                let end = CellRef::new(all.end.row.max(range.end.row), all.end.col.max(range.end.col));
                (first, RangeRef::new(start, end))
            }
            Some(first) => first,
            None => (on, range),
        });
    }
    let range = bounds.map(|(on, all)| format!("{on}!{}", all.a1()));
    Ok(json!({"title": chart.title, "range": range}))
}

/// `{data}`: the encoded bytes of a picture on the active sheet, in base64.
pub fn picture(doc: &DocState, id: u64) -> Result<Value, String> {
    let sheet = doc.wb.active().ok_or("no sheet")?;
    let image = sheet.images.iter().find(|i| u64::from(i.id) == id).ok_or("no such picture")?;
    Ok(json!({"data": gridcraft_engine::io::base64_encode(&image.data)}))
}
