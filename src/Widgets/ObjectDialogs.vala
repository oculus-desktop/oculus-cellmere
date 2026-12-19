/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Comments, links, pictures, chart options and page setup: each builds the parameters of engine
// commands from a small form.
using OculusCraft;

namespace Cellmere.ObjectDialogs {
    private string json (Json.Builder b) {
        return Json.to_string (b.get_root (), false);
    }

    private Gtk.Entry entry (string label) {
        var field = new Gtk.Entry () { hexpand = true, activates_default = true };
        field.update_property (Gtk.AccessibleProperty.LABEL, label, -1);
        return field;
    }

    /** New Comment, or Edit Comment with the old text when the active cell already has one. */
    public async void comment (SheetView view, Gtk.Widget parent) {
        var found = yield view.run ("cm.comment");
        Json.Object? old = found.ok && found.value != null && found.value.get_node_type () == Json.NodeType.OBJECT
            ? found.value.get_object () : null;
        var text = entry (_("Comment"));
        text.text = old != null ? text_of (old, "text") : "";
        // A note from a file stays a note; new ones are comments.
        var command = old != null && !old.get_boolean_member ("threaded") ? "review.newNote" : "review.newComment";
        var form = new Form ();
        form.row (_("Comment:"), text);
        var typed = text.text;
        text.changed.connect (() => { typed = text.text; });
        var panel = new Panel (old != null ? _("Edit Comment") : _("New Comment"), form, 420,
                               old != null ? _("Save") : _("Add"));
        panel.applied.connect (() => {
            view.grab_focus ();
            if (typed.strip () == "") {
                return;
            }
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("text").add_string_value (typed).end_object ();
            view.run.begin (command, json (b));
        });
        panel.show_over (parent);
        text.grab_focus ();
    }

    /** Insert › Link on the active cell. */
    public void link (SheetView view, Gtk.Widget parent) {
        var target = entry (_("Address"));
        target.placeholder_text = _("Web address, mailto: or Sheet2!A1");
        var text = entry (_("Text to display"));
        text.text = view.state.edit_text;
        var form = new Form ();
        form.row (_("Address:"), target);
        form.row (_("Text:"), text);
        var was = text.text;
        var address = "";
        var shown = was;
        target.changed.connect (() => { address = target.text.strip (); });
        text.changed.connect (() => { shown = text.text; });
        var panel = new Panel (_("Insert Link"), form, 420, _("Insert"));
        panel.applied.connect (() => {
            view.grab_focus ();
            if (address == "") {
                return;
            }
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("target").add_string_value (address);
            if (shown != was) {
                b.set_member_name ("text").add_string_value (shown);
            }
            b.end_object ();
            view.run.begin ("insert.link", json (b));
        });
        panel.show_over (parent);
        target.grab_focus ();
    }

    /** Insert › Picture, over the cells at the active one. */
    public async void picture (SheetView view, Gtk.Window parent) {
        var filter = new Gtk.FileFilter () { name = _("Pictures") };
        filter.add_mime_type ("image/png");
        filter.add_mime_type ("image/jpeg");
        var dialog = new Gtk.FileDialog () { title = _("Insert Picture"), default_filter = filter };
        try {
            var file = yield dialog.open (parent, null);
            uint8[] bytes;
            yield file.load_contents_async (null, out bytes, null);
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("base64").add_string_value (Base64.encode (bytes));
            b.end_object ();
            view.grab_focus ();
            yield view.run ("insert.picture", json (b));
        } catch (Error e) {
            debug ("Insert picture: %s", e.message);
        }
    }

    /** Chart Design: the chart's title, type, legend and axis titles. */
    public async void chart_options (SheetView view, Gtk.Widget parent, uint32 chart) {
        var info = yield view.run ("cm.chartInfo", "{\"id\":%u}".printf (chart));
        if (!info.ok || info.value == null) {
            return;
        }
        var o = info.value.get_object ();
        var current = text_of (o, "title");
        var current_type = text_of (o, "type");
        var current_legend = text_of (o, "legend");
        var current_x = text_of (o, "xTitle");
        var current_y = text_of (o, "yTitle");

        string[] types = { "column", "bar", "line", "area", "pie", "doughnut", "scatter" };
        string[] type_names = { _("Column"), _("Bar"), _("Line"), _("Area"), _("Pie"), _("Doughnut"), _("Scatter") };
        // A kind the list does not offer (radar, combo…) stays as it is unless another is picked.
        if (current_type == "") {
            types = { "", "column", "bar", "line", "area", "pie", "doughnut", "scatter" };
            type_names = { _("Other"), _("Column"), _("Bar"), _("Line"), _("Area"), _("Pie"), _("Doughnut"),
                           _("Scatter") };
        }
        string[] legends = { "none", "bottom", "top", "left", "right" };
        var title = entry (_("Chart title"));
        title.text = current;
        var type = new Gtk.DropDown.from_strings (type_names);
        var legend = new Gtk.DropDown.from_strings ({ _("None"), _("Bottom"), _("Top"), _("Left"), _("Right") });
        type.selected = position (types, current_type);
        legend.selected = position (legends, current_legend);
        var x_title = entry (_("Horizontal axis title"));
        x_title.text = current_x;
        var y_title = entry (_("Vertical axis title"));
        y_title.text = current_y;
        var form = new Form ();
        form.row (_("Title:"), title);
        form.row (_("Type:"), type);
        form.row (_("Legend:"), legend);
        form.row (_("Horizontal axis:"), x_title);
        form.row (_("Vertical axis:"), y_title);
        var named = current;
        var across = current_x;
        var up = current_y;
        uint kind = type.selected, where = legend.selected;
        title.changed.connect (() => { named = title.text; });
        x_title.changed.connect (() => { across = x_title.text; });
        y_title.changed.connect (() => { up = y_title.text; });
        type.notify["selected"].connect (() => { kind = type.selected; });
        legend.notify["selected"].connect (() => { where = legend.selected; });
        var panel = new Panel (_("Chart Options"), form, 420, _("Apply"));
        panel.applied.connect (() => {
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("chart").add_int_value (chart);
            if (named != current) {
                b.set_member_name ("title").add_string_value (named);
            }
            if (types[kind] != current_type) {
                b.set_member_name ("type").add_string_value (types[kind]);
            }
            if (legends[where] != current_legend) {
                b.set_member_name ("legend").add_string_value (legends[where]);
            }
            if (across != current_x) {
                b.set_member_name ("xTitle").add_string_value (across);
            }
            if (up != current_y) {
                b.set_member_name ("yTitle").add_string_value (up);
            }
            b.end_object ();
            view.grab_focus ();
            view.run.begin ("chart.set", json (b));
        });
        panel.show_over (parent);
        title.grab_focus ();
    }

    private static string text_of (Json.Object o, string member) {
        return o.has_member (member) && !o.get_null_member (member) ? o.get_string_member (member) : "";
    }

    private static uint position (string[] values, string value) {
        for (uint i = 0; i < values.length; i++) {
            if (values[i] == value) {
                return i;
            }
        }
        return 0;
    }

    // Plain centred text of a header or footer, or null if it holds other sections or field codes.
    private static string? centered (string codes) {
        if (codes == "") {
            return "";
        }
        if (!codes.has_prefix ("&C") || codes.substring (2).replace ("&&", "").contains ("&")) {
            return null;
        }
        return codes.substring (2).replace ("&&", "&");
    }

    private const string PAGE_NUMBERS = "Page &P of &N";

    /** Page Layout: how the sheet prints and exports. It shows the sheet's settings; only changes are applied. */
    public async void page_setup (SheetView view, Gtk.Widget parent) {
        var read = yield view.run ("cm.pageSetup");
        if (!read.ok || read.value == null || read.value.get_node_type () != Json.NodeType.OBJECT) {
            return;
        }
        var o = read.value.get_object ();
        var turned_now = text_of (o, "orientation");
        var edged_now = text_of (o, "margins");
        var fitted_now = o.get_boolean_member ("fitColumns");
        var lined_now = o.get_boolean_member ("gridlines");
        var headed_now = o.get_boolean_member ("headings");
        var header_codes = text_of (o, "header");
        var footer_codes = text_of (o, "footer");

        var numbered_now = footer_codes.has_suffix (PAGE_NUMBERS);
        var footer_rest = footer_codes;
        if (numbered_now) {
            footer_rest = footer_codes.substring (0, footer_codes.length - PAGE_NUMBERS.length).chomp ();
            if (footer_rest == "&C") {
                footer_rest = "";
            }
        }
        // Anything beyond centred text is shown and written back as Excel's codes.
        var header_plain = centered (header_codes);
        var footer_plain = centered (footer_rest);
        var top_now = header_plain ?? header_codes;
        var bottom_now = footer_plain ?? footer_codes;
        if (footer_plain == null) {
            numbered_now = false;
        }

        string[] orientations = { "portrait", "landscape" };
        string[] margins = { "normal", "wide", "narrow" };
        string[] margin_names = { _("Normal"), _("Wide"), _("Narrow") };
        if (edged_now == "custom") {
            margins += "custom";
            margin_names += _("Custom");
        }
        var orientation = new Gtk.DropDown.from_strings ({ _("Portrait"), _("Landscape") });
        var margin = new Gtk.DropDown.from_strings (margin_names);
        orientation.selected = position (orientations, turned_now);
        margin.selected = position (margins, edged_now);
        var fit = new Gtk.CheckButton.with_label (_("Fit all columns on one page")) { active = fitted_now };
        var gridlines = new Gtk.CheckButton.with_label (_("Print gridlines")) { active = lined_now };
        var headings = new Gtk.CheckButton.with_label (_("Print row and column headings")) { active = headed_now };
        var header = entry (_("Header"));
        header.text = top_now;
        var footer = entry (_("Footer"));
        footer.text = bottom_now;
        var numbers = new Gtk.CheckButton.with_label (_("Page numbers in the footer")) { active = numbered_now };
        var form = new Form ();
        form.section (_("Page"));
        form.row (_("Orientation:"), orientation);
        form.row (_("Margins:"), margin);
        form.option (fit);
        form.section (_("Sheet"));
        form.option (gridlines);
        form.option (headings);
        form.section (_("Header and Footer"));
        form.row (_("Header:"), header);
        form.row (_("Footer:"), footer);
        form.option (numbers);
        uint turned = orientation.selected, edged = margin.selected;
        bool fitted = fitted_now, lined = lined_now, headed = headed_now, numbered = numbered_now;
        var top = top_now;
        var bottom = bottom_now;
        orientation.notify["selected"].connect (() => { turned = orientation.selected; });
        margin.notify["selected"].connect (() => { edged = margin.selected; });
        fit.toggled.connect (() => { fitted = fit.active; });
        gridlines.toggled.connect (() => { lined = gridlines.active; });
        headings.toggled.connect (() => { headed = headings.active; });
        numbers.toggled.connect (() => { numbered = numbers.active; });
        header.changed.connect (() => { top = header.text; });
        footer.changed.connect (() => { bottom = footer.text; });
        var panel = new Panel (_("Page Setup"), form, 420, _("Apply"));
        panel.applied.connect (() => {
            view.grab_focus ();
            if (orientations[turned] != turned_now) {
                view.run.begin ("pageLayout.orientation", "{\"orientation\":\"%s\"}".printf (orientations[turned]));
            }
            if (margins[edged] != edged_now) {
                view.run.begin ("pageLayout.margins", "{\"preset\":\"%s\"}".printf (margins[edged]));
            }
            if (fitted != fitted_now) {
                view.run.begin ("pageLayout.scaleToFit", fitted ? "{\"width\":1,\"height\":0}" : "{\"scale\":100}");
            }
            if (lined != lined_now) {
                view.run.begin ("pageLayout.printGridlines", "{\"on\":%s}".printf (lined.to_string ()));
            }
            if (headed != headed_now) {
                view.run.begin ("pageLayout.printHeadings", "{\"on\":%s}".printf (headed.to_string ()));
            }
            var new_header = top != top_now;
            var new_footer = bottom != bottom_now || numbered != numbered_now;
            if (new_header || new_footer) {
                var b = new Json.Builder ();
                b.begin_object ();
                // A single & starts a field code, so a typed one is doubled.
                if (new_header) {
                    var text = header_plain == null ? top : top == "" ? "" : "&C" + top.replace ("&", "&&");
                    b.set_member_name ("header").add_string_value (text);
                }
                if (new_footer) {
                    var text = footer_plain == null ? bottom : bottom == "" ? "" : "&C" + bottom.replace ("&", "&&");
                    if (numbered) {
                        text = (text == "" ? "&C" : text + "  ") + PAGE_NUMBERS;
                    }
                    b.set_member_name ("footer").add_string_value (text);
                }
                b.end_object ();
                view.run.begin ("pageLayout.headerFooter", json (b));
            }
        });
        panel.show_over (parent);
        orientation.grab_focus ();
    }
}
