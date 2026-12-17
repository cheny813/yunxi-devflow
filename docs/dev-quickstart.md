# 个人开发端指南（开发者本机）

**名词约定**：本篇所有"平台"均指 **LoopForge 平台**（服务器上运行的交付服务）；`install-dev`、`install-cbm` 都是 **yunxi-devflow 自带的脚本**（在 `scripts/` 下），装的东西也全部在本机，与 LoopForge 无关。

本篇面向在自己电脑的 IDE / Agent 环境里开发的成员。目标：装好本机 MCP 与技能，让你本机的 Agent 会话具备代码图谱与浏览器调试能力。

**本机链路与服务器平台完全独立**：LoopForge 平台不会向你的电脑下发任何东西，你的本机技能也不会进入服务器的 run 沙箱。只想用浏览器访问平台协作的话，不需要读本篇——那是 `docs/server-quickstart.md` 的事，团队成员零安装。

## 本机数据流

```
yunxi-devflow 仓库的 assets/
        │
        │ install-dev 脚本（你自己在自己电脑上跑）
        ▼
你本机的 ~/.codebuddy/skills 与用户级 mcp.json
        │
        ▼
服务你本机 IDE/Agent 里的会话（代码图谱、浏览器调试）
```

这条链不经过服务器、不经过平台数据库，就是你电脑上的一次本地文件复制与 MCP 注册。

## 1. 安装代码图谱 MCP（CBM）

这个 MCP 装在你自己的电脑上，不装进平台容器。你不需要记 URL、版本号或路径；本仓库提供一键脚本，从 `versions.env` 读取固定版本，运行后全自动完成，无需任何输入。

脚本把程序装到项目内的 `runtime\cbm`（macOS / Linux 为 `runtime/cbm`），把官方安装器暂存到 `runtime\cbm\.downloads`，把发布包（约 50MB）缓存到 `runtime\cbm\.downloads\cache`，三者都在项目里，打开项目就能找到。发布包先由脚本用 curl 断点续传、失败重试地缓存下来，再通过本机回环 HTTP 提供给官方安装器——这样即使到 GitHub 的链路很慢，也不会出现"卡在下载"长时间无进度；SHA-256 校验和注册仍由官方安装器完成。上游安装器校验发布包时会短暂使用系统临时目录，但结束时会自行清理。缓存命中后再次安装直接复用，不重复下载。

### Windows（PowerShell 5.1+）

1. 打开 PowerShell，进入你克隆本仓库的目录（即能看到 `scripts` 文件夹的那一层）。
2. 在该目录执行下面这一条命令：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\install-cbm.ps1
   ```

3. 脚本自动完成：把官方安装器下载到下载目录（终端显示完整路径，如需审阅可自行打开），解除下载文件锁定，以固定版本运行安装器，自动校验 SHA-256 并注册 MCP。全程无需输入。
4. 脚本结束后，打开一个新的 PowerShell，运行：

   ```powershell
   codebase-memory-mcp --version
   ```

   输出应对应 `versions.env` 中 `CBM_VERSION` 的值。
5. 重启 IDE/Agent，在 MCP 列表确认出现 `codebase-memory-mcp`；若客户端提供 `/mcp`，应看到 17 个工具。

### macOS / Linux

1. 打开终端，进入你克隆本仓库的目录；把下面命令中的 `/path/to/yunxi-devflow` 换成该目录的实际路径。
2. 执行下面这两条命令：

   ```bash
   cd /path/to/yunxi-devflow
   bash scripts/install-cbm.sh
   ```

3. 脚本同样全自动：下载官方安装器到下载目录（终端显示完整路径，如需审阅可自行打开），赋予执行权限，以固定版本运行安装器并校验 SHA-256。全程无需输入，其余与 Windows 相同。
4. 新终端运行 `codebase-memory-mcp --version`，确认版本与 `versions.env` 一致；重启 IDE/Agent 后在 MCP 列表确认 `codebase-memory-mcp`。

脚本固定了"安装器版本"和"发布资源版本"两处，不会安装 latest；也不会把远程脚本通过管道直接执行。本仓库不随附二进制，安装包由上游官方 release 提供。

`runtime/` 已被 git 忽略，这些下载物和程序不会污染仓库状态。Windows 上脚本会先把安装目录的权限收紧为"仅当前用户可写"，因为 CBM 出于安全会拒绝在跨账户可写的目录里安装；若你把安装目录改到别处且该目录权限宽松，这一步会自动处理。发布包缓存用 curl 断点续传、失败自动重试；若缓存下载仍失败，可把 `.downloads\cache` 里的 `.part` 文件删掉重跑。安装器本体失败时脚本会再重试最多 3 次。注意：程序装在项目内，若以后移动或删除本项目，MCP 注册的路径和缓存路径会失效，需重新运行安装脚本。

### CBM 拒绝激活（DACL 报错）的处理

若安装器在缓存与校验通过后仍报 `activation could not reserve exclusive access`，并出现 `DACL entry ... grants mutation rights ... to untrusted identity (Everyone S-1-1-0)`，那是 CBM 守护进程对目录安全的要求，与下载无关：它拒绝在用户主目录对 `Everyone` 开放写权限的机器上激活。Windows 上在 PowerShell 执行下面的命令移除该授权，再重新运行安装脚本：

```powershell
icacls "%USERPROFILE%" /remove "*S-1-1-0" /T /C
icacls "%USERPROFILE%"    # 复核：不应再出现 Everyone:(OI)(CI)(F)
```

`/T` 递归处理子项，`/C` 在个别项失败时继续，因此可能需要一些时间。复核时若 `Everyone` 只剩 `(I)(RX)`、`(I)(OI)(CI)(IO)(GR,GE)` 这类**继承的只读**条目即可满足 CBM 要求——它只拒绝写/改权限，不拒绝读。注意这条命令会移除整个用户主目录上 `Everyone` 的授权，可能影响依赖该授权的其他程序；如不愿全局改动，可改用权限收紧的 owner-private 目录作为安装与缓存位置。处理成功后重新运行安装脚本，并重启 IDE/Agent。

### CBM 启动秒失败（"could not start within 30000 ms"）的处理

CBM 的 `daemon stop` 在有活跃客户端时拒绝执行，只能杀进程；exe 更新后旧 daemon 若仍持有旧构建哈希的机器级世代锁，新二进制会被 exact-build admission 拒绝接入，症状是新启动**秒失败**（并非真的等 30 秒）并报 `CBM daemon could not start within 30000 ms`。运行随仓库的清场脚本后重试即可（`install-cbm` 现在会在替换二进制前自动调用它）：

- Linux / macOS：`bash scripts/cbm-stop.sh`
- Windows：`.\scripts\cbm-stop.ps1`

脚本停掉所有 `codebase-memory-mcp` 进程并重置机器级锁目录（`%LOCALAPPDATA%\cbm-daemon-*`，由 CBM 启动时重建）；`--keep-locks` / `-KeepLocks` 可只停进程。另注意：CBM 客户端接入按工作目录协调，从非既定工作区根目录 spawn 会报同一错误——重新使用 CBM 时从既定工作区根目录启动。

## 2. 安装浏览器调试 MCP 与团队技能

`assets/` 目录里哪些属于服务器、哪些属于个人开发端，见 `assets/README.md` 的分区说明；本节安装的是个人端部分。

CBM 装好后，运行团队资产脚本——它一次完成三件事，全程无需输入：

- 在 CodeBuddy 用户级 `mcp.json` 中**合并**注册 `chrome-devtools` MCP：`npx -y chrome-devtools-mcp@<固定版本>`。已有其它 MCP 条目会原样保留，不会覆盖。
- 把随仓库分发的 chrome-devtools 官方技能（a11y-debugging、chrome-devtools、chrome-devtools-cli、cookie-debugging、debug-optimize-lcp、inspect-in-devtools、memory-leak-debugging、troubleshooting 共 8 个）复制到 CodeBuddy 技能目录。
- 复制团队代码图谱约定技能。

- Linux / macOS：`bash scripts/install-dev.sh`
- Windows：`.\scripts\install-dev.ps1`

前置条件：本机 Node.js 20.19+。版本取自 `versions.env` 的 `CHROME_DEVTOOLS_MCP_VERSION`（当前 `1.16.0`），首次连接时由 npx 从官方 npm 包获取，不会使用 `latest`。重启 IDE/Agent 后在 MCP 列表确认出现 `chrome-devtools`。这些技能依赖该 MCP 的工具（如 `navigate_page`、`take_snapshot`），只复制技能而不注册 MCP 无法工作。

如需把配置写到非默认位置，可先设置 `CODEBUDDY_MCP_CONFIG`（指向 `mcp.json`）与 `CODEBUDDY_SKILLS_DIR`（指向技能目录）；不设置时分别用 `~/.codebuddy/mcp.json` 与 `~/.codebuddy/skills`。

**技能交付与同名冲突策略**：`install-dev` 只交付发行版**管辖名**下的技能（`codebase-memory-team` 与 chrome-devtools 官方技能——名称均为项目专属或官方包名），你本机其余技能一律不碰。若这些管辖名恰好已有本机副本，会被更新为随仓库分发的版本，脚本会显式打印"检测到已存在…"提示，不做静默覆盖。往 `assets/` 贡献技能时必须遵守两条：① 使用发行版自有命名，避开社区/个人技能的常见名称（否则会覆盖使用者同名技能）；② 内容自包含——不含内部上下文、本机绝对路径或未发布文档引用，并按运行平面归位（依赖本机 MCP 进 `skills/`，依赖沙箱能力进 `server-skills/`）。

## 3. 与服务器端的关系（为什么不会出现两份技能）

你的本机技能与服务器平台的技能是**两条互不相通的链**：

| | 你本机的技能 | 服务器 run 的技能 |
|---|---|---|
| 来源 | `install-dev` 复制到本机技能目录 | 平台数据库物化进一次性沙箱 |
| 覆盖谁 | 你本机 IDE/Agent 里的会话 | 服务器上的沙箱容器（随 run 起停） |
| 依赖的 MCP | 本机 CBM、chrome-devtools | 平台下发的 MCP 与沙箱内建浏览器 |
| 与对方的关系 | 平台与沙箱对它一无所知 | 永远不会写进你的电脑 |

两层保证隔离：沙箱物化时平台明确告知沙箱内执行器"忽略用户级/仓库级技能配置"，只用与该 Agent 关联的技能；反向同样成立——平台技能只存在于平台数据库和一次性沙箱里，永远不会出现在你的 `~/.codebuddy/skills`。所以"服务器预置技能"不会让你本机多出重复副本。

维护纪律：同一个技能不要在两边独立维护两份内容。真相源统一放在本仓库 `assets/` 下；本机装的和（未来）服务器下发的只是各自部署副本。内容归属按"运行发生在哪"分区——依赖本机 MCP 的技能只走 `install-dev`，依赖沙箱能力的技能只走平台通道（见 `docs/server-quickstart.md` 的「资产分区规则」）。

## 4. 本机故障排查

- MCP 客户端看不到图谱：确认上游安装器已完成，且在 MCP 注册后重启了客户端。
- 浏览器调试技能报告找不到 `navigate_page` 等工具：确认已运行 `install-dev` 脚本且 `chrome-devtools` MCP 显示已连接；npx 需要 Node.js 20.19+。
- MCP 配置写错想重来：直接编辑 `~/.codebuddy/mcp.json` 删除对应条目后重跑 `install-dev`；脚本只合并自己那一项，不会动其它服务器。
- 想确认本机装了哪些技能：查看 `~/.codebuddy/skills`（或 `CODEBUDDY_SKILLS_DIR` 指向的目录）；本机技能与平台无关，增删都不影响服务器 run。
