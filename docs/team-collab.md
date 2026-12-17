# 团队 AI 协作：能力清单、工具对比与接入决策

面向"团队集体用 AI 开发"的决策文档。回答四个核心诉求在 LoopForge 平台上的落点，盘点平台能力中已接通与未接通的部分，并给出与外部工具（T3 Code / Orca / Hermes / OpenCodeReview）的对比与取舍。使用视角的部署与操作见 `server-quickstart.md`；脚本维护见 `scripts.md`。

## 1. 四个诉求 → 平台能力映射

| 诉求 | 平台落点 | 现状 |
|---|---|---|
| 个人经验团队化 | 三条资产通道各司其职：**纪律**进 server-skills（技能库）、**事实**进知识库（角色 `knowledgeBase` + 项目知识连接器）、**代码事实**进共享代码图谱（CBM 共享服务） | 技能通道已通（6 个技能自动挂载）；知识库通道已接（角色开关自动同步，知识内容待配连接器）；代码图谱已 PoC（见 server-quickstart §5） |
| 信息实时共享、防单机 LLM 各自为战 | 中心化编排本身就是答案：run 由平台驱动，节点间以 `ArtifactContract` 交付物交接，全部执行在平台沙箱而非个人机器 | 已通；节点间交付物契约可再细化（借鉴 Hermes 交接 metadata，见 §3） |
| 审批可选：关键任务人介入，不重要全程 LLM | 工作流里的 approval 节点可增删 + 权限模式（"每次确认"切"智能代批"）；`team-delivery` 的 G1–G4 即可选拨模型 | 已通；全程 LLM = 删 approval 节点 + 智能代批 + N6 fail-closed 脚本门兜底 |
| 顶级水平但不自由发挥 | 约束分层：规则（按工作流 ID 精确注入）管方向，技能管纪律，硬约束工具管范围，fail-closed 验证门管出口，权限模式管动作 | 已通；评审范围硬约束由 `open-code-review-delegate` 技能补齐（`ocr delegate preview` 的覆盖清单由 CLI 保证，不靠 prompt 自觉） |

## 2. 平台能力启用清单

盘点 `domain.AgentDefinition` 与工作流定义上**尚未接进 provision 流程**的平台能力，防止"能力在库里睡觉"：

| 能力 | 作用 | 状态 | 启用方式 |
|---|---|---|---|
| `knowledgeBase`（角色） | 绑定平台只读知识 MCP + 知识使用规则；角色只拿短令牌，凭证留在平台 | **已接通**（2026-12-16）：`team-delivery.loop.json` 五角色全开，provision 对已存在角色做能力同步（prompt 保留界面现值） | 知识内容需运维在 `Settings → 知识库` 配置连接器（外部知识源凭据） |
| `platformMcp`（角色） | 给角色发平台自有操作（issues/tasks/runs/projects）作为 MCP 工具 | 未接（起步模板用不上；跨 run 联动时再开） | 角色定义加 `"platformMcp": true`，provision 能力同步会自动翻转 |
| `mcpServers`（角色） | 绑定平台 MCP 定义（如 CBM 共享图谱） | 部分：MCP 定义可经 `--mcp-file` 下发；角色绑定未进模板 | 角色定义加 `mcpServers` 数组；CBM 服务化见 server-quickstart §5 |
| `verification`（角色） | 角色级验证门（command/manual/mr，after_execution/before_publish） | 未接（目前靠工作流脚本节点 N6 承担） | 角色定义加 `verification` 数组 |
| `hooks`（角色） | 角色级生命周期脚本（SessionStart/PreToolUse 等） | 未接 | 角色定义加 `hooks` |
| `executionRunnerId`（角色） | 指定脚本节点跑在哪个执行器 | 未接（单执行器场景无感） | 项目先建 runner，角色定义引用 |
| 工作流 `notifications` | run/节点通知到 IM | 未接 | 工作流定义加 `notifications`（需通知渠道配置） |
| 工作流 `requirements` | 声明能力需求（Git 凭据、MCP），引导成员配置 | 未接（N8 PR 交付接入时一并做） | 工作流定义加 `requirements` |
| 知识连接器（项目） | 知识库内容源（外部 wiki/文档凭据） | 未接 | 平台界面 `Settings → 知识库` 配置，属运维凭证决策 |

## 3. 外部工具对比（截至 2026-12，公开资料）

先分层再对比：**T3 Code / Orca / Hermes 是"BYO 订阅的 Agent 工作台"**（服务个人或小队指挥多个 Agent），**LoopForge 是"中心化交付管线"**（平台编排、审批关口、资产下发、经验沉淀为共享资产）。团队经验要沉淀到所有人共享的地方——这在工作台形态里落在个人机器的 MEMORY.md/会话里，在平台形态里落在数据库与资产目录里，这是层级的差异，不是功能多寡。

| 维度 | T3 Code | Orca | Hermes Agent | OpenCodeReview | LoopForge |
|---|---|---|---|---|---|
| 定位 | 多 Agent CLI 的统一控制台 | 并行编码开发环境（Git worktree × 任务） | 自主长期运行的多 Agent 运行时 | 评审专用流水线（CLI/Action/Skill） | 团队交付平台（LOOP 工作流） |
| 经验沉淀 | 会话检查点回滚 | SOUL.md/MEMORY.md 明文记忆 | 自进化技能 + 持久记忆（最强） | 评审规则文件（rule.json） | 规则/技能/知识库三通道（团队共享） |
| 实时共享 | 线程委派 | worktree 并行 + Bot Group | Kanban 跨进程任务板 | — | 平台编排 + 交付物交接 + 共享图谱 |
| 人工审批 | 无独立模型 | Bot 停等"Needs you" | `kanban_request_review` + 3 次失败熔断 | — | approval 节点 + 权限模式（最完整） |
| 防自由发挥 | 权限模式 | 明文红线 | `--completion-contract`（检查全绿才能结卡） | **评审范围/覆盖由 CLI 硬约束** | 规则绑定 + fail-closed 验证门 + 权限模式 |
| 许可 | MIT | MIT | MIT | Apache-2.0 | — |
| 与本仓关系 | 不引入 | 不引入（Bot 触发形态等 N8 接通后由平台等价承担） | 不引入（记忆在个人侧，方向相反）；借鉴交接 metadata 契约 | **已引入 delegation 技能** | 本体 |

取舍要点：

- **不引入 T3/Orca/Hermes 作为运行时**——它们让"每个 LLM 各自为战"更严重（各自本机、各自记忆），与平台化方向相反。
- **借鉴清单**：Hermes 的交接 metadata（changed_files / verification / blocking_reason）可丰富节点间 `ArtifactContract`；Hermes 的"检查全绿才能结卡"与 N6 fail-closed 同思想，验证我们的选择；Orca 的 Bot 触发形态等 N8 PR 交付接通后由平台等价承担；OCR 的 delegation 硬约束已直接接入。

## 4. OpenCodeReview 引入记录与 MCP 问答

**引入方式**：`assets/server-skills/open-code-review-delegate/`（原样取自 alibaba/open-code-review v1.14.14，Apache-2.0）。机制已验证：`ocr delegate preview` 在真实仓库输出硬约束的评审文件清单（含排除原因）；provision 已把技能挂到 `team-delivery` 全部角色。`ocr` CLI 安装：`npm install -g @alibaba-group/open-code-review`（要求 Git ≥ 2.41；低版本仅警告可用）。服务器侧已安装并验证（Linux 服务器 `npm install -g` 装到 `/usr/local/bin/ocr`，`ocr delegate preview` 在带未提交改动的 git 仓库正确列出评审文件清单）；delegation 模式里 `ocr` 由执行器在沙箱内按技能说明使用，宿主侧这份安装供运维手工复核与 run 外评审使用。

**是否需要建 MCP？不需要。** 三个理由：

1. delegation 模式里 `ocr` 是**执行器自己在沙箱里跑的 CLI 命令**（技能即说明书），不是跨进程要调的服务——MCP 通道留给"多角色共享同一个服务实例"的场景（如 CBM 代码图谱）。
2. OCR 自带的 `internal/mcp` 是 MCP **客户端**（它的原生评审 agent 消费外部 MCP 工具），不是服务端，无法像 CBM 那样桥接给平台。
3. 评审的输入是 run 工作区的 git diff，天然就在沙箱本地，中间加一层 http MCP 只会增加凭证与网络面。

后续接入 native 模式（OCR 自带模型端点、PR 内联评论）时，走其 GitHub Action 形态配 `llm_url/token/model` 即可，仍不需要 MCP。

## 5. run 沙箱探测结论（2026-12-16）

用一次性工作流 `ocr-probe`（纯脚本节点：探测 git/node/npm/ocr 版本 + npm 安装 ocr + git 仓库自检）做了 run 级探测，**Windows 本机结论：docker 沙箱不可用**，run 在节点启动阶段即失败：

```
bind docker workspace after checkout: docker create: exit status 1:
invalid mount config for type "bind": bind source path does not exist:
/workspace/workspaces/.loopforge-git-helpers/<hash>
```

**根因（两级）**：

1. **compose 别名挂载破坏 docker 沙箱 bind 链路（已在 compose.yaml 修复）**。LoopForge 平台进程用 docker CLI 创建沙箱容器时，把"自己看到的工作区路径"直接传给 daemon 做 bind 挂载（`--mount type=bind,src=<工作区根>/.loopforge-git-helpers/<hash>`）。daemon 在**宿主侧**解析该路径，因此容器内路径必须与宿主一致。上游 compose 用同路径挂载（`${LOOPFORGE_DATA_DIR}:${LOOPFORGE_DATA_DIR}`）保证这一点；本仓 compose 曾改为别名挂载（`${LOOPFORGE_DATA_DIR}:/workspace`），导致 daemon 找不到 `/workspace/...`。现引入 `LOOPFORGE_DATA_DIR_IN_CONTAINER` 变量：默认与宿主同路径（Linux/macOS 上 docker 沙箱可用），Windows 宿主由 configure 显式设为 `/workspace`（挂载目标必须是 POSIX 路径，无法同路径）。
2. **Windows Docker Desktop 不在 LoopForge 支持矩阵**（官方 compose 安装器仅支持 Linux x86_64/arm64 与 macOS Docker Desktop）。即使修好挂载形状，Windows 本机的 daemon 也无法解析 Linux 风格容器路径，且首个探测 run 的沙箱镜像构建曾卡死超 1 小时（工具链下载无进展）。**run 级 OCR 验证（沙箱内 git/node/npm/ocr 全链路）应在 Linux 服务器部署后执行**（服务器已部署，宿主侧 `ocr` 已安装并验证，见第 4 节；run 级沙箱验证待做）。`ocr-probe` 是当时在平台 UI 里临时创建的一次性探测工作流，**未随发行版交付**（`assets/loops/` 只有 team-delivery，清空数据卷重建后即消失）；需要复用时按上文描述在网页 UI 重建（纯脚本节点：探测 git/node/npm/ocr 版本 + npm 安装 ocr + git 仓库自检）。
