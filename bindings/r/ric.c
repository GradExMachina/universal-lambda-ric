#define R_NO_REMAP
#include <Rinternals.h>
#include <string.h>
#include "fadews_ric.h"

static SEXP ok(int status) {
    if (status)
        Rf_error("Runtime API error %d", status);
    return R_NilValue;
}
static const char *text(SEXP s) {
    if (TYPEOF(s) != STRSXP || XLENGTH(s) != 1 || STRING_ELT(s, 0) == NA_STRING)
        Rf_error("expected text");
    return Rf_translateCharUTF8(STRING_ELT(s, 0));
}
static const char *data(SEXP b) {
    if (TYPEOF(b) != RAWSXP)
        Rf_error("expected raw bytes");
    return (const char *)RAW(b);
}
static SEXP tag(bool stream) {
    return Rf_install(stream ? "universal_ric_stream" : "universal_ric_client");
}
static void *ptr(SEXP s, bool stream) {
    if (TYPEOF(s) != EXTPTRSXP || R_ExternalPtrTag(s) != tag(stream) || !R_ExternalPtrAddr(s))
        Rf_error("invalid or closed RIC handle");
    return R_ExternalPtrAddr(s);
}
static void release(SEXP s) {
    void *p = R_ExternalPtrAddr(s);
    if (!p)
        return;
    if (R_ExternalPtrTag(s) == tag(true))
        ric_stream_abort(p);
    else
        ric_release(NULL, p, false);
    R_ClearExternalPtr(s);
}
SEXP ur_close(SEXP s) {
    if (TYPEOF(s) != EXTPTRSXP ||
        (R_ExternalPtrTag(s) != tag(true) && R_ExternalPtrTag(s) != tag(false)))
        Rf_error("invalid RIC handle");
    release(s);
    return R_NilValue;
}
static SEXP owned(bool stream) {
    SEXP s = PROTECT(R_MakeExternalPtr(NULL, tag(stream), R_NilValue));
    R_RegisterCFinalizerEx(s, release, TRUE);
    UNPROTECT(1);
    return s;
}
SEXP ur_open(SEXP addr) {
    SEXP s = PROTECT(owned(false));
    RicPool *p = ric_init(text(addr), "R");
    if (!p)
        Rf_error("invalid endpoint");
    R_SetExternalPtrAddr(s, ric_acquire(p));
    ric_free(p);
    UNPROTECT(1);
    return s;
}
SEXP ur_poll(SEXP s) {
    RicSession *p = ptr(s, false);
    ok(ric_poll(p));
    SEXP out = PROTECT(Rf_allocVector(VECSXP, 10));
    for (int i = -1; i < 9; ++i) {
        size_t len = 0;
        const char *v = ric_view(p, i, &len);
        if (i == -1) {
            SET_VECTOR_ELT(out, 0, Rf_allocVector(RAWSXP, len));
            if (len)
                memcpy(RAW(VECTOR_ELT(out, 0)), v, len);
        } else
            SET_VECTOR_ELT(out, i + 1,
                           Rf_ScalarString(Rf_mkCharLenCE(len ? v : "", (int)len, CE_UTF8)));
    }
    UNPROTECT(1);
    return out;
}
SEXP ur_post(SEXP s, SEXP id, SEXP inv, SEXP b, SEXP type, SEXP kind, SEXP trace) {
    return ok(ric_post(ptr(s, false), text(id), data(b), XLENGTH(b), text(type), text(inv),
                       kind == R_NilValue ? NULL : text(trace),
                       kind == R_NilValue ? NULL : text(kind)));
}
SEXP ur_restore(SEXP s) { return ok(ric_restore_next(ptr(s, false))); }
SEXP ur_lifecycle(SEXP s, SEXP restore, SEXP kind, SEXP b) {
    return ok(ric_lifecycle_error(ptr(s, false), Rf_asLogical(restore) == TRUE, text(kind), data(b),
                                  XLENGTH(b)));
}
SEXP ur_stream(SEXP s, SEXP id, SEXP type, SEXP inv) {
    SEXP stream = PROTECT(owned(true));
    RicStream *p = NULL;
    ok(ric_stream_open(ptr(s, false), text(id), text(type), text(inv), &p));
    R_SetExternalPtrAddr(stream, p);
    UNPROTECT(1);
    return stream;
}
SEXP ur_write(SEXP s, SEXP b) { return ok(ric_stream_write(ptr(s, true), data(b), XLENGTH(b))); }
SEXP ur_finish(SEXP s, SEXP kind, SEXP b) {
    int code = ric_stream_finish(ptr(s, true), kind == R_NilValue ? NULL : text(kind), data(b),
                                 XLENGTH(b));
    R_ClearExternalPtr(s);
    return ok(code);
}
