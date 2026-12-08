[CCode (cheader_filename = "cellmere-engine.h")]
namespace CellmereEngine {
    [CCode (cname = "int", cprefix = "CM_", has_type_id = false)]
    public enum Status {
        OK,
        EINVAL,
        EENGINE,
        EPANIC
    }

    [Compact]
    [CCode (cname = "CmSession", free_function = "cm_session_free")]
    public class Session {
        [CCode (cname = "cm_session_new")]
        public Session ();
        public unowned string? error ();
        public unowned string? result ();
        public Status open (string path, string? options_json);
        public Status new_workbook ();
        public Status run (string command, string? params_json);
        [CCode (cname = "cm_session_state")]
        private char* raw_state ();
        [CCode (cname = "cm_session_take_requests")]
        private char* raw_requests ();
        [CCode (cname = "cm_session_axis")]
        private char* raw_axis (int sheet, int columns);
        [CCode (cname = "cm_session_viewport")]
        private char* raw_viewport (string request_json);
        [CCode (cname = "cm_session_chart")]
        private char* raw_chart (int sheet, uint32 id, float width, float height);

        public string? state () { return take (raw_state ()); }
        public string? requests () { return take (raw_requests ()); }
        public string? axis (int sheet, bool columns) { return take (raw_axis (sheet, columns ? 1 : 0)); }
        public string? viewport (string request_json) { return take (raw_viewport (request_json)); }
        public string? chart (int sheet, uint32 id, float width, float height) {
            return take (raw_chart (sheet, id, width, height));
        }
    }

    [CCode (cname = "cm_string_free")]
    private void string_free (char* s);

    private string? take (char* s) {
        if (s == null) {
            return null;
        }
        string copy = ((string) s).dup ();
        string_free (s);
        return copy;
    }
}
