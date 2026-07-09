# uvr 实验台（experiments/）— 脚本 ↔ 报告结论 ↔ 实测

每个 `expNN-*.sh` 复现 `docs/REPORT.md` 的一条（或几条）结论，采集真机数据。

- **运行全部**（按文件名排序、串行）：`bash experiments/run_all.sh`（每脚本默认超时 240s，可 `EXP_TIMEOUT=... ` 覆盖）。
- **完整真实输出 + 逐条判定** 见 [`RESULTS.md`](./RESULTS.md)。
- 本次运行：2026-07-08，macOS x86_64，R 4.5.2，pak 0.9.5，`target/release/uvr`。
- 铁律：所有 uvr 实验用临时库/临时 cwd，跑完清理；**绝不污染全局 R、绝不 pip/npm/brew、绝不装 R 解释器**。

## 映射表

| 脚本 | 验证的报告结论 | 本次实测结果 | 判定 |
|---|---|---|---|
| **exp01** resolve-latency | §4.2 解析延迟 uvr 5.9ms vs pak 5709ms ≈ **970×**；pak 含 R 启动 ≈262ms | uvr **5.7ms** vs pak **4880ms** ≈ **856×**；R 启动基线 **221ms** | ✅ verified（量级一致；比值 856× 而非 970×，随机波动，同数量级） |
| **exp02** cache-warm | §2.5/§4.2 lock 元数据 冷≈**148.5ms** / 暖≈**5.9ms** / ~**25×** | 冷 **147.2ms** / 暖 **6.4ms** / **23.0×** | ✅ verified（几乎精确吻合） |
| **exp03** install-e2e | §4.2 端到端装 dotenv：uvr 暖 1609ms vs pak 暖 6391ms ≈ **4×** | uvr 暖 **1550ms** vs pak 暖 **5044ms** ≈ **3.3×**；uvr 冷 2301ms | ✅ verified（uvr 冷 2301≈报告 2307；比值 3.3× 略低于 4×，pak 本次更快，同量级） |
| **exp04** build-metrics | §4.1 冷构建 35.9s(CPU 192s)、增量 **6.13s**、二进制 3.14MiB、源码 2447 行、单测 69/0/3、cargo tree 141 行 | 冷 **33.92s**(CPU 196s)、增量 **0.83s**、**3.14MiB**、**2447 行**、**69/0/3**、**141 行** | ⚠ adjusted（增量 **0.83s ≠ 报告 6.13s**，报告偏大 ~7×，需回改；其余全部吻合） |
| **exp05** code-quality | §6.1 无 unsafe、生产无显式 panic!、少数惯用 unwrap（多为锁）、Clippy 零告警 | unsafe **0**、panic! **0**、unwrap 生产 **4**(2 为 `.lock().unwrap()`)/测试 71、Clippy **0** | ✅ verified（完全吻合） |
| **exp06** integrity | §2.10 lock 记校验和（r-universe→sha256 / CRAN→md5）；sync「下载后、安装前」校验；篡改被拒装、库未写入 | 5/5 断言 PASS：dotenv=sha256、praise=md5；干净 sync exit 0 装出；篡改 sync exit 1「校验和不符」、临时库无 dotenv | ✅ verified（脚本需 `LC_ALL=C`，见 RESULTS 缺陷说明） |
| **exp07** startup | §4.1 冷启动 **0.565s** wall（user≈0）、启动可忽略 | 暖 **5.5ms**、冷首次 **6.2ms**（≪ R 启动 248ms） | ⚠ adjusted（「启动可忽略」✅ 且被强化；但具体 **0.565s 未复现**，实测个位数毫秒，报告该数字需注明口径或改小） |
| **exp08** correctness-tests | §3.6/§6.1 拓扑序/并行/sync 不漂移/lockfile v1–v3/整合校验 由确定性单测取证 | `cargo test --lib` **69/0/3**（16× 复现）；手工补测 topo=4/parallel=4/sync_plan=3/lockfile=6/verify=1 全绿 | ✅ verified（结论成立；脚本 `GROUPS` 撞 bash 保留变量致分组失效，已手工补证，需修脚本） |
| **exp09** source-only | §4.3/§6.2.1 只装源码包（src/contrib/*.tar.gz），含编译的包需现场编译 | 下载 `dotenv_…tar.gz`（gzip，DESCRIPTION 无 `Built:`→源码）；代码无 binary 路径 | ✅ verified（局限属实） |
| **exp10** test-gap | §6.2.8 端到端主干仅在 `#[ignore]`，默认 CI 不跑真实主干 | `#[test]`=**72**、`#[ignore]`=**3**（fetch/install/rversion 三真测）；默认 `cargo test` **69/0/3** | ✅ verified（局限属实） |
| **exp11** limitations-static | §6.2.3/§6.2.5/§6.2.6 非数字版本致跳包、多根并集无冲突检测、缓存无 TTL/etag | 3/3 轻实验 PASS：`1.0-alpha`→NotFound 跳包；`alpha+beta` 矛盾却 exit 0 shared=2.0.0；陈旧缓存 exit 0 不联网 | ✅ verified（脚本需 `LC_ALL=C`，见 RESULTS 缺陷说明；三处局限属实） |

## 判定图例

- ✅ **verified**：实测与报告结论一致（数字在同量级/波动范围内）。
- ⚠ **adjusted**：定性结论成立，但**有具体数字需回改报告**（exp04 增量构建、exp07 冷启动）。
- ❌ **failed**：本次未能验证（无）。

## 需要回改报告的数字（摘要）

1. **§4.1 增量构建 6.13s → ~0.83s**（实测偏小 ~7×）。
2. **§4.1 冷启动 0.565s → 个位数毫秒**（实测暖 5.5ms / 冷 6.2ms；或注明 0.565s 的测量口径）。

其余性能/质量/功能/局限结论均与报告吻合（比值类如 856× vs 970×、3.3× vs 4× 属正常波动，同量级）。
