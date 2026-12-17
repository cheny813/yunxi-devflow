# server-skills：服务器端技能（随发行版预置）

本目录里的技能由 `provision-server` 下发到 LoopForge 平台并自动挂载到项目角色，供 run 沙箱内的执行器使用。**只收"纯流程纪律"类内容**——不依赖任何本机 MCP（代码图谱、chrome-devtools 在沙箱里不存在），只依赖沙箱自带的通用工具（文件、shell、内建浏览器）。

| 技能 | 内容 |
|---|---|
| `browser-verification` | 沙箱内建浏览器的 Web 验证约定（截图证据、控制台检查） |
| `tdd-discipline` | 测试驱动开发完整纪律（RED→GREEN→REFACTOR、合理化借口对照、红旗清单） |
| `verification-discipline` | 完成前验证（证据先于断言：测试/构建/需求对照的闸门函数） |
| `code-review-discipline` | 独立评审的请求方式（5 维度量规、高置信度闸门）与接收方式（先核验再落实、反表演性认同） |
| `code-simplifier` | 行为不变前提下的代码精炼规则 |
| `open-code-review-delegate` | 用 `ocr` CLI 的 delegation 模式做评审：文件范围/规则解析/覆盖清单由 CLI 硬约束，分析由执行器完成，输出结构化评论（severity 分级 + 覆盖率）。前置：run 沙箱内需 `ocr` CLI（技能含缺失时经 npm 安装的指引）与 Git 仓库 |

来源：`tdd-discipline`、`verification-discipline`、`code-review-discipline` 改编自开源工程纪律技能集 superpowers（MIT 许可），按 run 沙箱语境做了措辞适配（如"合作伙伴"改为"关口负责人"）并移除了对本机技能生态的交叉引用。`open-code-review-delegate` 原样取自 alibaba/open-code-review（Apache-2.0，`skills/open-code-review-delegate`），未做内容改动。

## 约束（由平台 API 能力决定）

- **单文件技能**：平台的 HTTP 创建通道只接受 `SKILL.md` 单文件内容，多文件技能（references/、脚本）无法经脚本下发——需要多文件的技能暂不进本目录。
- **内容更新走自动重建**：平台对已存在技能的 PUT 只更新元数据、保留内容；provision-server 会对比本地与平台侧 `SKILL.md` 的 SHA-256，发现漂移时自动执行"卸挂 → 取消共享 → 删除 → 重建 → 重挂"。因此改完本目录的技能文件重跑脚本即生效，无需手动清理平台侧旧内容。
