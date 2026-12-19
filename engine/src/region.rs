//! Excel's "expand the selection?" question: sorting or removing duplicates in one column of a
//! table would leave the other columns behind, so the UI asks first.

use gridcraft_engine::DocState;
use gridcraft_engine::core::{CellRef, MAX_ROWS, RangeRef};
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

/// What double-clicking the fill handle fills: down as far as the data beside the selection goes
/// (the column to its left, else the one to its right). Null when there is none.
pub fn fill_down(doc: &DocState) -> Value {
    let selection = &doc.selection;
    let Some(sheet) = doc.wb.active() else { return Value::Null };
    if selection.ranges.len() != 1 {
        return Value::Null;
    }
    let picked = selection.current();
    let filled = |row, col| sheet.cell(CellRef::new(row, col)).is_some_and(|c| c.has_content());
    let beside = [picked.start.col.checked_sub(1), Some(picked.end.col + 1)];
    for col in beside.into_iter().flatten() {
        let mut last = picked.end.row;
        while last + 1 < MAX_ROWS && filled(last + 1, col) {
            last += 1;
        }
        if last > picked.end.row {
            let target = RangeRef::new(picked.start, CellRef::new(last, picked.end.col));
            return json!({"source": picked.a1(), "target": target.a1()});
        }
    }
    Value::Null
}
