/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// What Cellmere gives Marble's tools (ADR 0041): the sheet the question was asked about. Marble's ToolRunner calls these only
// after its policy allows a call, and the apply step of the formula only after the person pressed Accept on the card. Nothing
// here reacts to model output by itself.
public class Cellmere.AskSheet : Object, Marble.DocumentProvider, Marble.ContextProvider {
    private MainWindow window;

    public AskSheet (MainWindow window) {
        this.window = window;
    }

    /** The registry the Ask panel uses: Marble's core and document packs (reading only) and the one tool Cellmere adds. */
    public static Marble.ToolRegistry registry_for (MainWindow window) throws Error {
        var sheet = new AskSheet (window);
        var tools = new Marble.ToolRegistry ();
        tools.provide ("document.read", sheet);
        tools.provide ("document.write", sheet);
        tools.provide ("context.read", sheet);
        tools.provide ("selection.read", sheet);
        tools.add_pack (new Marble.CorePack ());
        // A sheet has no running text to replace, insert into or edit by offset: only the outline and find stay
        tools.add_pack (new Marble.DocumentPack () {
            exclude = { "document.replace_selection", "document.insert", "document.edit_range", "document.apply_style" }
        });
        tools.add (new PutFormulaTool ());
        return tools;
    }

    // What the model is told: the context the panel read when the question was asked. Read again only when there is none.
    public async string read_context () throws Error {
        if (window.ask_text != "") return window.ask_text;
        string got = "";
        yield window.read_ask_context ((t) => got = t);
        return got;
    }

    public async string read_selection () throws Error {
        return yield read_context ();
    }

    public async string outline () throws Error {
        var state = window.sheet_view.state;
        if (!state.is_open) throw new Marble.ToolError.FAILED ("No spreadsheet is open.");
        var text = new StringBuilder ();
        for (int i = 0; i < state.tabs.length; i++) {
            if (!state.tabs[i].shown) continue;
            text.append_printf ("Sheet %d: %s%s\n", i + 1, state.tabs[i].name, i == state.sheet ? " (active)" : "");
        }
        return text.str;
    }

    public async string find (string query) throws Error {
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("what").add_string_value (query);
        b.set_member_name ("matchCase").add_boolean_value (false);
        b.set_member_name ("all").add_boolean_value (true).end_object ();
        var result = yield window.sheet_view.run ("edit.find", Json.to_string (b.get_root (), false));
        // The engine reports nothing found as an error
        if (!result.ok || result.value == null) return "No matches.";
        var list = result.value.get_object ().get_array_member ("results");
        var text = new StringBuilder ();
        for (uint i = 0; i < list.get_length () && i < 50; i++) {
            var o = list.get_object_element (i);
            text.append_printf ("%s: %s\n", o.get_string_member ("cell"), o.get_string_member ("value"));
        }
        return text.len > 0 ? text.str : "No matches.";
    }

    public async bool replace_selection (string text) throws Error {
        throw new Marble.ToolError.FAILED ("Cellmere has no text selection to replace.");
    }

    public async void insert (string text, string where) throws Error {
        throw new Marble.ToolError.FAILED ("Cellmere has no text to insert into.");
    }

    public async void edit_range (int start, int end, string text) throws Error {
        throw new Marble.ToolError.FAILED ("Cellmere does not edit by offsets.");
    }

    public async void apply_style (string style) throws Error {
        throw new Marble.ToolError.FAILED ("Cellmere has no styles to apply.");
    }

    public async string run_command (string command, string arguments) throws Error {
        throw new Marble.ToolError.FAILED ("Cellmere has no command %s.".printf (command));
    }

    public async void undo () throws Error {
        yield window.sheet_view.run ("edit.undo");
    }

    /** The formula as it may go in a cell, or an error that says why not. */
    public static string checked_formula (string text) throws Error {
        var entry = text.strip ();
        if (entry == "" || entry.contains ("\n") || entry.length > 2000) {
            throw new Marble.ToolError.FAILED (_("That answer is not something to put in a cell."));
        }
        // A small model sometimes starts with another character (a dash for the equals sign): that would be typed into the cell
        // as text
        if (!entry.has_prefix ("=")) {
            throw new Marble.ToolError.FAILED (_("That answer is not a formula, so nothing was entered."));
        }
        return entry;
    }

    public async void put_formula (string formula) throws Error {
        var entry = checked_formula (formula);
        var sheet_view = window.sheet_view;
        var state = sheet_view.state;
        // The answer was made for one cell: it is not put in another
        if (state.sheet != window.asked_sheet || state.row != window.asked_row || state.col != window.asked_col) {
            throw new Marble.ToolError.FAILED (_("The active cell changed, so nothing was entered."));
        }
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("input").add_string_value (entry);
        b.set_member_name ("sheet").add_int_value (window.asked_sheet);
        b.set_member_name ("cell").add_string_value (Refs.cell (window.target_row, window.target_col));
        b.set_member_name ("force").add_boolean_value (false);
        b.set_member_name ("fill").add_boolean_value (false);
        b.end_object ();
        var result = yield sheet_view.run ("cm.commit", Json.to_string (b.get_root (), false));
        if (!result.ok) {
            throw new Marble.ToolError.FAILED (_("The formula was not accepted: %s").printf (result.error ?? ""));
        }
    }
}

// A formula for the cell the question was about. A draft: the card shows it, and Accept (a person's click) puts it in the cell
// as one undoable step.
public class Cellmere.PutFormulaTool : Marble.Tool {
    private const string[] PERMISSIONS = { "document.write" };
    public override bool undoable { get { return true; } }

    public PutFormulaTool () {
        Object (
            name: "sheet.put_formula",
            description: "Put a formula in the cell the question was about (the active cell, or just below the selection when the "
                + "question says so). The formula starts with = and fits in one cell.",
            schema: "{\"type\":\"object\",\"properties\":{\"formula\":{\"type\":\"string\",\"description\":\"The formula, starting with =\"}},\"required\":[\"formula\"]}",
            tier: Marble.ToolTier.DRAFT,
            permissions: PERMISSIONS
        );
        accept_label = _("Put in Cell");
    }

    private static string formula_arg (Json.Object args) throws Error {
        if (!args.has_member ("formula") || args.get_member ("formula").get_value_type () != typeof (string)) {
            throw new Marble.ToolError.BAD_ARGUMENTS ("formula is missing");
        }
        return AskSheet.checked_formula (args.get_string_member ("formula"));
    }

    public override async Marble.ToolResult execute (Marble.ToolContext ctx, Json.Object args) throws Error {
        // A prose answer where a formula was wanted never becomes a card
        var result = new Marble.ToolResult ("Ready.");
        result.preview = formula_arg (args);
        return result;
    }

    public override async void apply (Marble.ToolContext ctx, Json.Object args, Marble.ToolResult prepared) throws Error {
        yield ((AskSheet) ctx.capability ("document.write")).put_formula (formula_arg (args));
    }

    public override async void undo (Marble.ToolContext ctx, Json.Object args, Marble.ToolResult done) throws Error {
        yield ((AskSheet) ctx.capability ("document.write")).undo ();
    }

    public override string describe (Json.Object args) {
        return _("Put a formula in the cell");
    }
}
