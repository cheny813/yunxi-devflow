# 固定上游版本的升级

上游组件按固定版本消费。升级是一次有意为之、可审查的版本变更——绝不在启动时自动拉取。本篇"平台"指上游 **LoopForge**（本发行版部署的交付服务）。

## 升级 LoopForge 平台

1. 阅读目标版本的上游发布说明。
2. 编辑 `versions.env`：设置 `LOOPFORGE_VERSION`。
3. 编辑 `compose.yaml`：更新每一处 `ghcr.io/tencent/loopforge:<tag>`（共两处：服务镜像与 `AGENTFLOW_ISOLATED_IMAGE`），必要时更新 MySQL tag。保持 `mysql:<tag>` 与 `MYSQL_VERSION` 一致。
4. 如果上游新增了必需的迁移 SQL 文件，按上游说明将其纳入 `migrations/` 并添加对应服务。
5. 运行版本护栏——必须输出“版本校验：通过”：Linux / macOS 用 `bash scripts/check-versions.sh`；Windows 用 `powershell -ExecutionPolicy Bypass -File .\scripts\check-versions.ps1`。
6. 运行契约测试——所有测试必须通过：Linux / macOS 用 `bash tests/run.sh`；Windows 用 `powershell -ExecutionPolicy Bypass -File .\tests\run.ps1`。
7. 在预发主机上：先 `docker compose --profile platform pull`，再 `docker compose --profile platform up -d`，并验证健康检查。

不要同时升级多个上游；先升级一个、验证通过，再升级另一个。

## 升级代码智能 MCP

1. 编辑 `versions.env`：设置 `CBM_VERSION`。
2. 阅读上游变更日志中的破坏性变更。如果协调层发生变化，所有同事必须在同一维护窗口升级（运行时会拒绝混用版本）。
3. 每位开发者重新运行固定版本的上游安装器，并重启 IDE。

## 升级浏览器调试 MCP

1. 编辑 `versions.env`：设置 `CHROME_DEVTOOLS_MCP_VERSION`（当前 `1.16.0`）。
2. 阅读上游 https://github.com/ChromeDevTools/chrome-devtools-mcp 的发布说明，确认工具与技能有无破坏性变更。
3. 把新版官方 `skills/` 与 `LICENSE` 同步到 `assets/vendor/chrome-devtools-mcp/`，保持随仓库分发的内容与固定版本一致。
4. 把 `tests/test_versions_and_config.sh` 与 `.ps1` 中的 pin 断言更新为新版本；行为测试从 `versions.env` 动态读取期望值，无需改动。
5. 运行契约测试（`bash tests/run.sh` 或 `tests/run.ps1`），确认全部通过。
6. 每位开发者重新运行 `install-dev` 脚本并重启 IDE：脚本会把 `npx` 的固定版本更新到新值，同时保留 `mcp.json` 中已有的其它服务器条目。

## 回滚

Compose 数据存放在命名卷中；版本回滚就是反向做一次版本变更再执行 `up -d`，验证步骤相同。任何涉及 schema 变更的升级前，请保留数据库备份。`.env` 中的密钥不会因版本变更而轮换。

## 离线主机

在联网主机上用平台官方的镜像导出命令导出固定版本镜像，传输归档文件，在目标主机加载，然后在启动前于 `.env` 中设置离线标志。具体命令由上游平台文档给出；本发行版中的固定 tag 是要导出哪些镜像的唯一依据。
