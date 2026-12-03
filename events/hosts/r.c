#define R_NO_REMAP
#include <Rinternals.h>
#include "ric_events.h"

SEXP ric_check_r(SEXP name, SEXP payload) {
    if (TYPEOF(name) != RAWSXP || TYPEOF(payload) != RAWSXP)
        Rf_error("expected raw bytes");
    return Rf_ScalarInteger(ric_event_check(RAW(name), XLENGTH(name), RAW(payload), XLENGTH(payload)));
}
