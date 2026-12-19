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

    private OculusCraft.FormatControls controls = new OculusCraft.FormatControls ("cellmere");
    private OculusCraft.FontPicker fonts;
    private Gtk.SpinButton size_spin;
    private Gtk.ToggleButton bold_button;
    private Gtk.ToggleButton italic_button;
    private Gtk.ToggleButton underline_button;
    private Gtk.ToggleButton wrap_button;
    private OculusCraft.AlignmentGroup alignment_group;
    private Gtk.DropDown number_dropdown;

    private const string[] ALIGNMENTS = { "left", "center", "right" };
    private const string[] FORMATS = { "General", "Number", "Currency", "Accounting", "Short Date", "Long Date",
                                       "Time", "Percentage", "Fraction", "Scientific", "Text" };
    private const string[] CODES = { "General", "0.00", "\"$\"#,##0.00", "_(\"$\"* #,##0.00_);_(\"$\"* \\(#,##0.00\\);_(\"$\"* \"-\"??_);_(@_)",
                                     "m/d/yyyy", "[$-F800]dddd, mmmm dd, yyyy", "[$-F400]h:mm:ss AM/PM", "0.00%",
                                     "# ?/?", "0.00E+00", "@" };

    construct {
        orientation = Gtk.Orientation.VERTICAL;
        controls.command.connect ((name, params_json) => command (name, params_json));
        controls.done.connect (() => done ());

        var wrap = controls.wrap_row ();

        wrap.child_spacing = 3;
        wrap.append (menu_button (_("Insert"), null, insert_menu ()));

        fonts = controls.font_picker ("home.fontName");
        fonts.use_installed ();
        size_spin = controls.size_spin ("home.fontSize");

        fonts.widget.width_request = 88;
        var face = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        face.append (fonts.widget);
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
        colors.append (controls.color_button (_("Text Colour"), "home.fontColor", { 0, 0, 0, 1 }, true));
        colors.append (controls.color_button (_("Fill Colour"), "home.fillColor", { 1, 1, 0, 1 }, true));
        var no_fill = plain ("edit-clear-symbolic", _("No Fill"), "home.fillColor", "{\"color\":\"none\"}");
        colors.append (no_fill);
        wrap.append (colors);
        wrap.append (separator ());

        string[] icons = { "format-justify-left-symbolic", "format-justify-center-symbolic", "format-justify-right-symbolic" };
        string[] names = { _("Align Left"), _("Centre"), _("Align Right") };
        string?[] actions = { null, null, null };
        string[] commands = { "home.alignLeft", "home.alignCenter", "home.alignRight" };
        alignment_group = controls.alignment (ALIGNMENTS, icons, names, actions, commands);
        var alignment = alignment_group.widget;
        wrap.append (alignment);
        wrap.append (separator ());

        var cells = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        cells.append (menu_button (_("Borders"), null, borders_menu ()));
        cells.append (split_button (_("Merge"), "win.merge-center", _("Merge and Centre"), merge_menu ()));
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
            width_request = 96
        };
        number_dropdown.update_property (Gtk.AccessibleProperty.LABEL, _("Number Format"), -1);
        number_dropdown.notify["selected"].connect (() => {
            var index = (int) number_dropdown.selected;
            if (!controls.syncing && index >= 0 && index < FORMATS.length) {
                command ("home.numberFormat", string_params ("format", FORMATS[index]));
                done ();
            } else if (!controls.syncing && index == FORMATS.length) {
                activate_action ("win.format-cells", "s", "code");
            }
        });
        var numbers = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        numbers.append (number_dropdown);
        var digits = linked ();
        digits.append (text_button ("$", _("Accounting Format"), "home.accounting"));
        digits.append (text_button ("%", _("Percent Style"), "home.percent"));
        digits.append (text_button (",", _("Comma Style"), "home.comma"));
        digits.append (text_button (".0+", _("Increase Decimals"), "home.increaseDecimal"));
        digits.append (text_button (".0−", _("Decrease Decimals"), "home.decreaseDecimal"));
        numbers.append (digits);
        wrap.append (numbers);

        wrap.append (split_button ("Σ", "win.autosum::sum", _("AutoSum"), autosum_menu ()));

        append (wrap);
        append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
    }

    private static Gtk.Button action_button (string text, string detailed_action, string tooltip) {
        var button = new Gtk.Button.with_label (text) { tooltip_text = tooltip, focus_on_click = false };
        button.set_detailed_action_name (detailed_action);
        button.update_property (Gtk.AccessibleProperty.LABEL, tooltip, -1);
        return button;
    }

    // One click does the usual thing; the arrow beside it has the rest.
    private Gtk.Widget split_button (string text, string detailed_action, string label, GLib.Menu menu) {
        var box = linked ();
        box.append (action_button (text, detailed_action, label));
        var more = new Gtk.MenuButton () { menu_model = menu, icon_name = "pan-down-symbolic", tooltip_text = _("More %s Choices").printf (label),
                                           focus_on_click = false };
        more.update_property (Gtk.AccessibleProperty.LABEL, _("More %s Choices").printf (label), -1);
        box.append (more);
        return box;
    }

    /** Shows the formatting of the active cell. */
    public void sync (Engine.WorkbookState state) {
        controls.syncing = true;
        // A workbook's font is shown by name even when it is not installed.
        fonts.show (state.font);
        size_spin.value = state.font_size;
        bold_button.active = state.bold;
        italic_button.active = state.italic;
        underline_button.active = state.underline;
        wrap_button.active = state.wrap;
        alignment_group.show (state.align);
        number_dropdown.selected = format_index (state.number_format);
        controls.syncing = false;
    }

    // The drop-down entry a format code belongs to; the last entry is Custom.
    public static uint format_index (string code) {
        if (code == "General" || code == "") {
            return 0;
        }
        // The codes the engine gives these names, and what typing a date or time produces.
        for (uint i = 0; i < CODES.length; i++) {
            if (code == CODES[i]) {
                return i;
            }
        }
        if (code.has_prefix ("m/d/y")) {
            return 4;
        }
        if (code.has_prefix ("h:mm") || code.has_prefix ("[$-F400]")) {
            return 6;
        }
        if (code.has_prefix ("[$-F800]")) {
            return 5;
        }
        if (code.has_prefix ("\"$\"")) {
            return 2;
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
        return OculusCraft.FormatControls.string_params (name, value);
    }

    private Gtk.Widget separator () {
        return controls.separator ();
    }

    private Gtk.Box linked () {
        return controls.group ();
    }

    private Gtk.ToggleButton toggle (string icon, string label, string? action, string engine_command) {
        return controls.toggle (icon, label, action, engine_command);
    }

    private Gtk.Button plain (string icon, string label, string engine_command, string? params_json) {
        return controls.plain (icon, label, null, engine_command, params_json);
    }

    private Gtk.Button text_button (string text, string label, string engine_command) {
        return controls.text_button (text, label, engine_command);
    }

    private Gtk.MenuButton menu_button (string label, string? tooltip, GLib.Menu menu) {
        return controls.menu_button (label, null, tooltip, menu);
    }

    private static GLib.Menu insert_menu () {
        var menu = new GLib.Menu ();
        menu.append (_("Rows Above"), "win.insert-rows");
        menu.append (_("Columns Left"), "win.insert-columns");
        menu.append (_("New Sheet"), "win.insert-sheet");
        var objects = new GLib.Menu ();
        objects.append_submenu (_("Chart"), chart_menu ());
        objects.append (_("Picture…"), "win.insert-picture");
        objects.append (_("Link…"), "win.insert-link");
        objects.append (_("Comment…"), "win.comment");
        objects.append (_("WordArt…"), "win.insert-word-art");
        menu.append_section (null, objects);
        var removal = new GLib.Menu ();
        removal.append (_("Delete Rows"), "win.delete-rows");
        removal.append (_("Delete Columns"), "win.delete-columns");
        menu.append_section (null, removal);
        return menu;
    }

    public static GLib.Menu chart_menu () {
        var menu = new GLib.Menu ();
        menu.append (_("Recommended Chart"), "win.recommended-chart");
        string[] types = { "column", "bar", "line", "area", "pie", "doughnut", "scatter" };
        string[] names = { _("Column"), _("Bar"), _("Line"), _("Area"), _("Pie"), _("Doughnut"), _("Scatter") };
        var kinds = new GLib.Menu ();
        for (int i = 0; i < types.length; i++) {
            kinds.append (names[i], "win.chart::" + types[i]);
        }
        menu.append_section (null, kinds);
        return menu;
    }

    public static GLib.Menu autosum_menu () {
        var menu = new GLib.Menu ();
        string[] functions = { "sum", "average", "count", "max", "min" };
        string[] names = { _("Sum"), _("Average"), _("Count Numbers"), _("Maximum"), _("Minimum") };
        for (int i = 0; i < functions.length; i++) {
            menu.append (names[i], "win.autosum::" + functions[i]);
        }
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
