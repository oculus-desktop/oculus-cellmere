//! One workbook per window: the engine session and everything Cellmere adds around it.

use gridcraft_engine::core::CellRef;
use gridcraft_engine::model::Visibility;
use gridcraft_engine::{DocState, Session, display};
use serde_json::{Value, json};

use crate::save;
use crate::view::ViewCache;

pub struct Workbench {
    pub session: Session,
    pub(crate) cache: ViewCache,
    /// Bumped by everything that can change what is on screen.
    pub generation: u64,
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
        Workbench { session: fresh_session(), cache: ViewCache::default(), generation: 0 }
    }

    pub fn doc(&self) -> Result<&DocState, String> {
        self.session.doc().map_err(|e| e.to_string())
    }

    fn replace(&mut self, session: Session) {
        self.session = session;
        self.cache = ViewCache::default();
        self.generation += 1;
    }

    pub fn new_workbook(&mut self) -> Result<(), String> {
        let mut next = fresh_session();
        next.execute("file.new", json!({})).map_err(|e| e.to_string())?;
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
        let result = match command {
            "cm.commit" => self.commit(&params),
            "cm.stats" => self.stats(),
            "cm.save" | "cm.exportPdf" => match params.get("path").and_then(Value::as_str) {
                Some(path) if command == "cm.save" => save::save(&mut self.session, path),
                Some(path) => save::export_pdf(&mut self.session, path),
                None => Err("path is required".to_owned()),
            },
            _ => self.session.execute(command, params).map_err(|e| e.to_string()),
        };
        // Even a failed command may have moved the selection, so always redraw.
        self.generation += 1;
        result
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
        result.map_err(|e| e.to_string())
    }

    /// Sum, average and so on of the selection (separate from `state`: large selections cost).
    fn stats(&mut self) -> Result<Value, String> {
        let doc = self.doc()?;
        let sheet = doc.wb.sheets.get(doc.wb.active_sheet()).ok_or("no sheet")?;
        let s = display::stats(sheet, &doc.selection.ranges);
        Ok(json!({"count": s.count, "numbers": s.numeric, "sum": s.sum, "average": s.average,
                  "min": (s.numeric > 0).then_some(s.min), "max": (s.numeric > 0).then_some(s.max)}))
    }

    /// Everything the window chrome needs, or `{"open": false}`.
    pub fn state(&self) -> Value {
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
            "generation": self.generation,
            "dirty": !std::sync::Arc::ptr_eq(&doc.wb, &doc.saved) && doc.wb != doc.saved,
            "path": doc.path,
            "title": doc.title,
            "readOnly": doc.read_only_source.is_some(),
            "macros": wb.vba_project.is_some(),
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
