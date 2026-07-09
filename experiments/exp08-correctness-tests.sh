#!/usr/bin/env bash
# exp08 — 正确性取证（跑单测）。
# 对「难以端到端演示、但有单测覆盖」的报告结论，跑对应单测并打印通过情况作为证据。
# 这些结论的性质是「逻辑正确性」，其证据是确定性单测通过（而非计时）。
# 自包含、可重复、幂等：只跑 cargo test（编译进项目自有 target/，非全局污染）；
# 不装任何 R 包、不联网跑测（5 组均为纯内存单测）、不碰用户全局环境。
set -uo pipefail

echo "### exp08: 拓扑序 / 并行编排 / sync 不漂移 / lockfile v1–v3 兼容 / 整合校验 等「逻辑正确性」结论 —— 由确定性单元测试通过取证（非计时）"

# ── 1) 定位仓库根并进入（cargo 必须在项目内运行；agent 线程每次 bash 会重置 cwd，故显式 cd）──
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || { echo "无法进入仓库根：$ROOT"; exit 1; }
echo "repo: $ROOT"

# ── 2) 临时目录存放每组 cargo 原始输出，退出即清理（幂等、不留垃圾）──
WORK="$(mktemp -d "${TMPDIR:-/tmp}/exp08.XXXXXX")" || { echo "mktemp 失败"; exit 1; }
trap 'rm -rf "$WORK"' EXIT

# ── 3) timeout 兼容：本机有 GNU timeout；否则退化为直接运行 ──
if command -v timeout >/dev/null 2>&1; then TO=timeout
elif command -v gtimeout >/dev/null 2>&1; then TO=gtimeout
else TO=""; fi
run_to() {  # 用法：run_to <秒> <命令...>
  local s="$1"; shift
  if [ -n "$TO" ]; then "$TO" "$s" "$@"; else "$@"; fi
}

# ── 4) 预编译测试二进制一次（dev profile）；后续按过滤器多次运行都复用，避免逐组重复编译 ──
echo
echo "# 预编译 lib 测试二进制（一次；后续过滤运行复用）…"
if ! run_to 480 cargo test --lib --no-run >/dev/null 2>&1; then
  echo "WARN: 预编译超时/失败，后续各组会自行触发编译（或落入 ERROR 分支）"
fi

# ── 5) 逐组跑 cargo test --lib <filter>，抓取 "test result:" 行作为证据 ──
#    过滤器是「测试全路径」的子串匹配，例如 lockfile::tests::* 与 sync_from_lock_..._lockfile 都含 "lockfile"。
#    每组格式："<键>|<中文说明>|<cargo 过滤器>"
#    注意：数组名不能用 GROUPS——它是 bash 保留特殊变量（当前用户所属组的 GID 数组），赋值会被静默忽略。
THEMES=(
  "topo|拓扑序：依赖先于依赖者（chain / diamond / 独立 / 空索引回退名字序）|topo"
  "parallel|并行编排：每项都执行 / 并发=1 也全跑 / 错误传播 / 空集合 OK|parallel"
  "sync_plan|sync 不漂移：装锁定的精确版本 / v2 自包含 / 无来源即报错|sync_plan"
  "lockfile|lockfile v1/v2/v3 兼容 + 往返一致 + 非法行拒绝 + 坏锁文件被拒|lockfile"
  "verify|整合校验：SHA256 / MD5 / skip / mismatch 分派正确|verify"
)

printf '\n%-10s | %-6s | %-6s | %-6s | %-6s | %s\n' "组/group" "匹配" "通过" "失败" "跳过" "判定"
printf -- '-----------+--------+--------+--------+--------+------------------\n'

TOTAL_PASS=0
TOTAL_FAIL=0
TOTAL_MATCH=0
GROUPS_OK=0
GROUPS_TOTAL=0
declare -a EVIDENCE=()

for g in "${THEMES[@]}"; do
  IFS='|' read -r key desc filter <<<"$g"
  GROUPS_TOTAL=$((GROUPS_TOTAL + 1))
  out="$WORK/$key.txt"
  run_to 180 cargo test --lib "$filter" >"$out" 2>&1
  rc=$?

  # libtest 的汇总行形如：test result: ok. 4 passed; 0 failed; 0 ignored; ... filtered out; ...
  tr_line="$(grep -E '^test result:' "$out" | tail -1)"

  if [ -z "$tr_line" ]; then
    # 无汇总行 = 编译失败 / 超时（rc=124）等
    printf '%-10s | %-6s | %-6s | %-6s | %-6s | %s\n' "$key" "?" "?" "?" "?" "ERROR(rc=$rc,无结果)"
    EVIDENCE+=("[$key] $desc")
    EVIDENCE+=("    → 无 'test result' 行（rc=$rc；下方为 cargo 末 15 行原始输出）")
    while IFS= read -r ln; do EVIDENCE+=("      | $ln"); done < <(tail -15 "$out")
    continue
  fi

  passed="$(printf '%s' "$tr_line" | grep -oE '[0-9]+ passed'  | grep -oE '^[0-9]+')"; passed="${passed:-0}"
  failed="$(printf '%s' "$tr_line" | grep -oE '[0-9]+ failed'  | grep -oE '^[0-9]+')"; failed="${failed:-0}"
  ignored="$(printf '%s' "$tr_line" | grep -oE '[0-9]+ ignored' | grep -oE '^[0-9]+')"; ignored="${ignored:-0}"
  matched=$((passed + failed))  # 该过滤器实际匹配到的测试数（不含 filtered out）

  # 判定：整体 ok. + 匹配>0 + 无失败，才算 PASS（"匹配=0" 视作 WARN，防过滤器写错造成假阳性）
  if grep -qE '^test result: ok\.' "$out" && [ "$matched" -gt 0 ] && [ "$failed" -eq 0 ]; then
    verdict="PASS"; GROUPS_OK=$((GROUPS_OK + 1))
  elif [ "$matched" -eq 0 ]; then
    verdict="WARN(0 匹配)"
  else
    verdict="FAIL"
  fi

  printf '%-10s | %-6s | %-6s | %-6s | %-6s | %s\n' "$key" "$matched" "$passed" "$failed" "$ignored" "$verdict"
  EVIDENCE+=("[$key] $desc")
  EVIDENCE+=("    → $tr_line")
  TOTAL_PASS=$((TOTAL_PASS + passed))
  TOTAL_FAIL=$((TOTAL_FAIL + failed))
  TOTAL_MATCH=$((TOTAL_MATCH + matched))
done

# ── 6) 每组打印其原始 "test result" 行（证据来源透明可溯）──
echo
echo "# 每组 test result 行（原始证据）"
for l in "${EVIDENCE[@]}"; do echo "$l"; done

# ── 7) 汇总指标 ──
echo
echo "指标: 组数(groups)          = $GROUPS_TOTAL"
echo "指标: 通过的组(groups PASS) = $GROUPS_OK"
echo "指标: 匹配测试数(tests run) = $TOTAL_MATCH"
echo "指标: 通过(passed)          = $TOTAL_PASS"
echo "指标: 失败(failed)          = $TOTAL_FAIL"

echo
echo "# 说明：以上结论的性质是「逻辑正确性」，证据即确定性单测通过（可重复、非计时）。"

if [ "$GROUPS_OK" -eq "$GROUPS_TOTAL" ] && [ "$TOTAL_FAIL" -eq 0 ] && [ "$TOTAL_MATCH" -gt 0 ]; then
  echo "### RESULT: ${GROUPS_OK}/${GROUPS_TOTAL} 组正确性单测全绿 —— 拓扑序/并行编排/sync 不漂移/lockfile v1–v3 兼容/整合校验 共 ${TOTAL_MATCH} 个单测 ${TOTAL_PASS} 通过 ${TOTAL_FAIL} 失败；「逻辑正确性」结论有确定性单测取证"
else
  echo "### RESULT: 正确性取证未全绿 —— ${GROUPS_OK}/${GROUPS_TOTAL} 组通过，共 ${TOTAL_MATCH} 个单测中 ${TOTAL_FAIL} 失败（详见上方各组 test result 行）"
fi
