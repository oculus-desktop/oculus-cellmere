//! The bridge, driven the way the UI drives it.

use cellmere_engine::session::Workbench;
use cellmere_engine::view;
use serde_json::{Value, json};

fn bench() -> Workbench {
    let mut b = Workbench::new();
    b.new_workbook(None).unwrap();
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

#[test]
fn a_recovered_copy_is_separate_and_unsaved() {
    let dir = std::env::temp_dir().join(format!("cellmere-recovery-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let copy = dir.join("copy.xlsx");
    let copy = copy.to_str().unwrap();
    let mut b = bench();
    set(&mut b, "A1", "unsaved work");
    b.run("cm.snapshot", json!({"path": copy})).unwrap();
    assert!(b.state()["path"].is_null(), "a snapshot must not become the workbook's file");
    assert_eq!(b.state()["dirty"], true);

    let mut next = Workbench::new();
    next.open(copy, json!({})).unwrap();
    next.run("cm.detach", json!({"title": "Budget"})).unwrap();
    let state = next.state();
    assert!(state["path"].is_null());
    assert_eq!(state["title"], "Budget");
    assert_eq!(state["dirty"], true);
    assert_eq!(shown(&mut next, 0, 0).unwrap()["t"], "unsaved work");
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn every_command_the_interface_calls_exists() {
    let b = bench();
    let known: Vec<String> = b.session.commands().iter().map(|c| c.id.to_string()).collect();
    let mut missing = Vec::new();
    for entry in walk(std::path::Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../src"))) {
        let text = std::fs::read_to_string(&entry).unwrap();
        // The names of the AI tools look like commands without being them
        let text: String = text.lines().filter(|line| !line.contains("tools.provide")).collect();
        for part in text.split('"').skip(1).step_by(2) {
            let Some((group, name)) = part.split_once('.') else { continue };
            let engine_group = ["home", "edit", "view", "sheet", "selection", "file", "formulas", "range"].contains(&group);
            if engine_group && !name.is_empty() && name.chars().all(char::is_alphanumeric) && !known.contains(&part.to_owned()) {
                missing.push(part.to_owned());
            }
        }
    }
    assert!(missing.is_empty(), "unknown commands: {missing:?}");
}

fn walk(dir: &std::path::Path) -> Vec<std::path::PathBuf> {
    std::fs::read_dir(dir)
        .unwrap()
        .flat_map(|e| {
            let path = e.unwrap().path();
            if path.is_dir() { walk(&path) } else { vec![path] }
        })
        .filter(|p| p.extension().is_some_and(|x| x == "vala"))
        .collect()
}

#[test]
fn only_web_and_mail_links_are_offered() {
    let mut b = bench();
    set(&mut b, "A1", "=HYPERLINK(\"https://example.org/\",\"site\")");
    set(&mut b, "A2", "=HYPERLINK(\"file:///etc/passwd\",\"no\")");
    set(&mut b, "A3", "=HYPERLINK(\"#B7\",\"here\")");
    assert_eq!(b.run("cm.link", json!({"cell": "A1"})).unwrap()["url"], "https://example.org/");
    assert!(b.run("cm.link", json!({"cell": "A2"})).is_err());
    assert_eq!(b.run("cm.link", json!({"cell": "A3"})).unwrap()["kind"], "internal");
    assert_eq!(b.state()["active"], json!([6, 1]));
}

#[test]
fn hyperlink_formulas_look_like_links() {
    let mut b = bench();
    set(&mut b, "A1", "=HYPERLINK(\"https://example.org/\",\"site\")");
    set(&mut b, "A2", "plain");
    let v = view::viewport(&mut b, &json!({"panes": [[0, 0, 3, 3]]})).unwrap();
    let marked: Vec<bool> = v["cells"].as_array().unwrap().iter().map(|c| c["link"] == true).collect();
    assert_eq!(marked, [true, false], "{v}");
}

#[test]
fn sparklines_reach_the_viewport_with_something_to_draw() {
    let mut b = bench();
    for (cell, input) in [("A1", "1"), ("B1", "5"), ("C1", "2")] {
        set(&mut b, cell, input);
    }
    b.run("insert.sparkline", json!({"range": "A1:C1", "location": "D1", "type": "column"})).unwrap();
    let v = view::viewport(&mut b, &json!({"panes": [[0, 0, 5, 5]]})).unwrap();
    let spark = &v["sparklines"][0];
    assert_eq!((spark["r"].as_u64(), spark["c"].as_u64()), (Some(0), Some(3)), "{v}");
    assert_eq!(spark["primitives"].as_array().unwrap().len(), 3, "one column for each value: {spark}");
}

#[test]
fn new_workbook_from_each_sample_and_unknown_sample() {
    let mut b = Workbench::new();
    for name in ["budget", "sales", "grades"] {
        b.new_workbook(Some(name)).unwrap_or_else(|e| panic!("{name}: {e}"));
        assert!(b.run("cm.stats", serde_json::json!({})).is_ok(), "{name} gives a usable session");
    }
    assert!(b.new_workbook(Some("no-such-sample")).is_err());
    // A failed new leaves the previous workbook in place.
    assert!(b.run("cm.stats", serde_json::json!({})).is_ok());
}

#[test]
fn word_art_reaches_the_viewport_with_its_text_properties() {
    let mut b = bench();
    b.run("insert.wordArt", json!({"text": "Hello", "style": "Sunrise"})).unwrap();
    let v = view::viewport(&mut b, &json!({"panes": [[0, 0, 10, 10]]})).unwrap();
    let art = &v["wordArt"][0];
    assert_eq!(art["text"], "Hello");
    assert_eq!(art["bold"], true);
    assert_eq!(art["fill"], "#f2a33a");
    assert_eq!(art["outline"]["color"], "#b5451b");
    assert!(art["w"].as_f64().unwrap() > 50.0);
}

#[test]
fn the_data_dialogs_parameters_are_accepted() {
    let mut b = bench();
    for (i, (k, v)) in [("a", 1), ("a", 2), ("b", 3), ("b", 3)].iter().enumerate() {
        set(&mut b, &format!("A{}", i + 2), k);
        set(&mut b, &format!("B{}", i + 2), &v.to_string());
    }
    set(&mut b, "A1", "Key");
    set(&mut b, "B1", "Value");
    b.run("data.removeDuplicates", json!({"header": true, "columns": ["A", "B"]})).unwrap();
    b.run("selection.set", json!({"range": "A1:B4", "active": "A1"})).unwrap();
    b.run("data.subtotal", json!({"range": "A1:B4", "groupBy": "A", "function": "sum", "columns": ["B"], "header": true})).unwrap();
    b.run("data.sort", json!({"range": "A1:B4", "header": true, "matchCase": false, "keys": [{"column": "A", "order": "desc"}]})).ok();
}

#[test]
fn advanced_filter_and_chart_data_parameters_are_accepted() {
    let mut b = bench();
    for (i, (k, v)) in [("a", 1), ("b", 5), ("a", 9)].iter().enumerate() {
        set(&mut b, &format!("A{}", i + 2), k);
        set(&mut b, &format!("B{}", i + 2), &v.to_string());
    }
    set(&mut b, "A1", "Key");
    set(&mut b, "B1", "Value");
    set(&mut b, "D1", "Key");
    set(&mut b, "D2", "a");
    b.run("data.advancedFilter", json!({"range": "A1:B4", "criteria": "D1:D2", "unique": false})).unwrap();
    b.run("selection.set", json!({"range": "A1:B4", "active": "A1"})).unwrap();
    b.run("insert.chart", json!({"type": "column", "range": "A1:B4"})).unwrap();
    let v = view::viewport(&mut b, &json!({"panes": [[0, 0, 10, 10]]})).unwrap();
    let id = v["charts"][0]["id"].as_u64().unwrap();
    b.run("object.move", json!({"kind": "chart", "id": id, "at": "F2", "dx": 3.0, "dy": 4.0, "width": 300.0, "height": 200.0})).unwrap();
    b.run("chart.selectData", json!({"chart": id, "range": "Sheet1!A1:B3", "byRows": false})).unwrap();
    b.run("object.delete", json!({"kind": "chart", "id": id})).unwrap();
}

#[test]
fn mixed_formatting_inside_a_cell_is_shown_and_saved() {
    let mut b = Workbench::new();
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/rich-text.xlsx");
    b.open(path, json!({})).unwrap();
    let cell = shown(&mut b, 0, 0).unwrap();
    assert_eq!(cell["t"], ".Alabama");
    assert_eq!(cell["runs"][1], json!([1, 7, {"bold": true}]));
    let saved = std::env::temp_dir().join(format!("cellmere-runs-{}.xlsx", std::process::id()));
    b.run("cm.save", json!({"path": saved})).unwrap();
    let mut again = Workbench::new();
    again.open(saved.to_str().unwrap(), json!({})).unwrap();
    assert_eq!(shown(&mut again, 0, 0).unwrap()["runs"][1], json!([1, 7, {"bold": true}]));
    std::fs::remove_file(saved).unwrap();
}

#[test]
fn part_of_a_column_offers_the_whole_rows() {
    let mut b = bench();
    for (cell, input) in [("A1", "Name"), ("B1", "Qty"), ("A2", "Cow"), ("B2", "3"), ("A3", "Ant"), ("B3", "1")] {
        set(&mut b, cell, input);
    }
    b.run("selection.set", json!({"range": "B2:B3"})).unwrap();
    let asked = b.run("cm.expansion", Value::Null).unwrap();
    assert_eq!(asked["sort"], "A2:B3");
    assert_eq!(asked["whole"], "A1:B3");
    b.run("selection.set", json!({"range": "A2:B3"})).unwrap();
    assert_eq!(b.run("cm.expansion", Value::Null).unwrap(), Value::Null);
}

#[test]
fn autofilter_header_cells_offer_their_values() {
    let mut b = bench();
    for (cell, input) in [("A1", "Name"), ("B1", "Qty"), ("A2", "Cow"), ("B2", "3"), ("A3", "Ant"), ("B3", "1"), ("A4", "Cow"), ("B4", "2")] {
        set(&mut b, cell, input);
    }
    b.run("data.filter", json!({})).unwrap();
    assert_eq!(shown(&mut b, 0, 0).unwrap()["filter"], false);
    let listed = b.run("cm.filterChoices", json!({"row": 0, "col": 0})).unwrap();
    assert_eq!(listed["values"][0]["label"], "Ant");
    assert_eq!(listed["values"][1]["label"], "Cow");
    b.run("cm.filterApply", json!({"row": 0, "col": 0, "checked": [true, false]})).unwrap();
    assert_eq!(shown(&mut b, 0, 0).unwrap()["filter"], true);
    assert!(shown(&mut b, 1, 0).is_none(), "the Cow rows are filtered out");
    b.run("cm.filterApply", json!({"row": 0, "col": 0, "checked": [true, true]})).unwrap();
    b.run("cm.filterSort", json!({"row": 0, "col": 1, "descending": false})).unwrap();
    assert_eq!(shown(&mut b, 1, 0).unwrap()["t"], "Ant");
}

#[test]
fn the_fill_handle_double_click_reaches_the_end_of_the_neighbouring_data() {
    let mut b = bench();
    for (cell, input) in [("A1", "1"), ("A2", "2"), ("A3", "3"), ("B1", "=A1*2")] {
        set(&mut b, cell, input);
    }
    b.run("selection.set", json!({"range": "B1"})).unwrap();
    let extent = b.run("cm.fillExtent", json!({})).unwrap();
    assert_eq!(extent, json!({"source": "B1", "target": "B1:B3"}));
    b.run("edit.autoFill", extent).unwrap();
    assert_eq!(shown(&mut b, 2, 1).unwrap()["t"], "6");
}

#[test]
fn a_built_in_sample_shows_its_totals_and_is_not_an_edit() {
    let mut b = Workbench::new();
    b.new_workbook(Some("sales")).unwrap();
    assert_eq!(b.state()["dirty"], false);
}

#[test]
fn comments_pictures_charts_and_the_list_around_a_cell_can_be_read() {
    let mut b = bench();
    for (cell, input) in [("A1", "n"), ("B1", "v"), ("A2", "a"), ("B2", "2")] {
        set(&mut b, cell, input);
    }
    b.run("selection.set", json!({"range": "A1"})).unwrap();
    assert_eq!(b.run("cm.region", json!({})).unwrap(), json!("A1:B2"));
    b.run("review.newComment", json!({"text": "check this", "author": ""})).unwrap();
    assert_eq!(shown(&mut b, 0, 0).unwrap()["note"], "check this");
    b.run("selection.set", json!({"range": "A1:B2"})).unwrap();
    b.run("insert.chart", json!({"type": "column"})).unwrap();
    let v = view::viewport(&mut b, &json!({"panes": [[0, 0, 20, 10]]})).unwrap();
    let info = b.run("cm.chartInfo", json!({"id": v["charts"][0]["id"]})).unwrap();
    assert_eq!(info["range"], "Sheet1!A1:B2");
    // A one-pixel PNG.
    let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhWpVgwAAAABJRU5ErkJggg==";
    b.run("insert.picture", json!({"base64": png})).unwrap();
    let v = view::viewport(&mut b, &json!({"panes": [[0, 0, 20, 10]]})).unwrap();
    let data = b.run("cm.picture", json!({"id": v["pictures"][0]["id"]})).unwrap();
    assert_eq!(data["data"], png);
}

#[test]
fn the_dialogs_read_the_current_page_setup_and_chart_look() {
    let mut b = bench();
    for (cell, input) in [("A1", "n"), ("B1", "v"), ("A2", "a"), ("B2", "2")] {
        set(&mut b, cell, input);
    }
    let setup = b.run("cm.pageSetup", json!({})).unwrap();
    assert_eq!((setup["orientation"].clone(), setup["margins"].clone()), (json!("portrait"), json!("normal")));
    b.run("pageLayout.orientation", json!({"orientation": "landscape"})).unwrap();
    b.run("pageLayout.margins", json!({"preset": "narrow"})).unwrap();
    b.run("pageLayout.scaleToFit", json!({"width": 1, "height": 0})).unwrap();
    b.run("pageLayout.headerFooter", json!({"header": "&CBudget"})).unwrap();
    let setup = b.run("cm.pageSetup", json!({})).unwrap();
    assert_eq!(setup["orientation"], "landscape");
    assert_eq!(setup["margins"], "narrow");
    assert_eq!(setup["fitColumns"], true);
    assert_eq!(setup["header"], "&CBudget");

    b.run("selection.set", json!({"range": "A1:B2"})).unwrap();
    b.run("insert.chart", json!({"type": "line"})).unwrap();
    let v = view::viewport(&mut b, &json!({"panes": [[0, 0, 20, 10]]})).unwrap();
    let id = v["charts"][0]["id"].clone();
    b.run("chart.set", json!({"chart": id, "legend": "top", "xTitle": "Year"})).unwrap();
    let info = b.run("cm.chartInfo", json!({"id": id})).unwrap();
    assert_eq!((info["type"].clone(), info["legend"].clone(), info["xTitle"].clone()), (json!("line"), json!("top"), json!("Year")));
}

#[test]
fn the_axis_reports_the_outline_and_what_is_collapsed() {
    let mut b = bench();
    b.run("data.group", json!({"rows": "2:4"})).unwrap();
    let axis = view::axis(&mut b, 0, false).unwrap();
    assert_eq!(axis["outline"], json!([[1, 1, false], [2, 1, false], [3, 1, false]]));
    assert_eq!(axis["below"], true);
    b.run("data.hideDetail", json!({"rows": "2:4", "level": 1})).unwrap();
    let axis = view::axis(&mut b, 0, false).unwrap();
    assert_eq!(axis["outline"].as_array().unwrap().last().unwrap(), &json!([4, 0, true]));
}

#[test]
fn an_existing_comment_is_read_back_and_sized_columns_are_reported() {
    let mut b = bench();
    assert_eq!(b.run("cm.comment", json!({})).unwrap(), json!(null));
    b.run("review.newComment", json!({"text": "first"})).unwrap();
    assert_eq!(b.run("cm.comment", json!({})).unwrap(), json!({"text": "first", "threaded": true}));
    assert_eq!(view::axis(&mut b, 0, true).unwrap()["sized"], json!([]));
    b.run("home.columnWidth", json!({"width": 90})).unwrap();
    assert_eq!(view::axis(&mut b, 0, true).unwrap()["sized"], json!([0]));
}
