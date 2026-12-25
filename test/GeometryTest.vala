/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

void test_axis () {
    var a = new Cellmere.Axis (1048576, 20);
    assert_cmpfloat (a.start (10), CompareOperator.EQ, 200);
    assert_cmpint (a.at (200), CompareOperator.EQ, 10);
    a.add (2, 50);
    a.add (4, 0);
    assert_cmpfloat (a.size (2), CompareOperator.EQ, 50);
    assert_cmpfloat (a.start (3), CompareOperator.EQ, 90);
    assert_cmpfloat (a.start (5), CompareOperator.EQ, 110);
    assert_cmpfloat (a.start (1000000), CompareOperator.EQ, 1000000 * 20 + 10);
    // A hidden line is never hit.
    assert_cmpint (a.at (110), CompareOperator.EQ, 5);
    assert_cmpint (a.first_shown (4, 1), CompareOperator.EQ, 5);
    assert_cmpint (a.first_shown (4, -1), CompareOperator.EQ, 3);
    assert_cmpint (a.at (-5), CompareOperator.EQ, 0);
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
    assert_cmpint (a.levels, CompareOperator.EQ, 2);
    assert_cmpint (g.length, CompareOperator.EQ, 3);
    assert_cmpint (g[0].first, CompareOperator.EQ, 1);
    assert_cmpint (g[0].last, CompareOperator.EQ, 5);
    assert_cmpint (g[0].summary, CompareOperator.EQ, 6);
    assert_true (g[0].collapsed);
    assert_cmpint (g[1].first, CompareOperator.EQ, 1);
    assert_cmpint (g[1].last, CompareOperator.EQ, 2);
    assert_cmpint (g[1].summary, CompareOperator.EQ, 3);
    assert_false (g[1].collapsed);
    assert_cmpint (g[2].first, CompareOperator.EQ, 4);
    assert_cmpint (g[2].last, CompareOperator.EQ, 4);
    assert_cmpint (g[2].summary, CompareOperator.EQ, 5);
}

void test_references () {
    assert_cmpstr (Cellmere.Refs.column_name (0), CompareOperator.EQ, "A");
    assert_cmpstr (Cellmere.Refs.column_name (26), CompareOperator.EQ, "AA");
    assert_cmpstr (Cellmere.Refs.column_name (16383), CompareOperator.EQ, "XFD");
    assert_cmpstr (Cellmere.Refs.range (4, 2, 0, 0), CompareOperator.EQ, "A1:C5");
    assert_cmpstr (Cellmere.Refs.range (1, 1, 1, 1), CompareOperator.EQ, "B2");
    assert_cmpstr (Cellmere.Refs.quoted_sheet ("Data_1"), CompareOperator.EQ, "Data_1");
    assert_cmpstr (Cellmere.Refs.quoted_sheet ("Bob's sheet"), CompareOperator.EQ, "'Bob''s sheet'");
}

void test_pointing () {
    assert_true (Cellmere.Refs.can_point ("=", 1));
    assert_true (Cellmere.Refs.can_point ("=SUM(", 5));
    assert_true (Cellmere.Refs.can_point ("=A1+ ", 5));
    assert_false (Cellmere.Refs.can_point ("=A1", 3));
    assert_false (Cellmere.Refs.can_point ("plain +", 7));
    assert_false (Cellmere.Refs.can_point ("=\"a+", 4));
}

void test_function_prefix () {
    assert_cmpstr (Cellmere.Refs.function_prefix ("=SU", 3), CompareOperator.EQ, "SU");
    assert_cmpstr (Cellmere.Refs.function_prefix ("=1+av", 5), CompareOperator.EQ, "av");
    assert_cmpstr (Cellmere.Refs.function_prefix ("=IF(A1>0,su", 11), CompareOperator.EQ, "su");
    assert_cmpstr (Cellmere.Refs.function_prefix ("=A1", 3), CompareOperator.EQ, "");
    assert_cmpstr (Cellmere.Refs.function_prefix ("SUM", 3), CompareOperator.EQ, "");
    assert_cmpstr (Cellmere.Refs.function_prefix ("=\"SU", 4), CompareOperator.EQ, "");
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
