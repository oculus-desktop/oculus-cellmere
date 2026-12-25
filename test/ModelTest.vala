/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// The engine's JSON as the window reads it. No engine and no display.

private Json.Node parse (string text) {
    try {
        return Json.from_string (text);
    } catch (Error e) {
        error ("%s", e.message);
    }
}

void test_closed_workbook () {
    assert (!new Cellmere.Engine.WorkbookState (null).is_open);
    var closed = new Cellmere.Engine.WorkbookState (parse ("{\"open\":false}"));
    assert (!closed.is_open);
    assert (closed.number_format == "General" && closed.zoom == 100);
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
    assert (s.is_open && s.dirty && s.has_macros && !s.macros_enabled);
    assert (s.can_undo && !s.can_redo);
    assert (s.path == null && s.title == "Budget" && s.generation == 7);
    assert (s.tabs.length == 2 && s.tabs[0].color == null && !s.tabs[1].shown && s.tabs[1].color == "#ff0000");
    assert (s.row == 4 && s.col == 2 && s.anchor_row == 1 && s.anchor_col == 0);
    assert (s.ranges.length == 1 && s.ranges[0].contains (4, 2) && s.ranges[0].contains (1, 0));
    assert (!s.ranges[0].contains (5, 2) && !s.ranges[0].contains (1, 3));
    assert (s.freeze_rows == 1 && s.freeze_cols == 2 && s.zoom == 125);
    assert (s.font == "Inter" && s.font_size == 12.5 && s.bold && s.underline && s.number_format == "0%");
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
    assert (v.generation == 3 && !v.gridlines);
    unowned var cell = v.cell (2, 3);
    assert (cell != null && cell.text == "12" && cell.numeric && cell.comment && cell.note == "check");
    assert (cell.bar == 0.5 && cell.bar_color == "#00ff00" && cell.icon == 2 && cell.icons == 3);
    assert (cell.has_filter && cell.filtered && cell.exact == 12.25);
    assert (cell.style.strike && cell.style.indent == 2 && cell.style.color == null);
    assert (cell.style.border_style[0] == "thin" && cell.style.border_style[1] == null);
    assert (cell.style.border_style[2] == "thick" && cell.style.border_color[2] == null);
    unowned var blank = v.cell (0, 0);
    assert (blank.text == "" && !blank.numeric && !blank.has_filter && blank.bar < 0 && blank.exact == null);
    assert (v.cell (9, 9) == null);
    assert (v.merges.length == 1 && v.charts[0].width == 100 && v.pictures.length == 0);
    assert (v.buttons[0].id == 9 && v.buttons[0].text == "");
    assert (v.word_art[0].outline == "#123456" && v.word_art[0].outline_width == 1.5);
    assert (v.word_art[0].align == "center" && v.word_art[0].rotation == 15);
    assert (v.sparklines[0].row == 5);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/model/closed", test_closed_workbook);
    Test.add_func ("/model/open", test_open_workbook);
    Test.add_func ("/model/viewport", test_viewport);
    return Test.run ();
}
