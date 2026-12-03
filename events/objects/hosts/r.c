#define R_NO_REMAP
#include <Rinternals.h>
#include <string.h>
#include "ric_objects.h"

typedef struct { uint8_t *ptr; size_t len; } Projection;
static SEXP copy(void *ctx) {
    Projection *p = ctx;
    SEXP result = Rf_allocVector(RAWSXP, p->len);
    memcpy(RAW(result), p->ptr, p->len);
    return result;
}
static void release(void *ctx) {
    Projection *p = ctx;
    ric_objects_free(p->ptr, p->len);
}
#define R_NAME_(symbol) symbol##_r
#define R_NAME(symbol) R_NAME_(symbol)
SEXP R_NAME(ric_objects_parse)(SEXP model, SEXP payload) {
    if (TYPEOF(payload) != RAWSXP) Rf_error("expected raw bytes");
    Projection p;
    p.ptr = ric_objects_parse(Rf_asInteger(model), RAW(payload), XLENGTH(payload), &p.len);
    if (!p.ptr) Rf_error("invalid event payload");
    return R_ExecWithCleanup(copy, &p, release, &p);
}
