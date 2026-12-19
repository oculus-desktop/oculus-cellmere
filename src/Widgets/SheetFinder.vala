/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// What the shared find bar searches in Cellmere: the current sheet. The engine lists the matching
// cells; the bar's place among them, going back and whole words are worked out here.
public class Cellmere.SheetFinder : Object, OculusCraft.FindProvider {
    private unowned SheetView sheet;

    private class Hit {
        public int row;
        public int col;
        public string text;
    }

    public SheetFinder (SheetView sheet) {
        this.sheet = sheet;
    }

    public string find_label { owned get { return _("Find"); } }
    public bool has_options { get { return true; } }
    public bool has_previous { get { return true; } }

    private static Regex? pattern (string text, OculusCraft.FindOptions options) {
        var source = Regex.escape_string (text);
        if (options.whole_word) {
            source = "(?<!\\w)" + source + "(?!\\w)";
        }
        try {
            return new Regex (source, options.match_case ? 0 : RegexCompileFlags.CASELESS);
        } catch (RegexError e) {
            return null;
        }
    }

    // The matching cells in reading order.
    private async Hit[] hits (string text, OculusCraft.FindOptions options) {
        Hit[] found = {};
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("what").add_string_value (text);
        b.set_member_name ("matchCase").add_boolean_value (options.match_case);
        b.set_member_name ("all").add_boolean_value (true);
        b.end_object ();
        var result = yield sheet.session.execute ("edit.find", Json.to_string (b.get_root (), false));
        var regex = pattern (text, options);
        // The engine reports nothing found as an error.
        if (!result.ok || result.value == null || regex == null) {
            return found;
        }
        var list = result.value.get_object ().get_array_member ("results");
        for (uint i = 0; i < list.get_length (); i++) {
            var o = list.get_object_element (i);
            var value = o.get_string_member ("value");
            if (options.whole_word && !regex.match (value)) {
                continue;
            }
            var hit = new Hit ();
            hit.text = value;
            parse_cell (o.get_string_member ("cell"), out hit.row, out hit.col);
            found += hit;
        }
        return found;
    }

    private static void parse_cell (string a1, out int row, out int col) {
        int i = 0;
        col = 0;
        while (i < a1.length && a1[i].isalpha ()) {
            col = col * 26 + (a1[i].toupper () - 'A' + 1);
            i++;
        }
        col -= 1;
        row = int.parse (a1.substring (i)) - 1;
    }

    private async void select (Hit hit) {
        var cell = Refs.cell (hit.row, hit.col);
        yield sheet.run ("selection.set", "{\"range\":\"%s\"}".printf (cell));
    }

    public async string? find_match (string text, OculusCraft.FindOptions options, bool forward) {
        var found = yield hits (text, options);
        if (found.length == 0) {
            return _("No matches");
        }
        var row = sheet.state.row;
        var col = sheet.state.col;
        var at = -1;
        if (forward) {
            for (int i = 0; i < found.length && at < 0; i++) {
                if (found[i].row > row || (found[i].row == row && found[i].col > col)) {
                    at = i;
                }
            }
            at = at < 0 ? 0 : at;
        } else {
            for (int i = found.length - 1; i >= 0 && at < 0; i--) {
                if (found[i].row < row || (found[i].row == row && found[i].col < col)) {
                    at = i;
                }
            }
            at = at < 0 ? found.length - 1 : at;
        }
        yield select (found[at]);
        return _("%d of %d").printf (at + 1, found.length);
    }

    // Puts `with` for every match in the active cell, as typed (formulas are edited as formulas).
    private async bool substitute_here (Regex regex, string with) {
        string changed;
        try {
            changed = regex.replace_literal (sheet.state.edit_text, -1, 0, with);
        } catch (RegexError e) {
            return false;
        }
        if (changed == sheet.state.edit_text) {
            return false;
        }
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("cell").add_string_value (Refs.cell (sheet.state.row, sheet.state.col));
        b.set_member_name ("input").add_string_value (changed);
        b.end_object ();
        var result = yield sheet.run ("cm.commit", Json.to_string (b.get_root (), false));
        return result.ok && (result.value == null || result.value.get_node_type () != Json.NodeType.OBJECT
                             || !result.value.get_object ().has_member ("invalid"));
    }

    public async string? replace_match (string text, string with, OculusCraft.FindOptions options, bool all) {
        var regex = pattern (text, options);
        if (regex == null) {
            return null;
        }
        if (!all) {
            yield substitute_here (regex, with);
            return yield find_match (text, options, true);
        }
        var found = yield hits (text, options);
        var replaced = 0;
        var row = sheet.state.row;
        var col = sheet.state.col;
        foreach (var hit in found) {
            yield select (hit);
            if (yield substitute_here (regex, with)) {
                replaced++;
            }
        }
        yield sheet.run ("selection.set", "{\"range\":\"%s\"}".printf (Refs.cell (row, col)));
        return _("%d replaced").printf (replaced);
    }

    public void focus_content () {
        sheet.grab_focus ();
    }
}
