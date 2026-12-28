/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Cellmere.Application : OculusCraft.Application {
    public static GLib.Settings settings;
    public static OculusCraft.Recovery recovery;

    static construct {
        GLib.Intl.setlocale (LocaleCategory.ALL, "");
        GLib.Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
        GLib.Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
        GLib.Intl.textdomain (GETTEXT_PACKAGE);
        recovery = new OculusCraft.Recovery ("cellmere", _("Untitled Spreadsheet"), { "xlsx", "xlsm" });
    }

    public Application () {
        base ("com.oculusdesktop.cellmere", _("Start a new spreadsheet"));
    }

    protected override OculusCraft.AppWindow create_window () {
        return new MainWindow (this);
    }

    protected override void configure () {
        settings = new Settings ("com.oculusdesktop.cellmere");
        Style.load ();
        set_accels_for_action ("app.quit", { "<Control>q" });
        set_accels_for_action ("win.new", { "<Control>n" });
        set_accels_for_action ("win.new-from-template", { "<Control><Shift>n" });
        set_accels_for_action ("win.open", { "<Control>o" });
        set_accels_for_action ("win.save", { "<Control>s" });
        set_accels_for_action ("win.save-as", { "<Control><Shift>s" });
        set_accels_for_action ("win.print", { "<Control>p" });
        set_accels_for_action ("win.print-preview", { "<Control>F2", "<Control><Shift>o" });
        set_accels_for_action ("win.macros", { "<Alt>F8" });
        set_accels_for_action ("win.undo", { "<Control>z" });
        set_accels_for_action ("win.redo", { "<Control><Shift>z", "<Control>y" });
        set_accels_for_action ("win.find", { "<Control>f" });
        set_accels_for_action ("win.replace", { "<Control>h" });
        set_accels_for_action ("win.goto", { "<Control>g" });
        set_accels_for_action ("win.thesaurus", { "<Shift>F7" });
        set_accels_for_action ("win.preferences", { "<Control>comma" });
        set_accels_for_action ("win.shortcuts", { "<Control>question", "<Control>F1" });
        set_accels_for_action ("win.full-screen", { "F11" });
        set_accels_for_action ("win.zoom-in", { "<Control>plus", "<Control>equal", "<Control>KP_Add" });
        set_accels_for_action ("win.zoom-out", { "<Control>minus", "<Control>KP_Subtract" });
        set_accels_for_action ("win.zoom-reset", { "<Control>0", "<Control>KP_0" });
        set_accels_for_action ("win.bold", { "<Control>b" });
        set_accels_for_action ("win.italic", { "<Control>i" });
        set_accels_for_action ("win.underline", { "<Control>u" });
        set_accels_for_action ("win.next-pane", { "F6" });
        set_accels_for_action ("win.previous-pane", { "<Shift>F6" });
        set_accels_for_action ("win.find-next", { "F3" });
        set_accels_for_action ("win.find-previous", { "<Shift>F3" });
        set_accels_for_action ("win.autosum::sum", { "<Alt>equal" });
        set_accels_for_action ("win.recommended-chart", { "<Alt>F1" });
        set_accels_for_action ("win.insert-sheet", { "<Shift>F11" });
        set_accels_for_action ("win.format-cells::all", { "<Control>1" });
        set_accels_for_action ("win.comment", { "<Shift>F2" });
        set_accels_for_action ("win.insert-link", { "<Control>k" });
        set_accels_for_action ("win.filter", { "<Control><Shift>l" });
        set_accels_for_action ("win.select-object", { "<Control><Alt>5" });
        set_accels_for_action ("win.ask", { "<Control><Alt>a" });
        set_accels_for_action ("win.group", { "<Alt><Shift>Right" });
        set_accels_for_action ("win.ungroup", { "<Alt><Shift>Left" });
    }
}
