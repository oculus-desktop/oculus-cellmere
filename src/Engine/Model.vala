/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Plain objects parsed from the engine's JSON, on the worker thread.
namespace Cellmere.Engine {
    public struct Range {
        public int r0;
        public int c0;
        public int r1;
        public int c1;

        public bool contains (int row, int col) {
            return row >= r0 && row <= r1 && col >= c0 && col <= c1;
        }
    }

    private Range range_of (Json.Array a) {
        return Range () {
            r0 = (int) a.get_int_element (0), c0 = (int) a.get_int_element (1),
            r1 = (int) a.get_int_element (2), c1 = (int) a.get_int_element (3)
        };
    }

    private string? opt_string (Json.Object o, string name) {
        return o.has_member (name) && !o.get_null_member (name) ? o.get_string_member (name) : null;
    }

    public class Tab : Object {
        public string name { get; set; }
        public bool shown { get; set; }
        public string? color { get; set; }
    }

    /** What the window chrome shows. */
    public class WorkbookState : Object {
        public bool is_open = false;
        public bool dirty = false;
        public bool read_only = false;
        public bool has_macros = false;
        public bool macros_enabled = false;
        public bool macro_running = false;
        public bool can_undo = false;
        public bool can_redo = false;
        public int64 generation = 0;
        public string? path = null;
        public string title = "";
        public int sheet = 0;
        public Tab[] tabs = {};
        public int row = 0;
        public int col = 0;
        public int anchor_row = 0;
        public int anchor_col = 0;
        public Range[] ranges = {};
        public string edit_text = "";
        public int zoom = 100;
        public int freeze_rows = 0;
        public int freeze_cols = 0;
        public string font = "";
        public double font_size = 11;
        public bool bold = false;
        public bool italic = false;
        public bool underline = false;
        public bool wrap = false;
        public string align = "general";
        public string number_format = "General";

        public WorkbookState (Json.Node? node) {
            if (node == null) {
                return;
            }
            var o = node.get_object ();
            is_open = o.get_boolean_member_with_default ("open", false);
            if (!is_open) {
                return;
            }
            generation = o.get_int_member ("generation");
            dirty = o.get_boolean_member ("dirty");
            read_only = o.get_boolean_member ("readOnly");
            has_macros = o.get_boolean_member ("macros");
            macros_enabled = o.get_boolean_member ("macrosEnabled");
            macro_running = o.get_boolean_member ("macroRunning");
            can_undo = !o.get_null_member ("undo");
            can_redo = !o.get_null_member ("redo");
            path = opt_string (o, "path");
            title = opt_string (o, "title") ?? "";
            sheet = (int) o.get_int_member ("sheet");
            Tab[] found = {};
            o.get_array_member ("sheets").foreach_element ((a, i, element) => {
                var s = element.get_object ();
                found += new Tab () {
                    name = s.get_string_member ("name"),
                    shown = s.get_boolean_member ("visible"),
                    color = opt_string (s, "color")
                };
            });
            tabs = found;
            var active = o.get_array_member ("active");
            row = (int) active.get_int_element (0);
            col = (int) active.get_int_element (1);
            var anchor = o.get_array_member ("anchor");
            anchor_row = (int) anchor.get_int_element (0);
            anchor_col = (int) anchor.get_int_element (1);
            Range[] selected = {};
            o.get_array_member ("ranges").foreach_element ((a, i, element) => {
                selected += range_of (element.get_array ());
            });
            ranges = selected;
            edit_text = o.get_string_member ("editText");
            zoom = (int) o.get_int_member ("zoom");
            if (!o.get_null_member ("freeze")) {
                var f = o.get_array_member ("freeze");
                freeze_rows = (int) f.get_int_element (0);
                freeze_cols = (int) f.get_int_element (1);
            }
            var style = o.get_object_member ("style");
            font = style.get_string_member ("font");
            font_size = style.get_double_member ("size");
            bold = style.get_boolean_member ("bold");
            italic = style.get_boolean_member ("italic");
            underline = style.get_boolean_member ("underline");
            wrap = style.get_boolean_member ("wrap");
            align = style.get_string_member ("align");
            number_format = style.get_string_member ("numberFormat");
        }
    }

    public class CellStyle : Object {
        public string font = "";
        public double size = 11;
        public bool bold;
        public bool italic;
        public bool underline;
        public bool strike;
        public string? color;
        public string? fill;
        /** Left, top, right, bottom: line style, or null. */
        public string?[] border_style = new string?[4];
        public string?[] border_color = new string?[4];
        public string h = "general";
        public string v = "bottom";
        public bool wrap;
        public bool shrink;
        public int indent;

        public CellStyle (Json.Object o) {
            font = o.get_string_member ("font");
            size = o.get_double_member ("size");
            bold = o.get_boolean_member ("bold");
            italic = o.get_boolean_member ("italic");
            underline = o.get_boolean_member ("underline");
            strike = o.get_boolean_member ("strike");
            color = opt_string (o, "color");
            fill = opt_string (o, "fill");
            var borders = o.get_array_member ("borders");
            for (int i = 0; i < 4; i++) {
                var side = borders.get_element (i);
                if (side.get_node_type () != Json.NodeType.ARRAY) {
                    continue;
                }
                var pair = side.get_array ();
                border_style[i] = pair.get_string_element (0);
                border_color[i] = pair.get_null_element (1) ? null : pair.get_string_element (1);
            }
            h = o.get_string_member ("h");
            v = o.get_string_member ("v");
            wrap = o.get_boolean_member ("wrap");
            shrink = o.get_boolean_member ("shrink");
            indent = (int) o.get_int_member ("indent");
        }
    }

    public class Cell : Object {
        public int row;
        public int col;
        public CellStyle style;
        public string text = "";
        public bool numeric;
        public bool centred;
        public string? color;
        public double bar = -1;
        public string? bar_color;
        public int icon = -1;
        public int icons = 0;
        public bool comment;
        /** The comment and its replies, to show over the cell. */
        public string note = "";
        public bool link;
        /** A header cell with a filter button, and whether its column is filtering. */
        public bool has_filter;
        public bool filtered;
        /** Parts of the text with their own font: `[startByte, length, {overrides}]`. */
        public Json.Array? runs;
        /** The number behind a General cell with decimals, which is rounded to fit its column. */
        public double? exact;
    }

    /** An object placed on the sheet: anchored to a cell, with an offset and a size in points. */
    public class Placed : Object {
        public uint32 id;
        public int row;
        public int col;
        public double dx;
        public double dy;
        public double width;
        public double height;
        public double rotation;
    }

    public class Chart : Placed {
    }

    public class Picture : Placed {
    }

    /** A shape that runs a macro when clicked. */
    public class Button : Object {
        public uint32 id;
        public int row;
        public int col;
        public double dx;
        public double dy;
        public double width;
        public double height;
        public string text = "";
    }

    /** Decorative text (WordArt), drawn from the shape's text properties. */
    public class WordArt : Placed {
        public string text = "";
        public double size = 36;
        public bool bold;
        public bool italic;
        public string? font;
        public string? fill;
        public string? outline;
        public double outline_width;
        public string? shadow;
        public string align = "center";
    }

    public class Sparkline : Object {
        public int row;
        public int col;
        public Json.Array primitives;
    }

    /** The cells the grid asked for. */
    public class Viewport : Object {
        public int64 generation;
        public int sheet;
        public bool gridlines = true;
        public HashTable<int64?, Cell> cells = new HashTable<int64?, Cell> (int64_hash, int64_equal);
        public Range[] merges = {};
        public Chart[] charts = {};
        public Picture[] pictures = {};
        public Button[] buttons = {};
        public WordArt[] word_art = {};
        public Sparkline[] sparklines = {};

        public static int64 key (int row, int col) {
            return ((int64) row << 14) | col;
        }

        public Viewport (Json.Object o) {
            generation = o.get_int_member ("generation");
            sheet = (int) o.get_int_member ("sheet");
            gridlines = o.get_boolean_member ("gridlines");
            CellStyle[] styles = {};
            o.get_array_member ("styles").foreach_element ((a, i, element) => {
                styles += new CellStyle (element.get_object ());
            });
            o.get_array_member ("cells").foreach_element ((a, i, element) => {
                var c = element.get_object ();
                var cell = new Cell ();
                cell.row = (int) c.get_int_member ("r");
                cell.col = (int) c.get_int_member ("c");
                cell.style = styles[c.get_int_member ("s")];
                cell.text = opt_string (c, "t") ?? "";
                cell.numeric = c.has_member ("n");
                cell.centred = c.has_member ("m");
                cell.color = opt_string (c, "color");
                if (c.has_member ("bar")) {
                    var bar = c.get_array_member ("bar");
                    cell.bar = bar.get_double_element (0);
                    cell.bar_color = bar.get_string_element (1);
                }
                if (c.has_member ("icon")) {
                    var icon = c.get_array_member ("icon");
                    cell.icon = (int) icon.get_int_element (1);
                    cell.icons = (int) icon.get_int_element (2);
                }
                cell.comment = c.has_member ("comment");
                cell.note = c.get_string_member_with_default ("note", "");
                cell.link = c.has_member ("link");
                cell.has_filter = c.has_member ("filter");
                cell.filtered = c.get_boolean_member_with_default ("filter", false);
                if (c.has_member ("x")) {
                    cell.exact = c.get_double_member ("x");
                }
                if (c.has_member ("runs")) {
                    cell.runs = c.get_array_member ("runs");
                }
                cells.insert (key (cell.row, cell.col), cell);
            });
            Range[] merged = {};
            o.get_array_member ("merges").foreach_element ((a, i, element) => {
                merged += range_of (element.get_array ());
            });
            merges = merged;
            Chart[] found = {};
            o.get_array_member ("charts").foreach_element ((a, i, element) => {
                var c = element.get_object ();
                found += new Chart () {
                    id = (uint32) c.get_int_member ("id"),
                    row = (int) c.get_int_member ("r"),
                    col = (int) c.get_int_member ("c"),
                    dx = c.get_double_member ("dx"),
                    dy = c.get_double_member ("dy"),
                    width = c.get_double_member ("w"),
                    height = c.get_double_member ("h")
                };
            });
            charts = found;
            Picture[] shown = {};
            o.get_array_member ("pictures").foreach_element ((a, i, element) => {
                var c = element.get_object ();
                shown += new Picture () {
                    id = (uint32) c.get_int_member ("id"),
                    row = (int) c.get_int_member ("r"),
                    col = (int) c.get_int_member ("c"),
                    dx = c.get_double_member ("dx"),
                    dy = c.get_double_member ("dy"),
                    width = c.get_double_member ("w"),
                    height = c.get_double_member ("h")
                };
            });
            pictures = shown;
            Button[] pressable = {};
            o.get_array_member ("buttons").foreach_element ((a, i, element) => {
                var c = element.get_object ();
                pressable += new Button () {
                    id = (uint32) c.get_int_member ("id"),
                    row = (int) c.get_int_member ("r"),
                    col = (int) c.get_int_member ("c"),
                    dx = c.get_double_member ("dx"),
                    dy = c.get_double_member ("dy"),
                    width = c.get_double_member ("w"),
                    height = c.get_double_member ("h"),
                    text = opt_string (c, "text") ?? ""
                };
            });
            buttons = pressable;
            WordArt[] decorative = {};
            if (o.has_member ("wordArt")) {
                o.get_array_member ("wordArt").foreach_element ((a, i, element) => {
                    var c = element.get_object ();
                    var edge = c.has_member ("outline") && !c.get_null_member ("outline") ? c.get_object_member ("outline") : null;
                    decorative += new WordArt () {
                        id = (uint32) c.get_int_member ("id"),
                        row = (int) c.get_int_member ("r"),
                        col = (int) c.get_int_member ("c"),
                        dx = c.get_double_member ("dx"),
                        dy = c.get_double_member ("dy"),
                        width = c.get_double_member ("w"),
                        height = c.get_double_member ("h"),
                        text = opt_string (c, "text") ?? "",
                        size = c.get_double_member ("size"),
                        bold = c.get_boolean_member ("bold"),
                        italic = c.get_boolean_member ("italic"),
                        font = opt_string (c, "font"),
                        fill = opt_string (c, "fill"),
                        outline = edge != null ? opt_string (edge, "color") : null,
                        outline_width = edge != null ? edge.get_double_member ("width") : 0,
                        shadow = opt_string (c, "shadow"),
                        align = opt_string (c, "align") ?? "center",
                        rotation = c.get_double_member ("rotation")
                    };
                });
            }
            word_art = decorative;
            Sparkline[] sparks = {};
            o.get_array_member ("sparklines").foreach_element ((a, i, element) => {
                var c = element.get_object ();
                sparks += new Sparkline () {
                    row = (int) c.get_int_member ("r"),
                    col = (int) c.get_int_member ("c"),
                    primitives = c.get_array_member ("primitives")
                };
            });
            sparklines = sparks;
        }

        public unowned Cell? cell (int row, int col) {
            return cells.lookup (key (row, col));
        }
    }
}
