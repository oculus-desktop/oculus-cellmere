//! Excel's "expand the selection?" question: sorting or removing duplicates in one column of a
//! table would leave the other columns behind, so the UI asks first.

use gridcraft_engine::DocState;
use gridcraft_engine::core::{CellRef, RangeRef};
use gridcraft_engine::selection::current_region;
use serde_json::{Value, json};

/// Null unless the selection is part of one column of a wider block of data. Otherwise `sort` is
/// the selected rows across the whole block (rows stay intact, none outside the selection move)
/// and `whole` is the block itself.
pub fn expansion(doc: &DocState) -> Value {
    let selection = &doc.selection;
    let Some(sheet) = doc.wb.active() else { return Value::Null };
    if selection.ranges.len() != 1 || sheet.table_at(selection.active).is_some() {
        return Value::Null;
    }
    let Some(picked) = sheet.used_range().and_then(|used| selection.current().intersection(&used)) else { return Value::Null };
    if picked.width() != 1 || picked.height() < 2 {
        return Value::Null;
    }
    let column = picked.start.col;
    let Some(filled) = (picked.start.row..=picked.end.row)
        .map(|row| CellRef::new(row, column))
        .find(|at| sheet.cell(*at).is_some_and(|c| c.has_content()))
    else {
        return Value::Null;
    };
    let region = current_region(sheet, filled);
    if region.width() < 2 {
        return Value::Null;
    }
    let sort = RangeRef::new(CellRef::new(picked.start.row, region.start.col), CellRef::new(picked.end.row, region.end.col));
    json!({"sort": sort.a1(), "whole": region.a1()})
}
