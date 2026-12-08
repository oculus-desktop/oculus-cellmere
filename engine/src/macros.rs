//! Excel (VBA) macros, run by tiny-vba over GridCraft's object model.
//!
//! Nothing in a file runs until the user enables macros for it. Execution is cooperative: the UI
//! calls `tick` for a short slice at a time, so Stop always works and a message box is simply a
//! tick that reports a question. Macros work on the open workbook only: path I/O is refused by the
//! engine's script sandbox, and no file, print or dialog service is offered to them.

use std::sync::Arc;
use std::time::{Duration, Instant};

use gridcraft_engine::Session;
use gridcraft_engine::core::{CellRef, RangeRef};
use gridcraft_engine::io::ScriptSandbox;
use gridcraft_vba::worksheet::{Functions, Project};
use gridcraft_vba::{Action, MessageKind, MessageRequest, MessageResponse, Mode, WorkbookProject};
use serde_json::{Value, json};

/// How long one tick may keep the engine busy.
const SLICE: Duration = Duration::from_millis(25);

#[derive(Default)]
pub struct Macros {
    project: Option<WorkbookProject>,
    enabled: bool,
    running: bool,
    /// The question the macro is waiting on.
    asking: Option<MessageRequest>,
}

fn message(request: &MessageRequest) -> Value {
    let (kind, buttons, default) = match &request.kind {
        MessageKind::Message { buttons } => ("message", *buttons, ""),
        MessageKind::Input { default } => ("input", 0, default.as_str()),
        MessageKind::Save => ("save", 0, ""),
    };
    json!({"token": request.token, "kind": kind, "buttons": buttons, "default": default,
           "prompt": request.prompt, "title": request.title})
}

/// Words for the user in place of the compiler's shorthand.
fn describe(message: &str) -> String {
    match message.strip_prefix("UNSUPPORTED: ") {
        Some(rest) => format!("Cellmere can’t run this yet: {}.", rest.trim_end_matches(" is not implemented")),
        None => message.to_owned(),
    }
}

/// Lets formulas call the workbook's public functions, which can only read the workbook.
/// A module the engine cannot compile leaves them unavailable; running a macro reports why.
fn install_functions(project: &WorkbookProject, session: &mut Session) {
    let modules: Vec<(String, String)> =
        project.ide.modules.iter().filter(|m| m.name.ends_with(".bas")).map(|m| (m.name.clone(), m.text.clone())).collect();
    let source = Project { modules, toolbar: Vec::new() };
    if !source.entries().is_ok_and(|entries| entries.iter().any(|e| e.function)) {
        return;
    }
    let Ok(functions) = Functions::compile(&source, &project.bridge, true) else { return };
    if let Ok(doc) = session.doc_mut() {
        doc.calc.custom_functions = Some(Arc::new(functions.from_native(&doc.wb)));
        doc.calc.recalc_all(Arc::make_mut(&mut doc.wb));
    }
}

/// The macro a button names: Excel may qualify it with the workbook.
fn entry_name(on_action: &str) -> &str {
    on_action.rsplit(['!', '.']).next().unwrap_or(on_action).trim()
}

impl Macros {
    pub fn enabled(&self) -> bool {
        self.enabled
    }

    pub fn running(&self) -> bool {
        self.running
    }

    fn project(&mut self, session: &Session) -> Result<&mut WorkbookProject, String> {
        if self.project.is_none() {
            if session.doc().map_err(|e| e.to_string())?.wb.vba_project.is_none() {
                return Err("This workbook has no macros.".to_owned());
            }
            let mut project = WorkbookProject::open(session, &json!({"project": true})).map_err(|e| e.to_string())?;
            project.bridge.set_message_services(true);
            project.bridge.set_save_services(true);
            self.project = Some(project);
        }
        self.project.as_mut().ok_or_else(|| "no macro project".to_owned())
    }

    fn permitted(&self) -> Result<(), String> {
        if !self.enabled {
            return Err("Macros are not enabled for this workbook.".to_owned());
        }
        if self.running {
            return Err("A macro is already running.".to_owned());
        }
        Ok(())
    }

    /// Public Subs without parameters, the ones a user can run.
    pub fn list(&mut self, session: &Session) -> Result<Value, String> {
        let entries = self.project(session)?.entries().map_err(|e| e.to_string())?;
        let names: Vec<Value> = entries
            .as_array()
            .map(|list| list.iter().filter(|e| e["function"] == false).map(|e| e["name"].clone()).collect())
            .unwrap_or_default();
        Ok(json!({"macros": names, "enabled": self.enabled}))
    }

    /// The user's consent for this workbook; also starts its `Workbook_Open`.
    pub fn enable(&mut self, session: &mut Session, user_name: &str) -> Result<Value, String> {
        let _sandbox = ScriptSandbox::enter();
        let project = self.project(session)?;
        project.bridge.set_user_name(user_name);
        project.bridge.consent(true);
        // A workbook without an opening handler has nothing to queue.
        let _ = project.bridge.queue_workbook_open(session);
        let opening = project.bridge.has_pending_events();
        install_functions(project, session);
        self.enabled = true;
        self.running |= opening;
        Ok(json!({"running": self.running}))
    }

    pub fn run(&mut self, session: &mut Session, entry: &str) -> Result<Value, String> {
        self.permitted()?;
        let _sandbox = ScriptSandbox::enter();
        let project = self.project(session)?;
        project.select_sub(&json!({"entry": entry})).map_err(|e| e.to_string())?;
        // Compiling happens here, so a statement the engine does not know is reported at once.
        if let Err(error) = project.dispatch(session, Action::Run, &Value::Null) {
            project.ide.navigate_diagnostic(&error);
            let text = describe(&error.message);
            return Ok(self.fail(session, text));
        }
        self.running = true;
        Ok(json!({"status": "running"}))
    }

    /// Runs the macro of a button or shape on the active sheet.
    pub fn press(&mut self, session: &mut Session, id: u32) -> Result<Value, String> {
        self.permitted()?;
        let doc = session.doc().map_err(|e| e.to_string())?;
        let sheet = doc.wb.active_sheet();
        let shape = doc.wb.sheets.get(sheet).and_then(|s| s.shapes.iter().find(|s| s.id == id)).ok_or("no such button")?;
        let entry = entry_name(shape.on_action.as_deref().ok_or("This button has no macro.")?).to_owned();
        let form_control = shape.format.form_control.is_some();
        if form_control {
            let _sandbox = ScriptSandbox::enter();
            // Lets the macro ask which button called it (Application.Caller).
            self.project(session)?.bridge.bind_control_invocation(session, sheet, id).map_err(|e| e.to_string())?;
        }
        self.run(session, &entry)
    }

    /// Queues `Worksheet_Change` for cells the user just typed in.
    pub fn changed(&mut self, session: &mut Session, sheet: usize, range: RangeRef) {
        if !self.enabled || self.running {
            return;
        }
        let Some(project) = self.project.as_mut() else { return };
        let _sandbox = ScriptSandbox::enter();
        if project.bridge.notify_sheet_change(session, sheet, range).is_ok() {
            self.running = project.bridge.has_pending_events();
        }
    }

    pub fn cell_changed(&mut self, session: &mut Session, sheet: usize, at: CellRef) {
        self.changed(session, sheet, RangeRef::cell(at));
    }

    /// Advances a running macro: `{status: running|message|done|failed, message?, error?, where?}`.
    pub fn tick(&mut self, session: &mut Session) -> Result<Value, String> {
        if !self.running {
            return Ok(json!({"status": "done"}));
        }
        if let Some(request) = &self.asking {
            return Ok(json!({"status": "message", "message": message(request)}));
        }
        let _sandbox = ScriptSandbox::enter();
        let started = Instant::now();
        let project = self.project.as_mut().ok_or("no macro project")?;
        loop {
            if let Err(error) = project.tick(session, false) {
                project.ide.navigate_diagnostic(&error);
                let text = describe(&error.message);
                return Ok(self.fail(session, text));
            }
            if let Some(request) = project.bridge.take_message_request() {
                let reply = json!({"status": "message", "message": message(&request)});
                self.asking = Some(request);
                return Ok(reply);
            }
            match project.ide.mode() {
                Mode::Running => {}
                Mode::Waiting => {
                    // Nothing but a form can be waiting without having asked something.
                    if project.ide.form_instances().is_ok_and(|forms| !forms.is_empty()) {
                        return Ok(self.fail(session, "This macro shows a UserForm, which Cellmere can’t display yet.".to_owned()));
                    }
                }
                Mode::Completed | Mode::Design if project.bridge.has_pending_events() => {}
                Mode::Completed | Mode::Design => {
                    project.bridge.finish(session).map_err(|e| e.to_string())?;
                    self.running = false;
                    return Ok(json!({"status": "done"}));
                }
                Mode::Failed => {
                    let found = project.ide.diagnostics.first().cloned();
                    // Go to the line the error names, which need not be where the run was.
                    if let Some(d) = &found {
                        project.ide.navigate_diagnostic(d);
                    }
                    let error = found.map(|d| describe(&d.message)).unwrap_or_else(|| "The macro failed.".to_owned());
                    return Ok(self.fail(session, error));
                }
                Mode::Break | Mode::Stale => return Ok(self.fail(session, "The macro stopped at a breakpoint.".to_owned())),
            }
            if started.elapsed() >= SLICE {
                return Ok(json!({"status": "running"}));
            }
        }
    }

    // Ends the run and says where it was.
    fn fail(&mut self, session: &mut Session, error: String) -> Value {
        let place = self.project.as_ref().and_then(|p| {
            let module = p.ide.modules.get(p.ide.active)?;
            let before = module.text.get(..module.caret.min(module.text.len()))?;
            // Numbered as Excel's editor shows it, which hides the Attribute lines.
            let hidden = before.lines().filter(|line| line.starts_with("Attribute ")).count();
            let line = before.matches('\n').count() + 1 - hidden;
            let name = module.name.rsplit_once('.').map_or(module.name.as_str(), |(name, _)| name);
            Some(json!({"module": name, "line": line}))
        });
        self.reset(session);
        json!({"status": "failed", "error": error, "where": place})
    }

    fn reset(&mut self, session: &mut Session) {
        if let Some(project) = self.project.as_mut() {
            if project.ide.enabled(Action::Reset) {
                let _ = project.bridge.dispatch(session, &mut project.ide, Action::Reset);
            }
            let _ = project.bridge.finish(session);
        }
        self.asking = None;
        self.running = false;
    }

    /// `{token, button}` for a message box, `{token, text}` (null: cancelled) for an input box.
    /// A save request takes `button` 6 (save the workbook to its own file) or 7 (don't).
    pub fn answer(&mut self, session: &mut Session, params: &Value) -> Result<Value, String> {
        let request = self.asking.take().ok_or("no question is waiting")?;
        if params.get("token").and_then(Value::as_u64) != Some(request.token) {
            self.asking = Some(request);
            return Err("that question is no longer waiting".to_owned());
        }
        let button = params.get("button").and_then(Value::as_i64).and_then(|n| i32::try_from(n).ok());
        // The only write a macro can lead to, and only with the user's yes. A failure is the
        // user's to see; the question stays, so they can still decline.
        if request.kind == MessageKind::Save && button == Some(6) {
            let path = session.doc().ok().and_then(|doc| doc.path.clone());
            let saved = match path {
                Some(path) => crate::save::save(session, &path).map(|_| ()),
                None => Err("This workbook has no file yet. Save it after the macro finishes.".to_owned()),
            };
            if let Err(error) = saved {
                self.asking = Some(request);
                return Err(error);
            }
        }
        let response = match &request.kind {
            MessageKind::Save => MessageResponse::Button(button.unwrap_or(7)),
            MessageKind::Message { .. } => {
                MessageResponse::Button(button.unwrap_or(2))
            }
            MessageKind::Input { .. } => MessageResponse::Text(params.get("text").and_then(Value::as_str).map(str::to_owned)),
        };
        let project = self.project.as_mut().ok_or("no macro project")?;
        project.bridge.respond_to_message(request.token, response).map_err(|e| e.description)?;
        Ok(Value::Null)
    }

    pub fn stop(&mut self, session: &mut Session) -> Result<Value, String> {
        let _sandbox = ScriptSandbox::enter();
        self.reset(session);
        Ok(Value::Null)
    }
}
