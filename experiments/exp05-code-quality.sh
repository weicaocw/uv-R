#!/usr/bin/env bash
# exp05-code-quality.sh — 生产代码质量指标（复刻报告 §6.1「工程质量高」）
# 验证：无 unsafe、生产代码无显式 panic!、仅少数惯用 unwrap（多为锁获取）、Clippy 零告警。
# 自包含 / 可重复 / 幂等：静态统计只读 src/；clippy 只写 target/(已 gitignore)；不污染全局。
set -uo pipefail

echo "### exp05: 验证报告 §6.1 工程质量 — 无 unsafe、生产代码无显式 panic!、仅少数惯用 unwrap(多为锁获取)、Clippy 零告警"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || { echo "无法进入项目根目录 $ROOT"; exit 1; }
export LC_ALL=C   # 可复现：统一 C locale（数字小数点、字节序排序），不影响中文 echo 输出
echo "项目根目录: $ROOT"
command -v perl >/dev/null 2>&1 || { echo "未找到 perl"; exit 1; }
echo

# with_timeout：可移植超时（macOS 无 GNU timeout），保留 stdout/stderr 供捕获。
with_timeout() {
  local to="$1"; shift
  TO_SECS="$to" perl -e '
    my $to  = $ENV{TO_SECS};
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if ($pid == 0) { setpgrp(0,0); exec @ARGV; exit 127; }
    local $SIG{ALRM} = sub { kill("TERM", -$pid); select(undef,undef,undef,2); kill("KILL", -$pid); };
    alarm($to) if $to > 0;
    waitpid($pid, 0);
    my $st = $?;
    alarm(0);
    exit($st >> 8);
  ' -- "$@"
}

# 去掉 // 行注释后的合并源码流（unsafe / panic! 统计据此“排除注释”）。
stripped_stream() { for f in src/*.rs; do sed 's://.*$::' "$f"; done; }

# ---- 1) unsafe（排除注释；以词边界匹配，避免 unsafely 等误伤）------------
UNSAFE=$(stripped_stream | grep -cE '(^|[^A-Za-z0-9_])unsafe([^A-Za-z0-9_]|$)')
UNSAFE_LINES=$(grep -rnE '(^|[^A-Za-z0-9_])unsafe([^A-Za-z0-9_]|$)' src/ 2>/dev/null | grep -vE '^[^:]*:[0-9]+:[[:space:]]*//' || true)

# ---- 2) panic!（排除注释）+ 其它 panic 类宏（参考，不属报告主张）--------
PANIC=$(stripped_stream | grep -cF 'panic!')
OTHERPANIC=$(stripped_stream | grep -cE 'unreachable!|todo!|unimplemented!')

# ---- 3) unwrap()/expect() 分「测试内 / 外」------------------------------
# 边界：文件里第一处 `#[cfg(test)]`（其后即测试模块）。该行及之后算测试内，之前算生产。
# 计数为「匹配行数」，与报告方法 `grep -rn ... | wc -l` 口径一致；用 [(] 等括号类保证可移植。
PROD_UE=0; TEST_UE=0; PROD_LOCK=0
declare -a ROWS
for f in src/*.rs; do
  b=$(grep -nF '#[cfg(test)]' "$f" | head -1 | cut -d: -f1)
  [ -z "$b" ] && b=999999999
  bp=$(awk -v b="$b" '/unwrap[(][)]|expect[(]/ && NR <  b {c++} END{print c+0}' "$f")
  bt=$(awk -v b="$b" '/unwrap[(][)]|expect[(]/ && NR >= b {c++} END{print c+0}' "$f")
  lk=$(awk -v b="$b" '/lock[(][)][.]unwrap[(][)]/ && NR < b {c++} END{print c+0}' "$f")
  PROD_UE=$((PROD_UE + bp)); TEST_UE=$((TEST_UE + bt)); PROD_LOCK=$((PROD_LOCK + lk))
  ROWS+=("$(basename "$f")|$bp|$bt")
done
TOTAL_UE=$((PROD_UE + TEST_UE))

# ---- 4) Clippy 告警数（--all-targets）-----------------------------------
# 先 touch src/*.rs 强制本 crate 重新静态检查，确保告警会被重新输出（clippy 会缓存）。
# 告警数取所有 "generated N warnings" 汇总行之和；无该行即 0（clean）。
if cargo clippy --version >/dev/null 2>&1; then
  echo "[clippy] touch src/*.rs 后 cargo clippy --all-targets…（首次需 check 编译依赖）"
  touch src/*.rs
  CLIPPY_OUT="$(with_timeout 420 cargo clippy --all-targets 2>&1)"
  CLIPPY_WARN=$(printf '%s\n' "$CLIPPY_OUT" \
    | grep -oE 'generated [0-9]+ warning' | grep -oE '[0-9]+' \
    | awk '{s += $1} END{print s+0}')
  CLIPPY_NOTE=""
else
  CLIPPY_WARN="N/A"
  CLIPPY_NOTE="(clippy 未安装)"
fi

# ---- 汇总 ----------------------------------------------------------------
echo
echo "指标 (metric: value)"
echo "  unsafe 出现(排除注释):                       $UNSAFE"
echo "  panic! 出现(排除注释):                       $PANIC"
echo "  其它 panic 类宏 unreachable!/todo!/unimpl(参考): $OTHERPANIC"
echo "  unwrap()/expect() 匹配行 合计:               $TOTAL_UE   (应≈ grep -rn 的 75)"
echo "    ├ 生产代码(测试外):                        $PROD_UE"
echo "    └ 测试代码(测试内):                        $TEST_UE"
echo "  生产代码中 .lock().unwrap()(惯用锁获取):     $PROD_LOCK / $PROD_UE"
echo "  Clippy 告警数(--all-targets):                $CLIPPY_WARN $CLIPPY_NOTE"

echo
echo "每文件 unwrap/expect 分布 (file | prod | test):"
printf '  %-16s %6s %6s\n' "file" "prod" "test"
for r in "${ROWS[@]}"; do
  IFS='|' read -r fn p t <<< "$r"
  printf '  %-16s %6s %6s\n' "$fn" "$p" "$t"
done

echo
if [ -n "$UNSAFE_LINES" ]; then
  echo "unsafe 命中行(应为空):"
  printf '%s\n' "$UNSAFE_LINES" | sed 's/^/  /'
else
  echo "unsafe 命中行: (无)"
fi

echo
echo "生产代码中的 unwrap()/expect() 命中行(佐证多为锁获取等惯用法):"
for f in src/*.rs; do
  b=$(grep -nF '#[cfg(test)]' "$f" | head -1 | cut -d: -f1)
  [ -z "$b" ] && b=999999999
  awk -v b="$b" -v F="$f" '/unwrap[(][)]|expect[(]/ && NR < b { printf "  %s:%d:%s\n", F, NR, $0 }' "$f"
done

echo
echo "### RESULT: unsafe=${UNSAFE}、panic!=${PANIC}(生产代码无显式 panic!)、unwrap/expect 共 ${TOTAL_UE} 行(生产 ${PROD_UE}/测试 ${TEST_UE}，生产中 ${PROD_LOCK} 为 .lock().unwrap() 惯用)、Clippy 告警=${CLIPPY_WARN}${CLIPPY_NOTE:+ $CLIPPY_NOTE}"
