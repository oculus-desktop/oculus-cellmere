//! Macros, driven the way the UI drives them. See fixtures/README.md for the workbook.

use cellmere_engine::session::Workbench;
use cellmere_engine::view;
use serde_json::{Value, json};

const BOOK: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/macros.xlsm");

fn open() -> Workbench {
    let mut b = Workbench::new();
    b.open(BOOK, json!({})).unwrap();
    b
}

fn shown(b: &mut Workbench, row: u64, col: u64) -> String {
    let v = view::viewport(b, &json!({"panes": [[0, 0, 20, 12]]})).unwrap();
    v["cells"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["r"] == row && c["c"] == col)
        .and_then(|c| c["t"].as_str())
        .unwrap_or_default()
        .to_owned()
}

/// Ticks until the macro stops or asks something.
fn drive(b: &mut Workbench) -> Value {
    for _ in 0..2000 {
        let reply = b.run("cm.macros.tick", json!({})).unwrap();
        if reply["status"] != "running" {
            return reply;
        }
    }
    json!({"status": "timeout"})
}

fn enabled() -> Workbench {
    let mut b = open();
    b.run("cm.macros.enable", json!({})).unwrap();
    let opened = drive(&mut b);
    assert_eq!(opened["status"], "done", "{opened}");
    b
}

fn run(b: &mut Workbench, entry: &str) -> Value {
    b.run("cm.macros.run", json!({"entry": entry})).unwrap();
    drive(b)
}

#[test]
fn nothing_runs_until_enabled() {
    let mut b = open();
    assert_eq!(b.state()["macros"], true);
    assert_eq!(b.state()["macrosEnabled"], false);
    let requests = b.take_requests();
    assert!(!requests.to_string().contains("not executed"), "{requests}");
    assert_eq!(shown(&mut b, 0, 3), "", "Workbook_Open ran without consent");
    assert!(b.run("cm.macros.run", json!({"entry": "Fill"})).is_err());
    b.run("cm.commit", json!({"cell": "A2", "input": "1"})).unwrap();
    assert_eq!(shown(&mut b, 0, 5), "", "Worksheet_Change ran without consent");
}

#[test]
fn enabling_runs_the_opening_handler_and_later_changes_are_seen() {
    let mut b = enabled();
    assert_eq!(shown(&mut b, 0, 3), "opened");
    b.run("cm.commit", json!({"cell": "A3", "input": "7"})).unwrap();
    assert_eq!(b.state()["macroRunning"], true);
    assert_eq!(drive(&mut b)["status"], "done");
    assert_eq!(shown(&mut b, 0, 5), "$A$3");
}

#[test]
fn a_macro_is_one_undo_step() {
    let mut b = enabled();
    let list = b.run("cm.macros.list", json!({})).unwrap();
    assert!(list["macros"].as_array().unwrap().iter().any(|m| m == "Fill"), "{list}");
    assert_eq!(run(&mut b, "Fill")["status"], "done");
    assert_eq!(shown(&mut b, 9, 1), "100");
    assert_eq!(shown(&mut b, 0, 2), "385");
    b.run("edit.undo", json!({})).unwrap();
    assert_eq!(shown(&mut b, 0, 1), "");
    assert_eq!(shown(&mut b, 9, 1), "");
}

#[test]
fn questions_are_asked_and_answered() {
    let mut b = enabled();
    let input = run(&mut b, "Ask");
    assert_eq!(input["status"], "message", "{input}");
    assert_eq!(input["message"]["kind"], "input");
    assert_eq!(input["message"]["default"], "Team");
    b.run("cm.macros.answer", json!({"token": input["message"]["token"], "text": "Alex"})).unwrap();
    let question = drive(&mut b);
    assert_eq!(question["message"]["prompt"], "Write Alex?");
    b.run("cm.macros.answer", json!({"token": question["message"]["token"], "button": 6})).unwrap();
    assert_eq!(drive(&mut b)["status"], "done");
    assert_eq!(shown(&mut b, 0, 4), "Alex");
}

#[test]
fn an_endless_macro_can_be_stopped_and_edits_wait_for_it() {
    let mut b = enabled();
    b.run("cm.macros.run", json!({"entry": "Forever"})).unwrap();
    assert_eq!(b.run("cm.macros.tick", json!({})).unwrap()["status"], "running");
    assert!(b.run("cm.commit", json!({"cell": "A1", "input": "x"})).is_err());
    b.run("cm.macros.stop", json!({})).unwrap();
    assert_eq!(b.state()["macroRunning"], false);
    b.run("cm.commit", json!({"cell": "B1", "input": "x"})).unwrap();
}

#[test]
fn errors_say_where_they_happened() {
    let mut b = enabled();
    let failed = run(&mut b, "Broken");
    assert_eq!(failed["status"], "failed", "{failed}");
    assert!(failed["error"].as_str().unwrap().contains("Something went wrong"), "{failed}");
    assert_eq!(failed["where"], json!({"module": "Macros", "line": 26}), "{failed}");
    // What it changed before failing is one undo step.
    assert_eq!(shown(&mut b, 0, 6), "1");
    b.run("edit.undo", json!({})).unwrap();
    assert_eq!(shown(&mut b, 0, 6), "");
}

#[test]
fn macros_cannot_write_files() {
    let mut b = enabled();
    for entry in ["Escape", "SaveElsewhere", "Reach"] {
        let outcome = b.run("cm.macros.run", json!({"entry": entry})).map(|_| drive(&mut b));
        assert!(outcome.is_err() || outcome.as_ref().is_ok_and(|o| o["status"] == "failed"), "{entry}: {outcome:?}");
        b.run("cm.macros.stop", json!({})).unwrap();
    }
    assert!(!std::path::Path::new("/tmp/cellmere-macro-escape").exists());
    assert!(!std::path::Path::new("/tmp/cellmere-macro-saved.xlsm").exists());
}

#[test]
fn a_button_runs_its_macro() {
    let mut b = enabled();
    let v = view::viewport(&mut b, &json!({"panes": [[0, 0, 20, 12]]})).unwrap();
    let button = &v["buttons"][0];
    assert_eq!(button["text"], "Fill squares", "{v}");
    b.run("cm.macros.press", json!({"id": button["id"]})).unwrap();
    assert_eq!(drive(&mut b)["status"], "done");
    assert_eq!(shown(&mut b, 9, 1), "100");
}

#[test]
fn saving_keeps_the_project_byte_for_byte() {
    let dir = std::env::temp_dir().join(format!("cellmere-macros-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let copy = dir.join("copy.xlsm");
    let mut b = enabled();
    let original = b.doc().unwrap().wb.vba_project.clone().unwrap();
    assert_eq!(run(&mut b, "Fill")["status"], "done");
    b.run("cm.save", json!({"path": copy.to_str().unwrap()})).unwrap();
    let mut again = Workbench::new();
    again.open(copy.to_str().unwrap(), json!({})).unwrap();
    assert_eq!(again.doc().unwrap().wb.vba_project.as_deref(), Some(original.as_ref()));
    assert_eq!(again.state()["macrosEnabled"], false, "consent must not travel with the file");
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_macro_saves_only_when_the_user_agrees() {
    let dir = std::env::temp_dir().join(format!("cellmere-macro-save-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let copy = dir.join("book.xlsm");
    std::fs::copy(BOOK, &copy).unwrap();
    for (button, written) in [(7, false), (6, true)] {
        let mut b = Workbench::new();
        b.open(copy.to_str().unwrap(), json!({})).unwrap();
        b.run("cm.macros.enable", json!({})).unwrap();
        drive(&mut b);
        let before = std::fs::read(&copy).unwrap();
        let asked = run(&mut b, "SaveItself");
        assert_eq!(asked["message"]["kind"], "save", "{asked}");
        assert_eq!(std::fs::read(&copy).unwrap(), before, "written before the user answered");
        b.run("cm.macros.answer", json!({"token": asked["message"]["token"], "button": button})).unwrap();
        assert_eq!(drive(&mut b)["status"], "done");
        assert_eq!(std::fs::read(&copy).unwrap() != before, written);
    }
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn everyday_macro_habits_work() {
    let mut b = enabled();
    let outcome = run(&mut b, "Everyday");
    assert_eq!(outcome["status"], "done", "{outcome}");
    assert_eq!(shown(&mut b, 0, 9), "2 kinds, pear x2");
    assert_eq!(shown(&mut b, 1, 9), "1,234.50");
    assert_eq!(shown(&mut b, 2, 9), "TRUE");
    assert_eq!(shown(&mut b, 3, 9), "42", "the workbook's own function in a cell");
}
