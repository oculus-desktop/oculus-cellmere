/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Printing, as in Quill: the engine writes the sheet as a PDF, and GTK prints its pages as vectors
// through poppler. In a sandbox the print dialog and the job go through the print portal.
namespace Cellmere.Printing {
    public async void print (SheetView view, Gtk.Window parent, string job_name) throws Error {
        var temp = Path.build_filename (Environment.get_user_cache_dir (), "cellmere-print-%u.pdf".printf (Random.next_int ()));
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("path").add_string_value (temp).end_object ();
        var exported = yield view.session.execute ("cm.exportPdf", Json.to_string (b.get_root (), false));
        if (!exported.ok) {
            throw new IOError.FAILED (exported.error ?? "could not prepare the sheet");
        }
        Poppler.Document? loaded = null;
        try {
            loaded = new Poppler.Document.from_file (File.new_for_path (temp).get_uri (), null);
        } finally {
            FileUtils.unlink (temp);
        }
        Poppler.Document pdf = loaded;

        var operation = new Gtk.PrintOperation () {
            job_name = job_name,
            n_pages = pdf.get_n_pages (),
            embed_page_setup = true,
            use_full_page = false
        };
        // Pages keep the size the workbook's page setup gave them.
        operation.begin_print.connect (() => operation.n_pages = pdf.get_n_pages ());
        operation.request_page_setup.connect ((ctx, page_nr, setup) => {
            var page = pdf.get_page (page_nr);
            if (page != null) {
                double w, h;
                page.get_size (out w, out h);
                setup.set_orientation (w > h ? Gtk.PageOrientation.LANDSCAPE : Gtk.PageOrientation.PORTRAIT);
                setup.set_paper_size (new Gtk.PaperSize.custom ("cellmere", "Page", double.min (w, h),
                                                                double.max (w, h), Gtk.Unit.POINTS));
            }
        });
        operation.draw_page.connect ((ctx, page_nr) => {
            var page = pdf.get_page (page_nr);
            if (page == null) {
                return;
            }
            double w, h;
            page.get_size (out w, out h);
            var cr = ctx.get_cairo_context ();
            var scale = double.min (ctx.get_width () / w, ctx.get_height () / h);
            cr.scale (scale, scale);
            page.render_for_printing (cr);
        });

        // run() usually keeps its own main loop going until the job is done, so "done" can arrive before
        // this method has paused. Resuming it then would run its earlier steps a second time and crash.
        var finished = false;
        var waiting = false;
        Error? failure = null;
        operation.done.connect ((result) => {
            if (result == Gtk.PrintOperationResult.ERROR) {
                try {
                    operation.get_error ();
                } catch (Error e) {
                    failure = e;
                }
            }
            finished = true;
            if (waiting) {
                print.callback ();
            }
        });
        operation.run (Gtk.PrintOperationAction.PRINT_DIALOG, parent);
        if (!finished) {
            waiting = true;
            yield;
        }
        if (failure != null) {
            throw failure;
        }
    }
}
