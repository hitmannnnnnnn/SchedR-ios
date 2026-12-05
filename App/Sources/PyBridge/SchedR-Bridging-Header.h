#ifndef SCHEDR_BRIDGING_HEADER_H
#define SCHEDR_BRIDGING_HEADER_H

// 让 Swift 能看到 PyBridgeC.c 导出的 C 接口。
// Swift 不直接引 Python 头文件，所有 CPython 交互都收在 C 层里，
// 这样 PyBridge.swift 的编译不依赖 <Python.h> 是否可解析。
#import "PyBridgeC.h"

#endif /* SCHEDR_BRIDGING_HEADER_H */
