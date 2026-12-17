# 脚本开发指南（贡献者视角）

本篇面向要**修改或新增 `scripts/` 与 `tests/` 下脚本**的贡献者。使用视角的安装、部署、日常操作见 `quickstart.md`、`dev-quickstart.md`、`server-quickstart.md`、`upgrading.md`；本篇只讲"脚本本身怎么维护"。

## 1. 脚本清单

| 脚本（.sh / .ps1 成对） | 职责 | 主要使用者 |
|---|---|---|
| `devflow` | **统一入口**：`devflow <子命令> [参数...]` 直达分发到下表任一脚本（无交互，可串调）；`init` 一键初始化——按依赖顺序串起 版本校验 → 环境自检 → 生成 .env → 启动平台（compose up）→ 管理员与预置资产 五步，任何一步失败立即中止并指出卡在哪步；`teardown` 一键删除——默认移除容器与网络（数据卷与 .env 保留，重跑 `init` 即恢复），`--purge-data` 连 Docker 数据卷一起删（破坏性：菜单模式二次确认输 yes，宿主侧 .env 与数据目录只提示路径不自动删）；不带子命令进入交互菜单（选数字执行、失败回菜单、0 退出）。入口只分发与编排，不实现底层行为 | 所有人（初次使用者选 `init` 或菜单 9；重置环境用 `teardown` 或菜单 10） |
| `configure` | 生成 `.env`：强密钥（DB 密码、会话密钥、凭据密钥），幂等不轮换 | 部署者（一次性） |
| `check-versions` | 校验 `versions.env` 与 `compose.yaml` 的版本钉扎无漂移 | 部署者 / CI |
| `doctor` | 环境自检：docker、compose、openssl、版本钉扎、docker socket | 部署者 |
| `install-dev` | 本机安装 chrome-devtools MCP（合并注册不覆盖已有条目）+ 官方技能复制 | 开发者 |
| `install-cbm` | 安装固定版本 CBM 到项目 `runtime/cbm`（回环文件服务加速下载、ACL 加固、有限重试；替换二进制前自动调用 `cbm-stop` 清场） | 开发者 |
| `cbm-stop` | 停掉所有 `codebase-memory-mcp` 进程并重置机器级世代锁（`daemon stop` 被活跃客户端拒绝时的清场路径） | 开发者 |
| `provision-server` | 把起步 LOOP（create-only）、团队规则、服务器技能、可选 MCP 幂等写入平台数据库 | 部署者 |
| `bootstrap-server` | 非交互创建/轮换管理员 + 串调 `provision-server`，一条命令完成初始化 | 部署者 |

`tests/` 是与脚本一一对应的**契约测试**：`run.sh` / `run.ps1` 汇总执行并统计总失败数；`test_check_versions`、`test_doctor_and_install`、`test_versions_and_config` 分别覆盖同名脚本组的行为。`scripts/lib/` 目前为空占位。

## 2. 改脚本必须同时做的三件事

1. **双平台成对改**：每个入口脚本都有 `.sh` 与 `.ps1` 两个实现，行为必须同构——参数语义、输出信息、幂等语义完全一致。只改一边视为未完成。
2. **契约测试同步加断言**：改了行为就改 `tests/test_doctor_and_install.*` 或对应测试文件的断言；新脚本必须有对应断言（至少：存在、无交互提示 `Read-Host`/`read -p`、密码不从命令行读取）。断言是行为契约，不是装饰——本仓多次靠静态断言先抓住设计意图，再由实跑验证兜底。
3. **跑全量双套件**：`bash tests/run.sh`（看 `TOTAL_FAIL=0`）与 `powershell -File tests/run.ps1`（看 `总失败数=0`）。只跑单套件不算验证完成。

## 3. 平台 HTTP API 语义速查（写 provision/bootstrap 类脚本必需）

以下语义均经平台源码直读与活平台实测核实，写脚本前按此对齐，不要凭直觉用 REST 习惯：

- **PUT 是 upsert**：`/api/rules`、`/api/skills`、`/api/agents`、`/api/workflows`、`/api/mcp-servers` 的 PUT 均按 `id` 创建或覆盖，返回 200。
- **技能内容只建不更**：平台对已存在技能的 PUT 只更新元数据、保留原内容。要更新内容必须走「卸挂 → 取消共享 → 删除（`DELETE /api/skills?id=`）→ 重建」，`provision-server` 用本地与平台侧 SHA-256 对比检测漂移后自动执行该流程。
- **删除有引用守卫**：共享技能/规则/角色被引用时 DELETE 返回 409；共享技能必须先取消共享才能删。
- **工作流重 PUT 需要 Revision 匹配**：覆盖平台已有工作流必须带上它的当前 Revision，否则冲突。因此起步 LOOP 导入采用 **create-only**（已存在即跳过），脚本永远不覆盖平台界面上的修改。
- **最小创建字段**：角色 `{id, projectId}`（executor 可省略，默认 codebuddy）；工作流 `{id, name, projectId, nodes, edges}`，节点 `position{x,y}` 必填，节点类型 `agent | script | approval`，approval 用 `rejectTo` 表达驳回路由，工作流声明 `autoSelectSandbox: true` 则无需绑定具体沙箱。
- **登录要求同源 Origin**：`POST /api/auth/password` 必须带 `Origin: <平台地址>` 头。
- **含中文的请求体走 stdin**：bash 侧一律 `printf '%s' "$body" | curl --data-binary @-`；Windows 原生 curl 的 argv 链路会把 UTF-8 多字节写坏。

## 4. PowerShell 5.1 陷阱清单（每个都真实踩过）

1. **写 `.ps1` 必须带 UTF-8 BOM**：无 BOM 时含中文注释的脚本被按 ANSI 解析，语法直接损坏。
2. **`Invoke-RestMethod` 对 JSON 数组响应不逐项展开**：`@(Invoke-RestMethod ...)` 会得到「数组的数组」，`foreach` 迭代到的是整个列表。数组响应统一过归一化函数（见 `provision-server.ps1` 的 `ConvertTo-ElementArray`），禁止裸 `@()` 包 GET。
3. **参数默认值里 `$PSScriptRoot` 为空**：`powershell -File` 下求值参数默认时脚本根目录尚未建立，涉及路径的默认值必须在参数块之后解析。
4. **PSCustomObject 缺属性时直接赋值报错**：给可能不存在属性的对象追加字段用 `Add-Member -Force`，读取用 `$obj.PSObject.Properties['x']` 判空。
5. **复合条件里的命令调用必须括号包裹**：`if ((Test-Path ...) -and (Get-Item ...).Length -gt 0)`；裸命令接 `-and` 会被参数绑定器吞掉。静态解析（Parser/子串断言）抓不到这类运行期绑定错误，契约测试须用 AST 提取条件并实际求值。
6. **写 JSON/UTF-8 文件不用 `Set-Content -Encoding UTF8`**（会带 BOM 致服务端 decode error），用 `[IO.File]::WriteAllText`。
7. **控制台输出乱码不是错误**：PowerShell 子进程重定向输出常呈 GBK 乱码，判读结果以退出码与 `iconv -f GBK` 转码后的文本为准。
8. **管道喂原生 exe 的 stdin 编码不可控**：`Write-Output $pw | docker exec -T ...` 的字节随交互控制台的 `$OutputEncoding`/代码页变化（GBK 控制台把非 ASCII 密码写成 `?` 序列），轮换 exit 0、登录才 401。**bootstrap-server.ps1 现行写入方案（按优先级）**：① 经 Git Bash 调 `scripts/write-admin-password.sh`（密码写入的唯一实现，bootstrap-server.sh 也调它）喂 docker exec 的 stdin——字节精确转发，密码经环境变量传给 bash 子进程，不进参数、不落盘。bash 定位按可靠性排序且不写死机器特定盘符：环境变量 `DEVFLOW_BASH` 显式指向 bash.exe（部署环境自定路径时的覆盖口）→ PATH 上的 bash.exe（排除 System32 下指向 WSL 的 bash.exe）→ Git for Windows 注册表 `HKLM/HKCU\SOFTWARE\GitForWindows\InstallPath` → PATH 上 git.exe 推导安装根 → 由 ProgramFiles 环境变量派生的安装器默认位置（脚本中无字面盘符）。**必须以脚本文件而非 `bash -c` 字符串调用**：PS 5.1 向原生程序传含双引号的参数会剥掉引号，脚本被剥壳损坏后 loopforge-account 可能收到空输入且 exit 0（自校验全 401 的另一定因）。② 找不到 Git Bash 时退回 `System.Diagnostics.Process` 的 `UTF8.GetBytes` 直写 `StandardInput.BaseStream`（显式 `\n` 收尾）。登录自校验的 JSON 请求体以 UTF-8 `byte[]` 传 `Invoke-RestMethod -Body`（PS 5.1 对字符串 body 会按 ISO-8859-1 编码，非 ASCII 必坏）。自校验失败时脚本做两级自诊断：先分别用本次密码与文档默认密码各探测一次区分"值不一致"与"值一致仍被拒"；再走 **nonce 往返**——用同一写入路径写一个随机密码并登录，200 证明写入路径与登录链路完好（判平台状态类瞬时问题，自动按本次密码重写复验、通过即自愈继续），401 才判写入路径真坏并附全部探测状态码。另：脚本未设置密码环境变量时回退默认值并明示来源；残留旧环境变量是"轮换成功但登录被拒"的最常见来源，脚本会打印其长度，清除用 `Remove-Item Env:LOOPFORGE_ADMIN_PASSWORD`。

## 5. Bash / Git Bash 陷阱清单

1. **Windows 调用原生 exe 用双斜杠**：`taskkill //IM codebase-memory-mcp.exe //F`，单斜杠会被路径改写吞掉。
2. **Windows 形式路径先过 `cygpath -u`** 再交给 `rm` 等工具。
3. **临时日志落 `tmp/`**：仓库根禁止落地临时产物；`tmp/` 由 `.gitignore` 保留目录、忽略内容。
4. **密码经环境变量**：管理员密码优先读 `LOOPFORGE_ADMIN_PASSWORD`，未设置时回退到文档默认值 `Devflow-Local-2026!x7`（仅限本机试用，正式环境必须覆盖）；绝不写进命令行参数或落盘。

## 6. 版本单一真相源

所有第三方版本（LoopForge、CBM、chrome-devtools-mcp、MySQL、镜像 tag）只写在 `versions.env`，脚本与 `compose.yaml` 一律从它插值或由 `check-versions` 校验钉扎；任何脚本里出现裸版本号或 `latest` 都是契约测试的失败项。`install-cbm` 的发布资源 URL 也由固定 tag 派生，不允许管道执行远程脚本。

## 7. 新增脚本的验收清单

- [ ] `.sh` 与 `.ps1` 双实现，参数与输出同构
- [ ] 无任何交互提示；密码/密钥只从环境变量读取（豁免：`devflow` 入口的菜单模式是给人用的交互选择；其子命令模式与被串调的底层脚本仍须无交互）
- [ ] 重复运行幂等（create-only 或 PUT 覆盖，语义在脚本头注释写明）
- [ ] 契约测试有对应断言，双套件全绿
- [ ] 涉及中文输出的脚本在 GBK 控制台下判读以退出码为准
- [ ] 使用文档（quickstart 系列）同步更新用法
