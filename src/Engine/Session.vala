/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Async facade over the Rust engine (vapi/cellmere-engine.vapi), as in Quill: one worker thread
// creates, uses and frees the engine session; everything else queues jobs for it and gets results
// back on the main loop, so a long recalculation never freezes the window.
public class Cellmere.Engine.Session : OculusCraft.EngineSession {
    public class Result : Object {
        public bool ok { get; set; }
        public string? error { get; set; }
        /** The command's JSON result. */
        public Json.Node? value { get; set; }
        /** State after the command, whether it worked or not. */
        public WorkbookState state { get; set; }
        /** What the engine asked the UI to do. */
        public Json.Array? requests { get; set; }
    }

    private delegate void JobFunc (CellmereEngine.Session handle);

    /** The engine handle, wrapped so the worker can own and free it on its own thread. */
    private class Handle : Object {
        public CellmereEngine.Session engine = new CellmereEngine.Session ();
    }

    // A static factory: a lambda here would capture this before it is constructed.
    private static Object create_handle () {
        return new Handle ();
    }

    public Session () {
        base ("cellmere-engine", create_handle);
    }

    private async void on_engine (owned JobFunc func) {
        yield run_on_worker ((handle) => func (((Handle) handle).engine));
    }

    // Copies a string the engine allocated and gives the original back to it.
    private static string? take (char* s) {
        if (s == null) {
            return null;
        }
        string copy = ((string) s).dup ();
        CellmereEngine.string_free (s);
        return copy;
    }

    // Runs on the worker thread.
    private static Result collect (CellmereEngine.Session handle, CellmereEngine.Status status) {
        var result = new Result ();
        result.ok = status == CellmereEngine.Status.OK;
        if (result.ok) {
            result.value = parse (handle.result ());
        } else {
            result.error = handle.error () ?? "unknown error";
        }
        result.state = new WorkbookState (parse (take (handle.state_raw ())));
        var requests = parse (take (handle.requests_raw ()));
        if (requests != null && requests.get_node_type () == Json.NodeType.ARRAY) {
            result.requests = requests.get_array ();
        }
        return result;
    }

    public async Result open (string path, string? options = null) {
        Result? result = null;
        yield on_engine ((handle) => {
            result = collect (handle, handle.open (path, options));
        });
        return result;
    }

    /** A new untitled workbook: blank, or a built-in sample ("budget", "sales", "grades"). */
    public async Result new_workbook (string? sample = null) {
        Result? result = null;
        yield on_engine ((handle) => {
            result = collect (handle, handle.new_workbook (sample));
        });
        return result;
    }

    public async Result execute (string command, string? params_json = null) {
        Result? result = null;
        yield on_engine ((handle) => {
            result = collect (handle, handle.run (command, params_json));
        });
        return result;
    }

    public async Viewport? viewport (string request) {
        Viewport? view = null;
        yield on_engine ((handle) => {
            var node = parse (take (handle.viewport_raw (request)));
            if (node != null) {
                view = new Viewport (node.get_object ());
            }
        });
        return view;
    }

    public async void axes (int sheet, out Json.Object? rows, out Json.Object? columns) {
        Json.Node? r = null;
        Json.Node? c = null;
        yield on_engine ((handle) => {
            r = parse (take (handle.axis_raw (sheet, 0)));
            c = parse (take (handle.axis_raw (sheet, 1)));
        });
        rows = r != null ? r.get_object () : null;
        columns = c != null ? c.get_object () : null;
    }

    public async Json.Array? chart (int sheet, uint32 id, float width, float height) {
        Json.Node? node = null;
        yield on_engine ((handle) => {
            node = parse (take (handle.chart_raw (sheet, id, width, height)));
        });
        return node != null ? node.get_object ().get_array_member ("primitives") : null;
    }
}
