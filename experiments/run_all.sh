#!/usr/bin/env bash
# run_all.sh — 按文件名排序，串行运行 experiments/ 下的每个 exp*.sh。
# 串行是为了计时不互相干扰。每个脚本的完整输出原样打印，前后加分隔与退出码。
# 自包含、幂等：各 exp 脚本自己用临时目录并跑完清理，本脚本不引入任何全局副作用。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# 每个脚本的总超时（秒），可用环境变量 EXP_TIMEOUT 覆盖。
EXP_TIMEOUT="${EXP_TIMEOUT:-240}"
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
run_to() { local s="$1"; shift; if [ -n "$TIMEOUT_BIN" ]; then "$TIMEOUT_BIN" "$s" "$@"; else "$@"; fi; }

echo "# run_all.sh — 运行环境与日期"
echo "date: $(date)"
echo "uname: $(uname -a)"
echo "每脚本超时: ${EXP_TIMEOUT}s   timeout: ${TIMEOUT_BIN:-<无>}"
echo

# 按文件名排序依次运行
for s in $(ls "$DIR"/exp*.sh | sort); do
  name="$(basename "$s")"
  echo "==================================================================="
  echo ">>> BEGIN $name"
  echo "==================================================================="
  run_to "$EXP_TIMEOUT" bash "$s"
  rc=$?
  echo
  echo "<<< END $name (exit=$rc)"
  echo
done
