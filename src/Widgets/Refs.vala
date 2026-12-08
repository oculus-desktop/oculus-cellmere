/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Cell references and the rule for pointing at cells while typing a formula. Pure functions.
namespace Cellmere.Refs {
    public string column_name (int col) {
        var name = "";
        var n = col + 1;
        while (n > 0) {
            var r = (n - 1) % 26;
            name = ((char) ('A' + r)).to_string () + name;
            n = (n - 1) / 26;
        }
        return name;
    }

    public string cell (int row, int col) {
        return "%s%d".printf (column_name (col), row + 1);
    }

    public string range (int r0, int c0, int r1, int c1) {
        var first = cell (int.min (r0, r1), int.min (c0, c1));
        var last = cell (int.max (r0, r1), int.max (c0, c1));
        return first == last ? first : first + ":" + last;
    }

    /** A sheet name as a formula writes it. */
    public string quoted_sheet (string name) {
        for (int i = 0; i < name.length; i++) {
            var c = name[i];
            if (!(c.isalnum () || c == '_')) {
                return "'" + name.replace ("'", "''") + "'";
            }
        }
        return name;
    }

    /**
     * Whether clicking a cell should insert a reference: the text is a formula and the caret
     * (a character offset) follows an operator or an opening, outside any quoted string.
     */
    public bool can_point (string text, int caret) {
        if (!text.has_prefix ("=") || caret < 1) {
            return false;
        }
        var before = text.substring (0, text.index_of_nth_char (int.min (caret, text.char_count ())));
        var quotes = 0;
        for (int i = 0; i < before.length; i++) {
            if (before[i] == '"') {
                quotes++;
            }
        }
        if (quotes % 2 != 0) {
            return false;
        }
        var trimmed = before.chomp ();
        return trimmed.length > 0 && "=(,;+-*/^&<>:".index_of_char (trimmed[trimmed.length - 1]) >= 0;
    }

    /**
     * The partly typed function name ending at the caret (a character offset) of a formula, or ""
     * when the caret is not at one.
     */
    public string function_prefix (string text, int caret) {
        if (!text.has_prefix ("=") || caret < 2 || caret > text.char_count ()) {
            return "";
        }
        var before = text.substring (0, text.index_of_nth_char (caret));
        var start = before.length;
        while (start > 0 && (before[start - 1].isalpha () || before[start - 1] == '.')) {
            start--;
        }
        if (start == before.length || start == 0 || !can_point (before.substring (0, start), before.substring (0, start).char_count ())) {
            return "";
        }
        return before.substring (start);
    }
}
