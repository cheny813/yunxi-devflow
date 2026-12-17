# 运行本目录下的所有 PowerShell 契约测试。
$ErrorActionPreference = 'Continue'
# 测试文件与本脚本同在 tests/ 目录，直接用 $PSScriptRoot。
$TestDir = $PSScriptRoot
$totalFail = 0
# 每个测试在独立的 PowerShell 子进程中运行：子脚本的 exit 不会终止本脚本，
# 其 stdout 与退出码都能被正确收集。
foreach ($t in (Get-ChildItem -LiteralPath $TestDir -Filter 'test_*.ps1' | Sort-Object Name)) {
    Write-Output "==== $($t.Name) ===="
    & powershell -NoProfile -ExecutionPolicy Bypass -File $t.FullName
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        Write-Output "失败退出码：$code"
        $totalFail++
    }
}
Write-Output "==== 总失败数=$totalFail ===="
if ($totalFail -eq 0) { exit 0 } else { exit 1 }
