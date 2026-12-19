/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

void test_axis () {
    var a = new Cellmere.Axis (1048576, 20);
    assert (a.start (10) == 200);
    assert (a.at (200) == 10);
    a.add (2, 50);
    a.add (4, 0);
    assert (a.size (2) == 50);
    assert (a.start (3) == 90);
    assert (a.start (5) == 110);
    assert (a.start (1000000) == 1000000 * 20 + 10);
    // A hidden line is never hit.
    assert (a.at (110) == 5);
    assert (a.first_shown (4, 1) == 5);
    assert (a.first_shown (4, -1) == 3);
    assert (a.at (-5) == 0);
}

void test_outline_groups () {
    var a = new Cellmere.Axis (100, 20);
    // Two subtotalled groups inside the grand total's group, as Data > Subtotal makes them.
    int[] levels = { 2, 2, 1, 2, 1 };
    for (int i = 0; i < levels.length; i++) {
        a.add_outline (i + 1, levels[i], false);
    }
    a.add_outline (6, 0, true);
    var g = a.groups ();
    assert (a.levels == 2 && g.length == 3);
    assert (g[0].first == 1 && g[0].last == 5 && g[0].summary == 6 && g[0].collapsed);
    assert (g[1].first == 1 && g[1].last == 2 && g[1].summary == 3 && !g[1].collapsed);
    assert (g[2].first == 4 && g[2].last == 4 && g[2].summary == 5);
}

void test_references () {
    assert (Cellmere.Refs.column_name (0) == "A");
    assert (Cellmere.Refs.column_name (26) == "AA");
    assert (Cellmere.Refs.column_name (16383) == "XFD");
    assert (Cellmere.Refs.range (4, 2, 0, 0) == "A1:C5");
    assert (Cellmere.Refs.range (1, 1, 1, 1) == "B2");
    assert (Cellmere.Refs.quoted_sheet ("Data_1") == "Data_1");
    assert (Cellmere.Refs.quoted_sheet ("Bob's sheet") == "'Bob''s sheet'");
}

void test_pointing () {
    assert (Cellmere.Refs.can_point ("=", 1));
    assert (Cellmere.Refs.can_point ("=SUM(", 5));
    assert (Cellmere.Refs.can_point ("=A1+ ", 5));
    assert (!Cellmere.Refs.can_point ("=A1", 3));
    assert (!Cellmere.Refs.can_point ("plain +", 7));
    assert (!Cellmere.Refs.can_point ("=\"a+", 4));
}

void test_function_prefix () {
    assert (Cellmere.Refs.function_prefix ("=SU", 3) == "SU");
    assert (Cellmere.Refs.function_prefix ("=1+av", 5) == "av");
    assert (Cellmere.Refs.function_prefix ("=IF(A1>0,su", 11) == "su");
    assert (Cellmere.Refs.function_prefix ("=A1", 3) == "");
    assert (Cellmere.Refs.function_prefix ("SUM", 3) == "");
    assert (Cellmere.Refs.function_prefix ("=\"SU", 4) == "");
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/geometry/axis", test_axis);
    Test.add_func ("/geometry/outline-groups", test_outline_groups);
    Test.add_func ("/geometry/references", test_references);
    Test.add_func ("/geometry/pointing", test_pointing);
    Test.add_func ("/geometry/function-prefix", test_function_prefix);
    return Test.run ();
}
