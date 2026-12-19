/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// The name box and the contents of the active cell. Typing here edits the cell, in step with the
// editor on the sheet.
public class Cellmere.FormulaBar : Gtk.Box {
    private SheetView sheet;
    private Gtk.Entry name_box = new Gtk.Entry () { width_chars = 10, max_width_chars = 10 };
    private Gtk.Entry contents = new Gtk.Entry () { hexpand = true };
    private bool syncing = false;

    public FormulaBar (SheetView sheet) {
        this.sheet = sheet;
        spacing = 6;
        add_css_class ("cellmere-formula-bar");

        name_box.tooltip_text = _("Name Box: type a cell or name to go to it");
        name_box.update_property (Gtk.AccessibleProperty.LABEL, _("Name Box"), -1);
        name_box.activate.connect (() => {
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("reference").add_string_value (name_box.text).end_object ();
            sheet.run.begin ("edit.goTo", Json.to_string (b.get_root (), false), (obj, res) => {
                sheet.run.end (res);
                sheet.grab_focus ();
            });
        });
        append (name_box);

        var fx = new Gtk.Label ("fx");
        fx.add_css_class ("dim-label");
        append (fx);

        contents.update_property (Gtk.AccessibleProperty.LABEL, _("Cell Contents"), -1);
        contents.changed.connect (() => {
            if (!syncing) {
                sheet.set_edit_text (contents.text);
                // Starting an edit moves focus to the sheet; the typing continues here.
                contents.grab_focus_without_selecting ();
            }
        });
        contents.activate.connect (() => {
            sheet.commit_edit.begin (false, false, (obj, res) => {
                if (sheet.commit_edit.end (res)) {
                    sheet.grab_focus ();
                }
            });
        });
        var keys = new Gtk.EventControllerKey ();
        keys.key_pressed.connect ((key) => {
            if (key == Gdk.Key.F4) {
                int caret;
                var cycled = Refs.cycle_reference (contents.text, contents.cursor_position, out caret);
                if (cycled != null) {
                    contents.text = cycled;
                    contents.set_position (caret);
                }
                return true;
            }
            if (key != Gdk.Key.Escape) {
                return false;
            }
            sheet.cancel_edit ();
            sheet.grab_focus ();
            sync ();
            return true;
        });
        contents.add_controller (keys);
        append (contents);

        sheet.editing_changed.connect ((text) => {
            if (text == null) {
                // A cancelled entry is not left showing.
                sync ();
            } else if (contents.text != text) {
                var caret = contents.cursor_position;
                set_contents (text);
                contents.set_position (caret);
            }
        });
    }

    private void set_contents (string text) {
        syncing = true;
        contents.text = text;
        syncing = false;
    }

    public void focus_name_box () {
        name_box.grab_focus ();
    }

    /** Follows the selection. */
    public void sync () {
        var state = sheet.state;
        if (!state.is_open || sheet.is_editing) {
            return;
        }
        name_box.text = Refs.cell (state.row, state.col);
        set_contents (state.edit_text);
    }
}
