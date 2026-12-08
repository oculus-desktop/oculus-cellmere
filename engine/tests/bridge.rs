//! The bridge, driven the way the UI drives it.

use cellmere_engine::session::Workbench;
use cellmere_engine::view;
use serde_json::{Value, json};

fn bench() -> Workbench {
    let mut b = Workbench::new();
    b.new_workbook().unwrap();
    b
}

fn set(b: &mut Workbench, cell: &str, input: &str) {
    b.run("cm.commit", json!({"cell": cell, "input": input})).unwrap();
}

fn shown(b: &mut Workbench, row: u64, col: u64) -> Option<Value> {
    let v = view::viewport(b, &json!({"panes": [[0, 0, 50, 20]]})).unwrap();
    v["cells"].as_array().unwrap().iter().find(|c| c["r"] == row && c["c"] == col).cloned()
}

#[test]
fn formulas_calculate_and_reach_the_viewport() {
    let mut b = bench();
    set(&mut b, "A1", "2");
    set(&mut b, "A2", "3");
    set(&mut b, "A3", "=SUM(A1:A2)");
    let cell = shown(&mut b, 2, 0).unwrap();
    assert_eq!(cell["t"], "5");
    assert_eq!(cell["n"], true);
    let state = b.state();
    assert_eq!(state["open"], true);
    assert_eq!(state["dirty"], true);
}

#[test]
fn styles_are_shared_and_resolved() {
    let mut b = bench();
    set(&mut b, "A1", "x");
    set(&mut b, "B1", "y");
    b.run("home.bold", json!({"range": "A1:B1"})).unwrap();
    let v = view::viewport(&mut b, &json!({"panes": [[0, 0, 5, 5]]})).unwrap();
    assert_eq!(v["styles"].as_array().unwrap().len(), 1);
    assert_eq!(v["styles"][0]["bold"], true);
}

#[test]
fn axis_reports_only_changed_lines() {
    let mut b = bench();
    let before = view::axis(&mut b, 0, true).unwrap();
    assert_eq!(before["count"], 16_384);
    assert!(before["lines"].as_array().unwrap().is_empty());
    b.run("home.columnWidth", json!({"cols": "B", "width": 30})).unwrap();
    let after = view::axis(&mut b, 0, true).unwrap();
    assert_eq!(after["lines"][0][0], 1);
}

#[test]
fn far_cells_do_not_need_the_rows_between() {
    let mut b = bench();
    set(&mut b, "XFD1048576", "end");
    let v = view::viewport(&mut b, &json!({"panes": [[1_048_500, 16_370, 1_048_575, 16_383]]})).unwrap();
    assert_eq!(v["cells"][0]["t"], "end");
}

#[test]
fn gridcraft_macros_and_file_commands_are_refused() {
    let mut b = bench();
    for command in ["macro.run", "automate.runScript", "file.open", "file.close"] {
        assert!(b.run(command, json!({})).is_err(), "{command} ran");
    }
}

#[test]
fn a_failed_open_keeps_the_workbook() {
    let mut b = bench();
    set(&mut b, "A1", "keep me");
    assert!(b.open("/nonexistent/book.xlsx", json!({})).is_err());
    assert_eq!(shown(&mut b, 0, 0).unwrap()["t"], "keep me");
}

#[test]
fn saved_workbooks_open_again() {
    let dir = std::env::temp_dir().join(format!("cellmere-bridge-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("round-trip.xlsx");
    let path = path.to_str().unwrap();
    let mut b = bench();
    set(&mut b, "A1", "41");
    set(&mut b, "B1", "=A1+1");
    b.run("cm.save", json!({"path": path})).unwrap();
    assert_eq!(b.state()["dirty"], false);
    let mut other = Workbench::new();
    other.open(path, json!({})).unwrap();
    assert_eq!(shown(&mut other, 0, 1).unwrap()["t"], "42");
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn writing_into_the_destination_saves_and_a_failure_stays_unsaved() {
    let dir = std::env::temp_dir().join(format!("cellmere-inplace-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("book.xlsx");
    std::fs::write(&path, b"old").unwrap();
    let path = path.to_str().unwrap();
    let mut b = bench();
    set(&mut b, "A1", "1");
    cellmere_engine::save::save_in_place(&mut b.session, path).unwrap();
    assert!(std::fs::read(path).unwrap().starts_with(b"PK"));
    assert_eq!(b.state()["dirty"], false);
    set(&mut b, "A2", "2");
    assert!(cellmere_engine::save::save_in_place(&mut b.session, "/nonexistent-cellmere/book.xlsx").is_err());
    assert_eq!(b.state()["dirty"], true);
    assert_eq!(b.state()["path"], path);
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_csv_save_counts_as_saved_and_pdf_export_writes_a_pdf() {
    let dir = std::env::temp_dir().join(format!("cellmere-csv-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let csv = dir.join("data.csv");
    let pdf = dir.join("data.pdf");
    let mut b = bench();
    set(&mut b, "A1", "name");
    b.run("cm.save", json!({"path": csv.to_str().unwrap()})).unwrap();
    assert_eq!(b.state()["dirty"], false);
    b.run("cm.exportPdf", json!({"path": pdf.to_str().unwrap()})).unwrap();
    assert!(std::fs::read(&pdf).unwrap().starts_with(b"%PDF"));
    std::fs::remove_dir_all(dir).unwrap();
}
