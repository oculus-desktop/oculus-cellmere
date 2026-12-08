/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Draws a chart from the engine's drawing instructions (points with the origin at the top left).
namespace Cellmere.ChartPainter {
    private void source (Cairo.Context cr, Json.Array c) {
        cr.set_source_rgba (c.get_int_element (0) / 255.0, c.get_int_element (1) / 255.0,
                            c.get_int_element (2) / 255.0, c.get_int_element (3) / 255.0);
    }

    private double num (Json.Object o, string name) {
        return o.get_double_member (name);
    }

    // Fills and strokes the current path, as the instruction asks.
    private void paint (Cairo.Context cr, Json.Object o) {
        if (o.has_member ("fill") && !o.get_null_member ("fill")) {
            source (cr, o.get_array_member ("fill"));
            cr.fill_preserve ();
        }
        if (o.has_member ("stroke") && !o.get_null_member ("stroke")) {
            var stroke = o.get_array_member ("stroke");
            source (cr, stroke.get_array_element (0));
            cr.set_line_width (stroke.get_double_element (1));
            cr.stroke_preserve ();
        }
        cr.new_path ();
    }

    private void points (Cairo.Context cr, Json.Array pts) {
        for (uint i = 0; i < pts.get_length (); i++) {
            var p = pts.get_array_element (i);
            if (i == 0) {
                cr.move_to (p.get_double_element (0), p.get_double_element (1));
            } else {
                cr.line_to (p.get_double_element (0), p.get_double_element (1));
            }
        }
    }

    private void text (Cairo.Context cr, Json.Object o) {
        var layout = Pango.cairo_create_layout (cr);
        var font = new Pango.FontDescription ();
        font.set_family ("Inter, sans-serif");
        font.set_absolute_size (num (o, "size") * Pango.SCALE);
        font.set_weight (o.get_boolean_member ("bold") ? Pango.Weight.BOLD : Pango.Weight.NORMAL);
        layout.set_font_description (font);
        layout.set_text (o.get_string_member ("text"), -1);
        int w, h;
        layout.get_pixel_size (out w, out h);
        var align = o.get_string_member ("align");
        var valign = o.get_string_member ("valign");
        cr.save ();
        cr.translate (num (o, "x"), num (o, "y"));
        cr.rotate (num (o, "rotation"));
        cr.move_to (align == "Left" ? 0 : align == "Center" ? -w / 2.0 : -w,
                    valign == "Top" ? 0 : valign == "Middle" ? -h / 2.0 : -h);
        source (cr, o.get_array_member ("color"));
        Pango.cairo_show_layout (cr, layout);
        cr.restore ();
        cr.new_path ();
    }

    public void draw (Cairo.Context cr, Json.Array primitives) {
        primitives.foreach_element ((array, index, element) => {
            var wrapper = element.get_object ();
            var kind = wrapper.get_members ().data;
            var o = wrapper.get_object_member (kind);
            switch (kind) {
                case "Rect":
                    cr.rectangle (num (o, "x"), num (o, "y"), num (o, "w"), num (o, "h"));
                    paint (cr, o);
                    break;
                case "Line":
                    points (cr, o.get_array_member ("pts"));
                    source (cr, o.get_array_member ("color"));
                    cr.set_line_width (num (o, "width"));
                    if (o.get_boolean_member ("dash")) {
                        cr.set_dash ({ 4, 3 }, 0);
                    }
                    cr.stroke ();
                    cr.set_dash (null, 0);
                    break;
                case "Polygon":
                    points (cr, o.get_array_member ("pts"));
                    cr.close_path ();
                    paint (cr, o);
                    break;
                case "Wedge":
                    // Angles run clockwise from 12 o'clock.
                    var a0 = num (o, "a0") - Math.PI / 2;
                    var a1 = num (o, "a1") - Math.PI / 2;
                    var inner = num (o, "r_inner");
                    cr.arc (num (o, "cx"), num (o, "cy"), num (o, "r_outer"), a0, a1);
                    if (inner > 0) {
                        cr.arc_negative (num (o, "cx"), num (o, "cy"), inner, a1, a0);
                    } else {
                        cr.line_to (num (o, "cx"), num (o, "cy"));
                    }
                    cr.close_path ();
                    paint (cr, o);
                    break;
                case "Circle":
                    cr.arc (num (o, "cx"), num (o, "cy"), num (o, "r"), 0, 2 * Math.PI);
                    paint (cr, o);
                    break;
                case "Text":
                    text (cr, o);
                    break;
                default:
                    debug ("Unknown chart primitive %s", kind);
                    break;
            }
        });
    }
}
