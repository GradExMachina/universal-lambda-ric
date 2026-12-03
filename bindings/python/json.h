// SPDX-License-Identifier: Apache-2.0
extern PyObject *fadews_decode_py(const char *, size_t, const char *, size_t);

PyObject *fadews_none(void) { Py_RETURN_NONE; }

PyObject *fadews_python_loads(const char *s, Py_ssize_t n) {
    PyObject *json = PyImport_ImportModule("json");
    if (!json) return NULL;
    PyObject *result = PyObject_CallMethod(json, "loads", "y#", s, n);
    Py_DECREF(json);
    return result;
}

static PyObject *decode(PyObject *body, PyObject *ctx) {
    if (!PyBytes_Check(body) || (ctx && !PyBytes_Check(ctx))) {
        PyErr_SetString(PyExc_TypeError, "Expected bytes");
        return NULL;
    }
    PyObject *v = fadews_decode_py(PyBytes_AsString(body), PyBytes_Size(body),
                                    ctx ? PyBytes_AsString(ctx) : NULL, ctx ? PyBytes_Size(ctx) : 0);
    if (!v && !PyErr_Occurred())
        PyErr_SetString(PyExc_ValueError, "Invalid JSON or event context");
    return v;
}

static PyObject *parse_json(PyObject *self, PyObject *body) {
    (void)self;
    return decode(body, NULL);
}

static PyObject *parse_event(PyObject *self, PyObject *args) {
    (void)self;
    PyObject *body, *ctx;
    if (!PyArg_ParseTuple(args, "SS", &body, &ctx)) return NULL;
    return decode(body, ctx);
}
