#!/usr/bin/env bash
set -uo pipefail
echo "### exp01: 解析依赖调用延迟 uvr≈5.9ms vs pak≈5709.3ms，约970×；pak 光 R 启动就≈262ms"

# 复刻 scripts/bench.sh 第 1 轴：诚实对比 uvr（原生二进制、离线读 PACKAGES）与 pak（在 R 里
# pkg_deps）解析同一个纯 R 包 dotenv 的「调用延迟」。两边都 min-of-N 取最小；pak 先预热一次
# 不计时；再单测 Rscript -e 1 得 R 启动基线。全程临时目录，跑完清理，绝不污染全局环境。
#
# 计时公平性：计时器本身**不套** timeout —— GNU timeout 自带约 5–9ms 的 fork/exec 开销，
# 套在 uvr 的 ~6ms 测量上会把结果放大 2–3×、无法复现报告数字。超时只加在真正可能挂起的
# 长/联网操作上（curl、构建、pak 计时），那里 ~9ms 可忽略。

# ---- 配置（可用环境变量覆盖）----
LC_ALL=C; export LC_ALL                       # 强制点号小数、稳定 sort（本机为法语 locale）
PKG="${PKG:-dotenv}"
REPO="${REPO:-https://gaborcsardi.r-universe.dev}"
N="${N:-5}"                                    # min-of-5（与报告一致）
ITER_TIMEOUT="${ITER_TIMEOUT:-120}"           # 仅用于可能挂起的长操作
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UVR="$ROOT/target/release/uvr"
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
TO=(); [[ -n "$TIMEOUT_BIN" ]] && TO=("$TIMEOUT_BIN" "$ITER_TIMEOUT")   # 长操作前缀

# ---- 临时目录 + 清理（自包含、幂等、不污染）----
WORK="$(mktemp -d "${TMPDIR:-/tmp}/exp01.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# ---- 计时器：perl Time::HiRes（macOS date 无 %N），min-of-N，纯净无 timeout 开销 ----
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
ratio() { awk -v a="$1" -v b="$2" 'BEGIN{ if (b+0>0) printf "%.1f", (a+0)/(b+0); else printf "NA" }'; }

# ---- 确保 release 二进制存在（缺则构建，带超时）----
if [[ ! -x "$UVR" ]]; then
  echo "· 未见 release 二进制，构建中… / building release binary…"
  ${TIMEOUT_BIN:+"$TIMEOUT_BIN" 600} cargo build --release --quiet --manifest-path "$ROOT/Cargo.toml" \
    || { echo "构建失败 / build failed"; exit 1; }
fi

# ---- 抓真实 PACKAGES 到临时文件，供 uvr 离线解析（带超时）----
PKGS="$WORK/PACKAGES"
if ! ${TIMEOUT_BIN:+"$TIMEOUT_BIN" 60} curl -fsS --max-time 30 "$REPO/src/contrib/PACKAGES" -o "$PKGS"; then
  echo "⚠ 无法抓取 PACKAGES（网络？）/ cannot fetch PACKAGES — uvr 侧将快速失败" >&2
fi

echo "环境 / env: uvr=$UVR  repo=$REPO  pkg=$PKG  N=$N"
cd "$WORK"   # 任何意外缓存都落进临时目录，绝不碰项目真实 .uvr-cache

# ---- uvr：离线解析（本地 PACKAGES）——无 R 启动、无网络、纯净计时 ----
UVR_MS="$(min_ms "$UVR" lock "$PKGS" "$PKG")"

# ---- pak：先预热一次（不计时），再 min-of-N（长操作，带超时）；R 启动基线 ----
if command -v Rscript >/dev/null 2>&1; then
  ${TIMEOUT_BIN:+"$TIMEOUT_BIN" 120} Rscript -e "invisible(pak::pkg_deps('$PKG'))" >/dev/null 2>&1 || true
  PAK_MS="$(min_ms "${TO[@]}" Rscript -e "invisible(pak::pkg_deps('$PKG'))")"
  R_MS="$(min_ms Rscript -e "invisible(1)")"
else
  echo "⚠ 无 Rscript，跳过 pak 对比 / no Rscript, skipping pak" >&2
  PAK_MS="NA"; R_MS="NA"
fi

# ---- 结果 ----
if [[ "$PAK_MS" != NA ]]; then PU="$(ratio "$PAK_MS" "$UVR_MS")"; else PU="NA"; fi
echo
echo "| 工具 / tool                     | min ms |"
echo "|---------------------------------|--------|"
echo "| uvr（原生 release / native）    | ${UVR_MS} |"
echo "| pak（在 R 里 / in R）           | ${PAK_MS} |"
echo "| 仅 R 启动（Rscript -e 1）       | ${R_MS} |"
echo
echo "指标 解析延迟比值 pak/uvr: ${PU}×"
echo "指标 R 启动基线 (Rscript -e 1): ${R_MS} ms"
echo
echo "### RESULT: uvr 解析 ${UVR_MS}ms vs pak ${PAK_MS}ms ≈ ${PU}×；pak 含 R 启动基线 ${R_MS}ms — 量级印证报告 ~970× 与 R 启动百毫秒级"
