//go:build ric_events

package ric

/*
#cgo CFLAGS: -I${SRCDIR}/../../include
#cgo LDFLAGS: -L${SRCDIR}/../../dist/events -luniversal_ric_events
#include "ric_events.h"
*/
import "C"
import "unsafe"

// CheckEvent returns the status from ric_event_check. The caller retains payload.
func CheckEvent(model string, payload []byte) int {
	return int(C.ric_event_check(unsafe.Pointer(unsafe.StringData(model)), C.size_t(len(model)),
		unsafe.Pointer(unsafe.SliceData(payload)), C.size_t(len(payload))))
}
