/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Data › Remove Duplicates and Subtotal, on the selected cells.
using OculusCraft;

namespace Cellmere.DataDialogs {
    private const string[] SUBTOTAL_FUNCTIONS = { "sum", "count", "average", "max", "min", "product" };

    private string[] column_labels (Engine.Range selection) {
        string[] labels = {};
        for (int c = selection.c0; c <= selection.c1; c++) {
            labels += _("Column %s").printf (Refs.column_name (c));
        }
        return labels;
    }

    /** The first selected block, when it spans more than one column and row. */
    private bool block (SheetView view, out Engine.Range selection) {
        selection = Engine.Range ();
        if (view.state.ranges.length == 0) {
            return false;
        }
        selection = view.state.ranges[0];
        return selection.c1 > selection.c0 && selection.r1 > selection.r0;
    }

    public void remove_duplicates (SheetView view, Gtk.Widget parent) {
        Engine.Range selection;
        var has_block = block (view, out selection);
        var header = new Gtk.CheckButton.with_label (_("My data has headers")) { active = true };
        var form = new Form ();
        Gtk.CheckButton[] boxes = {};
        if (has_block) {
            form.section (_("Columns to compare"));
            foreach (var label in column_labels (selection)) {
                var box = new Gtk.CheckButton.with_label (label) { active = true };
                boxes += box;
                form.option (box);
            }
        }
        form.section (_("Options"));
        form.option (header);

        var dialog = new Panel (_("Remove Duplicates"), form, 0, _("Remove"));
        var first = selection.c0;
        // The checkboxes are gone once the panel closes, so remember what they said.
        var chosen = new bool[boxes.length];
        var with_headers = true;
        for (int i = 0; i < boxes.length; i++) {
            var index = i;
            chosen[index] = true;
            boxes[index].toggled.connect (() => { chosen[index] = boxes[index].active; });
        }
        header.toggled.connect (() => { with_headers = header.active; });
        dialog.applied.connect (() => {
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("header").add_boolean_value (with_headers);
            if (has_block) {
                b.set_member_name ("columns").begin_array ();
                for (int i = 0; i < chosen.length; i++) {
                    if (chosen[i]) {
                        b.add_string_value (Refs.column_name (first + i));
                    }
                }
                b.end_array ();
            }
            b.end_object ();
            view.run.begin ("data.removeDuplicates", Json.to_string (b.get_root (), false));
        });
        dialog.show_over (parent);
    }

    /** Returns false (nothing shown) when the selection isn't a block of cells to summarise. */
    public bool subtotal (SheetView view, Gtk.Widget parent) {
        Engine.Range selection;
        if (!block (view, out selection)) {
            return false;
        }
        var labels = column_labels (selection);
        var columns = new Gtk.StringList (labels);
        var group = new Gtk.DropDown (columns, null);
        var values = new Gtk.DropDown (columns, null) { selected = labels.length > 1 ? 1 : 0 };
        var function = new Gtk.DropDown.from_strings ({ _("Sum"), _("Count"), _("Average"), _("Max"), _("Min"), _("Product") });
        var header = new Gtk.CheckButton.with_label (_("My data has headers")) { active = true };

        var form = new Form ();
        form.section (_("Subtotal"));
        form.row (_("At each change in:"), group);
        form.row (_("Use function:"), function);
        form.row (_("Add subtotal to:"), values);
        form.section (_("Options"));
        form.option (header);

        uint picked_group = 0;
        uint picked_values = values.selected;
        uint picked_function = 0;
        var with_headers = true;
        group.notify["selected"].connect (() => { picked_group = group.selected; });
        values.notify["selected"].connect (() => { picked_values = values.selected; });
        function.notify["selected"].connect (() => { picked_function = function.selected; });
        header.toggled.connect (() => { with_headers = header.active; });

        var first = selection.c0;
        var range = Refs.range (selection.r0, selection.c0, selection.r1, selection.c1);
        var dialog = new Panel (_("Subtotal"), form, 0, _("Add Subtotals"));
        dialog.applied.connect (() => {
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("range").add_string_value (range);
            b.set_member_name ("groupBy").add_string_value (Refs.column_name (first + (int) picked_group));
            b.set_member_name ("function").add_string_value (SUBTOTAL_FUNCTIONS[picked_function]);
            b.set_member_name ("columns").begin_array ().add_string_value (Refs.column_name (first + (int) picked_values)).end_array ();
            b.set_member_name ("header").add_boolean_value (with_headers);
            b.end_object ();
            view.run.begin ("data.subtotal", Json.to_string (b.get_root (), false));
        });
        dialog.show_over (parent);
        return true;
    }
}
