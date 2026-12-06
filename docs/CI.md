# CI 说明

## 当前状态：已恢复

仓库已于 2026-12-06 转为 **public**，Actions 分钟对公开仓库不限量。

**run #86**（commit `695f9bc`）：两个 job 都正常分配 runner 并跑完。

```
Build & Test:          success（12 个步骤）
Python Protocol Tests: success（8 个步骤）
Executed 348 tests, with 3 tests skipped and 0 failures
```

## 之前为什么挂（已解决，留档）

从 run #82 到 #85，两个 job **都在分配 runner 之前就失败**：

```
steps = 0
runner_name = ''
started_at == completed_at   （同一秒）
日志文件 = 0 个
```

这不是代码或 workflow 语法问题（run #79 在同一份 workflow 上通过，两次之间
`.github/` 没有改动）。原因是 **private 仓库的 Actions 额度用尽**：

| 事实 | 数值 |
|---|---|
| macOS runner 实际用时 | 151.5 分钟 → 按 **10 倍** 折算 **1,515 额度分钟** |
| Linux runner 用时 | 8.8 分钟 |
| 本仓库合计 | 约 **1,524 额度分钟** |
| 免费额度 | 2,000 分钟/月，**全账号共享** |

1,524 本身没到 2,000，但额度是整个账号共享的，同账号下别的仓库只要再用 476 分钟
就会触顶。触顶后新建的 job 立刻失败、不跑任何步骤 —— 与观察到的现象一致。

## 额度有限时的推送策略（仍然适用）

一次 macOS run 约 1.5–2 分钟真实时间，但按 10 倍计费。所以：

- **攒够一批再推**，不要每个小改动都推一次（此前 82 次 run ≈ 1,500 额度分钟）
- 纯文档改动已被 `paths-ignore` 排除：`**.md` / `docs/**` / `LICENSE`
- 空提交不会触发 run（没有文件变更 → 不匹配 events），要触发必须带真实改动

## 本地能做什么、不能做什么

| 检查 | 本地 | 说明 |
|---|---|---|
| 括号/符号配平、全角括号插值 | ✅ | `lint.py`（工作区外） |
| 结构与字段一致性 | ✅ | 同上 |
| Python 语法（py_compile） | ✅ | 有 Python 运行时 |
| **Swift 编译** | ❌ | 需要 macOS + Xcode |
| **跑单元测试** | ❌ | 同上 |

开发机是 Windows，所以 Swift 侧只能靠 CI 验证。CI 不可用期间不要声称「测试通过」。
