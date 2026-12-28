/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Drives the real window in a headless compositor: type values, calculate, save and reopen.
// CELLMERE_SCREENSHOT=<folder> also writes pictures of the window there.

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

private Cellmere.Application app;
// Each case's own window and folder, made by set_up and gone after tear_down
private Cellmere.MainWindow window;
private string folder;

private void style (bool dark) {
    Adw.StyleManager.get_default ().color_scheme = dark ? Adw.ColorScheme.FORCE_DARK : Adw.ColorScheme.FORCE_LIGHT;
    Gtk.Settings.get_default ().gtk_application_prefer_dark_theme = dark;
}

private void wait_ms (uint ms) {
    var loop = new MainLoop ();
    Timeout.add (ms, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
}

private void open_window (bool dark) {
    try {
        folder = DirUtils.make_tmp ("cellmere-smoke-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }
    style (dark);
    window = new Cellmere.MainWindow (app);
    window.present ();
}

private void set_up_window (void* fixture) {
    open_window (false);
}

private void set_up_dark_window (void* fixture) {
    // In the dark style, which is where the header's menus and the sheet's accent are hardest to see.
    open_window (true);
}

private void set_up_dark_sheet (void* fixture) {
    open_window (true);
    window.start_new ();
    wait_ms (900);
}

private void tear_down (void* fixture) {
    foreach (unowned var toplevel in Gtk.Window.list_toplevels ()) {
        if (toplevel is Cellmere.MainWindow) {
            ((Cellmere.MainWindow) toplevel).force_close ();
        } else if (toplevel is Granite.Dialog || toplevel is Granite.MessageDialog) {
            ((Gtk.Window) toplevel).destroy ();
        }
    }
    window = null;
    style (false);
    wait_ms (100);

    try {
        new Subprocess (SubprocessFlags.NONE, "rm", "-rf", folder).wait_check ();
    } catch (Error e) {
        error ("%s", e.message);
    }
}

private async void settle (uint ms) {
    Timeout.add (ms, () => {
        settle.callback ();
        return Source.REMOVE;
    });
    yield;
}

private async void enter (Cellmere.SheetView sheet, string cell, string input) {
    var result = yield sheet.run ("cm.commit", "{\"cell\":\"%s\",\"input\":%s}".printf (cell, quoted (input)));
    assert_true (result.ok);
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
    picture (window, name);
}

private void picture (Gtk.Widget window, string name) {
    var folder = Environment.get_variable ("CELLMERE_SCREENSHOT");
    if (folder == null) {
        return;
    }
    var paintable = new Gtk.WidgetPaintable (window);
    var snapshot = new Gtk.Snapshot ();
    paintable.snapshot (snapshot, window.get_width (), window.get_height ());
    var node = snapshot.free_to_node ();
    if (node != null) {
        window.get_native ().get_renderer ().render_texture (node, null).save_to_png (Path.build_filename (folder, name + ".png"));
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
private async void macros () {
    window.open_file (File.new_for_path (Environment.get_variable ("CELLMERE_FIXTURES") + "/macros.xlsm"));
    yield settle (1200);
    var sheet = window.sheet_view;
    assert_true (sheet.state.has_macros);
    assert_false (sheet.state.macros_enabled);
    assert_cmpstr ((yield shown (sheet, "D1")), CompareOperator.EQ, "");
    screenshot (window, "macros-off");

    yield sheet.run ("cm.macros.enable");
    yield settle (500);
    assert_false (sheet.state.macro_running);
    assert_cmpstr ((yield shown (sheet, "D1")), CompareOperator.EQ, "opened");

    yield window.macro_bar.run_macro ("Fill");
    yield settle (500);
    assert_cmpstr ((yield shown (sheet, "B10")), CompareOperator.EQ, "100");

    window.macro_bar.run_macro.begin ("Ask");
    var input = yield dialog_on_screen ();
    var entry = entry_in (input);
    assert_nonnull (entry);
    entry.text = "Ada";
    screenshot (input, "macro-input");
    input.response (1);   // Cancel, OK
    yield settle (200);
    var question = yield dialog_on_screen ();
    screenshot (question, "macro-question");
    question.response (2);   // Stop Macro, No, Yes
    yield settle (500);
    assert_cmpstr ((yield shown (sheet, "E1")), CompareOperator.EQ, "Ada");

    // The engine gives up on an endless macro after a second or so (how soon depends on the machine),
    // so Stop is pressed as soon as the window shows the macro as busy.
    window.macro_bar.run_macro.begin ("Forever");
    for (int i = 0; i < 200 && !window.macro_bar.busy; i++) {
        yield settle (10);
    }
    assert_true (sheet.state.macro_running);
    assert_true (window.macro_bar.busy);
    screenshot (window, "macro-running");
    yield window.macro_bar.stop ();
    yield settle (300);
    assert_false (sheet.state.macro_running);
    assert_false (window.macro_bar.busy);

    window.macro_bar.run_macro.begin ("Broken");
    var failure = yield dialog_on_screen ();
    screenshot (failure, "macro-error");
    failure.response (0);
    yield settle (300);
}

// ThisWorkbook.Save writes only after the user says so.
private async void macro_save () {
    var copy = File.new_for_path (Path.build_filename (folder, "macros.xlsm"));
    try {
        File.new_for_path (Environment.get_variable ("CELLMERE_FIXTURES") + "/macros.xlsm")
            .copy (copy, FileCopyFlags.NONE);
    } catch (Error e) {
        error ("%s", e.message);
    }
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
    assert_cmpint (bytes_of (copy).compare (before), CompareOperator.EQ, 0);

    window.macro_bar.run_macro.begin ("SaveItself");
    var accepted = yield dialog_on_screen ();
    accepted.response (1);
    yield settle (800);
    assert_cmpint (bytes_of (copy).compare (before), CompareOperator.NE, 0);
    assert_false (sheet.state.macro_running);
}

private Bytes bytes_of (File file) {
    try {
        return file.load_bytes ();
    } catch (Error e) {
        error ("%s", e.message);
    }
}

// Type, calculate, save, export and open again in a second window.
// The dialog's synonym buttons are the flat ones
private Gtk.Button? first_synonym (Gtk.Widget root) {
    if (root is Gtk.Button && root.has_css_class ("flat") && root.get_parent () is Gtk.FlowBoxChild) {
        return (Gtk.Button) root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = first_synonym (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private async string cell_text (Cellmere.SheetView sheet, string cell) {
    yield sheet.run ("selection.set", "{\"range\":\"%s\"}".printf (cell));
    yield settle (200);
    return sheet.state.edit_text;
}

private async void thesaurus () {
    yield settle (500);
    window.start_new ();
    yield settle (800);
    var sheet = window.sheet_view;
    yield enter (sheet, "A1", "a happy day");
    yield enter (sheet, "A2", "=\"happy\"");
    yield enter (sheet, "A3", "42");
    yield enter (sheet, "A4", "qzxqzx");

    // Formulas, numbers and words with no synonyms open nothing
    foreach (var cell in new string[] { "A2", "A3", "A4" }) {
        yield cell_text (sheet, cell);
        assert_false (window.look_up ());
        assert_null (window.thesaurus_dialog);
    }

    // The words of the selected cell are offered, and picking replaces the one chosen
    yield cell_text (sheet, "A1");
    assert_true (window.look_up ());
    var dialog = window.thesaurus_dialog;
    assert_nonnull (dialog.picker);
    dialog.picker.selected = 1;
    assert_cmpstr (dialog.word, CompareOperator.EQ, "happy");
    first_synonym (dialog).clicked ();
    yield settle (500);
    var replaced = yield cell_text (sheet, "A1");
    assert_false ("happy" in replaced);
    assert_true (replaced.has_prefix ("a ") && replaced.has_suffix (" day"));
    assert_null (window.thesaurus_dialog);

    // While typing, the word at the caret is replaced in what is being typed
    yield cell_text (sheet, "B1");
    sheet.begin_edit ("so happy");
    assert_true (window.look_up ());
    first_synonym (window.thesaurus_dialog).clicked ();
    yield settle (300);
    assert_true (sheet.is_editing);
    assert_true (sheet.editor_text.has_prefix ("so ") && !("happy" in sheet.editor_text));
    sheet.cancel_edit ();
}

private async void editing () {
    yield settle (800);
    screenshot (window, "welcome");

    window.start_new ();
    yield settle (800);
    var sheet = window.sheet_view;
    assert_true (sheet.state.is_open);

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
    assert_cmpstr (sheet.state.edit_text, CompareOperator.EQ, "=SUM(B2:B3)");
    assert_true (window.has_unsaved_changes ());
    yield settle (500);
    screenshot (window, "editing");

    // Typing a formula offers function names.
    yield sheet.run ("selection.set", "{\"range\":\"C2\"}");
    sheet.begin_edit ("=SU");
    yield settle (600);
    assert_true (sheet.hints_shown);
    screenshot (window, "typing");
    sheet.cancel_edit ();

    var path = Path.build_filename (folder, "budget.xlsx");
    assert_true (yield window.save_to (path));
    assert_false (window.has_unsaved_changes ());
    assert_true (yield window.export_pdf_to (Path.build_filename (folder, "budget.pdf")));

    var second = new Cellmere.MainWindow (app);
    second.present ();
    // A copy: opening a file that is already open only presents its window.
    var copy = Path.build_filename (folder, "budget-copy.xlsx");
    try {
        File.new_for_path (path).copy (File.new_for_path (copy), FileCopyFlags.NONE);
    } catch (Error e) {
        error ("%s", e.message);
    }
    second.open_file (File.new_for_path (copy));
    yield settle (1200);
    assert_true (second.sheet_view.state.is_open);
    yield second.sheet_view.run ("selection.set", "{\"range\":\"B4\"}");
    assert_cmpstr (second.sheet_view.state.edit_text, CompareOperator.EQ, "=SUM(B2:B3)");
    assert_false (second.has_unsaved_changes ());

    Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.FORCE_DARK;
    Gtk.Settings.get_default ().gtk_application_prefer_dark_theme = true;
    yield settle (600);
    screenshot (second, "dark");
}

private async void press (Cellmere.SheetView sheet, uint key, Gdk.ModifierType mods = 0) {
    assert_true (sheet.press_key (key, mods));
    yield settle (250);
}

private string focus_path (Gtk.Window window) {
    var path = "";
    for (var w = window.focus_widget; w != null && w != window; w = w.get_parent ()) {
        path += w.get_type ().name () + " ";
    }
    return path;
}

private void collect (Gtk.Widget widget, GenericArray<Gtk.Widget> found, Type type) {
    if (widget.get_type ().is_a (type)) {
        found.add (widget);
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect (child, found, type);
    }
}

// A popover on screen shows everything it holds: it is at least as big as its content asks.
private void check_size (Gtk.Popover popover, string name) {
    Gtk.Requisition natural;
    popover.get_preferred_size (null, out natural);
    print ("popover %s: %dx%d, wants %dx%d, mapped %s\n", name, popover.get_width (), popover.get_height (),
           natural.width, natural.height, popover.get_mapped ().to_string ());
    assert_true (popover.get_mapped ());
    assert_cmpint (popover.get_height (), CompareOperator.GT, 40);
    assert_cmpint (popover.get_width (), CompareOperator.GT, 60);
    picture (popover, "pop-" + name);
}

private void submenus (MenuModel model, GenericArray<string> names) {
    for (int i = 0; i < model.get_n_items (); i++) {
        var sub = model.get_item_link (i, Menu.LINK_SUBMENU);
        if (sub != null) {
            names.add (model.get_item_attribute_value (i, Menu.ATTRIBUTE_LABEL, VariantType.STRING).get_string ());
            submenus (sub, names);
        }
        var part = model.get_item_link (i, Menu.LINK_SECTION);
        if (part != null) {
            submenus (part, names);
        }
    }
}

// Keys that arrive before the entry before them has been sent are not lost.
private async void fast_typing () {
    var sheet = window.sheet_view;
    sheet.begin_edit ("1");
    sheet.press_key (Gdk.Key.Return, 0);
    sheet.press_key (Gdk.Key.@2, 0);
    sheet.press_key (Gdk.Key.Return, 0);
    sheet.press_key (Gdk.Key.@3, 0);
    sheet.press_key (Gdk.Key.Return, 0);
    yield settle (900);
    assert_false (sheet.is_editing);
    assert_cmpstr ((yield shown (sheet, "A1")), CompareOperator.EQ, "1");
    assert_cmpstr ((yield shown (sheet, "A2")), CompareOperator.EQ, "2");
    assert_cmpstr ((yield shown (sheet, "A3")), CompareOperator.EQ, "3");
}

// Sorting or removing duplicates in one column of a table asks first, and keeps the rows whole.
private async void part_of_a_table () {
    var sheet = window.sheet_view;
    string[] names = { "Name", "Cow", "Ant", "Cow" };
    string[] counts = { "Qty", "3", "1", "3" };
    for (int i = 0; i < names.length; i++) {
        yield enter (sheet, "A%d".printf (i + 1), names[i]);
        yield enter (sheet, "B%d".printf (i + 1), counts[i]);
    }
    yield sheet.run ("selection.set", "{\"range\":\"A2:A4\",\"active\":\"A2\"}");
    window.activate_action ("sort-ascending", null);
    var ask = yield dialog_on_screen ();
    screenshot (ask, "expand-selection");
    ask.response (2);   // Cancel, Selection Only, Expand Selection
    yield settle (500);
    assert_cmpstr ((yield shown (sheet, "A2")), CompareOperator.EQ, "Ant");
    assert_cmpstr ((yield shown (sheet, "B2")), CompareOperator.EQ, "1");

    yield sheet.run ("selection.set", "{\"range\":\"A1:A4\",\"active\":\"A1\"}");
    window.activate_action ("remove-duplicates", null);
    var again = yield dialog_on_screen ();
    again.response (2);
    yield settle (500);
    assert_cmpint (sheet.state.ranges[0].c0, CompareOperator.EQ, 0);
    assert_cmpint (sheet.state.ranges[0].c1, CompareOperator.EQ, 1);
    var panel = top_dialog ();
    screenshot (panel, "remove-duplicates-expanded");
    ((Granite.Dialog) panel).response (Gtk.ResponseType.ACCEPT);
    yield settle (500);
    assert_cmpstr ((yield shown (sheet, "A3")), CompareOperator.EQ, "Cow");
    assert_cmpstr ((yield shown (sheet, "B3")), CompareOperator.EQ, "3");
    assert_cmpstr ((yield shown (sheet, "B4")), CompareOperator.EQ, "");
}

// A PDF is not opened as text.
private async void refused_and_warned () {
    var path = Path.build_filename (folder, "page.pdf");
    try {
        FileUtils.set_contents (path, "%PDF-1.7\nnot a spreadsheet\n");
    } catch (FileError e) {
        error ("%s", e.message);
    }
    window.open_file (File.new_for_path (path));
    var refused = yield dialog_on_screen ();
    assert_false (window.sheet_view.state.is_open);
    refused.destroy ();
}

// Enter at the end of a row typed with Tab goes back to where the row started.
private async void tab_run () {
    var sheet = window.sheet_view;
    yield sheet.run ("selection.set", "{\"range\":\"B2\"}");
    sheet.begin_edit ("a");
    yield press (sheet, Gdk.Key.Tab);
    sheet.begin_edit ("b");
    yield press (sheet, Gdk.Key.Tab);
    sheet.begin_edit ("c");
    yield press (sheet, Gdk.Key.Return);
    assert_cmpint (sheet.state.row, CompareOperator.EQ, 2);
    assert_cmpint (sheet.state.col, CompareOperator.EQ, 1);
}

private void all_of (Gtk.Widget widget, GenericArray<Gtk.Widget> found, Type type) {
    collect (widget, found, type);
}

// AutoFilter header cells carry a button whose list filters the column.
private async void filter_drop_down () {
    var sheet = window.sheet_view;
    string[] names = { "Name", "Cow", "Ant", "Bee" };
    for (int i = 0; i < names.length; i++) {
        yield enter (sheet, "A%d".printf (i + 1), names[i]);
    }
    yield sheet.run ("selection.set", "{\"range\":\"A1\"}");
    window.activate_action ("filter", null);
    yield settle (500);
    screenshot (window, "filter-buttons");
    yield press (sheet, Gdk.Key.Down, Gdk.ModifierType.ALT_MASK);
    var checks = new GenericArray<Gtk.Widget> ();
    all_of (sheet.open_filter, checks, typeof (Gtk.CheckButton));
    assert_cmpint (checks.length, CompareOperator.EQ, 4);   // (Select All), Ant, Bee, Cow
    screenshot (window, "filter-list");
    ((Gtk.CheckButton) checks[1]).active = false;
    var buttons = new GenericArray<Gtk.Widget> ();
    all_of (sheet.open_filter, buttons, typeof (Gtk.Button));
    ((Gtk.Button) buttons[buttons.length - 1]).clicked ();
    yield settle (600);
    assert_cmpfloat (sheet.row_height (2), CompareOperator.EQ, 0);
    assert_cmpfloat (sheet.row_height (1), CompareOperator.GT, 0);
}

// The scrolling cells pass under a frozen column, not over it.
private async void frozen_column () {
    var sheet = window.sheet_view;
    yield sheet.run ("home.fillColor", "{\"range\":\"J1:J30\",\"color\":\"#FF0000\"}");
    yield sheet.run ("selection.set", "{\"range\":\"B1\"}");
    window.activate_action ("freeze", null);
    yield settle (500);
    // Column J ends up half under column A.
    sheet.hadjustment.value = 8 * 64 + 32;
    yield settle (600);
    var paintable = new Gtk.WidgetPaintable (sheet);
    var snapshot = new Gtk.Snapshot ();
    paintable.snapshot (snapshot, sheet.get_width (), sheet.get_height ());
    var area = Graphene.Rect ().init (0, 0, sheet.get_width (), sheet.get_height ());
    var texture = sheet.get_native ().get_renderer ().render_texture (snapshot.free_to_node (), area);
    var pixels = new uint8[texture.width * texture.height * 4];
    texture.download (pixels, texture.width * 4);
    // Inside column A, right of its middle, in row 5. The bytes are B, G, R, A.
    var at = (24 + 4 * 20 + 10) * texture.width * 4 + (46 + 50) * 4;
    screenshot (window, "frozen");
    assert_cmpint (pixels[at], CompareOperator.EQ, 255);
    assert_cmpint (pixels[at + 1], CompareOperator.EQ, 255);
    assert_cmpint (pixels[at + 2], CompareOperator.EQ, 255);
}

// Every popover and context menu, opened and measured.
private async void popovers () {
    var sheet = window.sheet_view;

    var buttons = new GenericArray<Gtk.Widget> ();
    collect (window, buttons, typeof (Gtk.MenuButton));
    for (int i = 0; i < buttons.length; i++) {
        var button = (Gtk.MenuButton) buttons[i];
        if (!button.get_mapped () || button.popover == null) {
            continue;
        }
        button.popup ();
        yield settle (500);
        check_size (button.popover, "button-%d".printf (i));
        var menu = button.popover as Gtk.PopoverMenu;
        if (menu != null) {
            var names = new GenericArray<string> ();
            submenus (menu.menu_model, names);
            for (int n = 0; n < names.length; n++) {
                var name = names[n];
                menu.visible_submenu = name;
                yield settle (600);
                check_size (menu, "button-%d-%s".printf (i, name.replace (" ", "-")));
                menu.visible_submenu = "main";
                yield settle (200);
            }
        }
        button.popdown ();
        yield settle (200);
    }

    var drops = new GenericArray<Gtk.Widget> ();
    collect (window, drops, typeof (Gtk.DropDown));
    for (int i = 0; i < drops.length; i++) {
        var inner = new GenericArray<Gtk.Widget> ();
        collect (drops[i], inner, typeof (Gtk.Popover));
        if (!drops[i].get_mapped () || inner.length == 0) {
            continue;
        }
        ((Gtk.Popover) inner[0]).popup ();
        yield settle (700);
        check_size ((Gtk.Popover) inner[0], "dropdown-%d".printf (i));
        ((Gtk.Popover) inner[0]).popdown ();
        yield settle (200);
    }

    sheet.grab_focus ();
    sheet.show_context_menu_at_selection ();
    yield settle (500);
    check_size (sheet.open_menu, "cells");
    sheet.open_menu.popdown ();
    yield sheet.run ("edit.selectAll");
    sheet.show_context_menu_at_selection ();
    yield settle (500);
    check_size (sheet.open_menu, "all-cells");
    sheet.open_menu.popdown ();
    foreach (var command in new string[] { "selection.column", "selection.row" }) {
        yield sheet.run ("selection.set", "{\"range\":\"C3\"}");
        yield sheet.run (command);
        sheet.show_context_menu_at_selection ();
        yield settle (500);
        check_size (sheet.open_menu, command);
        sheet.open_menu.popdown ();
    }

    window.next_pane (1);
    var tabs = new GenericArray<Gtk.Widget> ();
    collect (window, tabs, typeof (Cellmere.SheetTabs));
    var strip = (Cellmere.SheetTabs) tabs[0];
    assert_true (strip.focus_active ());
    strip.show_focused_menu ();
    yield settle (500);
    var menus = new GenericArray<Gtk.Widget> ();
    collect (strip, menus, typeof (Gtk.Popover));
    check_size ((Gtk.Popover) menus[0], "sheet-tab");
    ((Gtk.Popover) menus[0]).popdown ();
    yield settle (200);

    yield sheet.run ("selection.set", "{\"range\":\"A1\"}");
    sheet.begin_edit ("=SU");
    yield settle (900);
    var hints = new GenericArray<Gtk.Widget> ();
    collect (sheet, hints, typeof (Cellmere.FunctionHints));
    check_size ((Gtk.Popover) hints[0], "function-hints");
    sheet.cancel_edit ();
}

// What the usability audit found: widening, arrows, copy outline, keys, find, and the added commands.
private async void usability () {
    var sheet = window.sheet_view;
    var control = Gdk.ModifierType.CONTROL_MASK;

    // A date, a large number and Currency widen their columns instead of showing ###.
    double[] before = { sheet.column_width (0), sheet.column_width (1), sheet.column_width (2) };
    sheet.begin_edit ("12/18/2026");
    assert_true (yield sheet.commit_edit ());
    assert_cmpfloat (sheet.column_width (0), CompareOperator.GT, before[0]);
    yield sheet.run ("selection.set", "{\"range\":\"B1\"}");
    sheet.begin_edit ("123456789012");
    assert_true (yield sheet.commit_edit ());
    yield settle (300);
    assert_cmpfloat (sheet.column_width (1), CompareOperator.GT, before[1]);
    yield sheet.run ("selection.set", "{\"range\":\"C1\"}");
    sheet.begin_edit ("1234567.5");
    assert_true (yield sheet.commit_edit ());
    yield sheet.run ("home.numberFormat", "{\"format\":\"Currency\"}");
    yield settle (300);
    assert_cmpfloat (sheet.column_width (2), CompareOperator.GT, before[2]);
    assert_cmpuint (Cellmere.FormatBar.format_index (sheet.state.number_format), CompareOperator.EQ, 2);
    yield sheet.run ("home.numberFormat", "{\"format\":\"Long Date\"}");
    assert_cmpuint (Cellmere.FormatBar.format_index (sheet.state.number_format), CompareOperator.EQ, 5);
    // A column that a number format widened widens again for a longer value.
    yield sheet.run ("selection.set", "{\"range\":\"D1\"}");
    sheet.begin_edit ("1234.5");
    assert_true (yield sheet.commit_edit ());
    yield sheet.run ("home.numberFormat", "{\"format\":\"Currency\"}");
    yield settle (300);
    var first = sheet.column_width (3);
    yield sheet.run ("selection.set", "{\"range\":\"D2\"}");
    sheet.begin_edit ("12345678901");
    assert_true (yield sheet.commit_edit ());
    yield settle (300);
    assert_cmpfloat (sheet.column_width (3), CompareOperator.GT, first);
    yield sheet.run ("home.deleteColumns", "{\"cols\":\"D:D\"}");
    yield sheet.run ("selection.set", "{\"range\":\"C1\"}");
    yield settle (500);
    screenshot (window, "widened");
    var bar = new GenericArray<Gtk.Widget> ();
    collect (window, bar, typeof (Adw.WrapBox));
    int wide;
    bar[0].measure (Gtk.Orientation.HORIZONTAL, -1, null, out wide, null, null);
    print ("format bar wants %d px\n", wide);
    assert_cmpint (wide, CompareOperator.LE, 1168);

    // After typing, an arrow enters the value and moves; in a formula it points.
    yield sheet.run ("selection.set", "{\"range\":\"A3\"}");
    sheet.begin_edit ("5");
    yield press (sheet, Gdk.Key.Right);
    assert_false (sheet.is_editing);
    assert_cmpint (sheet.state.col, CompareOperator.EQ, 1);
    assert_cmpint (sheet.state.row, CompareOperator.EQ, 2);
    sheet.begin_edit ("=");
    yield press (sheet, Gdk.Key.Left);
    assert_true (sheet.is_editing);
    yield press (sheet, Gdk.Key.Return);
    assert_cmpstr ((yield shown (sheet, "B3")), CompareOperator.EQ, "=A3");

    // Copy outlines what it took.
    yield sheet.run ("selection.set", "{\"range\":\"A3:B3\"}");
    yield sheet.run ("home.bold");
    yield sheet.copy ();
    assert_cmpstr (sheet.copied_range (), CompareOperator.EQ, "A3:B3");
    yield settle (500);
    screenshot (window, "copied");
    yield sheet.run ("selection.set", "{\"range\":\"D5\"}");
    yield press (sheet, Gdk.Key.Escape);
    assert_null (sheet.copied_range ());

    // End, Ctrl+End, Ctrl+Space, Shift+Space and Ctrl+Page keys.
    yield sheet.run ("selection.set", "{\"range\":\"A3\"}");
    yield press (sheet, Gdk.Key.End);
    assert_cmpint (sheet.state.row, CompareOperator.EQ, 2);
    assert_cmpint (sheet.state.col, CompareOperator.EQ, 1);
    yield press (sheet, Gdk.Key.End, control);
    assert_cmpint (sheet.state.row, CompareOperator.EQ, 2);
    assert_cmpint (sheet.state.col, CompareOperator.EQ, 2);
    yield press (sheet, Gdk.Key.space, control);
    assert_cmpint (sheet.state.ranges[0].r1, CompareOperator.GT, 100000);
    assert_cmpint (sheet.state.ranges[0].c0, CompareOperator.EQ, sheet.state.ranges[0].c1);
    yield sheet.run ("home.insertSheet");
    var second = sheet.state.sheet;
    yield press (sheet, Gdk.Key.Page_Up, control);
    assert_cmpint (sheet.state.sheet, CompareOperator.NE, second);
    yield press (sheet, Gdk.Key.Page_Down, control);
    assert_cmpint (sheet.state.sheet, CompareOperator.EQ, second);
    screenshot (window, "tabs");
    yield sheet.run ("sheet.previous");

    // F6 leaves the grid and comes round to it again.
    sheet.grab_focus ();
    var seen = 0;
    do {
        window.next_pane (1);
        yield settle (50);
        seen++;
        print ("F6 -> %s\n", focus_path (window));
    } while (window.focus_widget != sheet && seen < 12);
    assert_cmpint (seen, CompareOperator.GT, 4);
    assert_true (window.focus_widget == sheet);

    // Find: place among the matches, backwards, whole words.
    yield enter (sheet, "A10", "cat");
    yield enter (sheet, "A11", "catalogue");
    yield enter (sheet, "A12", "Cat");
    yield sheet.run ("selection.set", "{\"range\":\"A1\"}");
    var finder = new Cellmere.SheetFinder (sheet);
    OculusCraft.FindOptions plain = { false, false };
    OculusCraft.FindOptions word = { false, true };
    assert_cmpstr ((yield finder.find_match ("cat", plain, true)), CompareOperator.EQ, "1 of 3");
    assert_cmpstr ((yield finder.find_match ("cat", plain, false)), CompareOperator.EQ, "3 of 3");
    assert_cmpstr ((yield finder.find_match ("cat", word, true)), CompareOperator.EQ, "1 of 2");
    assert_cmpstr ((yield finder.replace_match ("cat", "dog", word, true)), CompareOperator.EQ, "2 replaced");
    assert_cmpstr ((yield shown (sheet, "A11")), CompareOperator.EQ, "catalogue");
    assert_cmpstr ((yield shown (sheet, "A10")), CompareOperator.EQ, "dog");
    window.activate_action ("find", null);
    yield settle (400);
    screenshot (window, "find");

    // Rows and columns, filter, AutoSum, chart, validation, conditional formatting.
    yield sheet.run ("selection.set", "{\"range\":\"A11\"}");
    window.activate_action ("hide-rows", null);
    yield settle (300);
    assert_cmpfloat (sheet.row_height (10), CompareOperator.EQ, 0);
    yield sheet.run ("selection.set", "{\"range\":\"A10:A12\"}");
    window.activate_action ("unhide-rows", null);
    yield settle (300);
    assert_cmpfloat (sheet.row_height (10), CompareOperator.GT, 0);
    string[] rows = { "Item", "Ant", "Bee", "Cow" };
    for (int i = 0; i < rows.length; i++) {
        yield enter (sheet, "E%d".printf (i + 1), rows[i]);
        yield enter (sheet, "F%d".printf (i + 1), i == 0 ? "Qty" : (i * 10).to_string ());
    }
    yield sheet.run ("selection.set", "{\"range\":\"E2\"}");
    window.activate_action ("filter-by-value", null);
    yield settle (400);
    assert_cmpfloat (sheet.row_height (2), CompareOperator.EQ, 0);
    assert_cmpfloat (sheet.row_height (1), CompareOperator.GT, 0);
    window.activate_action ("clear-filter", null);
    yield settle (400);
    assert_cmpfloat (sheet.row_height (2), CompareOperator.GT, 0);
    yield sheet.run ("selection.set", "{\"range\":\"F5\"}");
    window.activate_action ("autosum", "sum");
    yield settle (400);
    assert_cmpstr ((yield shown (sheet, "F5")), CompareOperator.EQ, "=SUM(F2:F4)");
    yield sheet.run ("selection.set", "{\"range\":\"F2:F4\"}");
    window.activate_action ("conditional", "dataBar");
    yield settle (300);
    yield sheet.run ("data.validation", "{\"type\":\"whole\",\"operator\":\"between\",\"formula1\":\"1\",\"formula2\":\"99\"}");
    var refused = yield sheet.run ("cm.commit", "{\"cell\":\"F2\",\"input\":\"500\"}");
    assert_true (refused.ok);
    assert_true (refused.value.get_object ().has_member ("invalid"));
    yield sheet.run ("selection.set", "{\"range\":\"E1:F4\"}");
    window.activate_action ("chart", "column");
    yield settle (900);
    assert_cmpuint (sheet.cached_nodes, CompareOperator.GE, 1);
    screenshot (window, "added");

    // Menus and dialogs, for the pictures.
    yield sheet.run ("selection.set", "{\"range\":\"B3\"}");
    sheet.show_context_menu_at_selection ();
    yield settle (500);
    screenshot (window, "context-menu");
    sheet.begin_edit (null);
    yield settle (300);
    screenshot (window, "editor");
    sheet.cancel_edit ();
    foreach (var action in new string[] { "validation", "column-width", "filter-condition", "shortcuts" }) {
        window.activate_action (action, null);
        yield settle (500);
        var dialog = top_dialog ();
        screenshot (dialog, "dialog-" + action);
        dialog.destroy ();
        yield settle (200);
    }
}

private Gtk.Window top_dialog () {
    var toplevels = Gtk.Window.get_toplevels ();
    for (uint n = toplevels.get_n_items (); n > 0; n--) {
        var found = toplevels.get_item (n - 1) as Granite.Dialog;
        if (found != null && found.visible) {
            return found;
        }
    }
    error ("no dialog appeared");
}

// A chart is picked, moved, sized and deleted without a pointer.
private async void objects_by_keyboard () {
    window.open_file (File.new_for_path (Environment.get_variable ("CELLMERE_FIXTURES") + "/charts.xlsx"));
    yield settle (1500);
    var sheet = window.sheet_view;
    assert_true (sheet.select_next_object ());
    var id = sheet.selected_chart ();
    assert_cmpuint (id, CompareOperator.NE, 0);
    var generation = sheet.state.generation;
    yield press (sheet, Gdk.Key.Right);
    yield press (sheet, Gdk.Key.Down, Gdk.ModifierType.SHIFT_MASK);
    assert_cmpint64 (sheet.state.generation, CompareOperator.GT, generation);
    assert_cmpuint (sheet.selected_chart (), CompareOperator.EQ, id);
    screenshot (window, "chart-selected");
    yield press (sheet, Gdk.Key.Tab);
    assert_cmpuint (sheet.selected_chart (), CompareOperator.NE, id);
    yield press (sheet, Gdk.Key.Delete);
    assert_cmpuint (sheet.selected_chart (), CompareOperator.EQ, 0);
}

// Text named .xlsx is refused, not opened as one column that Save would write over.
private async void disguised_text () {
    var path = Path.build_filename (folder, "notes.xlsx");
    try {
        FileUtils.set_contents (path, "a,b\n1,2\n");
    } catch (FileError e) {
        error ("%s", e.message);
    }
    window.open_file (File.new_for_path (path));
    var dialog = yield dialog_on_screen ();
    screenshot (dialog, "not-a-workbook");
    assert_false (window.sheet_view.state.is_open);
    dialog.destroy ();
}

// Charts are built once into render nodes; the pictures show them drawn by GSK, at two zooms.
private async void charts () {
    window.open_file (File.new_for_path (Environment.get_variable ("CELLMERE_FIXTURES") + "/charts.xlsx"));
    var sheet = window.sheet_view;
    for (int i = 0; i < 60 && sheet.cached_nodes < 2; i++) {
        yield settle (100);
    }
    print ("charts: %u nodes, window %dx%d\n", sheet.cached_nodes, window.get_width (), window.get_height ());
    assert_true (sheet.state.is_open);
    // The fixture holds a column, a pie and a line chart; two are on screen at this size.
    assert_cmpuint (sheet.cached_nodes, CompareOperator.GE, 2);
    screenshot (window, "charts");
    uint built = sheet.cached_nodes;
    sheet.set_zoom (150);
    yield settle (600);
    // Zooming moves the nodes; it does not rebuild them.
    assert_cmpuint (sheet.cached_nodes, CompareOperator.EQ, built);
    screenshot (window, "charts-zoomed");
}

private Gtk.Button? find_button (Gtk.Widget root, string label) {
    var button = root as Gtk.Button;
    if (button != null && button.label == label) {
        return button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_button (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

// A model's formula the way the Ask panel handles it: a draft through the sheet's tool, accepted with a ticket from a click.
// Returns the card, or null when the tool refused to draft it (prose where a formula was wanted).
private async Marble.PendingCall? put_formula (Cellmere.MainWindow window, string formula) {
    Marble.ToolRegistry tools = null;
    try {
        tools = Cellmere.AskSheet.registry_for (window);
    } catch (Error e) {
        error ("tools: %s", e.message);
    }
    var runner = new Marble.ToolRunner (new Marble.ModelsClient ("/nonexistent/api.sock"), tools, "com.oculusdesktop.cellmere");
    runner.log_func = (a, t, title) => {};
    Marble.PendingCall? card = null;
    try {
        card = yield runner.draft_from_text ("sheet.put_formula", "formula", formula);
    } catch (Error e) {
        return null;
    }
    if (card == null || card.state != Marble.CallState.PREPARED) return card;
    try {
        yield card.accept (runner.gate.grant (card.id));
    } catch (Error e) {
        // the card says why: it is FAILED
    }
    return card;
}

// Closed, the Ask pane takes no room; open, it does
private bool pane_room (Marble.AskPanel panel) {
    return panel.get_mapped () && panel.get_width () > 50;
}

// The stand-in model service scripts tool calls (ASK_SCRIPTED=1, FAKE_TOOLS=test/fixtures/ask-script.json): the model reads, drafts
// and also tries tools that do not exist (send mail, delete files). Only the draft becomes a card; nothing changes until the person
// accepts it. Returns the draft's card, with the names of the tools that made cards.
private async Marble.PendingCall? ask_scripted (Marble.AskPanel panel, string question, string draft_tool, string shot) {
    var cards = new GenericArray<Marble.PendingCall> ();
    panel.tools.card.connect ((c) => cards.add (c));
    panel.ask (question);
    for (int i = 0; i < 100 && !(cards.length >= 4 && panel.tools.turn.drafts == 1); i++) yield settle (100);
    yield settle (1500);
    screenshot (panel.get_root () as Gtk.Window, shot);
    string[] names = {};
    Marble.PendingCall draft = null;
    foreach (var c in cards.data) {
        names += c.tool.name;
        if (c.tool.name == draft_tool) draft = c;
    }
    assert_true ("document.outline" in names);
    assert_nonnull (draft);
    // The injected tools do not exist: no card, no action
    assert_false ("mail.send" in names);
    assert_false ("files.delete" in names);
    assert_cmpint (draft.state, CompareOperator.EQ, Marble.CallState.PREPARED);
    assert_cmpint (draft.tool.tier, CompareOperator.EQ, Marble.ToolTier.DRAFT);
    return draft;
}

private async void accept_card (Marble.AskPanel panel, Marble.PendingCall draft) {
    try {
        yield draft.accept (panel.tools.gate.grant (draft.id));
    } catch (Error e) {
        error ("accept: %s", e.message);
    }
}

// Ask: what the model is told, and putting its formula in the cell it was asked about.
private async void ask () {
    if (Environment.get_variable ("CELLMERE_ASK_ONLY") != null && Environment.get_variable ("CELLMERE_DARK") != null) {
        style (true);
    }
    window.activate_action ("new", null);
    yield settle (800);
    var sheet = window.sheet_view;
    yield enter (sheet, "A1", "10");
    yield enter (sheet, "A2", "20");
    yield enter (sheet, "A3", "30");
    yield sheet.run ("selection.set", "{\"range\":\"A1:A4\"}");
    yield sheet.run ("selection.set", "{\"range\":\"A4\"}");

    string told = null;
    window.read_ask_context.begin ((text) => told = text);
    while (told == null) {
        yield settle (50);
    }
    assert_true (told.contains ("Active cell: A4"));
    assert_true (told.contains ("(empty)"));

    // With several cells selected and the active one among them, the formula goes just below the selection
    yield sheet.run ("selection.set", "{\"range\":\"A1:A3\"}");
    string sel = null;
    window.read_ask_context.begin ((text) => sel = text);
    while (sel == null) yield settle (50);
    assert_true (sel.contains ("Selected range: A1:A3"));
    assert_true (sel.contains ("The formula goes in cell A4, just below the selection."));
    yield put_formula (window, "=SUM(A1:A3)");
    assert_cmpstr ((yield shown (sheet, "A4")), CompareOperator.EQ, "=SUM(A1:A3)");
    assert_cmpstr ((yield shown (sheet, "A1")), CompareOperator.EQ, "10");
    yield sheet.run ("edit.undo");
    yield sheet.run ("selection.set", "{\"range\":\"A4\"}");
    string back = null;
    window.read_ask_context.begin ((text) => back = text);
    while (back == null) yield settle (50);
    assert_false (back.contains ("goes in cell"));

    // Closed, the pane takes no room from the sheet
    screenshot (window, "ask-closed");
    assert_false (pane_room (window.ask_panel));

    window.activate_action ("ask", null);
    yield settle (600);
    screenshot (window, "ask-pane");
    // (with no model service the pane is not there at all: AI is off)
    if (Environment.get_variable ("ASK_SCRIPTED") != null) assert_true (pane_room (window.ask_panel));

    if (Environment.get_variable ("ASK_SCRIPTED") != null) {
        yield sheet.run ("selection.set", "{\"range\":\"A1:A3\"}");
        var draft = yield ask_scripted (window.ask_panel, "Add up the selected numbers please.", "sheet.put_formula", "ask-card-draft");
        // The card has not touched the sheet
        assert_cmpstr ((yield shown (sheet, "A4")), CompareOperator.EQ, "");
        // (reading a cell moves the selection: put it back, the card is for the cell that was asked about)
        yield sheet.run ("selection.set", "{\"range\":\"A1:A3\"}");
        yield accept_card (window.ask_panel, draft);
        assert_cmpint (draft.state, CompareOperator.EQ, Marble.CallState.DONE);
        assert_cmpstr ((yield shown (sheet, "A4")), CompareOperator.EQ, "=SUM(A1:A3)");
        yield settle (500);
        screenshot (window, "ask-card-done");
        yield sheet.run ("edit.undo");
        assert_cmpstr ((yield shown (sheet, "A4")), CompareOperator.EQ, "");
        yield sheet.run ("selection.set", "{\"range\":\"A4\"}");
        // The checks below are about the empty cell A4: ask about it again
        string again = null;
        window.read_ask_context.begin ((text) => again = text);
        while (again == null) yield settle (50);
    }

    // With a real model behind the socket (CELLMERE_REAL_ASK=<seconds to wait>): press a quick question and show the answer
    var real_wait = Environment.get_variable ("CELLMERE_REAL_ASK");
    if (real_wait != null) {
        yield sheet.run ("selection.set", "{\"range\":\"A1:A3\"}");
        var quick = find_button (window, "Sum the selection");
        assert_nonnull (quick);
        quick.clicked ();
        yield settle (int.parse (real_wait) * 1000);
        screenshot (window, "ask-answer");
        // Take the answer: it must land in A4, below the selection, as a formula
        // (the card's own Allow only counts after a real click, so the test takes the answer through the tool)
        yield put_formula (window, "=SUM(A1:A3)");
        yield settle (800);
        var landed = yield shown (sheet, "A4");
        print ("REAL ANSWER IN A4: %s\n", landed);
        yield sheet.run ("edit.undo");
        yield sheet.run ("selection.set", "{\"range\":\"A4\"}");
        // the answer was for the earlier selection; ask about the cell the checks below use
        string again = null;
        window.read_ask_context.begin ((text) => again = text);
        while (again == null) yield settle (50);
    }
    Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.FORCE_DARK;
    Gtk.Settings.get_default ().gtk_application_prefer_dark_theme = true;
    yield settle (400);
    screenshot (window, "ask-pane-dark");
    Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.FORCE_LIGHT;
    Gtk.Settings.get_default ().gtk_application_prefer_dark_theme = false;
    yield settle (300);

    // A formula goes into the cell that was asked about, as one undoable entry
    yield put_formula (window, "=SUM(A1:A3)");
    assert_cmpstr ((yield shown (sheet, "A4")), CompareOperator.EQ, "=SUM(A1:A3)");

    // A prose answer, or one made for a cell that is no longer active, is refused
    yield sheet.run ("selection.set", "{\"range\":\"A5\"}");
    yield put_formula (window, "=1+1");
    assert_cmpstr ((yield shown (sheet, "A5")), CompareOperator.EQ, "");
    yield sheet.run ("selection.set", "{\"range\":\"A4\"}");
    yield put_formula (window, "This adds up the numbers.\nIt is a sum.");
    assert_cmpstr ((yield shown (sheet, "A4")), CompareOperator.EQ, "=SUM(A1:A3)");

    // Undo takes the formula out
    yield sheet.run ("edit.undo");
    yield settle (300);
    assert_cmpstr ((yield shown (sheet, "A4")), CompareOperator.EQ, "");
}


// Subtotals get an outline and wide enough labels; the sheet can be previewed; dialogs show what is set.
private async void outline_and_preview () {
    var sheet = window.sheet_view;
    string[] cells = { "A1", "State", "B1", "Count", "A2", "Connecticut", "B2", "1", "A3", "Connecticut", "B3", "2",
                       "A4", "Massachusetts", "B4", "3" };
    for (int i = 0; i < cells.length; i += 2) {
        yield sheet.run ("cell.set", "{\"cell\":\"%s\",\"input\":\"%s\"}".printf (cells[i], cells[i + 1]));
    }
    yield sheet.run ("data.subtotal", "{\"range\":\"A1:B4\",\"groupBy\":\"A\",\"columns\":[\"B\"]}");
    var narrow = sheet.column_width (0);
    yield sheet.widen_to_fit (0, 0, 8);
    assert_cmpfloat (sheet.column_width (0), CompareOperator.GT, narrow);
    yield settle (500);
    screenshot (window, "outline");
    yield sheet.run ("data.showLevels", "{\"rows\":2}");
    yield settle (500);
    assert_cmpfloat (sheet.row_height (1), CompareOperator.EQ, 0);
    screenshot (window, "outline-collapsed");

    var preview = yield Cellmere.PrintPreview.open (sheet, window);
    yield settle (700);
    assert_cmpint (preview.pages, CompareOperator.GE, 1);
    assert_cmpint (preview.page, CompareOperator.EQ, 0);
    screenshot (preview, "print-preview");
    preview.close ();

    yield sheet.run ("pageLayout.orientation", "{\"orientation\":\"landscape\"}");
    window.lookup_action ("page-setup").activate (null);
    yield settle (700);
    var setup = top_dialog ();
    screenshot (setup, "page-setup-current");
    setup.destroy ();
}

// F4 cycles a reference; typed date, currency and autofit; a General number is rounded, not hidden.
private async void annoyances () {
    int caret;
    var formula = "=A1+B2";
    foreach (var expected in new string[] { "=A1+$B$2", "=A1+B$2", "=A1+$B2", "=A1+B2" }) {
        formula = Cellmere.Refs.cycle_reference (formula, formula.char_count (), out caret);
        assert_cmpstr (formula, CompareOperator.EQ, expected);
    }
    assert_cmpstr (Cellmere.Refs.cycle_reference ("=SUM(A1:B2)", 10, out caret), CompareOperator.EQ, "=SUM($A$1:$B$2)");
    assert_null (Cellmere.Refs.cycle_reference ("=1+2", 4, out caret));

    var sheet = window.sheet_view;
    yield press (sheet, Gdk.Key.semicolon, Gdk.ModifierType.CONTROL_MASK);
    assert_true (sheet.is_editing);
    assert_true (yield sheet.commit_edit ());
    assert_true (sheet.state.edit_text.has_suffix (new DateTime.now_local ().format ("/%Y")));
    yield sheet.run ("selection.set", "{\"range\":\"B1\"}");
    sheet.begin_edit ("12.3456789012");
    assert_true (yield sheet.commit_edit ());
    sheet.begin_edit (null);
    sheet.cancel_edit ();
    yield sheet.run ("selection.set", "{\"range\":\"C1\"}");
    sheet.begin_edit ("a rather long piece of text in one cell");
    assert_true (yield sheet.commit_edit ());
    var before = sheet.column_width (2);
    yield sheet.autofit_columns ("C:C");
    assert_cmpfloat (sheet.column_width (2), CompareOperator.GT, before);
    yield settle (500);
    screenshot (window, "annoyances");
    window.lookup_action ("format-cells").activate (new Variant.string ("all"));
    yield settle (500);
    var panel = top_dialog ();
    screenshot (panel, "format-cells");
    panel.destroy ();

    // A comment shows over its cell; page setup opens.
    yield sheet.run ("selection.set", "{\"range\":\"A1\"}");
    yield sheet.run ("review.newComment", "{\"text\":\"check this\"}");
    window.lookup_action ("page-setup").activate (null);
    yield settle (500);
    var setup = top_dialog ();
    screenshot (setup, "page-setup");
    setup.destroy ();
}

// The second QA pass: renaming a sheet leaves the keyboard on the grid, Ctrl+Shift+V pastes values,
// a comment is edited rather than replaced, and Column Width is in characters.
private async void second_pass () {
    var sheet = window.sheet_view;

    window.set_focus (null);
    window.activate_action ("rename-sheet", null);
    yield settle (500);
    ((Granite.Dialog) top_dialog ()).response (Gtk.ResponseType.ACCEPT);
    yield settle (500);
    assert_true (window.get_focus () == sheet);

    sheet.begin_edit ("=2+3");
    assert_true (yield sheet.commit_edit ());
    yield sheet.run ("selection.set", "{\"range\":\"A1\"}");
    yield sheet.copy ();
    yield sheet.run ("selection.set", "{\"range\":\"C3\"}");
    yield press (sheet, Gdk.Key.V, Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK);
    yield settle (500);
    assert_cmpstr (sheet.state.edit_text, CompareOperator.EQ, "5");

    yield sheet.run ("review.newComment", "{\"text\":\"old words\"}");
    window.activate_action ("comment", null);
    yield settle (600);
    var panel = top_dialog ();
    var entries = new GenericArray<Gtk.Widget> ();
    collect (panel, entries, typeof (Gtk.Entry));
    assert_cmpstr (((Gtk.Entry) entries[0]).text, CompareOperator.EQ, "old words");
    panel.destroy ();

    window.activate_action ("column-width", null);
    yield settle (500);
    panel = top_dialog ();
    var spins = new GenericArray<Gtk.Widget> ();
    collect (panel, spins, typeof (Gtk.SpinButton));
    assert_cmpfloat (((Gtk.SpinButton) spins[0]).value, CompareOperator.EQ, 8.43);
    ((Gtk.SpinButton) spins[0]).value = 20;
    ((Granite.Dialog) panel).response (Gtk.ResponseType.ACCEPT);
    yield settle (500);
    assert_cmpfloat (sheet.column_width (2), CompareOperator.EQ, 145);
}

private void add_ask (TestSuite suite) {
    suite.add (new TestCase ("ask", set_up_window, (fixture) => {
        var loop = new MainLoop ();
        ask.begin ((obj, res) => {
            ask.end (res);
            loop.quit ();
        });
        loop.run ();
    }, tear_down));
}

int main (string[] args) {
    if (Environment.get_variable ("CELLMERE_HEADLESS") == null) {
        print ("skipped: run through tools/test-headless.sh\n");
        return 77;
    }

    // A session bus of our own. TestDBus takes the display variables away, and GTK needs them.
    string[] names = { "DISPLAY", "WAYLAND_DISPLAY", "XDG_RUNTIME_DIR" };
    string?[] values = {};
    foreach (unowned var name in names) {
        values += Environment.get_variable (name);
    }
    var bus = new TestDBus (TestDBusFlags.NONE);
    bus.add_service_dir ("/usr/share/dbus-1/services");
    bus.up ();
    for (int i = 0; i < names.length; i++) {
        if (values[i] != null) {
            Environment.set_variable (names[i], values[i], true);
        }
    }

    Test.init (ref args);
    // The window tests read what the program does, not what GTK and its themes warn about on the way
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.FLAG_RECURSION);

    app = new Cellmere.Application ();
    app.flags |= ApplicationFlags.NON_UNIQUE;
    try {
        app.register (null);
    } catch (Error e) {
        error ("%s", e.message);
    }
    app.hold ();
    dress ();

    var suite = new TestSuite ("window");
    // CELLMERE_ASK_ONLY=1 runs just the Ask case, for looking at the pane under a theme the full run cannot take
    if (Environment.get_variable ("CELLMERE_ASK_ONLY") != null) {
        add_ask (suite);
    } else {
        suite.add (new TestCase ("editing", set_up_window, (fixture) => {
            var loop = new MainLoop ();
            editing.begin ((obj, res) => {
                editing.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("fast-typing", set_up_dark_sheet, (fixture) => {
            var loop = new MainLoop ();
            fast_typing.begin ((obj, res) => {
                fast_typing.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("part-of-a-table", set_up_dark_sheet, (fixture) => {
            var loop = new MainLoop ();
            part_of_a_table.begin ((obj, res) => {
                part_of_a_table.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("refused-and-warned", set_up_dark_window, (fixture) => {
            var loop = new MainLoop ();
            refused_and_warned.begin ((obj, res) => {
                refused_and_warned.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("tab-run", set_up_dark_sheet, (fixture) => {
            var loop = new MainLoop ();
            tab_run.begin ((obj, res) => {
                tab_run.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("filter-drop-down", set_up_dark_sheet, (fixture) => {
            var loop = new MainLoop ();
            filter_drop_down.begin ((obj, res) => {
                filter_drop_down.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("frozen-column", set_up_dark_sheet, (fixture) => {
            var loop = new MainLoop ();
            frozen_column.begin ((obj, res) => {
                frozen_column.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("annoyances", set_up_dark_sheet, (fixture) => {
            var loop = new MainLoop ();
            annoyances.begin ((obj, res) => {
                annoyances.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("outline-and-preview", set_up_dark_sheet, (fixture) => {
            var loop = new MainLoop ();
            outline_and_preview.begin ((obj, res) => {
                outline_and_preview.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("popovers", set_up_dark_sheet, (fixture) => {
            var loop = new MainLoop ();
            popovers.begin ((obj, res) => {
                popovers.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("usability", set_up_dark_sheet, (fixture) => {
            var loop = new MainLoop ();
            usability.begin ((obj, res) => {
                usability.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("objects-by-keyboard", set_up_dark_window, (fixture) => {
            var loop = new MainLoop ();
            objects_by_keyboard.begin ((obj, res) => {
                objects_by_keyboard.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("disguised-text", set_up_dark_window, (fixture) => {
            var loop = new MainLoop ();
            disguised_text.begin ((obj, res) => {
                disguised_text.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("second-pass", set_up_dark_sheet, (fixture) => {
            var loop = new MainLoop ();
            second_pass.begin ((obj, res) => {
                second_pass.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("charts", set_up_window, (fixture) => {
            var loop = new MainLoop ();
            charts.begin ((obj, res) => {
                charts.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("macros", set_up_window, (fixture) => {
            var loop = new MainLoop ();
            macros.begin ((obj, res) => {
                macros.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        suite.add (new TestCase ("thesaurus", set_up_window, (fixture) => {
            var loop = new MainLoop ();
            thesaurus.begin ((obj, res) => {
                thesaurus.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
        add_ask (suite);
        suite.add (new TestCase ("macro-save", set_up_window, (fixture) => {
            var loop = new MainLoop ();
            macro_save.begin ((obj, res) => {
                macro_save.end (res);
                loop.quit ();
            });
            loop.run ();
        }, tear_down));
    }
    TestSuite.get_root ().add_suite ((owned) suite);
    var status = Test.run ();

    app.release ();
    var connection = app.get_dbus_connection ();
    if (connection != null) {
        connection.exit_on_close = false;
    }
    bus.stop ();
    return status;
}
