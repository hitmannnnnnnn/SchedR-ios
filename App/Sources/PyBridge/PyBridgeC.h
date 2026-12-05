#ifndef SCHEDR_PYBRIDGE_C_H
#define SCHEDR_PYBRIDGE_C_H

#include <stddef.h>

/// 启动解释器。home 是 PYTHONHOME（标准库所在），pythonPath 追加到 sys.path。
/// 成功返回 0。
int schedr_py_start(const char *home, const char *pythonPath);

/// CPython 版本串，例如 "3.12.x (main, ...)"。未初始化时也安全。
const char *schedr_py_version(void);

/// 自检：尝试 import 一批 stdlib 模块，全部成功返回 0。
int schedr_py_selftest(void);

/// 最近一次失败的说明（UTF-8）。没有错误时为空串。
const char *schedr_py_last_error(void);

/// 调用 module.function(*args)，返回值统一转成 UTF-8 字符串。
///
/// args 里每个元素带类型前缀：
///   "s:xxx" → str，"i:42" → int，"b:1" → bool，其它 → 按 str 处理。
/// 返回 malloc 出来的字符串，调用方用 schedr_py_free 释放；失败返回 NULL。
char *schedr_py_call(const char *module, const char *function,
                     const char *const *args, int argCount);

/// 同上，但返回 bytes（用于验证码 JPEG）。
unsigned char *schedr_py_call_bytes(const char *module, const char *function,
                                    const char *const *args, int argCount,
                                    size_t *outLength);

void schedr_py_free(void *pointer);

/// 关掉解释器（测试用；正常 App 生命周期内不调用）。
void schedr_py_shutdown(void);

#endif /* SCHEDR_PYBRIDGE_C_H */
