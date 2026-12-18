/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Insert › WordArt: the shared gallery with GridCraft's ten presets. The engine knows them by name.
using OculusCraft;

namespace Cellmere.WordArtPicker {
    private WordArtStyle[] presets () {
        return {
            new WordArtStyle ("Classic", _("Classic")) { fill = "#4472c4" },
            new WordArtStyle ("Midnight", _("Midnight")) { fill = "#1b2a49", shadow = "#8a94a6" },
            new WordArtStyle ("Sunrise", _("Sunrise")) { fill = "#f2a33a", outline = "#b5451b", outline_width = 1.5 },
            new WordArtStyle ("Lagoon", _("Lagoon")) { fill = "#1f9e9a", outline = "#0b4f5c", shadow = "#9cc9c7", italic = true },
            new WordArtStyle ("Ember", _("Ember")) { fill = "#d64527", shadow = "#5a1a0e" },
            new WordArtStyle ("Mint Outline", _("Mint Outline")) { fill = "#ffffff", outline = "#2e9b6a", outline_width = 2 },
            new WordArtStyle ("Ink Stamp", _("Ink Stamp")) { fill = "#2f3a8f", outline = "#2f3a8f", outline_width = 0.5 },
            new WordArtStyle ("Orchid", _("Orchid")) { fill = "#8e4fb5", shadow = "#d9c2e8", bold = false, italic = true },
            new WordArtStyle ("Graphite", _("Graphite")) { fill = "#4a4f57", outline = "#ffffff", shadow = "#9aa0a8" },
            new WordArtStyle ("Lime Pop", _("Lime Pop")) { fill = "#a6d61c", outline = "#3f5a00", outline_width = 1.5, shadow = "#6e8b2c", italic = true }
        };
    }

    public void show (SheetView view, Gtk.Widget parent) {
        WordArtTransform[] none = {};
        WordArtDialog.choose (parent, _("Insert WordArt"), presets (), none, _("Your text here"), (text, style, transform) => {
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("text").add_string_value (text);
            b.set_member_name ("style").add_string_value (style);
            b.end_object ();
            view.grab_focus ();
            view.run.begin ("insert.wordArt", Json.to_string (b.get_root (), false));
        });
    }

    /** Format WordArt: new text and, if one is picked, a new preset for the WordArt with this id. */
    public void edit (SheetView view, Gtk.Widget parent, uint32 id) {
        var art = view.word_art_with (id);
        if (art == null) {
            return;
        }
        WordArtTransform[] none = {};
        WordArtDialog.choose (parent, _("Format WordArt"), presets (), none, art.text, (text, style, transform) => {
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("id").add_int_value (id);
            b.set_member_name ("text").add_string_value (text);
            if (style != null) {
                b.set_member_name ("style").add_string_value (style);
            }
            b.end_object ();
            view.grab_focus ();
            view.run.begin ("wordArt.set", Json.to_string (b.get_root (), false));
        }, true, true, _("Apply"));
    }
}
