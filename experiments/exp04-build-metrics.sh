#!/usr/bin/env bash
# exp04-build-metrics.sh — 构建与规模指标（复刻报告 §4.1）
# 验证：冷构建≈35.9s(累计CPU≈192s)、增量≈6.13s、二进制≈3.14MiB、源码2447行、
#       单元测试69通过/0失败/3跳过、依赖≈140(cargo tree 141 行)。
# 自包含 / 可重复 / 幂等：只碰 target/(已 gitignore)；不装任何东西、不污染全局。
set -uo pipefail

echo "### exp04: 验证报告 §4.1 — 冷构建≈35.9s(CPU≈192s)、增量≈6.13s、二进制≈3.14MiB、源码2447行、单测69/0/3、依赖≈140(cargo tree 141行)"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || { echo "无法进入项目根目录 $ROOT"; exit 1; }
export LC_ALL=C   # 可复现：数字用「.」小数点（用户环境为法语 locale，否则 awk 会打成「3,14」）
echo "项目根目录: $ROOT"
command -v cargo >/dev/null 2>&1 || { echo "未找到 cargo，无法测构建"; exit 1; }
command -v perl  >/dev/null 2>&1 || { echo "未找到 perl，无法计时";  exit 1; }
echo

# ---------------------------------------------------------------------------
# 可移植的「计时 + 超时」助手。macOS 不自带 GNU timeout，也不能用 `date +%N`，
# 故用 perl：Time::HiRes 取墙上时间；times() 的 cuser+csys 取子进程累计 CPU；
# alarm() 实现超时（对整个进程组发 TERM→KILL，确保 cargo 及其 rustc 子进程被清掉）。
# ---------------------------------------------------------------------------
# timed_build TIMEOUT_SECS CMD... : 抑制命令输出，向 stdout 打印 "<wall_s> <cpu_s>"。
timed_build() {
  local to="$1"; shift
  local rf; rf="$(mktemp)"
  TO_SECS="$to" RESFILE="$rf" perl -MTime::HiRes=time -e '
    open(my $o, ">", $ENV{RESFILE}) or die "open: $!";
    my $to  = $ENV{TO_SECS};
    my $s   = time;
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if ($pid == 0) { setpgrp(0,0); exec @ARGV; exit 127; }
    local $SIG{ALRM} = sub { kill("TERM", -$pid); select(undef,undef,undef,2); kill("KILL", -$pid); };
    alarm($to) if $to > 0;
    waitpid($pid, 0);
    alarm(0);
    my $w = time - $s;
    my @t = times();                 # (user, sys, cuser, csys)
    printf $o "%.2f %.2f\n", $w, $t[2] + $t[3];
    close($o);
  ' -- "$@" >/dev/null 2>&1
  cat "$rf"; rm -f "$rf"
}
# with_timeout TIMEOUT_SECS CMD... : 保留命令 stdout/stderr（供上层捕获），仅加超时。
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

# ---- 1) 冷构建（全量）：cargo clean 后计时 --------------------------------
echo "[1/6] 冷构建：cargo clean 后 cargo build --release（约 30-40s）…"
cargo clean 2>/dev/null
COLD_RES="$(timed_build 300 cargo build --release)"
read -r COLD_WALL COLD_CPU <<< "$COLD_RES"
: "${COLD_WALL:=NA}" "${COLD_CPU:=NA}"

# ---- 2) 增量构建：touch src/main.rs 后重编（只应重编 uvr 自身）-----------
echo "[2/6] 增量构建：touch src/main.rs 后 cargo build --release…"
touch src/main.rs
INCR_RES="$(timed_build 180 cargo build --release)"
read -r INCR_WALL INCR_CPU <<< "$INCR_RES"
: "${INCR_WALL:=NA}" "${INCR_CPU:=NA}"

# ---- 3) 二进制体积 -------------------------------------------------------
echo "[3/6] 二进制体积…"
BIN="target/release/uvr"
if [ -f "$BIN" ]; then
  BYTES=$(stat -f%z "$BIN" 2>/dev/null || stat -c%s "$BIN" 2>/dev/null || wc -c < "$BIN" | tr -d ' ')
else
  BYTES=0
fi
MIB=$(awk -v b="$BYTES" 'BEGIN{ printf "%.2f", b/1048576 }')

# ---- 4) 源码规模：wc -l src/*.rs 总行数 ----------------------------------
echo "[4/6] 源码规模…"
LOC=$(wc -l src/*.rs | tail -1 | awk '{print $1}')

# ---- 5) 单元测试：cargo test，累加所有 "test result:" 行 -----------------
echo "[5/6] cargo test（累加所有 test result 行）…"
TEST_OUT="$(with_timeout 420 cargo test 2>&1)"
TRES="$(printf '%s\n' "$TEST_OUT" | awk '
  /test result:/ {
    for (i = 1; i <= NF; i++) {
      if ($i ~ /^passed/)  p += $(i-1);
      if ($i ~ /^failed/)  f += $(i-1);
      if ($i ~ /^ignored/) g += $(i-1);
    }
  }
  END { printf "%d %d %d\n", p+0, f+0, g+0 }')"
read -r T_PASS T_FAIL T_IGN <<< "$TRES"
: "${T_PASS:=0}" "${T_FAIL:=0}" "${T_IGN:=0}"

# ---- 6) 依赖规模 ---------------------------------------------------------
echo "[6/6] 依赖规模（cargo tree）…"
DEPS_TREE=$(cargo tree 2>/dev/null | wc -l | tr -d ' ')
DEPS_UNIQ=$(cargo tree --prefix none 2>/dev/null | awk 'NF{print $1}' | sort -u | wc -l | tr -d ' ')
DEPS_LS=$(ls target/release/deps 2>/dev/null | wc -l | tr -d ' ')

# ---- 汇总 ----------------------------------------------------------------
echo
echo "指标 (metric: value)"
echo "  冷构建 wall (s):               $COLD_WALL"
echo "  冷构建 累计CPU (s):            $COLD_CPU"
echo "  增量构建 wall (s):             $INCR_WALL"
echo "  二进制 字节 (bytes):           $BYTES"
echo "  二进制 体积 (MiB):             $MIB"
echo "  源码规模 (行, src/*.rs 合计):  $LOC"
echo "  单元测试 通过:                 $T_PASS"
echo "  单元测试 失败:                 $T_FAIL"
echo "  单元测试 跳过:                 $T_IGN"
echo "  依赖 cargo tree (行):          $DEPS_TREE"
echo "  依赖 唯一 crate 数:            $DEPS_UNIQ"
echo "  target/release/deps 文件数:    $DEPS_LS"
echo
echo "每文件源码行数 (wc -l src/*.rs):"
wc -l src/*.rs | sed 's/^/  /'

echo
echo "### RESULT: 冷构建 ${COLD_WALL}s(CPU ${COLD_CPU}s)、增量 ${INCR_WALL}s、二进制 ${MIB}MiB(${BYTES}B)、源码 ${LOC} 行、单测 ${T_PASS}通过/${T_FAIL}失败/${T_IGN}跳过、依赖 cargo tree ${DEPS_TREE} 行(${DEPS_UNIQ} 唯一 crate)"
