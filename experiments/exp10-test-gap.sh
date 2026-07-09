#!/usr/bin/env bash
# exp10 —— 求证局限：端到端主干（真·联网抓 PACKAGES / 真·下载+R CMD INSTALL / 真·探测本机 R）
# 只写在 #[ignore] 测试里；默认 `cargo test` 只跑纯逻辑单测，不触达真实主干，默认 CI 也不跑它们。
# 对比：cargo test 默认通过数  vs  源码里 #[ignore] 的数量与名字。
set -uo pipefail

echo "### exp10: 求证「端到端主干仅在 #[ignore] 测试里」——默认 cargo test 只跑纯逻辑单测，真·网络/安装/R探测被忽略、CI 不跑"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
run_to() { local s="$1"; shift; if [ -n "$TIMEOUT_BIN" ]; then "$TIMEOUT_BIN" "$s" "$@"; else "$@"; fi; }

echo
echo "================================================================"
echo "指标 1：源码里的 #[test] 与 #[ignore] 计数"
echo "================================================================"
# 只数「行首（可含缩进）的属性」，从而排除文档注释 /// 里提到 `#[ignore]` 的假阳性
# （src/rversion.rs 有一处 /// 里写了 #[ignore]，不能算进忽略测试数）。
TEST_CNT=$(grep -rE '^[[:space:]]*#\[test\]'  src/*.rs | wc -l | tr -d ' ')
IGN_CNT=$(grep  -rE '^[[:space:]]*#\[ignore'   src/*.rs | wc -l | tr -d ' ')
echo "指标 #[test]   总数            : $TEST_CNT"
echo "指标 #[ignore] 总数（默认跳过）: $IGN_CNT"
echo "指标 预期默认通过数 = 总测试 − 忽略 = $TEST_CNT − $IGN_CNT = $((TEST_CNT - IGN_CNT))"

echo
echo "================================================================"
echo "指标 2：被 #[ignore] 的测试是哪些（名字 / 文件 / 原因）"
echo "================================================================"
# 结构固定为：#[test] → #[ignore = \"原因\"] → fn 名字()。抓「行首 #[ignore」，
# 读下一行取 fn 名，并从 ignore 行里截出原因字符串。
awk '
  /^[[:space:]]*#\[ignore/ {
    reason=$0; sub(/.*#\[ignore[^"]*"/,"",reason); sub(/".*/,"",reason);
    getline fn;
    name=fn; sub(/.*fn[[:space:]]+/,"",name); sub(/[[:space:]]*\(.*/,"",name);
    printf "  - %-24s  文件: %-16s  原因: %s\n", name, FILENAME, reason;
  }
' src/*.rs
echo "（三者都是真实副作用路径：抓真网络、真下载+R CMD INSTALL、真探测本机 R——即端到端主干。）"

echo
echo "================================================================"
echo "指标 3：默认 cargo test 的实际结果（passed / failed / ignored）"
echo "================================================================"
LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT
t0=$(perl -MTime::HiRes=time -e 'printf "%.6f", time')
run_to 360 cargo test --quiet >"$LOG" 2>&1
rc=$?
t1=$(perl -MTime::HiRes=time -e 'printf "%.6f", time')
secs=$(perl -e 'printf "%.1f", ($ARGV[1]-$ARGV[0])' "$t0" "$t1")
echo "指标 cargo test 退出码: $rc    墙上耗时: ${secs} s"
echo "-- 所有 'test result:' 行（可能含 unittests 与 Doc-tests 两段）--"
grep -E 'test result:' "$LOG" | sed 's/^/  /' || echo "  （未捕获 test result 行；日志尾部见下）"
# 跨测试二进制汇总 passed / failed / ignored
SUM=$(grep -Eo '[0-9]+ (passed|failed|ignored)' "$LOG" | awk \
  '{n[$2]+=$1} END{printf "passed=%d failed=%d ignored=%d", n["passed"], n["failed"], n["ignored"]}')
echo "指标 汇总: $SUM"
PASSED=$(printf '%s' "$SUM" | sed -E 's/.*passed=([0-9]+).*/\1/')
FAILED=$(printf '%s' "$SUM" | sed -E 's/.*failed=([0-9]+).*/\1/')
IGNORED=$(printf '%s' "$SUM" | sed -E 's/.*ignored=([0-9]+).*/\1/')
if [ "$rc" -ne 0 ] && [ "$PASSED" = "0" ]; then
  echo "（cargo test 未正常完成，日志尾部：）"; tail -8 "$LOG"
fi

echo
echo "================================================================"
echo "交叉核对与结论"
echo "================================================================"
echo "指标 源码计数 : #[test]=$TEST_CNT, #[ignore]=$IGN_CNT → 预期默认通过 $((TEST_CNT - IGN_CNT))"
echo "指标 实测结果 : passed=$PASSED, failed=$FAILED, ignored=$IGNORED"
if [ "$PASSED" = "$((TEST_CNT - IGN_CNT))" ] && [ "$IGNORED" = "$IGN_CNT" ]; then
  echo "[PASS] 计数自洽：默认跑 $PASSED 个纯逻辑单测全绿，$IGNORED 个端到端测试被跳过。"
else
  echo "[NOTE] 计数与实测略有出入（可能环境/版本差异），以上面原始数字为准。"
fi
echo "默认 cargo test（= 典型 CI 所跑）不触达真·网络/下载安装/R 探测；那三条主干只有加 --ignored 才会执行。"

echo
echo "### RESULT: cargo test 默认 ${PASSED} passed / ${FAILED} failed / ${IGNORED} ignored；端到端(联网·下载安装·R探测)三测全在 #[ignore] 后，默认 CI 不跑真实主干（源码 #[test]=${TEST_CNT}, #[ignore]=${IGN_CNT}）"
