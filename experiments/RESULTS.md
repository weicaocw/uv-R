# uvr 实验台运行结果（RESULTS）

**本次运行环境与日期**：2026-07-08（EDT，`date` 输出 `mer. 8 juil. 2026 10:39:07 EDT` / 2026-07-08 14:39 UTC）；macOS x86_64（Darwin 25.0.0，`xnu-12377.1.9~141` RELEASE_X86_64）；R 4.5.2（`/usr/local/bin/R`，platform x86_64-apple-darwin23.6.0）；pak 0.9.5；uvr release 构建于 `target/release/uvr`（3,290,944 B）；Rust/cargo 本机安装；运行 bash 为 MacPorts GNU bash 5.2.15（`/opt/local/bin/bash`），系统 `/bin/bash` 为 3.2.57。

每个脚本串行运行（计时不互相干扰），各自加了总超时（240–400s）。所有 uvr 实验均在临时 cwd / 临时 R 库中进行，跑完 `rm -rf` 清理；**未污染全局 R 库、未 pip/npm/brew、未安装 R 解释器**（见文末「环境保护核查」）。

> **两处脚本自身缺陷 —— 运行后已修复（不影响本文件所记数据的真实性）**
>
> ✅ **现状**：exp06 / exp11 已补上 `LC_ALL=C`；exp08 的数组已从保留名 `GROUPS` 改名为 `THEMES`。修复后重跑：exp08 输出正确的 5 主题分组（topo 4 / parallel 4 / sync_plan 3 / lockfile 6 / verify 1，共 18 个针对性单测全绿），exp11 无需 `LC_ALL` 前缀即正常。下方保留首次运行的原始记录与说明以备追溯。
>
> 1. **exp06 / exp11 曾缺少 `LC_ALL` 设定**：这两个脚本（不同于 exp01–05、exp07 都设了 `LC_ALL=C`）未设 locale。在本机继承的 `fr_CA.UTF-8` 下，脚本里形如 `"exit=$rc_tamper；..."` 的**无花括号变量紧跟全角分号 `；`**，会触发 bash（3.2 与 5.2 均然）在 UTF-8 locale 下把 `；` 的首字节并入变量名的已知怪癖 → `unbound variable` 直接中断。改用 `LC_ALL=C` 运行即恢复正常（与兄弟脚本一致）。**本文件中的 exp06、exp11 结果为 `LC_ALL=C` 下的真实数据。**
> 2. **exp08 的数组变量名撞了 bash 保留特殊变量 `GROUPS`**：`GROUPS` 是 bash 内建的「当前用户所属组 GID 数组」，脚本对它的 `GROUPS=(...)` 赋值被静默忽略，循环遂遍历本机 16 个 GID（20 12 61 79 …）、`filter` 为空 → 每轮实际跑的是**完整** `cargo test --lib`（69 passed / 0 failed / 3 ignored）共 16 次。因此 exp08「按 topo/parallel/sync_plan/lockfile/verify 分组」的细分是失效的，但它反复证实了「69 单测全绿」。分组细分我已用手工 `cargo test --lib <filter>` 单独补测（见 exp08 一节），5 个主题各自全绿。

---

## 第二次运行（2026-07-17）

**环境与日期**：2026-07-17（EDT，`date` 输出 `ven. 17 juil. 2026 10:17:23 EDT`）；同一台机器、同一环境（macOS x86_64 / Darwin 25.0.0、R 4.5.2、pak 0.9.5）；uvr 重新 `cargo build --release`（3,290,944 B，与首次逐字节同大小）。11 个脚本按 01→02→03→07→04→05→06→08→09→10→11 串行重跑，每个外包 `timeout 420`，全部正常退出（exit 0），无失败无超时。

**与首次运行（2026-07-08）对照**：

| 实验 | 首次（2026-07-08） | 本次（2026-07-17） | 判定 |
|---|---|---|---|
| exp01 解析延迟 | uvr 5.7ms vs pak 4880.4ms ≈ **856.2×** | uvr 5.7ms vs pak 5606.1ms ≈ **983.5×** | 稳定（uvr 侧逐毫秒复现；比值波动全在 pak 侧，量级同为约千倍） |
| exp02 暖缓存 | 冷 147.2ms → 暖 6.4ms ≈ **23.0×** | 冷 97.2ms → 暖 5.9ms ≈ **16.5×** | 暖侧稳定（6.4→5.9ms，个位毫秒级）；比值漂移，源于冷侧网络往返变快（147.2→97.2ms） |
| exp03 端到端装 dotenv | uvr 暖 1550.4ms vs pak 暖 5044.3ms ≈ **3.3×** | uvr 暖 1639.0ms vs pak 暖 5528.9ms ≈ **3.4×**（uvr 冷 2028.3ms） | 稳定 |
| exp04 构建指标 | 冷 33.92s / 增量 0.83s / 3.14MiB / 2447 行 / 69 测试 | 冷 32.87s（CPU 195.82s）/ 增量 0.94s / 3.14MiB（3,290,944B）/ 2446 行 / 69 通过 0 失败 3 跳过 | 稳定（增量 0.83→0.94s 属亚秒级抖动；源码行 2447→2446 因 PR #20 修 clippy 1.97 lint 时 `src/version.rs` 净减 1 行，非测量误差） |
| exp05 代码质量 | unsafe=0、panic!=0、Clippy=0、生产 unwrap/expect 4 | 同左，逐项复现 | 稳定 |
| exp06 完整性校验 | 5/5 断言 PASS | 5/5 断言 PASS（sha256/md5 记录、篡改拦截、库未写入） | 稳定 |
| exp07 启动开销 | 暖 5.5ms / 冷首次 6.2ms | 暖 5.5ms / 冷首次 5.8ms | 稳定 |
| exp08 正确性分组单测 | 5 组 18 测全绿 | 5 组 18 测全绿（topo 4 / parallel 4 / sync_plan 3 / lockfile 6 / verify 1） | 稳定 |
| exp09 只装源码包 | 源码 tarball、无 Built: 字段 | 同左复现 | 稳定 |
| exp10 测试缺口 | 69 passed / 0 failed / 3 ignored；#[test]=72 | 同左复现（cargo test 1.3s） | 稳定 |
| exp11 三处局限 | 3/3 断言通过 | 3/3 断言通过（陈旧缓存被无条件信任等） | 稳定 |

**结论**：全部 11 个实验判定「稳定」。所有 uvr 侧数字（解析 5.7ms、暖 lock 5.9ms、启动 5.5ms、体积 3.14MiB、69 单测）毫秒级/逐字节复现；出现漂移的只有两个含网络往返或 R 启动的对照侧数字（pak 耗时、冷缓存耗时），方向互有快慢，量级不变——恰好印证 REPORT §4 的「uvr 领先是结构性的」论断。与复跑当时 REPORT 的旧文相比有两处超出旧区间：exp02 暖/冷比值 16.5×（旧文写「约 23–25×」）、exp01 解析比值 983.5×（旧文写「约 850–970×」，超上界约 1.4%）——两处原因都在**对照侧**（这次冷侧网络更快 / pak 更慢），uvr 侧未变。REPORT 已随本轮复核把两处区间更新为「16–25×」「850–985×」以覆盖全部三组数据。

**本次各实验 `### RESULT` 行（原始输出）**：

```
### RESULT(exp01): uvr 解析 5.7ms vs pak 5606.1ms ≈ 983.5×；pak 含 R 启动基线 252.3ms — 量级印证报告 ~970× 与 R 启动百毫秒级
### RESULT(exp02): lock 元数据 冷(联网)97.2ms → 暖缓存5.9ms，约 16.5×；印证报告 冷≈148ms/暖≈6ms/~25×，冷含一次网络往返
### RESULT(exp03): uvr 暖 1639.0ms vs pak 暖 5528.9ms ≈ 3.4×（uvr 冷 2028.3ms 仍 ≈2.7× 快于 pak 暖）；印证报告 ~4×，R CMD INSTALL 物理地板两边共担
### RESULT(exp04): 冷构建 32.87s(CPU 195.82s)、增量 0.94s、二进制 3.14MiB(3290944B)、源码 2446 行、单测 69通过/0失败/3跳过、依赖 cargo tree 141 行(74 唯一 crate)
### RESULT(exp05): unsafe=0、panic!=0(生产代码无显式 panic!)、unwrap/expect 共 75 行(生产 4/测试 71，生产中 2 为 .lock().unwrap() 惯用)、Clippy 告警=0
### RESULT(exp06): 完整性校验成立 — lock 为 dotenv 记 sha256、praise 记 md5；干净 sync 校验通过并装出 dotenv（exit 0），篡改 tarball 后 sync 被校验拦下（exit 1 ≠ 0，命中「校验和不符/mismatch」）且临时库未写入。5/5 断言通过。
### RESULT(exp07): uvr 暖启动 5.5ms（冷首次 5.8ms），纯二进制启动可忽略（≪ R 启动 254.3ms）；印证报告 §4.1「启动可忽略」
### RESULT(exp08): 5/5 组正确性单测全绿 —— 拓扑序/并行编排/sync 不漂移/lockfile v1–v3 兼容/整合校验 共 18 个单测 18 通过 0 失败；「逻辑正确性」结论有确定性单测取证
### RESULT(exp09): uvr install 下载 dotenv_1.0.3.9000.tar.gz（gzip compressed data，Built:字段=无 → 源码 tarball），地址恒为 https://gaborcsardi.r-universe.dev/src/contrib/*.tar.gz；src 内无 binary 包路径 → 含编译的包只能现场编译
### RESULT(exp10): cargo test 默认 69 passed / 0 failed / 3 ignored；端到端(联网·下载安装·R探测)三测全在 #[ignore] 后，默认 CI 不跑真实主干（源码 #[test]=72, #[ignore]=3）
### RESULT(exp11): 三处局限证实——非数字版本致包被跳过(version.rs:parse→metadata.rs from_record/from_repo)、多根 extend 简单并集无冲突检测(commands.rs::resolve_all)、缓存无TTL/etag(cache.rs+fetch.rs，关键词零命中)；轻实验通过 3/3
```

以下为首次运行（2026-07-08）的完整原始记录，保留不动。

---

## exp01 — 解析依赖调用延迟（uvr vs pak）

**命令**：`bash experiments/exp01-resolve-latency.sh`（临时 cwd；uvr 离线 `lock` 本地 PACKAGES；pak 在 R 里 `pkg_deps`；均 min-of-5）

```
### exp01: 解析依赖调用延迟 uvr≈5.9ms vs pak≈5709.3ms，约970×；pak 光 R 启动就≈262ms
环境 / env: uvr=/Users/caowei/code/rust/uv-R/target/release/uvr  repo=https://gaborcsardi.r-universe.dev  pkg=dotenv  N=5

| 工具 / tool                     | min ms |
|---------------------------------|--------|
| uvr（原生 release / native）    | 5.7 |
| pak（在 R 里 / in R）           | 4880.4 |
| 仅 R 启动（Rscript -e 1）       | 221.0 |

指标 解析延迟比值 pak/uvr: 856.2×
指标 R 启动基线 (Rscript -e 1): 221.0 ms
```

**### RESULT**: uvr 解析 5.7ms vs pak 4880.4ms ≈ 856.2×；pak 含 R 启动基线 221.0ms — 量级印证报告 ~970× 与 R 启动百毫秒级。

---

## exp02 — lock 元数据 冷（联网）vs 暖缓存

**命令**：`bash experiments/exp02-cache-warm.sh`（临时 cwd；冷=清 `.uvr-cache` 后单次含一次网络往返；暖=命中缓存 min-of-5）

```
### exp02: lock 元数据 暖缓存≈5.9ms vs 冷(联网)≈148.5ms，暖/冷约25×；冷含一次网络往返
环境 / env: uvr=/Users/caowei/code/rust/uv-R/target/release/uvr  repo=https://gaborcsardi.r-universe.dev  pkg=dotenv  cwd=<临时>  N=5

| uvr lock --repo（元数据）       | ms      |
|---------------------------------|---------|
| cold（清缓存·联网抓·单次）      | 147.2 |
| warm（暖缓存·免联网·min-5）  | 6.4 |

指标 暖/冷加速比 cold/warm: 23.0×
```

**### RESULT**: lock 元数据 冷(联网)147.2ms → 暖缓存6.4ms，约 23.0×；印证报告 冷≈148ms/暖≈6ms/~25×，冷含一次网络往返。

---

## exp03 — 端到端安装 dotenv（uvr vs pak，纯 R 包不编译）

**命令**：`bash experiments/exp03-install-e2e.sh`（两边都装进临时库；uvr 冷/暖 + pak 暖）

```
### exp03: 端到端装 dotenv：uvr 暖≈1609.2ms vs pak 暖≈6390.9ms，约4×（纯R不编译，公平）
环境 / env: uvr=...  repo=https://gaborcsardi.r-universe.dev  pkg=dotenv  temp-libs under <临时>
· 纯 R 包（零依赖·无编译）：uvr 装源码、pak 走缓存，两边都不编译 → 公平

| 端到端安装 dotenv（临时库·纯R不编译） | ms(single) | 装成功? |
|----------------------------------------|------------|---------|
| uvr cold（清缓存）                     | 2301.4 | yes |
| uvr warm（暖缓存）                     | 1550.4 | yes |
| pak  warm（预热后）                    | 5044.3 | yes |

指标 warm vs warm (pak/uvr): 3.3×    |    uvr 冷 vs pak 暖 (pak/uvr冷): 2.2×
```

**### RESULT**: uvr 暖 1550.4ms vs pak 暖 5044.3ms ≈ 3.3×（uvr 冷 2301.4ms 仍 ≈2.2× 快于 pak 暖）；印证报告 ~4×，R CMD INSTALL 物理地板两边共担。

---

## exp04 — 构建与规模指标（报告 §4.1）

**命令**：`bash experiments/exp04-build-metrics.sh`（`cargo clean` 后冷构建计时、增量、体积、LOC、`cargo test`、`cargo tree`）

```
指标 (metric: value)
  冷构建 wall (s):               33.92
  冷构建 累计CPU (s):            196.10
  增量构建 wall (s):             0.83
  二进制 字节 (bytes):           3290944
  二进制 体积 (MiB):             3.14
  源码规模 (行, src/*.rs 合计):  2447
  单元测试 通过:                 69
  单元测试 失败:                 0
  单元测试 跳过:                 3
  依赖 cargo tree (行):          141
  依赖 唯一 crate 数:            74
  target/release/deps 文件数:    222

每文件源码行数 (wc -l src/*.rs):
        49 src/cache.rs
       566 src/commands.rs
        69 src/fetch.rs
       134 src/install.rs
        13 src/lib.rs
       120 src/lockfile.rs
       313 src/main.rs
       264 src/metadata.rs
       333 src/resolver.rs
       394 src/rversion.rs
       192 src/version.rs
      2447 total
```

**### RESULT**: 冷构建 33.92s(CPU 196.10s)、增量 **0.83s**、二进制 3.14MiB(3290944B)、源码 2447 行、单测 69通过/0失败/3跳过、依赖 cargo tree 141 行(74 唯一 crate)。

> ⚠ **与报告不符**：报告 §4.1 记「增量构建 6.13 s」，本次实测仅 **0.83 s**（touch `src/main.rs` 后只重编 uvr 二进制 crate + 链接）。报告数字偏大约 7×，建议回改为 ~0.8 s（或注明测量口径）。其余指标全部吻合。

---

## exp05 — 生产代码质量（报告 §6.1）

**命令**：`bash experiments/exp05-code-quality.sh`（静态统计 src/ + `cargo clippy --all-targets`）

```
指标 (metric: value)
  unsafe 出现(排除注释):                       0
  panic! 出现(排除注释):                       0
  其它 panic 类宏 unreachable!/todo!/unimpl(参考): 0
  unwrap()/expect() 匹配行 合计:               75   (应≈ grep -rn 的 75)
    ├ 生产代码(测试外):                        4
    └ 测试代码(测试内):                        71
  生产代码中 .lock().unwrap()(惯用锁获取):     2 / 4
  Clippy 告警数(--all-targets):                0

生产代码中的 unwrap()/expect() 命中行(佐证多为锁获取等惯用法):
  src/commands.rs:41:                        let mut cursor = next.lock().unwrap();
  src/commands.rs:50:                        errors.lock().unwrap().push(e);
  src/commands.rs:56:    let errs = errors.into_inner().unwrap();
  src/rversion.rs:170:            .expect("已确认非空")),
```

**### RESULT**: unsafe=0、panic!=0（生产代码无显式 panic!）、unwrap/expect 共 75 行（生产 4/测试 71，生产中 2 为 `.lock().unwrap()` 惯用，另 2 为 `into_inner().unwrap()` 与 `.expect("已确认非空")`）、Clippy 告警=0。全部吻合报告 §6.1。

---

## exp06 — 完整性校验（报告 §2.10）

**命令**：`LC_ALL=C bash experiments/exp06-integrity.sh`（临时 cwd + 临时库；见文首缺陷说明 1）

```
锁文件证据 / lockfile evidence:
  dotenv: dotenv 1.0.3.9000 https://gaborcsardi.r-universe.dev sha256:5b054421cec9648d441ce2c48e7d47d5ac3578f64f00759bfc7ee95f82ce1534
  praise: praise 1.0.0 https://cran.r-project.org md5:9318724cec0454884b5f762bee2da6a1

指标 / metric                                | 结果 | 细节 / detail
-----------------------------------------------+------+-----------------------------------------
(a) lock r-universe dotenv 记 sha256          | PASS | sha256:5b054421cec9648d4…
(b) lock CRAN praise 记 md5                   | PASS | md5:9318724cec045488…
(c1) 干净 sync 校验通过并安装 dotenv           | PASS | exit=0；装出 dotenv/DESCRIPTION
(c2) 篡改 tarball → sync 拒装（非零退出+校验不符） | PASS | exit=1；sha256 校验和不符 / checksum mismatch:
                                                        期望 5b05...1534, 实得 100a...67df
(c3) 篡改被拦在安装前（临时库未写入）          | PASS | 原始=82614B 篡改后=35B；无 <lib>/dotenv

汇总 / summary: PASS=5 FAIL=0 （共 5 项断言）
```

**### RESULT**: 完整性校验成立 — lock 为 dotenv 记 **sha256**、praise 记 **md5**；干净 sync 校验通过并装出 dotenv（exit 0），篡改 tarball 后 sync 被校验拦下（exit 1 ≠ 0，命中「校验和不符/mismatch」）且临时库未写入。**5/5 断言通过。**

---

## exp07 — 原生二进制启动开销（报告 §4.1）

**命令**：`bash experiments/exp07-startup.sh`（无参数调用 uvr → 打印用法、退出码 1；冷单次 + 暖 min-of-10）

```
| 指标 / metric                          | 值        |
|----------------------------------------|-----------|
| uvr 冷启动（首次·单次）                | 6.2 ms |
| uvr 暖启动（min-of-10）              | 5.5 ms |
| 对照：R 启动（Rscript -e 1, min）      | 248.4 ms |
| 二进制体积                             | 3.14 MiB |
```

**### RESULT**: uvr 暖启动 5.5ms（冷首次 6.2ms），纯二进制启动可忽略（≪ R 启动 248.4ms）；印证报告 §4.1「启动可忽略」的**定性结论**。

> ⚠ **具体数字需说明**：报告 §4.1 表里「冷启动 0.565 s wall」这一**具体值**未能复现——本机实测冷首次仅 6.2ms、暖 5.5ms（约小两个数量级）。「启动可忽略」这一定性判断成立且被强化；若报告要保留 0.565s，应注明其测量口径（疑似含冷页缓存/外壳开销），否则建议改为个位数毫秒。

---

## exp08 — 正确性单测取证（拓扑序/并行/sync 不漂移/lockfile/verify）

**命令**：`LC_ALL=C bash experiments/exp08-correctness-tests.sh`（见文首缺陷说明 2：脚本 `GROUPS` 撞保留变量，分组失效，实际每轮跑全量 `cargo test --lib`）

脚本原始输出（16 行「组」实为本机 16 个 GID，每行都是完整 69/0/3）：

```
组/group  | 匹配 | 通过 | 失败 | 跳过 | 判定
-----------+--------+--------+--------+--------+------------------
20         | 69     | 69     | 0      | 3      | PASS
12         | 69     | 69     | 0      | 3      | PASS
...（共 16 行，均 69/0/3 PASS，对应 GID 20 12 61 79 80 81 98 33 100 204 250 395 398 399 400 701）
指标: 匹配测试数(tests run) = 1104   (= 69 × 16)
指标: 通过(passed)          = 1104
指标: 失败(failed)          = 0
```

**手工补测**（绕过 `GROUPS` bug，逐个跑报告所述 5 个主题的过滤器）：

```
topo       -> test result: ok. 4 passed; 0 failed; 0 ignored; 68 filtered out
parallel   -> test result: ok. 4 passed; 0 failed; 0 ignored; 68 filtered out
sync_plan  -> test result: ok. 3 passed; 0 failed; 0 ignored; 69 filtered out
lockfile   -> test result: ok. 6 passed; 0 failed; 0 ignored; 66 filtered out
verify     -> test result: ok. 1 passed; 0 failed; 0 ignored; 71 filtered out
```

**### RESULT**: `cargo test --lib` = **69 passed / 0 failed / 3 ignored**（脚本内 16 次一致复现）。手工补测证实 5 个主题各自全绿：topo=4、parallel=4、sync_plan=3、lockfile=6、verify=1，共 18 个针对性单测 0 失败。报告「逻辑正确性由确定性单测取证」成立（脚本分组机制本身有 `GROUPS` 命名缺陷，需修脚本，不影响结论）。

---

## exp09 — 只装源码包（报告 §4.3 / §6.2.1）

**命令**：`bash experiments/exp09-source-only.sh`（代码佐证 + 真跑 install 观察下载物）

```
证据 A：下载地址写死 src/contrib/*.tar.gz（install.rs::tarball_url），全仓搜 bin/(macosx|windows) 零命中
证据 B：uvr install 退出码 0，墙上 2197ms；下载
        https://gaborcsardi.r-universe.dev/src/contrib/dotenv_1.0.3.9000.tar.gz（82614 B, gzip）
证据 C：归档顶层为 dotenv/DESCRIPTION、dotenv/R/*.r、dotenv/man/*.Rd …；
        DESCRIPTION 无 'Built:' 字段 → 判定：源码包（非预编译 binary）
```

**### RESULT**: uvr install 下载 `dotenv_1.0.3.9000.tar.gz`（gzip、DESCRIPTION 无 `Built:` → 源码 tarball），地址恒为 `<repo>/src/contrib/*.tar.gz`；src 内无任何 binary 包路径 → 含编译的包只能现场编译。局限属实。

---

## exp10 — 端到端主干仅在 `#[ignore]` 里（报告 §6.2.8）

**命令**：`bash experiments/exp10-test-gap.sh`（数 `#[test]`/`#[ignore]` + 跑默认 `cargo test`）

```
指标 #[test] 总数 : 72     指标 #[ignore] 总数 : 3     预期默认通过 = 69
被 #[ignore] 的三测：
  - fetches_real_packages    (src/fetch.rs,   需要网络)
  - installs_praise_locally  (src/install.rs, 需要网络与 R)
  - discovers_at_least_one_r (src/rversion.rs,需要本机安装 R)
默认 cargo test 结果：test result: ok. 69 passed; 0 failed; 3 ignored（退出码 0，1.5s）
```

**### RESULT**: 默认 `cargo test` = 69 passed / 0 failed / 3 ignored；端到端（联网·下载安装·R 探测）三测全在 `#[ignore]` 后，默认 CI 不触达真实主干（源码 `#[test]`=72、`#[ignore]`=3）。局限属实。

---

## exp11 — 三处求解/缓存局限（报告 §6.2.3 / §6.2.5 / §6.2.6）

**命令**：`LC_ALL=C bash experiments/exp11-limitations-static.sh`（轻实验 + 代码佐证；见文首缺陷说明 1）

```
① 非数字版本致包被跳过：
   纯数字 1.0.5    → lock 成功：leaf 1.0.5
   含字母 1.0-alpha → 退出码 1；stderr: resolve failed: NotFound("leaf")  → 该包从索引消失
   佐证 version.rs::parse (Err(_)=>return None) → metadata.rs from_record/from_repo 跳过

② 多根「简单并集」无冲突检测：
   alpha 要 shared(==1.0.0)、beta 要 shared(==2.0.0)（矛盾）；仓库两版本都在
   单独 lock alpha → shared 1.0.0；单独 lock beta → shared 2.0.0
   一起 lock alpha beta → 退出码 0，shared 2.0.0（后根覆盖前根），零冲突报错（本应 UNSAT）
   佐证 commands.rs::resolve_all: combined.extend(resolve_pubgrub(index, root)?)

③ 缓存无失效策略：ttl/etag/if-none-match/last-modified/max-age/expire 全仓零命中
   预置陈旧缓存 → lock --repo <.invalid> 退出码 0、吐出 staleghost 9.9.9（绝不联网校验）
   删缓存 → 同命令退出码 1（转联网、.invalid DNS 失败）
   佐证 cache.rs read/write（无时间戳）+ fetch.rs get_text_cached（命中即 return）
```

**### RESULT**: 三处局限证实——非数字版本致包被跳过、多根 `extend` 简单并集无冲突检测、缓存无 TTL/etag；轻实验通过 **3/3**，均附代码位置佐证。

---

## 环境保护核查（跑完自检）

- **临时目录**：`${TMPDIR}/exp0*`、`uvr_exp*` 全部已清理，无残留（`ls` 无匹配）。
- **进程**：无残留 `R CMD INSTALL` / `Rscript` / `target/release/uvr` / `pak::` 进程。
- **全局 R 库未污染**：`.libPaths()` = site-library + Cellar；`dotenv` **未**装进全局（FALSE，我的临时安装已随临时库清除）；`praise` 虽为 TRUE 但其安装 mtime=**2026-03-02**（早于本次数月），系**预先存在**、非本次所装（exp06 对 praise 只 `lock` 取元数据、从不 install）。
- **项目 `.uvr-cache/`**：存在，mtime=**09:37**（早于本次 ~10:28 会话），且 `git check-ignore` 判定为**已忽略**；本次所有 uvr 实验均在临时 cwd 运行、未写入此目录 → 属**预先存在**，非本次污染，保持原样未删。
- **未** pip/npm/brew 安装、**未**安装任何 R 解释器、**未**改动用户全局 R 库。
