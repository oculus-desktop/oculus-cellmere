/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// The engine's JSON as the window reads it. No engine and no display.

[CCode (cname = "g_assert_cmpint", cheader_filename = "glib.h")]
extern void assert_cmpint64 (int64 n1, CompareOperator cmp, int64 n2);

private Json.Node parse (string text) {
    try {
        return Json.from_string (text);
    } catch (Error e) {
        error ("%s", e.message);
    }
}

void test_closed_workbook () {
    assert_false (new Cellmere.Engine.WorkbookState (null).is_open);
    var closed = new Cellmere.Engine.WorkbookState (parse ("{\"open\":false}"));
    assert_false (closed.is_open);
    assert_cmpstr (closed.number_format, CompareOperator.EQ, "General");
    assert_cmpint (closed.zoom, CompareOperator.EQ, 100);
}

void test_open_workbook () {
    var s = new Cellmere.Engine.WorkbookState (parse ("""{
        "open": true, "generation": 7, "dirty": true, "readOnly": false, "macros": true,
        "macrosEnabled": false, "macroRunning": false, "undo": "Typing", "redo": null,
        "path": null, "title": "Budget", "sheet": 1,
        "sheets": [{"name": "One", "visible": true, "color": null},
                   {"name": "Two", "visible": false, "color": "#ff0000"}],
        "active": [4, 2], "anchor": [1, 0], "ranges": [[1, 0, 4, 2]], "editText": "=A1",
        "zoom": 125, "freeze": [1, 2],
        "style": {"font": "Inter", "size": 12.5, "bold": true, "italic": false, "underline": true,
                  "wrap": false, "align": "right", "numberFormat": "0%"}
    }"""));
    assert_true (s.is_open);
    assert_true (s.dirty);
    assert_true (s.has_macros);
    assert_false (s.macros_enabled);
    assert_true (s.can_undo);
    assert_false (s.can_redo);
    assert_null (s.path);
    assert_cmpstr (s.title, CompareOperator.EQ, "Budget");
    assert_cmpint64 (s.generation, CompareOperator.EQ, 7);
    assert_cmpint (s.tabs.length, CompareOperator.EQ, 2);
    assert_null (s.tabs[0].color);
    assert_false (s.tabs[1].shown);
    assert_cmpstr (s.tabs[1].color, CompareOperator.EQ, "#ff0000");
    assert_cmpint (s.row, CompareOperator.EQ, 4);
    assert_cmpint (s.col, CompareOperator.EQ, 2);
    assert_cmpint (s.anchor_row, CompareOperator.EQ, 1);
    assert_cmpint (s.anchor_col, CompareOperator.EQ, 0);
    assert_cmpint (s.ranges.length, CompareOperator.EQ, 1);
    assert_true (s.ranges[0].contains (4, 2));
    assert_true (s.ranges[0].contains (1, 0));
    assert_false (s.ranges[0].contains (5, 2));
    assert_false (s.ranges[0].contains (1, 3));
    assert_cmpint (s.freeze_rows, CompareOperator.EQ, 1);
    assert_cmpint (s.freeze_cols, CompareOperator.EQ, 2);
    assert_cmpint (s.zoom, CompareOperator.EQ, 125);
    assert_cmpstr (s.font, CompareOperator.EQ, "Inter");
    assert_cmpfloat (s.font_size, CompareOperator.EQ, 12.5);
    assert_true (s.bold);
    assert_true (s.underline);
    assert_cmpstr (s.number_format, CompareOperator.EQ, "0%");
}

void test_viewport () {
    var v = new Cellmere.Engine.Viewport (parse ("""{
        "generation": 3, "sheet": 0, "gridlines": false,
        "styles": [{"font": "Inter", "size": 11, "bold": false, "italic": true, "underline": false,
                    "strike": true, "color": null, "fill": "#eeeeee",
                    "borders": [["thin", "#000000"], null, ["thick", null], null],
                    "h": "center", "v": "top", "wrap": true, "shrink": false, "indent": 2}],
        "cells": [{"r": 2, "c": 3, "s": 0, "t": "12", "n": 1, "bar": [0.5, "#00ff00"], "icon": [0, 2, 3],
                   "note": "check", "comment": true, "filter": true, "x": 12.25},
                  {"r": 0, "c": 0, "s": 0}],
        "merges": [[0, 0, 1, 1]],
        "charts": [{"id": 1, "r": 1, "c": 1, "dx": 2, "dy": 3, "w": 100, "h": 50}],
        "pictures": [],
        "buttons": [{"id": 9, "r": 0, "c": 0, "dx": 0, "dy": 0, "w": 60, "h": 20}],
        "wordArt": [{"id": 4, "r": 0, "c": 0, "dx": 0, "dy": 0, "w": 200, "h": 80, "size": 40, "bold": true,
                     "italic": false, "outline": {"color": "#123456", "width": 1.5}, "rotation": 15}],
        "sparklines": [{"r": 5, "c": 5, "primitives": []}]
    }""").get_object ());
    assert_cmpint64 (v.generation, CompareOperator.EQ, 3);
    assert_false (v.gridlines);
    unowned var cell = v.cell (2, 3);
    assert_nonnull (cell);
    assert_cmpstr (cell.text, CompareOperator.EQ, "12");
    assert_true (cell.numeric);
    assert_true (cell.comment);
    assert_cmpstr (cell.note, CompareOperator.EQ, "check");
    assert_cmpfloat (cell.bar, CompareOperator.EQ, 0.5);
    assert_cmpstr (cell.bar_color, CompareOperator.EQ, "#00ff00");
    assert_cmpint (cell.icon, CompareOperator.EQ, 2);
    assert_cmpint (cell.icons, CompareOperator.EQ, 3);
    assert_true (cell.has_filter);
    assert_true (cell.filtered);
    assert_cmpfloat (cell.exact, CompareOperator.EQ, 12.25);
    assert_true (cell.style.strike);
    assert_cmpint (cell.style.indent, CompareOperator.EQ, 2);
    assert_null (cell.style.color);
    assert_cmpstr (cell.style.border_style[0], CompareOperator.EQ, "thin");
    assert_null (cell.style.border_style[1]);
    assert_cmpstr (cell.style.border_style[2], CompareOperator.EQ, "thick");
    assert_null (cell.style.border_color[2]);
    unowned var blank = v.cell (0, 0);
    assert_cmpstr (blank.text, CompareOperator.EQ, "");
    assert_false (blank.numeric);
    assert_false (blank.has_filter);
    assert_cmpfloat (blank.bar, CompareOperator.LT, 0);
    assert_true (blank.exact == null);
    assert_null (v.cell (9, 9));
    assert_cmpint (v.merges.length, CompareOperator.EQ, 1);
    assert_cmpfloat (v.charts[0].width, CompareOperator.EQ, 100);
    assert_cmpint (v.pictures.length, CompareOperator.EQ, 0);
    assert_cmpuint (v.buttons[0].id, CompareOperator.EQ, 9);
    assert_cmpstr (v.buttons[0].text, CompareOperator.EQ, "");
    assert_cmpstr (v.word_art[0].outline, CompareOperator.EQ, "#123456");
    assert_cmpfloat (v.word_art[0].outline_width, CompareOperator.EQ, 1.5);
    assert_cmpstr (v.word_art[0].align, CompareOperator.EQ, "center");
    assert_cmpfloat (v.word_art[0].rotation, CompareOperator.EQ, 15);
    assert_cmpint (v.sparklines[0].row, CompareOperator.EQ, 5);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/model/closed", test_closed_workbook);
    Test.add_func ("/model/open", test_open_workbook);
    Test.add_func ("/model/viewport", test_viewport);
    return Test.run ();
}
