#!/usr/bin/env bash
# 当 compose.yaml 的镜像 tag 与 versions.env 不一致时失败。
# 本脚本位于 scripts/ 下，因此仓库根目录是其上级目录。
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"

# shellcheck disable=SC1090
source "$HERE/versions.env"

FAIL=0
if ! grep -q "ghcr.io/tencent/loopforge:${LOOPFORGE_VERSION}" "$HERE/compose.yaml"; then
  echo "漂移：compose 的 loopforge 镜像 != ${LOOPFORGE_VERSION}"; FAIL=1
fi
if grep -q "ghcr.io/tencent/loopforge:" "$HERE/compose.yaml"; then
  # 确认不存在其他 loopforge tag
  OTHER="$(grep -oE 'ghcr.io/tencent/loopforge:[^ "]+' "$HERE/compose.yaml" | sort -u | grep -v "ghcr.io/tencent/loopforge:${LOOPFORGE_VERSION}" || true)"
  [ -z "$OTHER" ] || { echo "漂移：出现意外的 loopforge tag：$OTHER"; FAIL=1; }
fi
if ! grep -q "mysql:${MYSQL_VERSION}" "$HERE/compose.yaml"; then
  echo "漂移：compose 的 mysql 镜像 != ${MYSQL_VERSION}"; FAIL=1
fi

[ "$FAIL" -eq 0 ] && { echo "版本校验：通过（loopforge ${LOOPFORGE_VERSION}, mysql ${MYSQL_VERSION}, cbm ${CBM_VERSION}）"; exit 0; }
exit 1
