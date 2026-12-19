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

    // Excel's column width unit: digits of the default font (7 px each) beside 5 px of padding; widths
    // under one character count 12 px to the unit.
    private double characters (double pixels) {
        return pixels > 12 ? Math.round ((pixels - 5) / 7 * 100) / 100 : pixels / 12;
    }

    private int column_pixels (double width) {
        return (int) Math.round (width >= 1 ? width * 7 + 5 : width * 12);
    }

    /**
     * Column Width… in characters of the default font, or Row Height… in points, as Excel measures them,
     * for the selected columns or rows.
     */
    public void size (SheetView view, Gtk.Widget parent, bool columns) {
        var title = columns ? _("Column Width") : _("Row Height");
        var pixels = columns ? view.column_width (view.state.col) : view.row_height (view.state.row);
        var current = columns ? characters (pixels) : pixels * 0.75;
        var spin = new Gtk.SpinButton.with_range (0, columns ? 255 : 409, 1) {
            digits = 2,
            width_chars = 6,
            value = current,
            activates_default = true
        };
        var form = new Form ();
        form.row (columns ? _("Width (characters):") : _("Height (points):"), spin);
        var panel = new Panel (title, form, 0, _("Apply"));
        var chosen = spin.value;
        spin.value_changed.connect (() => { chosen = spin.value; });
        var keys = new Gtk.EventControllerKey () { propagation_phase = Gtk.PropagationPhase.CAPTURE };
        keys.key_pressed.connect ((key) => {
            if (key != Gdk.Key.Return && key != Gdk.Key.KP_Enter) {
                return false;
            }
            spin.update ();
            panel.response (Gtk.ResponseType.ACCEPT);
            return true;
        });
        spin.add_controller (keys);
        panel.applied.connect (() => {
            view.grab_focus ();
            var px = columns ? column_pixels (chosen) : (int) Math.round (chosen / 0.75);
            view.run.begin (columns ? "home.columnWidth" : "home.rowHeight",
                            "{\"%s\":%d}".printf (columns ? "width" : "height", px));
        });
        panel.show_over (parent);
        spin.grab_focus ();
    }

    /**
     * Format Cells: the number format (with its code), alignment, borders and cell style of the
     * selection. Only what is changed here is applied.
     */
    public void format_cells (SheetView view, Gtk.Widget parent, bool custom) {
        string[] format_names = { _("Unchanged"), _("General"), _("Number"), _("Currency"), _("Accounting"),
                                  _("Short Date"), _("Long Date"), _("Time"), _("Percentage"), _("Scientific"),
                                  _("Text"), _("Thousands"), _("Date (day month year)") };
        string[] codes = { "", "General", "0.00", "\"$\"#,##0.00",
                           "_(\"$\"* #,##0.00_);_(\"$\"* \\(#,##0.00\\);_(\"$\"* \"-\"??_);_(@_)",
                           "m/d/yyyy", "[$-F800]dddd, mmmm dd, yyyy", "[$-F400]h:mm:ss AM/PM", "0.00%", "0.00E+00",
                           "@", "#,##0", "d mmm yyyy" };
        string[] h_values = { "General", "Left", "Center", "Right", "Fill", "Justify", "CenterAcross" };
        string[] v_values = { "Top", "Center", "Bottom" };
        string[] presets = { "", "none", "all", "outside", "inside", "insideHorizontal", "insideVertical", "top",
                             "bottom", "left", "right", "thickOutside", "doubleBottom" };
        string[] lines = { "thin", "medium", "thick", "dashed", "dotted", "double" };
        string[] style_names = { "", "Normal", "Good", "Bad", "Neutral", "Title", "Heading 1", "Total" };

        unowned Engine.CellStyle? now = view.style_at (view.state.row, view.state.col);
        var was_code = view.state.number_format;
        uint was_h = 0, was_v = 2;
        var was_indent = 0;
        var was_wrap = view.state.wrap;
        if (now != null) {
            string[] h_shown = { "general", "left", "center", "right", "fill", "justify", "across" };
            string[] v_shown = { "top", "center", "bottom" };
            for (int i = 0; i < h_shown.length; i++) {
                if (now.h == h_shown[i]) {
                    was_h = i;
                }
            }
            for (int i = 0; i < v_shown.length; i++) {
                if (now.v == v_shown[i]) {
                    was_v = i;
                }
            }
            was_indent = now.indent;
        }

        var format = new Gtk.DropDown.from_strings (format_names);
        var code = entry (_("Format code"));
        code.text = was_code;
        format.notify["selected"].connect (() => {
            if (format.selected > 0) {
                code.text = codes[format.selected];
            }
        });
        var horizontal = new Gtk.DropDown.from_strings ({ _("General"), _("Left"), _("Centre"), _("Right"), _("Fill"),
                                                          _("Justify"), _("Centre across selection") }) {
            selected = was_h
        };
        var vertical = new Gtk.DropDown.from_strings ({ _("Top"), _("Middle"), _("Bottom") }) { selected = was_v };
        var indent = new Gtk.SpinButton.with_range (0, 15, 1) { value = was_indent, activates_default = true };
        var wrap = new Gtk.CheckButton.with_label (_("Wrap text")) { active = was_wrap };
        var border = new Gtk.DropDown.from_strings ({ _("Unchanged"), _("No border"), _("All"), _("Outside"),
                                                      _("Inside"), _("Inside horizontal"), _("Inside vertical"),
                                                      _("Top"), _("Bottom"), _("Left"), _("Right"), _("Thick outside"),
                                                      _("Double bottom") });
        var line = new Gtk.DropDown.from_strings ({ _("Thin"), _("Medium"), _("Thick"), _("Dashed"), _("Dotted"),
                                                    _("Double") });
        string[] inks = { "#000000", "#808080", "#ffffff", "#c6262e", "#f37329", "#f9c440", "#68b723", "#3689e6", "#7a36b1" };
        var colour = new Gtk.DropDown.from_strings ({ _("Black"), _("Grey"), _("White"), _("Red"), _("Orange"),
                                                      _("Yellow"), _("Green"), _("Blue"), _("Purple") });
        var named = new Gtk.DropDown.from_strings ({ _("Unchanged"), _("Normal"), _("Good"), _("Bad"), _("Neutral"),
                                                     _("Title"), _("Heading 1"), _("Total") });
        var form = new Form ();
        form.section (_("Number"));
        form.row (_("Category:"), format);
        form.row (_("Format code:"), code);
        form.section (_("Alignment"));
        form.row (_("Horizontal:"), horizontal);
        form.row (_("Vertical:"), vertical);
        form.row (_("Indent:"), indent);
        form.option (wrap);
        form.section (_("Border"));
        form.row (_("Where:"), border);
        form.row (_("Line:"), line);
        form.row (_("Colour:"), colour);
        form.section (_("Style"));
        form.row (_("Cell style:"), named);

        // The form is gone by the time the panel reports, so it is read as it changes.
        var typed = was_code;
        uint h = was_h, v = was_v, where = 0, thickness = 0, style = 0, ink = 0;
        var indented = was_indent;
        var wrapped = was_wrap;
        code.changed.connect (() => { typed = code.text; });
        horizontal.notify["selected"].connect (() => { h = horizontal.selected; });
        vertical.notify["selected"].connect (() => { v = vertical.selected; });
        indent.value_changed.connect (() => { indented = (int) indent.value; });
        wrap.toggled.connect (() => { wrapped = wrap.active; });
        border.notify["selected"].connect (() => { where = border.selected; });
        line.notify["selected"].connect (() => { thickness = line.selected; });
        colour.notify["selected"].connect (() => { ink = colour.selected; });
        named.notify["selected"].connect (() => { style = named.selected; });

        var panel = new Panel (_("Format Cells"), form, 420, _("Apply"));
        panel.applied.connect (() => {
            view.grab_focus ();
            if (style > 0) {
                view.run.begin ("home.cellStyle", "{\"name\":\"%s\"}".printf (style_names[style]));
            }
            if (typed != was_code && typed != "") {
                var b = new Json.Builder ();
                b.begin_object ().set_member_name ("code").add_string_value (typed).end_object ();
                view.run.begin ("home.numberFormat", json (b));
            }
            string[] align = {};
            if (h != was_h) {
                align += "\"h\":\"%s\"".printf (h_values[h]);
            }
            if (v != was_v) {
                align += "\"v\":\"%s\"".printf (v_values[v]);
            }
            if (indented != was_indent) {
                align += "\"indent\":%d".printf (indented);
                // Excel indents from the left unless the cell says otherwise.
                if (indented > 0 && h == 0) {
                    align += "\"h\":\"Left\"";
                }
            }
            if (wrapped != was_wrap) {
                align += "\"wrap\":%s".printf (wrapped.to_string ());
            }
            if (align.length > 0) {
                var nulled = align;
                nulled += null;
                view.run.begin ("home.formatCells", "{\"style\":{\"align\":{%s}}}".printf (string.joinv (",", nulled)));
            }
            if (where > 0) {
                view.run.begin ("home.borders", "{\"preset\":\"%s\",\"style\":\"%s\",\"color\":\"%s\"}".printf (
                    presets[where], lines[thickness], inks[ink]));
            }
        });
        panel.show_over (parent);
        if (custom) {
            code.grab_focus ();
        }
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
