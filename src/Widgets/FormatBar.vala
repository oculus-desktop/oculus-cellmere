/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// The formatting bar, laid out like Quill's: Insert, font, size, character styling, colours and
// alignment, then the spreadsheet controls. It only turns clicks into engine commands.
public class Cellmere.FormatBar : Gtk.Box {
    public signal void command (string name, string? params_json);
    /** Hands keyboard focus back to the sheet after a choice. */
    public signal void done ();

    private bool syncing = false;
    private Gtk.DropDown font_dropdown;
    private Gtk.StringList font_names = new Gtk.StringList (null);
    private Gtk.SpinButton size_spin;
    private Gtk.ToggleButton bold_button;
    private Gtk.ToggleButton italic_button;
    private Gtk.ToggleButton underline_button;
    private Gtk.ToggleButton wrap_button;
    private Gtk.ToggleButton[] align_buttons = {};
    private Gtk.DropDown number_dropdown;

    private const string[] ALIGNMENTS = { "left", "center", "right" };
    private const string[] FORMATS = { "General", "Number", "Currency", "Accounting", "Short Date", "Long Date",
                                       "Time", "Percentage", "Fraction", "Scientific", "Text" };

    construct {
        orientation = Gtk.Orientation.VERTICAL;

        var wrap = new Adw.WrapBox () {
            margin_start = 6,
            margin_end = 6,
            margin_top = 4,
            margin_bottom = 4,
            child_spacing = 12,
            line_spacing = 4
        };

        wrap.append (menu_button (_("Insert"), null, insert_menu ()));

        var families = new GenericArray<string> ();
        Pango.FontFamily[] found;
        get_pango_context ().list_families (out found);
        foreach (var family in found) {
            families.add (family.get_name ());
        }
        families.sort ((a, b) => a.collate (b));
        for (int i = 0; i < families.length; i++) {
            font_names.append (families[i]);
        }
        font_dropdown = new Gtk.DropDown (font_names, new Gtk.PropertyExpression (typeof (Gtk.StringObject), null, "string")) {
            tooltip_text = _("Font"),
            enable_search = true,
            width_request = 170
        };
        font_dropdown.update_property (Gtk.AccessibleProperty.LABEL, _("Font"), -1);
        font_dropdown.notify["selected"].connect (() => {
            var item = font_dropdown.selected_item as Gtk.StringObject;
            if (!syncing && item != null) {
                command ("home.fontName", string_params ("name", item.string));
                done ();
            }
        });

        size_spin = new Gtk.SpinButton.with_range (6, 96, 1) {
            value = 11,
            tooltip_text = _("Font Size"),
            focus_on_click = false,
            width_chars = 3
        };
        size_spin.update_property (Gtk.AccessibleProperty.LABEL, _("Font Size"), -1);
        size_spin.value_changed.connect (() => {
            if (!syncing) {
                command ("home.fontSize", "{\"size\":%d}".printf ((int) size_spin.value));
                done ();
            }
        });

        var face = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        face.append (font_dropdown);
        face.append (size_spin);
        wrap.append (face);
        wrap.append (separator ());

        var character = linked ();
        bold_button = toggle ("format-text-bold-symbolic", _("Bold"), "win.bold", "home.bold");
        italic_button = toggle ("format-text-italic-symbolic", _("Italic"), "win.italic", "home.italic");
        underline_button = toggle ("format-text-underline-symbolic", _("Underline"), "win.underline", "home.underline");
        character.append (bold_button);
        character.append (italic_button);
        character.append (underline_button);
        wrap.append (character);

        var colors = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        colors.append (color_button (_("Text Colour"), "home.fontColor", { 0, 0, 0, 1 }));
        colors.append (color_button (_("Fill Colour"), "home.fillColor", { 1, 1, 0, 1 }));
        var no_fill = plain ("edit-clear-symbolic", _("No Fill"), "home.fillColor", "{\"color\":\"none\"}");
        colors.append (no_fill);
        wrap.append (colors);
        wrap.append (separator ());

        var alignment = linked ();
        string[] icons = { "format-justify-left-symbolic", "format-justify-center-symbolic", "format-justify-right-symbolic" };
        string[] names = { _("Align Left"), _("Centre"), _("Align Right") };
        string[] commands = { "home.alignLeft", "home.alignCenter", "home.alignRight" };
        for (int i = 0; i < ALIGNMENTS.length; i++) {
            var button = toggle (icons[i], names[i], null, commands[i]);
            align_buttons += button;
            alignment.append (button);
        }
        wrap.append (alignment);
        wrap.append (separator ());

        var cells = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        cells.append (menu_button (_("Borders"), null, borders_menu ()));
        cells.append (menu_button (_("Merge"), null, merge_menu ()));
        wrap_button = toggle ("format-text-rich-symbolic", _("Wrap Text"), null, "home.wrapText");
        wrap_button.label = _("Wrap");
        cells.append (wrap_button);
        wrap.append (cells);
        wrap.append (separator ());

        string[] format_names = { _("General"), _("Number"), _("Currency"), _("Accounting"), _("Short Date"),
                                  _("Long Date"), _("Time"), _("Percentage"), _("Fraction"), _("Scientific"),
                                  _("Text"), _("Custom") };
        number_dropdown = new Gtk.DropDown.from_strings (format_names) {
            tooltip_text = _("Number Format"),
            width_request = 130
        };
        number_dropdown.update_property (Gtk.AccessibleProperty.LABEL, _("Number Format"), -1);
        number_dropdown.notify["selected"].connect (() => {
            var index = (int) number_dropdown.selected;
            if (!syncing && index >= 0 && index < FORMATS.length) {
                command ("home.numberFormat", string_params ("format", FORMATS[index]));
                done ();
            }
        });
        var numbers = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        numbers.append (number_dropdown);
        var digits = linked ();
        digits.append (text_button ("%", _("Percent Style"), "home.percent"));
        digits.append (text_button (",", _("Comma Style"), "home.comma"));
        digits.append (text_button (".0+", _("Increase Decimals"), "home.increaseDecimal"));
        digits.append (text_button (".0−", _("Decrease Decimals"), "home.decreaseDecimal"));
        numbers.append (digits);
        wrap.append (numbers);

        append (wrap);
        append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
    }

    /** Shows the formatting of the active cell. */
    public void sync (Engine.WorkbookState state) {
        syncing = true;
        // A workbook's font is shown by name even when it is not installed.
        uint at = 0;
        while (at < font_names.get_n_items () && font_names.get_string (at) != state.font) {
            at++;
        }
        if (at == font_names.get_n_items () && state.font != "") {
            font_names.append (state.font);
        }
        if (at < font_names.get_n_items ()) {
            font_dropdown.selected = at;
        }
        size_spin.value = state.font_size;
        bold_button.active = state.bold;
        italic_button.active = state.italic;
        underline_button.active = state.underline;
        wrap_button.active = state.wrap;
        for (int i = 0; i < ALIGNMENTS.length; i++) {
            align_buttons[i].active = state.align == ALIGNMENTS[i];
        }
        number_dropdown.selected = format_index (state.number_format);
        syncing = false;
    }

    // The drop-down entry a format code belongs to; the last entry is Custom.
    private static uint format_index (string code) {
        if (code == "General" || code == "") {
            return 0;
        }
        if (code == "@") {
            return 10;
        }
        if (code.has_suffix ("%")) {
            return 7;
        }
        if (code.has_prefix ("_(")) {
            return 3;
        }
        if (code == "0.00" || code == "#,##0.00") {
            return 1;
        }
        return FORMATS.length;
    }

    private static string string_params (string name, string value) {
        var b = new Json.Builder ();
        b.begin_object ().set_member_name (name).add_string_value (value).end_object ();
        return Json.to_string (b.get_root (), false);
    }

    private Gtk.Widget separator () {
        return new Gtk.Separator (Gtk.Orientation.VERTICAL);
    }

    private Gtk.Box linked () {
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        box.add_css_class ("linked");
        return box;
    }

    private Gtk.ToggleButton toggle (string icon, string label, string? action, string engine_command) {
        var button = new Gtk.ToggleButton () {
            icon_name = icon,
            css_classes = { "flat" },
            focus_on_click = false,
            tooltip_markup = action != null ? OculusCraft.Application.accel_tooltip (action, label) : label
        };
        button.update_property (Gtk.AccessibleProperty.LABEL, label, -1);
        // Not "toggled": that also fires when the button follows the cell.
        button.clicked.connect (() => {
            if (!syncing) {
                command (engine_command, null);
                done ();
            }
        });
        return button;
    }

    private Gtk.Button plain (string icon, string label, string engine_command, string? params_json) {
        var button = new Gtk.Button.from_icon_name (icon) {
            css_classes = { "flat" },
            focus_on_click = false,
            tooltip_text = label
        };
        button.update_property (Gtk.AccessibleProperty.LABEL, label, -1);
        button.clicked.connect (() => {
            command (engine_command, params_json);
            done ();
        });
        return button;
    }

    private Gtk.Button text_button (string text, string label, string engine_command) {
        var button = new Gtk.Button.with_label (text) {
            css_classes = { "flat" },
            focus_on_click = false,
            tooltip_text = label
        };
        button.update_property (Gtk.AccessibleProperty.LABEL, label, -1);
        button.clicked.connect (() => {
            command (engine_command, null);
            done ();
        });
        return button;
    }

    private Gtk.ColorDialogButton color_button (string label, string engine_command, Gdk.RGBA initial) {
        var button = new Gtk.ColorDialogButton (new Gtk.ColorDialog () { title = label, with_alpha = false }) {
            tooltip_text = label,
            rgba = initial
        };
        button.add_css_class ("cellmere-swatch");
        button.update_property (Gtk.AccessibleProperty.LABEL, label, -1);
        button.notify["rgba"].connect (() => {
            Gdk.RGBA? c = button.get_rgba ();
            if (!syncing && c != null) {
                command (engine_command, string_params ("color", "#%02X%02X%02X".printf (
                    (int) Math.round (c.red * 255), (int) Math.round (c.green * 255), (int) Math.round (c.blue * 255))));
                done ();
            }
        });
        return button;
    }

    private Gtk.MenuButton menu_button (string label, string? tooltip, GLib.Menu menu) {
        var button = new Gtk.MenuButton () {
            css_classes = { "flat" },
            label = label,
            tooltip_text = tooltip ?? label,
            menu_model = menu
        };
        button.update_property (Gtk.AccessibleProperty.LABEL, label, -1);
        return button;
    }

    private static GLib.Menu insert_menu () {
        var menu = new GLib.Menu ();
        menu.append (_("Rows Above"), "win.insert-rows");
        menu.append (_("Columns Left"), "win.insert-columns");
        menu.append (_("New Sheet"), "win.insert-sheet");
        var removal = new GLib.Menu ();
        removal.append (_("Delete Rows"), "win.delete-rows");
        removal.append (_("Delete Columns"), "win.delete-columns");
        menu.append_section (null, removal);
        return menu;
    }

    private static GLib.Menu borders_menu () {
        var menu = new GLib.Menu ();
        string[] presets = { "all", "outside", "top", "bottom", "left", "right", "none" };
        string[] names = { _("All Borders"), _("Outside Borders"), _("Top Border"), _("Bottom Border"),
                           _("Left Border"), _("Right Border"), _("No Border") };
        for (int i = 0; i < presets.length; i++) {
            menu.append (names[i], "win.borders::" + presets[i]);
        }
        return menu;
    }

    private static GLib.Menu merge_menu () {
        var menu = new GLib.Menu ();
        menu.append (_("Merge and Centre"), "win.merge-center");
        menu.append (_("Merge Cells"), "win.merge-cells");
        menu.append (_("Unmerge Cells"), "win.unmerge");
        return menu;
    }
}
