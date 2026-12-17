# assets/mcp/ 服务器端 MCP 清单

本目录存放**随发行版下发给平台**的 MCP 服务器定义。`server-mcps.json` 是清单文件，`bootstrap-server` 未显式传 `-McpFile`（bash 为 `--mcp-file`）时默认读取它并逐条下发到平台数据库；直接运行 `provision-server` 时无默认，需显式传参。

## 发行版自带条目（两个，均为宿主侧桥接服务）

| id | 用途 | 宿主侧前置 | 沙箱侧 URL |
|---|---|---|---|
| `cbm-graph` | 代码知识图谱（索引一次、多 run 复用共享基线） | CBM + supergateway 桥监听 9750 | `http://host.docker.internal:9750/mcp` |
| `chrome-devtools` | 深度前端调试（performance trace、coverage 等） | chrome-devtools-mcp + supergateway 桥监听 9751 | `http://host.docker.internal:9751/mcp` |

两个条目随发行版**默认预置进起步 LOOP 的角色**：`cbm-graph` 五个角色全部引用——需求澄清、方案设计、实现、评审、交付汇总各环节都可能需要查现有代码架构；`chrome-devtools` 仅 `loop-implement`（实现/开发）与 `loop-review`（评审，承载测试覆盖职能）引用——它的默认使用者就是开发与测试，不给其他角色。角色能力同步语义：定义文件里声明了 `mcpServers` 的角色按文件值同步，未声明的角色保留平台现值，手工引用不会被清空。

沙箱内页面操作的默认通道始终是平台内建浏览器 MCP（每沙箱独立实例、与 run 界面集成可旁观/接管）；`chrome-devtools` 是并存补充，不替换内建，也不要把 `AGENTFLOW_BROWSER` 设为 `off` 来"腾位置"。桥未启动时引用该条目的角色在调用其工具时会失败，但 run 本身可正常执行其他工具。

### 宿主侧桥接服务（服务器部署同样适用）

桥本身只是宿主上的一个 Node 进程（需要 Node.js 20+），不依赖任何 IDE 环境；生产服务器把它做成常驻服务（systemd/pm2/NSSM）即可，监听地址需让 Docker 容器网关可达（默认全接口，可用防火墙限制来源）。

依赖装进固定目录而不是每次 `npx`，服务重启/开机自启时就不依赖 npm 网络：

```bash
mkdir -p runtime/mcp-bridge && cd runtime/mcp-bridge
npm init -y && npm install supergateway chrome-devtools-mcp
```

```bash
# CBM：以约定工作目录启动（机器级单实例，见下方语义边界）
# --stateful 必须加：默认无状态模式下每个请求各起一个子进程且不维护会话，
# 客户端的 initialize 会话在下一个请求就丢失。
node node_modules/.bin/supergateway \
  --stdio <cbm 可执行文件路径> \
  --outputTransport streamableHttp --stateful --port 9750
```

chrome-devtools 桥的 `--stdio` 需要携带多个带值旗标（浏览器路径、chromeArg），而 supergateway 会把命令串按空格拆分为子进程 argv——经包装脚本启动，避免拆分破坏旗标（如 `--chromeArg --no-sandbox` 会被解析成未知参数 `--sandbox`）：

```bash
# runtime/mcp-bridge/chrome-mcp-launcher.sh
exec node "$(dirname "$0")/node_modules/chrome-devtools-mcp/out/Default/gen/src/bin/chrome-devtools-mcp.js" \
  --headless \
  --executablePath <Chromium 二进制路径> \
  --chromeArg=--no-sandbox \
  "$@"
```

```bash
node node_modules/.bin/supergateway \
  --stdio <chrome-mcp-launcher.sh 的绝对路径> \
  --outputTransport streamableHttp --stateful --port 9751
```

**浏览器二进制**：服务器上没有桌面 Chrome 时用 Chromium。Linux 发行版的 snap 版 Chromium（Ubuntu 默认 `apt install chromium` 落到 snap）可能完全无法启动（挂死、零输出）；用 Playwright 的 Chromium 构建替代：

```bash
cd runtime/mcp-bridge
PLAYWRIGHT_DOWNLOAD_HOST=https://cdn.npmmirror.com/binaries/playwright npx playwright install chromium
# 二进制位于 ~/.cache/ms-playwright/chromium-*/chrome-linux*/chrome，填入上面 --executablePath
```

沙箱内执行器以普通用户运行浏览器时，Chromium 沙箱可能初始化失败（工具调用报 `Target closed`），包装脚本里的 `--chromeArg=--no-sandbox` 即为此；服务跑在无沙箱需求的容器/隔离环境中可按安全评估移除。

**常驻化（systemd 示例）**：

```ini
[Unit]
Description=LoopForge MCP bridge: codebase-memory-mcp (port 9750)
After=network-online.target

[Service]
User=<运行用户>
Environment=HOME=<运行用户家目录>
WorkingDirectory=<仓库>/runtime/mcp-bridge
ExecStart=/usr/bin/node <仓库>/runtime/mcp-bridge/node_modules/.bin/supergateway --stdio <cbm 可执行文件路径> --outputTransport streamableHttp --stateful --port 9750
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
```

chrome-devtools 单元相同，`--stdio` 指向包装脚本绝对路径、端口 9751。

**启动验证**：POST 一次 MCP initialize，两个桥都应返回 JSON-RPC 结果（流式 `event: message` 帧）：

```bash
curl -s -X POST http://127.0.0.1:9750/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"probe","version":"0"}}}'
```

**CBM 安装**：`scripts/install-cbm.sh` 从 GitHub Release 下载发布资源；无法直连 GitHub 的环境先把 `checksums.txt` 与 `codebase-memory-mcp-linux-amd64-portable.tar.gz` 放进 `runtime/cbm/.downloads/cache/`（脚本检测到缓存文件即跳过下载，SHA-256 校验照常执行）。安装器要求安装路径及其各级父目录不允许组/其他用户写入，目录为 775 之类权限时先 `chmod 755`。

CBM 共享服务的语义边界与两个本机特有限制（IDE 竞争、工作目录协调），见 `docs/server-quickstart.md` 的 CBM 共享服务节；服务器部署没有 IDE 竞争，天然规避。

## 追加自定义条目

往 `server-mcps.json` 数组里加对象即可，重跑 `bootstrap-server` 生效。两种传输方式：

**http**（服务已在某处运行，沙箱按 URL 直连）：

```json
{
  "id": "my-tool",
  "name": "我的工具",
  "transport": "http",
  "url": "http://host.docker.internal:9800/mcp",
  "timeoutSec": 60
}
```

**stdio**（平台在沙箱内拉起命令进程）：

```json
{
  "id": "my-inline-tool",
  "name": "我的内嵌工具",
  "transport": "stdio",
  "command": "node",
  "args": ["tools/my-tool/index.js"],
  "fileRefs": [{ "path": "tools/my-tool/index.js", "size": 4096 }]
}
```

字段约定：

- `id` 全局唯一，重跑脚本会**以本文件内容覆盖平台侧同 ID 定义**（PUT 语义，以文件为真相源）；
- `transport` 省略时按 stdio 处理；http 必须给 `http(s)://` 开头的 `url`；
- stdio 的 `workingDirectory`、`pathEntries`、`fileRefs[].path` 必须是**工作区相对路径**（不允许绝对路径与 `..`），单文件上限 1MB；
- `scope` 省略为共享资产（全员可见）；`"project"` 时必须带 `projectId`；
- `timeoutSec` 0–600；`environment`/`headers` 可带连接参数（平台侧回显时脱敏）。

## 取舍纪律

不要把"沙箱里连不上"的 MCP 引用进角色定义：条目本身下发无害（不被引用就不进入 run），但角色一旦引用而宿主服务未启动，工具调用就会失败。能力取舍与资产分区规则见 `assets/README.md` 与 `docs/server-quickstart.md` 第 5 节。
