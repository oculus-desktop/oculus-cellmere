/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Small forms for the engine's row and column sizes, AutoFilter conditions, data validation and
// conditional formatting. Each only builds the parameters of one command, run on the selection.
using OculusCraft;

namespace Cellmere.CellDialogs {
    private string json (Json.Builder b) {
        return Json.to_string (b.get_root (), false);
    }

    private Gtk.Entry entry (string label) {
        var field = new Gtk.Entry () { hexpand = true, activates_default = true };
        field.update_property (Gtk.AccessibleProperty.LABEL, label, -1);
        return field;
    }

    /** Column Width… or Row Height…, in pixels at 100 %, for the selected columns or rows. */
    public void size (SheetView view, Gtk.Widget parent, bool columns) {
        var title = columns ? _("Column Width") : _("Row Height");
        var spin = new Gtk.SpinButton.with_range (1, columns ? 1800 : 500, 1) {
            value = columns ? view.column_width (view.state.col) : view.row_height (view.state.row),
            activates_default = true
        };
        var form = new Form ();
        form.row (columns ? _("Width:") : _("Height:"), spin);
        var panel = new Panel (title, form, 0, _("Apply"));
        var chosen = spin.value;
        spin.value_changed.connect (() => { chosen = spin.value; });
        // Enter in the field applies, also before the spin button has read what was typed.
        spin.activate.connect (() => {
            spin.update ();
            panel.response (Gtk.ResponseType.ACCEPT);
        });
        panel.applied.connect (() => {
            view.grab_focus ();
            view.run.begin (columns ? "home.columnWidth" : "home.rowHeight",
                            "{\"%s\":%d}".printf (columns ? "width" : "height", (int) chosen));
        });
        panel.show_over (parent);
        spin.grab_focus ();
    }

    /** Filter the active cell's column by a condition; an AutoFilter is added if there is none. */
    public void filter_by (SheetView view, Gtk.Widget parent) {
        string[] names = { _("Equals"), _("Does not equal"), _("Is greater than"), _("Is less than"),
                           _("Is at least"), _("Is at most"), _("Contains"), _("Begins with"), _("Ends with") };
        string[] operators = { "=", "<>", ">", "<", ">=", "<=", "=", "=", "=" };
        var condition = new Gtk.DropDown.from_strings (names);
        var value = entry (_("Value"));
        var column = Refs.column_name (view.state.col);
        var form = new Form ();
        form.row (_("Condition:"), condition);
        form.row (_("Value:"), value);
        uint picked = 0;
        var typed = "";
        condition.notify["selected"].connect (() => { picked = condition.selected; });
        value.changed.connect (() => { typed = value.text; });
        var panel = new Panel (_("Filter Column %s").printf (column), form, 0, _("Filter"));
        panel.applied.connect (() => {
            var text = typed;
            if (picked == 6) {
                text = "*%s*".printf (typed);
            } else if (picked == 7) {
                text = "%s*".printf (typed);
            } else if (picked == 8) {
                text = "*%s".printf (typed);
            }
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("column").add_string_value (column);
            b.set_member_name ("custom").begin_object ();
            b.set_member_name ("op").add_string_value (operators[picked]);
            b.set_member_name ("value").add_string_value (text);
            b.end_object ().end_object ();
            view.grab_focus ();
            view.run.begin ("data.filterBy", json (b));
        });
        panel.show_over (parent);
        value.grab_focus ();
    }

    /** Data › Data Validation, for the selected cells. */
    public void validation (SheetView view, Gtk.Widget parent) {
        string[] kinds = { "whole", "decimal", "list", "date", "time", "textLength", "custom" };
        string[] operators = { "between", "notBetween", "equal", "notEqual", "greater", "less",
                               "greaterOrEqual", "lessOrEqual" };
        string[] styles = { "stop", "warning", "information" };
        var kind = new Gtk.DropDown.from_strings ({ _("Whole number"), _("Decimal"), _("List"), _("Date"), _("Time"),
                                                    _("Text length"), _("Custom formula") });
        var condition = new Gtk.DropDown.from_strings ({ _("Between"), _("Not between"), _("Equal to"),
                                                         _("Not equal to"), _("Greater than"), _("Less than"),
                                                         _("At least"), _("At most") });
        var first = entry (_("Minimum, value, list or formula"));
        var second = entry (_("Maximum"));
        var style = new Gtk.DropDown.from_strings ({ _("Stop"), _("Warning"), _("Information") });
        var message = entry (_("Error message"));
        var form = new Form ();
        form.section (_("Allow"));
        form.row (_("Values:"), kind);
        form.row (_("Condition:"), condition);
        form.row (_("Value or minimum:"), first);
        form.row (_("Maximum:"), second);
        form.section (_("When the value is not allowed"));
        form.row (_("Response:"), style);
        form.row (_("Message:"), message);

        uint picked_kind = 0, picked_condition = 0, picked_style = 0;
        string a = "", z = "", said = "";
        kind.notify["selected"].connect (() => {
            picked_kind = kind.selected;
            // A list is typed as "a,b,c" or a range; it and a formula have no condition.
            var compares = picked_kind != 2 && picked_kind != 6;
            condition.sensitive = compares;
            second.sensitive = compares && picked_condition < 2;
        });
        condition.notify["selected"].connect (() => {
            picked_condition = condition.selected;
            second.sensitive = condition.sensitive && picked_condition < 2;
        });
        style.notify["selected"].connect (() => { picked_style = style.selected; });
        first.changed.connect (() => { a = first.text; });
        second.changed.connect (() => { z = second.text; });
        message.changed.connect (() => { said = message.text; });

        var panel = new Panel (_("Data Validation"), form, 0, _("Apply"));
        panel.applied.connect (() => {
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("type").add_string_value (kinds[picked_kind]);
            b.set_member_name ("operator").add_string_value (operators[picked_condition]);
            b.set_member_name ("formula1").add_string_value (a.strip ());
            if (z.strip () != "") {
                b.set_member_name ("formula2").add_string_value (z.strip ());
            }
            b.set_member_name ("errorStyle").add_string_value (styles[picked_style]);
            b.set_member_name ("errorMessage").add_string_value (said);
            b.end_object ();
            view.grab_focus ();
            view.run.begin ("data.validation", json (b));
        });
        panel.show_over (parent);
    }

    /** Conditional formatting that needs a value: `kind` is greater, less, between, equal, text or duplicate. */
    public void highlight (SheetView view, Gtk.Widget parent, string kind) {
        string[] presets = { "lightRedFillDarkRedText", "yellowFill", "greenFill", "redText", "redBorder" };
        var preset = new Gtk.DropDown.from_strings ({ _("Red fill"), _("Yellow fill"), _("Green fill"), _("Red text"),
                                                      _("Red border") });
        var value = entry (kind == "between" ? _("Minimum") : _("Value"));
        var other = entry (_("Maximum"));
        var form = new Form ();
        if (kind != "duplicate") {
            form.row (kind == "between" ? _("From:") : kind == "text" ? _("Text:") : _("Value:"), value);
        }
        if (kind == "between") {
            form.row (_("To:"), other);
        }
        form.row (_("Format:"), preset);
        uint picked = 0;
        string a = "", z = "";
        preset.notify["selected"].connect (() => { picked = preset.selected; });
        value.changed.connect (() => { a = value.text; });
        other.changed.connect (() => { z = other.text; });
        string title;
        switch (kind) {
            case "greater": title = _("Highlight Greater Than"); break;
            case "less": title = _("Highlight Less Than"); break;
            case "between": title = _("Highlight Between"); break;
            case "equal": title = _("Highlight Equal To"); break;
            case "text": title = _("Highlight Text Containing"); break;
            default: title = _("Highlight Duplicates"); break;
        }
        var panel = new Panel (title, form, 0, _("Apply"));
        panel.applied.connect (() => {
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("rule").begin_object ();
            b.set_member_name ("type").add_string_value (
                kind == "text" ? "containsText" : kind == "duplicate" ? "duplicate" : "cellIs");
            if (kind == "text") {
                b.set_member_name ("text").add_string_value (a);
            } else if (kind != "duplicate") {
                b.set_member_name ("operator").add_string_value (kind);
                b.set_member_name ("value").add_string_value (a);
                if (kind == "between") {
                    b.set_member_name ("value2").add_string_value (z);
                }
            }
            b.set_member_name ("preset").add_string_value (presets[picked]);
            b.end_object ().end_object ();
            view.grab_focus ();
            view.run.begin ("home.conditionalFormat", json (b));
        });
        panel.show_over (parent);
        if (kind != "duplicate") {
            value.grab_focus ();
        }
    }
}
