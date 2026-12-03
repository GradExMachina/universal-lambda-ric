// SPDX-License-Identifier: Apache-2.0
#ifndef FADEWS_RIC_H
#define FADEWS_RIC_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// Experimental ABI. Serialize pool access. Sessions can run concurrently,
// but each handle (including a stream) has one owner at a time.
typedef struct Pool RicPool;
typedef struct Session RicSession;
typedef struct Stream RicStream;

enum RicField {
    RIC_DEADLINE,
    RIC_REQUEST_ID,
    RIC_TRACE,
    RIC_ARN,
    RIC_CONTEXT,
    RIC_IDENTITY,
    RIC_TENANT,
    RIC_CONTENT_TYPE,
    RIC_INVOCATION_ID,
    RIC_FIELD_COUNT
};

typedef struct {
    const char *data;
    size_t len;
} RicSpan;
typedef struct {
    RicSpan fields[RIC_FIELD_COUNT];
    RicSpan prefix;
    size_t remaining;
    uint64_t deadline;
} RicEvent;

// Text inputs are NUL-terminated. Nonempty byte regions must be valid for
// their full length. Only inv_id, error_type and xray are nullable strings.
// Return codes are 0, an HTTP status, or a negative client error.
enum RicStatus { RIC_OK = 0, RIC_IO = -1, RIC_INPUT = -2, RIC_MISSING_ID = -3, RIC_STATE = -4 };

RicPool *ric_init(const char *authority, const char *user_agent);
void ric_free(RicPool *);
// Acquire only from a live pool. Release exactly once. A null pool or
// keep=false drops the session. A session can outlive its original pool.
RicSession *ric_acquire(RicPool *);
void ric_release(RicPool *, RicSession *, bool keep);

// Returned spans borrow session memory until the next poll or release.
// With split=true, consume remaining bytes via ric_tail before another
// operation. A failed tail read leaves the destination unspecified.
int ric_next(RicSession *, RicEvent *out, bool split);
int ric_tail(RicSession *, char *dst, size_t len);
// Layout-independent buffered poll. View index -1 selects the body.
int ric_poll(RicSession *);
const char *ric_view(const RicSession *, int field, size_t *len);
// Pass xray=NULL for a successful response, an empty or populated xray
// string for an invocation error.
int ric_post(RicSession *, const char *id, const char *body, size_t len, const char *content_type,
             const char *inv_id, const char *xray, const char *error_type);
int ric_restore_next(RicSession *);
int ric_lifecycle_error(RicSession *, bool restore, const char *error_type, const char *body,
                        size_t len);

// A stream owns its socket independently of the session. Either finish
// or abort exactly once. Finish consumes the handle even on error.
int ric_stream_open(RicSession *, const char *id, const char *content_type, const char *inv_id,
                    RicStream **out);
int ric_stream_write(RicStream *, const char *data, size_t len);
int ric_stream_finish(RicStream *, const char *error_type, const char *error_json, size_t len);
void ric_stream_abort(RicStream *);

#ifdef __cplusplus
}
#endif
#endif
