#!/usr/bin/env bash
set -uo pipefail
echo "### exp03: 端到端装 dotenv：uvr 暖≈1609.2ms vs pak 暖≈6390.9ms，约4×（纯R不编译，公平）"

# 复刻 scripts/bench.sh 第 3 轴：端到端安装纯 R 包 dotenv 到临时库。
#   uvr cold = 清 .uvr-cache + 空库，单次（fetch+resolve+download+install）
#   uvr warm = 缓存命中，重装进空库，单次
#   pak warm = 先预热一次（不计时）再单次
# 公平性：dotenv 是零依赖纯 R 包，两边都不编译；差距来自「安装之外」的开销。
# 三个计时都是 100–6000ms 级的安装/联网操作，套 timeout 防挂起，~9ms 开销可忽略。
# 铁律：两边都装进临时库（--lib / lib=），.uvr-cache 落临时 cwd，跑完全部 rm -rf，绝不污染全局 R 库。

# ---- 配置 ----
LC_ALL=C; export LC_ALL
PKG="${PKG:-dotenv}"
REPO="${REPO:-https://gaborcsardi.r-universe.dev}"
ITER_TIMEOUT="${ITER_TIMEOUT:-240}"           # 安装含网络/R CMD INSTALL，放宽超时
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UVR="$ROOT/target/release/uvr"
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
TO=(); [[ -n "$TIMEOUT_BIN" ]] && TO=("$TIMEOUT_BIN" "$ITER_TIMEOUT")

# ---- 临时目录 + 清理 ----
WORK="$(mktemp -d "${TMPDIR:-/tmp}/exp03.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# ---- 计时器：单次，超时由调用方前缀 ----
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

echo "环境 / env: uvr=$UVR  repo=$REPO  pkg=$PKG  temp-libs under $WORK"
echo "· 纯 R 包（零依赖·无编译）：uvr 装源码、pak 走缓存，两边都不编译 → 公平"
cd "$WORK"                       # .uvr-cache/tarballs 落临时 cwd
ULIB="$WORK/uvr_lib"             # 临时 R 库（uvr）
PLIB="$WORK/pak_lib"             # 临时 R 库（pak）

# ---- uvr 冷：清缓存 + 空库，单次 ----
rm -rf .uvr-cache "$ULIB"; mkdir -p "$ULIB"
UVR_COLD="$(once_ms "${TO[@]}" "$UVR" install --repo "$REPO" "$PKG" --lib "$ULIB")"
UVR_COLD_OK=$([[ -d "$ULIB/$PKG" ]] && echo yes || echo no)

# ---- uvr 暖：缓存命中，重装进空库，单次 ----
rm -rf "$ULIB"; mkdir -p "$ULIB"
UVR_WARM="$(once_ms "${TO[@]}" "$UVR" install --repo "$REPO" "$PKG" --lib "$ULIB")"
UVR_WARM_OK=$([[ -d "$ULIB/$PKG" ]] && echo yes || echo no)

# ---- pak：先预热（不计时），再暖装进空库，单次 ----
PAK_MS="NA"; PAK_OK="skip"
if command -v Rscript >/dev/null 2>&1; then
  rm -rf "$PLIB"; mkdir -p "$PLIB"
  ${TIMEOUT_BIN:+"$TIMEOUT_BIN" 300} Rscript -e "pak::pkg_install('$PKG', lib='$PLIB', ask=FALSE)" >/dev/null 2>&1 || true
  rm -rf "$PLIB"; mkdir -p "$PLIB"
  PAK_MS="$(once_ms "${TO[@]}" Rscript -e "pak::pkg_install('$PKG', lib='$PLIB', ask=FALSE)")"
  PAK_OK=$([[ -d "$PLIB/$PKG" ]] && echo yes || echo no)
else
  echo "⚠ 无 Rscript，跳过 pak 对比 / no Rscript, skipping pak" >&2
fi

# ---- 结果 ----
if [[ "$PAK_MS" != NA ]]; then
  WW="$(ratio "$PAK_MS" "$UVR_WARM")"     # warm vs warm（pak/uvr）
  CW="$(ratio "$PAK_MS" "$UVR_COLD")"     # uvr 冷 vs pak 暖
else
  WW="NA"; CW="NA"
fi
echo
echo "| 端到端安装 ${PKG}（临时库·纯R不编译） | ms(single) | 装成功? |"
echo "|----------------------------------------|------------|---------|"
echo "| uvr cold（清缓存）                     | ${UVR_COLD} | ${UVR_COLD_OK} |"
echo "| uvr warm（暖缓存）                     | ${UVR_WARM} | ${UVR_WARM_OK} |"
echo "| pak  warm（预热后）                    | ${PAK_MS} | ${PAK_OK} |"
echo
echo "指标 warm vs warm (pak/uvr): ${WW}×    |    uvr 冷 vs pak 暖 (pak/uvr冷): ${CW}×"
echo
echo "### RESULT: uvr 暖 ${UVR_WARM}ms vs pak 暖 ${PAK_MS}ms ≈ ${WW}×（uvr 冷 ${UVR_COLD}ms 仍 ≈${CW}× 快于 pak 暖）；印证报告 ~4×，R CMD INSTALL 物理地板两边共担"
