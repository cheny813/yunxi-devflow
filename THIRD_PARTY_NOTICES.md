# 第三方声明

本发行版随附**未修改的开源组件**，以及本发行版自带的胶水脚本与资产。
我们不对这些组件重新编译或改牌；其原始许可证与版权声明继续有效。

## LoopForge

- 上游：https://github.com/Tencent/LoopForge
- 版权所有 (C) 2026 Tencent。保留所有权利。
- 许可证：MIT；其中第三方组件按各自条款授权（见上游 `LICENSE` 与
  `THIRD_PARTY_NOTICES.md`）。
- 本仓库纳入的内容：Compose 服务定义（`compose.yaml`，镜像 tag 按字面固定）
  与一个幂等的迁移 SQL 文件
  （`migrations/042_run_artifacts_content_mediumtext.sql`）。
  未再分发任何 Go 源码；平台从固定的上游镜像运行。

## codebase-memory-mcp

- 上游：https://github.com/DeusData/codebase-memory-mcp
- 版权所有 (c) 2025 DeusData。
- 许可证：MIT。
- 本仓库引用的内容：`versions.env` 中固定的安装器版本。二进制由每位开发者
  通过上游安装器安装；本仓库不重新分发任何二进制。

## chrome-devtools-mcp

- 上游：https://github.com/ChromeDevTools/chrome-devtools-mcp
- 版权所有 2026 The Chromium Authors。
- 许可证：BSD-3-Clause（随附原文见 `assets/vendor/chrome-devtools-mcp/LICENSE`）。
- 本仓库引用的内容：`versions.env` 中固定的 npm 包版本，以及随仓库分发的官方
  `skills/` 目录（8 个技能，原样复制，未修改）。MCP 服务端由开发者首次连接时
  通过 `npx` 从官方 npm 包获取；本仓库不重新分发其二进制或 npm 包。
- 上游原文放在 `assets/vendor/` 下，开源合规扫描默认跳过 `vendor` 目录：其中
  `set_logpoints` 的命令示例用「源文件加冒号再加行号」指定断点位置，会被扫描器的
  代码行号引用规则误判为内部文档泄漏。本仓自身脚本与配置仍全量受检。

## 其他上游

固定的平台镜像可能内含其他第三方组件，其声明随镜像提供；详情请查阅上游
发行版。
