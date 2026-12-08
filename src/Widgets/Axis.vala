/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Where rows or columns are. Only lines that differ from the default size are stored, so a sheet
// of a million rows costs nothing; lookups are binary searches. Follows GridCraft's LineIndex.
// Pure arithmetic, unit tested without a display.
public class Cellmere.Axis : Object {
    public int count { get; private set; }
    public double default_size { get; private set; }
    /** Last line with content, or -1. */
    public int used { get; set; default = -1; }

    private int[] index = {};
    private double[] starts = {};
    private double[] sizes = {};

    /** `lines` must be added in increasing order. */
    public Axis (int count, double default_size) {
        this.count = count;
        this.default_size = double.max (default_size, 1);
    }

    public void add (int line, double size) {
        var at = start (line);
        index += line;
        starts += at;
        sizes += double.max (size, 0);
    }

    // The last stored entry at or before `line`, or -1.
    private int entry_before (int line) {
        int low = 0, high = index.length - 1, found = -1;
        while (low <= high) {
            var mid = (low + high) / 2;
            if (index[mid] <= line) {
                found = mid;
                low = mid + 1;
            } else {
                high = mid - 1;
            }
        }
        return found;
    }

    public double size (int line) {
        var e = entry_before (line);
        return e >= 0 && index[e] == line ? sizes[e] : default_size;
    }

    /** Position of the leading edge of `line`. */
    public double start (int line) {
        var e = entry_before (line);
        if (e < 0) {
            return line * default_size;
        }
        if (index[e] == line) {
            return starts[e];
        }
        return starts[e] + sizes[e] + (line - index[e] - 1) * default_size;
    }

    /** The shown line containing `position`. */
    public int at (double position) {
        if (position <= 0) {
            return first_shown (0, 1);
        }
        int low = 0, high = count - 1, found = 0;
        while (low <= high) {
            var mid = low + (high - low) / 2;
            if (start (mid) <= position) {
                found = mid;
                low = mid + 1;
            } else {
                high = mid - 1;
            }
        }
        return found;
    }

    /** `line`, or the next shown one in direction `step`. */
    public int first_shown (int line, int step) {
        var i = line;
        while (i >= 0 && i < count && size (i) <= 0) {
            i += step;
        }
        return i.clamp (0, count - 1);
    }

    public static Axis parse (Json.Object o) {
        var axis = new Axis ((int) o.get_int_member ("count"), o.get_double_member ("default"));
        o.get_array_member ("lines").foreach_element ((a, i, element) => {
            var pair = element.get_array ();
            axis.add ((int) pair.get_int_element (0), pair.get_double_element (1));
        });
        axis.used = o.get_null_member ("used") ? -1 : (int) o.get_int_member ("used");
        return axis;
    }
}
