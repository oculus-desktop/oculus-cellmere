/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// "(Select All)" over a filter's value list: ticks them all, shows when only some are, and OK needs one.
private class Cellmere.ValueChecks : Object {
    private Gtk.CheckButton all;
    private Gtk.Button ok;
    private GenericArray<Gtk.CheckButton> boxes;
    private bool syncing = false;

    public ValueChecks (Gtk.CheckButton all, Gtk.Button ok, GenericArray<Gtk.CheckButton> boxes) {
        this.all = all;
        this.ok = ok;
        this.boxes = boxes;
        // The signal handlers keep this object for as long as the boxes live.
        all.toggled.connect (on_all);
        foreach (var box in boxes) {
            box.toggled.connect (sync);
        }
        all.set_data<ValueChecks> ("cellmere-checks", this);
        sync ();
    }

    private void on_all () {
        if (syncing) {
            return;
        }
        var on = all.active;
        syncing = true;
        foreach (var box in boxes) {
            box.active = on;
        }
        syncing = false;
        sync ();
    }

    private void sync () {
        if (syncing) {
            return;
        }
        var on = 0;
        foreach (var box in boxes) {
            on += box.active ? 1 : 0;
        }
        syncing = true;
        all.inconsistent = on > 0 && on < boxes.length;
        all.active = on == boxes.length;
        ok.sensitive = on > 0;
        syncing = false;
    }
}

// The grid. Geometry (row and column sizes) lives here, so scrolling and selection never wait for
// the engine; cell contents are fetched for the part on screen plus a margin.
//
// The sheet is document content, drawn white with the workbook's own colours like a page in Quill.
// Headings and the selection follow the system stylesheet and accent colour.
public class Cellmere.SheetView : Gtk.Widget, Gtk.Scrollable {
    private const int HEADER_WIDTH = 46;
    private const int HEADER_HEIGHT = 24;
    private const int FILTER_BUTTON = 16;
    private const int MARGIN_ROWS = 30;
    private const int MARGIN_COLS = 10;

    public Engine.Session session { get; construct; }
    public Engine.WorkbookState state { get; private set; }

    /** The workbook changed or the selection moved. */
    public signal void state_changed ();
    /** The text being typed changed (null: editing ended). */
    public signal void editing_changed (string? text);
    /** A command failed, with a message fit to show. */
    public signal void failed (string message);
    /** A message or link the engine wants shown. */
    public signal void requested (Json.Object request);
    /** A typed value broke a validation rule; `retry` enters it anyway. */
    public signal void invalid (string style, string message, string input);
    /** A sheet button was clicked. */
    public signal void macro_pressed (uint32 id);

    /** A WordArt was double-clicked: its id. */
    public signal void word_art_activated (uint32 id);

    /** A chart was double-clicked: its id. */
    public signal void chart_activated (uint32 id);

    private Axis rows = new Axis (1048576, 20);
    private Axis columns = new Axis (16384, 64);
    private Engine.Viewport? view = null;
    private Engine.Range fetched = Engine.Range () { r0 = 0, c0 = 0, r1 = -1, c1 = -1 };
    private bool fetching = false;
    private int64 axis_generation = -1;
    private int extent_rows = 100;
    private int extent_cols = 30;

    /**
     * A picture of a workbook (New from Template's thumbnails): no selection, no focus, no editing. The
     * caller also makes the widget untargetable so no pointer or key input reaches it.
     */
    public bool preview { get; set; default = false; }

    /** The fill handle is being dragged to this cell. */
    private bool filling = false;
    private int fill_row = 0;
    private int fill_col = 0;
    private Gtk.PopoverMenu? context_menu = null;
    private FunctionHints hints = new FunctionHints ();

    /** Never shown: its text colour is the stylesheet's accent, which the selection is drawn in. */
    private Gtk.Label accent_probe = new Gtk.Label (null) { visible = false, css_classes = { "cellmere-accent" } };

    private Gtk.Text editor = new Gtk.Text ();
    private bool editing = false;
    /** The edit began by typing over the cell, so the arrow keys enter it and move on, as in Excel. */
    private bool quick_edit = false;
    /** The cell and anchor the arrow keys are pointing at while a formula is typed. */
    private int arrow_row = 0;
    private int arrow_col = 0;
    private int arrow_from_row = 0;
    private int arrow_from_col = 0;

    /** What Copy or Cut took, outlined until the sheet changes. */
    private Engine.Range copied = Engine.Range ();
    private int copied_sheet = -1;
    private int64 copied_generation = -1;

    /** Widths this view chose for columns, so they may widen again ("sheet:column"). */
    private HashTable<string, int64?> auto_widths = new HashTable<string, int64?> (str_hash, str_equal);

    private int hover_col = -1;
    private int hover_row = -1;
    private int edit_sheet = 0;
    private int edit_row = 0;
    private int edit_col = 0;
    /** Character offsets of the reference last inserted by pointing, or -1. */
    private int point_start = -1;
    private int point_end = -1;

    private Gtk.IMContext input = new Gtk.IMMulticontext ();

    /** Typing and keys that arrive while a commit or a move is still on its way to the engine. */
    private class Held {
        public string? text;
        public uint key;
        public Gdk.ModifierType mods;
    }
    private Queue<Held> held = new Queue<Held> ();
    /** The column a run of Tabs started from, or -1; Enter goes back to it. */
    private int tab_column = -1;
    private int holding = 0;
    private bool dragging = false;

    // The selected WordArt, and the drag in progress on it: 0 move, 1-8 resize handle (clockwise from top-left), 9 rotate.
    private uint32 art_selected = 0;
    private string art_kind = "shape";
    private int art_grab = -1;
    private double art_start_x;
    private double art_start_y;
    private Graphene.Rect art_start_rect;
    private double art_start_rotation;
    private bool drag_shift = false;
    private int resize_col = -1;
    private int resize_row = -1;
    private double resize_size = 0;

    private HashTable<string, Json.Array> charts = new HashTable<string, Json.Array> (str_hash, str_equal);
    private HashTable<string, int64?> chart_ages = new HashTable<string, int64?> (str_hash, str_equal);
    /** Render nodes of charts and sparklines, kept between frames: a scroll or zoom only moves them. */
    private OculusCraft.NodeCache nodes = new OculusCraft.NodeCache (256);
    /** How many chart and sparkline render nodes are retained (for tests). */
    public uint cached_nodes {
        get { return nodes.count; }
    }

    private GenericSet<string> charts_pending = new GenericSet<string> (str_hash, str_equal);

    private Gtk.Adjustment? _hadjustment;
    private Gtk.Adjustment? _vadjustment;
    public Gtk.Adjustment hadjustment {
        get { return _hadjustment; }
        set construct { adopt (ref _hadjustment, value); }
    }
    public Gtk.Adjustment vadjustment {
        get { return _vadjustment; }
        set construct { adopt (ref _vadjustment, value); }
    }
    public Gtk.ScrollablePolicy hscroll_policy { get; set; }
    public Gtk.ScrollablePolicy vscroll_policy { get; set; }

    public bool get_border (out Gtk.Border border) {
        border = Gtk.Border ();
        return false;
    }

    public SheetView (Engine.Session session) {
        Object (session: session);
    }

    static construct {
        set_css_name ("cellmere-sheet");
        set_accessible_role (Gtk.AccessibleRole.GRID);
    }

    construct {
        state = new Engine.WorkbookState (null);
        focusable = true;
        overflow = Gtk.Overflow.HIDDEN;
        hexpand = true;
        vexpand = true;

        update_property (Gtk.AccessibleProperty.LABEL, _("Spreadsheet"), -1);
        accent_probe.set_parent (this);
        editor.visible = false;
        editor.add_css_class ("cellmere-editor");
        editor.update_property (Gtk.AccessibleProperty.LABEL, _("Cell editor"), -1);
        editor.set_parent (this);
        editor.changed.connect (() => {
            if (editing) {
                editing_changed (editor.text);
                queue_allocate ();
                // The caret has not moved yet while the change is being announced.
                Idle.add (() => {
                    update_hints ();
                    return Source.REMOVE;
                });
            }
        });
        hints.set_parent (this);
        hints.chosen.connect (complete);
        var editor_keys = new Gtk.EventControllerKey ();
        editor_keys.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        editor_keys.key_pressed.connect (on_editor_key);
        editor.add_controller (editor_keys);
        var editor_click = new Gtk.GestureClick () { propagation_phase = Gtk.PropagationPhase.CAPTURE };
        editor_click.pressed.connect (() => { quick_edit = false; });
        editor.add_controller (editor_click);

        input.set_client_widget (this);
        input.commit.connect ((text) => type_text (text));
        // Shift+Space selects rows, so it is taken before the input method turns it into a space.
        var chords = new Gtk.EventControllerKey () { propagation_phase = Gtk.PropagationPhase.CAPTURE };
        chords.key_pressed.connect ((key, code, mods) => {
            if (editing || !state.is_open || key != Gdk.Key.space || !(Gdk.ModifierType.SHIFT_MASK in mods)
                || Gdk.ModifierType.CONTROL_MASK in mods) {
                return false;
            }
            run_held ("selection.row");
            return true;
        });
        add_controller (chords);
        OculusCraft.Style.add_context_menu_keys (this, show_context_menu_at_selection);

        var keys = new Gtk.EventControllerKey ();
        keys.set_im_context (input);
        keys.key_pressed.connect (on_key);
        add_controller (keys);

        var focus = new Gtk.EventControllerFocus ();
        focus.enter.connect (() => input.focus_in ());
        focus.leave.connect (() => input.focus_out ());
        add_controller (focus);

        var click = new Gtk.GestureClick ();
        click.pressed.connect (on_pressed);
        add_controller (click);

        var secondary = new Gtk.GestureClick () { button = Gdk.BUTTON_SECONDARY };
        secondary.pressed.connect ((presses, x, y) => show_context_menu (x, y));
        add_controller (secondary);

        var drag = new Gtk.GestureDrag ();
        drag.drag_update.connect ((x, y) => {
            double sx, sy;
            drag.get_start_point (out sx, out sy);
            drag_shift = Gdk.ModifierType.SHIFT_MASK in drag.get_current_event_state ();
            on_drag (sx + x, sy + y);
        });
        drag.drag_end.connect (on_drag_end);
        add_controller (drag);

        var motion = new Gtk.EventControllerMotion ();
        motion.motion.connect ((x, y) => {
            var name = word_art_cursor (x, y) ?? (button_at (x, y) != null || filter_button_at (x, y) != null ? "pointer"
                       : column_edge (x, y) >= 0 ? "col-resize" : row_edge (x, y) >= 0 ? "row-resize"
                       : on_fill_handle (x, y) ? "crosshair" : null);
            set_cursor_from_name (name);
            hover (state.is_open && y >= column_gutter () && y < header_height () && x >= header_width ()
                       ? column_at (x) : -1,
                   state.is_open && x >= row_gutter () && x < header_width () && y >= header_height ()
                       ? row_at (y) : -1);
        });
        motion.leave.connect (() => hover (-1, -1));
        add_controller (motion);

        has_tooltip = true;
        query_tooltip.connect ((x, y, keyboard, tooltip) => {
            if (!state.is_open || view == null || x < header_width () || y < header_height ()) {
                return false;
            }
            unowned var cell = view.cell (row_at (y), column_at (x));
            if (cell == null || cell.note == "") {
                return false;
            }
            tooltip.set_text (cell.note);
            return true;
        });

        var zoom = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL);
        zoom.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        zoom.scroll.connect ((dx, dy) => {
            if (!(Gdk.ModifierType.CONTROL_MASK in zoom.get_current_event_state ())) {
                return false;
            }
            set_zoom (state.zoom + (dy > 0 ? -10 : 10));
            return true;
        });
        add_controller (zoom);
    }

    public override void dispose () {
        accent_probe.unparent ();
        editor.unparent ();
        hints.unparent ();
        if (context_menu != null) {
            context_menu.unparent ();
            context_menu = null;
        }
        if (filter_popover != null) {
            filter_popover.unparent ();
            filter_popover = null;
        }
        base.dispose ();
    }

    private void adopt (ref Gtk.Adjustment? slot, Gtk.Adjustment? value) {
        if (slot != null) {
            SignalHandler.disconnect_by_data (slot, this);
        }
        slot = value ?? new Gtk.Adjustment (0, 0, 0, 0, 0, 0);
        slot.value_changed.connect (on_scrolled);
        queue_allocate ();
    }

    private void on_scrolled () {
        grow_extent ();
        queue_allocate ();
        queue_draw ();
        refresh_cells.begin ();
    }

    // --- geometry ------------------------------------------------------------------------

    public double zoom_factor {
        get { return state.zoom / 100.0; }
    }

    // The outline's +/- buttons sit left of the row headings and above the column headings.
    private const int OUTLINE_STEP = 14;
    private double row_gutter () {
        return rows.levels > 0 ? Math.round ((rows.levels + 1) * OUTLINE_STEP * zoom_factor) : 0;
    }
    private double column_gutter () {
        return columns.levels > 0 ? Math.round ((columns.levels + 1) * OUTLINE_STEP * zoom_factor) : 0;
    }
    private double header_width () { return Math.round (HEADER_WIDTH * zoom_factor) + row_gutter (); }
    private double header_height () { return Math.round (HEADER_HEIGHT * zoom_factor) + column_gutter (); }

    private double column_x (int col) {
        var x = header_width () + columns.start (col) * zoom_factor;
        return col < state.freeze_cols ? x : x - hadjustment.value;
    }

    private double row_y (int row) {
        var y = header_height () + rows.start (row) * zoom_factor;
        return row < state.freeze_rows ? y : y - vadjustment.value;
    }

    /** Where the scrolling part starts, after any frozen columns or rows. */
    private double split_x () { return header_width () + columns.start (state.freeze_cols) * zoom_factor; }
    private double split_y () { return header_height () + rows.start (state.freeze_rows) * zoom_factor; }

    private int column_at (double x) {
        var offset = x < split_x () ? 0 : hadjustment.value;
        return columns.at ((x - header_width () + offset) / zoom_factor);
    }

    private int row_at (double y) {
        var offset = y < split_y () ? 0 : vadjustment.value;
        return rows.at ((y - header_height () + offset) / zoom_factor);
    }

    private int column_edge (double x, double y) {
        if (y > header_height () || y < column_gutter () || x < header_width ()) {
            return -1;
        }
        var col = column_at (x);
        if (column_x (col) + columns.size (col) * zoom_factor - x < 5) {
            return col;
        }
        return col > 0 && x - column_x (col) < 5 ? columns.first_shown (col - 1, -1) : -1;
    }

    private int row_edge (double x, double y) {
        if (x > header_width () || x < row_gutter () || y < header_height ()) {
            return -1;
        }
        var row = row_at (y);
        if (row_y (row) + rows.size (row) * zoom_factor - y < 4) {
            return row;
        }
        return row > 0 && y - row_y (row) < 4 ? rows.first_shown (row - 1, -1) : -1;
    }

    private Engine.Range? merge_at (int row, int col) {
        if (view != null) {
            foreach (var m in view.merges) {
                if (m.contains (row, col)) {
                    return m;
                }
            }
        }
        return null;
    }

    private Graphene.Rect cell_rect (int r0, int c0, int r1, int c1) {
        var x = column_x (c0);
        var y = row_y (r0);
        var w = column_x (c1) + columns.size (c1) * zoom_factor - x;
        var h = row_y (r1) + rows.size (r1) * zoom_factor - y;
        return Graphene.Rect ().init ((float) x, (float) y, (float) w, (float) h);
    }

    private void grow_extent () {
        if (!state.is_open) {
            return;
        }
        var last_row = row_at (get_height ());
        var last_col = column_at (get_width ());
        var want_rows = int.max (int.max (rows.used, state.row), last_row) + 50;
        var want_cols = int.max (int.max (columns.used, state.col), last_col) + 8;
        want_rows = int.min (int.max (want_rows, 100), rows.count);
        want_cols = int.min (int.max (want_cols, 30), columns.count);
        if (want_rows != extent_rows || want_cols != extent_cols) {
            extent_rows = want_rows;
            extent_cols = want_cols;
            configure_adjustments ();
        }
    }

    private void configure_adjustments () {
        if (_hadjustment == null || _vadjustment == null) {
            return;
        }
        var page_w = double.max (get_width () - split_x (), 1);
        var page_h = double.max (get_height () - split_y (), 1);
        var total_w = (columns.start (extent_cols) - columns.start (state.freeze_cols)) * zoom_factor;
        var total_h = (rows.start (extent_rows) - rows.start (state.freeze_rows)) * zoom_factor;
        hadjustment.configure (double.min (hadjustment.value, double.max (total_w - page_w, 0)), 0,
                               double.max (total_w, page_w), 64 * zoom_factor, page_w * 0.9, page_w);
        vadjustment.configure (double.min (vadjustment.value, double.max (total_h - page_h, 0)), 0,
                               double.max (total_h, page_h), 20 * zoom_factor, page_h * 0.9, page_h);
    }

    public override void measure (Gtk.Orientation orientation, int for_size, out int minimum, out int natural,
                                  out int minimum_baseline, out int natural_baseline) {
        minimum = 100;
        natural = orientation == Gtk.Orientation.HORIZONTAL ? 800 : 500;
        minimum_baseline = natural_baseline = -1;
        int a, b;
        editor.measure (orientation, -1, out a, out b, null, null);
    }

    public override void size_allocate (int width, int height, int baseline) {
        configure_adjustments ();
        if (editing && edit_sheet == state.sheet) {
            var m = merge_at (edit_row, edit_col);
            var r = m != null ? cell_rect (m.r0, m.c0, m.r1, m.c1) : cell_rect (edit_row, edit_col, edit_row, edit_col);
            int min, natural;
            editor.measure (Gtk.Orientation.VERTICAL, -1, out min, out natural, null, null);
            var layout = editor.create_pango_layout (editor.text);
            int text_width, text_height;
            layout.get_pixel_size (out text_width, out text_height);
            var w = int.max ((int) r.size.width, text_width + 16);
            var h = int.max ((int) r.size.height, min);
            editor.allocate_size (Gtk.Allocation () {
                x = (int) r.origin.x, y = (int) r.origin.y,
                width = int.max (w, 24), height = h
            }, -1);
        }
        hints.present ();
        if (context_menu != null) {
            context_menu.present ();
        }
        if (filter_popover != null) {
            filter_popover.present ();
        }
        refresh_cells.begin ();
    }

    // --- clipboard and links ----------------------------------------------------------------

    private void hover (int col, int row) {
        if (col != hover_col || row != hover_row) {
            hover_col = col;
            hover_row = row;
            queue_draw ();
        }
    }

    public async void copy (bool cut = false) {
        var result = yield run (cut ? "edit.cut" : "edit.copy", "{\"html\":true}");
        if (!result.ok || result.value == null) {
            return;
        }
        var o = result.value.get_object ();
        var text = o.get_string_member ("text");
        Gdk.ContentProvider[] kinds = { new Gdk.ContentProvider.for_value (text) };
        if (o.has_member ("html") && !o.get_null_member ("html")) {
            kinds += new Gdk.ContentProvider.for_bytes ("text/html", new Bytes (o.get_string_member ("html").data));
        }
        get_clipboard ().set_content (new Gdk.ContentProvider.union (kinds));
        if (state.ranges.length > 0) {
            copied = state.ranges[0];
            copied_sheet = state.sheet;
            copied_generation = state.generation;
            queue_draw ();
        }
    }

    /** The range outlined as copied, in A1 form, or null. */
    public string? copied_range () {
        return copied_generation == state.generation && state.is_open
               ? Refs.range (copied.r0, copied.c0, copied.r1, copied.c1) : null;
    }

    /** The format painter has picked up formats; the next selection gets them. */
    public bool painting { get; set; }

    public async void pick_formats () {
        var result = yield run ("edit.formatPainter");
        painting = result.ok;
    }

    // Waits for the selection commands already queued, so the selection is the one just made.
    private async void paint () {
        painting = false;
        while (holding > 0) {
            Timeout.add (10, paint.callback);
            yield;
        }
        holding++;
        if (state.ranges.length > 0) {
            var r = state.ranges[0];
            yield run ("edit.formatPainter", "{\"apply\":\"%s\"}".printf (Refs.range (r.r0, r.c0, r.r1, r.c1)));
        }
        release ();
    }

    public async void paste () {
        string? text = null;
        try {
            text = yield get_clipboard ().read_text_async (null);
        } catch (Error e) {
            debug ("Clipboard: %s", e.message);
        }
        if (text == null) {
            return;
        }
        // The engine keeps formulas and formats when the text is still what it copied.
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("text").add_string_value (text).end_object ();
        yield run ("edit.paste", Json.to_string (b.get_root (), false));
    }

    /** Follows the active cell's link; an outside address is confirmed by the window first. */
    public async void follow_link () {
        var result = yield run ("cm.link");
        if (result.ok && result.value != null && result.value.get_object ().get_string_member ("kind") == "external") {
            var request = new Json.Object ();
            request.set_string_member ("kind", "openUrl");
            request.set_string_member ("url", result.value.get_object ().get_string_member ("url"));
            requested (request);
        }
    }

    /** The Menu key and Shift+F10: the menu for the selected object or cells, beside the active one. */
    public void show_context_menu_at_selection () {
        if (!state.is_open || editing) {
            return;
        }
        var art = art_by_id (art_selected);
        if (art != null) {
            var r = art_rect (art);
            popup_menu (object_menu (), r.origin.x + r.size.width / 2, r.origin.y + r.size.height / 2);
            return;
        }
        scroll_to_cell (state.row, state.col);
        var cell = cell_rect (state.row, state.col, state.row, state.col);
        var whole_columns = state.ranges.length > 0 && state.ranges[0].r0 == 0 && state.ranges[0].r1 >= rows.count - 1;
        var whole_rows = state.ranges.length > 0 && state.ranges[0].c0 == 0 && state.ranges[0].c1 >= columns.count - 1;
        popup_menu (menu_for (whole_columns, whole_rows, state.row, state.col), cell.origin.x + cell.size.width / 2,
                    cell.origin.y + cell.size.height);
    }

    private static GLib.Menu section (GLib.Menu menu, string[] labels, string[] actions) {
        var part = new GLib.Menu ();
        for (int i = 0; i < labels.length; i++) {
            part.append (labels[i], actions[i]);
        }
        menu.append_section (null, part);
        return part;
    }

    private GLib.Menu object_menu () {
        var menu = new GLib.Menu ();
        if (art_kind == "chart") {
            section (menu, { _("Chart Options…"), _("Select Chart Data…"), _("Delete Chart") },
                     { "win.chart-options", "win.select-chart-data", "win.delete-object" });
        } else if (art_kind == "image") {
            section (menu, { _("Delete Picture") }, { "win.delete-object" });
        } else {
            section (menu, { _("Format WordArt…"), _("Delete WordArt") }, { "win.format-word-art", "win.delete-object" });
        }
        return menu;
    }

    private static GLib.Menu cell_menu (bool whole_columns, bool whole_rows, bool has_comment, bool has_link) {
        var menu = new GLib.Menu ();
        section (menu, { _("Cut"), _("Copy"), _("Paste"), _("Clear Contents") },
                 { "win.cut", "win.copy", "win.paste", "win.clear" });
        var format = new GLib.Menu ();
        format.append_submenu (_("Paste Special"), MainWindow.paste_special_menu ());
        format.append (_("Format Cells…"), "win.format-cells::all");
        format.append (_("Thesaurus…"), "win.thesaurus");
        menu.append_section (null, format);
        if (whole_rows && !whole_columns) {
            section (menu, { _("Insert Rows"), _("Delete Rows"), _("Row Height…"), _("Hide Rows"), _("Unhide Rows") },
                     { "win.insert-rows", "win.delete-rows", "win.row-height", "win.hide-rows", "win.unhide-rows" });
        } else if (whole_columns && !whole_rows) {
            section (menu, { _("Insert Columns"), _("Delete Columns"), _("Column Width…"), _("Hide Columns"),
                             _("Unhide Columns") },
                     { "win.insert-columns", "win.delete-columns", "win.column-width", "win.hide-columns",
                       "win.unhide-columns" });
        } else {
            // On cells the row and column commands are folded away, so the menu fits on screen.
            var lines = new GLib.Menu ();
            lines.append_submenu (_("Insert"), submenu ({ _("Rows"), _("Columns") },
                                                        { "win.insert-rows", "win.insert-columns" }));
            lines.append_submenu (_("Delete"), submenu ({ _("Rows"), _("Columns") },
                                                        { "win.delete-rows", "win.delete-columns" }));
            lines.append_submenu (_("Rows and Columns"), submenu (
                { _("Row Height…"), _("Column Width…"), _("Hide Rows"), _("Hide Columns"), _("Unhide Rows"),
                  _("Unhide Columns") },
                { "win.row-height", "win.column-width", "win.hide-rows", "win.hide-columns", "win.unhide-rows",
                  "win.unhide-columns" }));
            menu.append_section (null, lines);
            section (menu, { _("Filter by Selected Value"), _("Data Validation…") },
                     { "win.filter-by-value", "win.validation" });
            var notes = new GLib.Menu ();
            notes.append (has_comment ? _("Edit Comment…") : _("New Comment…"), "win.comment");
            if (has_comment) {
                notes.append (_("Delete Comment"), "win.delete-comment");
            }
            notes.append (has_link ? _("Edit Link…") : _("Insert Link…"), "win.insert-link");
            if (has_link) {
                notes.append (_("Open Link"), "win.open-link");
            }
            menu.append_section (null, notes);
        }
        return menu;
    }

    private static GLib.Menu submenu (string[] labels, string[] actions) {
        var menu = new GLib.Menu ();
        for (int i = 0; i < labels.length; i++) {
            menu.append (labels[i], actions[i]);
        }
        return menu;
    }

    // The menu for the cells, with the comment and link entries that fit the cell they act on.
    private GLib.Menu menu_for (bool whole_columns, bool whole_rows, int row, int col) {
        unowned Engine.Cell? cell = view != null ? view.cell (row, col) : null;
        return cell_menu (whole_columns, whole_rows, cell != null && cell.comment, cell != null && cell.link);
    }

    private void popup_menu (GLib.Menu menu, double x, double y) {
        if (context_menu != null) {
            context_menu.unparent ();
        }
        context_menu = new Gtk.PopoverMenu.from_model (menu) { has_arrow = false, halign = Gtk.Align.START };
        context_menu.set_parent (this);
        context_menu.pointing_to = { (int) x, (int) y, 1, 1 };
        context_menu.popup ();
        context_menu.present ();
    }

    private void show_context_menu (double x, double y) {
        if (!state.is_open || editing || x < header_width () && y < header_height ()) {
            return;
        }
        int part;
        var art = art_at (x, y, out part);
        if (art != null) {
            grab_focus ();
            art_selected = art.id;
            art_kind = kind_of (art);
            queue_draw ();
            popup_menu (object_menu (), x, y);
            return;
        }
        var row = row_at (double.max (y, header_height ()));
        var col = column_at (double.max (x, header_width ()));
        var inside = false;
        foreach (var r in state.ranges) {
            inside = inside || (x < header_width () ? row >= r.r0 && row <= r.r1
                                : y < header_height () ? col >= r.c0 && col <= r.c1 : r.contains (row, col));
        }
        if (!inside) {
            if (x < header_width ()) {
                select ("%d:%d".printf (row + 1, row + 1), Refs.cell (row, 0));
            } else if (y < header_height ()) {
                select ("%s:%s".printf (Refs.column_name (col), Refs.column_name (col)), Refs.cell (0, col));
            } else {
                select (Refs.cell (row, col), Refs.cell (row, col));
            }
        }
        // The commands act on the active cell: the clicked one, unless the click was inside the selection.
        popup_menu (menu_for (y < header_height (), x < header_width (), inside ? state.row : row,
                              inside ? state.col : col), x, y);
    }

    // --- showing numbers ------------------------------------------------------------------

    private static bool fits_numbers (string command) {
        return command == "home.numberFormat" || command == "home.percent" || command == "home.comma"
               || command == "home.increaseDecimal" || command == "home.decreaseDecimal"
               || command == "home.accounting" || command == "formulas.autoSum" || command == "edit.paste";
    }

    /** The width in sheet units the widest number of each column in `range` needs, where it does not fit. */
    private async HashTable<int, int> overflowing (int sheet, Engine.Range range, bool texts = false) {
        var needed = new HashTable<int, int> (direct_hash, direct_equal);
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("sheet").add_int_value (sheet);
        b.set_member_name ("digitWidth").add_double_value (7.0);
        b.set_member_name ("panes").begin_array ();
        add_pane (b, range.r0, range.c0, int.min (range.r1, range.r0 + 500), int.min (range.c1, range.c0 + 100));
        b.end_array ().end_object ();
        var reply = yield session.viewport (Json.to_string (b.get_root (), false));
        if (reply == null) {
            return needed;
        }
        foreach (unowned var cell in reply.cells.get_values ()) {
            if (!cell.numeric && !texts || cell.text == "" || cell.style.wrap || cell.style.shrink
                || !range.contains (cell.row, cell.col) || columns.size (cell.col) <= 0) {
                continue;
            }
            var layout = create_pango_layout (cell.text);
            layout.set_font_description (cell_font (cell.style, 1));
            int width, height;
            layout.get_pixel_size (out width, out height);
            var want = width + 8 + cell.style.indent * 9;
            // A General number with decimals is rounded to fit, so it widens nothing by itself.
            if (!texts && cell.exact != null && rounded_to_fit (layout, cell, columns.size (cell.col) - 6) != null) {
                continue;
            }
            // A General number cut to a power of ten has more digits to show.
            var rounded = "E+" in cell.text;
            if (cell.text.has_prefix ("#") || want - 2 > columns.size (cell.col) || rounded) {
                needed.insert (cell.col, int.max (needed.lookup (cell.col), want));
            }
        }
        return needed;
    }

    /** As Excel does: a column nobody has sized widens to show its numbers instead of ###. */
    public async void fit_numbers (int sheet, Engine.Range range) {
        if (sheet != state.sheet) {
            return;
        }
        var needed = yield overflowing (sheet, range);
        foreach (var col in needed.get_keys ()) {
            var key = "%d:%d".printf (sheet, col);
            var before = columns.size (col);
            if (columns.is_sized (col) && (auto_widths.lookup (key) == null || auto_widths.lookup (key) != (int64) before)) {
                continue;
            }
            var name = Refs.column_name (col);
            var cols = "%s:%s".printf (name, name);
            yield run ("home.autofitColumnWidth", "{\"cols\":\"%s\"}".printf (cols));
            var still = yield overflowing (sheet, range);
            var want = int.max (still.lookup (col), (int) before);
            if (still.contains (col) && want > columns.size (col)) {
                yield run ("home.columnWidth", "{\"cols\":\"%s\",\"width\":%d}".printf (cols, want));
            }
            auto_widths.insert (key, (int64) columns.size (col));
        }
    }

    /** AutoFit Column Width: the engine's fit, then wider where the grid's own font needs it. */
    public async void autofit_columns (string? cols = null) {
        var params_json = cols == null ? null : "{\"cols\":\"%s\"}".printf (cols);
        var sheet = state.sheet;
        var ranges = state.ranges;
        var result = yield run ("home.autofitColumnWidth", params_json);
        if (!result.ok || cols == null && ranges.length == 0) {
            return;
        }
        var c0 = ranges.length > 0 ? ranges[0].c0 : 0;
        var c1 = ranges.length > 0 ? ranges[0].c1 : 0;
        if (cols != null) {
            var parts = cols.split (":");
            c0 = Refs.column_index (parts[0]);
            c1 = Refs.column_index (parts[parts.length - 1]);
        }
        var range = Engine.Range () { r0 = 0, c0 = c0, r1 = int.max (rows.used, 0), c1 = c1 };
        var needed = yield overflowing (sheet, range, true);
        foreach (var col in needed.get_keys ()) {
            if (needed.lookup (col) > columns.size (col)) {
                var name = Refs.column_name (col);
                yield run ("home.columnWidth", "{\"cols\":\"%s:%s\",\"width\":%d}".printf (name, name, needed.lookup (col)));
            }
        }
    }

    /** Widens a column until what rows `r0` to `r1` show in it fits; never narrows it. */
    public async void widen_to_fit (int column, int r0, int r1) {
        var range = Engine.Range () { r0 = r0, c0 = column, r1 = r1, c1 = column };
        var needed = yield overflowing (state.sheet, range, true);
        if (needed.contains (column) && needed.lookup (column) > columns.size (column)) {
            var name = Refs.column_name (column);
            yield run ("home.columnWidth", "{\"cols\":\"%s:%s\",\"width\":%d}".printf (name, name, needed.lookup (column)));
        }
    }

    /** The look of a cell on screen, or null if it has nothing of its own. */
    public unowned Engine.CellStyle? style_at (int row, int col) {
        unowned Engine.Cell? cell = view != null ? view.cell (row, col) : null;
        return cell != null ? cell.style : null;
    }

    /** What a cell on screen shows. */
    public string shown_text (int row, int col) {
        unowned Engine.Cell? cell = view != null ? view.cell (row, col) : null;
        return cell != null ? cell.text : "";
    }

    /** The width of a column in sheet units (for tests and the Column Width dialog). */
    public double column_width (int col) {
        return columns.size (col);
    }

    public double row_height (int row) {
        return rows.size (row);
    }

    // --- function names ---------------------------------------------------------------------

    private void update_hints () {
        var prefix = editing && editor.is_focus () ? Refs.function_prefix (editor.text, editor.get_position ()) : "";
        if (prefix == "") {
            hints.popdown ();
            return;
        }
        if (!hints.loaded) {
            load_functions.begin ();
            return;
        }
        Graphene.Rect bounds;
        if (editor.compute_bounds (this, out bounds)) {
            hints.pointing_to = { (int) bounds.origin.x, (int) bounds.origin.y, 40, (int) bounds.size.height };
        }
        hints.filter (prefix);
    }

    private async void load_functions () {
        var result = yield session.execute ("formulas.functions", "{}");
        if (result.ok && result.value != null && result.value.get_node_type () == Json.NodeType.ARRAY) {
            hints.load (result.value.get_array ());
            update_hints ();
        }
    }

    private void complete (string name) {
        var caret = editor.get_position ();
        var prefix = Refs.function_prefix (editor.text, caret);
        if (prefix == "") {
            return;
        }
        var start = caret - prefix.char_count ();
        editor.delete_text (start, caret);
        editor.insert_text (name + "(", -1, ref start);
        editor.set_position (start);
        hints.popdown ();
    }

    // --- engine ---------------------------------------------------------------------------

    /** Takes the outcome of any engine call: new state, and whatever the engine asked for. */
    public async void apply (Engine.Session.Result result) {
        var previous = state;
        state = result.state;
        if (!result.ok) {
            failed (result.error);
        }
        if (result.requests != null) {
            for (uint i = 0; i < result.requests.get_length (); i++) {
                var request = result.requests.get_object_element (i);
                if (request.get_string_member ("kind") == "edit") {
                    begin_edit (request.get_null_member ("text") ? null : request.get_string_member ("text"));
                } else {
                    requested (request);
                }
            }
        }
        if (!state.is_open) {
            state_changed ();
            return;
        }
        if (state.generation != axis_generation || state.sheet != previous.sheet) {
            Json.Object? r, c;
            yield session.axes (state.sheet, out r, out c);
            if (r != null && c != null) {
                rows = Axis.parse (r);
                columns = Axis.parse (c);
                axis_generation = state.generation;
            }
            fetched.r1 = -1;
        }
        if (state.sheet != previous.sheet) {
            hadjustment.value = 0;
            vadjustment.value = 0;
        }
        grow_extent ();
        configure_adjustments ();
        if (state.row != previous.row || state.col != previous.col) {
            scroll_to_cell (state.row, state.col);
            update_property (Gtk.AccessibleProperty.DESCRIPTION, describe_selection (), -1);
        }
        if (!preview && get_mapped () && previous.is_open
            && (state.row != previous.row || state.col != previous.col || state.sheet != previous.sheet
                || describe_range () != range_name (previous))) {
            announce (describe_selection (), Gtk.AccessibleAnnouncementPriority.MEDIUM);
        }
        yield refresh_cells ();
        queue_allocate ();
        queue_draw ();
        state_changed ();
    }

    private static string range_name (Engine.WorkbookState of) {
        if (of.ranges.length == 0) {
            return "";
        }
        var r = of.ranges[0];
        return Refs.range (r.r0, r.c0, r.r1, r.c1);
    }

    private string describe_range () {
        return range_name (state);
    }

    /** The active cell, what it holds and, for more than one cell, the selected range. */
    private string describe_selection () {
        var text = "%s %s".printf (Refs.cell (state.row, state.col),
                                   state.edit_text == "" ? _("blank") : state.edit_text);
        if (state.ranges.length > 0) {
            var r = state.ranges[0];
            if (r.r0 != r.r1 || r.c0 != r.c1) {
                text += ", " + _("%s selected").printf (describe_range ());
            }
        }
        if (state.sheet >= 0 && state.sheet < state.tabs.length) {
            text += ", " + state.tabs[state.sheet].name;
        }
        return text;
    }

    /** Takes the new state of a call whose failure the caller reports itself. */
    public async void apply_quietly (Engine.Session.Result result) {
        result.ok = true;
        yield apply (result);
        result.ok = false;
    }

    /** Forget everything about the previous workbook. */
    public void reset () {
        cancel_edit ();
        view = null;
        axis_generation = -1;
        extent_rows = 100;
        extent_cols = 30;
        fetched.r1 = -1;
        charts.remove_all ();
        nodes.clear ();
        auto_widths.remove_all ();
        copied_generation = -1;
        art_selected = 0;
        chart_ages.remove_all ();
        textures.remove_all ();
        textures_asked.remove_all ();
        hadjustment.value = 0;
        vadjustment.value = 0;
    }

    private async void refresh_cells () {
        if (fetching || !state.is_open || get_width () <= 0) {
            return;
        }
        var visible = Engine.Range () {
            r0 = row_at (split_y ()), c0 = column_at (split_x ()),
            r1 = row_at (get_height ()), c1 = column_at (get_width ())
        };
        if (view != null && view.generation >= state.generation && view.sheet == state.sheet
            && fetched.contains (visible.r0, visible.c0) && fetched.contains (visible.r1, visible.c1)) {
            return;
        }
        var want = Engine.Range () {
            r0 = int.max (visible.r0 - MARGIN_ROWS, 0), c0 = int.max (visible.c0 - MARGIN_COLS, 0),
            r1 = visible.r1 + MARGIN_ROWS, c1 = visible.c1 + MARGIN_COLS
        };
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("sheet").add_int_value (state.sheet);
        b.set_member_name ("digitWidth").add_double_value (7.0);
        b.set_member_name ("panes").begin_array ();
        add_pane (b, want.r0, want.c0, want.r1, want.c1);
        if (state.freeze_rows > 0) {
            add_pane (b, 0, want.c0, state.freeze_rows - 1, want.c1);
        }
        if (state.freeze_cols > 0) {
            add_pane (b, want.r0, 0, want.r1, state.freeze_cols - 1);
        }
        if (state.freeze_rows > 0 && state.freeze_cols > 0) {
            add_pane (b, 0, 0, state.freeze_rows - 1, state.freeze_cols - 1);
        }
        b.end_array ().end_object ();
        fetching = true;
        var reply = yield session.viewport (Json.to_string (b.get_root (), false));
        fetching = false;
        if (reply != null && reply.sheet == state.sheet) {
            view = reply;
            fetched = want;
            queue_draw ();
            // Scrolling or editing may have moved on while this was being prepared.
            yield refresh_cells ();
        }
    }

    private static void add_pane (Json.Builder b, int r0, int c0, int r1, int c1) {
        b.begin_array ().add_int_value (r0).add_int_value (c0).add_int_value (r1).add_int_value (c1).end_array ();
    }

    public async Engine.Session.Result run (string command, string? params_json = null) {
        var result = yield session.execute (command, params_json);
        yield apply (result);
        if (result.ok && fits_numbers (command) && state.is_open) {
            foreach (var range in state.ranges) {
                yield fit_numbers (state.sheet, range);
            }
        }
        return result;
    }

    public void set_zoom (int percent) {
        run.begin ("view.zoom", "{\"percent\":%d}".printf (percent.clamp (50, 300)));
    }

    public void scroll_to_cell (int row, int col) {
        if (col >= state.freeze_cols) {
            var left = (columns.start (col) - columns.start (state.freeze_cols)) * zoom_factor;
            hadjustment.clamp_page (left, left + columns.size (col) * zoom_factor);
        }
        if (row >= state.freeze_rows) {
            var top = (rows.start (row) - rows.start (state.freeze_rows)) * zoom_factor;
            vadjustment.clamp_page (top, top + rows.size (row) * zoom_factor);
        }
    }

    private void select (string range, string active) {
        tab_column = -1;
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("range").add_string_value (range);
        b.set_member_name ("active").add_string_value (active).end_object ();
        run_held ("selection.set", Json.to_string (b.get_root (), false));
    }

    // --- editing --------------------------------------------------------------------------

    public bool is_editing {
        get { return editing; }
    }

    /** The context menu last opened, if any (for tests). */
    public Gtk.Popover? open_menu {
        get { return context_menu; }
    }

    /** Whether function names are being offered. */
    public bool hints_shown {
        get { return hints.visible; }
    }

    public bool edit_is_formula {
        get { return editing && editor.text.has_prefix ("="); }
    }

    /** Starts typing into the active cell; `text` replaces its content, null keeps it. */
    public void begin_edit (string? text = null) {
        if (!state.is_open || state.macro_running || editing) {
            return;
        }
        editing = true;
        edit_sheet = state.sheet;
        edit_row = state.row;
        edit_col = state.col;
        point_start = -1;
        scroll_to_cell (edit_row, edit_col);
        quick_edit = text != null;
        style_editor ();
        editor.text = text ?? state.edit_text;
        editor.visible = true;
        editor.grab_focus_without_selecting ();
        editor.set_position (-1);
        editing_changed (editor.text);
        queue_allocate ();
    }

    private static Pango.FontDescription cell_font (Engine.CellStyle? style, double zoom) {
        var font = new Pango.FontDescription ();
        var family = style != null ? style.font : "Calibri";
        // Calibri and friends are rarely installed; Carlito has the same widths.
        font.set_family (family == "Calibri" ? "Calibri, Carlito, sans-serif" : family + ", sans-serif");
        font.set_absolute_size ((style != null ? style.size : 11) * 96.0 / 72.0 * zoom * Pango.SCALE);
        font.set_weight (style != null && style.bold ? Pango.Weight.BOLD : Pango.Weight.NORMAL);
        font.set_style (style != null && style.italic ? Pango.Style.ITALIC : Pango.Style.NORMAL);
        return font;
    }

    // The editor looks like the cell it covers: the same font, size and alignment.
    private void style_editor () {
        unowned Engine.Cell? cell = view != null && view.sheet == edit_sheet ? view.cell (edit_row, edit_col) : null;
        var style = cell != null ? cell.style : null;
        var attributes = new Pango.AttrList ();
        attributes.insert (new Pango.AttrFontDesc (cell_font (style, zoom_factor)));
        if (style != null && style.underline) {
            attributes.insert (Pango.attr_underline_new (Pango.Underline.SINGLE));
        }
        editor.attributes = attributes;
        var align = style != null ? style.h : "general";
        editor.xalign = align == "right" || (align == "general" && cell != null && cell.numeric) ? 1.0f
                        : align == "center" || (align == "general" && cell != null && cell.centred) ? 0.5f : 0.0f;
    }

    /** What is being typed, and the caret in it, in characters. */
    public string editor_text {
        get { return editor.text; }
    }

    public int editor_position {
        get { return editor.get_position (); }
    }

    /** Puts `with` in place of characters `start` to `end` of what is being typed. */
    public void replace_in_editor (int start, int end, string with) {
        if (!editing) {
            return;
        }
        editor.delete_text (start, end);
        var at = start;
        editor.insert_text (with, -1, ref at);
        editor.set_position (at);
        editor.grab_focus_without_selecting ();
    }

    /** Whether the cell at the selection holds a number (or a date, or any other value that is not text). */
    public bool active_cell_is_numeric {
        get {
            unowned Engine.Cell? cell = view != null && view.sheet == state.sheet ? view.cell (state.row, state.col) : null;
            return cell != null && cell.numeric;
        }
    }

    /** Text typed in the formula bar. */
    public void set_edit_text (string text) {
        quick_edit = false;
        if (!editing) {
            begin_edit (text);
            quick_edit = false;
        } else if (editor.text != text) {
            editor.text = text;
        }
    }

    public void cancel_edit () {
        if (!editing) {
            return;
        }
        editing = false;
        editor.visible = false;
        hints.popdown ();
        editing_changed (null);
        grab_focus ();
        queue_draw ();
    }

    /** Enters the typed text into its cell. */
    public async bool commit_edit (bool force = false, bool fill = false) {
        if (!editing) {
            return true;
        }
        holding++;
        var entered_ok = yield send_edit (force, fill);
        if (!entered_ok) {
            // The text stays in the editor to be put right; what was typed after it is dropped.
            held.clear ();
        }
        release ();
        return entered_ok;
    }

    private async bool send_edit (bool force, bool fill) {
        var text = editor.text;
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("input").add_string_value (text);
        b.set_member_name ("sheet").add_int_value (edit_sheet);
        b.set_member_name ("cell").add_string_value (Refs.cell (edit_row, edit_col));
        b.set_member_name ("force").add_boolean_value (force);
        b.set_member_name ("fill").add_boolean_value (fill);
        b.end_object ();
        var result = yield session.execute ("cm.commit", Json.to_string (b.get_root (), false));
        if (!result.ok) {
            // Keep what was typed: a bad formula can be corrected.
            failed (result.error);
            return false;
        }
        var value = result.value;
        if (value != null && value.get_node_type () == Json.NodeType.OBJECT && value.get_object ().has_member ("invalid")) {
            var rule = value.get_object ().get_object_member ("invalid");
            invalid (rule.get_string_member ("style"), rule.get_string_member ("message"), text);
            return false;
        }
        var back = edit_sheet != result.state.sheet;
        var entered = Engine.Range () { r0 = edit_row, c0 = edit_col, r1 = edit_row, c1 = edit_col };
        var entered_sheet = edit_sheet;
        cancel_edit ();
        yield apply (result);
        yield fit_numbers (entered_sheet, entered);
        if (back) {
            yield run ("sheet.activate", "{\"sheet\":%d}".printf (edit_sheet));
        }
        return true;
    }

    private async void commit_and_move (int dr, int dc) {
        holding++;
        if (yield commit_edit ()) {
            yield run ("selection.move", tab_move (dr, dc));
        }
        release ();
    }

    // The move Enter or Tab makes, keeping track of where a run of Tabs began.
    private string tab_move (int dr, int dc) {
        if (dc != 0 && dr == 0) {
            if (tab_column < 0) {
                tab_column = state.col;
            }
        } else if (tab_column >= 0) {
            if (dr > 0) {
                dc = tab_column - state.col;
            }
            tab_column = -1;
        }
        return "{\"dr\":%d,\"dc\":%d}".printf (dr, dc);
    }

    // A command that moves the selection: keys that follow wait until it has.
    private void run_held (string command, string? params_json = null) {
        holding++;
        run.begin (command, params_json, (obj, res) => {
            run.end (res);
            release ();
        });
    }

    private void release () {
        holding--;
        while (holding == 0 && !held.is_empty ()) {
            var next = held.pop_head ();
            if (next.text != null) {
                type_text (next.text);
            } else if (!editing) {
                on_key (next.key, 0, next.mods);
            } else if (!on_editor_key (next.key, 0, next.mods)) {
                // What the entry itself would have done.
                var at = editor.get_position ();
                if (next.key == Gdk.Key.BackSpace && at > 0) {
                    editor.delete_text (at - 1, at);
                } else if (next.key == Gdk.Key.Delete) {
                    editor.delete_text (at, at + 1);
                }
            }
        }
    }

    private void hold (string? text, uint key = 0, Gdk.ModifierType mods = 0) {
        var entry = new Held ();
        entry.text = text;
        entry.key = key;
        entry.mods = mods;
        held.push_tail ((owned) entry);
    }

    /** Text from the keyboard or input method, for the active cell or the open editor. */
    private void type_text (string text) {
        if (holding > 0) {
            hold (text);
        } else if (editing) {
            editor.delete_selection ();
            var at = editor.get_position ();
            editor.insert_text (text, -1, ref at);
            editor.set_position (at);
        } else {
            begin_edit (text);
        }
    }

    // Today's date as typing it would give a date.
    private static string today () {
        return new DateTime.now_local ().format ("%-m/%-d/%Y");
    }

    private static bool is_modifier (uint key) {
        return key >= Gdk.Key.Shift_L && key <= Gdk.Key.Hyper_R || key == Gdk.Key.ISO_Level3_Shift
               || key == Gdk.Key.Num_Lock;
    }

    private bool on_editor_key (uint key, uint code, Gdk.ModifierType mods) {
        var shift = Gdk.ModifierType.SHIFT_MASK in mods;
        if (holding > 0) {
            // The editor still shows the entry being sent: anything typed now is for what comes next.
            if (!is_modifier (key)) {
                var c = (unichar) Gdk.keyval_to_unicode (key);
                if (c.isprint () && (mods & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK)) == 0) {
                    hold (c.to_string ());
                } else {
                    hold (null, key, mods);
                }
            }
            return true;
        }
        if (hints.visible) {
            switch (key) {
                case Gdk.Key.Up: hints.step (-1); return true;
                case Gdk.Key.Down: hints.step (1); return true;
                case Gdk.Key.Tab: hints.accept (); return true;
                case Gdk.Key.Escape: hints.popdown (); return true;
                default: break;
            }
        }
        if (Gdk.ModifierType.CONTROL_MASK in mods && key == Gdk.Key.semicolon) {
            type_text (today ());
            return true;
        }
        if (key == Gdk.Key.F4) {
            int caret;
            var cycled = Refs.cycle_reference (editor.text, editor.get_position (), out caret);
            if (cycled != null) {
                editor.text = cycled;
                editor.set_position (caret);
            }
            return true;
        }
        switch (key) {
            case Gdk.Key.Escape:
                cancel_edit ();
                return true;
            case Gdk.Key.Return:
            case Gdk.Key.KP_Enter:
                if (Gdk.ModifierType.CONTROL_MASK in mods) {
                    commit_edit.begin (false, true);
                } else {
                    commit_and_move.begin (shift ? -1 : 1, 0);
                }
                return true;
            case Gdk.Key.Tab:
            case Gdk.Key.ISO_Left_Tab:
                commit_and_move.begin (0, shift ? -1 : 1);
                return true;
            case Gdk.Key.F2:
                quick_edit = !quick_edit;
                return true;
            case Gdk.Key.Up:
                return arrow (-1, 0, mods);
            case Gdk.Key.Down:
                return arrow (1, 0, mods);
            case Gdk.Key.Left:
                return arrow (0, -1, mods);
            case Gdk.Key.Right:
                return arrow (0, 1, mods);
            default:
                return false;
        }
    }

    // An arrow while typing: points at a cell where a formula can take one, else enters and moves.
    private bool arrow (int dr, int dc, Gdk.ModifierType mods) {
        if (!quick_edit) {
            return false;
        }
        var shift = Gdk.ModifierType.SHIFT_MASK in mods;
        if (editor.text.has_prefix ("=") && pointing ()) {
            if (point_start < 0) {
                arrow_row = arrow_from_row = edit_row;
                arrow_col = arrow_from_col = edit_col;
            }
            arrow_row = (arrow_row + dr).clamp (0, rows.count - 1);
            arrow_col = (arrow_col + dc).clamp (0, columns.count - 1);
            if (!shift) {
                arrow_from_row = arrow_row;
                arrow_from_col = arrow_col;
            }
            point (int.min (arrow_row, arrow_from_row), int.min (arrow_col, arrow_from_col),
                   int.max (arrow_row, arrow_from_row), int.max (arrow_col, arrow_from_col));
            scroll_to_cell (arrow_row, arrow_col);
            return true;
        }
        var jump = Gdk.ModifierType.CONTROL_MASK in mods;
        holding++;
        commit_edit.begin (false, false, (obj, res) => {
            if (commit_edit.end (res)) {
                move (dr, dc, shift, jump);
            }
            release ();
        });
        return true;
    }

    // Inserts (or replaces) the reference being pointed at.
    private void point (int r0, int c0, int r1, int c1) {
        var reference = Refs.range (r0, c0, r1, c1);
        if (state.sheet != edit_sheet) {
            reference = Refs.quoted_sheet (state.tabs[state.sheet].name) + "!" + reference;
        }
        if (point_start >= 0) {
            editor.delete_text (point_start, point_end);
        } else {
            point_start = editor.get_position ();
        }
        var position = point_start;
        editor.insert_text (reference, -1, ref position);
        point_end = position;
        editor.set_position (position);
    }

    private bool pointing () {
        if (!editing) {
            return false;
        }
        if (point_start >= 0 && editor.get_position () == point_end) {
            return true;
        }
        point_start = -1;
        return Refs.can_point (editor.text, editor.get_position ());
    }

    // --- input ----------------------------------------------------------------------------

    private void move (int dr, int dc, bool extend, bool jump = false, bool page = false) {
        tab_column = -1;
        run_held ("selection.move", "{\"dr\":%d,\"dc\":%d,\"extend\":%s,\"jump\":%s,\"page\":%s}".printf (
            dr, dc, extend.to_string (), jump.to_string (), page.to_string ()));
    }

    /** A key press, as the grid or the cell editor gets it (for tests: GTK cannot synthesise one). */
    public bool press_key (uint key, Gdk.ModifierType mods) {
        return editing ? on_editor_key (key, 0, mods) : on_key (key, 0, mods);
    }

    // The keys the grid acts on.
    private static bool grid_key (uint key, Gdk.ModifierType mods) {
        if (Gdk.ModifierType.CONTROL_MASK in mods) {
            var lower = Gdk.keyval_to_lower (key);
            if (lower == Gdk.Key.c || lower == Gdk.Key.x || lower == Gdk.Key.v || lower == Gdk.Key.a
                || lower == Gdk.Key.d || lower == Gdk.Key.r || key == Gdk.Key.space) {
                return true;
            }
            if (key == Gdk.Key.Tab || key == Gdk.Key.ISO_Left_Tab) {
                return false;
            }
        }
        uint[] keys = { Gdk.Key.Up, Gdk.Key.Down, Gdk.Key.Left, Gdk.Key.Right, Gdk.Key.Page_Up, Gdk.Key.Page_Down,
                        Gdk.Key.Return, Gdk.Key.KP_Enter, Gdk.Key.Tab, Gdk.Key.ISO_Left_Tab, Gdk.Key.Home,
                        Gdk.Key.End, Gdk.Key.F2, Gdk.Key.BackSpace, Gdk.Key.Delete, Gdk.Key.Escape };
        return key in keys;
    }

    private bool on_key (uint key, uint code, Gdk.ModifierType mods) {
        if (holding > 0 && grid_key (key, mods)) {
            hold (null, key, mods);
            return true;
        }
        if (!state.is_open || editing) {
            return false;
        }
        if (art_selected != 0 && object_key (key, mods)) {
            return true;
        }
        var shift = Gdk.ModifierType.SHIFT_MASK in mods;
        var control = Gdk.ModifierType.CONTROL_MASK in mods;
        if (Gdk.ModifierType.ALT_MASK in mods && key == Gdk.Key.Down) {
            unowned var header = view != null && view.sheet == state.sheet ? view.cell (state.row, state.col) : null;
            if (header != null && header.has_filter) {
                show_filter.begin (state.row, state.col);
                return true;
            }
        }
        var page = int.max (row_at (get_height ()) - row_at (split_y ()) - 1, 1);
        // Ctrl+Tab leaves the grid, as F6 does.
        if (control && (key == Gdk.Key.Tab || key == Gdk.Key.ISO_Left_Tab)) {
            return false;
        }
        if (control && (key == Gdk.Key.Page_Up || key == Gdk.Key.Page_Down)) {
            run_held (key == Gdk.Key.Page_Up ? "sheet.previous" : "sheet.next");
            return true;
        }
        if (control && key == Gdk.Key.space) {
            run_held (shift ? "edit.selectAll" : "selection.column");
            return true;
        }
        if (control && key == Gdk.Key.dollar) {
            run.begin ("home.numberFormat", "{\"format\":\"Currency\"}");
            return true;
        }
        if (control && key == Gdk.Key.semicolon) {
            begin_edit (today ());
            return true;
        }
        if (control) {
            switch (Gdk.keyval_to_lower (key)) {
                case Gdk.Key.c: copy.begin (); return true;
                case Gdk.Key.x: copy.begin (true); return true;
                case Gdk.Key.v:
                    // Ctrl+Shift+V pastes values only, as in Excel.
                    if (shift) {
                        activate_action_variant ("win.paste-special", new Variant.string ("values"));
                    } else {
                        paste.begin ();
                    }
                    return true;
                case Gdk.Key.a: run_held ("edit.selectAll"); return true;
                case Gdk.Key.d: run.begin ("edit.fillDown"); return true;
                case Gdk.Key.r: run.begin ("edit.fillRight"); return true;
                default: break;
            }
        }
        switch (key) {
            case Gdk.Key.Up: move (-1, 0, shift, control); return true;
            case Gdk.Key.Down: move (1, 0, shift, control); return true;
            case Gdk.Key.Left: move (0, -1, shift, control); return true;
            case Gdk.Key.Right: move (0, 1, shift, control); return true;
            case Gdk.Key.Page_Up: move (-page, 0, shift, false, true); return true;
            case Gdk.Key.Page_Down: move (page, 0, shift, false, true); return true;
            case Gdk.Key.Return:
            case Gdk.Key.KP_Enter: run_held ("selection.move", tab_move (shift ? -1 : 1, 0)); return true;
            case Gdk.Key.Tab: run_held ("selection.move", tab_move (0, 1)); return true;
            case Gdk.Key.ISO_Left_Tab: run_held ("selection.move", tab_move (0, -1)); return true;
            case Gdk.Key.Home:
                go_to (control ? 0 : state.row, 0, shift);
                return true;
            case Gdk.Key.End:
                if (control) {
                    go_to (int.max (rows.used, 0), int.max (columns.used, 0), shift);
                } else {
                    end_of_row.begin (shift);
                }
                return true;
            case Gdk.Key.F2: begin_edit (); return true;
            case Gdk.Key.BackSpace: begin_edit (""); return true;
            case Gdk.Key.Delete:
                if (art_selected != 0) {
                    run.begin ("object.delete", "{\"kind\":\"%s\",\"id\":%u}".printf (art_kind, art_selected));
                    art_selected = 0;
                } else {
                    run.begin ("edit.clearContents");
                }
                return true;
            case Gdk.Key.Escape:
                if (art_selected != 0 || copied_generation >= 0) {
                    art_selected = 0;
                    copied_generation = -1;
                    queue_draw ();
                    return true;
                }
                return false;
            default: return false;
        }
    }

    // Selects one cell, or extends the selection to it.
    private void go_to (int row, int col, bool extend) {
        if (extend) {
            var r0 = int.min (state.anchor_row, row);
            var c0 = int.min (state.anchor_col, col);
            select (Refs.range (r0, c0, int.max (state.anchor_row, row), int.max (state.anchor_col, col)),
                    Refs.cell (state.anchor_row, state.anchor_col));
        } else {
            select (Refs.cell (row, col), Refs.cell (row, col));
        }
        scroll_to_cell (row, col);
    }

    // The last cell with anything in this row: Ctrl+Left from the far end finds it.
    private async void end_of_row (bool extend) {
        var row = state.row;
        var anchor_row = state.anchor_row;
        var anchor_col = state.anchor_col;
        var far = int.min (int.max (columns.used, 0) + 1, columns.count - 1);
        var cell = Refs.cell (row, far);
        holding++;
        yield run ("selection.set", "{\"range\":\"%s\"}".printf (cell));
        yield run ("selection.move", "{\"dr\":0,\"dc\":-1,\"jump\":true}");
        if (extend) {
            var col = state.col;
            select (Refs.range (int.min (anchor_row, row), int.min (anchor_col, col),
                                int.max (anchor_row, row), int.max (anchor_col, col)),
                    Refs.cell (anchor_row, anchor_col));
        }
        release ();
    }

    // --- objects from the keyboard ----------------------------------------------------------

    private Engine.Placed[] objects () {
        Engine.Placed[] all = {};
        if (view != null && view.sheet == state.sheet) {
            foreach (var picture in view.pictures) {
                all += picture;
            }
            foreach (var chart in view.charts) {
                all += chart;
            }
            foreach (var art in view.word_art) {
                all += art;
            }
        }
        return all;
    }

    /** Selects the next (or previous) chart or WordArt on the sheet; false when there is none. */
    public bool select_next_object (int step = 1) {
        var all = objects ();
        if (all.length == 0) {
            return false;
        }
        var at = step > 0 ? -1 : 0;
        for (int i = 0; i < all.length; i++) {
            if (all[i].id == art_selected && kind_of (all[i]) == art_kind) {
                at = i;
            }
        }
        at = (at + step + all.length) % all.length;
        var picked = all[at];
        art_selected = picked.id;
        art_kind = kind_of (picked);
        scroll_to_cell (picked.row, picked.col);
        grab_focus ();
        queue_draw ();
        var kind = art_kind == "shape" ? _("WordArt") : art_kind == "image" ? _("Picture") : _("Chart");
        announce (_("%s %d of %d selected").printf (kind, at + 1, all.length), Gtk.AccessibleAnnouncementPriority.MEDIUM);
        return true;
    }

    // With an object selected: Tab goes round the objects, arrows move it, Shift+arrows size it.
    private bool object_key (uint key, Gdk.ModifierType mods) {
        var art = art_by_id (art_selected);
        if (art == null) {
            return false;
        }
        double dx = 0, dy = 0;
        switch (key) {
            case Gdk.Key.Tab: return select_next_object (1);
            case Gdk.Key.ISO_Left_Tab: return select_next_object (-1);
            case Gdk.Key.Return:
            case Gdk.Key.KP_Enter:
                if (art_kind == "shape") {
                    word_art_activated (art.id);
                } else {
                    chart_activated (art.id);
                }
                return true;
            case Gdk.Key.Left: dx = -1; break;
            case Gdk.Key.Right: dx = 1; break;
            case Gdk.Key.Up: dy = -1; break;
            case Gdk.Key.Down: dy = 1; break;
            default: return false;
        }
        var step = (Gdk.ModifierType.CONTROL_MASK in mods ? 1 : 8) * zoom_factor;
        var r = art_rect (art);
        if (Gdk.ModifierType.SHIFT_MASK in mods) {
            place (art, r.origin.x, r.origin.y, double.max (r.size.width + dx * step, 12 * zoom_factor),
                   double.max (r.size.height + dy * step, 12 * zoom_factor));
        } else {
            place (art, double.max (r.origin.x + dx * step, column_x (0)),
                   double.max (r.origin.y + dy * step, row_y (0)), r.size.width, r.size.height);
        }
        send_object (art);
        return true;
    }

    // Puts an object's top-left corner and size, in view coordinates, back into its anchor.
    private void place (Engine.Placed art, double left, double top, double width, double height) {
        var z = zoom_factor;
        var col = column_at (double.max (left, header_width ()));
        var row = row_at (double.max (top, header_height ()));
        art.col = col;
        art.row = row;
        art.dx = (left - column_x (col)) / z;
        art.dy = (top - row_y (row)) / z;
        art.width = width / z;
        art.height = height / z;
        queue_draw ();
    }

    /**
     * Double-clicking a header edge fits that column (or row) to its contents, as Excel does; GridCraft does the
     * measuring (home.autofitColumnWidth / home.autofitRowHeight). When the edge belongs to a column (row) that is
     * part of a selection of whole columns (rows), every selected one is fitted.
     */
    private void autofit_edge (int col, int row) {
        if (col >= 0) {
            var first = col;
            var last = col;
            foreach (var range in state.ranges) {
                if (range.r0 == 0 && range.r1 >= rows.count - 1 && col >= range.c0 && col <= range.c1) {
                    first = range.c0;
                    last = range.c1;
                }
            }
            autofit_columns.begin ("%s:%s".printf (Refs.column_name (first), Refs.column_name (last)));
        } else {
            var first = row;
            var last = row;
            foreach (var range in state.ranges) {
                if (range.c0 == 0 && range.c1 >= columns.count - 1 && row >= range.r0 && row <= range.r1) {
                    first = range.r0;
                    last = range.r1;
                }
            }
            run.begin ("home.autofitRowHeight", "{\"rows\":\"%d:%d\"}".printf (first + 1, last + 1));
        }
    }

    private void on_pressed (Gtk.GestureClick gesture, int presses, double x, double y) {
        if (!state.is_open || state.macro_running) {
            return;
        }
        if (x < row_gutter () || y < column_gutter ()) {
            outline_press (x, y);
            return;
        }
        var button = button_at (x, y);
        if (button != null) {
            macro_pressed (button.id);
            return;
        }
        unowned var filter = filter_button_at (x, y);
        if (!editing && filter != null) {
            show_filter.begin (filter.row, filter.col);
            return;
        }
        if (!editing && press_word_art (x, y, presses)) {
            return;
        }
        art_selected = 0;
        queue_draw ();
        resize_col = column_edge (x, y);
        resize_row = row_edge (x, y);
        if (resize_col >= 0 || resize_row >= 0) {
            if (presses == 2) {
                autofit_edge (resize_col, resize_row);
                resize_col = resize_row = -1;
                return;
            }
            resize_size = resize_col >= 0 ? columns.size (resize_col) : rows.size (resize_row);
            return;
        }
        if (!editing && on_fill_handle (x, y)) {
            if (presses == 2) {
                fill_to_end.begin ();
                return;
            }
            filling = true;
            fill_row = state.ranges[0].r1;
            fill_col = state.ranges[0].c1;
            return;
        }
        var shift = Gdk.ModifierType.SHIFT_MASK in gesture.get_current_event_state ();
        var control = Gdk.ModifierType.CONTROL_MASK in gesture.get_current_event_state ();
        var row = row_at (y);
        var col = column_at (x);
        if (x < header_width () && y < header_height ()) {
            run.begin ("edit.selectAll");
        } else if (y < header_height ()) {
            var first = shift ? state.anchor_col : col;
            dragging_columns = first;
            select ("%s:%s".printf (Refs.column_name (int.min (first, col)), Refs.column_name (int.max (first, col))),
                    Refs.cell (0, first));
        } else if (x < header_width ()) {
            var first = shift ? state.anchor_row : row;
            dragging_rows = first;
            select ("%d:%d".printf (int.min (first, row) + 1, int.max (first, row) + 1), Refs.cell (first, 0));
        } else {
            var m = merge_at (row, col);
            if (m != null) {
                row = m.r0;
                col = m.c0;
            }
            if (pointing ()) {
                point (row, col, row, col);
                dragging = true;
                drag_row = row;
                drag_col = col;
                return;
            }
            if (editing) {
                var then = Refs.cell (row, col);
                commit_edit.begin (false, false, (obj, res) => {
                    if (commit_edit.end (res)) {
                        select (then, then);
                    }
                });
                return;
            }
            grab_focus ();
            if (control && view != null && view.cell (row, col) != null && view.cell (row, col).link) {
                var at = Refs.cell (row, col);
                run.begin ("selection.set", "{\"range\":\"%s\"}".printf (at), (obj, res) => {
                    run.end (res);
                    follow_link.begin ();
                });
            } else if (presses == 2) {
                begin_edit ();
            } else if (shift) {
                select (Refs.range (state.anchor_row, state.anchor_col, row, col),
                        Refs.cell (state.anchor_row, state.anchor_col));
            } else {
                dragging = true;
                drag_row = row;
                drag_col = col;
                select (Refs.cell (row, col), Refs.cell (row, col));
            }
        }
    }

    // Double-click on the fill handle: fill down beside the neighbouring data.
    private async void fill_to_end () {
        var extent = yield run ("cm.fillExtent");
        if (extent.ok && extent.value != null && extent.value.get_node_type () == Json.NodeType.OBJECT) {
            yield run ("edit.autoFill", Json.to_string (extent.value, false));
        }
    }

    // The first column or row of a drag along the headings, or -1.
    private int dragging_columns = -1;
    private int dragging_rows = -1;

    private int drag_row = 0;
    private int drag_col = 0;
    private int drag_to_row = -1;
    private int drag_to_col = -1;

    // The one selected area the fill handle belongs to, if it is not whole rows or columns.
    private bool fill_handle (out double x, out double y) {
        x = y = 0;
        if (state.ranges.length != 1 || state.ranges[0].r1 >= rows.count - 1 || state.ranges[0].c1 >= columns.count - 1) {
            return false;
        }
        var r = state.ranges[0];
        x = column_x (r.c1) + columns.size (r.c1) * zoom_factor - 1;
        y = row_y (r.r1) + rows.size (r.r1) * zoom_factor - 1;
        return x > header_width () && y > header_height ();
    }

    private bool on_fill_handle (double px, double py) {
        double x, y;
        return fill_handle (out x, out y) && (px - x).abs () <= 5 && (py - y).abs () <= 5;
    }

    // The selection plus the cells dragged over, in whichever direction went further.
    private Engine.Range fill_target () {
        var r = state.ranges[0];
        var down = fill_row - r.r1;
        var up = r.r0 - fill_row;
        var right = fill_col - r.c1;
        var left = r.c0 - fill_col;
        var vertical = int.max (down, up);
        var horizontal = int.max (right, left);
        if (vertical <= 0 && horizontal <= 0) {
            return r;
        }
        if (vertical >= horizontal) {
            r.r0 = int.min (r.r0, fill_row);
            r.r1 = int.max (r.r1, fill_row);
        } else {
            r.c0 = int.min (r.c0, fill_col);
            r.c1 = int.max (r.c1, fill_col);
        }
        return r;
    }

    private void on_drag (double x, double y) {
        if (art_grab >= 0) {
            drag_word_art (x, y);
        } else if (filling) {
            fill_row = row_at (double.max (y - 2, header_height ()));
            fill_col = column_at (double.max (x - 2, header_width ()));
            scroll_to_cell (fill_row, fill_col);
            queue_draw ();
        } else if (resize_col >= 0) {
            var width = double.max ((x - column_x (resize_col)) / zoom_factor, 0);
            resize_size = Math.round (width);
            queue_draw ();
        } else if (resize_row >= 0) {
            resize_size = Math.round (double.max ((y - row_y (resize_row)) / zoom_factor, 0));
            queue_draw ();
        } else if (dragging_columns >= 0) {
            var col = column_at (double.max (x, header_width ()));
            if (col != drag_to_col) {
                drag_to_col = col;
                var first = dragging_columns;
                select ("%s:%s".printf (Refs.column_name (int.min (first, col)), Refs.column_name (int.max (first, col))),
                        Refs.cell (0, first));
            }
        } else if (dragging_rows >= 0) {
            var row = row_at (double.max (y, header_height ()));
            if (row != drag_to_row) {
                drag_to_row = row;
                var first = dragging_rows;
                select ("%d:%d".printf (int.min (first, row) + 1, int.max (first, row) + 1), Refs.cell (first, 0));
            }
        } else if (dragging) {
            var row = row_at (double.max (y, header_height ()));
            var col = column_at (double.max (x, header_width ()));
            if (row == drag_to_row && col == drag_to_col) {
                return;
            }
            drag_to_row = row;
            drag_to_col = col;
            if (editing) {
                point (drag_row, drag_col, row, col);
            } else if (row != drag_row || col != drag_col) {
                select (Refs.range (drag_row, drag_col, row, col), Refs.cell (drag_row, drag_col));
                scroll_to_cell (row, col);
            }
        }
    }

    private void on_drag_end () {
        if (art_grab >= 0) {
            finish_word_art ();
        } else if (filling) {
            filling = false;
            var source = state.ranges[0];
            var target = fill_target ();
            if (target.r0 != source.r0 || target.c0 != source.c0 || target.r1 != source.r1 || target.c1 != source.c1) {
                run.begin ("edit.autoFill", "{\"source\":\"%s\",\"target\":\"%s\"}".printf (
                    Refs.range (source.r0, source.c0, source.r1, source.c1),
                    Refs.range (target.r0, target.c0, target.r1, target.c1)));
            }
            queue_draw ();
        } else if (resize_col >= 0 && resize_size != columns.size (resize_col)) {
            var name = Refs.column_name (resize_col);
            run.begin ("home.columnWidth", "{\"cols\":\"%s:%s\",\"width\":%d}".printf (name, name, (int) resize_size));
        } else if (resize_row >= 0 && resize_size != rows.size (resize_row)) {
            run.begin ("home.rowHeight", "{\"rows\":\"%d:%d\",\"height\":%d}".printf (
                resize_row + 1, resize_row + 1, (int) resize_size));
        }
        resize_col = resize_row = -1;
        dragging_columns = dragging_rows = -1;
        if (painting && dragging && !editing) {
            paint.begin ();
        }
        dragging = false;
        drag_to_row = drag_to_col = -1;
        if (editing) {
            editor.grab_focus_without_selecting ();
            editor.set_position (point_end >= 0 && point_start >= 0 ? point_end : -1);
        }
    }

    // --- drawing --------------------------------------------------------------------------

    private static Gdk.RGBA rgba (string? hex, string fallback) {
        var c = Gdk.RGBA ();
        if (hex == null || !c.parse (hex)) {
            c.parse (fallback);
        }
        return c;
    }

    private static void fill (Gtk.Snapshot snapshot, Gdk.RGBA color, double x, double y, double w, double h) {
        if (w > 0 && h > 0) {
            snapshot.append_color (color, Graphene.Rect ().init ((float) x, (float) y, (float) w, (float) h));
        }
    }

    public override void snapshot (Gtk.Snapshot snapshot) {
        if (!state.is_open) {
            return;
        }
        var width = get_width ();
        var height = get_height ();
        var hw = header_width ();
        var hh = header_height ();
        fill (snapshot, rgba (null, "#ffffff"), hw, hh, width - hw, height - hh);

        var sx = double.min (split_x (), width);
        var sy = double.min (split_y (), height);
        var first_row = row_at (sy);
        var first_col = column_at (sx);
        // Scrolling pane, then the frozen ones over it.
        draw_pane (snapshot, first_row, first_col, sx, sy, width - sx, height - sy);
        if (state.freeze_rows > 0) {
            draw_pane (snapshot, 0, first_col, sx, hh, width - sx, sy - hh);
        }
        if (state.freeze_cols > 0) {
            draw_pane (snapshot, first_row, 0, hw, sy, sx - hw, height - sy);
        }
        if (state.freeze_rows > 0 && state.freeze_cols > 0) {
            draw_pane (snapshot, 0, 0, hw, hh, sx - hw, sy - hh);
        }
        var split = rgba (null, "#808080");
        if (state.freeze_rows > 0) {
            fill (snapshot, split, hw, sy - 1, width - hw, 1);
        }
        if (state.freeze_cols > 0) {
            fill (snapshot, split, sx - 1, hh, 1, height - hh);
        }
        draw_headers (snapshot, first_row, first_col);
        if (editing && editor.visible && edit_sheet == state.sheet) {
            snapshot_child (editor, snapshot);
        }
    }

    private void draw_pane (Gtk.Snapshot snapshot, int first_row, int first_col, double x, double y, double w, double h) {
        if (w <= 0 || h <= 0) {
            return;
        }
        snapshot.push_clip (Graphene.Rect ().init ((float) x, (float) y, (float) w, (float) h));
        // The rows and columns this pane holds: the frozen ones, or all the others.
        var frozen_rows = y < split_y () - 0.5;
        var frozen_cols = x < split_x () - 0.5;
        pane = Engine.Range () {
            r0 = frozen_rows ? 0 : state.freeze_rows, r1 = frozen_rows ? state.freeze_rows - 1 : rows.count - 1,
            c0 = frozen_cols ? 0 : state.freeze_cols, c1 = frozen_cols ? state.freeze_cols - 1 : columns.count - 1
        };
        int[] shown_rows = {};
        int[] shown_cols = {};
        for (var r = first_row; r <= pane.r1 && row_y (r) < y + h; r++) {
            if (rows.size (r) > 0) {
                shown_rows += r;
            }
        }
        for (var c = first_col; c <= pane.c1 && column_x (c) < x + w; c++) {
            if (columns.size (c) > 0) {
                shown_cols += c;
            }
        }

        if (view == null || view.gridlines) {
            var line = rgba (null, "#d8d8d8");
            foreach (var r in shown_rows) {
                fill (snapshot, line, x, row_y (r) + rows.size (r) * zoom_factor - 1, w, 1);
            }
            foreach (var c in shown_cols) {
                fill (snapshot, line, column_x (c) + columns.size (c) * zoom_factor - 1, y, 1, h);
            }
        }

        if (view != null && view.sheet == state.sheet) {
            // Merged areas hide the gridlines inside them and are drawn once, from their anchor.
            foreach (var m in view.merges) {
                if (m.r0 > pane.r1 || m.r1 < pane.r0 || m.c0 > pane.c1 || m.c1 < pane.c0) {
                    continue;
                }
                var r = cell_rect (m.r0, m.c0, m.r1, m.c1);
                fill (snapshot, rgba (null, "#ffffff"), r.origin.x, r.origin.y, r.size.width - 1, r.size.height - 1);
                unowned var anchor = view.cell (m.r0, m.c0);
                if (anchor != null) {
                    draw_cell (snapshot, anchor, r, false);
                }
            }
            foreach (var r in shown_rows) {
                // Include a neighbour on each side: its text may spill into the pane.
                for (var c = int.max (first_col - 20, pane.c0); c < first_col; c++) {
                    draw_at (snapshot, r, c);
                }
                foreach (var c in shown_cols) {
                    draw_at (snapshot, r, c);
                }
                var after = shown_cols.length > 0 ? shown_cols[shown_cols.length - 1] + 1 : first_col;
                for (var c = after; c < after + 20 && c <= pane.c1; c++) {
                    draw_at (snapshot, r, c);
                }
            }
            draw_sparklines (snapshot);
            draw_pictures (snapshot);
            draw_charts (snapshot);
            draw_buttons (snapshot);
            draw_word_art (snapshot);
            if (!preview) {
                draw_word_art_handles (snapshot);
            }
        }
        if (!preview) {
            draw_selection (snapshot);
        }
        snapshot.pop ();
    }

    /** The rows and columns of the pane being drawn. */
    private Engine.Range pane = Engine.Range ();

    // Anchored in the scrolling part, while a frozen pane is being drawn: it passes under it.
    private bool scrolls_under (int row, int col) {
        return (pane.r1 < state.freeze_rows && row > pane.r1) || (pane.c1 < state.freeze_cols && col > pane.c1);
    }

    private void draw_at (Gtk.Snapshot snapshot, int row, int col) {
        unowned var cell = view.cell (row, col);
        if (cell == null || columns.size (col) <= 0 || merge_at (row, col) != null) {
            return;
        }
        draw_cell (snapshot, cell, cell_rect (row, col, row, col), true);
    }

    private void draw_cell (Gtk.Snapshot snapshot, Engine.Cell cell, Graphene.Rect r, bool may_spill) {
        var style = cell.style;
        var z = zoom_factor;
        var x = r.origin.x;
        var y = r.origin.y;
        var w = r.size.width;
        var h = r.size.height;
        if (style.fill != null) {
            fill (snapshot, rgba (style.fill, "#ffffff"), x, y, w - 1, h - 1);
        }
        if (cell.bar >= 0) {
            var color = rgba (cell.bar_color, "#638ec6");
            color.alpha = 0.55f;
            fill (snapshot, color, x + 2, y + 2, (w - 5) * cell.bar, h - 5);
        }
        var icon_space = 0.0;
        if (cell.icon >= 0 && cell.icons > 1) {
            var t = (float) cell.icon / (cell.icons - 1);
            var color = t < 0.34f ? rgba (null, "#d13b2f") : t < 0.67f ? rgba (null, "#f2b82e") : rgba (null, "#2e9e4f");
            var size = double.min (10 * z, h - 4);
            var dot = Graphene.Rect ().init ((float) (x + 3), (float) (y + (h - size) / 2), (float) size, (float) size);
            var rounded = Gsk.RoundedRect ().init_from_rect (dot, (float) size / 2);
            snapshot.push_rounded_clip (rounded);
            snapshot.append_color (color, dot);
            snapshot.pop ();
            icon_space = size + 4;
        }
        // The cell being edited shows the editor instead.
        if (cell.text != "" && !(editing && edit_sheet == state.sheet && cell.row == edit_row && cell.col == edit_col)) {
            var room = r;
            if (cell.has_filter) {
                // The button takes the right end of the cell.
                room.size.width = float.max (room.size.width - (float) (FILTER_BUTTON * z), 1);
            }
            draw_text (snapshot, cell, room, may_spill && !cell.has_filter, icon_space);
        }
        draw_borders (snapshot, style, r);
        if (cell.has_filter) {
            draw_filter_button (snapshot, cell.filtered, r);
        }
        if (cell.comment) {
            fill (snapshot, rgba (null, "#c0392b"), x + w - 6, y, 5, 5);
        }
    }

    // Where a header cell's filter button is, given the cell.
    private Graphene.Rect filter_button_rect (Graphene.Rect r) {
        var size = double.min (FILTER_BUTTON * zoom_factor, double.min (r.size.width, r.size.height) - 2);
        return Graphene.Rect ().init ((float) (r.origin.x + r.size.width - size - 2),
                                      (float) (r.origin.y + r.size.height - size - 2), (float) size, (float) size);
    }

    private void draw_filter_button (Gtk.Snapshot snapshot, bool filtered, Graphene.Rect cell) {
        var b = filter_button_rect (cell);
        fill (snapshot, rgba (null, "#f4f4f4"), b.origin.x, b.origin.y, b.size.width, b.size.height);
        outline (snapshot, rgba (null, "#a0a0a0"), b, 1);
        // An arrow, or a funnel while the column is filtering.
        var s = b.size.width / 16.0f;
        var path = new Gsk.PathBuilder ();
        var x = b.origin.x;
        var y = b.origin.y;
        if (filtered) {
            path.move_to (x + 3 * s, y + 4 * s);
            path.line_to (x + 13 * s, y + 4 * s);
            path.line_to (x + 9 * s, y + 8 * s);
            path.line_to (x + 9 * s, y + 13 * s);
            path.line_to (x + 7 * s, y + 11 * s);
            path.line_to (x + 7 * s, y + 8 * s);
        } else {
            path.move_to (x + 4 * s, y + 6 * s);
            path.line_to (x + 12 * s, y + 6 * s);
            path.line_to (x + 8 * s, y + 11 * s);
        }
        path.close ();
        snapshot.append_fill (path.to_path (), Gsk.FillRule.WINDING, rgba (null, filtered ? "#1a5fb4" : "#404040"));
    }

    private Gtk.Popover? filter_popover = null;
    /** The open filter drop-down, for tests. */
    public Gtk.Popover? open_filter {
        get { return filter_popover; }
    }

    // The header cell whose filter button is under the pointer.
    private unowned Engine.Cell? filter_button_at (double x, double y) {
        if (view == null || view.sheet != state.sheet || x < header_width () || y < header_height ()) {
            return null;
        }
        unowned var cell = view.cell (row_at (y), column_at (x));
        if (cell == null || !cell.has_filter) {
            return null;
        }
        var b = filter_button_rect (cell_rect (cell.row, cell.col, cell.row, cell.col));
        var p = Graphene.Point ().init ((float) x, (float) y);
        return b.contains_point (p) ? cell : null;
    }

    /** Sort and the value checklist for the column headed by this cell. */
    public async void show_filter (int row, int col) {
        var at = "{\"row\":%d,\"col\":%d}".printf (row, col);
        var result = yield run ("cm.filterChoices", at);
        if (!result.ok || result.value == null) {
            return;
        }
        if (filter_popover != null) {
            filter_popover.unparent ();
        }
        var popover = new Gtk.Popover () { has_arrow = false, halign = Gtk.Align.START };
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 3) {
            margin_start = 9, margin_end = 9, margin_top = 9, margin_bottom = 9, width_request = 200
        };
        string[] orders = { _("Sort A to Z"), _("Sort Z to A") };
        for (int i = 0; i < orders.length; i++) {
            var descending = i == 1;
            var button = new Gtk.Button () { css_classes = { "flat" } };
            button.child = new Gtk.Label (orders[i]) { xalign = 0, hexpand = true };
            button.clicked.connect (() => {
                popover.popdown ();
                run.begin ("cm.filterSort", "{\"row\":%d,\"col\":%d,\"descending\":%s}".printf (
                    row, col, descending.to_string ()));
            });
            box.append (button);
        }
        box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

        var all = new Gtk.CheckButton.with_label (_("(Select All)"));
        var list = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        Gtk.CheckButton[] checks = {};
        result.value.get_object ().get_array_member ("values").foreach_element ((a, i, element) => {
            var value = element.get_object ();
            var check = new Gtk.CheckButton.with_label (value.get_string_member ("label")) {
                active = value.get_boolean_member ("checked")
            };
            checks += check;
            list.append (check);
        });
        var ok = new Gtk.Button.with_label (_("OK")) { css_classes = { "suggested-action" } };
        var boxes = new GenericArray<Gtk.CheckButton> ();
        foreach (var check in checks) {
            boxes.add (check);
        }
        new ValueChecks (all, ok, boxes);
        box.append (all);
        var scroller = new Gtk.ScrolledWindow () {
            child = list, hscrollbar_policy = Gtk.PolicyType.NEVER, propagate_natural_height = true,
            max_content_height = 260
        };
        box.append (scroller);

        var buttons = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) { halign = Gtk.Align.END, margin_top = 6 };
        var cancel = new Gtk.Button.with_label (_("Cancel"));
        cancel.clicked.connect (() => popover.popdown ());
        ok.clicked.connect (() => {
            var b = new Json.Builder ();
            b.begin_object ().set_member_name ("row").add_int_value (row);
            b.set_member_name ("col").add_int_value (col);
            b.set_member_name ("checked").begin_array ();
            foreach (var check in boxes) {
                b.add_boolean_value (check.active);
            }
            b.end_array ().end_object ();
            popover.popdown ();
            run.begin ("cm.filterApply", Json.to_string (b.get_root (), false));
        });
        buttons.append (cancel);
        buttons.append (ok);
        box.append (buttons);
        popover.child = box;
        popover.default_widget = ok;
        popover.closed.connect (() => grab_focus ());
        popover.set_parent (this);
        var cell = filter_button_rect (cell_rect (row, col, row, col));
        popover.pointing_to = { (int) cell.origin.x, (int) cell.origin.y, (int) cell.size.width, (int) cell.size.height };
        filter_popover = popover;
        popover.popup ();
    }

    // The fonts of parts of a cell's text, over the cell's own.
    private static void add_runs (Pango.AttrList attributes, Engine.Cell cell, double zoom) {
        cell.runs.foreach_element ((a, i, element) => {
            var run = element.get_array ();
            var start = (uint) run.get_int_element (0);
            var end = start + (uint) run.get_int_element (1);
            var font = run.get_object_element (2);
            Pango.Attribute[] found = {};
            if (font.has_member ("font")) {
                var family = font.get_string_member ("font");
                found += Pango.attr_family_new (family == "Calibri" ? "Calibri, Carlito, sans-serif" : family + ", sans-serif");
            }
            var size = font.has_member ("size") ? font.get_double_member ("size") : cell.style.size;
            var vert = font.has_member ("vert") ? font.get_string_member ("vert") : "baseline";
            var pixels = size * 96.0 / 72.0 * zoom;
            if (vert != "baseline") {
                found += Pango.attr_rise_new ((int) (pixels * (vert == "superscript" ? 0.35 : -0.15) * Pango.SCALE));
                pixels *= 0.65;
            }
            if (font.has_member ("size") || vert != "baseline") {
                found += new Pango.AttrSize.with_absolute ((int) (pixels * Pango.SCALE));
            }
            if (font.has_member ("bold")) {
                found += Pango.attr_weight_new (font.get_boolean_member ("bold") ? Pango.Weight.BOLD : Pango.Weight.NORMAL);
            }
            if (font.has_member ("italic")) {
                found += Pango.attr_style_new (font.get_boolean_member ("italic") ? Pango.Style.ITALIC : Pango.Style.NORMAL);
            }
            if (font.has_member ("underline")) {
                found += Pango.attr_underline_new (font.get_boolean_member ("underline") ? Pango.Underline.SINGLE : Pango.Underline.NONE);
            }
            if (font.has_member ("strike")) {
                found += Pango.attr_strikethrough_new (font.get_boolean_member ("strike"));
            }
            if (font.has_member ("color")) {
                var rgb = Gdk.RGBA ();
                rgb.parse (font.get_string_member ("color"));
                found += Pango.attr_foreground_new ((uint16) (rgb.red * 65535), (uint16) (rgb.green * 65535),
                                                    (uint16) (rgb.blue * 65535));
            }
            foreach (unowned var attribute in found) {
                var copy = attribute.copy ();
                copy.start_index = start;
                copy.end_index = end;
                attributes.change ((owned) copy);
            }
        });
    }

    // As many decimals of a General number as fit in `room`, or null if not even its whole part does.
    private static string? rounded_to_fit (Pango.Layout layout, Engine.Cell cell, double room) {
        if (cell.exact == null || cell.exact.abs () >= 1e15) {
            return null;
        }
        var probe = layout.copy ();
        for (int decimals = 9; decimals >= 0; decimals--) {
            var buffer = new char[64];
            unowned var text = cell.exact.format (buffer, "%%.%df".printf (decimals));
            var shown = text.dup ();
            if ("." in shown) {
                while (shown.has_suffix ("0")) {
                    shown = shown.substring (0, shown.length - 1);
                }
                if (shown.has_suffix (".")) {
                    shown = shown.substring (0, shown.length - 1);
                }
            }
            probe.set_text (shown, -1);
            int width, height;
            probe.get_pixel_size (out width, out height);
            if (width <= room) {
                // A small number is not rounded away to nothing.
                return shown == "0" || shown == "-0" ? null : shown;
            }
        }
        return null;
    }

    private void draw_text (Gtk.Snapshot snapshot, Engine.Cell cell, Graphene.Rect r, bool may_spill, double icon_space) {
        var style = cell.style;
        var z = zoom_factor;
        var pad = 3 * z;
        var font = cell_font (style, z);

        var layout = create_pango_layout (cell.text);
        layout.set_font_description (font);
        if (style.underline || style.strike || cell.link || cell.runs != null) {
            var attributes = new Pango.AttrList ();
            if (style.underline || cell.link) {
                attributes.insert (Pango.attr_underline_new (Pango.Underline.SINGLE));
            }
            if (style.strike) {
                attributes.insert (Pango.attr_strikethrough_new (true));
            }
            if (cell.runs != null) {
                add_runs (attributes, cell, z);
            }
            layout.set_attributes (attributes);
        }

        var align = style.h;
        if (align == "general") {
            align = cell.centred ? "center" : cell.numeric ? "right" : "left";
        }
        var indent = style.indent * 9 * z;
        var room = r.size.width - 2 * pad - icon_space - indent;
        if (style.wrap || align == "justify") {
            layout.set_width ((int) (double.max (room, 1) * Pango.SCALE));
            layout.set_wrap (Pango.WrapMode.WORD_CHAR);
            var attributes = layout.get_attributes () ?? new Pango.AttrList ();
            attributes.insert (Pango.attr_insert_hyphens_new (false));
            layout.set_attributes (attributes);
        }
        int tw, th;
        layout.get_pixel_size (out tw, out th);
        if (!style.wrap && tw > room && style.shrink) {
            font.set_absolute_size (style.size * 96.0 / 72.0 * z * Pango.SCALE * double.max (room / tw, 0.2));
            layout.set_font_description (font);
            layout.get_pixel_size (out tw, out th);
        } else if (!style.wrap && tw > room && cell.numeric) {
            // A number is never shown cut off: a General one is rounded, else it is not shown.
            layout.set_text (rounded_to_fit (layout, cell, room) ?? "###", -1);
            layout.get_pixel_size (out tw, out th);
        }

        var left = r.origin.x;
        var right = r.origin.x + r.size.width;
        if (may_spill && !style.wrap && !cell.numeric && tw > room) {
            if (align != "right") {
                for (var c = cell.col + 1; c < columns.count && right - left < tw + 2 * pad; c++) {
                    if (!is_empty (cell.row, c)) {
                        break;
                    }
                    right += (float) (columns.size (c) * z);
                }
            }
            if (align != "left") {
                for (var c = cell.col - 1; c >= 0 && right - left < tw + 2 * pad; c--) {
                    if (!is_empty (cell.row, c)) {
                        break;
                    }
                    left -= (float) (columns.size (c) * z);
                }
            }
            // The text covers the gridlines it crosses.
            if (right - left > r.size.width && (view == null || view.gridlines)) {
                fill (snapshot, rgba (style.fill, "#ffffff"), left + 1, r.origin.y, right - left - 2, r.size.height - 1);
            }
        }

        double tx;
        if (style.wrap || align == "justify") {
            layout.set_alignment (align == "center" ? Pango.Alignment.CENTER
                                  : align == "right" ? Pango.Alignment.RIGHT : Pango.Alignment.LEFT);
            tx = r.origin.x + pad + icon_space + indent;
        } else if (align == "center" || align == "across") {
            tx = r.origin.x + (r.size.width - tw) / 2;
        } else if (align == "right") {
            tx = r.origin.x + r.size.width - pad - tw - indent;
        } else {
            tx = r.origin.x + pad + icon_space + indent;
        }
        var ty = style.v == "top" ? r.origin.y + 1
                 : style.v == "center" ? r.origin.y + (r.size.height - th) / 2
                 : r.origin.y + r.size.height - th - 1;

        var color = rgba (cell.color ?? style.color, cell.link ? "#0563c1" : "#000000");
        snapshot.push_clip (Graphene.Rect ().init ((float) left, r.origin.y, (float) (right - left - 1), r.size.height));
        snapshot.save ();
        snapshot.translate (Graphene.Point ().init ((float) Math.round (tx), (float) Math.round (ty)));
        snapshot.append_layout (layout, color);
        snapshot.restore ();
        snapshot.pop ();
    }

    private bool is_empty (int row, int col) {
        unowned var cell = view.cell (row, col);
        return (cell == null || cell.text == "") && merge_at (row, col) == null;
    }

    private void draw_borders (Gtk.Snapshot snapshot, Engine.CellStyle style, Graphene.Rect r) {
        for (int side = 0; side < 4; side++) {
            var kind = style.border_style[side];
            if (kind == null) {
                continue;
            }
            var color = rgba (style.border_color[side], "#000000");
            var thick = kind == "thick" ? 3 : kind.has_prefix ("medium") ? 2 : 1;
            var horizontal = side == 1 || side == 3;
            var x = side == 2 ? r.origin.x + r.size.width - 1 : r.origin.x - 1;
            var y = side == 3 ? r.origin.y + r.size.height - 1 : r.origin.y - 1;
            var length = horizontal ? r.size.width + 1 : r.size.height + 1;
            var dash = kind == "dotted" || kind == "hair" ? 2 : kind.contains ("dash") ? 5 : 0;
            var lines = kind == "double" ? 2 : 1;
            for (int line = 0; line < lines; line++) {
                var shift = line * 2 - (lines - 1);
                for (double at = 0; at < length; at += dash > 0 ? dash + 2 : length) {
                    var run_length = dash > 0 ? double.min (dash, length - at) : length;
                    if (horizontal) {
                        fill (snapshot, color, x + at, y + shift, run_length, thick);
                    } else {
                        fill (snapshot, color, x + shift, y + at, thick, run_length);
                    }
                }
            }
        }
    }

    private void draw_sparklines (Gtk.Snapshot snapshot) {
        var z = zoom_factor;
        foreach (var spark in view.sparklines) {
            var r = cell_rect (spark.row, spark.col, spark.row, spark.col);
            if (r.size.width < 8 || r.size.height < 8 || r.origin.x > get_width () || r.origin.y > get_height ()) {
                continue;
            }
            var node = chart_node ("s:%d:%u:%u".printf (view.sheet, spark.row, spark.col), view.generation, spark.primitives);
            if (node != null) {
                draw_node (snapshot, node, r, r.origin.x + 3 * z, r.origin.y + 3 * z, z);
            }
        }
    }

    private void draw_pictures (Gtk.Snapshot snapshot) {
        var z = zoom_factor;
        foreach (var picture in view.pictures) {
            var x = column_x (picture.col) + picture.dx * z;
            var y = row_y (picture.row) + picture.dy * z;
            var w = picture.width * z;
            var h = picture.height * z;
            if (x > get_width () || y > get_height () || x + w < 0 || y + h < 0 || scrolls_under (picture.row, picture.col)) {
                continue;
            }
            var key = "%d:%u".printf (view.sheet, picture.id);
            unowned var texture = textures.lookup (key);
            if (texture == null) {
                load_picture.begin (picture.id, key);
                continue;
            }
            snapshot.append_texture (texture, Graphene.Rect ().init ((float) x, (float) y, (float) w, (float) h));
        }
    }

    private HashTable<string, Gdk.Texture> textures = new HashTable<string, Gdk.Texture> (str_hash, str_equal);
    private GenericSet<string> textures_asked = new GenericSet<string> (str_hash, str_equal);

    // Asked for once: a picture the toolkit cannot read stays blank.
    private async void load_picture (uint32 id, string key) {
        if (textures_asked.contains (key)) {
            return;
        }
        textures_asked.add (key);
        var result = yield session.execute ("cm.picture", "{\"id\":%u}".printf (id));
        if (!result.ok || result.value == null) {
            return;
        }
        try {
            var bytes = new Bytes (Base64.decode (result.value.get_object ().get_string_member ("data")));
            textures.insert (key, Gdk.Texture.from_bytes (bytes));
            queue_draw ();
        } catch (Error e) {
            debug ("Picture: %s", e.message);
        }
    }

    private void draw_charts (Gtk.Snapshot snapshot) {
        var z = zoom_factor;
        foreach (var chart in view.charts) {
            var x = column_x (chart.col) + chart.dx * z;
            var y = row_y (chart.row) + chart.dy * z;
            var w = chart.width * z;
            var h = chart.height * z;
            if (x > get_width () || y > get_height () || x + w < 0 || y + h < 0 || scrolls_under (chart.row, chart.col)) {
                continue;
            }
            // The old picture stays up while a changed chart is redrawn.
            var key = "%d:%u".printf (view.sheet, chart.id);
            if (!chart_ages.contains (key) || chart_ages.lookup (key) != view.generation) {
                load_chart.begin (chart, key, view.generation);
            }
            unowned var primitives = charts.lookup (key);
            if (primitives == null) {
                continue;
            }
            var bounds = Graphene.Rect ().init ((float) x, (float) y, (float) w, (float) h);
            fill (snapshot, rgba (null, "#ffffff"), x, y, w, h);
            var node = chart_node (key, chart_ages.lookup (key), primitives);
            if (node != null) {
                draw_node (snapshot, node, bounds, x, y, z);
            }
        }
    }

    /** The retained render node for a chart's instructions, built the first time and after they change. */
    private Gsk.RenderNode? chart_node (string key, int64 revision, Json.Array primitives) {
        var node = nodes.get_node (key, (uint64) revision);
        if (node == null) {
            node = ChartPainter.build (get_pango_context (), primitives);
            if (node != null) {
                nodes.put (key, node, (uint64) revision);
            }
        }
        return node;
    }

    /** Appends a node drawn in chart units at (`x`, `y`) and `scale`, clipped to `bounds`. */
    private static void draw_node (Gtk.Snapshot snapshot, Gsk.RenderNode node, Graphene.Rect bounds,
                                   double x, double y, double scale) {
        snapshot.push_clip (bounds);
        snapshot.save ();
        snapshot.translate (Graphene.Point ().init ((float) x, (float) y));
        snapshot.scale ((float) scale, (float) scale);
        snapshot.append_node (node);
        snapshot.restore ();
        snapshot.pop ();
    }

    private async void load_chart (Engine.Chart chart, string key, int64 generation) {
        if (charts_pending.contains (key)) {
            return;
        }
        charts_pending.add (key);
        var primitives = yield session.chart (state.sheet, chart.id, (float) chart.width, (float) chart.height);
        charts_pending.remove (key);
        if (primitives != null) {
            charts.insert (key, primitives);
            chart_ages.insert (key, generation);
            queue_draw ();
        }
    }

    private Graphene.Rect button_rect (Engine.Button button) {
        var z = zoom_factor;
        return Graphene.Rect ().init ((float) (column_x (button.col) + button.dx * z),
                                      (float) (row_y (button.row) + button.dy * z),
                                      (float) (button.width * z), (float) (button.height * z));
    }

    private Engine.Button? button_at (double x, double y) {
        if (view == null || view.sheet != state.sheet || x < header_width () || y < header_height ()) {
            return null;
        }
        var point = Graphene.Point ().init ((float) x, (float) y);
        for (int i = view.buttons.length - 1; i >= 0; i--) {
            if (button_rect (view.buttons[i]).contains_point (point)) {
                return view.buttons[i];
            }
        }
        return null;
    }

    // Part of the sheet, so drawn in the sheet's own light colours.
    private void draw_buttons (Gtk.Snapshot snapshot) {
        foreach (var button in view.buttons) {
            var r = button_rect (button);
            var rounded = Gsk.RoundedRect ().init_from_rect (r, 4);
            snapshot.push_rounded_clip (rounded);
            snapshot.append_color (rgba (null, "#ececec"), r);
            var layout = create_pango_layout (button.text);
            var font = new Pango.FontDescription ();
            font.set_absolute_size (13 * zoom_factor * Pango.SCALE);
            layout.set_font_description (font);
            layout.set_width ((int) (r.size.width * Pango.SCALE));
            layout.set_alignment (Pango.Alignment.CENTER);
            layout.set_ellipsize (Pango.EllipsizeMode.END);
            int w, h;
            layout.get_pixel_size (out w, out h);
            snapshot.save ();
            snapshot.translate (Graphene.Point ().init (r.origin.x, r.origin.y + (r.size.height - h) / 2));
            snapshot.append_layout (layout, rgba (null, "#1a1a1a"));
            snapshot.restore ();
            snapshot.pop ();
            var edge = rgba (null, "#9a9a9a");
            snapshot.append_border (rounded, { 1, 1, 1, 1 }, { edge, edge, edge, edge });
        }
    }


    // --- WordArt objects --------------------------------------------------------------------

    private const double HANDLE = 8;
    private const double ROTATE_REACH = 26;

    // The engine's name for an object's kind.
    private static string kind_of (Engine.Placed art) {
        return (art is Engine.WordArt) ? "shape" : (art is Engine.Picture) ? "image" : "chart";
    }

    /** The WordArt, chart or picture of that kind ("shape", "chart" or "image") with this id. */
    private Engine.Placed? placed_by (string kind, uint32 id) {
        if (view == null) {
            return null;
        }
        if (kind == "image") {
            foreach (var picture in view.pictures) {
                if (picture.id == id) {
                    return picture;
                }
            }
        } else if (kind == "chart") {
            foreach (var chart in view.charts) {
                if (chart.id == id) {
                    return chart;
                }
            }
        } else {
            foreach (var art in view.word_art) {
                if (art.id == id) {
                    return art;
                }
            }
        }
        return null;
    }

    private Engine.Placed? art_by_id (uint32 id) {
        return placed_by (art_kind, id);
    }

    private Graphene.Rect art_rect (Engine.Placed art) {
        var z = zoom_factor;
        return Graphene.Rect ().init ((float) (column_x (art.col) + art.dx * z), (float) (row_y (art.row) + art.dy * z),
                                      (float) (art.width * z), (float) (art.height * z));
    }

    /** A point in the WordArt's own, unrotated frame: its centre is the origin. */
    private void art_local (Engine.Placed art, double x, double y, out double lx, out double ly) {
        var r = art_rect (art);
        var cx = r.origin.x + r.size.width / 2.0;
        var cy = r.origin.y + r.size.height / 2.0;
        var a = -art.rotation * Math.PI / 180;
        lx = (x - cx) * Math.cos (a) - (y - cy) * Math.sin (a);
        ly = (x - cx) * Math.sin (a) + (y - cy) * Math.cos (a);
    }

    /** The handle at a local point: 1-8 resize (clockwise from top-left), 9 rotate, 0 inside, -1 outside. */
    private int art_part (Engine.Placed art, double lx, double ly, bool selected) {
        var r = art_rect (art);
        var hw = r.size.width / 2.0;
        var hh = r.size.height / 2.0;
        if (selected) {
            double[] hx = { -hw, 0, hw, hw, hw, 0, -hw, -hw };
            double[] hy = { -hh, -hh, -hh, 0, hh, hh, hh, 0 };
            for (int i = 0; i < 8; i++) {
                if ((lx - hx[i]).abs () <= HANDLE && (ly - hy[i]).abs () <= HANDLE) {
                    return i + 1;
                }
            }
            if (art is Engine.WordArt && (lx).abs () <= HANDLE && (ly + hh + ROTATE_REACH).abs () <= HANDLE) {
                return 9;
            }
        }
        return lx.abs () <= hw && ly.abs () <= hh ? 0 : -1;
    }

    private Engine.Placed? art_at (double x, double y, out int part) {
        part = -1;
        if (view == null || view.sheet != state.sheet || x < header_width () || y < header_height ()) {
            return null;
        }
        // WordArt is drawn over charts, so it is hit first.
        for (int i = view.word_art.length - 1; i >= 0; i--) {
            var art = view.word_art[i];
            double lx, ly;
            art_local (art, x, y, out lx, out ly);
            part = art_part (art, lx, ly, art_kind == "shape" && art.id == art_selected);
            if (part >= 0) {
                return art;
            }
        }
        for (int i = view.charts.length - 1; i >= 0; i--) {
            var chart = view.charts[i];
            double lx, ly;
            art_local (chart, x, y, out lx, out ly);
            part = art_part (chart, lx, ly, art_kind == "chart" && chart.id == art_selected);
            if (part >= 0) {
                return chart;
            }
        }
        for (int i = view.pictures.length - 1; i >= 0; i--) {
            var picture = view.pictures[i];
            double lx, ly;
            art_local (picture, x, y, out lx, out ly);
            part = art_part (picture, lx, ly, art_kind == "image" && picture.id == art_selected);
            if (part >= 0) {
                return picture;
            }
        }
        return null;
    }

    private string? word_art_cursor (double x, double y) {
        if (art_grab >= 0) {
            return art_grab == 9 ? "grabbing" : art_grab == 0 ? "move" : null;
        }
        int part;
        if (art_at (x, y, out part) == null) {
            return null;
        }
        switch (part) {
            case 1: case 5: return "nwse-resize";
            case 3: case 7: return "nesw-resize";
            case 2: case 6: return "ns-resize";
            case 4: case 8: return "ew-resize";
            case 9: return "grab";
            default: return "move";
        }
    }

    private bool press_word_art (double x, double y, int presses) {
        int part;
        var art = art_at (x, y, out part);
        if (art == null) {
            return false;
        }
        grab_focus ();
        art_selected = art.id;
        art_kind = kind_of (art);
        if (presses == 2 && part == 0 && art_kind != "image") {
            if (art_kind == "shape") {
                word_art_activated (art.id);
            } else {
                chart_activated (art.id);
            }
            queue_draw ();
            return true;
        }
        art_grab = part;
        art_start_x = x;
        art_start_y = y;
        art_start_rect = art_rect (art);
        art_start_rotation = art.rotation;
        queue_draw ();
        return true;
    }

    private void drag_word_art (double x, double y) {
        var art = art_by_id (art_selected);
        if (art == null) {
            return;
        }
        var z = zoom_factor;
        var start = art_start_rect;
        float left = start.origin.x, top = start.origin.y, width = start.size.width, height = start.size.height;
        if (art_grab == 0) {
            left += (float) (x - art_start_x);
            top += (float) (y - art_start_y);
        } else if (art_grab == 9) {
            var cx = start.origin.x + start.size.width / 2.0;
            var cy = start.origin.y + start.size.height / 2.0;
            var degrees = Math.atan2 (y - cy, x - cx) * 180 / Math.PI + 90;
            if (drag_shift) {
                degrees = Math.round (degrees / 15) * 15;
            }
            art.rotation = (degrees % 360 + 360) % 360;
            queue_draw ();
            return;
        } else {
            // The pointer's movement in the frame the WordArt was grabbed in; the opposite edge stays put.
            var a = -art_start_rotation * Math.PI / 180;
            var dx = (x - art_start_x) * Math.cos (a) - (y - art_start_y) * Math.sin (a);
            var dy = (x - art_start_x) * Math.sin (a) + (y - art_start_y) * Math.cos (a);
            double l = -start.size.width / 2.0, t = -start.size.height / 2.0;
            double r = start.size.width / 2.0, b = start.size.height / 2.0;
            var h = art_grab;
            if (h == 1 || h == 7 || h == 8) l += dx;
            if (h == 3 || h == 4 || h == 5) r += dx;
            if (h == 1 || h == 2 || h == 3) t += dy;
            if (h == 5 || h == 6 || h == 7) b += dy;
            var min = 12.0 * z;
            if (r - l < min) {
                if (h == 1 || h == 7 || h == 8) l = r - min; else r = l + min;
            }
            if (b - t < min) {
                if (h == 1 || h == 2 || h == 3) t = b - min; else b = t + min;
            }
            // Back to the sheet: the new centre is the old one moved by the change, turned with the shape.
            var ox = (l + r) / 2.0;
            var oy = (t + b) / 2.0;
            var turn = art_start_rotation * Math.PI / 180;
            var cx = start.origin.x + start.size.width / 2.0 + ox * Math.cos (turn) - oy * Math.sin (turn);
            var cy = start.origin.y + start.size.height / 2.0 + ox * Math.sin (turn) + oy * Math.cos (turn);
            width = (float) (r - l);
            height = (float) (b - t);
            left = (float) (cx - width / 2.0);
            top = (float) (cy - height / 2.0);
        }
        // Show it where it will land: the anchor cell and offset follow the top-left corner.
        place (art, left, top, width, height);
    }

    private void finish_word_art () {
        var art = art_by_id (art_selected);
        var grab = art_grab;
        art_grab = -1;
        if (art != null && grab >= 0) {
            send_object (art);
        }
    }

    private void send_object (Engine.Placed art) {
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("kind").add_string_value (art_kind);
        b.set_member_name ("id").add_int_value (art.id);
        b.set_member_name ("at").add_string_value (Refs.cell (art.row, art.col));
        b.set_member_name ("dx").add_double_value (art.dx);
        b.set_member_name ("dy").add_double_value (art.dy);
        b.set_member_name ("width").add_double_value (art.width);
        b.set_member_name ("height").add_double_value (art.height);
        if (art_kind == "shape") {
            b.set_member_name ("rotation").add_double_value (art.rotation);
        }
        b.end_object ();
        run.begin ("object.move", Json.to_string (b.get_root (), false));
    }

    public void delete_selected_object () {
        if (art_selected != 0) {
            run.begin ("object.delete", "{\"kind\":\"%s\",\"id\":%u}".printf (art_kind, art_selected));
            art_selected = 0;
        }
    }

    public Engine.WordArt? word_art_with (uint32 id) {
        return placed_by ("shape", id) as Engine.WordArt;
    }

    /** The id of the selected WordArt, or 0. */
    public uint32 selected_word_art () {
        return art_kind == "shape" && art_by_id (art_selected) != null ? art_selected : 0;
    }

    /** The id of the selected chart, or 0. */
    public uint32 selected_chart () {
        return art_kind == "chart" && art_by_id (art_selected) != null ? art_selected : 0;
    }

    /** Selection outline and handles on the selected WordArt. */
    private void draw_word_art_handles (Gtk.Snapshot snapshot) {
        var art = art_by_id (art_selected);
        if (art == null) {
            return;
        }
        var r = art_rect (art);
        var color = sheet_accent ();
        snapshot.save ();
        snapshot.translate (Graphene.Point ().init (r.origin.x + r.size.width / 2, r.origin.y + r.size.height / 2));
        snapshot.rotate ((float) art.rotation);
        var box = Graphene.Rect ().init (-r.size.width / 2, -r.size.height / 2, r.size.width, r.size.height);
        var edge = Gsk.RoundedRect ().init_from_rect (box, 0);
        snapshot.append_border (edge, { 1, 1, 1, 1 }, { color, color, color, color });
        var hw = r.size.width / 2;
        var hh = r.size.height / 2;
        float[] hx = { -hw, 0, hw, hw, hw, 0, -hw, -hw };
        float[] hy = { -hh, -hh, -hh, 0, hh, hh, hh, 0 };
        var white = rgba (null, "#ffffff");
        for (int i = 0; i < 8; i++) {
            var square = Graphene.Rect ().init (hx[i] - 4, hy[i] - 4, 8, 8);
            snapshot.append_color (color, square);
            snapshot.append_color (white, Graphene.Rect ().init (hx[i] - 3, hy[i] - 3, 6, 6));
        }
        // Only WordArt rotates.
        if (!(art is Engine.WordArt)) {
            snapshot.restore ();
            return;
        }
        // The rotate handle: a round knob on a stem above the top edge.
        var stem = Graphene.Rect ().init (-0.5f, (float) (-hh - ROTATE_REACH), 1, (float) ROTATE_REACH);
        snapshot.append_color (color, stem);
        var knob = Graphene.Rect ().init (-5, (float) (-hh - ROTATE_REACH - 5), 10, 10);
        snapshot.push_rounded_clip (Gsk.RoundedRect ().init_from_rect (knob, 5));
        snapshot.append_color (color, knob);
        snapshot.pop ();
        snapshot.restore ();
    }

    // Decorative text: shadow, outline and fill as layouts, as the engine's text properties say.
    private void draw_word_art (Gtk.Snapshot snapshot) {
        foreach (var art in view.word_art) {
            var z = zoom_factor;
            var r = art_rect (art);
            var layout = create_pango_layout (art.text);
            var font = new Pango.FontDescription ();
            if (art.font != null) {
                font.set_family (art.font);
            }
            font.set_weight (art.bold ? Pango.Weight.BOLD : Pango.Weight.NORMAL);
            font.set_style (art.italic ? Pango.Style.ITALIC : Pango.Style.NORMAL);
            // Points to device pixels: the sheet is 96 dpi.
            font.set_absolute_size (art.size * 96.0 / 72.0 * z * Pango.SCALE);
            layout.set_font_description (font);
            layout.set_width ((int) (r.size.width * Pango.SCALE));
            layout.set_alignment (art.align == "left" ? Pango.Alignment.LEFT : art.align == "right" ? Pango.Alignment.RIGHT : Pango.Alignment.CENTER);
            int w, h;
            layout.get_pixel_size (out w, out h);

            snapshot.save ();
            snapshot.translate (Graphene.Point ().init (r.origin.x + r.size.width / 2, r.origin.y + r.size.height / 2));
            snapshot.rotate ((float) art.rotation);
            snapshot.translate (Graphene.Point ().init (-r.size.width / 2, -h / 2.0f));
            if (art.shadow != null) {
                var shade = rgba (null, art.shadow);
                shade.alpha = 0.8f;
                snapshot.save ();
                snapshot.translate (Graphene.Point ().init ((float) (2 * z), (float) (2 * z)));
                snapshot.append_layout (layout, shade);
                snapshot.restore ();
            }
            if (art.outline != null) {
                // The outline is the text stamped around its edge in the outline colour, under the fill.
                var edge = rgba (null, art.outline);
                var reach = (float) (art.outline_width * 96.0 / 72.0 * z / 2);
                for (int i = 0; i < 16; i++) {
                    var angle = i * Math.PI / 8;
                    snapshot.save ();
                    snapshot.translate (Graphene.Point ().init ((float) Math.cos (angle) * reach, (float) Math.sin (angle) * reach));
                    snapshot.append_layout (layout, edge);
                    snapshot.restore ();
                }
            }
            snapshot.append_layout (layout, rgba (null, art.fill ?? "#000000"));
            snapshot.restore ();
        }
    }

    private Gdk.RGBA accent () {
        return accent_probe.get_color ();
    }

    private static double luminance (Gdk.RGBA c) {
        double[] v = { c.red, c.green, c.blue };
        for (int i = 0; i < 3; i++) {
            v[i] = v[i] <= 0.04045 ? v[i] / 12.92 : Math.pow ((v[i] + 0.055) / 1.055, 2.4);
        }
        return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2];
    }

    /** The accent, darkened as far as it takes to stand out (3.5:1) on the white sheet. */
    public Gdk.RGBA sheet_accent () {
        var color = accent ();
        for (int i = 0; i < 20 && 1.05 / (luminance (color) + 0.05) < 3.5; i++) {
            color.red *= 0.92f;
            color.green *= 0.92f;
            color.blue *= 0.92f;
        }
        return color;
    }

    private void outline (Gtk.Snapshot snapshot, Gdk.RGBA color, Graphene.Rect r, float width) {
        var rounded = Gsk.RoundedRect ().init_from_rect (
            Graphene.Rect ().init (r.origin.x - 1, r.origin.y - 1, r.size.width + 1, r.size.height + 1), 0);
        snapshot.append_border (rounded, { width, width, width, width }, { color, color, color, color });
    }

    private void draw_selection (Gtk.Snapshot snapshot) {
        if (editing && state.sheet != edit_sheet) {
            return;
        }
        var color = sheet_accent ();
        // The darkened accent shades visibly whatever the accent is.
        var wash = sheet_accent ();
        wash.alpha = 0.16f;
        var active_merge = merge_at (state.row, state.col);
        var active = active_merge != null
            ? cell_rect (active_merge.r0, active_merge.c0, active_merge.r1, active_merge.c1)
            : cell_rect (state.row, state.col, state.row, state.col);
        var active_here = !scrolls_under (state.row, state.col);
        foreach (var range in state.ranges) {
            // Whole rows and columns reach far past the screen; limit the rectangle to it, and to
            // this pane's rows and columns.
            var r0 = int.max (range.r0, pane.r0);
            var c0 = int.max (range.c0, pane.c0);
            var r1 = int.min (int.min (range.r1, pane.r1), row_at (get_height ()) + 1);
            var c1 = int.min (int.min (range.c1, pane.c1), column_at (get_width ()) + 1);
            if (r1 < r0 || c1 < c0) {
                continue;
            }
            var r = cell_rect (r0, c0, r1, c1);
            if (range.r0 != range.r1 || range.c0 != range.c1) {
                // Washed around the active cell, which stays clear.
                var below = active.origin.y + active.size.height;
                var beside = active.origin.x + active.size.width;
                fill (snapshot, wash, r.origin.x, r.origin.y, r.size.width, double.min (active.origin.y - r.origin.y, r.size.height));
                fill (snapshot, wash, r.origin.x, double.max (below, r.origin.y), r.size.width, r.origin.y + r.size.height - double.max (below, r.origin.y));
                var top = double.max (active.origin.y, r.origin.y);
                var bottom = double.min (below, r.origin.y + r.size.height);
                fill (snapshot, wash, r.origin.x, top, active.origin.x - r.origin.x, bottom - top);
                fill (snapshot, wash, beside, top, r.origin.x + r.size.width - beside, bottom - top);
                outline (snapshot, color, r, 1);
            }
        }
        if (active_here) {
            outline (snapshot, color, active, 2);
        }
        double hx, hy;
        var handle = fill_handle (out hx, out hy);
        if (handle && !editing && !scrolls_under (state.ranges[0].r1, state.ranges[0].c1)) {
            fill (snapshot, rgba (null, "#ffffff"), hx - 4, hy - 4, 8, 8);
            fill (snapshot, color, hx - 3, hy - 3, 6, 6);
        }
        if (copied_sheet == state.sheet && copied_generation == state.generation && get_clipboard ().is_local ()) {
            var builder = new Gsk.PathBuilder ();
            var r1 = int.min (copied.r1, row_at (get_height ()) + 1);
            var c1 = int.min (copied.c1, column_at (get_width ()) + 1);
            var r = cell_rect (copied.r0, copied.c0, int.max (r1, copied.r0), int.max (c1, copied.c0));
            if (scrolls_under (copied.r0, copied.c0)) {
                return;
            }
            builder.add_rect (Graphene.Rect ().init (r.origin.x, r.origin.y, r.size.width - 1, r.size.height - 1));
            var stroke = new Gsk.Stroke (2);
            stroke.set_dash ({ 5, 3 });
            var path = builder.to_path ();
            // White under the dashes, so they show over the selection outline too.
            snapshot.append_stroke (path, new Gsk.Stroke (2), rgba (null, "#ffffff"));
            snapshot.append_stroke (path, stroke, color);
        }
        if (filling) {
            var t = fill_target ();
            outline (snapshot, color, cell_rect (t.r0, t.c0, t.r1, t.c1), 1);
        }
    }

    private void draw_headers (Gtk.Snapshot snapshot, int first_row, int first_col) {
        var width = get_width ();
        var height = get_height ();
        var hw = header_width ();
        var hh = header_height ();
        var rg = row_gutter ();
        var cg = column_gutter ();
        var text = get_color ();
        var back = text;
        back.alpha = 0.06f;
        var line = text;
        line.alpha = 0.18f;
        var marked = accent ();
        marked.alpha = 0.28f;
        var hovered = text;
        hovered.alpha = 0.10f;
        fill (snapshot, back, 0, 0, width, hh);
        fill (snapshot, back, 0, hh, hw, height - hh);

        var layout = create_pango_layout ("");
        var font = get_pango_context ().get_font_description ().copy ();
        font.set_absolute_size (11 * zoom_factor * Pango.SCALE);
        layout.set_font_description (font);

        snapshot.push_clip (Graphene.Rect ().init ((float) hw, 0, (float) (width - hw), (float) hh));
        for (int pass = 0; pass < 2; pass++) {
            var c = pass == 0 ? first_col : 0;
            var end = pass == 0 ? columns.count : state.freeze_cols;
            // A scrolled heading passes under the frozen ones.
            var from = pass == 0 ? double.min (split_x (), width) : hw;
            snapshot.push_clip (Graphene.Rect ().init ((float) from, 0, (float) (width - from), (float) hh));
            for (; c < end && column_x (c) < width; c++) {
                var w = columns.size (c) * zoom_factor;
                var x = column_x (c);
                if (w <= 0 || (pass == 0 && x + w <= split_x ())) {
                    continue;
                }
                if (c == hover_col) {
                    fill (snapshot, hovered, x, cg, w, hh - cg);
                }
                header_cell (snapshot, layout, Refs.column_name (c), x, cg, w, hh - cg, text, line, marked,
                             is_selected (c, false));
                // A double line where columns are hidden.
                if (c + 1 < columns.count && columns.size (c + 1) <= 0) {
                    fill (snapshot, accent (), x + w - 3, 0, 1, hh);
                    fill (snapshot, accent (), x + w, 0, 1, hh);
                }
            }
            snapshot.pop ();
        }
        snapshot.pop ();
        snapshot.push_clip (Graphene.Rect ().init (0, (float) hh, (float) hw, (float) (height - hh)));
        for (int pass = 0; pass < 2; pass++) {
            var r = pass == 0 ? first_row : 0;
            var end = pass == 0 ? rows.count : state.freeze_rows;
            var from = pass == 0 ? double.min (split_y (), height) : hh;
            snapshot.push_clip (Graphene.Rect ().init (0, (float) from, (float) hw, (float) (height - from)));
            for (; r < end && row_y (r) < height; r++) {
                var h = rows.size (r) * zoom_factor;
                var y = row_y (r);
                if (h <= 0 || (pass == 0 && y + h <= split_y ())) {
                    continue;
                }
                if (r == hover_row) {
                    fill (snapshot, hovered, rg, y, hw - rg, h);
                }
                header_cell (snapshot, layout, (r + 1).to_string (), rg, y, hw - rg, h, text, line, marked,
                             is_selected (r, true));
                if (r + 1 < rows.count && rows.size (r + 1) <= 0) {
                    fill (snapshot, accent (), rg, y + h - 3, hw - rg, 1);
                    fill (snapshot, accent (), rg, y + h, hw - rg, 1);
                }
            }
            snapshot.pop ();
        }
        snapshot.pop ();
        fill (snapshot, line, 0, hh - 1, width, 1);
        fill (snapshot, line, hw - 1, 0, 1, height);
        draw_outline (snapshot, layout, true);
        draw_outline (snapshot, layout, false);

        if (resize_col >= 0) {
            fill (snapshot, accent (), column_x (resize_col) + resize_size * zoom_factor - 1, 0, 1, height);
        }
        if (resize_row >= 0) {
            fill (snapshot, accent (), 0, row_y (resize_row) + resize_size * zoom_factor - 1, width, 1);
        }
    }

    private bool is_selected (int line, bool is_row) {
        foreach (var r in state.ranges) {
            if (is_row ? (line >= r.r0 && line <= r.r1) : (line >= r.c0 && line <= r.c1)) {
                return true;
            }
        }
        return false;
    }

    // Where a group's +/- button is: in the gutter of its level, beside its summary line.
    private bool outline_button (Axis.Group group, bool is_row, out double x, out double y) {
        x = y = 0;
        var axis = is_row ? rows : columns;
        if (group.summary < 0 || group.summary >= axis.count || axis.size (group.summary) <= 0) {
            return false;
        }
        var across = (group.level - 0.5) * OUTLINE_STEP * zoom_factor;
        var along = (is_row ? row_y (group.summary) : column_x (group.summary))
                    + axis.size (group.summary) * zoom_factor / 2;
        var frozen = group.summary < (is_row ? state.freeze_rows : state.freeze_cols);
        var from = frozen ? (is_row ? header_height () : header_width ()) : (is_row ? split_y () : split_x ());
        x = is_row ? across : along;
        y = is_row ? along : across;
        return along >= from && along < (is_row ? get_height () : get_width ());
    }

    // The centre of the button that shows the outline down to `level`.
    private void level_button (int level, bool is_row, out double x, out double y) {
        var across = (level - 0.5) * OUTLINE_STEP * zoom_factor;
        var along = is_row ? (column_gutter () + header_height ()) / 2 : (row_gutter () + header_width ()) / 2;
        x = is_row ? across : along;
        y = is_row ? along : across;
    }

    private void draw_outline (Gtk.Snapshot snapshot, Pango.Layout layout, bool is_row) {
        var axis = is_row ? rows : columns;
        if (axis.levels == 0) {
            return;
        }
        var text = get_color ();
        var mark = text;
        mark.alpha = 0.6f;
        for (int level = 1; level <= axis.levels + 1; level++) {
            double x, y;
            level_button (level, is_row, out x, out y);
            boxed (snapshot, layout, level.to_string (), x, y, text, mark);
        }
        double gutter = is_row ? row_gutter () : column_gutter ();
        double start = is_row ? header_height () : header_width ();
        double end = is_row ? get_height () : get_width ();
        snapshot.push_clip (is_row
            ? Graphene.Rect ().init (0, (float) start, (float) gutter, (float) double.max (end - start, 0))
            : Graphene.Rect ().init ((float) start, 0, (float) double.max (end - start, 0), (float) gutter));
        foreach (var group in axis.groups ()) {
            // The bracket beside the detail lines, unless they are folded away.
            var from = is_row ? row_y (group.first) : column_x (group.first);
            var to = (is_row ? row_y (group.last) : column_x (group.last)) + axis.size (group.last) * zoom_factor;
            var frozen = group.first < (is_row ? state.freeze_rows : state.freeze_cols);
            if (!frozen) {
                from = double.max (from, is_row ? split_y () : split_x ());
            }
            var across = (group.level - 0.5) * OUTLINE_STEP * zoom_factor;
            if (!group.collapsed && to > from) {
                var tick = 4 * zoom_factor;
                var cap = axis.summary_after ? from : to - 1;
                fill (snapshot, mark, is_row ? across : from, is_row ? from : across,
                      is_row ? 1 : to - from, is_row ? to - from : 1);
                fill (snapshot, mark, is_row ? across : cap, is_row ? cap : across,
                      is_row ? tick : 1, is_row ? 1 : tick);
            }
            double x, y;
            if (outline_button (group, is_row, out x, out y)) {
                boxed (snapshot, layout, group.collapsed ? "+" : "−", x, y, text, mark);
            }
        }
        snapshot.pop ();
    }

    private void boxed (Gtk.Snapshot snapshot, Pango.Layout layout, string label, double x, double y, Gdk.RGBA text,
                        Gdk.RGBA border) {
        var half = Math.round (5.5 * zoom_factor);
        var left = Math.round (x - half);
        var top = Math.round (y - half);
        fill (snapshot, rgba (null, "#ffffff"), left, top, 2 * half, 2 * half);
        outline (snapshot, border, Graphene.Rect ().init ((float) left, (float) top, (float) (2 * half),
                                                          (float) (2 * half)), 1);
        layout.set_text (label, -1);
        int tw, th;
        layout.get_pixel_size (out tw, out th);
        snapshot.save ();
        snapshot.translate (Graphene.Point ().init ((float) Math.round (x - tw / 2.0), (float) Math.round (y - th / 2.0)));
        snapshot.append_layout (layout, rgba (null, "#000000"));
        snapshot.restore ();
    }

    // A click in the outline gutters: a level number, or a group's +/- button.
    private void outline_press (double x, double y) {
        if (editing) {
            return;
        }
        grab_focus ();
        var reach = OUTLINE_STEP * zoom_factor / 2;
        foreach (var is_row in new bool[] { true, false }) {
            var axis = is_row ? rows : columns;
            if (axis.levels == 0) {
                continue;
            }
            var key = is_row ? "rows" : "cols";
            double bx, by;
            for (int level = 1; level <= axis.levels + 1; level++) {
                level_button (level, is_row, out bx, out by);
                if ((x - bx).abs () <= reach && (y - by).abs () <= reach) {
                    run.begin ("data.showLevels", "{\"%s\":%d}".printf (key, level));
                    return;
                }
            }
            foreach (var group in axis.groups ()) {
                if (outline_button (group, is_row, out bx, out by)
                    && (x - bx).abs () <= reach && (y - by).abs () <= reach) {
                    var lines = is_row ? "%d:%d".printf (group.first + 1, group.last + 1)
                        : "%s:%s".printf (Refs.column_name (group.first), Refs.column_name (group.last));
                    run.begin (group.collapsed ? "data.showDetail" : "data.hideDetail",
                               "{\"%s\":\"%s\",\"level\":%d}".printf (key, lines, group.level));
                    return;
                }
            }
        }
    }

    private static void header_cell (Gtk.Snapshot snapshot, Pango.Layout layout, string label, double x, double y,
                                     double w, double h, Gdk.RGBA text, Gdk.RGBA line, Gdk.RGBA marked, bool selected) {
        if (selected) {
            fill (snapshot, marked, x, y, w, h);
        }
        fill (snapshot, line, x + w - 1, y, 1, h);
        fill (snapshot, line, x, y + h - 1, w, 1);
        layout.set_text (label, -1);
        int tw, th;
        layout.get_pixel_size (out tw, out th);
        snapshot.save ();
        snapshot.translate (Graphene.Point ().init ((float) Math.round (x + (w - tw) / 2), (float) Math.round (y + (h - th) / 2)));
        snapshot.append_layout (layout, text);
        snapshot.restore ();
    }
}
