// SPDX-License-Identifier: Apache-2.0
#include <node_api.h>
#include "ric_events.h"

static napi_value check(napi_env env, napi_callback_info info) {
    napi_value args[2], result;
    size_t count = 2, n, len;
    void *name, *body;
    bool a, b;
    if (napi_get_cb_info(env, info, &count, args, NULL, NULL) != napi_ok || count != 2 ||
        napi_is_buffer(env, args[0], &a) != napi_ok || !a ||
        napi_is_buffer(env, args[1], &b) != napi_ok || !b ||
        napi_get_buffer_info(env, args[0], &name, &n) != napi_ok ||
        napi_get_buffer_info(env, args[1], &body, &len) != napi_ok) {
        napi_throw_type_error(env, NULL, "expected two buffers");
        return NULL;
    }
    int32_t status = ric_event_check(name, n, body, len);
    if (napi_create_int32(env, status, &result) != napi_ok) return NULL;
    return result;
}

NAPI_MODULE_INIT() {
    napi_value fn;
    if (napi_create_function(env, "check", NAPI_AUTO_LENGTH, check, NULL, &fn) != napi_ok ||
        napi_set_named_property(env, exports, "check", fn) != napi_ok) return NULL;
    return exports;
}
