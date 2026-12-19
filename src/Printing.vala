/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Printing: the engine writes the document as a PDF; liboculuscraft prints its pages through poppler.
namespace Cellmere.Printing {
    /** Has the engine write the sheet as a PDF to a fresh file and returns its path. */
    public async string export_temp (SheetView view) throws Error {
        var temp = OculusCraft.Printing.temp_path ("cellmere");
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("path").add_string_value (temp).end_object ();
        var exported = yield view.session.execute ("cm.exportPdf", Json.to_string (b.get_root (), false));
        if (!exported.ok) {
            throw new IOError.FAILED (exported.error ?? "could not prepare the sheet");
        }
        return temp;
    }

    public async void print (SheetView view, Gtk.Window parent, string job_name) throws Error {
        var temp = yield export_temp (view);
        yield OculusCraft.Printing.print ("cellmere", temp, parent, job_name, "sheet");
    }
}
