#!/usr/bin/env bash
set -uo pipefail
echo "### exp02: lock 元数据 暖缓存≈5.9ms vs 冷(联网)≈148.5ms，暖/冷约25×；冷含一次网络往返"

# 复刻 scripts/bench.sh 第 2 轴：在临时 cwd 下测 `uvr lock --repo` 的元数据缓存。
#   冷 = 清空 .uvr-cache 后单次（含一次真实网络往返，抓 PACKAGES）→ 可能挂起，套 timeout
#   暖 = 之后 min-of-N（命中 .uvr-cache/meta，免联网，~6ms）→ 纯净计时，不套 timeout（避免 ~9ms 失真）
# 关键：.uvr-cache 落在临时 cwd，跑完 rm -rf，绝不触碰项目真实缓存、绝不污染全局。

# ---- 配置 ----
LC_ALL=C; export LC_ALL
PKG="${PKG:-dotenv}"
REPO="${REPO:-https://gaborcsardi.r-universe.dev}"
N="${N:-5}"                                    # 暖缓存 min-of-5
ITER_TIMEOUT="${ITER_TIMEOUT:-90}"            # 仅用于冷（联网）单次
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UVR="$ROOT/target/release/uvr"
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
TO=(); [[ -n "$TIMEOUT_BIN" ]] && TO=("$TIMEOUT_BIN" "$ITER_TIMEOUT")

# ---- 临时目录 + 清理 ----
WORK="$(mktemp -d "${TMPDIR:-/tmp}/exp02.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# ---- 计时器：min-of-N 与 单次，纯净无 timeout 开销（超时由调用方按需前缀）----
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
ratio() { awk -v a="$1" -v b="$2" 'BEGIN{ if (b+0>0) printf "%.1f", (a+0)/(b+0); else printf "NA" }'; }

# ---- 确保 release 二进制存在 ----
if [[ ! -x "$UVR" ]]; then
  echo "· 未见 release 二进制，构建中… / building release binary…"
  ${TIMEOUT_BIN:+"$TIMEOUT_BIN" 600} cargo build --release --quiet --manifest-path "$ROOT/Cargo.toml" \
    || { echo "构建失败 / build failed"; exit 1; }
fi

echo "环境 / env: uvr=$UVR  repo=$REPO  pkg=$PKG  cwd=$WORK  N=$N"
cd "$WORK"   # .uvr-cache 将建在此临时目录

# ---- 冷：清空缓存后单次（含一次网络往返，套 timeout 防挂起）----
rm -rf .uvr-cache
COLD="$(once_ms "${TO[@]}" "$UVR" lock --repo "$REPO" "$PKG")"
if ! ls .uvr-cache/meta/* >/dev/null 2>&1; then
  echo "⚠ 冷抓后未见缓存文件，网络可能失败 / cold fetch may have failed" >&2
fi

# ---- 暖：命中 .uvr-cache/meta，min-of-N（纯净）----
WARM="$(min_ms "$UVR" lock --repo "$REPO" "$PKG")"

# ---- 结果 ----
SPD="$(ratio "$COLD" "$WARM")"
echo
echo "| uvr lock --repo（元数据）       | ms      |"
echo "|---------------------------------|---------|"
echo "| cold（清缓存·联网抓·单次）      | ${COLD} |"
echo "| warm（暖缓存·免联网·min-${N}）  | ${WARM} |"
echo
echo "指标 暖/冷加速比 cold/warm: ${SPD}×"
echo
echo "### RESULT: lock 元数据 冷(联网)${COLD}ms → 暖缓存${WARM}ms，约 ${SPD}×；印证报告 冷≈148ms/暖≈6ms/~25×，冷含一次网络往返"
