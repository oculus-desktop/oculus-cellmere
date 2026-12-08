/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Drives the real window in a headless compositor: type values, calculate, save and reopen.
// CELLMERE_SCREENSHOT=<folder> also writes pictures of the window there.

private async void settle (uint ms) {
    Timeout.add (ms, () => {
        settle.callback ();
        return Source.REMOVE;
    });
    yield;
}

private async void enter (Cellmere.SheetView sheet, string cell, string input) {
    var result = yield sheet.run ("cm.commit", "{\"cell\":\"%s\",\"input\":%s}".printf (cell, quoted (input)));
    assert (result.ok);
}

private string quoted (string text) {
    var node = new Json.Node (Json.NodeType.VALUE);
    node.set_string (text);
    return Json.to_string (node, false);
}

private void screenshot (Gtk.Window window, string name) {
    var folder = Environment.get_variable ("CELLMERE_SCREENSHOT");
    if (folder == null) {
        return;
    }
    var paintable = new Gtk.WidgetPaintable (window);
    var snapshot = new Gtk.Snapshot ();
    paintable.snapshot (snapshot, window.get_width (), window.get_height ());
    var node = snapshot.free_to_node ();
    if (node != null) {
        window.get_renderer ().render_texture (node, null).save_to_png (Path.build_filename (folder, name + ".png"));
    }
}

// Optional looks for the screenshots: the host's elementary themes, and the app's own icon.
private void dress () {
    var settings = Gtk.Settings.get_default ();
    var icon_theme = Environment.get_variable ("CELLMERE_ICON_THEME");
    if (icon_theme != null) {
        settings.gtk_icon_theme_name = icon_theme;
    }
    var gtk_theme = Environment.get_variable ("CELLMERE_GTK_THEME");
    if (gtk_theme != null) {
        settings.gtk_theme_name = gtk_theme;
    }
    var icons = Environment.get_variable ("CELLMERE_APP_ICONS");
    if (icons != null) {
        Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).add_search_path (icons);
    }
}

// The message box on screen, once the macro has asked.
private async Granite.MessageDialog dialog_on_screen () {
    for (int i = 0; i < 100; i++) {
        var toplevels = Gtk.Window.get_toplevels ();
        for (uint n = 0; n < toplevels.get_n_items (); n++) {
            var found = toplevels.get_item (n) as Granite.MessageDialog;
            if (found != null && found.visible) {
                return found;
            }
        }
        yield settle (50);
    }
    error ("no dialog appeared");
}

private Gtk.Entry? entry_in (Gtk.Widget widget) {
    if (widget is Gtk.Entry) {
        return (Gtk.Entry) widget;
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = entry_in (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private async string shown (Cellmere.SheetView sheet, string cell) {
    yield sheet.run ("selection.set", "{\"range\":\"%s\"}".printf (cell));
    return sheet.state.edit_text;
}

// Macros the way a user meets them: nothing runs until enabled, then questions and Stop work.
private async void macros (Cellmere.Application app) {
    var window = new Cellmere.MainWindow (app);
    window.present ();
    window.open_file (File.new_for_path (Environment.get_variable ("CELLMERE_FIXTURES") + "/macros.xlsm"));
    yield settle (1200);
    var sheet = window.sheet_view;
    assert (sheet.state.has_macros && !sheet.state.macros_enabled);
    assert ((yield shown (sheet, "D1")) == "");
    screenshot (window, "macros-off");

    yield sheet.run ("cm.macros.enable");
    yield settle (500);
    assert (!sheet.state.macro_running);
    assert ((yield shown (sheet, "D1")) == "opened");

    yield window.macro_bar.run_macro ("Fill");
    yield settle (500);
    assert ((yield shown (sheet, "B10")) == "100");

    window.macro_bar.run_macro.begin ("Ask");
    var input = yield dialog_on_screen ();
    var entry = entry_in (input);
    assert (entry != null);
    entry.text = "Ada";
    screenshot (input, "macro-input");
    input.response (1);   // Cancel, OK
    yield settle (200);
    var question = yield dialog_on_screen ();
    screenshot (question, "macro-question");
    question.response (2);   // Stop Macro, No, Yes
    yield settle (500);
    assert ((yield shown (sheet, "E1")) == "Ada");

    window.macro_bar.run_macro.begin ("Forever");
    yield settle (900);
    assert (sheet.state.macro_running && window.macro_bar.busy);
    screenshot (window, "macro-running");
    yield window.macro_bar.stop ();
    yield settle (300);
    assert (!sheet.state.macro_running && !window.macro_bar.busy);

    window.macro_bar.run_macro.begin ("Broken");
    var failure = yield dialog_on_screen ();
    screenshot (failure, "macro-error");
    failure.response (0);
    yield settle (300);
    window.force_close ();
}

// ThisWorkbook.Save writes only after the user says so.
private async void macro_save (Cellmere.Application app) {
    string folder;
    try {
        folder = DirUtils.make_tmp ("cellmere-save-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }
    var copy = File.new_for_path (Path.build_filename (folder, "macros.xlsm"));
    try {
        File.new_for_path (Environment.get_variable ("CELLMERE_FIXTURES") + "/macros.xlsm")
            .copy (copy, FileCopyFlags.NONE);
    } catch (Error e) {
        error ("%s", e.message);
    }
    var window = new Cellmere.MainWindow (app);
    window.present ();
    window.open_file (copy);
    yield settle (1200);
    var sheet = window.sheet_view;
    yield sheet.run ("cm.macros.enable");
    yield settle (500);

    var before = bytes_of (copy);
    window.macro_bar.run_macro.begin ("SaveItself");
    var declined = yield dialog_on_screen ();
    screenshot (declined, "macro-save");
    declined.response (0);   // Don't Save, Save
    yield settle (500);
    assert (bytes_of (copy).compare (before) == 0);

    window.macro_bar.run_macro.begin ("SaveItself");
    var accepted = yield dialog_on_screen ();
    accepted.response (1);
    yield settle (800);
    assert (bytes_of (copy).compare (before) != 0);
    assert (!sheet.state.macro_running);
    window.force_close ();
    FileUtils.remove (copy.get_path ());
    DirUtils.remove (folder);
}

private Bytes bytes_of (File file) {
    try {
        return file.load_bytes ();
    } catch (Error e) {
        error ("%s", e.message);
    }
}

private async void drive (Cellmere.Application app) {
    app.hold ();
    dress ();
    Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.FORCE_LIGHT;
    Gtk.Settings.get_default ().gtk_application_prefer_dark_theme = false;
    var window = new Cellmere.MainWindow (app);
    window.present ();
    yield settle (800);
    screenshot (window, "welcome");

    window.start_new ();
    yield settle (800);
    var sheet = window.sheet_view;
    assert (sheet.state.is_open);

    string[] cells = { "A1", "B1", "A2", "B2", "A3", "B3", "A4", "B4" };
    string[] values = { "Item", "Cost", "Rent", "1200", "Food", "450.5", "Total", "=SUM(B2:B3)" };
    for (int i = 0; i < cells.length; i++) {
        yield enter (sheet, cells[i], values[i]);
    }
    yield sheet.run ("home.bold", "{\"range\":\"A1:B1\"}");
    yield sheet.run ("home.fillColor", "{\"range\":\"A1:B1\",\"color\":\"#C4E0CF\"}");
    yield sheet.run ("home.borders", "{\"range\":\"A4:B4\",\"preset\":\"top\"}");
    yield sheet.run ("insert.sparkline", "{\"range\":\"B2:B3\",\"location\":\"C4\",\"type\":\"column\"}");
    yield sheet.run ("selection.set", "{\"range\":\"B2:B4\",\"active\":\"B4\"}");
    assert (sheet.state.edit_text == "=SUM(B2:B3)");
    assert (window.has_unsaved_changes ());
    yield settle (500);
    screenshot (window, "editing");

    // Typing a formula offers function names.
    yield sheet.run ("selection.set", "{\"range\":\"C2\"}");
    sheet.begin_edit ("=SU");
    yield settle (600);
    assert (sheet.hints_shown);
    screenshot (window, "typing");
    sheet.cancel_edit ();

    var folder = DirUtils.make_tmp ("cellmere-smoke-XXXXXX");
    var path = Path.build_filename (folder, "budget.xlsx");
    assert (yield window.save_to (path));
    assert (!window.has_unsaved_changes ());
    assert (yield window.export_pdf_to (Path.build_filename (folder, "budget.pdf")));

    var second = new Cellmere.MainWindow (app);
    second.present ();
    second.open_file (File.new_for_path (path));
    yield settle (1200);
    assert (second.sheet_view.state.is_open);
    yield second.sheet_view.run ("selection.set", "{\"range\":\"B4\"}");
    assert (second.sheet_view.state.edit_text == "=SUM(B2:B3)");
    assert (!second.has_unsaved_changes ());

    Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.FORCE_DARK;
    Gtk.Settings.get_default ().gtk_application_prefer_dark_theme = true;
    yield settle (600);
    screenshot (second, "dark");

    second.force_close ();
    window.force_close ();
    Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.FORCE_LIGHT;
    Gtk.Settings.get_default ().gtk_application_prefer_dark_theme = false;
    yield macros (app);
    yield macro_save (app);
    FileUtils.unlink (path);
    FileUtils.unlink (Path.build_filename (folder, "budget.pdf"));
    DirUtils.remove (folder);
    app.release ();
}

int main (string[] args) {
    if (Environment.get_variable ("CELLMERE_HEADLESS") == null) {
        print ("skipped: run through tools/test-headless.sh\n");
        return 77;
    }
    var app = new Cellmere.Application ();
    app.flags |= ApplicationFlags.NON_UNIQUE;
    var done = false;
    app.startup.connect_after (() => drive.begin (app, (obj, res) => {
        drive.end (res);
        done = true;
    }));
    var status = app.run ({ args[0] });
    return status == 0 && done ? 0 : 1;
}
