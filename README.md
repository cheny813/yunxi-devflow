# yunxi-devflow

[![Docker](https://img.shields.io/badge/Docker-Compose-blue)](docs/server-quickstart.md)
[![LoopForge](https://img.shields.io/badge/LoopForge-0.4.5-brightgreen)](versions.env)
[![CBM](https://img.shields.io/badge/CBM--MCP-0.13.0-blueviolet)](versions.env)
[![chrome-devtools-mcp](https://img.shields.io/badge/chrome--devtools--mcp-1.16.0-orange)](versions.env)
[![Shell](https://img.shields.io/badge/Shell-Bash%20%2B%20PowerShell-yellow)](#验证)
[![License](https://img.shields.io/badge/License-MIT-blue)](LICENSE)

**yunxi-devflow —— 把编程 Agent 装进工程化交付流水线，让每一段需求都沿可验证的工程轨道抵达 PR。**

yunxi-devflow 是**面向编程领域**的自托管 AI 协作交付平台发行版：一条命令完成"起平台 → 导入编码交付工作流 → 预置角色与纪律技能"，团队成员零安装，浏览器打开即用。编程 Agent 在 Docker 沙箱里检出仓库、理解需求、写代码、跑测试、提交 PR；沙箱外的角色、检查点与全程留痕由平台本体 LoopForge 负责（官方执行器：CodeBuddy、Codex、Claude Code、OpenCode、Cursor CLI、Antigravity、Kimi Code、Pi、DeepSeek Harness、ZCode），本发行版固定其版本（0.4.5）并补齐纪律资产与运维脚本。

面向团队真实工作，发行版开箱内置**四道人工关口的编码交付工作流**（G1–G4：需求、方案、评审与验收始终由人裁决）、六项工程纪律技能（TDD、完成前验证、独立评审、浏览器验证、代码精炼、OpenCodeReview 评审委派）按角色自动注入每一次 run，CBM 代码知识图谱以共享服务形态供全部 run 复用——为团队补齐「流程 · 纪律 · 评审 · 图谱」四件交付基础设施。

> **版本基线**：上游版本全部固定于 `versions.env`（单一真相源）——LoopForge 0.4.5 / CBM 0.13.0 / chrome-devtools-mcp 1.16.0 / MySQL 8.4。本仓库只包含集成胶水、配置与团队资产——不 fork 上游源码，也不重新构建镜像，升级就是改版本号。下文所有"平台"均指本发行版部署的上游服务 **LoopForge**（`platform` 容器）；`scripts/` 下的 `configure`、`doctor`、`devflow`、`install-dev`、`provision-server`、`bootstrap-server` 都是 yunxi-devflow 自带的脚本，LoopForge 不提供它们。

## 为什么选择 yunxi-devflow

直接给团队装一个 AI 平台，通常止步于此：每人各自摸索配置，代理行为无纪律约束，交付质量全凭运气。本发行版把"能用"补齐到"敢用在工作里"：

- **流程有闸门**：起步 LOOP `team-delivery` 是一条 11 节点工作流——需求澄清、方案设计、实现、测试、交付汇报，G1–G4 四道人工关口卡在需求、方案、评审与验收上，AI 只在其节点内干活，关键裁决始终由人做。
- **纪律进沙箱**：TDD、完成前验证、独立评审、浏览器验证等六项纪律技能随角色自动注入每一次 run（挂在角色 skills 清单，没有全局旁路），代理读的是和执行器同一套说明书。
- **评审有硬约束**：`open-code-review-delegate` 技能（OpenCodeReview v1.14.14 delegation 模式）由 CLI 保证评审覆盖清单与排除原因，不靠 prompt 自觉；`ocr delegate preview` 的输出已在真实仓库验证。
- **知识图谱共享**：CBM 代码图谱以宿主桥共享服务形态暴露给所有 run 的沙箱（索引一次、多 run 复用），五个角色全部预置，化解"每沙箱冷启动索引风暴"。
- **供应链可审查**：上游版本全部固定（无 `latest`、无本地构建），升级就是改版本号；`check-versions` 护栏防止漂移。

## 快速开始

Linux / macOS（Bash）：

```bash
git clone <本仓库地址> yunxi-devflow && cd yunxi-devflow
bash scripts/devflow.sh init          # 自检 → 生成密钥 → 起平台 → 预置账号与资产；交互询问项目 ID，回车取默认 devflow-team
```

Windows（PowerShell 5.1+）：

```powershell
git clone <本仓库地址> yunxi-devflow; cd yunxi-devflow
.\scripts\devflow.ps1 init
```

`init` 会按依赖顺序完成 `doctor` 自检、`configure` 生成密钥、`compose up` 起栈、导入起步 LOOP 并创建项目、`bootstrap-server` 完成管理员创建与资产预置，任何一步失败即中止并指出卡在哪步。也可以分步执行（每步幂等、可重跑）：

```bash
bash scripts/doctor.sh                       # 环境自检
bash scripts/configure.sh                    # 幂等生成本地密钥写入 .env
docker compose --profile platform up -d
bash scripts/bootstrap-server.sh --project devflow-team --project-name 云溪交付演示
```

完成后浏览器打开 **http://127.0.0.1:8090**，用管理员账号 `devflow-admin` 登录（初始密码随文档公开，正式使用前务必修改；忘了密码重跑 `bootstrap-server` 即轮换回环境变量里的值）。发起第一个 run：项目页选择起步 LOOP，填一段需求，代理就会沿 N1→N7 走完交付流程，在四道关口停下来等人确认。

前置条件：Git、Docker Engine 与 Compose 插件；Linux 另需 Node.js（预置脚本与 MCP 桥依赖）。部署到服务器供团队访问时把 `.env` 里 `LOOPFORGE_BIND` 改为 `0.0.0.0` 并置于 HTTPS 反向代理之后；中国大陆服务器的镜像拉取、MCP 桥常驻化等实战排障条目见 `docs/server-quickstart.md` 与 `assets/mcp/README.md`。

## 你得到什么

| 组件 | 作用 |
|---|---|
| `compose.yaml` + `versions.env` | 平台服务栈（platform + MySQL），上游版本固定、单一真相源 |
| 编程 Agent 执行器 | 沙箱内干活的编程 Agent CLI——官方支持 CodeBuddy、Codex、Claude Code、OpenCode、Cursor CLI、Antigravity、Kimi Code、Pi、DeepSeek Harness、ZCode，沙箱外的角色、检查点与留痕由平台接管 |
| `assets/loops/team-delivery.loop.md/.json` | 起步交付 LOOP：5 角色（澄清/方案/实现/评审/汇报）+ 11 节点 + G1–G4 人工关口，机器可读版可经 API 导入 |
| `assets/server-skills/`（6 项） | TDD、完成前验证、独立评审、浏览器验证、代码精炼、OpenCodeReview 评审委派——纯流程纪律，全部面向沙箱内真实可用能力编写 |
| `assets/rules/` | 工作流全局规则，脚本自动绑定精确 LOOP ID 后按工作流注入 run |
| `assets/mcp/server-mcps.json` + 宿主桥 | `cbm-graph`（9750，代码知识图谱共享服务）与 `chrome-devtools`（9751，深度前端调试），随 `bootstrap-server` 默认下发，systemd 常驻示例见 `assets/mcp/README.md` |
| `devflow` 统一入口 | 子命令直达（`init` / `teardown` / `doctor` / `install-dev` / `install-cbm` / `bootstrap-server` / …）或交互菜单；`teardown --purge-data` 一键重置 |
| 运维与协作文档 | 服务器部署指南、个人开发端指南、团队协作与 OCR 接入记录、脚本手册——含真实部署验证过的排障条目 |

## 两个平面，互不依赖

- **服务器端**（团队协作核心，成员零安装）：本 README 的主体。见 `docs/server-quickstart.md`。
- **个人开发端**（可选）：把 CBM MCP 与 Chrome DevTools 官方技能装进开发者的 IDE（`devflow install-dev` / `install-cbm`），与本机仓库配合工作。见 `docs/dev-quickstart.md`。

沙箱里能用什么、开发者本机能用什么按依赖分区，两边的技能/规则/MCP 互不覆盖、互不注入——同一台机器上永远不会出现重复技能，服务器 run 也明确忽略个人本机配置。

## 这不是什么

- 不是面向公网的多租户服务。平台的 Docker socket 模型仅适用于可信团队；请置于 HTTPS 与访问控制之后。
- 不替代任何一个上游项目。功能特性请阅读它们的文档。

## 目录结构

| 路径 | 用途 |
|---|---|
| `versions.env` | 上游固定版本的单一真相源 |
| `compose.yaml` | 纳入并固定版本的平台服务栈（platform + MySQL） |
| `migrations/` | 一个幂等的上游迁移 SQL 文件 |
| `scripts/` | `devflow` 统一入口、配置、自检、安装、漂移检查（`.sh` 与 `.ps1` 双版本） |
| `assets/loops/` | 起步交付 LOOP 模板 |
| `assets/skills/` | 团队代码图谱约定技能 |
| `assets/server-skills/` | 下发到平台的纪律技能（沙箱内运行） |
| `assets/vendor/` | 随仓库分发的 Chrome DevTools 官方技能（原样复制） |
| `assets/rules/` | 平台承载的工作流规则 |
| `assets/mcp/` | 平台侧 MCP 清单与宿主桥部署说明 |
| `docs/` | 服务器/开发端/总览/升级/协作与脚本手册 |
| `tests/` | Shell 契约测试 |
| `THIRD_PARTY_NOTICES.md` | 上游许可证与版权声明 |

## 文档导航

| 文档 | 何时读 |
|---|---|
| `docs/quickstart.md` | 想要三分钟总览 |
| `docs/server-quickstart.md` | 部署与运维这套平台（含账号、故障排查、CBM 共享服务结论） |
| `docs/dev-quickstart.md` | 给个人开发机装 MCP 与技能 |
| `docs/upgrading.md` | 升级上游版本 |
| `docs/team-collab.md` | 团队协作语义与 OpenCodeReview 接入记录 |
| `docs/scripts.md` | 每个脚本的参数与行为 |
| `assets/mcp/README.md` | 宿主侧 MCP 桥的启动、常驻化与排障 |

## 验证

所有运维脚本与测试都提供 Bash 与 PowerShell 双版本，两套测试断言相同的契约，可任选其一或都跑：

```bash
bash tests/run.sh          # 或 .\tests\run.ps1
```

## 许可证

MIT。见 `LICENSE` 与 `THIRD_PARTY_NOTICES.md`。

## 致谢

- **LoopForge**（镜像 `ghcr.io/tencent/loopforge`）— 自托管 AI 协作交付平台，本发行版的平台本体
- [codebase-memory-mcp](https://github.com/DeusData/codebase-memory-mcp) — 代码知识图谱 MCP（`cbm-graph` 共享服务的本体）
- [chrome-devtools-mcp](https://github.com/ChromeDevTools/chrome-devtools-mcp) — 深度前端调试 MCP，其官方技能随 `assets/vendor/` 分发
- [OpenCodeReview](https://github.com/alibaba/open-code-review) — 评审委派技能与 `ocr` CLI 的上游（`assets/server-skills/open-code-review-delegate/`，Apache-2.0）
- [supergateway](https://www.npmjs.com/package/supergateway) — 宿主侧 stdio → Streamable HTTP 的 MCP 桥
- [Playwright](https://github.com/microsoft/playwright) — 沙箱内建浏览器 MCP 与宿主 chrome-devtools 桥的浏览器二进制
