//! One workbook per window: the engine session and everything Cellmere adds around it.

use std::sync::{Arc, Weak};

use gridcraft_engine::core::CellRef;
use gridcraft_engine::io::{self, FileKind};
use gridcraft_engine::model::{Visibility, Workbook};
use gridcraft_engine::{DocState, Session, display, links};
use serde_json::{Value, json};

use crate::macros::Macros;
use crate::{filter, objects, region, save};
use crate::view::ViewCache;

pub struct Workbench {
    pub session: Session,
    pub(crate) cache: ViewCache,
    macros: Macros,
    /// Counts changes to the workbook's content. Moving the selection does not change it.
    generation: u64,
    seen: Weak<Workbook>,
}

/// GridCraft's own macros and scripts are not Excel macros, and nothing in Cellmere offers them,
/// so a file's copies of them can never run. The engine's file commands are driven through
/// `open`/`new_workbook`, which keep one workbook per window.
fn blocked(command: &str) -> bool {
    ["macro.", "automate.", "app.", "window."].iter().any(|p| command.starts_with(p))
        || matches!(command, "file.open" | "file.new" | "file.close" | "file.save" | "file.saveAs" | "control.press")
}

fn fresh_session() -> Session {
    let mut s = Session::new();
    // GridCraft's default would stamp its own name into files as their author.
    s.prefs.user_name = std::env::var("CELLMERE_AUTHOR").unwrap_or_default();
    s
}

impl Default for Workbench {
    fn default() -> Self {
        Self::new()
    }
}

impl Workbench {
    pub fn new() -> Self {
        Workbench { session: fresh_session(), cache: ViewCache::default(), macros: Macros::default(), generation: 0, seen: Weak::new() }
    }

    pub fn doc(&self) -> Result<&DocState, String> {
        self.session.doc().map_err(|e| e.to_string())
    }

    fn replace(&mut self, session: Session) {
        self.session = session;
        self.cache = ViewCache::default();
        // Consent belongs to the workbook that was open.
        self.macros = Macros::default();
        self.seen = Weak::new();
    }

    /// Every change gives the workbook a new address (the `Weak` keeps the old one from being
    /// reused), so comparing addresses is enough.
    pub fn generation(&mut self) -> u64 {
        if let Ok(doc) = self.session.doc()
            && !self.seen.upgrade().is_some_and(|old| Arc::ptr_eq(&old, &doc.wb))
        {
            self.seen = Arc::downgrade(&doc.wb);
            self.generation += 1;
        }
        self.generation
    }

    /// A new untitled workbook: blank, or one of GridCraft's built-in samples (`budget`, `sales`, `grades`).
    pub fn new_workbook(&mut self, sample: Option<&str>) -> Result<(), String> {
        let mut next = fresh_session();
        let params = match sample {
            Some(name) => json!({ "sample": name }),
            None => json!({}),
        };
        next.execute("file.new", params).map_err(|e| e.to_string())?;
        if sample.is_some()
            && let Ok(doc) = next.doc_mut()
        {
            widen_to_numbers(&mut doc.wb);
            doc.saved = doc.wb.clone();
        }
        self.replace(next);
        Ok(())
    }

    pub fn open(&mut self, path: &str, mut options: Value) -> Result<Value, String> {
        let Some(params) = options.as_object_mut() else { return Err("options must be an object".to_owned()) };
        params.retain(|k, _| matches!(k.as_str(), "password" | "modifyPassword" | "readOnly" | "csvAsText"));
        params.insert("path".into(), path.into());
        // Opened into a new session, so a failure leaves the current workbook untouched.
        let mut next = fresh_session();
        let result = next.execute("file.open", options).map_err(|e| e.to_string())?;
        next.doc().map_err(|e| e.to_string())?;
        self.replace(next);
        Ok(result)
    }

    pub fn run(&mut self, command: &str, params: Value) -> Result<Value, String> {
        if blocked(command) {
            return Err(format!("`{command}` is not available in Cellmere"));
        }
        // A running macro owns the workbook: only its own controls and read-only queries go on.
        if self.macros.running() && !command.starts_with("cm.macros.") && command != "cm.stats" {
            return Err("A macro is running. Stop it first.".to_owned());
        }
        let text = |name: &str| params.get(name).and_then(Value::as_str).unwrap_or_default();
        match command {
            "cm.macros.list" => self.macros.list(&self.session),
            "cm.macros.enable" => self.macros.enable(&mut self.session, text("userName")),
            "cm.macros.run" => self.macros.run(&mut self.session, text("entry")),
            "cm.macros.press" => {
                let id = params.get("id").and_then(Value::as_u64).and_then(|n| u32::try_from(n).ok()).ok_or("id is required")?;
                self.macros.press(&mut self.session, id)
            }
            "cm.macros.tick" => self.macros.tick(&mut self.session),
            "cm.macros.answer" => self.macros.answer(&mut self.session, &params),
            "cm.macros.stop" => self.macros.stop(&mut self.session),
            "cm.commit" => self.commit(&params),
            "cm.stats" => self.stats(),
            "cm.filterChoices" => filter::choices(&self.session, &params),
            "cm.filterApply" => filter::apply(&mut self.session, &params),
            "cm.filterSort" => filter::sort(&mut self.session, &params),
            "cm.expansion" => Ok(region::expansion(self.doc()?)),
            "cm.fillExtent" => Ok(region::fill_down(self.doc()?)),
            "cm.region" => Ok(objects::region(self.doc()?)),
            "cm.comment" => Ok(objects::comment(self.doc()?)),
            "cm.pageSetup" => Ok(objects::page_setup(self.doc()?)),
            "cm.chartInfo" => objects::chart(self.doc()?, params.get("id").and_then(Value::as_u64).unwrap_or(0)),
            "cm.picture" => objects::picture(self.doc()?, params.get("id").and_then(Value::as_u64).unwrap_or(0)),
            "cm.snapshot" => self.snapshot(&params),
            "cm.detach" => self.detach(&params),
            "cm.link" => self.link(&params),
            "cm.save" | "cm.exportPdf" => match params.get("path").and_then(Value::as_str) {
                Some(path) if command == "cm.save" => save::save(&mut self.session, path),
                Some(path) => save::export_pdf(&mut self.session, path),
                None => Err("path is required".to_owned()),
            },
            _ => self.session.execute(command, params).map_err(|e| e.to_string()),
        }
    }

    /// Enters what was typed into a cell: `{input, sheet?, cell?, force?, fill?}`. Unlike the
    /// engine's `cell.set`, this applies sheet protection and data validation, which GridCraft
    /// leaves to its user interface.
    fn commit(&mut self, params: &Value) -> Result<Value, String> {
        let input = params.get("input").and_then(Value::as_str).ok_or("input is required")?.to_owned();
        let doc = self.doc()?;
        let sheet = params.get("sheet").and_then(Value::as_u64).map_or_else(|| doc.wb.active_sheet(), |n| n as usize);
        if sheet >= doc.wb.sheets.len() {
            return Err("no such sheet".to_owned());
        }
        let at = match params.get("cell").and_then(Value::as_str) {
            Some(a1) => CellRef::parse(a1).ok_or("not a cell reference")?,
            None => doc.selection.active,
        };
        if let Some(message) = self.session.locked_cell_message(sheet, at) {
            return Err(message);
        }
        let force = params.get("force").and_then(Value::as_bool).unwrap_or(false);
        if !force && let Some((rule, message)) = gridcraft_engine::cmd::data::check_validation(&self.doc()?.wb, sheet, at, &input) {
            // The UI decides from the rule's style whether to refuse or ask.
            return Ok(json!({"invalid": {"style": format!("{:?}", rule.error_style).to_lowercase(), "message": message}}));
        }
        let fill = params.get("fill").and_then(Value::as_bool).unwrap_or(false);
        let result = if fill {
            self.session.execute("range.fill", json!({"input": input}))
        } else {
            self.session.execute("cell.set", json!({"sheet": sheet, "cell": at.a1(), "input": input}))
        };
        let result = result.map_err(|e| e.to_string())?;
        if !fill {
            self.macros.cell_changed(&mut self.session, sheet, at);
        }
        Ok(result)
    }

    /// Sum, average and so on of the selection (separate from `state`: large selections cost).
    fn stats(&mut self) -> Result<Value, String> {
        let doc = self.doc()?;
        let sheet = doc.wb.sheets.get(doc.wb.active_sheet()).ok_or("no sheet")?;
        let s = display::stats(sheet, &doc.selection.ranges);
        Ok(json!({"count": s.count, "numbers": s.numeric, "sum": s.sum, "average": s.average,
                  "min": (s.numeric > 0).then_some(s.min), "max": (s.numeric > 0).then_some(s.max)}))
    }

    /// Writes a copy of the workbook for crash recovery: `{path}` (.xlsx or .xlsm). The workbook
    /// keeps its own file and stays unsaved.
    fn snapshot(&mut self, params: &Value) -> Result<Value, String> {
        let path = params.get("path").and_then(Value::as_str).ok_or("path is required")?;
        let doc = self.doc()?;
        let bytes = io::save_bytes_as(&doc.wb, path, FileKind::Xlsx).map_err(|e| e.to_string())?;
        std::fs::write(path, &bytes).map_err(|e| format!("{path}: {e}"))?;
        Ok(json!({"bytes": bytes.len()}))
    }

    /// Cuts a recovered copy loose from the file it was read from: `{title}`. It counts as unsaved
    /// until saved somewhere.
    fn detach(&mut self, params: &Value) -> Result<Value, String> {
        let title = params.get("title").and_then(Value::as_str).unwrap_or_default().to_owned();
        let doc = self.session.doc_mut().map_err(|e| e.to_string())?;
        doc.path = None;
        doc.title = title;
        doc.saved = Arc::new(Workbook::new());
        Ok(Value::Null)
    }

    /// Follows the active cell's link as far as the engine may: `{cell?}`. A place in the workbook
    /// is selected; an outside address is returned for the user to confirm, and only web and mail
    /// addresses ever are.
    fn link(&mut self, params: &Value) -> Result<Value, String> {
        let doc = self.doc()?;
        let at = match params.get("cell").and_then(Value::as_str) {
            Some(a1) => CellRef::parse(a1).ok_or("not a cell reference")?,
            None => doc.selection.active,
        };
        let link = links::cell_link(&doc.wb, doc.wb.active_sheet(), at).ok_or("There's no link in this cell.")?;
        match links::classify(&link.target) {
            links::LinkKind::Internal(reference) => self
                .session
                .execute("edit.goTo", json!({"reference": reference.trim_start_matches('#')}))
                .map(|_| json!({"kind": "internal"}))
                .map_err(|e| e.to_string()),
            links::LinkKind::External(url) => {
                let scheme = url.split_once(':').map(|(s, _)| s.to_ascii_lowercase()).unwrap_or_default();
                if matches!(scheme.as_str(), "http" | "https" | "mailto") {
                    Ok(json!({"kind": "external", "url": url}))
                } else {
                    Err(format!("Cellmere opens only web and email links, not “{url}”."))
                }
            }
            links::LinkKind::Refused(why) => Err(why),
        }
    }

    /// Everything the window chrome needs, or `{"open": false}`.
    pub fn state(&mut self) -> Value {
        let generation = self.generation();
        let (enabled, running) = (self.macros.enabled(), self.macros.running());
        let Ok(doc) = self.doc() else { return json!({"open": false}) };
        let wb = &doc.wb;
        let active = wb.active_sheet();
        let Some(sheet) = wb.sheets.get(active) else { return json!({"open": false}) };
        let cell = doc.selection.active;
        let style = wb.styles.get(sheet.style_id(cell));
        let sheets: Vec<Value> = wb
            .sheets
            .iter()
            .map(|s| {
                json!({"name": s.name, "visible": s.visibility == Visibility::Visible,
                       "color": s.tab_color.and_then(|c| c.resolve(&wb.theme)).map(crate::view::hex)})
            })
            .collect();
        let edit = if display::formula_hidden(wb, sheet, cell) { String::new() } else { display::edit_text(wb, sheet, cell) };
        json!({
            "open": true,
            "generation": generation,
            "dirty": !Arc::ptr_eq(&doc.wb, &doc.saved) && doc.wb != doc.saved,
            "path": doc.path,
            "title": doc.title,
            "readOnly": doc.read_only_source.is_some(),
            "macros": wb.vba_project.is_some(),
            "macrosEnabled": enabled,
            "macroRunning": running,
            "undo": doc.undo.last().map(|_| true),
            "redo": doc.redo.last().map(|_| true),
            "sheet": active,
            "sheets": sheets,
            "active": [cell.row, cell.col],
            "anchor": [doc.selection.anchor.row, doc.selection.anchor.col],
            "ranges": doc.selection.ranges.iter().map(|r| json!([r.start.row, r.start.col, r.end.row, r.end.col])).collect::<Vec<_>>(),
            "editText": edit,
            "zoom": sheet.zoom,
            "freeze": sheet.freeze.map(|(r, c)| json!([r, c])),
            "protected": sheet.is_protected(),
            "style": {
                "font": style.font.name, "size": style.font.size,
                "bold": style.font.bold, "italic": style.font.italic,
                "underline": format!("{:?}", style.font.underline) != "None",
                "wrap": style.align.wrap,
                "align": format!("{:?}", style.align.h).to_lowercase(),
                "numberFormat": style.num_fmt.as_str(),
            },
        })
    }

    pub fn take_requests(&mut self) -> Value {
        use gridcraft_engine::UiRequest;
        let requests: Vec<Value> = self
            .session
            .take_ui_requests()
            .into_iter()
            // The window offers to enable macros itself.
            .filter_map(|r| match r {
                UiRequest::Message(text) => {
                    let text: Vec<&str> = text.lines().filter(|line| !line.contains("macros (VBA project) were kept")).collect();
                    let text = text.join("\n");
                    (!text.trim().is_empty()).then_some(UiRequest::Message(text))
                }
                other => Some(other),
            })
            .map(|r| match r {
                UiRequest::Dialog(name, params) => json!({"kind": "dialog", "name": name, "params": params}),
                UiRequest::Message(text) => json!({"kind": "message", "text": text}),
                UiRequest::EditCell(text) => json!({"kind": "edit", "text": text}),
                UiRequest::InsertName(name) => json!({"kind": "insertName", "name": name}),
                UiRequest::OpenUrl(url) => json!({"kind": "openUrl", "url": url}),
            })
            .collect();
        Value::Array(requests)
    }
}

/// A built-in sample's columns can be too narrow for its totals; they are widened before it counts
/// as a document, so that showing it is not an edit.
fn widen_to_numbers(wb: &mut Arc<Workbook>) {
    let mut wanted = Vec::new();
    for (index, sheet) in wb.sheets.iter().enumerate() {
        let Some(used) = sheet.used_range() else { continue };
        for at in used.iter().take(100_000) {
            let value = sheet.value(at);
            if !value.is_number() {
                continue;
            }
            let style = wb.styles.get(sheet.style_id(at));
            if style.num_fmt.as_str() == "General" || style.align.wrap || style.align.shrink {
                continue;
            }
            let text = display::format(&value, style.num_fmt.as_str(), wb).text;
            let weight = if style.font.bold { 1.1 } else { 1.0 };
            let width = (text.chars().count() as f32 * 8.0 * weight * style.font.size / 11.0 + 12.0).ceil();
            if width > sheet.col_width(at.col) && sheet.col_width(at.col) > 0.0 {
                wanted.push((index, at.col, width));
            }
        }
    }
    let wb = Arc::make_mut(wb);
    for (index, col, width) in wanted {
        if let Some(sheet) = wb.sheet_mut(index)
            && width > sheet.col_width(col)
        {
            sheet.cols.entry(col).or_default().size = Some(width);
        }
    }
}
