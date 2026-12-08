/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Function names offered while a formula is typed. Never takes focus: the cell editor keeps the
// keyboard and passes Up, Down, Tab and Escape on.
public class Cellmere.FunctionHints : Gtk.Popover {
    private const int SHOWN = 8;

    public signal void chosen (string name);

    public bool loaded {
        get { return names.length > 0; }
    }

    private string[] names = {};
    private string[] help = {};
    private string[] listed = {};
    private Gtk.ListBox list = new Gtk.ListBox ();
    private Gtk.Label description = new Gtk.Label ("") {
        xalign = 0, wrap = true, max_width_chars = 40, margin_start = 6, margin_end = 6, margin_top = 6
    };

    construct {
        autohide = false;
        can_focus = false;
        has_arrow = false;
        position = Gtk.PositionType.BOTTOM;
        halign = Gtk.Align.START;
        list.selection_mode = Gtk.SelectionMode.BROWSE;
        list.row_activated.connect (() => accept ());
        list.row_selected.connect ((row) => {
            if (row != null) {
                var index = row.get_index ();
                for (int i = 0; i < names.length; i++) {
                    if (names[i] == listed[index]) {
                        description.label = help[i];
                        break;
                    }
                }
            }
        });
        description.add_css_class ("dim-label");
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        box.append (list);
        box.append (description);
        child = box;
    }

    /** `functions` is the engine's list: objects with a name, signature and description. */
    public void load (Json.Array functions) {
        names = {};
        help = {};
        functions.foreach_element ((a, i, element) => {
            var f = element.get_object ();
            names += f.get_string_member ("name");
            help += "%s\n%s".printf (f.get_string_member_with_default ("signature", ""),
                                     f.get_string_member_with_default ("description", ""));
        });
    }

    public void filter (string prefix) {
        var wanted = prefix.up ();
        listed = {};
        list.remove_all ();
        foreach (var name in names) {
            if (listed.length < SHOWN && name.has_prefix (wanted)) {
                listed += name;
                list.append (new Gtk.Label (name) { xalign = 0, margin_start = 6, margin_end = 6 });
            }
        }
        if (listed.length == 0) {
            popdown ();
            return;
        }
        list.select_row (list.get_row_at_index (0));
        popup ();
    }

    public void step (int by) {
        var row = list.get_selected_row ();
        var index = (row != null ? row.get_index () : 0) + by;
        if (index >= 0 && index < listed.length) {
            list.select_row (list.get_row_at_index (index));
        }
    }

    public void accept () {
        var row = list.get_selected_row ();
        if (row != null) {
            chosen (listed[row.get_index ()]);
        }
    }
}
