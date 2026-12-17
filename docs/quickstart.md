# 快速开始（导览）

**名词约定**：本发行版（yunxi-devflow）部署的上游服务是 **LoopForge**——下文所有"平台"均指 **LoopForge 平台**（浏览器访问的那个自托管交付服务），不是指 yunxi-devflow 本身；`provision-server`、`bootstrap-server`、`install-dev` 等**都是 yunxi-devflow 自带的脚本**，LoopForge 不提供它们，它们通过 LoopForge 的 HTTP API / 容器命令工作。

yunxi-devflow 有两个相互独立的平面，按你的角色选对应的指南：

| 平面 | 谁需要 | 用什么 | 指南 |
|---|---|---|---|
| 服务器端 | 运维部署一次，之后全团队零安装 | 浏览器访问平台（默认 `http://127.0.0.1:8090`），需求沟通、发起 run、评审交付都在网页完成 | `docs/server-quickstart.md` |
| 个人开发端 | 只在你要于本机 IDE/Agent 里开发时 | 本机 MCP（代码图谱 CBM、chrome-devtools）与团队约定技能，由安装脚本装到你自己的电脑 | `docs/dev-quickstart.md` |

两个平面的数据流各自独立、互不往来：

```
服务器链：仓库 assets/ → provision-server → 平台数据库 → run 启动时物化进一次性沙箱 → 容器销毁
本机链：  仓库 assets/ → install-dev    → 你本机的技能目录与 mcp.json → 服务你本机的 Agent 会话
```

- 平台不会向开发者本机下发任何东西；服务器 run 也明确忽略你本机的技能配置。同一台机器上不会出现重复技能。
- 资产按"运行发生在哪"分区：依赖本机 MCP 的只走本机链，依赖沙箱能力的只走平台链。分区规则与设计理由见 server-quickstart 的「资产分区规则」。

版本升级流程见 `docs/upgrading.md`。要修改或新增 `scripts/` 下的脚本（而非使用它们）时，先读 `docs/scripts.md` 的脚本清单、平台 API 语义与双平台陷阱清单。团队协作相关的平台能力盘点、外部工具（T3 Code / Orca / Hermes / OpenCodeReview）对比与接入决策见 `docs/team-collab.md`。
