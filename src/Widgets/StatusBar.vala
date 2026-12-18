/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Under the grid: the sheet tabs, then the sum, average and count of the selection, and the zoom.
public class Cellmere.StatusBar : Gtk.Box {
    private SheetView sheet;
    private Gtk.Label totals = new Gtk.Label ("") { ellipsize = Pango.EllipsizeMode.START };
    private Gtk.Button percent;
    private uint pending = 0;
    private string asked = "";

    public StatusBar (SheetView sheet, Gtk.Widget tabs) {
        this.sheet = sheet;
        spacing = 12;
        add_css_class ("cellmere-status-bar");
        tabs.hexpand = true;
        append (tabs);
        totals.add_css_class (Granite.CssClass.NUMERIC);
        append (totals);

        var zoom = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        var out_button = new Gtk.Button.from_icon_name ("zoom-out-symbolic") {
            action_name = "win.zoom-out",
            css_classes = { "flat" },
            tooltip_markup = OculusCraft.Application.accel_tooltip ("win.zoom-out", _("Zoom Out"))
        };
        out_button.update_property (Gtk.AccessibleProperty.LABEL, _("Zoom Out"), -1);
        percent = new Gtk.Button.with_label ("100%") {
            action_name = "win.zoom-reset",
            css_classes = { "flat" },
            tooltip_markup = OculusCraft.Application.accel_tooltip ("win.zoom-reset", _("Reset Zoom"))
        };
        percent.add_css_class (Granite.CssClass.NUMERIC);
        var in_button = new Gtk.Button.from_icon_name ("zoom-in-symbolic") {
            action_name = "win.zoom-in",
            css_classes = { "flat" },
            tooltip_markup = OculusCraft.Application.accel_tooltip ("win.zoom-in", _("Zoom In"))
        };
        in_button.update_property (Gtk.AccessibleProperty.LABEL, _("Zoom In"), -1);
        zoom.append (out_button);
        zoom.append (percent);
        zoom.append (in_button);
        append (zoom);
    }

    public void sync () {
        var state = sheet.state;
        percent.label = "%d%%".printf (state.zoom);
        var key = new StringBuilder ();
        key.append_printf ("%d:%lld", state.sheet, state.generation);
        var many = state.ranges.length > 1;
        foreach (var r in state.ranges) {
            key.append_printf (":%d,%d,%d,%d", r.r0, r.c0, r.r1, r.c1);
            many = many || r.r0 != r.r1 || r.c0 != r.c1;
        }
        if (key.str == asked) {
            return;
        }
        asked = key.str;
        if (!many) {
            totals.label = "";
            return;
        }
        // A short pause, so dragging a selection does not add everything up at each cell.
        if (pending != 0) {
            Source.remove (pending);
        }
        pending = Timeout.add (150, () => {
            pending = 0;
            total.begin ();
            return Source.REMOVE;
        });
    }

    private async void total () {
        var result = yield sheet.session.execute ("cm.stats");
        if (!result.ok || result.value == null) {
            return;
        }
        var o = result.value.get_object ();
        var count = o.get_int_member ("count");
        if (count == 0) {
            totals.label = "";
        } else if (o.get_int_member ("numbers") == 0) {
            totals.label = _("Count: %s").printf (count.to_string ());
        } else {
            totals.label = _("Average: %s   Count: %s   Sum: %s").printf (
                number (o.get_double_member ("average")), count.to_string (), number (o.get_double_member ("sum")));
        }
    }

    private static string number (double value) {
        return "%.10g".printf (value);
    }
}
