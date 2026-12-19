/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Data › Remove Duplicates and Subtotal, on the selected cells.
using OculusCraft;

namespace Cellmere.DataDialogs {
    private const string[] SUBTOTAL_FUNCTIONS = { "sum", "count", "average", "max", "min", "product" };

    // The headings of the list's first row, or the column letter where there is none.
    private string[] column_labels (SheetView view, Engine.Range selection) {
        string[] labels = {};
        for (int c = selection.c0; c <= selection.c1; c++) {
            var title = view.shown_text (selection.r0, c);
            labels += title != "" ? title : _("Column %s").printf (Refs.column_name (c));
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
            foreach (var label in column_labels (view, selection)) {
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
        var labels = column_labels (view, selection);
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
            add_subtotals.begin (view, Json.to_string (b.get_root (), false), first + (int) picked_group, selection);
        });
        dialog.show_over (parent);
        return true;
    }

    // The new labels ("East Total") are longer than the group names: widen their column to fit them.
    private async void add_subtotals (SheetView view, string params_json, int column, Engine.Range list) {
        var result = yield view.run ("data.subtotal", params_json);
        if (result.ok) {
            // At most one label row for each row of the list, and the grand total.
            yield view.widen_to_fit (column, list.r0, list.r1 + (list.r1 - list.r0) + 2);
        }
    }

    private Gtk.Entry range_entry (string text, string label) {
        var entry = new Gtk.Entry () { text = text, hexpand = true, activates_default = true };
        entry.update_property (Gtk.AccessibleProperty.LABEL, label, -1);
        return entry;
    }

    /** Data › Advanced Filter: filter the list in place, or copy the matches (optionally without duplicates). */
    public async void advanced_filter (SheetView view, Gtk.Widget parent) {
        Engine.Range selection = Engine.Range ();
        var has_selection = view.state.ranges.length > 0;
        if (has_selection) {
            selection = view.state.ranges[0];
        }
        var list = range_entry (has_selection && (selection.r1 > selection.r0 || selection.c1 > selection.c0)
                                ? Refs.range (selection.r0, selection.c0, selection.r1, selection.c1) : "",
                                _("List range"));
        if (list.text == "") {
            var around = yield view.run ("cm.region");
            if (around.ok && around.value != null && around.value.get_node_type () == Json.NodeType.VALUE) {
                list.text = around.value.get_string ();
            }
        }
        var criteria = range_entry ("", _("Criteria range"));
        var copy_to = range_entry ("", _("Copy to"));
        var unique = new Gtk.CheckButton.with_label (_("Unique records only"));
        var form = new Form ();
        form.section (_("Advanced Filter"));
        form.row (_("List range:"), list);
        form.row (_("Criteria range:"), criteria);
        form.row (_("Copy to:"), copy_to);
        form.section (_("Options"));
        form.option (unique);

        var typed_list = list.text;
        var typed_criteria = "";
        var typed_copy = "";
        var only_unique = false;
        list.changed.connect (() => { typed_list = list.text; });
        criteria.changed.connect (() => { typed_criteria = criteria.text; });
        copy_to.changed.connect (() => { typed_copy = copy_to.text; });
        unique.toggled.connect (() => { only_unique = unique.active; });
        var dialog = new Panel (_("Advanced Filter"), form, 0, _("Filter"));
        dialog.applied.connect (() => {
            var b = new Json.Builder ();
            b.begin_object ();
            if (typed_list.strip () != "") {
                b.set_member_name ("range").add_string_value (typed_list.strip ());
            }
            if (typed_criteria.strip () != "") {
                b.set_member_name ("criteria").add_string_value (typed_criteria.strip ());
            }
            if (typed_copy.strip () != "") {
                b.set_member_name ("copyTo").add_string_value (typed_copy.strip ());
            }
            b.set_member_name ("unique").add_boolean_value (only_unique);
            b.end_object ();
            view.grab_focus ();
            view.run.begin ("data.advancedFilter", Json.to_string (b.get_root (), false));
        });
        dialog.show_over (parent);
    }

    /** Select Data for a chart: the range its series read, as `Sheet1!A1:D7` or just `A1:D7` on this sheet. */
    public async void select_chart_data (SheetView view, Gtk.Widget parent, uint32 chart) {
        var range = range_entry ("", _("Chart data range"));
        var info = yield view.run ("cm.chartInfo", "{\"id\":%u}".printf (chart));
        if (info.ok && info.value != null && !info.value.get_object ().get_null_member ("range")) {
            range.text = info.value.get_object ().get_string_member ("range");
        }
        var by_rows = new Gtk.CheckButton.with_label (_("Series in rows"));
        var form = new Form ();
        form.section (_("Chart Data"));
        form.row (_("Data range:"), range);
        form.option (by_rows);
        var typed = range.text;
        var rows = false;
        range.changed.connect (() => { typed = range.text; });
        by_rows.toggled.connect (() => { rows = by_rows.active; });
        var sheet = view.state.sheet;
        var sheet_name = sheet >= 0 && sheet < view.state.tabs.length ? view.state.tabs[sheet].name : "";
        var dialog = new Panel (_("Select Chart Data"), form, 0, _("Apply"));
        dialog.applied.connect (() => {
            var text = typed.strip ();
            if (text == "") {
                return;
            }
            if (!("!" in text) && sheet_name != "") {
                text = "%s!%s".printf (Refs.quoted_sheet (sheet_name), text);
            }
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("chart").add_int_value (chart);
            b.set_member_name ("range").add_string_value (text);
            b.set_member_name ("byRows").add_boolean_value (rows);
            b.end_object ();
            view.grab_focus ();
            view.run.begin ("chart.selectData", Json.to_string (b.get_root (), false));
        });
        dialog.show_over (parent);
    }
}
