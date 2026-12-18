/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Cellmere.Application : Gtk.Application {
    public static GLib.Settings settings;

    private bool new_document_requested = false;
    private bool recovery_offered = false;

    public Application () {
        Object (
            application_id: "com.oculusdesktop.cellmere",
            flags: ApplicationFlags.HANDLES_OPEN
        );
        add_main_option ("new-document", 'n', OptionFlags.NONE, OptionArg.NONE,
            _("Start a new spreadsheet"), null);
    }

    static construct {
        GLib.Intl.setlocale (LocaleCategory.ALL, "");
        GLib.Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
        GLib.Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
        GLib.Intl.textdomain (GETTEXT_PACKAGE);
    }

    protected override int handle_local_options (VariantDict options) {
        if (!options.contains ("new-document")) {
            return -1;
        }
        try {
            register (null);
        } catch (Error e) {
            warning ("register: %s", e.message);
            return -1;
        }
        if (is_remote) {
            // Cellmere is already running: ask it to make the spreadsheet, then leave.
            activate_action ("new-document", null);
            return 0;
        }
        new_document_requested = true;
        return -1;
    }

    /** Tooltip markup with the accelerators bound to `action`, e.g. "Save  Ctrl+S". */
    public static string accel_tooltip (string action, string label) {
        var app = GLib.Application.get_default () as Gtk.Application;
        var accels = app != null ? app.get_accels_for_action (action) : new string[0];
        return Granite.markup_accel_tooltip (accels, label);
    }

    protected override void startup () {
        base.startup ();
        settings = new Settings ("com.oculusdesktop.cellmere");
        Granite.init ();
        Adw.init ();
        Style.load ();

        var quit_action = new SimpleAction ("quit", null);
        // Close the windows rather than quitting outright, so each can ask about unsaved changes.
        quit_action.activate.connect (() => {
            foreach (var window in get_windows ()) {
                window.close ();
            }
        });
        add_action (quit_action);

        var new_document = new SimpleAction ("new-document", null);
        new_document.activate.connect (() => {
            var win = active_window as MainWindow;
            if (win == null) {
                win = new MainWindow (this);
                win.start_new ();
            } else {
                win.activate_action ("new", null);
            }
            win.present ();
        });
        add_action (new_document);

        set_accels_for_action ("app.quit", { "<Control>q" });
        set_accels_for_action ("win.new", { "<Control>n" });
        set_accels_for_action ("win.new-from-template", { "<Control><Shift>n" });
        set_accels_for_action ("win.open", { "<Control>o" });
        set_accels_for_action ("win.save", { "<Control>s" });
        set_accels_for_action ("win.save-as", { "<Control><Shift>s" });
        set_accels_for_action ("win.print", { "<Control>p" });
        set_accels_for_action ("win.macros", { "<Alt>F8" });
        set_accels_for_action ("win.undo", { "<Control>z" });
        set_accels_for_action ("win.redo", { "<Control><Shift>z", "<Control>y" });
        set_accels_for_action ("win.find", { "<Control>f" });
        set_accels_for_action ("win.replace", { "<Control>h" });
        set_accels_for_action ("win.goto", { "<Control>g" });
        set_accels_for_action ("win.preferences", { "<Control>comma" });
        set_accels_for_action ("win.shortcuts", { "<Control>question", "<Control>F1" });
        set_accels_for_action ("win.full-screen", { "F11" });
        set_accels_for_action ("win.zoom-in", { "<Control>plus", "<Control>equal", "<Control>KP_Add" });
        set_accels_for_action ("win.zoom-out", { "<Control>minus", "<Control>KP_Subtract" });
        set_accels_for_action ("win.zoom-reset", { "<Control>0", "<Control>KP_0" });
        set_accels_for_action ("win.bold", { "<Control>b" });
        set_accels_for_action ("win.italic", { "<Control>i" });
        set_accels_for_action ("win.underline", { "<Control>u" });
    }

    protected override void activate () {
        var win = active_window as MainWindow;
        if (win == null) {
            win = new MainWindow (this);
            if (new_document_requested) {
                win.start_new ();
            }
        } else if (new_document_requested) {
            win.activate_action ("new", null);
        }
        new_document_requested = false;
        win.present ();
        if (!recovery_offered) {
            recovery_offered = true;
            offer_recovery_once_placed (win);
        }
    }

    // A dialog shown before the compositor has placed its window lands in the corner of the screen,
    // partly off it, so wait until the window has focus.
    private void offer_recovery_once_placed (MainWindow win) {
        if (win.is_active) {
            win.offer_recovery ();
            return;
        }
        ulong handler = 0;
        handler = win.notify["is-active"].connect (() => {
            if (win.is_active) {
                win.disconnect (handler);
                win.offer_recovery ();
            }
        });
    }

    protected override void open (File[] files, string hint) {
        activate ();
        var win = (MainWindow) active_window;
        for (int i = 0; i < files.length; i++) {
            // The first uses the window in front; the rest get windows of their own.
            if (i > 0) {
                win = new MainWindow (this);
                win.present ();
            }
            win.open_file (files[i]);
        }
    }
}
