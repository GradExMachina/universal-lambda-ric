// SPDX-License-Identifier: Apache-2.0
#include <node_api.h>
#include "ric_objects.h"

static void release(napi_env env, void *ptr, void *hint) {
    (void)env;
    ric_objects_free(ptr, (size_t)(uintptr_t)hint);
}

static napi_value parse(napi_env env, napi_callback_info info) {
    napi_value args[2], result;
    size_t argc = 2, len, size;
    void *payload;
    uint32_t model;
    bool valid;
    if (napi_get_cb_info(env, info, &argc, args, NULL, NULL) != napi_ok || argc != 2 ||
        napi_get_value_uint32(env, args[0], &model) != napi_ok ||
        napi_is_buffer(env, args[1], &valid) != napi_ok || !valid ||
        napi_get_buffer_info(env, args[1], &payload, &len) != napi_ok) {
        napi_throw_type_error(env, NULL, "expected a model and Buffer");
        return NULL;
    }
    uint8_t *data = ric_objects_parse(model, payload, len, &size);
    if (!data) {
        napi_throw_type_error(env, NULL, "invalid event payload");
        return NULL;
    }
    if (napi_create_external_buffer(env, size, data, release,
                                    (void *)(uintptr_t)size, &result) != napi_ok) {
        ric_objects_free(data, size);
        napi_throw_error(env, NULL, "could not create projection buffer");
        return NULL;
    }
    return result;
}

#define STRINGIFY(s) #s
#define NAME(s) STRINGIFY(s)
NAPI_MODULE_INIT() {
    napi_value fn;
    if (napi_create_function(env, "parse", NAPI_AUTO_LENGTH, parse, NULL, &fn) != napi_ok ||
        napi_set_named_property(env, exports, NAME(ric_objects_parse), fn) != napi_ok) return NULL;
    return exports;
}
