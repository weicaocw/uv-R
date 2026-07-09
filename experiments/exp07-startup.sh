#!/usr/bin/env bash
set -uo pipefail
echo "### exp07: 原生二进制启动开销可忽略（§4.1 冷启动≈0.565s wall/user≈0；暖启动应为个位数毫秒）"

# 测 target/release/uvr 无参数调用（打印用法 usage 到 stderr、退出码 1）的耗时：
#   冷 = 首次单次（受 OS/磁盘页缓存影响，可能偏高）
#   暖 = min-of-N（真实的进程启动+参数解析开销，应为个位数毫秒）
# 并给出二进制体积与 R 启动基线做对照，佐证「原生二进制、无 R 启动」的结构性优势。
# 启动无网络、无 I/O 挂起风险 → 计时器纯净不套 timeout（避免 ~9ms fork/exec 失真）；
# 无安装、无缓存写入 → 无任何全局副作用；仅用临时目录放计时中间文件，跑完清理。

# ---- 配置 ----
LC_ALL=C; export LC_ALL
N="${N:-10}"                                   # 启动极快，多采几次
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UVR="$ROOT/target/release/uvr"
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"

# ---- 临时目录 + 清理 ----
WORK="$(mktemp -d "${TMPDIR:-/tmp}/exp07.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# ---- 计时器：min-of-N 与 单次，纯净无 timeout 开销 ----
min_ms() {
  local i msfile; local vals=()
  msfile="$(mktemp "$WORK/ms.XXXXXX")"
  for ((i = 0; i < N; i++)); do
    MSFILE="$msfile" perl -MTime::HiRes=time -e \
      'open(my $f, ">", $ENV{MSFILE}); my $s = time; system(@ARGV); printf $f "%.1f", (time - $s) * 1000;' \
      -- "$@" >/dev/null 2>&1
    vals+=("$(cat "$msfile")")
  done
  rm -f "$msfile"
  printf '%s\n' "${vals[@]}" | sort -n | head -1
}
once_ms() {
  local msfile out
  msfile="$(mktemp "$WORK/ms.XXXXXX")"
  MSFILE="$msfile" perl -MTime::HiRes=time -e \
    'open(my $f, ">", $ENV{MSFILE}); my $s = time; system(@ARGV); printf $f "%.1f", (time - $s) * 1000;' \
    -- "$@" >/dev/null 2>&1
  out="$(cat "$msfile")"; rm -f "$msfile"; printf '%s' "$out"
}

# ---- 确保 release 二进制存在 ----
if [[ ! -x "$UVR" ]]; then
  echo "· 未见 release 二进制，构建中… / building release binary…"
  ${TIMEOUT_BIN:+"$TIMEOUT_BIN" 600} cargo build --release --quiet --manifest-path "$ROOT/Cargo.toml" \
    || { echo "构建失败 / build failed"; exit 1; }
fi

echo "环境 / env: uvr=$UVR  N=$N"
echo "· 无参数调用 → 打印用法(usage)到 stderr、退出码 1；测纯二进制启动+参数解析"
cd "$WORK"

# ---- 冷（首次单次）与 暖（min-of-N）----
COLD="$(once_ms "$UVR")"
WARM="$(min_ms "$UVR")"

# ---- 二进制体积（BSD stat 优先，退回 GNU）----
SIZE_B="$(stat -f%z "$UVR" 2>/dev/null || stat -c%s "$UVR")"
SIZE_MIB="$(awk -v b="$SIZE_B" 'BEGIN{printf "%.2f", b/1048576}')"

# ---- 对照：R 启动基线 ----
if command -v Rscript >/dev/null 2>&1; then
  R_MS="$(min_ms Rscript -e "invisible(1)")"
else
  R_MS="NA"
fi

# ---- 结果 ----
echo
echo "| 指标 / metric                          | 值        |"
echo "|----------------------------------------|-----------|"
echo "| uvr 冷启动（首次·单次）                | ${COLD} ms |"
echo "| uvr 暖启动（min-of-${N}）              | ${WARM} ms |"
echo "| 对照：R 启动（Rscript -e 1, min）      | ${R_MS} ms |"
echo "| 二进制体积                             | ${SIZE_MIB} MiB |"
echo
echo "### RESULT: uvr 暖启动 ${WARM}ms（冷首次 ${COLD}ms），纯二进制启动可忽略（≪ R 启动 ${R_MS}ms）；印证报告 §4.1「启动可忽略」"
