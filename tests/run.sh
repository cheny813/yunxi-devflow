#!/usr/bin/env bash
# 运行本目录下的所有契约测试。
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOTAL_FAIL=0
for t in "$ROOT"/tests/test_*.sh; do
  echo "==== $(basename "$t") ===="
  bash "$t"
  TOTAL_FAIL=$((TOTAL_FAIL + $?))
done
echo "==== TOTAL_FAIL=$TOTAL_FAIL ===="
[ "$TOTAL_FAIL" -eq 0 ]
