/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

using OculusCraft;

// Everything about macros the user sees: the question whether to enable them, the Stop button while
// one runs, its message boxes and errors. The engine runs a macro one short slice per call, so the
// window stays usable and Stop always gets through.
public class Cellmere.MacroBar : Gtk.Box {
    /** True while a macro has been running long enough to lock the window's controls. */
    public bool busy { get; private set; }

    private SheetView view;
    private Gtk.Revealer revealer = new Gtk.Revealer ();
    private Gtk.Label text = new Gtk.Label ("") { xalign = 0, wrap = true, hexpand = true };
    private Gtk.Image icon = new Gtk.Image.from_icon_name ("dialog-warning-symbolic");
    private Gtk.Spinner spinner = new Gtk.Spinner ();
    private Gtk.Button enable_button;
    private Gtk.Button stop_button;
    private Gtk.Button dismiss_button;
    private bool dismissed = false;
    private bool driving = false;
    private uint busy_source = 0;
    private int questions = 0;

    public MacroBar (SheetView view) {
        Object (orientation: Gtk.Orientation.VERTICAL);
        this.view = view;

        enable_button = new Gtk.Button.with_label (_("Enable Macros"));
        enable_button.clicked.connect (() => enable.begin ());
        stop_button = new Gtk.Button.with_label (_("Stop Macro"));
        stop_button.add_css_class ("destructive-action");
        stop_button.clicked.connect (() => stop.begin ());
        dismiss_button = new Gtk.Button.from_icon_name ("window-close-symbolic") {
            css_classes = { "flat" }, tooltip_text = _("Dismiss")
        };
        dismiss_button.update_property (Gtk.AccessibleProperty.LABEL, _("Dismiss"), -1);
        dismiss_button.clicked.connect (() => {
            dismissed = true;
            sync ();
        });

        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
            margin_start = 12, margin_end = 6, margin_top = 6, margin_bottom = 6
        };
        box.append (icon);
        box.append (spinner);
        box.append (text);
        box.append (enable_button);
        box.append (stop_button);
        box.append (dismiss_button);
        revealer.child = box;
        append (revealer);
        view.state_changed.connect (sync);
        view.macro_pressed.connect ((id) => press.begin (id));
    }

    /** Forgets what was said about the previous workbook. */
    public void reset () {
        dismissed = false;
        sync ();
    }

    private void sync () {
        var state = view.state;
        var running = state.is_open && state.macro_running;
        var asking = state.is_open && state.has_macros && !state.macros_enabled && !dismissed;
        if (running && !driving) {
            drive.begin ();
        }
        // A handler that runs on every edit finishes at once and should not flash the window.
        if (running && !busy && busy_source == 0) {
            busy_source = Timeout.add (300, () => {
                busy_source = 0;
                busy = true;
                sync ();
                return Source.REMOVE;
            });
        } else if (!running) {
            if (busy_source != 0) {
                Source.remove (busy_source);
                busy_source = 0;
            }
            busy = false;
        }
        text.label = busy ? _("A macro is running…")
                          : _("This workbook contains macros. Enable them only if you trust where the file came from.");
        icon.visible = !busy;
        spinner.visible = busy;
        spinner.spinning = busy;
        stop_button.visible = busy;
        enable_button.visible = !busy && asking;
        dismiss_button.visible = !busy;
        revealer.reveal_child = busy || asking;
    }

    private async void enable () {
        var b = new Json.Builder ();
        // What Application.UserName answers, as in Excel.
        b.begin_object ().set_member_name ("userName").add_string_value (Environment.get_real_name ()).end_object ();
        yield view.run ("cm.macros.enable", Json.to_string (b.get_root (), false));
    }

    public async void stop () {
        yield view.run ("cm.macros.stop");
    }

    // Running a macro is itself the moment to ask, if macros are not enabled yet.
    private async bool ensure_enabled () {
        if (!view.state.macros_enabled) {
            var dialog = new AlertDialog (_("Enable macros in this workbook?"),
                _("Macros are programs. Enable them only if you trust where the file came from.")) {
                icon_name = "dialog-warning"
            };
            dialog.add_response ("cancel", _("Cancel"));
            dialog.add_response ("enable", _("Enable Macros"));
            dialog.default_response = "cancel";
            dialog.close_response = "cancel";
            if ((yield dialog.choose (this)) != "enable") {
                return false;
            }
            yield enable ();
        }
        // The workbook's own opening macro goes first.
        while (view.state.macro_running) {
            Timeout.add (50, () => {
                ensure_enabled.callback ();
                return Source.REMOVE;
            });
            yield;
        }
        return view.state.macros_enabled;
    }

    private async bool commit () {
        return !view.is_editing || yield view.commit_edit ();
    }

    /** Runs one public Sub by name. */
    public async void run_macro (string name) {
        if (!(yield commit ()) || !(yield ensure_enabled ())) {
            return;
        }
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("entry").add_string_value (name).end_object ();
        report (yield view.run ("cm.macros.run", Json.to_string (b.get_root (), false)));
    }

    private async void press (uint32 id) {
        if (!view.state.has_macros || !(yield commit ()) || !(yield ensure_enabled ())) {
            return;
        }
        report (yield view.run ("cm.macros.press", "{\"id\":%u}".printf (id)));
    }

    /** The list of macros to run, as a dialog over `parent`. */
    public async void choose (Gtk.Widget parent) {
        var result = yield view.run ("cm.macros.list");
        if (!result.ok || result.value == null) {
            return;
        }
        var list = new Gtk.ListBox () { selection_mode = Gtk.SelectionMode.BROWSE };
        list.update_property (Gtk.AccessibleProperty.LABEL, _("Macros"), -1);
        string[] names = {};
        result.value.get_object ().get_array_member ("macros").foreach_element ((a, i, element) => {
            names += element.get_string ();
        });
        foreach (var name in names) {
            list.append (new Gtk.Label (name) { xalign = 0, margin_start = 6, margin_end = 6, margin_top = 6, margin_bottom = 6 });
        }
        list.set_placeholder (new Gtk.Label (_("No macros to run")) { margin_top = 24, margin_bottom = 24 });
        var scroll = new Gtk.ScrolledWindow () {
            child = list, has_frame = true, hscrollbar_policy = Gtk.PolicyType.NEVER,
            propagate_natural_height = true, min_content_height = 120, max_content_height = 360
        };
        var panel = new Panel (_("Run Macro"), scroll, 360, names.length > 0 ? _("Run") : null);
        panel.applied.connect (() => {
            var row = list.get_selected_row ();
            if (row != null) {
                run_macro.begin (names[row.get_index ()]);
            }
        });
        list.row_activated.connect (() => panel.response (Gtk.ResponseType.ACCEPT));
        if (names.length > 0) {
            list.select_row (list.get_row_at_index (0));
        }
        panel.show_over (parent);
    }

    private async void drive () {
        driving = true;
        questions = 0;
        int64 drawn = get_monotonic_time ();
        while (true) {
            var result = yield view.session.execute ("cm.macros.tick");
            if (!result.ok || result.value == null) {
                yield view.apply (result);
                break;
            }
            var reply = result.value.get_object ();
            var status = reply.get_string_member ("status");
            if (status == "running") {
                // Show the sheet as it changes, a few times a second.
                if (get_monotonic_time () - drawn > 250000) {
                    yield view.apply (result);
                    drawn = get_monotonic_time ();
                }
                continue;
            }
            yield view.apply (result);
            if (status == "message") {
                yield ask (reply.get_object_member ("message"));
                continue;
            }
            report (result);
            break;
        }
        driving = false;
    }

    private void report (Engine.Session.Result result) {
        if (!result.ok || result.value == null || result.value.get_node_type () != Json.NodeType.OBJECT) {
            return;
        }
        var reply = result.value.get_object ();
        if (reply.get_string_member_with_default ("status", "") != "failed") {
            return;
        }
        var detail = reply.get_string_member ("error");
        if (reply.has_member ("where") && !reply.get_null_member ("where")) {
            var place = reply.get_object_member ("where");
            detail += "\n\n" + _("In %s, line %d.").printf (place.get_string_member ("module"),
                                                            (int) place.get_int_member ("line"));
        }
        detail += "\n\n" + _("Use Undo to reverse any changes it made.");
        var dialog = new AlertDialog (_("The macro stopped with an error"), detail) { icon_name = "dialog-error" };
        dialog.add_response ("close", _("Close"));
        dialog.close_response = "close";
        dialog.present (this);
    }

    // VBA's MsgBox and InputBox. `buttons` is MsgBox's number: set, icon and default button.
    private async void ask (Json.Object question) {
        if (question.get_string_member ("kind") == "save") {
            yield ask_save (question.get_int_member ("token"));
            return;
        }
        var input = question.get_string_member ("kind") == "input";
        var buttons = (int) question.get_int_member ("buttons");
        var title = question.get_string_member_with_default ("title", "");
        var dialog = new AlertDialog (title != "" ? title : _("Macro"), question.get_string_member_with_default ("prompt", ""));
        switch (buttons & 0xf0) {
            case 0x10: dialog.icon_name = "dialog-error"; break;
            case 0x20: dialog.icon_name = "dialog-question"; break;
            case 0x30: dialog.icon_name = "dialog-warning"; break;
            default: dialog.icon_name = "dialog-information"; break;
        }

        // The ids are the numbers MsgBox returns.
        string[] ids;
        switch (input ? 1 : buttons & 0x0f) {
            case 1: ids = { "2", "1" }; break;
            case 2: ids = { "3", "4", "5" }; break;
            case 3: ids = { "2", "7", "6" }; break;
            case 4: ids = { "7", "6" }; break;
            case 5: ids = { "2", "4" }; break;
            default: ids = { "1" }; break;
        }
        // A macro that keeps asking must still be stoppable.
        if (++questions > 1) {
            dialog.add_response ("stop", _("Stop Macro"));
        }
        foreach (var id in ids) {
            dialog.add_response (id, button_label (id));
        }
        // VBA lists the affirmative button first; elementary puts it last, so count from the end.
        var wanted = ((buttons >> 8) & 3);
        var vba_order = ids.length == 3 && ids[0] == "3" ? ids : reversed (ids);
        dialog.default_response = input ? "1" : vba_order[int.min (wanted, vba_order.length - 1)];
        dialog.set_response_appearance (dialog.default_response, Appearance.SUGGESTED);
        dialog.close_response = ids[0];

        Gtk.Entry? entry = null;
        if (input) {
            entry = new Gtk.Entry () { text = question.get_string_member_with_default ("default", ""), activates_default = true };
            entry.update_property (Gtk.AccessibleProperty.LABEL, question.get_string_member_with_default ("prompt", ""), -1);
            dialog.extra_child = entry;
        }

        var answer = yield dialog.choose (this);
        if (answer == "stop") {
            yield view.session.execute ("cm.macros.stop");
            return;
        }
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("token").add_int_value (question.get_int_member ("token"));
        if (input) {
            b.set_member_name ("text");
            if (answer == "1") {
                b.add_string_value (entry.text);
            } else {
                b.add_null_value ();
            }
        } else {
            b.set_member_name ("button").add_int_value (int.parse (answer));
        }
        b.end_object ();
        yield view.session.execute ("cm.macros.answer", Json.to_string (b.get_root (), false));
    }

    // ThisWorkbook.Save: macros have no file access, so the user decides and Cellmere saves.
    private async void ask_save (int64 token) {
        var window = (MainWindow) get_root ();
        var possible = window.can_save_in_place ();
        var dialog = new AlertDialog (
            possible ? _("Let the macro save this spreadsheet?") : _("The macro can’t save this spreadsheet"),
            possible ? _("It will replace the saved file with what you see now.")
                     : _("Save it yourself after the macro finishes.")) {
            icon_name = possible ? "dialog-question" : "dialog-information"
        };
        if (++questions > 1) {
            dialog.add_response ("stop", _("Stop Macro"));
        }
        if (possible) {
            dialog.add_response ("7", _("Don’t Save"));
            dialog.add_response ("6", _("Save"));
            dialog.set_response_appearance ("6", Appearance.SUGGESTED);
        } else {
            dialog.add_response ("7", _("Continue"));
        }
        dialog.default_response = "7";
        dialog.close_response = "7";

        var answer = yield dialog.choose (this);
        if (answer == "stop") {
            yield view.session.execute ("cm.macros.stop");
            return;
        }
        var result = yield send_button (token, int.parse (answer));
        if (answer != "6") {
            return;
        }
        if (result.ok) {
            window.note_saved ();
            return;
        }
        var failed = new AlertDialog (_("Couldn’t save the spreadsheet"), result.error) { icon_name = "dialog-error" };
        failed.add_response ("close", _("Close"));
        failed.close_response = "close";
        yield failed.choose (this);
        yield send_button (token, 7);
    }

    private async Engine.Session.Result send_button (int64 token, int button) {
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("token").add_int_value (token);
        b.set_member_name ("button").add_int_value (button).end_object ();
        return yield view.session.execute ("cm.macros.answer", Json.to_string (b.get_root (), false));
    }

    private static string[] reversed (string[] ids) {
        string[] result = {};
        for (int i = ids.length - 1; i >= 0; i--) {
            result += ids[i];
        }
        return result;
    }

    private static string button_label (string id) {
        switch (id) {
            case "2": return _("Cancel");
            case "3": return _("Abort");
            case "4": return _("Retry");
            case "5": return _("Ignore");
            case "6": return _("Yes");
            case "7": return _("No");
            default: return _("OK");
        }
    }
}
