/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

using OculusCraft;

// The sheets of the workbook, under the grid. Right-click or double-click a tab to rename, move
// or delete it.
public class Cellmere.SheetTabs : Gtk.Box {
    private SheetView sheet;
    private Gtk.Box tabs = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
    private string shown = "";

    public SheetTabs (SheetView sheet) {
        this.sheet = sheet;
        add_css_class ("cellmere-tabs");
        spacing = 6;
        tabs.add_css_class ("linked");
        var scroller = new Gtk.ScrolledWindow () {
            child = tabs,
            hexpand = true,
            vscrollbar_policy = Gtk.PolicyType.NEVER,
            hscrollbar_policy = Gtk.PolicyType.EXTERNAL,
            propagate_natural_width = true
        };
        append (scroller);
        var add = new Gtk.Button.from_icon_name ("list-add-symbolic") {
            tooltip_text = _("New Sheet"),
            action_name = "win.insert-sheet",
            css_classes = { "flat" }
        };
        add.update_property (Gtk.AccessibleProperty.LABEL, _("New Sheet"), -1);
        prepend (add);
    }

    public void sync () {
        var state = sheet.state;
        var key = new StringBuilder ();
        foreach (var tab in state.tabs) {
            key.append_printf ("\n%s\t%s\t%s", tab.name, tab.shown.to_string (), tab.color ?? "");
        }
        if (key.str == shown) {
            // The tabs stay, so a double-click that starts on another sheet still reaches its tab.
            for (var child = tabs.get_first_child (); child != null; child = child.get_next_sibling ()) {
                ((Gtk.ToggleButton) child).active = child.get_data<int> ("sheet") == state.sheet;
            }
            return;
        }
        shown = key.str;
        for (var child = tabs.get_first_child (); child != null; child = tabs.get_first_child ()) {
            tabs.remove (child);
        }
        for (int i = 0; i < state.tabs.length; i++) {
            if (state.tabs[i].shown) {
                tabs.append (button (i, state.tabs[i], i == state.sheet));
            }
        }
    }

    private Gtk.ToggleButton button (int index, Engine.Tab tab, bool active) {
        var label = new Gtk.Label (tab.name);
        if (tab.color != null) {
            // The workbook's own tab colour, as a stripe under the name.
            var attributes = new Pango.AttrList ();
            Pango.Color color = {};
            if (color.parse (tab.color)) {
                attributes.insert (Pango.attr_underline_new (Pango.Underline.SINGLE));
                attributes.insert (Pango.attr_underline_color_new (color.red, color.green, color.blue));
                label.attributes = attributes;
            }
        }
        var button = new Gtk.ToggleButton () { child = label, active = active, css_classes = { "flat", "toggle" } };
        button.update_property (Gtk.AccessibleProperty.LABEL, tab.name, -1);
        button.clicked.connect (() => {
            button.active = true;
            activate_sheet.begin (index);
        });
        var menu_click = new Gtk.GestureClick () { button = 0, propagation_phase = Gtk.PropagationPhase.CAPTURE };
        menu_click.pressed.connect ((presses, x, y) => {
            var secondary = menu_click.get_current_button () == Gdk.BUTTON_SECONDARY;
            if (secondary) {
                show_menu (button, index);
            } else if (presses == 2) {
                rename (index);
            }
        });
        button.add_controller (menu_click);
        var keys = new Gtk.EventControllerKey ();
        keys.key_pressed.connect ((key) => {
            if (key != Gdk.Key.F2) {
                return false;
            }
            rename (index);
            return true;
        });
        button.add_controller (keys);
        // Tabs are reordered by dragging one onto another.
        var drag = new Gtk.DragSource () { actions = Gdk.DragAction.MOVE };
        drag.prepare.connect ((x, y) => new Gdk.ContentProvider.for_value (index));
        button.add_controller (drag);
        var drop = new Gtk.DropTarget (typeof (int), Gdk.DragAction.MOVE);
        drop.drop.connect ((value, x, y) => {
            var from = value.get_int ();
            if (from != index) {
                move (from, index);
            }
            return true;
        });
        button.add_controller (drop);
        button.set_data<int> ("sheet", index);
        return button;
    }

    /** Puts the keyboard on the active sheet's tab (F6). */
    public bool focus_active () {
        for (var child = tabs.get_first_child (); child != null; child = child.get_next_sibling ()) {
            if (child.get_data<int> ("sheet") == sheet.state.sheet) {
                return child.grab_focus ();
            }
        }
        return false;
    }

    /** The Menu key or Shift+F10 on a focused tab. */
    public void show_focused_menu () {
        var focus = ((Gtk.Window) get_root ()).focus_widget;
        for (var child = tabs.get_first_child (); child != null; child = child.get_next_sibling ()) {
            if (child == focus) {
                show_menu (child, child.get_data<int> ("sheet"));
            }
        }
    }

    private async void activate_sheet (int index) {
        // A formula being typed may point at another sheet; anything else is entered first.
        if (sheet.is_editing && !sheet.edit_is_formula) {
            if (!yield sheet.commit_edit ()) {
                return;
            }
        }
        yield sheet.run ("sheet.activate", "{\"sheet\":%d}".printf (index));
        if (!sheet.is_editing) {
            sheet.grab_focus ();
        }
    }

    // The tab's sheet becomes the active one, which is the sheet the menu's actions work on.
    private void show_menu (Gtk.Widget over, int index) {
        activate_sheet.begin (index);
        var popover = new Gtk.PopoverMenu.from_model (MainWindow.sheet_menu ()) { has_arrow = false };
        // The tab is rebuilt when its sheet becomes active, so the menu hangs from the row.
        Graphene.Rect bounds;
        if (over.compute_bounds (this, out bounds)) {
            popover.pointing_to = { (int) bounds.origin.x, (int) bounds.origin.y, (int) bounds.size.width, 1 };
        }
        popover.set_parent (this);
        popover.closed.connect (() => Idle.add (() => {
            popover.unparent ();
            return Source.REMOVE;
        }));
        popover.popup ();
        popover.present ();
    }

    public void move (int from, int to) {
        if (to >= 0 && to < sheet.state.tabs.length) {
            sheet.run.begin ("sheet.move", "{\"sheet\":%d,\"to\":%d}".printf (from, to));
        }
    }

    public async void unhide_all () {
        for (int i = 0; i < sheet.state.tabs.length; i++) {
            if (!sheet.state.tabs[i].shown) {
                yield sheet.run ("sheet.unhide", "{\"sheet\":%d}".printf (i));
            }
        }
    }

    public void rename (int index) {
        var entry = new Gtk.Entry () { text = sheet.state.tabs[index].name, activates_default = true };
        var form = new Form ();
        form.row (_("Name"), entry);
        var panel = new Panel (_("Rename Sheet"), form, 360, _("Rename"));
        panel.applied.connect (() => {
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("sheet").add_int_value (index);
            b.set_member_name ("name").add_string_value (entry.text).end_object ();
            sheet.run.begin ("sheet.rename", Json.to_string (b.get_root (), false));
        });
        // The tab or menu that opened this is gone by now: typing goes back to the grid, however
        // the dialog ends.
        panel.response.connect (() => Idle.add (() => {
            sheet.grab_focus ();
            return Source.REMOVE;
        }));
        panel.show_over (this);
        // The name is selected, ready to be typed over.
        entry.grab_focus ();
    }

    public async void remove_sheet (int index) {
        var dialog = new AlertDialog (_("Delete the sheet “%s”?").printf (sheet.state.tabs[index].name),
                                      _("Everything on it will be removed."));
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("delete", _("Delete Sheet"));
        dialog.set_response_appearance ("delete", Appearance.DESTRUCTIVE);
        dialog.close_response = "cancel";
        if ((yield dialog.choose (this)) == "delete") {
            yield sheet.run ("home.deleteSheet", "{\"sheet\":%d}".printf (index));
        }
    }
}
