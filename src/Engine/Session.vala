/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

// Async facade over the Rust engine (vapi/cellmere-engine.vapi), as in Quill: one worker thread
// creates, uses and frees the engine session; everything else queues jobs for it and gets results
// back on the main loop, so a long recalculation never freezes the window.
public class Cellmere.Engine.Session : Object {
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

    private class Job {
        public JobFunc? func;
        public bool quit;

        public Job (owned JobFunc? func, bool quit = false) {
            this.func = (owned) func;
            this.quit = quit;
        }
    }

    private AsyncQueue<Job> queue = new AsyncQueue<Job> ();
    private Thread<void*>? worker;

    construct {
        worker = new Thread<void*> ("cellmere-engine", run_worker);
    }

    private void* run_worker () {
        var handle = new CellmereEngine.Session ();
        while (true) {
            var job = queue.pop ();
            if (job.quit) {
                break;
            }
            job.func (handle);
        }
        return null;
    }

    public override void dispose () {
        if (worker != null) {
            queue.push (new Job (null, true));
            worker.join ();
            worker = null;
        }
        base.dispose ();
    }

    private void submit (owned JobFunc func) {
        queue.push (new Job ((owned) func));
    }

    public static Json.Node? parse (string? text) {
        if (text == null) {
            return null;
        }
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (text);
            return parser.steal_root ();
        } catch (Error e) {
            warning ("Engine reply: %s", e.message);
            return null;
        }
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
        SourceFunc resume = open.callback;
        submit ((handle) => {
            result = collect (handle, handle.open (path, options));
            Idle.add ((owned) resume);
        });
        yield;
        return result;
    }

    /** A new untitled workbook: blank, or a built-in sample ("budget", "sales", "grades"). */
    public async Result new_workbook (string? sample = null) {
        Result? result = null;
        SourceFunc resume = new_workbook.callback;
        submit ((handle) => {
            result = collect (handle, handle.new_workbook (sample));
            Idle.add ((owned) resume);
        });
        yield;
        return result;
    }

    public async Result execute (string command, string? params_json = null) {
        Result? result = null;
        SourceFunc resume = execute.callback;
        submit ((handle) => {
            result = collect (handle, handle.run (command, params_json));
            Idle.add ((owned) resume);
        });
        yield;
        return result;
    }

    public async Viewport? viewport (string request) {
        Viewport? view = null;
        SourceFunc resume = viewport.callback;
        submit ((handle) => {
            var node = parse (take (handle.viewport_raw (request)));
            if (node != null) {
                view = new Viewport (node.get_object ());
            }
            Idle.add ((owned) resume);
        });
        yield;
        return view;
    }

    public async void axes (int sheet, out Json.Object? rows, out Json.Object? columns) {
        Json.Node? r = null;
        Json.Node? c = null;
        SourceFunc resume = axes.callback;
        submit ((handle) => {
            r = parse (take (handle.axis_raw (sheet, 0)));
            c = parse (take (handle.axis_raw (sheet, 1)));
            Idle.add ((owned) resume);
        });
        yield;
        rows = r != null ? r.get_object () : null;
        columns = c != null ? c.get_object () : null;
    }

    public async Json.Array? chart (int sheet, uint32 id, float width, float height) {
        Json.Node? node = null;
        SourceFunc resume = chart.callback;
        submit ((handle) => {
            node = parse (take (handle.chart_raw (sheet, id, width, height)));
            Idle.add ((owned) resume);
        });
        yield;
        return node != null ? node.get_object ().get_array_member ("primitives") : null;
    }
}
