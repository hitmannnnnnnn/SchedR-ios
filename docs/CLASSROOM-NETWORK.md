# 空闲教室网络路径对照

## 对照来源

2026-12-09 查看用户指定的 [Alansmaolt/SchedR](https://github.com/Alansmaolt/SchedR)，固定提交 `6ae6d4ce3ad70b873c4cdd6692738880d9035c45`。对照 [Python 查询实现](https://github.com/Alansmaolt/SchedR/blob/6ae6d4ce3ad70b873c4cdd6692738880d9035c45/app/src/main/python/urp_bridge.py) 和 [Android 查询页面](https://github.com/Alansmaolt/SchedR/blob/6ae6d4ce3ad70b873c4cdd6692738880d9035c45/app/src/main/java/com/schedule/rachelding/ui/freeclassroom/FreeClassroomScreen.kt)。仅借鉴请求开销分析、缓存命中跳过等待和分阶段计时思路，没有复制该项目实现。

## 真实浏览器证据

授权 Edge 会话中通过官网节次拖选和单击，观察到 `/student/teachingResources/freeClassroom/today/<节次>?dayplus=<偏移>` 的 XHR。单节 JSON 约 30 KB，含 `spareroomObjList`、`acmcBuilding`、`acmcBuildingName`、`claroom`、容量和 `curxqm`。原始 HAR 仅保留在忽略的 build 目录，未上传原始 Cookie 或明文归属表。

这条请求返回所选节次交集，不能用一次多节交集冒充全天状态；当前 UI 需要每间教室完整格子。也观察到网页会话返回异常 `curxqm=n`，所以不能盲目替换已有校区校验。需要进一步验证东/西区、日期偏移及初始化语义后才能采用新 JSON 路径。本次保持既有、已验证的 HTML 与自选查询协议。

另一份真实综合 HAR 的传输数据：

| 页面 | 解码后的 UTF-8 字节 | 浏览器 gzip 正文字节 | 浏览器记录耗时 |
| --- | ---: | ---: | ---: |
| 今天 | 1,231,987 | 54,003 | 476 ms |
| 明天 | 3,271,120 | 119,650 | 1,012 ms |

这些是当时的浏览器数据，不能作为新版 App 真机速度承诺。它们说明服务器支持 gzip，明天页压缩后约为原正文的 3.66%。

## 本次实现

- 空教室直接复用内存会话或恢复本地 Cookie，不再先发一次课表请求探活；实际教室响应仍严格检查登录重定向。缺少凭据必须重新登录，网络超时不再被前置课表探活误判为会话失效。

- 标准库 requests 兼容层请求 `Accept-Encoding: gzip`，成功和 HTTP 错误响应均按响应头解压；未压缩正文保持兼容。损坏或不支持的压缩格式明确失败，不变成空闲结果。
- TLS 上下文按原有证书校验选项分别缓存，避免每个请求重新创建配置；不缓存、混用 Cookie 或网络连接，不更改原有证书校验策略。
- Response 的正文只解码一次，避免同一大型页面被多次转成字符串。
- 今天、明后天初始化/日期页、自选配置/分页分别记录阶段、状态、毫秒耗时和解码字节数。失败仅记错误类型，不记账号、Cookie、URL 查询参数或响应正文；不自动上传、不恢复页面原始响应排障区。
- 超时保留 TimeoutError 并指出阶段，未增加超时上限或盲目重试次数；服务器本身慢、链路故障或会话过期仍可能失败。
- 保留既有一小时缓存、缓存命中不等待网络队列、校区/日期校验和完整分页规则。

## 验证边界

Python 使用既有真实明天 HTML gzip 样本验证解压后逐字一致、解析结果相同；错误页、损坏压缩、超时和 TLS 配置隔离使用明确标注的合成输入。新增传输逻辑没有向真实学校提交账号或触发写操作。实际移动网络下的改善幅度需要安装新 IPA 验收。
