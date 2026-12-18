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
    [CCode (cname = "CmSession", free_function = "cm_session_free", cprefix = "cm_session_")]
    public class Session {
        [CCode (cname = "cm_session_new")]
        public Session ();
        public unowned string? error ();
        public unowned string? result ();
        public Status open (string path, string? options_json);
        public Status new_workbook (string? sample);
        public Status run (string command, string? params_json);
        // These return strings owned by the engine; free them with string_free.
        [CCode (cname = "cm_session_state")]
        public char* state_raw ();
        [CCode (cname = "cm_session_take_requests")]
        public char* requests_raw ();
        [CCode (cname = "cm_session_axis")]
        public char* axis_raw (int sheet, int columns);
        [CCode (cname = "cm_session_viewport")]
        public char* viewport_raw (string request_json);
        [CCode (cname = "cm_session_chart")]
        public char* chart_raw (int sheet, uint32 id, float width, float height);
    }

    [CCode (cname = "cm_string_free")]
    public void string_free (char* s);
}
