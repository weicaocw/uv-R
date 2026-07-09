#!/usr/bin/env bash
# exp11 —— 对三处局限做求证：能实验的做轻实验，均附「代码位置佐证」（诚实：不假装跑了拿不到的实验）。
#   ① 版本号只支持纯数字段：含字母的版本 → Version::parse 返回 None → 该包被跳过（不进索引）。
#   ② 多根包求解用「简单并集」：各根独立求解后 extend 合并，同名依赖后者覆盖前者，无冲突检测。
#   ③ 缓存无失效策略：无 TTL / etag / If-None-Match；命中即用，永不重校验新鲜度。
# 三处均为「轻实验 + 代码佐证」双证。自包含、幂等、临时目录、跑完清理，绝不污染仓库缓存 / 全局。
set -uo pipefail
LC_ALL=C; export LC_ALL   # 强制 C locale：避免 UTF-8 下 bash 把全角标点并入变量名的怪癖

echo "### exp11: 求证三处局限——版本号仅纯数字段(致包被跳过)、多根并集无冲突检测、缓存无TTL/etag失效策略（各含轻实验+代码位置佐证）"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UVR="$ROOT/target/release/uvr"
if [ ! -x "$UVR" ]; then
  echo "release 二进制不存在，构建中…"
  cargo build --release --quiet --manifest-path "$ROOT/Cargo.toml" || { echo "构建失败"; exit 1; }
fi

TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
run_to() { local s="$1"; shift; if [ -n "$TIMEOUT_BIN" ]; then "$TIMEOUT_BIN" "$s" "$@"; else "$@"; fi; }

TMP="$(mktemp -d)"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT
PASS_N=0

echo
echo "──────────────────────────────────────────────────────────────"
echo "① 局限：版本号只支持「纯数字段」——含字母的版本会让 Version::parse 返回 None，该包被整条丢弃（不进索引）"
echo "──────────────────────────────────────────────────────────────"
echo "[代码佐证]"
echo "  src/version.rs  Version::parse：按 '.'、'-' 切段，任一段 parse::<u64> 失败即 return None"
grep -nE 'pub fn parse|parse::<u64>|return None' "$ROOT/src/version.rs" | sed -n '1,3p'
echo "  src/metadata.rs  Package::from_record：Version::parse(..)? 的 '?' 把 None 上抛 → 整个包记录变 None"
grep -nE 'fn from_record|Version::parse' "$ROOT/src/metadata.rs"
echo "  src/metadata.rs  from_repo：if let Some(pkg) = Package::from_record(..) —— None 分支什么都不做 → 包不入索引（被跳过）"
grep -nE 'if let Some\(pkg\) = Package::from_record' "$ROOT/src/metadata.rs"
echo
echo "[轻实验] 同一个包 leaf，仅版本字符串不同（纯数字 vs 含字母），看它能否被 lock 到："
printf 'Package: leaf\nVersion: 1.0.5\n'     >"$TMP/good.PACKAGES"
printf 'Package: leaf\nVersion: 1.0-alpha\n' >"$TMP/bad.PACKAGES"
G="$("$UVR" lock "$TMP/good.PACKAGES" leaf 2>"$TMP/g.err")"; grc=$?
B="$("$UVR" lock "$TMP/bad.PACKAGES"  leaf 2>"$TMP/b.err")"; brc=$?
echo "  纯数字 1.0.5    → 退出码 $grc；lock 输出行: $(printf '%s\n' "$G" | grep -E '^leaf' || echo '(无 leaf 行)')"
echo "  含字母 1.0-alpha → 退出码 $brc；stderr: $(tr '\n' ' ' <"$TMP/b.err" | sed 's/  */ /g')"
if [ "$grc" -eq 0 ] && printf '%s\n' "$G" | grep -q '^leaf 1.0.5' && [ "$brc" -ne 0 ]; then
  echo "  [PASS] 纯数字版本可锁定；含字母版本的包从索引消失（求解报 NotFound(\"leaf\")）→ 该包确被跳过"
  PASS_N=$((PASS_N+1))
else
  echo "  [NOTE] 现场行为与预期不完全一致，请看上面原始输出"
fi

echo
echo "──────────────────────────────────────────────────────────────"
echo "② 局限：多根包求解用「简单并集」——各根独立求解后 extend 合并，同名依赖后者覆盖前者，无冲突检测"
echo "──────────────────────────────────────────────────────────────"
echo "[代码佐证]"
echo "  src/commands.rs  resolve_all：对每个 root 各调一次 resolve_pubgrub，再 combined.extend(..) 合并（后者覆盖前者）"
grep -nE 'fn resolve_all|for root in roots|resolve_pubgrub|combined\.extend' "$ROOT/src/commands.rs" | sed -n '1,5p'
echo
echo "[轻实验] alpha 要 shared(==1.0.0)，beta 要 shared(==2.0.0)（互相矛盾）；仓库同时有 shared 1.0.0 与 2.0.0："
cat >"$TMP/union.PACKAGES" <<'EOF'
Package: alpha
Version: 1.0.0
Depends: shared (== 1.0.0)

Package: beta
Version: 1.0.0
Depends: shared (== 2.0.0)

Package: shared
Version: 1.0.0

Package: shared
Version: 2.0.0
EOF
A="$("$UVR"  lock "$TMP/union.PACKAGES" alpha 2>/dev/null | grep '^shared')"
BB="$("$UVR" lock "$TMP/union.PACKAGES" beta  2>/dev/null | grep '^shared')"
AB="$("$UVR" lock "$TMP/union.PACKAGES" alpha beta 2>"$TMP/ab.err")"; abrc=$?
echo "  单独 lock alpha → ${A:-(无)}     （满足 alpha 的 ==1.0.0）"
echo "  单独 lock beta  → ${BB:-(无)}     （满足 beta 的 ==2.0.0）"
echo "  一起 lock alpha beta → 退出码 $abrc，解出的锁定行："
printf '%s\n' "$AB" | grep -E '^(alpha|beta|shared)' | sed 's/^/       /'
SH="$(printf '%s\n' "$AB" | grep '^shared' | awk '{print $2}')"
if [ "$abrc" -eq 0 ] && [ "$SH" = "2.0.0" ]; then
  echo "  [PASS] 一起求解成功且 shared=2.0.0（后根 beta 覆盖前根 alpha），却对 alpha 的 ==1.0.0 视而不见、零冲突报错"
  echo "         真正的多根联立求解应报 UNSAT（无版本同时满足 ==1.0.0 与 ==2.0.0）；uvr 因简单并集而「静默不一致」。"
  PASS_N=$((PASS_N+1))
else
  echo "  [NOTE] 现场行为与预期不完全一致，请看上面原始输出"
fi

echo
echo "──────────────────────────────────────────────────────────────"
echo "③ 局限：缓存无失效策略——无 TTL / etag / If-None-Match；命中即用，永不重新校验新鲜度"
echo "──────────────────────────────────────────────────────────────"
echo "[代码佐证]"
echo "  src/cache.rs  read/write：只 fs::read_to_string / fs::write，不存时间戳、不比对新鲜度"
grep -nE 'pub fn read|pub fn write|read_to_string|fs::write' "$ROOT/src/cache.rs"
echo "  src/fetch.rs  get_text_cached：命中缓存即 return Ok(cached)，无条件 GET、无 If-None-Match"
grep -nE 'fn get_text_cached|if let Some\(cached\)|return Ok\(cached\)' "$ROOT/src/fetch.rs"
echo "  全仓搜索失效机制关键词 ttl/etag/if-none-match/last-modified/max-age/expire（预期：零命中）"
if grep -rinE 'ttl|etag|if-none-match|last-modified|max-age|expire' "$ROOT/src"/*.rs; then
  echo "  （意外：发现失效机制关键词，请复核）"
else
  echo "  结果: 零命中 → 代码里根本不存在任何缓存失效 / 新鲜度校验逻辑"
fi
echo
echo "[轻实验] 预置一份「陈旧」PACKAGES 到暖缓存，仓库指向一个 RFC6761 保证不可解析的 .invalid 主机："
WORK="$TMP/work"; mkdir -p "$WORK/.uvr-cache/meta"
BADREPO="https://uvr-exp11.invalid"
URL="$BADREPO/src/contrib/PACKAGES"
# 复刻 src/cache.rs::cache_path 的键生成：非 [A-Za-z0-9] 一律转 '_'
KEY="$(printf '%s' "$URL" | perl -pe 's/[^A-Za-z0-9]/_/g')"
printf 'Package: staleghost\nVersion: 9.9.9\n' >"$WORK/.uvr-cache/meta/$KEY"
cd "$WORK"
CACHED="$(run_to 30 "$UVR" lock --repo "$BADREPO" staleghost 2>"$TMP/c.err")"; crc=$?
echo "  缓存键文件: .uvr-cache/meta/$KEY"
echo "  有缓存 → lock --repo $BADREPO staleghost：退出码 $crc，锁定行："
printf '%s\n' "$CACHED" | grep -E '^staleghost' | sed 's/^/       /'
# 对照：删掉缓存，同一命令必须转而联网、并因 .invalid 不可解析而失败——证明之前成功「只靠缓存、从不校验」
rm -f "$WORK/.uvr-cache/meta/$KEY"
run_to 30 "$UVR" lock --repo "$BADREPO" staleghost >/dev/null 2>"$TMP/nc.err"; ncrc=$?
echo "  删掉缓存 → 同一命令：退出码 $ncrc（转去联网，.invalid 不可达而失败）"
echo "       stderr: $(tr '\n' ' ' <"$TMP/nc.err" | sed 's/  */ /g' | cut -c1-150)"
if [ "$crc" -eq 0 ] && printf '%s\n' "$CACHED" | grep -q '^staleghost 9.9.9' && [ "$ncrc" -ne 0 ]; then
  echo "  [PASS] 有缓存即吐出陈旧 staleghost 9.9.9、绝不联网校验；删缓存才联网(并失败)"
  echo "         → 缓存命中被无条件信任：无 TTL/etag，PACKAGES 更新后暖缓存会给陈旧结果，须手动清 .uvr-cache/"
  PASS_N=$((PASS_N+1))
else
  echo "  [NOTE] 现场行为与预期不完全一致，请看上面原始输出"
fi

echo
echo "小结: 局限① 版本解析致跳过 / ② 多根并集无冲突检测 / ③ 缓存无失效——均以「轻实验 + 代码佐证」求证；通过断言 ${PASS_N}/3。"
echo "### RESULT: 三处局限证实——非数字版本致包被跳过(version.rs:parse→metadata.rs from_record/from_repo)、多根 extend 简单并集无冲突检测(commands.rs::resolve_all)、缓存无TTL/etag(cache.rs+fetch.rs，关键词零命中)；轻实验通过 ${PASS_N}/3"
