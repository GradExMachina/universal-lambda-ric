// SPDX-License-Identifier: Apache-2.0
#ifndef RIC_EVENTS_H
#define RIC_EVENTS_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// Link the optional libuniversal_ric_events. Both byte ranges must remain
// readable and unchanged during this call. Model names are case-sensitive.
// 0 = success, 1 = unknown/unbuilt model, 2 = decode failed,
// 3 = bad argument, 4 = decoder panic. No ownership transfer.
int32_t ric_event_check(const void *model, size_t name_len, const void *payload, size_t size);

#ifdef __cplusplus
}
#endif
#endif
