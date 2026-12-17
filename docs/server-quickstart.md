# 服务器端指南（运维侧）

**名词约定**：本篇所有"平台"均指 **LoopForge 平台**——yunxi-devflow 部署到服务器上的上游交付服务（`platform` 容器 + MySQL），不是 yunxi-devflow 本身。`provision-server`、`bootstrap-server` 都是 **yunxi-devflow 自带的脚本**（在 `scripts/` 下），LoopForge 不提供它们；它们通过 LoopForge 的 HTTP API 与容器命令工作。

本篇面向部署与运维这套交付平台的人。目标：把平台跑起来、建好账号与起步项目、预置团队资产，让团队成员**零安装**——他们只需要一个浏览器。

个人开发机（IDE 里的 MCP、本机技能）是另一条独立链路，见 `docs/dev-quickstart.md`；两篇互不依赖。

## 平台数据流总览

技能、规则、MCP 的流向只有这一条，全部发生在服务器内部：

```
yunxi-devflow 仓库的 assets/
        │
        │ ① provision-server 脚本（yunxi-devflow 自带，经 LoopForge 的 HTTP API 写入；
        │    也可以由管理员在网页 UI 里手动添加，两者写同一个数据库）
        ▼
LoopForge 数据库（MySQL，存着团队的项目/规则/技能/MCP 定义）
        │
        │ ② 某个团队成员在网页上发起一个 run
        ▼
LoopForge 平台在服务器上启动一个全新沙箱容器，把这些规则/技能/MCP
复制进沙箱文件系统（materialize）
        │
        ▼
沙箱里的执行器（CodeBuddy CLI）带着这些资产干活 → run 结束，容器销毁
```

要点：

- "下发"的接收方是 run 启动时的**一次性沙箱容器**（在服务器上，随 run 起停），不是任何人的电脑。
- 平台数据库是团队资产的**唯一真相源**；provision-server 只是往它幂等写入的脚本，不构成第二真相源。
- 开发者本机与这条链路零交互（详见 `docs/dev-quickstart.md` 的「与服务器端的关系」）。

## 1. 启动平台

前置条件：Git、Docker Engine、Docker Compose 插件。Bash 版 `configure.sh` 额外需要 openssl；PowerShell 版用 .NET 生成密钥，不依赖 openssl。Linux 上另需 **Node.js**（`bootstrap-server` / `provision-server` 的 JSON 构造与解析依赖它，缺失时脚本显式报"未找到 node"；Ubuntu：`sudo apt-get install -y nodejs npm`）。宿主侧 MCP 桥（CBM / chrome-devtools，见 `assets/mcp/README.md`）同样依赖 Node.js 20+。

**Windows 额外要求：安装 Git for Windows（自带 bash.exe）**，并在安装时勾选加入 PATH（默认勾选）。`bootstrap-server.ps1` 的管理员密码写入通道优先经 Git Bash 管道喂给容器 stdin——bash 管道字节精确转发；Git Bash 缺失时才退回 PowerShell 直写，而后者在部分控制台会话下会把密码字节写坏（表现为轮换 exit 0 但登录 401）。脚本按以下顺序定位 bash，均不命中才降级：环境变量 `DEVFLOW_BASH` 显式指定 → PATH → 注册表 `GitForWindows\InstallPath` → PATH 上的 git.exe 推导 → Program Files 安装器默认位置。特殊安装路径的环境设 `$env:DEVFLOW_BASH = "<Git>\bin\bash.exe"` 即可。

Linux / macOS：

```bash
bash scripts/doctor.sh                       # 环境自检
bash scripts/configure.sh                    # 生成本地密钥写入 .env
docker compose --profile platform up -d
docker compose ps                            # 等待所有服务健康
```

Windows（PowerShell 5.1+）：

```powershell
.\scripts\doctor.ps1                         # 环境自检
.\scripts\configure.ps1                      # 生成本地密钥写入 .env
docker compose --profile platform up -d
docker compose ps                            # 等待所有服务健康
```

在 Windows 上执行 `.ps1` 若被策略拦截，用 `powershell -ExecutionPolicy Bypass -File .\scripts\configure.ps1`。

`configure.sh` 是幂等的：重复执行不会轮换已有密钥。`.env` 已被 git 忽略，内含生成的凭据，请妥善保管，并与数据库卷一起备份。

平台启动并健康后，在本机浏览器打开 **http://127.0.0.1:8090**。`configure` 脚本已把 `LOOPFORGE_BIND` 固定为 `127.0.0.1`、端口固定为 `8090`；实际映射可用 `docker compose --profile platform ps` 的 `PORTS` 列核对。部署在服务器上供团队访问时，把 `.env` 里的 `LOOPFORGE_BIND` 改为 `0.0.0.0` 并置于 HTTPS 反向代理之后，不能直接暴露裸 HTTP。

## 2. 账号从哪来（首次部署必读）

- 预设实验账号：**`devflow-admin` / `devflow-temp-2026`**

预设账号用于登录实验，由运维在部署后用一条命令创建（见下）。注意该初始密码随发行文档公开，**正式使用前必须修改**。

**登录后如何修改密码**：平台没有自助改密入口。管理员登录后进入 `平台管理 → 成员账号`，在对应账号上重置密码——管理员自己的密码也在这一页改。新成员账号同样由管理员在该页创建并告知初始密码。

**全新实例初始化**（二选一）：

1. 浏览器打开上面的地址，登录页提示"创建的第一个账号将成为平台管理员"，自行设置登录名和密码（至少 6 位），该账号即管理员；
2. 或由运维预置上面的实验账号（密码从标准输入读，不进命令行历史）：

   ```bash
   docker compose --profile platform exec -T platform \
     /app/bin/loopforge-account -user devflow-admin -admin
   # 按 Password: 提示输入 devflow-temp-2026（或自选密码）后回车；重复运行即轮换密码。
   ```

本发行版在 `.env` 中设置 `AGENTFLOW_ALLOW_SIGNUP=false`，登录页**不提供自助注册**。如需开放自助注册，把该值改为 `true` 后 `docker compose --profile platform up -d` 重建平台容器。

## 3. 起步 LOOP 与项目

先分清两个概念：**项目**是团队协作容器，成员、规则、技能、MCP 定义都挂在项目下（`--project devflow-team` 建的就是它）；**LOOP**是项目里的一条**工作流定义**，由节点串成（Agent 步骤、脚本节点、人工关口 G1–G4），run 按它的节点逐个执行。把 `assets/loops/team-delivery.loop.md` 在网页 UI 里导入，平台就生成一个 LOOP。

纯净实例没有内置 LOOP，而创建项目时必须选择默认 LOOP。因此先导入 LOOP，再创建项目：

1. 在浏览器打开平台地址，用上面的预设实验账号（`devflow-admin` / `devflow-temp-2026`）登录；全新实例尚未预置时按「账号从哪来」先初始化账号。进入 `Settings → Templates`。
2. 将 `assets/loops/team-delivery.loop.md` 作为起步 LOOP 导入。当前固定版本的"New LOOP"向导提供"Import a SOP from a conversation"和"Start from blank"；没有直接上传 `.loop.md` 的按钮。走 SOP 导入时，先把该 Markdown 放入平台会话，再从向导中导入；走空白 LOOP 时，按文件内容补齐步骤与关口。
3. 进入 `Settings → Project configuration → New project`，创建团队项目，并在"Default LOOP"中选择刚导入的起步 LOOP。
4. 分配关口负责人（G1/G2/G4 为需求人，G3 为技术负责人），并确认直推模式已关闭。

若先创建项目，向导会把默认 LOOP 显示为"已失效：generic-backend-delivery（请重新选择）"且无法继续；导入起步 LOOP 后再创建即可。用 `provision-server` 预置时（下一节），项目由脚本自动创建，可跳过这一步的手工建项目。

不想手工走向导时，`provision-server --loop-file`（下一节）可直接把机器可读的 `assets/loops/team-delivery.loop.json` 经平台 API 导入为项目内工作流，语义为 create-only；手工导入仍用 `.loop.md` 走 SOP/空白向导，两者内容同构。

## 4. 预置团队资产（provision-server 与 bootstrap-server）

### 一键初始化（bootstrap-server）

`bootstrap-server` 把"建管理员"与"预置资产"串成一条命令：先经容器内 `loopforge-account` 非交互创建（或轮换）管理员——密码从标准输入管道传入，不进命令行历史、不落盘——再串调 `provision-server` 下发起步 LOOP、规则、服务器技能与 MCP 清单（`assets/mcp/server-mcps.json`，默认空数组）。重复运行是幂等的：管理员已存在时等价于把密码对齐到本次环境变量里的值。

管理员密码采用固定默认值 **`Devflow-Local-2026!x7`**：未设置 `LOOPFORGE_ADMIN_PASSWORD` 时两个脚本都直接用它，文档示例与本机试用无需再自拟密码。该默认值**仅限本机/内网试用**；正式环境必须用环境变量覆盖为强密码（覆盖后脚本输出不再出现默认密码提示）。

Linux / macOS：

```bash
# 默认密码（Devflow-Local-2026!x7）直接运行即可；要覆盖时再设置环境变量
bash scripts/bootstrap-server.sh --project devflow-team --project-name 云溪交付演示
```

Windows（PowerShell 5.1+）：

```powershell
.\scripts\bootstrap-server.ps1 -Project devflow-team -ProjectName 云溪交付演示
```

完整的服务器交付流程因此是三条命令：`configure` 生成密钥 → `compose up` 起栈 → `bootstrap-server` 完成账号与资产（前面再加 `check-versions` 与 `doctor` 自检更稳）。**初次使用者可直接一键**：`devflow init --project devflow-team`（或运行 `devflow` 选菜单 9）按依赖顺序自动完成上述五步，任何一步失败即中止并指出卡在哪步。**重置/卸载用一键删除**：`devflow teardown`（或菜单 10）只移除容器与网络，数据卷与 .env 保留、重跑 `init` 即恢复；`devflow teardown --purge-data` 连 Docker 数据卷（数据库、平台元数据）一起删——菜单模式会要求输入 `yes` 二次确认；宿主侧 `.env` 与数据目录（工作区/会话文件）始终不自动删，脚本会在删完后打印这两个路径。忘了密码也无需自救：重跑 `bootstrap-server` 即把管理员密码轮换回环境变量里的值（或默认值）。

### 预置团队规则与 MCP（provision-server 脚本）

`assets/rules/` 里的团队规则文件可以用一条命令下发到平台数据库，作为**共享规则**；也可以顺带下发一批 MCP 定义。脚本幂等：重复运行按同 ID 覆盖，不会产生重复条目。密码优先从环境变量 `LOOPFORGE_ADMIN_PASSWORD` 读取，未设置时回退到固定默认值 `Devflow-Local-2026!x7`（仅限本机试用）；全程无交互提示。

Linux / macOS：

```bash
bash scripts/provision-server.sh --project devflow-team --project-name 云溪交付演示
```

Windows（PowerShell 5.1+）：

```powershell
.\scripts\provision-server.ps1 -Project devflow-team -ProjectName 云溪交付演示
```

可选参数 `--mcp-file` / `-McpFile` 指向一个 JSON 文件（数组，或 `{ "mcpServers": [...] }`），脚本会逐个 `PUT /api/mcp-servers` 下发。条目形状示例（GitHub MCP，http 传输）：

```json
{
  "mcpServers": [
    {
      "id": "github",
      "name": "GitHub",
      "transport": "http",
      "url": "https://api.githubcopilot.com/mcp/",
      "projectId": "devflow-team"
    }
  ]
}
```

`stdio` 传输的条目把 `url` 换成 `command`（必要时加 `args`；`fileRefs` 可随条目下发工作区相对路径的文件，单文件上限 1MB）。

自带的 MCP 清单在 `assets/mcp/server-mcps.json`，随发行版自带两个共享条目：`cbm-graph`（代码图谱，宿主桥 9750）与 `chrome-devtools`（深度调试，宿主桥 9751）——`bootstrap-server` 未显式传参时默认读取并逐条 `PUT /api/mcp-servers` 下发（宿主侧桥接服务需先启动，启动命令见 `assets/mcp/README.md`；条目不被角色 `mcpServers` 引用就不进入 run）。追加你自己的 MCP 往该文件加条目后重跑即可，以文件为真相源覆盖平台同 ID 定义；直接运行 `provision-server` 无此默认，需显式传 `--mcp-file`。字段约定见 `assets/mcp/README.md`。脚本结束前会回读规则与技能列表供核对；MCP、规则与技能也可随时在平台界面（项目设置的 MCP / Rules / Skills 页）查看与调整。

### 起步 LOOP 自动导入（--loop-file）

`assets/loops/team-delivery.loop.json` 定义了与 `team-delivery.loop.md` 同构的机器可读版本：5 个角色（澄清/方案/实现/评审/汇报，含提示词）+ 一条 11 节点工作流（N1–N7 与 G1–G4，四个人工关口，G3 驳回回方案、G4 驳回回实现）。用 `--loop-file` / `-LoopFile` 指向它即可经平台 API 自动导入，无需手工走网页向导：

```bash
bash scripts/provision-server.sh --project devflow-team --loop-file assets/loops/team-delivery.loop.json
```

```powershell
.\scripts\provision-server.ps1 -Project devflow-team -LoopFile assets\loops\team-delivery.loop.json
```

`bootstrap-server` 默认携带该文件（不用传参即导入；`--loop-file ''` 或 `-LoopFile ''` 显式关闭）。导入语义是 **create-only**：角色与工作流已存在即跳过，不覆盖平台界面上的后续修改——重 PUT 工作流需要 Revision 匹配，覆盖会顶掉界面改动，跳过正是为此。角色先建、工作流后建（节点以 agentId 引用角色）；LOOP 导入排在规则下发之前，同一次运行里规则就能绑上新工作流的 ID。工作流声明 `autoSelectSandbox: true`（每次 run 按项目自动解析沙箱）。N6 测试节点是 fail-closed 占位脚本（直接 `exit 1`），导入后需在平台界面把它编辑为项目真实的"严格编译 + 全量测试"命令；N8 交付节点（PR/MR 门禁）留给运维配好 Git 凭据后在界面添加。

### 规则如何进入 run（绑定机制，重要）

规则只有在两种情况下会被注入 run：被某个角色显式挂载，或声明为**工作流全局规则**（`global: true` + 精确的 LOOP 工作流 ID——平台按 ID 精确匹配，不支持"空=全部"）。脚本自动做后者：先查询项目下的工作流，把发现的 LOOP ID 写进每条规则的绑定清单。

- 若运行脚本时项目下还没有 LOOP（首次部署常见），规则会先落库但**暂不绑定节点**，脚本会给出警告——按第 3 节导入起步 LOOP 后**重跑本脚本**即自动补齐绑定（幂等 PUT）。
- 平台会校验绑定的 LOOP 必须真实存在且属于本项目，绑错 ID 会被拒绝。

### 服务器技能（assets/server-skills）

脚本会把 `assets/server-skills/` 下的技能一并下发（当前随包 5 个：`browser-verification` 沙箱浏览器验证约定、`tdd-discipline` 测试驱动开发、`verification-discipline` 完成前验证、`code-review-discipline` 独立评审纪律、`code-simplifier` 代码精炼；均为纯流程纪律，不依赖沙箱里不存在的本机 MCP——本机技能的取舍依据见该目录的 README）。技能与规则不同，**没有全局注入旁路**——只有挂在角色 skills 清单里的技能才会进入 run。因此脚本在下发后，会把技能自动挂到项目自有角色的 skills 清单上（共享角色与平台级角色不动；已挂载的角色跳过，幂等）。

两点平台语义需要注意：平台的 HTTP 通道只接受**单文件**技能（`SKILL.md`），多文件技能无法经脚本下发；平台对已存在技能的更新**只改元数据、保留内容**——所以脚本会对比本地与平台侧的 SHA-256，发现内容漂移时自动执行"卸挂 → 取消共享 → 删除 → 重建"，改完技能文件重跑脚本即生效。

平台还没有角色时，技能先落库；按第 3 节的角色与 LOOP 建好后**重跑本脚本**即自动补挂。想新增服务器端技能，直接在 `assets/server-skills/<技能名>/SKILL.md` 加目录并重跑——内容必须面向沙箱内可用的能力来写（见下一节的分区规则），依赖本机 MCP 的技能下发到服务器只会制造死技能。`assets/` 各目录的服务器端/个人端归属划分，见 `assets/README.md`。

## 5. 沙箱自带能力与资产分区规则

### 沙箱自带的浏览器

每个 run 沙箱自带平台内建的浏览器 MCP（基于 Playwright，http 传输）。run 启动即默认开启，Agent 可以打开页面、截图、读取控制台；你能在 run 的界面里旁观浏览器的操作，需要时接管。不想要浏览器时，在 `.env` 里设置 `AGENTFLOW_BROWSER=off` 后重建平台容器。

### 资产分区规则：技能/规则按"运行发生在哪"归属

沙箱里能用什么、开发者本机能用什么，按依赖分区，**不要互相覆盖、不要合并**：

| 资产依赖什么 | 归属 | 通道 |
|---|---|---|
| 本机 MCP（代码图谱 CBM、chrome-devtools） | 两边各一 | 本机 `install-dev`/`install-cbm`（IDE 用）；服务器经 `assets/mcp/server-mcps.json` 下发共享条目（宿主桥） |
| 沙箱能力（内建浏览器、平台下发的 MCP、交付流程约定） | 只进平台数据库 | `provision-server` / 网页 UI |

把依赖本机 MCP 的技能下发到服务器是**坏事**：沙箱里没有那些 MCP，Agent 读了技能文档去调用不存在的工具，就是误导性死技能。反向同理——服务器 run 明确忽略开发者本机的技能配置，两边天然隔离，同一台机器上永远不会出现重复技能。

### 为什么沙箱不注入本机那套 MCP

先分清"默认不注入"与"机制上能不能注入"：**机制上可以**——平台 MCP 定义支持 http 与 stdio 两种传输，http 条目指向宿主侧桥接服务即可让沙箱访问宿主 MCP（本机开发环境已端到端验证，见下一节 CBM 共享服务）。发行版通过 `assets/mcp/server-mcps.json` 随 `bootstrap-server` 默认下发两个共享条目：`cbm-graph`（宿主桥 9750，索引一次多 run 复用，化解"每沙箱冷启动索引风暴"）与 `chrome-devtools`（宿主桥 9751，深度调试补充）。起步 LOOP 的**五个角色全部预置 `cbm-graph`**——需求澄清、方案设计、实现、评审、交付汇总各环节都可能需要查现有代码架构；`chrome-devtools` 仅实现/评审两角色预置（其默认使用者就是开发与测试）。开机即用，无需运维或用户再接线；其余角色如需 chrome-devtools 可在界面手工加。条目引用由角色 `mcpServers` 数组驱动，文件声明了该键的角色按文件值同步，未声明的保留平台现值。对"本机那套 MCP"的默认取舍理由有三：

- 代码图谱 MCP 每沙箱各自挂载就是每次冷启动的索引风暴——共享服务形态（条目 `cbm-graph`）索引一次、多 run 复用，恰好化解此点；
- chrome-devtools 定位为**并存补充**而非替换：沙箱内页面操作的默认通道是平台内建浏览器 MCP（每沙箱独立实例、与 run 界面集成可旁观/接管），chrome-devtools 供需要深度调试的开发/测试场景显式使用；
- MCP 定义、规则的真相源是平台数据库，脚本只做幂等写入。

## 6. 平台侧故障排查

- `compose up` 卡在拉镜像或报 auth/超时：先看 `docker info` 确认镜像加速源生效；无法直连 Docker Hub 的环境在 `/etc/docker/daemon.json` 配置可用的 registry-mirrors 后 `systemctl restart docker`，或经镜像代理站显式拉取再重命名（`docker pull <代理>/<repo>:<tag> && docker tag <代理>/<repo>:<tag> <repo>:<tag>`），`compose.yaml` 引用的镜像名不变。
- `bootstrap-server` 报"未找到 node"：安装 Node.js（第 1 节前置条件）后重跑，脚本是幂等的。
- 浏览器打不开平台地址：先 `docker compose --profile platform ps` 确认 `platform` 服务为 `Up (healthy)`，再看 `PORTS` 列的实际映射；端口被占用时在 `.env` 改 `AGENTFLOW_HTTP_PORT` 后重建容器。远程主机上要访问，需把 `LOOPFORGE_BIND` 改为 `0.0.0.0` 并置于 HTTPS 反向代理之后，不能直接暴露裸 HTTP。
- 登录页提示密码错误、且没有"创建第一个账号"的提示：账号已存在，本发行版不开放自助注册。若有其他管理员，请其在 `平台管理 → 成员账号` 重置；若你是唯一的管理员且忘了密码，用容器内的 `loopforge-account` 自救重置（密码从标准输入读，不进命令行历史；用户名用你创建管理员时填的登录名，可用下面的命令先列出）：

  ```bash
  # 列出已有账号的登录名（只看名字，不显示密码）
  docker compose --profile platform exec -T mysql \
    sh -c "MYSQL_PWD=\"\$LOOPFORGE_DB_PASSWORD\" mysql -u loopforge -N \
           -e 'SELECT login_name FROM loopforge.users ORDER BY id;'"

  # 重置指定账号的密码并保留管理员权限（交互输入新密码，6–72 字节）
  docker compose --profile platform exec -T platform \
    /app/bin/loopforge-account -user <你的登录名> -admin
  # 提示 Password: 时输入新密码回车；再次运行可轮换密码。
  ```

  Windows PowerShell 下把上面第一条的转义改为单引号包住 SQL：`sh -c 'MYSQL_PWD="$LOOPFORGE_DB_PASSWORD" mysql -u loopforge -N -e "SELECT login_name FROM loopforge.users ORDER BY id;"'`。重置后刷新登录页用新密码登录。若刚重装数据库想重新创建管理员，先确认连的是同一个数据卷（`LOOPFORGE_DATA_DIR` 与 `mysql-data`）。
- `doctor` 报告版本漂移：运行 `bash scripts/check-versions.sh`（Windows：`powershell -ExecutionPolicy Bypass -File .\scripts\check-versions.ps1`），然后对齐 `versions.env` 与 `compose.yaml`。
- 平台健康检查一直不转绿：检查 MySQL 健康检查项，以及平台容器能否访问 Docker socket。
- provision-server 登录失败（HTTP 401/403）：确认管理员账号存在、`LOOPFORGE_ADMIN_PASSWORD` 与之一致；该脚本无交互提示，密码只从环境变量读取。
- bootstrap-server 自校验失败（输出附本次密码/默认密码/nonce 三项探测状态码）：Windows 上确认已安装 Git for Windows 且能定位到 bash.exe（`where.exe bash` 或设 `$env:DEVFLOW_BASH` 指向 `<Git>\bin\bash.exe`）；错误提示"写入路径异常"通常就是 Git Bash 缺失导致降级到了 PowerShell 直写。清理残留环境变量用 `Remove-Item Env:LOOPFORGE_ADMIN_PASSWORD`（bash 用 `unset LOOPFORGE_ADMIN_PASSWORD`）。

## 5. 代码图谱 CBM 共享服务（PoC 结论）

把 CBM（codebase-memory-mcp）作为**共享服务**暴露给沙箱内执行器的形状：宿主机上用 [supergateway](https://www.npmjs.com/package/supergateway) 把 CBM 的 stdio 接口桥接为 streamable HTTP，平台侧以 `--mcp-file` 注册该 http MCP。已在开发机上端到端验证的结论（生产服务器的常驻化部署步骤、浏览器二进制选择与 systemd 单元示例见 `assets/mcp/README.md` 的宿主侧桥接服务节）：

| 验证项 | 结果 | 证据 |
|---|---|---|
| 桥的稳定性 | 通过 | `npx -y supergateway --stdio <cbm.exe 路径> --outputTransport streamableHttp --port 9750`，`/mcp` 端点多轮 JSON-RPC（initialize → tools/list → tools/call）往返正常，17 个图谱工具全部暴露 |
| 沙箱容器 → 宿主端口可达性 | 通过 | loopforge 沙箱镜像内 `fetch('http://host.docker.internal:9750/mcp', ...)` 返回 HTTP 200 与桥的 JSON-RPC 响应 |
| 图谱工具真实可用 | 通过 | 经桥 `index_repository` 索引 9 文件（150 节点 / 392 边），`search_graph` 返回真实命中 |

本机开发环境的两个限制（生产服务器形态不受影响）：

1. **CBM 是机器级单实例**：daemon 与世代锁协调全机唯一，共享服务实例与 IDE 挂的 CBM 会话在同一台机器上互相干扰。生产服务器上没有 IDE 竞争，天然规避。
2. **CBM 客户端接入按工作目录协调**：从非既定工作目录 spawn `codebase-memory-mcp.exe` 会报 `CBM daemon could not start within 30000 ms`（启动路径快速失败，并非真等 30 秒）；桥接命令必须以约定的工作目录为 cwd 启动。CBM 另有 `CBM_CACHE_DIR` / `CBM_RUNTIME_DIR` 环境变量可隔离数据目录（空目录需先经 install 引导，否则报 `could not load saved runtime settings`）。

共享服务的语义边界：图谱索引对象是共享基线仓库，索引一次、多个 run 复用；沙箱内未合并的改动不在图谱里——方案与评审角色用它足够，实现角色现写代码不覆盖。
