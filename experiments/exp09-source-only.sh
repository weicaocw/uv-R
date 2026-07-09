#!/usr/bin/env bash
# exp09 —— 求证局限：uvr 只装「源码包」。install 下载的是 <repo>/src/contrib/<pkg>_<ver>.tar.gz
# （源码 tarball，非预编译 binary）；对含 C/C++/Fortran 的包，这意味着必须在本机现场编译。
# 自包含、幂等、临时目录、跑完清理，绝不污染仓库缓存 / 全局 R 环境。
set -uo pipefail

echo "### exp09: 求证 uvr 只装源码包——install 下载 src/contrib/<pkg>_<ver>.tar.gz（源码 tarball，非 binary），含编译的包需现场编译"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="https://gaborcsardi.r-universe.dev"   # 与 scripts/bench.sh 同源，托管纯 R 包 dotenv（无需编译）
PKG="dotenv"

# —— timeout 兜底：有 timeout/gtimeout 则用，无则直接跑（联网操作自会超时结束）——
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
run_to() { local s="$1"; shift; if [ -n "$TIMEOUT_BIN" ]; then "$TIMEOUT_BIN" "$s" "$@"; else "$@"; fi; }

# —— 确保 release 二进制存在（幂等；已构建则秒过）——
UVR="$ROOT/target/release/uvr"
if [ ! -x "$UVR" ]; then
  echo "release 二进制不存在，构建中…"
  cargo build --release --quiet --manifest-path "$ROOT/Cargo.toml" || { echo "构建失败"; exit 1; }
fi

# —— 临时工作区：uvr 用相对路径的 .uvr-cache/，故必须切到临时 cwd，绝不碰仓库自带缓存 ——
TMP="$(mktemp -d)"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT
LIB="$TMP/lib"; mkdir -p "$LIB"

echo
echo "================================================================"
echo "证据 A：下载地址在代码里被写死为 src/contrib/*.tar.gz（无任何 binary 包路径）"
echo "================================================================"
echo "-- src/install.rs::tarball_url（拼下载地址）--"
grep -nE 'src/contrib|\.tar\.gz' "$ROOT/src/install.rs" | sed -n '1,3p'
echo "-- src/fetch.rs::packages_url（拼清单地址，同样是 src/contrib）--"
grep -nE 'src/contrib' "$ROOT/src/fetch.rs" | sed -n '1,2p'
echo "-- 全仓搜索「binary 包 URL 形态」bin/(macosx|windows) 或 /contrib/<Rver>（预期：无）--"
if grep -rnE 'bin/(macosx|windows)|/contrib/[0-9]' "$ROOT/src"/*.rs; then
  echo "结果: 意外发现 binary 路径（请复核）"
else
  echo "结果: 零命中 → uvr 没有任何「下载预编译 binary 包」的代码路径，只会走 src/contrib 源码路径"
fi

echo
echo "================================================================"
echo "证据 B：真跑 uvr install，观察它实际下载了什么文件"
echo "================================================================"
cd "$TMP"
t0=$(perl -MTime::HiRes=time -e 'printf "%.6f", time')
run_to 150 "$UVR" install --repo "$REPO" "$PKG" --lib "$LIB" --jobs 2 >"$TMP/install.log" 2>&1
rc=$?
t1=$(perl -MTime::HiRes=time -e 'printf "%.6f", time')
ms=$(perl -e 'printf "%.0f", ($ARGV[1]-$ARGV[0])*1000' "$t0" "$t1")
echo "uvr install 退出码: $rc    墙上耗时: ${ms} ms"
echo "（说明：run_plan 先「并行预取所有 tarball」再串行安装，故即便安装阶段失败，tarball 也已落盘可查）"

TARBALL="$(ls "$TMP"/.uvr-cache/tarballs/${PKG}_*.tar.gz 2>/dev/null | head -1)"
if [ -z "$TARBALL" ]; then
  echo "指标 下载tarball: 未发现（可能本机无网络）。install 日志尾部："
  tail -6 "$TMP/install.log"
  echo "### RESULT: 静态已证 uvr 只走 src/contrib/*.tar.gz（install.rs::tarball_url，无 binary 路径），但本次未联网到 tarball 以现场佐证"
  exit 0
fi

BASENAME="$(basename "$TARBALL")"
URL="$REPO/src/contrib/$BASENAME"
BYTES=$(stat -f%z "$TARBALL" 2>/dev/null || wc -c <"$TARBALL")
FTYPE="$(file -b "$TARBALL")"
echo "指标 缓存文件名 : $BASENAME"
echo "指标 下载 URL   : $URL"
echo "指标 = 仓库基址 + /src/contrib/ + <包>_<版本>.tar.gz（与 install.rs::tarball_url 完全一致）"
echo "指标 文件类型   : $FTYPE"
echo "指标 文件大小   : ${BYTES} 字节"

echo
echo "================================================================"
echo "证据 C：tarball 内容是「源码」而非「预编译 binary」"
echo "================================================================"
TOP="$(tar tzf "$TARBALL" 2>/dev/null | head -1 | cut -d/ -f1)"
echo "-- 归档顶层条目（源码包布局：<pkg>/DESCRIPTION、<pkg>/R/*.r、<pkg>/man/*.Rd …）--"
tar tzf "$TARBALL" 2>/dev/null | sed -n '1,12p'
if tar xzf "$TARBALL" -O "$TOP/DESCRIPTION" 2>/dev/null | grep -q '^Built:'; then
  BUILT="有"; KIND="预编译 binary（DESCRIPTION 含 Built: 字段、自带 libs/*.so）"
else
  BUILT="无"; KIND="源码包（DESCRIPTION 无 Built: 字段）"
fi
echo "指标 DESCRIPTION 是否含 'Built:' 字段: $BUILT  → 判定: $KIND"
echo "（R 的预编译 binary 包会在 DESCRIPTION 注入 Built: 行；源码包没有。故 Built: 缺席即为源码分发。）"

echo
echo "================================================================"
echo "含义：对需要编译的包意味着「现场编译」"
echo "================================================================"
echo "dotenv 是纯 R 包、无需编译；但只要包里含 C/C++/Fortran，uvr 拿到的只有源码 tarball，"
echo "R CMD INSTALL 就必须在本机现场编译——无法像 pak 那样直接装 CRAN 预编译 binary（免编译）。"
echo "（与报告 §4.3 / §6 一致：这是 uvr 相对 pak(binary) / uv(wheel) 最明显的短板。）"

echo
echo "### RESULT: uvr install 下载 ${BASENAME}（${FTYPE%%,*}，Built:字段=${BUILT} → 源码 tarball），地址恒为 ${REPO}/src/contrib/*.tar.gz；src 内无 binary 包路径 → 含编译的包只能现场编译"
