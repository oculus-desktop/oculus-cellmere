//! The drop-down of an AutoFilter or table header cell: its value checklist and sorting.

use std::sync::Arc;

use gridcraft_engine::Session;
use gridcraft_engine::cmd::data::{FilterChoice, filter_choices, filter_choices_params};
use gridcraft_engine::core::{CellRef, RangeRef};
use gridcraft_engine::model::{AutoFilter, Sheet, Workbook};
use serde_json::{Value, json};

/// The filter whose button sits on a header cell.
pub struct Header {
    pub range: RangeRef,
    /// Set when the filter belongs to a table.
    pub table: Option<String>,
    pub filtered: bool,
}

/// The filter button on `at`, if that cell has one.
pub fn header(sh: &Sheet, at: CellRef) -> Option<Header> {
    if !sh.has_filter_button(at) {
        return None;
    }
    let found = |range: RangeRef| range.start.row == at.row && (range.start.col..=range.end.col).contains(&at.col);
    let offset = |range: RangeRef| at.col - range.start.col;
    if let Some(t) = sh.tables.iter().find(|t| t.filter_button && t.header_row && found(t.range)) {
        let filtered = t.filter.iter().any(|(o, _)| *o == offset(t.range));
        return Some(Header { range: t.range, table: Some(t.name.clone()), filtered });
    }
    let af = sh.autofilter.as_ref().filter(|af| found(af.range))?;
    Some(Header { range: af.range, table: None, filtered: af.criteria.iter().any(|(o, _)| *o == offset(af.range)) })
}

fn column_name(col: u32) -> String {
    CellRef::new(0, col).a1().trim_end_matches(|c: char| c.is_ascii_digit()).to_owned()
}

fn target(session: &Session, params: &Value) -> Result<(usize, u32, Header), String> {
    let doc = session.doc().map_err(|e| e.to_string())?;
    let sheet = doc.wb.active_sheet();
    let sh = doc.wb.sheet(sheet).ok_or("no sheet")?;
    let number = |name: &str| params.get(name).and_then(Value::as_u64).and_then(|n| u32::try_from(n).ok()).ok_or(format!("{name} is required"));
    let at = CellRef::new(number("row")?, number("col")?);
    let header = header(sh, at).ok_or("This cell has no filter button.")?;
    Ok((sheet, at.col, header))
}

/// The checklist for one column. A table's filter is offered to the engine as the sheet's own,
/// which is the only one it lists values for.
fn choices_of(wb: &Arc<Workbook>, sheet: usize, col: u32, header: &Header) -> Vec<FilterChoice> {
    let Some(name) = &header.table else { return filter_choices(wb, sheet, col) };
    let mut copy = Workbook::clone(wb);
    let Some(sh) = copy.sheets.get_mut(sheet).map(Arc::make_mut) else { return Vec::new() };
    let Some(criteria) = sh.tables.iter().find(|t| &t.name == name).map(|t| t.filter.clone()) else { return Vec::new() };
    sh.autofilter = Some(AutoFilter { range: header.range, criteria });
    filter_choices(&copy, sheet, col)
}

/// `{row, col}` → `{values: [{label, checked}], range}`.
pub fn choices(session: &Session, params: &Value) -> Result<Value, String> {
    let (sheet, col, header) = target(session, params)?;
    let wb = session.doc().map_err(|e| e.to_string())?.wb.clone();
    let values: Vec<Value> =
        choices_of(&wb, sheet, col, &header).iter().map(|c| json!({"label": c.label, "checked": c.checked})).collect();
    Ok(json!({"values": values, "range": header.range.a1()}))
}

/// `{row, col, checked: [bool]}`, one flag for each value `choices` listed, in order.
pub fn apply(session: &mut Session, params: &Value) -> Result<Value, String> {
    let (sheet, col, header) = target(session, params)?;
    let wb = session.doc().map_err(|e| e.to_string())?.wb.clone();
    let list = choices_of(&wb, sheet, col, &header);
    let flags = params.get("checked").and_then(Value::as_array).ok_or("checked is required")?;
    if flags.len() != list.len() {
        return Err("The column changed. Open the filter again.".to_owned());
    }
    let checks: Vec<(&FilterChoice, bool)> = list.iter().zip(flags.iter().map(|f| f.as_bool().unwrap_or(false))).collect();
    let mut command = filter_choices_params(&column_name(col), &checks);
    if let (Some(name), Some(o)) = (&header.table, command.as_object_mut()) {
        o.insert("table".into(), name.clone().into());
    }
    session.execute("data.filterBy", command).map_err(|e| e.to_string())
}

/// `{row, col, descending}`: sorts the filtered rows by this column, keeping the header in place.
pub fn sort(session: &mut Session, params: &Value) -> Result<Value, String> {
    let (_, col, header) = target(session, params)?;
    let order = if params.get("descending").and_then(Value::as_bool).unwrap_or(false) { "desc" } else { "asc" };
    let command = json!({"range": header.range.a1(), "header": true, "keys": [{"column": column_name(col), "order": order}]});
    session.execute("data.sort", command).map_err(|e| e.to_string())
}
