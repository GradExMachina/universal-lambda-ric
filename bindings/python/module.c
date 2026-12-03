// SPDX-License-Identifier: Apache-2.0
#define PY_SSIZE_T_CLEAN
#define Py_LIMITED_API 0x030A0000
#include <Python.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "fadews_ric.h"

typedef struct {
    char *endpoint;
    RicPool *pool;
} State;

static PyObject *failure(const char *message) {
    PyErr_SetString(PyExc_RuntimeError, message);
    return NULL;
}

static PyObject *initialize(PyObject *module, PyObject *args) {
    State *state = PyModule_GetState(module);
    const char *user_agent;
    if (!PyArg_ParseTuple(args, "s", &user_agent))
        return failure("Wrong arguments");
    RicPool *pool = ric_init(state->endpoint, user_agent);
    if (!pool)
        return failure("Invalid runtime endpoint or user agent");
    ric_free(state->pool);
    state->pool = pool;
    Py_RETURN_NONE;
}

static PyObject *receive(RicSession *session) {
    RicEvent r;
    bool ok;
    Py_BEGIN_ALLOW_THREADS
    ok = ric_next(session, &r, true) == RIC_OK;
    Py_END_ALLOW_THREADS
    if (!ok)
        return failure("Failed to get next");

    // With Content-Length the entire body size is known. Allocate the final
    // immutable bytes object but keep it private until every byte is written.
    PyObject *payload = PyBytes_FromStringAndSize(
        r.remaining ? NULL : r.prefix.data, (Py_ssize_t)(r.prefix.len + r.remaining));
    if (!payload)
        return NULL;
    if (r.remaining) {
        char *dst = PyBytes_AsString(payload);
        memcpy(dst, r.prefix.data, r.prefix.len);
        Py_BEGIN_ALLOW_THREADS
        ok = ric_tail(session, dst + r.prefix.len, r.remaining) == RIC_OK;
        Py_END_ALLOW_THREADS
        if (!ok) {
            Py_DECREF(payload);
            return failure("Failed to get next");
        }
    }

    // s# with a null pointer produces None, matching the C++ binding.
    const RicSpan *h = r.fields;
#define FIELD(i) h[i].data, (Py_ssize_t)h[i].len
#define OPTIONAL(i) (h[i].len ? h[i].data : NULL), (Py_ssize_t)h[i].len
    PyObject *result = Py_BuildValue(
        "(O,{s:s#,s:s#,s:s#,s:K,s:s#,s:s#,s:s#,s:s#,s:s#})", payload,
        "Lambda-Runtime-Aws-Request-Id", FIELD(RIC_REQUEST_ID),
        "Lambda-Runtime-Trace-Id", OPTIONAL(RIC_TRACE),
        "Lambda-Runtime-Invoked-Function-Arn", FIELD(RIC_ARN),
        "Lambda-Runtime-Deadline-Ms", (unsigned long long)r.deadline,
        "Lambda-Runtime-Client-Context", OPTIONAL(RIC_CONTEXT),
        "Content-Type", OPTIONAL(RIC_CONTENT_TYPE),
        "Lambda-Runtime-Cognito-Identity", OPTIONAL(RIC_IDENTITY),
        "Lambda-Runtime-Aws-Tenant-Id", OPTIONAL(RIC_TENANT),
        "Lambda-Runtime-Invocation-Id", OPTIONAL(RIC_INVOCATION_ID));
#undef FIELD
#undef OPTIONAL
    Py_DECREF(payload);
    return result;
}

static PyObject *next(PyObject *module, PyObject *unused) {
    (void)unused;
    State *state = PyModule_GetState(module);
    if (!state->pool)
        return failure("Client not yet initalized");
    RicSession *session = ric_acquire(state->pool);
    PyObject *result = receive(session);
    ric_release(state->pool, session, result != NULL);
    return result;
}

static PyObject *post(PyObject *module, PyObject *args, bool error) {
    State *state = PyModule_GetState(module);
    if (!state->pool)
        return failure("Client not yet initalized");
    const char *id, *body, *inv_id, *kind = "application/json", *xray = NULL;
    const char *error_type = NULL;
    size_t len;
    if (error) {
        if (!PyArg_ParseTuple(args, "sssz|s", &id, &body, &xray, &inv_id, &error_type))
            return failure("Wrong arguments");
        len = strlen(body);
    } else {
        PyObject *bytes;
        if (!PyArg_ParseTuple(args, "sSsz", &id, &bytes, &kind, &inv_id))
            return failure("Wrong arguments");
        body = PyBytes_AsString(bytes);
        len = (size_t)PyBytes_Size(bytes);
    }

    // args keeps the immutable strings and bytes alive. No Python calls
    // happen on this thread while Rust uses their addresses.
    RicSession *session = ric_acquire(state->pool);
    bool ok;
    Py_BEGIN_ALLOW_THREADS
    ok = ric_post(session, id, body, len, kind, inv_id, xray, error_type) == RIC_OK;
    Py_END_ALLOW_THREADS
    ric_release(state->pool, session, ok);
    if (!ok)
        return failure(error ? "Failed to post invocation error"
                             : "Failed to post invocation response");
    Py_RETURN_NONE;
}

static PyObject *post_result(PyObject *module, PyObject *args) {
    return post(module, args, false);
}

static PyObject *post_error(PyObject *module, PyObject *args) {
    return post(module, args, true);
}

static void cleanup(void *module) {
    State *state = PyModule_GetState((PyObject *)module);
    if (state) {
        ric_free(state->pool);
        free(state->endpoint);
    }
}

static PyObject *checked(int code) {
    if (code != RIC_OK)
        return PyErr_Format(PyExc_RuntimeError, "Runtime API error %d", code);
    Py_RETURN_NONE;
}

static PyObject *lifecycle(PyObject *module, PyObject *args, bool restore) {
    State *state = PyModule_GetState(module);
    const char *kind=NULL, *body=NULL;
    if (!state->pool) return failure("Client not initialized");
    if (args && !PyArg_ParseTuple(args,"ss",&kind,&body)) return NULL;
    RicSession *s = ric_acquire(state->pool);
    int status;
    Py_BEGIN_ALLOW_THREADS
    status = body ? ric_lifecycle_error(s, restore, kind, body, strlen(body))
                  : ric_restore_next(s);
    Py_END_ALLOW_THREADS
    ric_release(state->pool, s, status == RIC_OK);
    return checked(status);
}

static PyObject *init_error(PyObject *m, PyObject *args) {return lifecycle(m,args,false);}
static PyObject *restore_error(PyObject *m, PyObject *args) {return lifecycle(m,args,true);}
static PyObject *restore_next(PyObject *m, PyObject *unused) {
    (void)unused;
    return lifecycle(m,NULL,true);
}

// The capsule retains its slot until GC. Temporarily clear that slot under
// the GIL to grant exclusive ownership during a blocking write.
#define STREAM_NAME "fadews.stream"
static void drop_stream(PyObject *capsule) {
    RicStream **slot = PyCapsule_GetPointer(capsule, STREAM_NAME);
    if (*slot) ric_stream_abort(*slot);
    PyMem_Free(slot);
}

static PyObject *open_stream(PyObject *module, PyObject *args) {
    const char *id,*kind,*attempt;
    if (!PyArg_ParseTuple(args,"ssz",&id,&kind,&attempt)) return NULL;
    State *state = PyModule_GetState(module);
    if (!state->pool) return failure("Client not initialized");
    RicStream **slot = PyMem_Calloc(1,sizeof(*slot));
    if (!slot) return PyErr_NoMemory();
    PyObject *capsule = PyCapsule_New(slot,STREAM_NAME,drop_stream);
    if (!capsule) {PyMem_Free(slot); return NULL;}
    RicSession *s=ric_acquire(state->pool);
    int status;
    Py_BEGIN_ALLOW_THREADS
    status=ric_stream_open(s,id,kind,attempt,slot);
    Py_END_ALLOW_THREADS
    ric_release(state->pool,s,status==RIC_OK);
    if (status!=RIC_OK) {Py_DECREF(capsule); return checked(status);}
    return capsule;
}

static RicStream **live(PyObject *capsule) {
    RicStream **slot = PyCapsule_GetPointer(capsule,STREAM_NAME);
    if (slot && !*slot) {
        failure("Stream is closed or busy");
        return NULL;
    }
    return slot;
}

static PyObject *write_stream(PyObject *m, PyObject *args) {
    (void)m;
    PyObject *capsule,*bytes;
    if (!PyArg_ParseTuple(args,"OS",&capsule,&bytes)) return NULL;
    const char *data = PyBytes_AsString(bytes);
    size_t n = (size_t)PyBytes_Size(bytes);
    RicStream **slot = live(capsule);
    if (!slot) return NULL;
    RicStream *stream = *slot;
    *slot = NULL;
    int status;
    Py_BEGIN_ALLOW_THREADS
    status=ric_stream_write(stream,data,n);
    Py_END_ALLOW_THREADS
    *slot = stream;
    return checked(status);
}

static PyObject *finish_stream(PyObject *m, PyObject *args) {
    (void)m;
    PyObject *capsule;
    const char *kind=NULL,*json=NULL;
    if (!PyArg_ParseTuple(args,"O|ss",&capsule,&kind,&json)) return NULL;
    if (kind && !json) return failure("Expected error type and JSON");
    RicStream **slot=live(capsule);
    if (!slot) return NULL;
    RicStream *stream=*slot;
    *slot=NULL;
    int status;
    Py_BEGIN_ALLOW_THREADS
    status=ric_stream_finish(stream,kind,json,json?strlen(json):0);
    Py_END_ALLOW_THREADS
    return checked(status);
}

static PyObject *abort_stream(PyObject *m, PyObject *capsule) {
    (void)m;
    RicStream **slot=live(capsule);
    if (!slot) return NULL;
    ric_stream_abort(*slot);
    *slot=NULL;
    Py_RETURN_NONE;
}

#ifdef FADEWS_JSON
#include "json.h"
#endif
static PyMethodDef methods[] = {
#ifdef FADEWS_JSON
    {"parse_json", parse_json, METH_O, NULL},
    {"parse_event", parse_event, METH_VARARGS, NULL},
#endif
    {"restore_next", restore_next, METH_NOARGS, NULL},
    {"init_error", init_error, METH_VARARGS, NULL},
    {"restore_error", restore_error, METH_VARARGS, NULL},
    {"open_stream", open_stream, METH_VARARGS, NULL},
    {"write_stream", write_stream, METH_VARARGS, NULL},
    {"finish_stream", finish_stream, METH_VARARGS, NULL},
    {"abort_stream", abort_stream, METH_O, NULL},
    {"initialize_client", initialize, METH_VARARGS, NULL},
    {"next", next, METH_NOARGS, NULL},
    {"post_invocation_result", post_result, METH_VARARGS, NULL},
    {"post_error", post_error, METH_VARARGS, NULL},
    {NULL, NULL, 0, NULL},
};

static struct PyModuleDef definition = {
    PyModuleDef_HEAD_INIT,
    .m_name = "runtime_client",
    .m_size = sizeof(State),
    .m_methods = methods,
    .m_free = cleanup,
};

PyMODINIT_FUNC PyInit_runtime_client(void) {
    PyObject *module = PyModule_Create(&definition);
    if (!module)
        return NULL;
    State *state = PyModule_GetState(module);
    const char *endpoint = getenv("AWS_LAMBDA_RUNTIME_API");
    state->endpoint = strdup(endpoint ? endpoint : "127.0.0.1:9001");
    if (!state->endpoint) {
        Py_DECREF(module);
        return PyErr_NoMemory();
    }
    return module;
}
