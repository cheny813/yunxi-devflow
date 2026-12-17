# 停掉本机所有 codebase-memory-mcp 进程，并重置机器级协调状态（世代锁）。
#
# 背景：CBM 的 `daemon stop` 在有活跃客户端时拒绝执行，只能杀进程；exe 更新后
# 旧 daemon 若仍持有旧构建哈希的世代锁，新二进制会被 exact-build admission
# 拒绝接入，症状是新启动秒失败并报 "CBM daemon could not start within
# 30000 ms"（并非真的等了 30 秒）。更新/重装 CBM 前，以及出现该症状时，
# 运行本脚本清场，再从既定工作区根目录重新拉起即可。
param([switch]$KeepLocks)

$ErrorActionPreference = "Continue"

Get-Process -Name codebase-memory-mcp -ErrorAction SilentlyContinue |
    Stop-Process -Force -Confirm:$false -ErrorAction SilentlyContinue

if (-not $KeepLocks) {
    # 机器级锁目录：进程清空后残留的世代锁会让后续启动被判入"未验证世代"，
    # 删除是安全的（目录由 CBM 启动时重建）。用 icacls 家族之外的原生工具即可，
    # 无需特权。
    Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA 'cbm-daemon-*') -Directory -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -Confirm:$false -ErrorAction SilentlyContinue
    Write-Output "已停止 codebase-memory-mcp 进程，并重置机器级锁目录（$env:LOCALAPPDATA\cbm-daemon-*）。"
} else {
    Write-Output "已停止 codebase-memory-mcp 进程（锁目录未动）。"
}
Write-Output "重新使用 CBM 时，请从既定工作区根目录启动（CBM 客户端接入按工作目录协调）。"
