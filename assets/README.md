# assets/ 目录分区说明

本目录是团队资产的**单一真相源**。按"运行发生在哪"分两个平面，互不混用（"平台"指 LoopForge——yunxi-devflow 部署的上游交付服务；本目录与脚本都是 yunxi-devflow 自带的）：

| 目录 | 归属 | 谁消费 | 如何到达 |
|---|---|---|---|
| `loops/` | 服务器 | 平台工作流引擎 | 运维在网页 UI 手工导入（见 `docs/server-quickstart.md` 第 3 节） |
| `rules/` | 服务器 | run 沙箱（工作流全局规则） | `provision-server` 下发到平台数据库 |
| `server-skills/` | 服务器 | run 沙箱（挂到角色 skills 清单） | `provision-server` 下发并自动挂载 |
| `mcp/` | 服务器 | run 沙箱（平台数据库里的 MCP 定义） | `bootstrap-server` 默认下发 `mcp/server-mcps.json`（空数组=不下发条目） |
| `skills/` | 个人开发端 | 你本机 IDE/Agent 的会话 | `install-dev` 复制到本机技能目录 |
| `vendor/` | 个人开发端 | 你本机 IDE/Agent 的会话 | `install-dev` 复制到本机技能目录 |

分区纪律：依赖**本机 MCP**（代码图谱、chrome-devtools）的资产只进 `skills/` 与 `vendor/`，下发到服务器只会制造死技能；依赖**沙箱能力**（内建浏览器、平台下发的 MCP）的资产只进 `server-skills/`。同一个资产不要在两边各维护一份内容，真相源始终在本目录。

`loops/` 的特殊性：导入平台后，流程的日常修改在网页 UI 里进行（平台数据库成为运行真相）；本目录里的 `.loop.md` 是发行版的起步蓝图，随版本更新。

服务器端与个人开发端的完整说明分别见 `docs/server-quickstart.md` 与 `docs/dev-quickstart.md`。
