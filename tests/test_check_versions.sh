#!/usr/bin/env bash
# check-versions.sh 必须在版本漂移时失败、在一致的代码树上通过。
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0; PASS=0

if [ ! -f "$ROOT/scripts/check-versions.sh" ]; then
  echo "失败：check-versions.sh 存在"; echo "通过=0 失败=1"; exit 1
fi

bash "$ROOT/scripts/check-versions.sh" >/dev/null 2>&1
if [ $? -eq 0 ]; then echo "通过：一致的代码树通过校验"; PASS=$((PASS+1));
else echo "失败：一致的代码树通过校验"; FAIL=$((FAIL+1)); fi

# 在复制的代码树上模拟漂移，保留 scripts/ 子目录布局。
# 使用仓库内已忽略的 tmp/，避免 Windows 盘符路径触发安全删除守卫。
TMP_ROOT="$ROOT/tmp"
mkdir -p "$TMP_ROOT"
TMP="$(mktemp -d "$TMP_ROOT/check-versions.XXXXXX")"
mkdir -p "$TMP/scripts"
cp "$ROOT/scripts/check-versions.sh" "$TMP/scripts/check-versions.sh"
cp "$ROOT/versions.env" "$TMP/versions.env"
cp "$ROOT/compose.yaml" "$TMP/compose.yaml"
sed -i 's/loopforge:0.4.5/loopforge:9.9.9/g' "$TMP/compose.yaml"
bash "$TMP/scripts/check-versions.sh" >/dev/null 2>&1
if [ $? -ne 0 ]; then echo "通过：漂移的代码树被判失败"; PASS=$((PASS+1));
else echo "失败：漂移的代码树被判失败"; FAIL=$((FAIL+1)); fi
rm -rf "$TMP"

echo "----"; echo "通过=$PASS 失败=$FAIL"
[ "$FAIL" -eq 0 ]
