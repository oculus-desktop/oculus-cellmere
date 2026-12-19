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

    /** Review › New Comment on the active cell. */
    public void comment (SheetView view, Gtk.Widget parent) {
        var text = entry (_("Comment"));
        var form = new Form ();
        form.row (_("Comment:"), text);
        var typed = "";
        text.changed.connect (() => { typed = text.text; });
        var panel = new Panel (_("New Comment"), form, 420, _("Add"));
        panel.applied.connect (() => {
            view.grab_focus ();
            if (typed.strip () == "") {
                return;
            }
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("text").add_string_value (typed).end_object ();
            view.run.begin ("review.newComment", json (b));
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
        var current = "";
        if (info.ok && info.value != null) {
            var o = info.value.get_object ();
            if (!o.get_null_member ("title")) {
                current = o.get_string_member ("title");
            }
        }
        string[] types = { "", "column", "bar", "line", "area", "pie", "doughnut", "scatter" };
        string[] legends = { "", "none", "bottom", "top", "left", "right" };
        var title = entry (_("Chart title"));
        title.text = current;
        var type = new Gtk.DropDown.from_strings ({ _("Unchanged"), _("Column"), _("Bar"), _("Line"), _("Area"),
                                                    _("Pie"), _("Doughnut"), _("Scatter") });
        var legend = new Gtk.DropDown.from_strings ({ _("Unchanged"), _("None"), _("Bottom"), _("Top"), _("Left"),
                                                      _("Right") });
        var x_title = entry (_("Horizontal axis title"));
        var y_title = entry (_("Vertical axis title"));
        var form = new Form ();
        form.row (_("Title:"), title);
        form.row (_("Type:"), type);
        form.row (_("Legend:"), legend);
        form.row (_("Horizontal axis:"), x_title);
        form.row (_("Vertical axis:"), y_title);
        var named = current;
        var across = "";
        var up = "";
        uint kind = 0, where = 0;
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
            if (kind > 0) {
                b.set_member_name ("type").add_string_value (types[kind]);
            }
            if (where > 0) {
                b.set_member_name ("legend").add_string_value (legends[where]);
            }
            if (across != "") {
                b.set_member_name ("xTitle").add_string_value (across);
            }
            if (up != "") {
                b.set_member_name ("yTitle").add_string_value (up);
            }
            b.end_object ();
            view.grab_focus ();
            view.run.begin ("chart.set", json (b));
        });
        panel.show_over (parent);
        title.grab_focus ();
    }

    /** Page Layout: how the sheet prints and exports. Only what is changed here is applied. */
    public void page_setup (SheetView view, Gtk.Widget parent) {
        string[] orientations = { "", "portrait", "landscape" };
        string[] margins = { "", "normal", "wide", "narrow" };
        var orientation = new Gtk.DropDown.from_strings ({ _("Unchanged"), _("Portrait"), _("Landscape") });
        var margin = new Gtk.DropDown.from_strings ({ _("Unchanged"), _("Normal"), _("Wide"), _("Narrow") });
        var fit = new Gtk.CheckButton.with_label (_("Fit all columns on one page"));
        var gridlines = new Gtk.CheckButton.with_label (_("Print gridlines"));
        var headings = new Gtk.CheckButton.with_label (_("Print row and column headings"));
        var header = entry (_("Header"));
        var footer = entry (_("Footer"));
        var numbers = new Gtk.CheckButton.with_label (_("Page numbers in the footer"));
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
        uint turned = 0, edged = 0;
        bool fitted = false, lined = false, headed = false, numbered = false;
        var top = "";
        var bottom = "";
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
            if (turned > 0) {
                view.run.begin ("pageLayout.orientation", "{\"orientation\":\"%s\"}".printf (orientations[turned]));
            }
            if (edged > 0) {
                view.run.begin ("pageLayout.margins", "{\"preset\":\"%s\"}".printf (margins[edged]));
            }
            if (fitted) {
                view.run.begin ("pageLayout.scaleToFit", "{\"width\":1,\"height\":0}");
            }
            if (lined) {
                view.run.begin ("pageLayout.printGridlines", "{\"on\":true}");
            }
            if (headed) {
                view.run.begin ("pageLayout.printHeadings", "{\"on\":true}");
            }
            if (top != "" || bottom != "" || numbered) {
                var b = new Json.Builder ();
                b.begin_object ();
                // A single & starts a field code, so a typed one is doubled.
                if (top != "") {
                    b.set_member_name ("header").add_string_value ("&C" + top.replace ("&", "&&"));
                }
                if (bottom != "" || numbered) {
                    var text = "&C" + bottom.replace ("&", "&&");
                    if (numbered) {
                        text += (bottom != "" ? "  " : "") + "Page &P of &N";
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
