/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Print Preview: the pages as they will print, one at a time, from the same PDF that printing uses.
public class Cellmere.PrintPreview : Gtk.Window {
    private Poppler.Document pdf;
    private int shown = 0;
    private Gtk.DrawingArea paper = new Gtk.DrawingArea () { hexpand = true, vexpand = true };
    private Gtk.Label counter = new Gtk.Label ("");
    private Gtk.Button previous = new Gtk.Button.from_icon_name ("go-previous-symbolic");
    private Gtk.Button next = new Gtk.Button.from_icon_name ("go-next-symbolic");

    public int pages { get { return pdf.get_n_pages (); } }
    public int page { get { return shown; } }

    private PrintPreview (Gtk.Window parent, Poppler.Document pdf) {
        Object (title: _("Print Preview"), transient_for: parent, modal: true,
                default_width: 640, default_height: 700);
        this.pdf = pdf;

        previous.tooltip_text = _("Previous Page");
        next.tooltip_text = _("Next Page");
        previous.clicked.connect (() => turn (-1));
        next.clicked.connect (() => turn (1));
        var print = new Gtk.Button.with_label (_("Print…"));
        print.add_css_class ("suggested-action");
        print.clicked.connect (() => {
            close ();
            parent.activate_action_variant ("win.print", null);
        });
        var bar = new Gtk.HeaderBar ();
        bar.pack_start (previous);
        bar.pack_start (counter);
        bar.pack_start (next);
        bar.pack_end (print);
        titlebar = bar;

        paper.set_draw_func (draw);
        child = paper;

        var keys = new Gtk.EventControllerKey ();
        keys.key_pressed.connect ((key, code, state) => {
            switch (key) {
                case Gdk.Key.Escape: close (); return true;
                case Gdk.Key.Left:
                case Gdk.Key.Page_Up: turn (-1); return true;
                case Gdk.Key.Right:
                case Gdk.Key.Page_Down: turn (1); return true;
                default: return false;
            }
        });
        ((Gtk.Widget) this).add_controller (keys);
        turn (0);
    }

    /** Opens the preview of the active sheet. */
    public static async PrintPreview open (SheetView view, Gtk.Window parent) throws Error {
        var path = yield Printing.export_temp (view);
        Poppler.Document? pdf = null;
        try {
            pdf = new Poppler.Document.from_file (File.new_for_path (path).get_uri (), null);
        } finally {
            FileUtils.unlink (path);
        }
        var window = new PrintPreview (parent, (!) pdf);
        window.present ();
        return window;
    }

    public void turn (int by) {
        shown = (shown + by).clamp (0, pages - 1);
        counter.label = _("Page %d of %d").printf (shown + 1, pages);
        previous.sensitive = shown > 0;
        next.sensitive = shown < pages - 1;
        paper.queue_draw ();
    }

    private void draw (Gtk.DrawingArea area, Cairo.Context cr, int width, int height) {
        var sheet = pdf.get_page (shown);
        if (sheet == null) {
            return;
        }
        double w, h;
        sheet.get_size (out w, out h);
        const int MARGIN = 16;
        var scale = double.min ((width - 2 * MARGIN) / w, (height - 2 * MARGIN) / h);
        if (scale <= 0) {
            return;
        }
        cr.translate ((width - w * scale) / 2, (height - h * scale) / 2);
        cr.scale (scale, scale);
        cr.set_source_rgb (1, 1, 1);
        cr.rectangle (0, 0, w, h);
        cr.fill ();
        cr.set_source_rgb (0, 0, 0);
        sheet.render (cr);
    }
}
