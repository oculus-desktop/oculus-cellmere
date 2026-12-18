/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

using OculusCraft;

// One workbook per window, laid out and behaving like Quill. Every file the window touches comes
// from a file chooser, a drop or the system, so the sandbox needs no file permissions.
public class Cellmere.MainWindow : OculusCraft.AppWindow {
    private Engine.Session session;
    public SheetView sheet_view { get; private set; }
    private FormatBar format_bar;
    private FormulaBar formula_bar;
    private FindBar find_bar;
    public MacroBar macro_bar { get; private set; }
    private SheetTabs sheet_tabs;
    private StatusBar status_bar;
    private Gtk.Stack stack;
    private Adw.ToastOverlay toast_overlay;
    private Gtk.Label title_label;
    private Gtk.Revealer notice = new Gtk.Revealer ();
    private Gtk.Label notice_text = new Gtk.Label ("") { xalign = 0, wrap = true, hexpand = true };
    private Menu recent_section;

    private string document_name = "";
    private bool opening = false;
    private bool close_confirmed = false;
    private bool busy_saving = false;
    private string recovery_id = Application.recovery.new_id ();
    private uint autosave_source = 0;
    private int64 autosaved_generation = -1;
    private OculusCraft.Recovery.Entry? pending_recovery = null;
    private bool recovered = false;
    private string? lossy_confirmed_path = null;
    private uint inhibit_cookie = 0;

    private const string[] OPENABLE = { "xlsx", "xlsm", "xltx", "xltm", "xls", "xlt", "xlsb", "ods", "csv", "tsv", "tab", "txt", "slk", "html", "htm" };
    private const string[] WRITABLE = { "xlsx", "xlsm", "csv", "tsv" };
    private const string[] SAVE_FORMATS = { "xlsx", "xlsm", "csv", "tsv" };

    private static string[] save_format_names () {
        return { _("Excel Workbook (.xlsx)"), _("Excel Macro-Enabled Workbook (.xlsm)"),
                 _("Comma-Separated Values (.csv)"), _("Tab-Separated Values (.tsv)") };
    }

    public MainWindow (Gtk.Application app) {
        Object (application: app, title: _("Cellmere"));
    }

    construct {
        session = new Engine.Session ();
        sheet_view = new SheetView (session);
        autosave_source = Timeout.add_seconds (30, () => {
            autosave.begin ();
            return Source.CONTINUE;
        });

        default_width = Application.settings.get_int ("window-width");
        default_height = Application.settings.get_int ("window-height");
        if (Application.settings.get_boolean ("window-maximized")) {
            maximize ();
        }

        add_actions ();
        build_header ();

        var welcome = new Granite.Placeholder (_("Work It Out")) {
            description = _("Start a new spreadsheet or open an existing one. Cellmere works with Excel workbooks, CSV and TSV."),
            icon = new ThemedIcon ("com.oculusdesktop.cellmere")
        };
        welcome.append_button (new ThemedIcon ("document-new"), _("New Spreadsheet"), _("Start with an empty sheet"))
            .clicked.connect (() => on_new ());
        welcome.append_button (new ThemedIcon ("document-new"), _("New from Template…"), _("Start from a budget, dashboard or gradebook"))
            .clicked.connect (() => on_new_from_template.begin ());
        welcome.append_button (new ThemedIcon ("document-open"), _("Open a Spreadsheet…"), _("Choose a file from your computer"))
            .clicked.connect (on_open);

        format_bar = new FormatBar ();
        formula_bar = new FormulaBar (sheet_view);
        find_bar = new FindBar (sheet_view);
        sheet_tabs = new SheetTabs (sheet_view);
        status_bar = new StatusBar (sheet_view, sheet_tabs);
        macro_bar = new MacroBar (sheet_view);
        macro_bar.notify["busy"].connect (on_state_changed);
        format_bar.command.connect ((name, args) => run_command (name, args));
        format_bar.done.connect (() => sheet_view.grab_focus ());

        var notice_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
            margin_start = 12, margin_end = 6, margin_top = 6, margin_bottom = 6
        };
        notice_box.append (new Gtk.Image.from_icon_name ("dialog-information-symbolic"));
        notice_box.append (notice_text);
        var dismiss = new Gtk.Button.from_icon_name ("window-close-symbolic") {
            css_classes = { "flat" }, tooltip_text = _("Dismiss")
        };
        dismiss.update_property (Gtk.AccessibleProperty.LABEL, _("Dismiss"), -1);
        dismiss.clicked.connect (() => notice.reveal_child = false);
        notice_box.append (dismiss);
        notice.child = notice_box;

        var scroller = new Gtk.ScrolledWindow () { child = sheet_view, vexpand = true };

        var editor = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        editor.append (format_bar);
        editor.append (notice);
        editor.append (macro_bar);
        editor.append (formula_bar);
        editor.append (find_bar);
        editor.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
        editor.append (scroller);
        editor.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
        editor.append (status_bar);

        stack = new Gtk.Stack ();
        // The placeholder's natural height is large; scrolling lets the window shrink below it.
        stack.add_named (new Gtk.ScrolledWindow () { child = welcome, hscrollbar_policy = Gtk.PolicyType.NEVER }, "welcome");
        stack.add_named (editor, "workbook");

        var file_drop = new Gtk.DropTarget (typeof (Gdk.FileList), Gdk.DragAction.COPY);
        file_drop.drop.connect ((value, x, y) => {
            var list = (Gdk.FileList) value.get_boxed ();
            var files = list != null ? list.get_files () : null;
            if (files == null || files.data == null) {
                return false;
            }
            File file = files.data;
            if (file.query_exists ()) {
                open_file (file);
            } else {
                // A source that passes only a path, as Files does, gives the sandbox no access to it.
                show_unreachable_error (file.get_basename ());
            }
            return true;
        });
        stack.add_controller (file_drop);

        toast_overlay = new Adw.ToastOverlay () { child = stack };
        child = toast_overlay;

        sheet_view.state_changed.connect (on_state_changed);
        sheet_view.failed.connect ((message) => toast (message));
        sheet_view.word_art_activated.connect ((id) => WordArtPicker.edit (sheet_view, this, id));
        sheet_view.chart_activated.connect ((id) => DataDialogs.select_chart_data (sheet_view, this, id));
        sheet_view.requested.connect (on_request);
        sheet_view.invalid.connect (on_invalid);

        close_request.connect (on_close_request);
    }

    // Header bar buttons use the full-colour 24px icons, as the other Oculus apps do.
    private static Gtk.Button toolbar_button (string icon, string action, string label) {
        var button = new Gtk.Button () {
            child = new Gtk.Image.from_icon_name (icon) { icon_size = Gtk.IconSize.LARGE },
            tooltip_markup = OculusCraft.Application.accel_tooltip (action, label),
            action_name = action
        };
        button.update_property (Gtk.AccessibleProperty.LABEL, label, -1);
        return button;
    }

    private void build_header () {
        var history = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        history.add_css_class ("linked");
        history.append (toolbar_button ("edit-undo", "win.undo", _("Undo")));
        history.append (toolbar_button ("edit-redo", "win.redo", _("Redo")));

        var menu_button = new Gtk.MenuButton () {
            child = new Gtk.Image.from_icon_name ("open-menu") { icon_size = Gtk.IconSize.LARGE },
            popover = build_menu (),
            tooltip_text = _("Main Menu"),
            primary = true
        };
        var find_button = new Gtk.Button.from_icon_name ("edit-find-symbolic") {
            tooltip_markup = OculusCraft.Application.accel_tooltip ("win.find", _("Find…")),
            action_name = "win.find"
        };
        find_button.update_property (Gtk.AccessibleProperty.LABEL, _("Find…"), -1);

        title_label = new Gtk.Label (_("Cellmere")) { ellipsize = Pango.EllipsizeMode.END, single_line_mode = true };
        title_label.add_css_class ("title");

        var header = new Gtk.HeaderBar () { title_widget = title_label };
        header.add_css_class (Granite.STYLE_CLASS_FLAT);
        header.pack_start (toolbar_button ("document-new", "win.new", _("New Spreadsheet")));
        header.pack_start (toolbar_button ("document-open", "win.open", _("Open…")));
        header.pack_start (toolbar_button ("document-save", "win.save", _("Save")));
        header.pack_start (history);
        header.pack_end (menu_button);
        header.pack_end (find_button);
        set_titlebar (header);
    }

    private Gtk.Popover build_menu () {
        var menu = new Menu ();
        var view = new Menu ();
        view.append (_("Freeze Panes at Selection"), "win.freeze");
        view.append (_("Unfreeze Panes"), "win.unfreeze");
        view.append (_("Full Screen"), "win.full-screen");
        menu.append_section (null, view);

        var insert = new Menu ();
        insert.append (_("WordArt…"), "win.insert-word-art");
        insert.append (_("Format WordArt…"), "win.format-word-art");
        insert.append (_("Delete WordArt"), "win.delete-word-art");
        menu.append_section (null, insert);

        var data = new Menu ();
        data.append (_("Sort A to Z"), "win.sort-ascending");
        data.append (_("Sort Z to A"), "win.sort-descending");
        data.append (_("Custom Sort…"), "win.sort");
        data.append (_("Remove Duplicates…"), "win.remove-duplicates");
        data.append (_("Subtotal…"), "win.subtotal");
        data.append (_("Advanced Filter…"), "win.advanced-filter");
        data.append (_("Select Chart Data…"), "win.select-chart-data");
        menu.append_section (null, data);

        var file = new Menu ();
        file.append (_("New from Template…"), "win.new-from-template");
        file.append (_("Save As…"), "win.save-as");
        file.append (_("Export to PDF…"), "win.export-pdf");
        file.append (_("Print…"), "win.print");
        file.append (_("Run Macro…"), "win.macros");
        recent_section = new Menu ();
        file.append_submenu (_("Open Recent"), recent_section);
        menu.append_section (null, file);

        var app = new Menu ();
        app.append (_("Preferences"), "win.preferences");
        app.append (_("Keyboard Shortcuts"), "win.shortcuts");
        app.append (_("About Cellmere"), "win.about");
        menu.append_section (null, app);

        var popover = new Gtk.PopoverMenu.from_model (menu);
        popover.notify["visible"].connect (() => {
            if (popover.visible) {
                refresh_recent ();
            }
        });
        return popover;
    }

    // --- actions ----------------------------------------------------------------------------

    private delegate void ActionFunc ();

    private SimpleAction add (string name, owned ActionFunc func) {
        var action = new SimpleAction (name, null);
        action.activate.connect (() => func ());
        add_action (action);
        return action;
    }

    // Actions that only make sense with a workbook open.
    private SimpleAction[] workbook_actions = {};

    private void need_workbook (SimpleAction action) {
        action.set_enabled (false);
        workbook_actions += action;
    }

    private void add_command (string name, string command, string? args = null) {
        need_workbook (add (name, () => run_command (command, args)));
    }

    // A command from a menu or the format bar: whatever is being typed is entered first.
    private void run_command (string command, string? args) {
        if (sheet_view.is_editing) {
            sheet_view.commit_edit.begin (false, false, (obj, res) => {
                if (sheet_view.commit_edit.end (res)) {
                    sheet_view.run.begin (command, args);
                }
            });
        } else {
            sheet_view.run.begin (command, args);
        }
    }

    /** Hands a text-field command to the focused entry; false if no entry has focus. */
    private bool forward_to_editable (string action) {
        if (!(focus_widget is Gtk.Editable)) {
            return false;
        }
        focus_widget.activate_action (action, null);
        return true;
    }

    private void add_actions () {
        add ("new", () => on_new ());
        add ("new-from-template", () => on_new_from_template.begin ());
        add ("open", on_open);
        var open_recent = new SimpleAction ("open-recent", VariantType.STRING);
        open_recent.activate.connect ((parameter) => open_file (File.new_for_uri (parameter.get_string ())));
        add_action (open_recent);
        need_workbook (add ("save", () => save.begin ()));
        need_workbook (add ("save-as", () => save_as.begin ()));
        need_workbook (add ("export-pdf", () => export_pdf.begin ()));
        need_workbook (add ("print", () => print_sheet.begin ()));
        add ("macros", () => macro_bar.choose.begin (this)).set_enabled (false);

        need_workbook (add ("undo", () => {
            if (!forward_to_editable ("text.undo")) sheet_view.run.begin ("edit.undo");
        }));
        need_workbook (add ("redo", () => {
            if (!forward_to_editable ("text.redo")) sheet_view.run.begin ("edit.redo");
        }));
        need_workbook (add ("cut", () => {
            if (!forward_to_editable ("clipboard.cut")) sheet_view.copy.begin (true);
        }));
        need_workbook (add ("copy", () => {
            if (!forward_to_editable ("clipboard.copy")) sheet_view.copy.begin ();
        }));
        need_workbook (add ("paste", () => {
            if (!forward_to_editable ("clipboard.paste")) sheet_view.paste.begin ();
        }));
        need_workbook (add ("open-link", () => sheet_view.follow_link.begin ()));
        need_workbook (add ("find", () => find_bar.show_bar (false)));
        need_workbook (add ("replace", () => find_bar.show_bar (true)));
        need_workbook (add ("goto", () => formula_bar.focus_name_box ()));

        add_command ("clear", "edit.clearContents");
        add_command ("bold", "home.bold");
        add_command ("italic", "home.italic");
        add_command ("underline", "home.underline");
        add_command ("merge-center", "home.mergeCenter");
        add_command ("merge-cells", "home.mergeCells");
        add_command ("unmerge", "home.unmergeCells");
        add_command ("insert-rows", "home.insertRows");
        add_command ("insert-columns", "home.insertColumns");
        add_command ("delete-rows", "home.deleteRows");
        add_command ("delete-columns", "home.deleteColumns");
        add_command ("insert-sheet", "home.insertSheet");
        need_workbook (add ("insert-word-art", () => WordArtPicker.show (sheet_view, this)));
        need_workbook (add ("format-word-art", () => {
            var id = sheet_view.selected_word_art ();
            if (id == 0) {
                toast (_("Click a WordArt to select it first."));
            } else {
                WordArtPicker.edit (sheet_view, this, id);
            }
        }));
        need_workbook (add ("select-chart-data", () => {
            var id = sheet_view.selected_chart ();
            if (id == 0) {
                toast (_("Click a chart to select it first."));
            } else {
                DataDialogs.select_chart_data (sheet_view, this, id);
            }
        }));
        need_workbook (add ("advanced-filter", () => DataDialogs.advanced_filter (sheet_view, this)));
        need_workbook (add ("delete-word-art", () => {
            if (sheet_view.selected_word_art () == 0) {
                toast (_("Click a WordArt to select it first."));
            } else {
                sheet_view.delete_selected_object ();
            }
        }));
        need_workbook (add ("remove-duplicates", () => DataDialogs.remove_duplicates (sheet_view, this)));
        need_workbook (add ("subtotal", () => {
            if (!DataDialogs.subtotal (sheet_view, this)) {
                toast (_("Select the table’s cells first, with at least two columns."));
            }
        }));
        add_command ("sort", "data.sort", "{}");
        add_command ("sort-ascending", "data.sortAscending");
        add_command ("sort-descending", "data.sortDescending");
        add_command ("freeze", "view.freezePanes");
        add_command ("unfreeze", "view.unfreezePanes");
        var borders = new SimpleAction ("borders", VariantType.STRING);
        borders.activate.connect ((parameter) =>
            run_command ("home.borders", "{\"preset\":\"%s\"}".printf (parameter.get_string ())));
        add_action (borders);
        need_workbook (borders);

        need_workbook (add ("zoom-in", () => sheet_view.set_zoom (sheet_view.state.zoom + 10)));
        need_workbook (add ("zoom-out", () => sheet_view.set_zoom (sheet_view.state.zoom - 10)));
        need_workbook (add ("zoom-reset", () => sheet_view.set_zoom (100)));
        add ("full-screen", () => {
            if (fullscreened) unfullscreen (); else fullscreen ();
        });
        add ("preferences", show_preferences);
        add ("shortcuts", show_shortcuts);
        add ("about", show_about);
    }

    // --- state ------------------------------------------------------------------------------

    private void on_state_changed () {
        var state = sheet_view.state;
        // A long-running macro has the workbook to itself.
        var usable = state.is_open && !macro_bar.busy;
        foreach (var action in workbook_actions) {
            action.set_enabled (usable);
        }
        ((SimpleAction) lookup_action ("undo")).set_enabled (usable && state.can_undo);
        ((SimpleAction) lookup_action ("redo")).set_enabled (usable && state.can_redo);
        ((SimpleAction) lookup_action ("macros")).set_enabled (usable && state.has_macros);
        format_bar.sensitive = formula_bar.sensitive = status_bar.sensitive = !macro_bar.busy;
        if (macro_bar.busy) {
            find_bar.sensitive = false;
            return;
        }
        find_bar.sensitive = true;
        if (!state.is_open) {
            return;
        }
        format_bar.sync (state);
        formula_bar.sync ();
        sheet_tabs.sync ();
        status_bar.sync ();
        update_title ();
        update_inhibit ();
    }

    // A bullet before the name marks changes that are not saved; screen readers are told too.
    private void update_title () {
        if (document_name == "") {
            return;
        }
        var unsaved = has_unsaved_changes ();
        var text = unsaved ? "• " + document_name : document_name;
        title_label.label = text;
        title = text;
        title_label.update_property (Gtk.AccessibleProperty.DESCRIPTION, unsaved ? _("Unsaved changes") : "", -1);
    }

    // Asks the session, through the portal, not to end while changes are unsaved.
    private void update_inhibit () {
        var app = application;
        if (app == null) {
            return;
        }
        if (has_unsaved_changes () && inhibit_cookie == 0) {
            inhibit_cookie = app.inhibit (this, Gtk.ApplicationInhibitFlags.LOGOUT,
                                          _("There are unsaved changes in a spreadsheet"));
        } else if (!has_unsaved_changes () && inhibit_cookie != 0) {
            app.uninhibit (inhibit_cookie);
            inhibit_cookie = 0;
        }
    }

    private void toast (string message) {
        toast_overlay.add_toast (new Adw.Toast (message) { use_markup = false });
    }

    private void on_request (Json.Object request) {
        switch (request.get_string_member ("kind")) {
            case "message":
                var dialog = new AlertDialog (request.get_string_member ("text"), null) {
                    icon_name = "dialog-information"
                };
                dialog.add_response ("close", _("Close"));
                dialog.close_response = "close";
                dialog.present (this);
                break;
            case "dialog":
                if (request.get_string_member ("name") == "sort") {
                    SortDialog.show (sheet_view, this, request.get_object_member ("params"));
                } else {
                    debug ("Engine dialog not handled: %s", request.get_string_member ("name"));
                }
                break;
            case "openUrl":
                open_url.begin (request.get_string_member ("url"));
                break;
            default:
                debug ("Engine request not handled: %s", request.get_string_member ("kind"));
                break;
        }
    }

    /** Links are shown in full and confirmed, then opened through the portal. */
    private async void open_url (string url) {
        var lower = url.down ();
        if (!lower.has_prefix ("http:") && !lower.has_prefix ("https:") && !lower.has_prefix ("mailto:")) {
            toast (_("Cellmere opens only web and email links."));
            return;
        }
        var dialog = new AlertDialog (_("Open this link?"), url) { icon_name = "dialog-warning" };
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("open", _("Open Link"));
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        if ((yield dialog.choose (this)) != "open") {
            return;
        }
        try {
            yield new Gtk.UriLauncher (url).launch (this, null);
        } catch (Error e) {
            toast (_("Couldn’t open the link"));
            message ("Open link failed: %s", e.message);
        }
    }

    // A typed value broke the cell's validation rule.
    private void on_invalid (string style, string message, string input) {
        var dialog = new AlertDialog (_("That value is not allowed here"), message) { icon_name = "dialog-warning" };
        dialog.add_response ("edit", _("Keep Editing"));
        if (style != "stop") {
            dialog.add_response ("enter", _("Enter Anyway"));
        }
        dialog.default_response = "edit";
        dialog.close_response = "edit";
        dialog.response.connect ((id) => {
            if (id == "enter") {
                sheet_view.commit_edit.begin (true);
            }
        });
        dialog.present (this);
    }

    // --- new and open -----------------------------------------------------------------------

    private bool has_workbook () {
        return sheet_view.state.is_open;
    }

    /** True while the window has no workbook and nothing is loading. */
    public override bool is_blank {
        get { return !has_workbook () && !opening; }
    }

    /** One workbook per window: a window that already has one starts the new one in another. */
    private void on_new (string? sample = null) {
        if (is_blank) {
            start_new (sample);
            return;
        }
        var window = new MainWindow (application);
        window.start_new (sample);
        window.present ();
    }

    /** File › New from Template…: pick a blank sheet or a built-in sample, then open it as New does. */
    private async void on_new_from_template () {
        if (opening) {
            return;
        }
        var chooser = new OculusCraft.TemplateChooser () {
            title = _("New from Template"),
            accept_label = _("Create"),
            icon_name = "x-office-spreadsheet"
        };
        // Each preview is a real, read-only SheetView on a session of its own, so it looks as the sheet will.
        chooser.add ("blank", _("Blank Spreadsheet"), _("An empty sheet"), yield make_preview (null));
        chooser.add ("budget", _("Household Budget"), _("Income, expenses and savings by month"),
                     yield make_preview ("budget"));
        chooser.add ("sales", _("Quarterly Sales Dashboard"), _("Sales by region and quarter, with charts"),
                     yield make_preview ("sales"));
        chooser.add ("grades", _("Gradebook"), _("Scores, averages and letter grades for a class"),
                     yield make_preview ("grades"));
        var choice = yield chooser.choose (this);
        if (choice != null) {
            on_new (choice == "blank" ? null : choice);
        }
    }

    /** A small, non-interactive view of a new workbook (blank or a sample); null if the engine could not make it. */
    private async Gtk.Widget? make_preview (string? sample) {
        var preview_session = new Engine.Session ();
        var result = yield preview_session.new_workbook (sample);
        if (!result.ok) {
            return null;
        }
        var view = new SheetView (preview_session) {
            preview = true,
            focusable = false
        };
        // A scrolled window fixes the size (the sheet would otherwise ask for its own) and gives it adjustments.
        var frame = new Gtk.ScrolledWindow () {
            child = view,
            hscrollbar_policy = Gtk.PolicyType.EXTERNAL,
            vscrollbar_policy = Gtk.PolicyType.EXTERNAL,
            propagate_natural_width = false,
            propagate_natural_height = false,
            width_request = 240,
            height_request = 140,
            hexpand = false,
            vexpand = false,
            can_target = false,
            focusable = false,
            overflow = Gtk.Overflow.HIDDEN
        };
        yield view.apply (result);
        yield view.run ("view.zoom", "{\"percent\":50}");
        return frame;
    }

    public override void start_blank () {
        start_new ();
    }

    public void start_new (string? sample = null) {
        if (!opening) {
            new_workbook.begin (sample);
        }
    }

    private async void new_workbook (string? sample = null) {
        opening = true;
        stack.visible_child_name = "workbook";
        var result = yield session.new_workbook (sample);
        opening = false;
        if (!result.ok) {
            if (!has_workbook ()) {
                stack.visible_child_name = "welcome";
            }
            toast (_("Couldn’t create a new spreadsheet"));
            message ("New spreadsheet failed: %s", result.error);
            return;
        }
        document_name = _("Untitled Spreadsheet");
        sheet_view.reset ();
        yield sheet_view.apply (result);
        sheet_view.grab_focus ();
    }

    private void on_open () {
        var filter = new Gtk.FileFilter () { name = _("Spreadsheets") };
        foreach (var extension in OPENABLE) {
            filter.add_suffix (extension);
        }
        var all = new Gtk.FileFilter () { name = _("All Files") };
        all.add_pattern ("*");
        var filters = new ListStore (typeof (Gtk.FileFilter));
        filters.append (filter);
        filters.append (all);
        var dialog = new Gtk.FileDialog () {
            title = _("Open a Spreadsheet"),
            filters = filters,
            default_filter = filter
        };
        dialog.open.begin (this, null, (obj, res) => {
            try {
                open_file (dialog.open.end (res));
            } catch (Error e) {
                if (!(e is Gtk.DialogError.DISMISSED)) {
                    warning ("Open failed: %s", e.message);
                }
            }
        });
    }

    public override void open_file (File file) {
        open_checked.begin (file);
    }

    /** Whether a file given now would replace nothing. */
    public bool is_empty () {
        return !has_workbook () && !opening;
    }

    /** Opens `file`, first offering to save changes to the workbook being replaced. */
    private async void open_checked (File file) {
        if (opening || (sheet_view.is_editing && !(yield sheet_view.commit_edit ()))) {
            return;
        }
        if (sheet_view.state.macro_running) {
            yield macro_bar.stop ();
        }
        if (has_unsaved_changes ()) {
            var choice = yield ask_unsaved (
                _("Save changes to “%s” before opening another spreadsheet?").printf (document_name), _("Discard"));
            if (choice == UnsavedChoice.CANCEL || (choice == UnsavedChoice.SAVE && !(yield save ()))) {
                return;
            }
        }
        yield load (file, null);
    }

    private async void load (File file, string? password) {
        var path = file.get_path ();
        var name = file.get_basename () ?? "";
        if (path == null) {
            show_open_error (name,
                _("Cellmere can’t read files straight from an online account. Open it from Files, or choose it with Open…"));
            return;
        }
        string? options = null;
        if (password != null) {
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("password").add_string_value (password);
            b.set_member_name ("modifyPassword").add_string_value (password).end_object ();
            options = Json.to_string (b.get_root (), false);
        }
        opening = true;
        var result = yield session.open (path, options);
        opening = false;
        if (!result.ok) {
            // The engine's wording for a locked or wrongly unlocked file. Never stored.
            if ("password" in result.error.down ()) {
                var entered = yield ask_password (name, result.error);
                if (entered != null) {
                    yield load (file, entered);
                }
                return;
            }
            show_open_error (name, result.error);
            return;
        }
        recovered = false;
        notice.reveal_child = false;
        autosaved_generation = -1;
        lossy_confirmed_path = null;
        sheet_view.reset ();
        macro_bar.reset ();
        stack.visible_child_name = "workbook";
        if (pending_recovery != null) {
            document_name = pending_recovery.name;
            pending_recovery = null;
            recovered = true;
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("title").add_string_value (document_name).end_object ();
            var detached = yield session.execute ("cm.detach", Json.to_string (b.get_root (), false));
            yield sheet_view.apply (detached);
        } else {
            document_name = name;
            remember (path);
            Application.recovery.discard (recovery_id);
            yield sheet_view.apply (result);
            show_notices (path);
        }
        sheet_view.grab_focus ();
    }

    private void show_notices (string path) {
        var extension = extension_of (path);
        if (extension == "ods") {
            notice_text.label = _("Only the values were imported from this OpenDocument file: no formulas or formatting. Saving will not change the original.");
        } else if (extension == "xls") {
            notice_text.label = _("This older Excel file was only partly imported. Saving will not change the original.");
        } else {
            return;
        }
        notice.reveal_child = true;
    }

    private async string? ask_password (string name, string detail) {
        var entry = new Gtk.PasswordEntry () { show_peek_icon = true, activates_default = true };
        entry.update_property (Gtk.AccessibleProperty.LABEL, _("Password"), -1);
        var dialog = new AlertDialog (_("Enter the password for “%s”").printf (name), detail) {
            icon_name = "dialog-password",
            extra_child = entry
        };
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("open", _("Open"));
        dialog.set_response_appearance ("open", Appearance.SUGGESTED);
        dialog.default_response = "open";
        dialog.close_response = "cancel";
        return (yield dialog.choose (this)) == "open" ? entry.text : null;
    }

    private void refresh_recent () {
        recent_section.remove_all ();
        var items = Gtk.RecentManager.get_default ().get_items ();
        items.sort ((a, b) => b.get_modified ().compare (a.get_modified ()));
        var shown = 0;
        foreach (var item in items) {
            if (!item.has_application (Environment.get_application_name () ?? "Cellmere") || !item.exists ()) {
                continue;
            }
            var menu_item = new MenuItem (item.get_display_name (), null);
            menu_item.set_action_and_target_value ("win.open-recent", new Variant.string (item.get_uri ()));
            recent_section.append_item (menu_item);
            if (++shown >= 6) {
                break;
            }
        }
        if (shown == 0) {
            recent_section.append_item (new MenuItem (_("No Recent Spreadsheets"), "win.none"));
        }
    }

    private void remember (string path) {
        Gtk.RecentManager.get_default ().add_item (File.new_for_path (path).get_uri ());
    }

    // --- recovery ---------------------------------------------------------------------------

    private async void autosave () {
        var state = sheet_view.state;
        if (!state.is_open || !has_unsaved_changes () || busy_saving || opening
            || state.generation == autosaved_generation) {
            return;
        }
        var generation = state.generation;
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("path")
            .add_string_value (Application.recovery.document_path (recovery_id, state.has_macros ? 1 : 0)).end_object ();
        var result = yield session.execute ("cm.snapshot", Json.to_string (b.get_root (), false));
        if (result.ok) {
            autosaved_generation = generation;
            Application.recovery.write_info (recovery_id, document_name);
        } else {
            debug ("Autosave failed: %s", result.error);
        }
    }

    /** Opens a copy left behind by a session that did not finish; Save asks where to keep it. */
    public void recover (OculusCraft.Recovery.Entry entry) {
        pending_recovery = entry;
        recovery_id = entry.id;
        load.begin (File.new_for_path (entry.path), null);
    }

    public override void offer_recovery () {
        var entries = Application.recovery.pending ();
        if (entries.length == 0) {
            return;
        }
        var names = new StringBuilder ();
        foreach (var entry in entries) {
            names.append ("• ").append (entry.name).append ("\n");
        }
        var dialog = new AlertDialog (_("Recover Unsaved Spreadsheets?"),
            _("Cellmere closed before these spreadsheets were saved:\n\n%s").printf (names.str.strip ()));
        dialog.add_response ("discard", _("Discard"));
        dialog.add_response ("later", _("Ask Later"));
        dialog.add_response ("recover", _("Recover"));
        dialog.set_response_appearance ("discard", Appearance.DESTRUCTIVE);
        dialog.set_response_appearance ("recover", Appearance.SUGGESTED);
        dialog.default_response = "recover";
        dialog.close_response = "later";
        dialog.response.connect ((response) => {
            var first = true;
            foreach (var entry in entries) {
                if (response == "discard") {
                    Application.recovery.discard (entry.id);
                } else if (response == "recover") {
                    if (first && is_empty ()) {
                        recover (entry);
                    } else {
                        var window = new MainWindow (application);
                        window.recover (entry);
                        window.present ();
                    }
                    first = false;
                }
            }
        });
        dialog.present (this);
    }

    // --- closing and saving -----------------------------------------------------------------

    private enum UnsavedChoice {
        CANCEL,
        DISCARD,
        SAVE
    }

    public bool has_unsaved_changes () {
        return sheet_view.state.is_open && (recovered || sheet_view.state.dirty);
    }

    /** Closes without asking about unsaved changes (tests, and after the user chose to). */
    public void force_close () {
        close_confirmed = true;
        close ();
    }

    private bool on_close_request () {
        // Closing stops a running macro first, so the unsaved question sees the final workbook.
        if (!close_confirmed && sheet_view.state.macro_running) {
            macro_bar.stop.begin ((obj, res) => {
                macro_bar.stop.end (res);
                close ();
            });
            return true;
        }
        if (!close_confirmed && sheet_view.is_editing) {
            sheet_view.commit_edit.begin (false, false, (obj, res) => {
                if (sheet_view.commit_edit.end (res)) {
                    close ();
                }
            });
            return true;
        }
        if (!close_confirmed && has_unsaved_changes ()) {
            confirm_close.begin ();
            return true;
        }
        if (autosave_source != 0) {
            Source.remove (autosave_source);
            autosave_source = 0;
        }
        if (inhibit_cookie != 0) {
            application.uninhibit (inhibit_cookie);
            inhibit_cookie = 0;
        }
        Application.recovery.discard (recovery_id);
        Application.settings.set_boolean ("window-maximized", maximized);
        if (!maximized) {
            Application.settings.set_int ("window-width", default_width);
            Application.settings.set_int ("window-height", default_height);
        }
        return false;
    }

    private async UnsavedChoice ask_unsaved (string primary, string discard) {
        var dialog = new AlertDialog (primary, _("If you don’t save, your changes will be permanently lost."));
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("discard", discard);
        dialog.add_response ("save", _("Save"));
        dialog.set_response_appearance ("discard", Appearance.DESTRUCTIVE);
        dialog.set_response_appearance ("save", Appearance.SUGGESTED);
        dialog.default_response = "save";
        dialog.close_response = "cancel";
        var answer = yield dialog.choose (this);
        return answer == "save" ? UnsavedChoice.SAVE : answer == "discard" ? UnsavedChoice.DISCARD : UnsavedChoice.CANCEL;
    }

    private async void confirm_close () {
        var choice = yield ask_unsaved (
            _("Save changes to “%s” before closing?").printf (document_name), _("Close Without Saving"));
        if (choice == UnsavedChoice.CANCEL || (choice == UnsavedChoice.SAVE && !(yield save ()))) {
            return;
        }
        close_confirmed = true;
        close ();
    }

    private static string extension_of (string path) {
        var dot = path.last_index_of_char ('.');
        return dot >= 0 ? path.substring (dot + 1).down () : "";
    }

    private static bool is_writable_path (string path) {
        return extension_of (path) in WRITABLE;
    }

    /** Saves the workbook. Returns true if its changes are now on disk. */
    public async bool save () {
        if (!has_workbook () || busy_saving || (sheet_view.is_editing && !(yield sheet_view.commit_edit ()))) {
            return false;
        }
        var state = sheet_view.state;
        if (recovered || state.read_only || state.path == null || !is_writable_path (state.path)) {
            return yield save_as ();
        }
        return yield save_to (state.path);
    }

    /** Whether Save would write to the workbook's own file without asking anything. */
    public bool can_save_in_place () {
        var state = sheet_view.state;
        return !recovered && !state.read_only && state.path != null && extension_of (state.path) == "xlsm";
    }

    /** The engine has just written the workbook to its own file. */
    public void note_saved () {
        autosaved_generation = -1;
        notice.reveal_child = false;
        Application.recovery.discard (recovery_id);
        if (sheet_view.state.path != null) {
            remember (sheet_view.state.path);
        }
    }

    public async bool save_as () {
        if (!has_workbook () || busy_saving || (sheet_view.is_editing && !(yield sheet_view.commit_edit ()))) {
            return false;
        }
        var preferred = sheet_view.state.has_macros ? "xlsm" : Application.settings.get_string ("default-format");
        var path = yield choose_file (_("Save As"), suggested_name (preferred), true);
        return path != null && yield save_to (path);
    }

    // Some formats cannot hold everything; make sure that is what was meant.
    private async bool confirm_lossy (string path) {
        var extension = extension_of (path);
        string? heading = null;
        string body = "";
        if (extension == "csv" || extension == "tsv") {
            heading = _("Save only the current sheet as text?");
            body = _("Formatting, formulas, charts and other sheets are not kept. Save a copy as .xlsx to keep everything.");
        } else if (extension != "xlsm" && sheet_view.state.has_macros) {
            heading = _("Save without the macros?");
            body = _("Only a .xlsm file can hold this workbook’s macros.");
        }
        if (heading == null || lossy_confirmed_path == path) {
            return true;
        }
        var dialog = new AlertDialog (heading, body) { icon_name = "dialog-warning" };
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("save", _("Save Anyway"));
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        if ((yield dialog.choose (this)) != "save") {
            return false;
        }
        lossy_confirmed_path = path;
        return true;
    }

    public async bool save_to (string path) {
        if (!(yield confirm_lossy (path))) {
            return false;
        }
        busy_saving = true;
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("path").add_string_value (path).end_object ();
        var result = yield session.execute ("cm.save", Json.to_string (b.get_root (), false));
        busy_saving = false;
        if (!result.ok) {
            yield sheet_view.apply_quietly (result);
            show_save_error (Path.get_basename (path), result.error);
            return false;
        }
        document_name = Path.get_basename (path);
        recovered = false;
        autosaved_generation = -1;
        notice.reveal_child = false;
        Application.recovery.discard (recovery_id);
        remember (path);
        yield sheet_view.apply (result);
        return true;
    }

    private async void print_sheet () {
        if (sheet_view.is_editing && !(yield sheet_view.commit_edit ())) {
            return;
        }
        try {
            yield Printing.print (sheet_view, this, document_name);
        } catch (Error e) {
            toast (_("Couldn’t print “%s”").printf (document_name));
            message ("Print failed: %s", e.message);
        }
    }

    private async void export_pdf () {
        if (sheet_view.is_editing && !(yield sheet_view.commit_edit ())) {
            return;
        }
        var path = yield choose_file (_("Export as PDF"), suggested_name ("pdf"), false);
        if (path != null) {
            yield export_pdf_to (path);
        }
    }

    public async bool export_pdf_to (string path) {
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("path").add_string_value (path).end_object ();
        var result = yield session.execute ("cm.exportPdf", Json.to_string (b.get_root (), false));
        if (!result.ok) {
            toast (_("Couldn’t export “%s”").printf (Path.get_basename (path)));
            message ("Export failed: %s", result.error);
            return false;
        }
        var exported = new Adw.Toast (_("Exported “%s”").printf (Path.get_basename (path))) {
            use_markup = false,
            button_label = _("Show in Files")
        };
        exported.button_clicked.connect (() => show_in_files.begin (path));
        toast_overlay.add_toast (exported);
        return true;
    }

    private async void show_in_files (string path) {
        try {
            yield new Gtk.FileLauncher (File.new_for_path (path)).open_containing_folder (this, null);
        } catch (Error e) {
            toast (_("Couldn’t show “%s” in Files").printf (Path.get_basename (path)));
            message ("Show in Files failed: %s", e.message);
        }
    }

    private string suggested_name (string extension) {
        var name = document_name != "" ? document_name : _("Untitled");
        var dot = name.last_index_of_char ('.');
        return "%s.%s".printf (dot > 0 ? name.substring (0, dot) : name, extension);
    }

    private async string? choose_file (string title, string initial_name, bool spreadsheet) {
        var dialog = new Gtk.FileDialog () { title = title, initial_name = initial_name };
        var filters = new ListStore (typeof (Gtk.FileFilter));
        if (spreadsheet) {
            var names = save_format_names ();
            for (int i = 0; i < SAVE_FORMATS.length; i++) {
                var filter = new Gtk.FileFilter () { name = names[i] };
                filter.add_suffix (SAVE_FORMATS[i]);
                filters.append (filter);
            }
        } else {
            var filter = new Gtk.FileFilter () { name = _("PDF Document (.pdf)") };
            filter.add_suffix ("pdf");
            filters.append (filter);
        }
        dialog.filters = filters;
        if (sheet_view.state.path != null) {
            dialog.initial_folder = File.new_for_path (sheet_view.state.path).get_parent ();
        }
        try {
            var file = yield dialog.save (this, null);
            var path = file.get_path ();
            if (path == null) {
                return null;
            }
            if (spreadsheet && !is_writable_path (path)) {
                path += "." + extension_of (initial_name);
                toast (_("Saving as “%s”").printf (Path.get_basename (path)));
            } else if (!spreadsheet && !path.down ().has_suffix (".pdf")) {
                path += ".pdf";
            }
            return path;
        } catch (Error e) {
            if (!(e is Gtk.DialogError.DISMISSED)) {
                warning ("File dialog: %s", e.message);
            }
            return null;
        }
    }

    private void show_save_error (string name, string detail) {
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (
            _("Couldn’t save “%s”").printf (name),
            _("Your changes are still in the spreadsheet. Try saving under another name or in another folder."),
            "dialog-error", Gtk.ButtonsType.NONE
        ) {
            transient_for = this,
            modal = true
        };
        dialog.show_error_details (detail);
        dialog.add_button (_("Close"), Gtk.ResponseType.CLOSE);
        dialog.add_button (_("Save As…"), Gtk.ResponseType.ACCEPT).add_css_class (Granite.CssClass.SUGGESTED);
        dialog.response.connect ((response) => {
            dialog.destroy ();
            if (response == Gtk.ResponseType.ACCEPT) {
                save_as.begin ();
            }
        });
        dialog.present ();
        message ("Save failed: %s", detail);
    }

    private void show_unreachable_error (string name) {
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (
            _("Couldn’t open “%s”").printf (name),
            _("Dropping this file didn’t give Cellmere permission to read it. Use Open instead."),
            "dialog-error", Gtk.ButtonsType.CLOSE
        ) {
            transient_for = this,
            modal = true
        };
        dialog.response.connect (() => dialog.destroy ());
        dialog.present ();
    }

    private void show_open_error (string name, string detail) {
        if (!has_workbook ()) {
            stack.visible_child_name = "welcome";
        }
        var dialog = new Granite.MessageDialog.with_image_from_icon_name (
            _("Couldn’t open “%s”").printf (name),
            _("The file may be damaged, or in a format Cellmere can’t read."),
            "dialog-error", Gtk.ButtonsType.CLOSE
        ) {
            transient_for = this,
            modal = true
        };
        dialog.show_error_details (detail);
        dialog.response.connect (() => dialog.destroy ());
        dialog.present ();
        message ("Open failed: %s", detail);
    }

    // --- preferences, shortcuts, about ------------------------------------------------------

    private void show_preferences () {
        var names = save_format_names ();
        var format_row = new Gtk.DropDown.from_strings (names);
        var current = Application.settings.get_string ("default-format");
        for (uint i = 0; i < SAVE_FORMATS.length; i++) {
            if (SAVE_FORMATS[i] == current) {
                format_row.selected = i;
            }
        }
        format_row.notify["selected"].connect (() => {
            Application.settings.set_string ("default-format", SAVE_FORMATS[format_row.selected]);
        });
        var form = new Form ();
        form.section (_("Saving"));
        form.row (_("Default file format:"), format_row);
        new Panel (_("Preferences"), form).show_over (this);
    }

    private void show_shortcuts () {
        var grid = new Form ();
        grid.section (_("Spreadsheets"));
        grid.shortcut (_("New Spreadsheet"), "win.new", null);
        grid.shortcut (_("New from Template…"), "win.new-from-template", null);
        grid.shortcut (_("Open…"), "win.open", null);
        grid.shortcut (_("Save"), "win.save", null);
        grid.shortcut (_("Save As…"), "win.save-as", null);
        grid.shortcut (_("Print…"), "win.print", null);
        grid.shortcut (_("Quit"), "app.quit", null);
        grid.section (_("Editing"));
        grid.shortcut (_("Edit Cell"), null, "F2");
        grid.shortcut (_("Fill Selection with Entry"), null, "<Control>Return");
        grid.shortcut (_("Fill Down"), null, "<Control>d");
        grid.shortcut (_("Fill Right"), null, "<Control>r");
        grid.shortcut (_("Undo"), "win.undo", null);
        grid.shortcut (_("Redo"), "win.redo", null);
        grid.shortcut (_("Cut"), null, "<Control>x");
        grid.shortcut (_("Copy"), null, "<Control>c");
        grid.shortcut (_("Paste"), null, "<Control>v");
        grid.shortcut (_("Select All"), null, "<Control>a");
        grid.shortcut (_("Bold"), "win.bold", null);
        grid.shortcut (_("Italic"), "win.italic", null);
        grid.shortcut (_("Underline"), "win.underline", null);
        grid.shortcut (_("Run Macro…"), "win.macros", null);
        grid.section (_("Find and View"));
        grid.shortcut (_("Find…"), "win.find", null);
        grid.shortcut (_("Find and Replace"), "win.replace", null);
        grid.shortcut (_("Go to Cell…"), "win.goto", null);
        grid.shortcut (_("Zoom In"), "win.zoom-in", null);
        grid.shortcut (_("Zoom Out"), "win.zoom-out", null);
        grid.shortcut (_("Reset Zoom"), "win.zoom-reset", null);
        grid.section (_("General"));
        grid.shortcut (_("Preferences"), "win.preferences", null);
        grid.shortcut (_("Keyboard Shortcuts"), "win.shortcuts", null);
        var scroll = new Gtk.ScrolledWindow () {
            child = grid,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            propagate_natural_height = true,
            max_content_height = 520,
            min_content_width = 420
        };
        new Panel (_("Keyboard Shortcuts"), scroll).show_over (this);
    }

    private void show_about () {
        var dialog = new Gtk.AboutDialog () {
            transient_for = this,
            modal = true,
            program_name = _("Cellmere"),
            logo_icon_name = "com.oculusdesktop.cellmere",
            version = VERSION,
            comments = _("Work with spreadsheets. Cellmere is not affiliated with or endorsed by Microsoft."),
            website = "https://oculusdesktop.com/",
            copyright = "© 2026 Oculus Desktop Project",
            license_type = Gtk.License.GPL_3_0,
            authors = { "Oculus Desktop Project" },
            translator_credits = _("translator-credits")
        };
        dialog.add_credit_section (_("Spreadsheet engine"), { "GridCraft https://github.com/storytold/gridcraft" });
        dialog.present ();
    }
}
