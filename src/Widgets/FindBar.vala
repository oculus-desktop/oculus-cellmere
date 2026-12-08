/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Find and replace in the current sheet, in a bar over the grid.
public class Cellmere.FindBar : Gtk.Box {
    private SheetView sheet;
    private Gtk.Revealer revealer = new Gtk.Revealer ();
    private Gtk.SearchEntry what = new Gtk.SearchEntry () { hexpand = true, placeholder_text = _("Find") };
    private Gtk.Entry replacement = new Gtk.Entry () { hexpand = true, placeholder_text = _("Replace with") };
    private Gtk.Box replace_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);

    public FindBar (SheetView sheet) {
        this.sheet = sheet;
        orientation = Gtk.Orientation.VERTICAL;

        var find_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        find_row.append (what);
        var next = new Gtk.Button.with_label (_("Find Next"));
        next.clicked.connect (find_next);
        find_row.append (next);
        var close = new Gtk.Button.from_icon_name ("window-close-symbolic") { tooltip_text = _("Close") };
        close.update_property (Gtk.AccessibleProperty.LABEL, _("Close"), -1);
        close.clicked.connect (hide_bar);
        find_row.append (close);

        replace_row.append (replacement);
        var one = new Gtk.Button.with_label (_("Replace"));
        one.clicked.connect (() => replace.begin (false));
        replace_row.append (one);
        var all = new Gtk.Button.with_label (_("Replace All"));
        all.clicked.connect (() => replace.begin (true));
        replace_row.append (all);

        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
            margin_start = 6, margin_end = 6, margin_top = 6, margin_bottom = 6
        };
        box.append (find_row);
        box.append (replace_row);
        revealer.child = box;
        append (revealer);

        what.activate.connect (find_next);
        what.stop_search.connect (hide_bar);
        replacement.activate.connect (() => replace.begin (false));
    }

    public void show_bar (bool replacing) {
        replace_row.visible = replacing;
        revealer.reveal_child = true;
        what.grab_focus ();
    }

    private void hide_bar () {
        revealer.reveal_child = false;
        sheet.grab_focus ();
    }

    private string params (bool replacing, bool all) {
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("what").add_string_value (what.text);
        if (replacing) {
            b.set_member_name ("with").add_string_value (replacement.text);
            b.set_member_name ("all").add_boolean_value (all);
        }
        b.end_object ();
        return Json.to_string (b.get_root (), false);
    }

    private void find_next () {
        if (what.text != "") {
            sheet.run.begin ("edit.find", params (false, false));
        }
    }

    private async void replace (bool all) {
        if (what.text != "") {
            yield sheet.run ("edit.replace", params (true, all));
            if (!all) {
                find_next ();
            }
        }
    }
}
