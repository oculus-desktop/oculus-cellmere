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

    /** A = 0; -1 if `name` has no letters. */
    public int column_index (string name) {
        var col = 0;
        for (int i = 0; i < name.length; i++) {
            if (name[i].isalpha ()) {
                col = col * 26 + (name[i].toupper () - 'A' + 1);
            }
        }
        return col - 1;
    }

    /**
     * F4: the reference at the caret goes to the next of A1, $A$1, A$1, $A1. Null if there is none.
     */
    public string? cycle_reference (string text, int caret, out int new_caret) {
        new_caret = caret;
        if (!text.has_prefix ("=")) {
            return null;
        }
        var at = text.index_of_nth_char (int.min (caret, text.char_count ()));
        var start = at;
        var end = at;
        while (start > 0 && (text[start - 1].isalnum () || text[start - 1] == '$' || text[start - 1] == ':')) {
            start--;
        }
        while (end < text.length && (text[end].isalnum () || text[end] == '$' || text[end] == ':')) {
            end++;
        }
        var parts = text.substring (start, end - start).split (":");
        var state = -1;
        var cycled = new string[0];
        foreach (var part in parts) {
            var i = 0;
            var fixed_column = i < part.length && part[i] == '$';
            i += fixed_column ? 1 : 0;
            var letters = i;
            while (i < part.length && part[i].isalpha ()) {
                i++;
            }
            var column = part.substring (letters, i - letters);
            var fixed_row = i < part.length && part[i] == '$';
            i += fixed_row ? 1 : 0;
            var digits = i;
            while (i < part.length && part[i].isdigit ()) {
                i++;
            }
            var row = part.substring (digits, i - digits);
            if (column == "" || column.length > 3 || row == "" || i != part.length) {
                return null;
            }
            if (state < 0) {
                state = fixed_column ? (fixed_row ? 1 : 3) : (fixed_row ? 2 : 0);
            }
            var next = (state + 1) % 4;
            cycled += (next == 1 || next == 3 ? "$" : "") + column + (next == 1 || next == 2 ? "$" : "") + row;
        }
        if (cycled.length == 0) {
            return null;
        }
        var joined = string.joinv (":", cycled);
        var head = text.substring (0, start) + joined;
        new_caret = head.char_count ();
        return head + text.substring (end);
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
