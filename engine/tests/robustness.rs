//! Damaged input is refused without harm, and a very tall sheet stays quick to show.

use std::time::Instant;

use cellmere_engine::session::Workbench;
use cellmere_engine::view;
use serde_json::json;

const FIXTURE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/macros.xlsm");

fn scratch(name: &str) -> std::path::PathBuf {
    let folder = std::env::temp_dir().join(format!("cellmere-robustness-{}-{name}", std::process::id()));
    std::fs::create_dir_all(&folder).unwrap();
    folder
}

#[test]
fn damaged_files_are_refused_or_opened_without_a_crash() {
    let folder = scratch("damaged");
    let good = std::fs::read(FIXTURE).unwrap();
    let mut cases: Vec<(String, Vec<u8>)> = vec![
        ("empty.xlsx".into(), Vec::new()),
        ("text.xlsx".into(), b"this is not a zip file".to_vec()),
        ("noise.xls".into(), (0..4096u32).map(|n| (n.wrapping_mul(2_654_435_761) >> 13) as u8).collect()),
        ("noise.ods".into(), b"PK\x03\x04 and then nothing".to_vec()),
    ];
    for cut in [1, 2, 4, 10] {
        cases.push((format!("cut-{cut}.xlsm"), good[..good.len() / cut - 1].to_vec()));
    }
    // One flipped byte at regular places through a real workbook.
    for at in (0..good.len()).step_by(good.len() / 40 + 1) {
        let mut bytes = good.clone();
        bytes[at] ^= 0x5a;
        cases.push((format!("flip-{at}.xlsm"), bytes));
    }
    let mut book = Workbench::new();
    book.new_workbook(None).unwrap();
    book.run("cm.commit", json!({"cell": "A1", "input": "kept"})).unwrap();
    for (name, bytes) in cases {
        let path = folder.join(&name);
        std::fs::write(&path, bytes).unwrap();
        let mut other = Workbench::new();
        if other.open(path.to_str().unwrap(), json!({})).is_ok() {
            view::viewport(&mut other, &json!({"panes": [[0, 0, 50, 20]]})).unwrap();
        }
    }
    assert_eq!(book.state()["editText"], "kept", "the open workbook is untouched");
    std::fs::remove_dir_all(folder).unwrap();
}

#[test]
fn a_million_row_sheet_is_quick_to_show() {
    let mut b = Workbench::new();
    b.new_workbook(None).unwrap();
    for (cell, input) in [("A1", "1"), ("A500000", "2"), ("A1048576", "3"), ("B1048576", "=SUM(A1:A1048576)")] {
        b.run("cm.commit", json!({"cell": cell, "input": input})).unwrap();
    }
    let request = json!({"panes": [[1_048_500, 0, 1_048_575, 25]]});
    let first = view::viewport(&mut b, &request).unwrap();
    assert!(first.to_string().contains('6'));
    let started = Instant::now();
    for _ in 0..20 {
        view::viewport(&mut b, &request).unwrap();
    }
    let each = started.elapsed().as_secs_f64() * 1000.0 / 20.0;
    println!("viewport: {each:.2} ms");
    // The target is 8 ms; the margin keeps a busy build machine from failing the test.
    assert!(each < 30.0, "viewport took {each:.2} ms");
}
