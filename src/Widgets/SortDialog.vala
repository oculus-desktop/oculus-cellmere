/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Custom Sort: up to three levels, each a column and a direction. The engine asks for it (a `dialog` request
// named "sort") when data.sort comes without keys, with the range, the header guess and the sheet.
using OculusCraft;

namespace Cellmere.SortDialog {
    private const int LEVELS = 3;

    /** The column index (A = 0) of the first cell of an A1 range such as `Sheet 1!B2:D40` or `$B$2:$D$40`. */
    private int first_column (string range) {
        var text = range;
        var bang = text.last_index_of_char ('!');
        if (bang >= 0) {
            text = text.substring (bang + 1);
        }
        int col = 0;
        for (int i = 0; i < text.length; i++) {
            var c = text[i];
            if (c == '$') {
                continue;
            }
            if (!c.isalpha ()) {
                break;
            }
            col = col * 26 + (c.toupper () - 'A' + 1);
        }
        return col - 1;
    }

    /** The row index of the first cell of an A1 range. */
    private int first_row (string range) {
        var text = range.substring (range.last_index_of_char ('!') + 1);
        var row = 0;
        for (int i = 0; i < text.length && text[i] != ':'; i++) {
            if (text[i].isdigit ()) {
                row = row * 10 + (text[i] - '0');
            }
        }
        return int.max (row - 1, 0);
    }

    /** The number of columns in an A1 range. */
    private int column_count (string range) {
        var colon = range.index_of_char (':');
        if (colon < 0) {
            return 1;
        }
        var last = first_column (range.substring (colon + 1));
        return int.max (1, last - first_column (range) + 1);
    }

    public void show (SheetView view, Gtk.Widget parent, Json.Object request) {
        var range = request.get_string_member_with_default ("range", "");
        var sheet = request.get_string_member_with_default ("sheet", "");
        var start = first_column (range);
        var count = int.min (column_count (range), 200);
        if (range == "" || start < 0) {
            return;
        }

        var columns = new Gtk.StringList (null);
        var optional = new Gtk.StringList (null);
        var header = new Gtk.CheckButton.with_label (_("My list has headers")) {
            active = request.get_boolean_member_with_default ("header", false)
        };
        var top = first_row (range);
        // A column is named by its heading when the list has one.
        string[] plain = {};
        string[] headed = {};
        for (int i = 0; i < count; i++) {
            var letter = _("Column %s").printf (Refs.column_name (start + i));
            var title = view.shown_text (top, start + i);
            plain += letter;
            headed += title != "" ? title : letter;
        }
        columns.splice (0, 0, header.active ? headed : plain);
        optional.append (_("(none)"));
        optional.splice (1, 0, header.active ? headed : plain);
        var match_case = new Gtk.CheckButton.with_label (_("Match case"));

        var keys = new Gtk.DropDown[LEVELS];
        var orders = new Gtk.DropDown[LEVELS];
        var form = new Form ();
        form.section (_("Sort"));
        for (int i = 0; i < LEVELS; i++) {
            keys[i] = new Gtk.DropDown (i == 0 ? (ListModel) columns : (ListModel) optional, null);
            orders[i] = new Gtk.DropDown.from_strings ({ _("A to Z"), _("Z to A") });
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            box.append (keys[i]);
            box.append (orders[i]);
            form.row (i == 0 ? _("Sort by:") : _("Then by:"), box);
            keys[i].update_property (Gtk.AccessibleProperty.LABEL, i == 0 ? _("Sort by column") : _("Then by column"), -1);
            orders[i].update_property (Gtk.AccessibleProperty.LABEL, i == 0 ? _("Sort order") : _("Then by order"), -1);
        }
        header.toggled.connect (() => {
            uint[] picked = {};
            foreach (var key in keys) {
                picked += key.selected;
            }
            var names = header.active ? headed : plain;
            columns.splice (0, count, names);
            optional.splice (1, count, names);
            for (int i = 0; i < LEVELS; i++) {
                keys[i].selected = picked[i];
            }
        });
        form.section (_("Options"));
        form.option (header);
        form.option (match_case);

        var dialog = new Panel (_("Custom Sort"), form, 0, _("Sort"));
        dialog.applied.connect (() => {
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("range").add_string_value (range);
            if (sheet != "") {
                b.set_member_name ("sheet").add_string_value (sheet);
            }
            b.set_member_name ("header").add_boolean_value (header.active);
            b.set_member_name ("matchCase").add_boolean_value (match_case.active);
            b.set_member_name ("keys").begin_array ();
            for (int i = 0; i < LEVELS; i++) {
                // Level 1 lists the columns; the later levels have "(none)" first, which skips them.
                var picked = (int) keys[i].selected - (i == 0 ? 0 : 1);
                if (picked < 0) {
                    continue;
                }
                b.begin_object ();
                b.set_member_name ("column").add_string_value (Refs.column_name (start + picked));
                b.set_member_name ("order").add_string_value (orders[i].selected == 1 ? "desc" : "asc");
                b.end_object ();
            }
            b.end_array ().end_object ();
            view.run.begin ("data.sort", Json.to_string (b.get_root (), false));
        });
        dialog.show_over (parent);
    }
}
