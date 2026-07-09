#!/usr/bin/env bash
# exp06-integrity.sh — 验证「锁 + 校验 + 防篡改」完整链路（报告 §2.10 完整性校验）。
#   (a) lock r-universe dotenv → 锁文件为 dotenv 记 sha256:
#   (b) lock CRAN      praise → 锁文件为 praise 记 md5:
#   (c) 干净 sync 校验通过并装出 dotenv；随后把缓存里的 tarball 覆盖成垃圾、删临时库、再 sync
#       → 断言退出码非零且输出含「校验和不符 / mismatch」，且临时库未被写入（拦在安装前）。
# 自包含、可重复、幂等：uvr 在临时 cwd 下跑（.uvr-cache 落临时目录）、装进临时 R 库（--lib），
# 退出即整体 rm -rf；绝不碰全局 R 库、绝不 pip/npm/brew、绝不装 R 解释器。
set -uo pipefail
LC_ALL=C; export LC_ALL   # 强制 C locale：避免 UTF-8 下 bash 把全角标点并入变量名的怪癖

echo "### exp06: 完整性校验 — lock 为每个包记录校验和（r-universe→sha256 / CRAN→md5），sync 在「下载后、安装前」校验，篡改的 tarball 被拦下拒装（退出码非零、临时库未写入）"

# ---- 定位项目与二进制（脚本在 experiments/ 下，.. 即项目根）----
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UVR="$ROOT/target/release/uvr"
UNIV_REPO="https://gaborcsardi.r-universe.dev"   # dotenv 的来源；r-universe 提供 SHA256
CRAN_REPO="https://cran.r-project.org"           # praise 的来源；CRAN 只提供 MD5

# 超时（秒）：CRAN 的 PACKAGES 很大、抓取可能慢，给足；可用环境变量覆盖。
UNIV_TIMEOUT="${UVR_EXP_UNIV_TIMEOUT:-90}"
CRAN_TIMEOUT="${UVR_EXP_CRAN_TIMEOUT:-300}"
SYNC_TIMEOUT="${UVR_EXP_SYNC_TIMEOUT:-120}"

# timeout 命令（优先 timeout，退回 gtimeout；都没有则不加超时，仍能跑）。
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
run_to() { local s="$1"; shift; if [[ -n "$TIMEOUT_BIN" ]]; then "$TIMEOUT_BIN" "$s" "$@"; else "$@"; fi; }

echo "· uvr=$UVR"
echo "· timeout=${TIMEOUT_BIN:-<无，将不加超时>}  超时(秒): univ=$UNIV_TIMEOUT cran=$CRAN_TIMEOUT sync=$SYNC_TIMEOUT"

# ---- 若无 release 二进制则构建（写进项目自己的 target/，属项目本地、非全局污染）----
if [[ ! -x "$UVR" ]]; then
  echo "· 未见 release 二进制，构建中 / building uvr release ..."
  run_to 600 cargo build --release --quiet --manifest-path "$ROOT/Cargo.toml" || {
    echo "### RESULT: FAIL — 无法构建 uvr（cargo build 失败/超时），实验未运行"; exit 1; }
fi

# ---- 临时工作区：uvr 的 cwd（放 .uvr-cache）+ 临时 R 库；全程隔离，退出即清 ----
TMP="$(mktemp -d "${TMPDIR:-/tmp}/uvr_exp06.XXXXXX")" || { echo "### RESULT: FAIL — mktemp 失败"; exit 1; }
WORK="$TMP/work"; LIB="$TMP/lib"
mkdir -p "$WORK" "$LIB"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT
cd "$WORK" || { echo "### RESULT: FAIL — 无法进入临时目录 $WORK"; exit 1; }

# ---- 断言记账 ----
PASS=0; FAIL=0
ROWS=()
ok() { PASS=$((PASS+1)); ROWS+=("$1|PASS|$2"); }
no() { FAIL=$((FAIL+1)); ROWS+=("$1|FAIL|$2"); }

# ================= (a) lock r-universe dotenv → sha256: =================
run_to "$UNIV_TIMEOUT" "$UVR" lock --repo "$UNIV_REPO" dotenv >dotenv.lock 2>dotenv.lock.err
rc=$?
DOTENV_LINE="$(grep -E '^dotenv ' dotenv.lock 2>/dev/null | head -1)"
DOTENV_HASH="$(awk '$1=="dotenv"{print $4}' dotenv.lock 2>/dev/null | head -1)"
if [[ $rc -eq 0 && "$DOTENV_LINE" == *"sha256:"* ]]; then
  ok "(a) lock r-universe dotenv 记 sha256" "${DOTENV_HASH:0:24}…"
else
  no "(a) lock r-universe dotenv 记 sha256" "rc=$rc line='${DOTENV_LINE:-<空>}' err=$(head -n1 dotenv.lock.err 2>/dev/null)"
fi

# ================= (b) lock CRAN praise → md5: =================
run_to "$CRAN_TIMEOUT" "$UVR" lock --repo "$CRAN_REPO" praise >praise.lock 2>praise.lock.err
rc=$?
PRAISE_LINE="$(grep -E '^praise ' praise.lock 2>/dev/null | head -1)"
PRAISE_HASH="$(awk '$1=="praise"{print $4}' praise.lock 2>/dev/null | head -1)"
if [[ $rc -eq 0 && "$PRAISE_LINE" == *"md5:"* ]]; then
  ok "(b) lock CRAN praise 记 md5" "${PRAISE_HASH:0:20}…"
else
  no "(b) lock CRAN praise 记 md5" "rc=$rc line='${PRAISE_LINE:-<空>}' err=$(head -n1 praise.lock.err 2>/dev/null)"
fi

# ================= (c) 干净 sync 通过 + 篡改被拦 =================
# 需要一份带 sha256 的自包含锁文件（(a) 产出的 dotenv.lock 就是 v3 自包含，含 repo+sha256）。
rc_clean=""; rc_tamper=""
if [[ "$DOTENV_LINE" == *"sha256:"* ]]; then
  # (c1) 干净 sync：无 --repo（v3 自包含）→ 下载 dotenv → sha256 校验通过 → 装进临时库。
  run_to "$SYNC_TIMEOUT" "$UVR" sync --lib "$LIB" dotenv.lock >sync_clean.out 2>sync_clean.err
  rc_clean=$?
  if [[ $rc_clean -eq 0 && -f "$LIB/dotenv/DESCRIPTION" ]]; then
    ok "(c1) 干净 sync 校验通过并安装 dotenv" "exit=0；装出 dotenv/DESCRIPTION"
  else
    no "(c1) 干净 sync 校验通过并安装 dotenv" "rc=$rc_clean；$(tail -n1 sync_clean.err 2>/dev/null)"
  fi

  # 找到刚缓存的 tarball（不写死版本号——r-universe 的 .9000 会滚动）。
  TARBALL="$(ls .uvr-cache/tarballs/dotenv_*.tar.gz 2>/dev/null | head -1)"
  if [[ -n "$TARBALL" && -f "$TARBALL" ]]; then
    ORIG_BYTES=$(stat -f%z "$TARBALL" 2>/dev/null || wc -c <"$TARBALL" | tr -d ' ')
    # (c2) 篡改：把 tarball 覆盖成垃圾内容；download 见文件已存在会跳过重下，垃圾得以保留。
    printf 'TAMPERED-BY-exp06-%s\n' "$(date +%s)-$RANDOM" >"$TARBALL"
    JUNK_BYTES=$(stat -f%z "$TARBALL" 2>/dev/null || wc -c <"$TARBALL" | tr -d ' ')
    # 删临时库：以便证明「第二次 sync 什么都没装进去」（校验拦在安装前）。
    rm -rf "$LIB"; mkdir -p "$LIB"
    run_to "$SYNC_TIMEOUT" "$UVR" sync --lib "$LIB" dotenv.lock >sync_tamper.out 2>sync_tamper.err
    rc_tamper=$?
    HIT="$(grep -h -E '校验和不符|checksum mismatch|mismatch' sync_tamper.out sync_tamper.err 2>/dev/null | head -1)"
    if [[ $rc_tamper -ne 0 && -n "$HIT" ]]; then
      ok "(c2) 篡改 tarball → sync 拒装（非零退出+校验不符）" "exit=$rc_tamper；$(printf '%s' "$HIT" | sed 's#^.*sync failed: ##')"
    else
      no "(c2) 篡改 tarball → sync 拒装（非零退出+校验不符）" "rc=$rc_tamper；HIT='${HIT:-<无>}'"
    fi
    if [[ ! -e "$LIB/dotenv" ]]; then
      ok "(c3) 篡改被拦在安装前（临时库未写入）" "原始=${ORIG_BYTES}B 篡改后=${JUNK_BYTES}B；无 $LIB/dotenv"
    else
      no "(c3) 篡改被拦在安装前（临时库未写入）" "临时库竟出现 dotenv/（未拦住！）"
    fi
  else
    no "(c2) 篡改 tarball → sync 拒装（非零退出+校验不符）" "缓存里找不到 dotenv tarball（下载未成功？）"
    no "(c3) 篡改被拦在安装前（临时库未写入）" "同上（无 tarball 可篡改）"
  fi
else
  no "(c1) 干净 sync 校验通过并安装 dotenv" "步骤(a)未产出 sha256 锁（无网/超时），跳过 sync"
  no "(c2) 篡改 tarball → sync 拒装（非零退出+校验不符）" "同上"
  no "(c3) 篡改被拦在安装前（临时库未写入）" "同上"
fi

# ================= 证据 + 结果表 =================
echo
echo "锁文件证据 / lockfile evidence:"
echo "  dotenv: ${DOTENV_LINE:-<无>}"
echo "  praise: ${PRAISE_LINE:-<无>}"
echo
printf '%-46s | %-4s | %s\n' "指标 / metric" "结果" "细节 / detail"
echo "-----------------------------------------------+------+------------------------------------------"
if [[ ${#ROWS[@]} -gt 0 ]]; then
  for r in "${ROWS[@]}"; do
    IFS='|' read -r m v d <<<"$r"
    printf '%-46s | %-4s | %s\n' "$m" "$v" "$d"
  done
fi
echo
echo "汇总 / summary: PASS=$PASS FAIL=$FAIL （共 $((PASS+FAIL)) 项断言）"

# ================= RESULT =================
if [[ $FAIL -eq 0 ]]; then
  echo "### RESULT: 完整性校验成立 — lock 为 dotenv 记 ${DOTENV_HASH%%:*}、praise 记 ${PRAISE_HASH%%:*}；干净 sync 校验通过并装出 dotenv（exit 0），篡改 tarball 后 sync 被校验拦下（exit ${rc_tamper:-?} ≠ 0，命中「校验和不符/mismatch」）且临时库未写入。${PASS}/$((PASS+FAIL)) 断言通过。"
  exit 0
else
  echo "### RESULT: 部分断言未过（PASS=$PASS FAIL=$FAIL）——见上表；常见原因：无网络 / CRAN PACKAGES 抓取超时。若已联网，核心防篡改仍应成立（干净 sync exit=${rc_clean:-?}、篡改 sync exit=${rc_tamper:-?}）。"
  exit 1
fi
