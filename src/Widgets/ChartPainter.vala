/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Turns the engine's chart drawing instructions (points with the origin at the top left) into a GSK render
// node. The node is built once per chart revision and kept (OculusCraft.NodeCache); each frame the sheet only
// appends it under a translate and scale, so zooming and scrolling never rebuild or re-rasterise it, and the
// fills, strokes and glyphs are drawn by the GPU renderer.
namespace Cellmere.ChartPainter {
    private Gdk.RGBA colour (Json.Array c) {
        return Gdk.RGBA () {
            red = (float) (c.get_int_element (0) / 255.0),
            green = (float) (c.get_int_element (1) / 255.0),
            blue = (float) (c.get_int_element (2) / 255.0),
            alpha = (float) (c.get_int_element (3) / 255.0)
        };
    }

    private double num (Json.Object o, string name) {
        return o.get_double_member (name);
    }

    // Fills and strokes a path, as the instruction asks.
    private void paint (Gtk.Snapshot snapshot, Gsk.Path path, Json.Object o) {
        if (o.has_member ("fill") && !o.get_null_member ("fill")) {
            OculusCraft.Paths.fill (snapshot, path, colour (o.get_array_member ("fill")));
        }
        if (o.has_member ("stroke") && !o.get_null_member ("stroke")) {
            var stroke = o.get_array_member ("stroke");
            OculusCraft.Paths.stroke (snapshot, path, colour (stroke.get_array_element (0)), stroke.get_double_element (1));
        }
    }

    private double[] points (Json.Array pts) {
        var xy = new double[pts.get_length () * 2];
        for (uint i = 0; i < pts.get_length (); i++) {
            var p = pts.get_array_element (i);
            xy[i * 2] = p.get_double_element (0);
            xy[i * 2 + 1] = p.get_double_element (1);
        }
        return xy;
    }

    private void text (Gtk.Snapshot snapshot, Pango.Context context, Json.Object o) {
        var layout = new Pango.Layout (context);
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
        snapshot.save ();
        snapshot.translate (Graphene.Point ().init ((float) num (o, "x"), (float) num (o, "y")));
        snapshot.rotate ((float) (num (o, "rotation") * 180.0 / Math.PI));
        snapshot.translate (Graphene.Point ().init (
            align == "Left" ? 0 : align == "Center" ? -w / 2.0f : -w,
            valign == "Top" ? 0 : valign == "Middle" ? -h / 2.0f : -h));
        snapshot.append_layout (layout, colour (o.get_array_member ("color")));
        snapshot.restore ();
    }

    /** Builds the render node for `primitives`, in chart units (points at 100%). Null if there is nothing to draw. */
    public Gsk.RenderNode? build (Pango.Context context, Json.Array primitives) {
        var snapshot = new Gtk.Snapshot ();
        primitives.foreach_element ((array, index, element) => {
            var wrapper = element.get_object ();
            var kind = wrapper.get_members ().data;
            var o = wrapper.get_object_member (kind);
            switch (kind) {
                case "Rect":
                    paint (snapshot, OculusCraft.Paths.rectangle (num (o, "x"), num (o, "y"), num (o, "w"), num (o, "h")), o);
                    break;
                case "Line":
                    OculusCraft.Paths.stroke (snapshot, OculusCraft.Paths.polyline (points (o.get_array_member ("pts"))),
                                              colour (o.get_array_member ("color")), num (o, "width"),
                                              o.get_boolean_member ("dash"));
                    break;
                case "Polygon":
                    paint (snapshot, OculusCraft.Paths.polyline (points (o.get_array_member ("pts")), true), o);
                    break;
                case "Wedge":
                    // Angles run clockwise from 12 o'clock.
                    paint (snapshot, OculusCraft.Paths.wedge (num (o, "cx"), num (o, "cy"), num (o, "r_outer"),
                                                              num (o, "r_inner"), num (o, "a0"), num (o, "a1")), o);
                    break;
                case "Circle":
                    paint (snapshot, OculusCraft.Paths.circle (num (o, "cx"), num (o, "cy"), num (o, "r")), o);
                    break;
                case "Text":
                    text (snapshot, context, o);
                    break;
                default:
                    debug ("Unknown chart primitive %s", kind);
                    break;
            }
        });
        return snapshot.free_to_node ();
    }
}
