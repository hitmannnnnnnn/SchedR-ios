#include "PyBridgeC.h"

// framework 风格包含：依赖 FRAMEWORK_SEARCH_PATHS 指向 Frameworks/，
// 直接写 <Python.h> 会找不到（Headers 目录不在 header search path 上）。
#include <Python/Python.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int g_started = 0;
static char g_error[4096];

static void clear_error(void) {
    g_error[0] = '\0';
}

static void set_error(const char *message) {
    if (!message) message = "unknown error";
    strncpy(g_error, message, sizeof(g_error) - 1);
    g_error[sizeof(g_error) - 1] = '\0';
}

/// 把当前 Python 异常取成字符串存进 g_error，并清掉异常状态。
static void capture_error(void) {
    clear_error();
    if (!PyErr_Occurred()) return;

    PyObject *type = NULL, *value = NULL, *traceback = NULL;
    PyErr_Fetch(&type, &value, &traceback);
    PyErr_NormalizeException(&type, &value, &traceback);

    PyObject *text = PyObject_Str(value ? value : Py_None);
    if (text) {
        const char *utf8 = PyUnicode_AsUTF8(text);
        if (utf8) set_error(utf8);
        Py_DECREF(text);
    } else {
        set_error("python raised an exception (no message)");
        PyErr_Clear();
    }

    Py_XDECREF(type);
    Py_XDECREF(value);
    Py_XDECREF(traceback);
}

/// 按 "s:" / "i:" / "b:" 前缀构造 Python 对象；失败返回 NULL。
static PyObject *build_argument(const char *spec) {
    if (spec == NULL) return PyUnicode_FromString("");
    if (spec[0] != '\0' && spec[1] == ':') {
        switch (spec[0]) {
            case 'i': return PyLong_FromLong(strtol(spec + 2, NULL, 10));
            case 'b': return PyBool_FromLong(strtol(spec + 2, NULL, 10) != 0 ? 1 : 0);
            case 's': return PyUnicode_FromString(spec + 2);
            default: break;
        }
    }
    return PyUnicode_FromString(spec);
}

/// 构造 (module, function) 并调用，返回新建引用；失败返回 NULL 且已记录错误。
static PyObject *invoke(const char *module, const char *function,
                        const char *const *args, int argCount) {
    PyObject *mod = PyImport_ImportModule(module);
    if (mod == NULL) {
        capture_error();
        return NULL;
    }

    PyObject *fn = PyObject_GetAttrString(mod, function);
    Py_DECREF(mod);
    if (fn == NULL) {
        capture_error();
        return NULL;
    }
    if (!PyCallable_Check(fn)) {
        char buffer[512];
        snprintf(buffer, sizeof(buffer), "%s.%s 不是可调用对象", module, function);
        set_error(buffer);
        Py_DECREF(fn);
        return NULL;
    }

    PyObject *tuple = PyTuple_New(argCount);
    if (tuple == NULL) {
        capture_error();
        Py_DECREF(fn);
        return NULL;
    }
    for (int i = 0; i < argCount; i++) {
        PyObject *item = build_argument(args ? args[i] : "");
        if (item == NULL) {
            capture_error();
            Py_DECREF(tuple);
            Py_DECREF(fn);
            return NULL;
        }
        PyTuple_SET_ITEM(tuple, i, item);  // 偷引用
    }

    PyObject *result = PyObject_CallObject(fn, tuple);
    Py_DECREF(tuple);
    Py_DECREF(fn);

    if (result == NULL) {
        capture_error();
        return NULL;
    }
    return result;
}

int schedr_py_start(const char *home, const char *pythonPath) {
    if (g_started) return 0;
    clear_error();

    if (home && home[0] != '\0') setenv("PYTHONHOME", home, 1);
    if (pythonPath && pythonPath[0] != '\0') setenv("PYTHONPATH", pythonPath, 1);
    // 不写 .pyc（iOS 沙箱里写盘会污染签名目录，也没必要）
    setenv("PYTHONDONTWRITEBYTECODE", "1", 1);

    Py_InitializeEx(0);
    if (!Py_IsInitialized()) {
        set_error("Py_InitializeEx 失败");
        return -1;
    }
    // 释放主线程持有的 GIL，之后统一用 PyGILState_Ensure/Release
    PyEval_SaveThread();
    g_started = 1;
    return 0;
}

const char *schedr_py_version(void) {
    return Py_GetVersion();
}

int schedr_py_selftest(void) {
    if (!g_started) {
        set_error("解释器未启动");
        return -1;
    }
    PyGILState_STATE gil = PyGILState_Ensure();
    clear_error();
    int rc = PyRun_SimpleString(
        "import json, hashlib, base64, urllib.request, urllib.parse, ssl, http.cookiejar\n");
    PyGILState_Release(gil);
    if (rc != 0) set_error("stdlib 自检失败（见控制台输出）");
    return rc;
}

const char *schedr_py_last_error(void) {
    return g_error;
}

char *schedr_py_call(const char *module, const char *function,
                     const char *const *args, int argCount) {
    if (!g_started) {
        set_error("解释器未启动");
        return NULL;
    }
    PyGILState_STATE gil = PyGILState_Ensure();
    clear_error();

    char *output = NULL;
    PyObject *result = invoke(module, function, args, argCount);
    if (result != NULL) {
        PyObject *text = NULL;
        if (PyUnicode_Check(result)) {
            text = result;
            Py_INCREF(text);
        } else if (PyBool_Check(result)) {
            text = PyUnicode_FromString(result == Py_True ? "true" : "false");
        } else if (result == Py_None) {
            text = PyUnicode_FromString("");
        } else {
            text = PyObject_Str(result);
        }

        if (text == NULL) {
            capture_error();
        } else {
            const char *utf8 = PyUnicode_AsUTF8(text);
            if (utf8 != NULL) {
                size_t length = strlen(utf8);
                output = (char *)malloc(length + 1);
                if (output != NULL) memcpy(output, utf8, length + 1);
            } else {
                capture_error();
            }
            Py_DECREF(text);
        }
        Py_DECREF(result);
    }

    PyGILState_Release(gil);
    return output;
}

unsigned char *schedr_py_call_bytes(const char *module, const char *function,
                                    const char *const *args, int argCount,
                                    size_t *outLength) {
    if (outLength) *outLength = 0;
    if (!g_started) {
        set_error("解释器未启动");
        return NULL;
    }
    PyGILState_STATE gil = PyGILState_Ensure();
    clear_error();

    unsigned char *output = NULL;
    PyObject *result = invoke(module, function, args, argCount);
    if (result != NULL) {
        if (!PyBytes_Check(result)) {
            set_error("返回值不是 bytes");
        } else {
            Py_ssize_t length = PyBytes_GET_SIZE(result);
            const char *raw = PyBytes_AS_STRING(result);
            output = (unsigned char *)malloc((size_t)length);
            if (output != NULL) {
                memcpy(output, raw, (size_t)length);
                if (outLength) *outLength = (size_t)length;
            }
        }
        Py_DECREF(result);
    }

    PyGILState_Release(gil);
    return output;
}

void schedr_py_free(void *pointer) {
    free(pointer);
}

void schedr_py_shutdown(void) {
    if (!g_started) return;
    PyGILState_STATE gil = PyGILState_Ensure();
    Py_FinalizeEx();
    PyGILState_Release(gil);
    g_started = 0;
}
