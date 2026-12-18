/* C ABI of libcellmere_engine (engine/src/lib.rs). Hand-written; keep the two in step. */
#pragma once
#include <stdint.h>

typedef struct CmSession CmSession;

#define CM_OK 0
#define CM_EINVAL 1
#define CM_EENGINE 2
#define CM_EPANIC 3

CmSession *cm_session_new (void);
void cm_session_free (CmSession *session);
const char *cm_session_error (const CmSession *session);
const char *cm_session_result (const CmSession *session);
void cm_string_free (char *s);

int cm_session_open (CmSession *session, const char *path, const char *options_json);
int cm_session_new_workbook (CmSession *session, const char *sample);
int cm_session_run (CmSession *session, const char *command, const char *params_json);

/* Free the returned strings with cm_string_free; NULL means see cm_session_error. */
char *cm_session_state (CmSession *session);
char *cm_session_take_requests (CmSession *session);
char *cm_session_axis (CmSession *session, int sheet, int columns);
char *cm_session_viewport (CmSession *session, const char *request_json);
char *cm_session_chart (CmSession *session, int sheet, uint32_t id, float width, float height);
