# ShellKit 路线图：三层架构与版本验收状态

状态：2026-12-12 更新（当前已发布 **v1.13.0**：设备侧深度对齐第四批 —— 锁组对齐 + 清理栈管理 + 前置条件；
主库 184 个公开函数里 **85 个**在设备侧（busybox ash / dash）同名可用）。
本文是**方向**，不是承诺 ——
每个版本的退出条件写清楚，条件不满足就不进下一个版本（见「迭代节奏」）。

进度只按**验收结果**记，不按日期：标为已完成（Completed）的每一条都能在仓库里指到判据；
未完成的一律留在「计划」里，不写「已完成 90%」这种没法验证的措辞。

## 一、目标架构：三层，单向依赖

    Developer Experience   CLI · Scaffold · AI Skill · Docs · Release
    Engineering Contracts  API Baseline · Security Policy · Ownership · Recovery · Quality Gates
    Bash Runtime Core      Filesystem · CLI · Process · Network · Config · Logging · OS

- **依赖方向只能向下**：上层可以调下层，下层永远不知道上层存在。
- **工程工具不能成为运行库的强制依赖**：`lib/core/*.sh` 被别人的工程 vendor 走时，
  不该因为 `tools/` 里的门禁脚本缺失而跑不起来。门禁只在本仓库的 CI 里存在。
- 这条约束当前是成立的（`lib/` 不引用 `tools/`），写在这里是防止以后被无意破坏。

## 二、版本验收状态

### 已完成（Completed）

| 版本 | 主题 | 验收判据（能在仓库里指到） |
|---|---|---|
| v0.18.0 | 稳定性收口：六个门禁一次落地 | CI 全矩阵可重复通过；#71–#77 各自有回归；`make check` 单命令 |
| v0.19.0 | 工程契约：API 分级 + 清单 schema 版本 | `@stability` 注解 + `tools/api_baseline.sh` 双向棘轮；三类清单带 `manifest_version` |
| v0.20.0 | 性能与开发体验 | `tools/bench.sh`（含 `--profile` 计数基线）、选项级补全、`upgrade --diff` |
| v0.21.0 | 数据安全批（#81–#88） | 删除统一走 `_sk_fs_safe_remove_owned`；prefix 互斥；恢复判据；资产不可变 |
| v0.22.0 | 供应链：正式启用 Minisign | 私钥入 secret、公钥钉进 `docs/TRUST.md`、发布后公钥一致性校验 |
| v0.23.0 | 分支覆盖棘轮 + profile 基线 | `make coverage-branch` 进 CI 双跑；基线按 CI runner 口径重算 |
| v0.24.0 | 偏差表七条全闭（备份原子写 / 暂存单文件写 / http 经 run） | `docs/SECURITY.md` 第 6 节；`test_fault_matrix.sh` 的 `backup` 行；`test_http.sh` 脱敏断言 |
| v0.24.1 | 发布链路修复 | 发布 tarball 带上 `.gitignore`；smoke 由 `release.yml` 在**真产物**上跑 |
| v0.24.2 | 数据安全收口（P0） | `_sk_own_sync` 搬不动就整轮失败、写回后 `os_sha256` 自检；`test_fault_matrix.sh` 的 `vendor\|keep-fail` 格（注入点 `TMPDIR`） |
| v0.25.0 | 发布质量前移 + API 契约 + 供应链（三批合并发布） | `tools/package_artifact_smoke.sh`（PR 与发版同一份）、`tools/upgrade_matrix.sh`、50 个 Stable API、`sign_release.sh --require` + `tools/verify_release.sh` |
| v0.26.0 | 发版原子性 + 卸载所有权（两处 P0） | draft → 独立验签 → 公开；`uninstall-self` 只删「我们装的、内容还是原样」的；`packages` job 自装 minisign + 结构判据 |
| v0.26.2 | 补签语义修复 | `sign_release.sh --file` 不再要求 `SHA256SUMS` 整份齐全（`dist` 只有一部分资产是补签的常态）；17 项资产全签名并经独立验签 |
| v0.26.1 | 系统包 job 的两处附产品：签名工具与补签前提 | `packages` job 自装 minisign；`sign_release.sh --file` 点名模式不再要求 `SHA256SUMS` 整份齐全（`tests/test_release_signing_tool.sh` 盯着签名 job） |
| v0.27.0 | 1.0 契约批：兼容承诺 + 全量分级 + 取消重跑 + 发布自检 + 矩阵 lifecycle | `docs/COMPATIBILITY.md` + `compatibility-check`；162 个公开函数 50 stable / 112 experimental、豁免名单为空；`tests/test_release_gate_cancelled.sh`；`tools/release_selfcheck.sh` + 不可选 self-check job；`upgrade_matrix` lifecycle 一格 |
| v1.0.0-rc.1 | 预发布版本语义（semver 后缀）+ RC 真实验证 | `lib/core/ver.sh` 接受并排序 `x.y.z-pre`；`tools/rc_check.sh`（对输入工程只读、先复制再跑）+ `--test-cmd`；tag 含 `-` ⇒ `--prerelease` 不占 `latest`；RPM 预发布拆 `Version`/`Release` |
| v1.4.1 | POSIX 子集与 bash core 的语义分叉（#171~#174）：同一套 API 两份实现，差集就是缺陷清单 | 锁的归属（`lock_release` 不摘别人的锁）、建锁失败不再无限循环、`ver_cmp` 认 v 前缀与预发布后缀、`retry` 补回白名单/退避上限/退出码分类；判据 `tests/posix_semantics.sh`（同一份 POSIX sh 脚本在 dash 与 busybox ash 上原样跑）+ 四条负对照 |
| v1.4.0 | POSIX/ash 侧的进程与看门狗原语（#162）：设备侧那一层终于进子集 | `lib/posix/shellkit-posix.sh` 的 `proc_start`/`proc_stop`/`proc_is_running`/`proc_watchdog`（同名同语义、返回码一致）；能力清单这四条 yes + 写清限制；判据 `tests/posix_smoke.sh`（**同一份 POSIX sh 脚本**在 dash 与 busybox ash 上原样跑，CI 必需检查「posix subset on busybox ash」）+ 三处变异自证 |
| v1.1.0 | skill 旧副本的升级通道（#140）：无所有权基线时不再静默不更新 | 措辞区分「用户改过」与「无所有权基线」；装完核对 `VERSION`，没跟上退 5 并点名 N 个文件 + `--force` 逃逸口；「装不成」仍是 3 |

### v0.24.2 —— 数据安全收口（已发布 2026-11-16）

| 交付 | 判据 |
|---|---|
| `_sk_own_sync` 的暂存/恢复失败不再被 `|| true` 吞掉 | 搬不动 ⇒ 整轮失败；恢复缺件 ⇒ 整轮失败；写回后 `os_sha256` 自检 |
| 故障注入钉住这条路径 | `test_fault_matrix.sh` 的 `vendor\|keep-fail` 格：注入点选 `TMPDIR`，只有「搬进暂存区」失败 |
| 自检：把缺陷造回去必须变红 | 还原成 `|| true` 后同一条用例必须报「搬不动却返回 0」 |

退出条件：上述三格全绿，且 `make check` 与 CI 全矩阵通过。

**结果**：本地 `make check` 78 个文件全过、CI 21/21 绿；自检（还原成 `|| true`）实测
`vendor` 返回 0，正是要治的那个静默丢失。

### v0.25.0 —— 发布质量前移（已发布 2026-11-16）

v0.24.0 暴露的缺口是：源码矩阵全绿、系统包构建也全绿，但**真产物**解包后跑套件才炸
（tarball 漏了 `.gitignore`）。说明「仓库工作树能跑」不等于「发布包能跑」。

| 交付 | 判据 |
|---|---|
| 产物验收脚本独立成 `tools/package_artifact_smoke.sh` | 与 `tools/package_tarball.sh` 同一真相源；PR 与 Release 调同一份 |
| PR 阶段就验真产物 | `ci.yml` 新增 job：打包 → 解包 → 跑整套 `tests/run.sh` → CLI 三连（doctor/new/demo） |
| 跨版本升级矩阵 | 用已发布旧版本建工程，再用当前 CLI 升级；离线时显式 skip 而不是假绿 |
| DEB/RPM 原生验证 | 已有 `packages.yml` + native smoke；补「装后可执行 / 卸载零残留」的判据引用 |

退出条件：故意漏掉一个打包文件时，**PR 阶段的 CI 必须红**（自证）。

**结果**：把 `.gitignore` 从 tarball 里删掉，脚本以 `rc=1`、
`FAIL: the release tarball is missing .gitignore` 当场失败；跨版本矩阵实测
`0.20.0 / 0.23.0 / 0.24.1 / 0.24.2 → 当前` 全部通过。

### v0.26.0 —— 发版原子性与卸载所有权（已发布 2026-11-16）

两处 P0 都是「静默」类：发布在验签之前就把资产挂出去、卸载把用户自己的文件一起删掉。

| 交付 | 判据 |
|---|---|
| 发布改成 draft → 独立验签 → 公开 | `tests/test_release_publish_order.sh`：自证分支去掉 `--draft`、对调验签与公开两步，判据必须红 |
| 卸载只删「我们装的、内容还是原样」的 | `tests/test_install_ownership.sh`；`--purge` 整体清理；与 `install-self` 共用 prefix 锁 |
| 签名覆盖全部资产，验签「一个都不能少」 | `tools/verify_release.sh` 逐个验已发布资产，缺一份即红 |
| 签名 job 必须自己装工具 | `tests/test_release_signing_tool.sh`：凡是调用 `sign_release.sh` 的 job，同一 job 内必须先装 `minisign` |

**结果**：v0.26.0（`89ba66e`）13 项资产全部签名，`draft=false` 在验签通过之后才置位；
卸载语义变化按 minor 处理，`docs/MIGRATING.md` 有对照表。

**遗留与后续**：该版缺 `.deb` / `.rpm` —— `packages` job 因缺 `minisign` 失败，
又被 `continue-on-error` 吞掉，发布说明里已如实标注；修法（job 自装工具）+ 结构判据见 #120。

### v0.26.1 —— 系统包 job 的两处附产品（已发布 2026-11-16）

这一版本身只随 `packages` job 的修复出车，但它把「可选 job 也会静默失败」这件事钉住了。

| 交付 | 判据 |
|---|---|
| 每个签名 job 自己装 `minisign` | `tests/test_release_signing_tool.sh`：凡是调用 `sign_release.sh` 的 job，同一 job 内必须先装工具 |
| `sign_release.sh --file` 点名补签不要求清单整份齐全 | 点名模式跳过整份 `SHA256SUMS` 枚举；补签场景下 `dist/` 天然只有一部分资产 |
| 迟到的 deb/rpm 用点名模式补签 | `release.yml` 的 `sign the packages` 传 `--file`；签名覆盖与 tarball 同口径 |

**结果与未完成项**：v0.26.1 的 13 项主资产全部签名、`draft=false` 在验签之后才置位；
但 `packages` job **仍然失败**，原因换成了「`--file` 补签仍在要求 `SHA256SUMS` 整份齐全」
（`SHA256SUMS lists a missing file: shellkit-skill-0.26.1.tar.gz`）—— 该修在 `569df9a` 才进 main，
**0.26.1 的 tag 不含它** ⇒ 这一版依旧没有 deb/rpm。系统包随下一版恢复；
发完必须亲自看一眼 `gh release view` 的资产清单，`continue-on-error` 不会替你看。

### v0.26.2 —— 补签语义修复（已发布 2026-11-16）

| 交付 | 判据 |
|---|---|
| `--file` 点名模式跳过整份 `SHA256SUMS` 枚举 | `tests/test_release_signature.sh` 双向：partial dist + `--file` 必须成功；同一份 dist 不点名仍必须以 `lists a missing file` 拒签 |
| 系统包恢复 | `v0.26.2` 17 项资产（含 `.deb` / `.rpm`）全部签名；`tools/verify_release.sh v0.26.2` 逐项验过，`rc=0` |

`packages` job 三个 job 全绿（quality gate → build/verify/publish → deb/rpm），
两版缺包在 `v0.26.2` 收口：`gh release view v0.26.2` 的资产清单里有 `.deb` / `.rpm` 且各带 `.minisig`。

### v0.27.0 —— 1.0 契约（已发布 2026-11-17）

这一批不加功能，只补「1.0 一发出去就没有回头路」的那几件事：承诺面、取消重跑的
发布门禁、以及「可选 job 失败不许静默」的自检。

| 交付 | 判据 |
|---|---|
| **兼容承诺文档** `docs/COMPATIBILITY.md` | semver 口径、什么算破坏性变更、弃用窗口（至少一个 minor）、experimental 边界；`tools/check_compatibility.sh` 对账小节、分级数量与豁免名单 |
| **每个公开函数都有等级** | 162 个公开函数：50 `stable` / 112 `experimental`；`tools/stability_exempt.txt` 清空并禁止回填；`tools/api_baseline.sh` 三规则 + 基线重生成 |
| **取消检查有限自动重跑** | `tools/release_gate.sh`：`completed/cancelled` 时从 `details_url` 取 run id，每个检查最多重跑一次；重跑后仍取消 ⇒ 失败（fail-closed）。`tests/test_release_gate_cancelled.sh` 十个场景（成功、再次取消、`--no-rerun`、无 URL、绿路径不受影响、查询失败、URL 不是运行页、run id 非法、检查名带路径分隔符、`gh` 不认 `--failed` 退回整轮重跑） |
| **门禁不许「零检查通过」** | 结论不再经临时文件中转 —— 那条路在文件写不出来时会数出 0 条 ⇒ 打出 `verdict: PASSED — all 0 required checks succeeded` 并放行（查不了状态却放行）；清单为空也从「静默通过」改为用法错（退 2）。判据在 `tests/test_release_gate.sh`（含把旧实现放回去必须变红的自证） |
| **可选 job 失败不再静默** | 新增 `tools/release_selfcheck.sh` + `release.yml` 的不可选 `self-check` job：等 `packages` 跑完，逐项点名主资产 / 签名 / deb+rpm，缺一个就红；`tests/test_release_selfcheck.sh` 含结构判据与自证 |
| **升级矩阵加格与生命周期** | 默认版本补 `0.26.2`；每个版本多跑一圈 `install-self → uninstall-self → 重装 → 用装出来的 CLI 再升级`；`docs/RELEASING.md` 要求 1.0 前连续三次全矩阵绿并留证据 |

退出条件：`make check` 全绿（含新增 compatibility-check）、CI 全矩阵绿、
升级矩阵在 `0.20.0 / 0.23.0 / 0.24.1 / 0.26.2` 四格上全部通过且 lifecycle 一圈全过。

**结果**：`bbfd9ea` 发车，`v0.27.0` 17 项资产（含 `.deb` / `.rpm`）全部签名，
`tools/verify_release.sh v0.27.0` 逐份验签通过；发布后自检
`tools/release_selfcheck.sh v0.27.0 --require-packages` 通过；从 Release 取回
`install.sh` 端到端装一遍（doctor / new / docs --check）全绿。CI 16/16；
分支覆盖棘轮 `whitelist 1011`、三条 `#42` 守卫臂全命中。

### API 与配置契约冻结（已随 v0.25.0 发布）

> **关于版本号**：v0.25 / v0.26 / v0.27 三批改动是同时合入 main 的，而 CHANGELOG 由
> 「距上个 tag 的提交」生成 —— 分别打三个 tag 会让 v0.25.0 的条目包含后两批、后两个变成空条目。
> 所以它们随 **v0.25.0** 一起发布（`ce23822`，13 项资产、全部签名）。本节的「Planned」清单一律按
> 实际代码状态维护，不靠版本号表达进度。

当前 184 个公开函数里 78 个是 Stable。目标不是把所有函数都升 Stable（那会锁死演进），
而是把核心能力钉死：Filesystem、Config、Run、Lock、Retry、Error、Validate、OS、CLI。

| 交付 | 判据 |
|---|---|
| 核心模块的 Stable 扩充 | 每个 Stable 函数写明：返回码、stdout/stderr、环境变量、副作用、幂等性 |
| 破坏性行为的契约化 | `fs_*` / `conf_*` 的「失败后磁盘状态」写进 `docs/REFERENCE.md` 并由基线钉住 |
| 清单契约测试 | 三类清单的 schema 版本前向/后向兼容各有一条用例 |

退出条件：Stable 集合的每一次行为变化都必须进 `docs/MIGRATING.md`，否则门禁红（已有机制，
gates 兜底，只需扩集合）。

### 供应链与运维体验（已随 v0.25.0 发布）

| 交付 | 判据 |
|---|---|
| 签名从可选改为必需 | `sign_release.sh --require`：没配私钥以 **3** 失败，不产出「看起来一样、其实没签」的发行版 |
| 公开前独立验签 | 从 **draft** Release 重新下载资产，用 `docs/TRUST.md` 固定公钥逐份验签并与 `SHA256SUMS` 对账；验不过不置 `--draft=false` |
| 诊断与恢复体验统一 | `doctor` / `repair` / `doctor --json` 的字段与措辞一致，有对账用例 |

退出条件：一次完整发布里，「下载 → 验签 → 安装 → 升级 → 卸载」全部由脚本自动判过。

### v1.0.0 —— 稳定发行版（已发布 2026-11-18）

只保留六条不能妥协的条件，其余都是加分项：

1. 用户改过的文件在安装、升级、同步、卸载与恢复失败时，不被静默覆盖或删除；
2. 关键故障路径有独立的文件哈希、清单与磁盘终态测试；
3. 已声明的 Stable API 在兼容范围内行为一致（`docs/COMPATIBILITY.md` + `compatibility-check`，
   v0.27.0 起每个公开函数都有等级；承诺面另有可 diff 的快照
   `docs/API-FREEZE.md`，由 `api-freeze-check` 对账 stable 集合 / 返回码 / CLI 形状）；
4. PR 与 Release 对同一类真实发行产物执行验收；
5. 正式发布资产有签名、不可静默替换，且能独立验证；
6. 多平台 CI 持续稳定，真实发行包在目标系统上通过安装、升级、卸载验证
   （v0.27.0：取消自动重跑一次 + 发布后资产自检 + 连续三次全矩阵绿；lifecycle 一格已进矩阵）。
   RC 验证工具 `tools/rc_check.sh` 已就绪（对输入工程只读，先复制再跑；判据见
   `docs/RELEASING.md`）；证据：`~/unix_script`（vendor 0.17.0→RC/GA，含
   `tests/ci_run.sh --phase routing` 全量用例）与 `~/tools`（legacy 0.15.0→RC/GA，
   `vendor --force` 通道），两个真实项目各跑出 install/upgrade/uninstall 证据。

**结果**：`0ed8cd3` 发车，tag `v1.0.0`（GA，`releases/latest` 指向它）；
`v1.0.0-rc.1` 保持 Pre-release（`isPrerelease=true`、`latest=false`）。
17 项资产（含 `.deb` / `.rpm`）全部签名，`tools/verify_release.sh v1.0.0` 逐份验签通过、
`tools/release_selfcheck.sh v1.0.0 --require-packages` 通过；从 `releases/latest` 取回
`install.sh` 端到端安装（doctor / new / docs --check / 工程自测）全绿，且
`SHELLKIT_MINISIGN_PUBKEY` 配了公钥时强制验签通过；发布资产公钥与 `docs/TRUST.md`
钉住值逐字一致（跨渠道核对）。CI：`quality` 全矩阵绿（含 debian:12 / rockylinux:9 /
openeuler amd64+arm64 四个 compat 格），`release` 流水线两个 job 全 success。

### v1.1.0 —— skill 旧副本的升级通道（已发布 2026-11-18）

GA 之后的第一版，只修一个真缺陷：**旧版（清单机制引入前）装的 skill 副本，升级通道被永久冻结**。

| 交付 | 判据 |
|---|---|
| **措辞分类** | 用户改过的报 `modified locally`；**没有所有权基线**的（旧副本 / 基线丢失）报 `no ownership baseline, left alone (use --force to overwrite)` —— 混报会把人指向错误的修复动作 |
| **fail-closed** | 装完核对 `VERSION`：没跟上 ⇒ 退出码 **5** + 点名「N 个文件」+ 给出 `shellkit skill install --force` 逃逸口。**两处路径都查**（「没有要写的文件」的提前返回 + 正常提交路径） |
| **退出码分流** | 「装不成」（软链 / 包残缺 / 目录不可写）仍是 **3**；「装上了但版本没跟上」是 **5**（校验失败） |
| **核对基准** | 用「包里携带的 VERSION」而不是 `$SK_VERSION` —— 发行包里的版本可能与本机 CLI 不同，拿一把尺子量所有副本会把合法安装误判成失败 |

**结果**：PR #141 合并（`b2d4baf`）；判据承重做过反向验证（把两处核对分别撤掉，用例都转红）。
覆盖率棘轮的基线在 **ubuntu 同环境**重生成（分支 ID 含函数内顺序号，改函数里的分支会漂移；
环境分叉臂跨机器对不上），差异只落在 skill 安装相关条目。


### v1.2.0 —— 归档解包 + 演练不落盘（已发布 2026-11-19）

两块能力，都落在 1.x 兼容承诺之外（标 `experimental`）：**安全解包**与**演练不落盘**。

| 交付 | 判据 |
|---|---|
| **`archive` 模块** | `archive_extract`（校验 → 穿越检查 → 软链检查 → 暂存解 → 兜底扫描 → 整体换）与 `archive_list`；按魔数认 tar/tgz/tbz2/txz/zip，v7 老 tar（没有 ustar 魔数）走 `tar -tf` 兜底 |
| **解包的安全语义** | 校验不过 ⇒ 一个字节都不解；成员名带 `..` 或绝对路径 ⇒ 连解都不解；软链按**它自己所在目录**解析目标，解析后逃出归档 ⇒ 连解都不解；解完再扫实际文件系统兜底一遍（这一遍是权威判据） |
| **不留半份** | 解到暂存目录，全部通过才**整体换**进目标目录 —— 两次 rename，目标目录要么是旧的、要么是新的，不会停在新旧混合；包里没有的旧文件保留，包里有的以包为准 |
| **演练不落盘** | `SHELLKIT_DRY_RUN_FILES=1`：`fs_*` 与 `conf_*` 的写原语只把计划打到 stderr，一个字节都不写。**独立开关** —— 不动 `SHELLKIT_DRY_RUN` 的既有语义（默认行为零变化） |
| **退出码口径** | 0/2/3/5 全部写进 `@exitcode`：「包坏了」（列不出成员、解不开）归 **5**，「环境不对」（缺 tar/unzip、文件不存在、格式认不出）归 **3** —— 没有未声明的 1 |

判据承重做过变异验证：**16 个变异点，15 个把用例打红**；剩下 1 个（「提前拒绝对目标的软链」被去掉）
被第三遍兜住 —— 整体行为没变，不算缺口，但那一层是纵深防御不是唯一防线。

**结果**：PR #163 合并（`75d37e1`）。判据承重做过变异验证：拆掉「换上去之后才套权限」
那一行，用例立刻转红（expected 555, got 700）—— 断言有判据能力，不是恒真。

途中被 CI 与三轮独立审查抓出来的真缺陷：

1. **GNU tar 读到 EOF 就当归档结束、照样退出 0** ⇒ 截断的包被静默解成
   「只有前几个成员」，而调用方拿到的是成功 ⇒ 改为自己查 tar 的**结尾标记**，
   结论与 tar 的实现无关（bsdtar 更严、GNU tar 更松，同一个包在两边给出不同
   答案本身就是缺陷）。
2. **macOS 15 上重命名一个不可写的目录会失败**（Linux 不会，内核要改写目录里
   的 `".."` 条目）⇒ 只读目标目录在 macOS 上退 5、好包被判成坏包 ⇒ 改为
   暂存目录全程保持可写、目标目录的权限在**换上去之后**才套、搬走旧目录前
   临时加 `u+w` 并在事后还原（用户的数据不该因为我们搬过它就变了权限）。
3. **root 能绕过权限检查** ⇒「旧内容回填失败」那条用例在 Linux CI 上本是假红
   ⇒ 改为按环境各断言各自的真实结果（不是「看情况放过」），并把 stderr
   塞进断言消息 —— 失败现场能直接看出是哪一步失败。
4. **干跑吞掉前置条件与安全判定** ⇒ 守卫统一后移到检查之后：演练也要把
   「这个包安不安全」判出来。

覆盖率分支基线在**runner 上**重生成（基线是运行时结论，换环境就换一份未覆盖
集合；本地 macOS/arm64 生成的必然对不上），并与 CI 棘轮输出逐条对账：
「不在基线里」的 90 条全部进了新基线，「已被覆盖」的 23 条全部不在了。


### v1.4.0 —— POSIX/ash 侧的进程与看门狗原语（#162，设备侧那一层，已发布 2026-11-21）

设备侧（NAS 的 start/stop、OpenWrt 的 init）是「装机即执行」的：改坏的现场装不了
shellkit 补救 ⇒ 那边的脚本必须是**最保守**的那一份。#144 交付了 POSIX/ash 子集，
但**进程层明确没进子集** —— 而它恰好是设备侧启动脚本的另一半：
「后台引导 + 整组停止 + 探活自愈」这三件事，设备侧至今只能手写。

| 交付 | 判据 |
|---|---|
| **同名同语义的 `proc_*`** | `proc_start` / `proc_stop` / `proc_is_running` / `proc_watchdog` 在 POSIX 子集里**同名**提供，返回码与主库一致（0/1/2/3）⇒ 设备侧脚本与 bash 侧用同一套调用 |
| **后台引导** | 脱离终端三级退化（`setsid` > `nohup` > 子 shell 忽略 SIGHUP）、pid 文件**原子写**（由子进程自己写 ⇒ `setsid` fork 时也不会记错 pid）、日志**追加**不截断 |
| **整组停止** | 拿得到进程组就整组停；拿不到就**明确退化成只停主进程** —— 宁可留子进程，也不能自杀（`kill` 打到自己的组上会静默自杀，退出码 143） |
| **探活判据** | 不能只用 `kill -0`（**僵尸假阳性**：僵尸还在进程表里，`kill -0` 仍然成功）⇒ 读 `/proc/<pid>/stat` 的状态位，`Z`/`X` 判死；查不到状态时退化成 `kill -0`（判据变粗，但不误杀） |
| **看门狗** | 探活失败与超时分开；重启带退避（1→2→4…，上限可配）；连续失败到上限**放弃并返回非 0**（无人值守设备上「放弃了」必须有人看得见） |
| **能力清单** | `lib/posix/capabilities.tsv` 里这四条标 `yes`，且第三列**写清限制**（不再是 `-`）：没有作业控制、靠 setsid 拿进程组、查不到状态时的退化 |
| **真环境验证** | 判据本体是一份 POSIX sh 脚本（`tests/posix_smoke.sh`）⇒ 同一份在 dash 与 **busybox ash** 上原样跑；CI 新增必需检查「posix subset on busybox ash」 |

判据有承重：脚本内做**变异自证**（三处：僵尸判定 / 自杀守卫 / 组长守卫），
每处都带**形状守卫**（变异必须真的落到源码上，否则「断言没变」与「缺陷没造回去」
分不开）；bash 侧再验一层「把库的僵尸判定改坏 ⇒ 判据必须变红」。

途中被实测纠正的三条**原本想当然**的写法（busybox 1.36 容器里逐条验的，不是推测）：

1. `kill -TERM -- -PGID` 在 **busybox 与 dash 上都不成立**（前者报
   `invalid number '--'`，后者报 `Illegal number: -`）⇒ 两种写法都试，
   先带 `--`（bash 认），失败再不带（busybox/dash 认）。
2. **busybox 的 `ps` 不认 `-p`**（`invalid option -- 'p'`），也不认 `stat=`
   的表头抑制 ⇒ 状态与进程组改读 `/proc/<pid>/stat`，`ps` 只当兜底。
3. **`setsid` 在「已经是组长」时会 fork** ⇒ 父进程拿到的 `$!` 可能是
   setsid 的 pid 而不是真正那条命令的 pid ⇒ pid 改为**子进程自己写**
   （exec 不改 pid ⇒ 写的必然是它）。

另有一条**判据自身的假绿**被当场抓住：POSIX 子集自己有一个公开的 `fail()`，
判据脚本再定义一个同名函数 ⇒ 被库的版本覆盖 ⇒ 失败计数永远不增 ⇒ 全绿。
⇒ 判据脚本里的辅助函数必须用**独占前缀**，且不能与被测库的公开函数重名。


### v1.4.1 —— POSIX 子集与 bash core 的语义分叉（#171 / #172 / #173 / #174，已发布 2026-11-21）

同一套 API 写成两份实现时，**差集就是缺陷清单**。v1.4.0 交付了进程层之后，
POSIX 子集与 bash core 的重叠面变大 ⇒ 用「同一题问两份实现、把输出并排贴在一起」
的方式对拍一遍，挖出四条真分叉：

| issue | 现象 | 修法 |
|---|---|---|
| #171 | `lock_release` 不从 trap 栈摘除 ⇒ 退出清理删掉**别人**持有的锁 ⇒ 互斥静默失效 | 清理栈加「按内容摘除」；`lock_release` 只删自己持有的锁（持有者 pid 不是自己就拒绝，返回 3） |
| #172 | `lock_acquire` 在 mkdir 因别的原因失败时**无限循环且零输出** ⇒ 设备侧静默挂死 | 分开「锁被占」与「建不出来」：后者立刻报错返回 3（不重试） |
| #173 | `ver_cmp` 不认 v 前缀与预发布后缀 ⇒ 同一个调用在两边结果不同 | 补齐：剥 v/V 前缀、核心与预发布分开比、正式版 > 同核心预发布、后缀逐段比 |
| #174 | `retry` 丢了白名单 / 延迟上限 / 超时分类 | 补齐 `SHELLKIT_RETRY_ON` 白名单、退避与上限（**首个延迟也要夹**）、退出码分类、用法错不重试 |

顺带修掉一个**只有真解释器才暴露**的缺陷：POSIX 子集里用了 `$((10#08))`（去前导零，
bash 扩展）—— macOS 的 bash 上一切正常（本机全绿），dash 上却报算术错误、
那一行变成**空字符串**而函数**仍返回 0** ⇒ 版本比较静默返回空。已写进坑表第 32 条。

判据 `tests/posix_semantics.sh`（一份**只用 POSIX sh 语法**的脚本 ⇒ 同一份在 dash
与 busybox ash 上原样跑），四条都有**负对照**：把缺陷造回去，判据全部变红。

**结果**：v1.4.1（`35d81a7`，PR #176）已发布 —— 17 项资产（含 `.deb` / `.rpm`）全部签名，
`tools/verify_release.sh v1.4.1` 逐份验签通过（rc=0）；发布后自检
`tools/release_selfcheck.sh v1.4.1 --require-packages` 通过；CI 16/16 全绿；
Homebrew tap 已回填 1.4.1；本机 CLI 与 claude / codex / mcode 三处 skill 已升到 1.4.1。

### v1.5.0 —— 升级不许静默改行为 + 选区原语（#161 的另一半）

**触发**：#161 说清了两件事 ——「能力找不到」（已由 PR #169 落地）与「用户拿不到新能力」。
两个真实工程（`~/unix_script` vendor 0.17.0、`~/tools` vendor 0.15.0）的副本都停在很老的版本上；
实测把它们升到 1.4.1：**API 只增不删**（1.x 新增 20 个公开函数、删除 0 个）⇒ 升级本身是安全的。
但「安全」此前**没有任何判据盯着** —— 库每加一个公开函数，就可能与工程里自己写的同名函数撞上，
而两份定义谁生效取决于加载顺序 ⇒ 工程的行为**静默**变了，退出码还是 0。

| 交付 | 判据 |
|---|---|
| `shellkit vendor` 同步前做**同名体检** | `tests/test_vendor_shadow.sh`：新引入的撞名 ⇒ 退 5 且**副本一个字节不动**；本来就撞的只提示不拦；`--allow-shadow` 显式放行；没有撞名时不报噪声 |
| 点名报出**两边定义的位置** | 报错里给出工程侧的文件:行号与库侧的文件:行号，用户不用自己找 |
| 变异自证：守卫改坏 ⇒ 撞名不再被拦 | 同一份判据里造一份「守卫被改坏」的 CLI（同 SELF_DIR，库还在）跑一遍，必须**放行** —— 证明拦住升级的确实是守卫本身 |
| 选区原语进库（收编工程里重复实现的那一小块） | 多选/区间解析（`1,3,5-8` → 去重升序、越界与逆序区间判错）与多选提示；判据含负对照：把解析规则改坏必须变红 |

**CI 抓到的两个真问题**（体检的第一版在 CI 上是红的，本机全绿）：

| 现象 | 根因 | 修法 |
|---|---|---|
| 同名体检查不出已有的撞名（CI 红、本机绿） | 扫描函数的退出码由管道末端的 `grep` 决定（grep 没匹配返回 1）⇒「扫完了、一个都没撞」被当成「扫不动」而**静默放行**；那个退出码还取决于 find 输出的**最后一个**文件有没有匹配 ⇒ 换个文件系统就换一种行为 | 扫描的退出码自己给 0（结果为空是常态）；调用方不再拿它的状态当判据；一次 find + 一次 grep（不给每个文件 fork 一次） |
| 换名被打断过的工程升级被误挡（退 5，恢复流程走不通） | 扫描把库自己的换名残骸（`vendor/.shellkit-new` / `vendor/.shellkit-old`）当成了工程的代码 ⇒ 整库被判成撞名 | 残骸从扫描里排除；判据里补上「残骸在场时同步必须照样成功」 |

⇒ 两条都写进了坑表第 35、36 条。判据分三层：**CLI 级**（`tests/test_vendor_shadow.sh`
的残骸场景）、**契约级**（`tests/test_vendor_shadow_scan.sh`：扫描的退出码必须是 0、
残骸不算工程代码、路径相对工程）、**变异自证**（`tests/test_vendor_shadow_mutation.sh`：
把旧实现逐字放回去 / 把兜底三处去掉 / 删掉残骸排除 —— 三条都得让判据变红）。

顺带记下两个**判空**的坑（坑表第 33 条）：名单带分隔符时空集合也是非空字符串 ⇒
`[ -n "$list" ]` 恒真 ⇒ 干净的工程也被拦；以及名单用换行拼时少了开头的换行 ⇒
第一个成员永远匹配不上。两者在这一版里各踩了一次。

**结果**：v1.5.0（`6945a4d`，PR #177）已发布 —— 17 项资产（含 `.deb` / `.rpm`）全部签名，
`tools/verify_release.sh v1.5.0` 逐份验签通过（rc=0）；发布流水线三个 job 全绿；
Homebrew tap 已回填 1.5.0；本机 CLI 与 claude / codex / mcode 三处 skill 已升到 1.5.0。

两个真实工程都已升到 1.5.0，并各自跑过自己的门禁：

| 工程 | 升级 | 验证 |
|---|---|---|
| `~/unix_script` | 0.17.0 → 1.5.0（`vendor/shellkit.upstream` 钉到 v1.5.0 的提交） | static 309/0/0、routing 614/0/2；`tools/check_vendor.sh` 含 L2 上游比对 ok；CI 28 个 job 全绿（含「vendor 一致性 / 上游钉扎」） |
| `~/tools` | 0.15.0 → 1.5.0（版本钉四处 + `NOTICE` 来源信息同步，`vendor/.sha256` 重算 59 条） | `make check` 全过（syntax 29 个文件 / test 18 个文件 / lint / vendor-check） |

⇒ #161 的另一半（「用户拿不到新能力」）在真实工程上闭环了：体检拦的是**新引入**的撞名，
本来就撞的（`~/unix_script` 的 `die` / `fail` / `registry_scan`）只提示 ⇒ 两个工程都能无阻塞升级。

发版过程中被本机拦下的两条：① macOS 的 `.DS_Store` 让 `tools/release.sh` 的
「工作树必须干净」检查判脏（`git status --porcelain` 含未跟踪文件）⇒ 已把 `.DS_Store`
加进 `.gitignore`（容器里没有 macOS 的全局 gitignore 时必现）；② 容器里发版最后一步
push 失败（容器无 GitHub 凭据）⇒ 提交与 tag 留在本地、由本机补推即可，
`make check` 的结论不受影响。

### v1.6.0 —— 同名两份实现的全面对拍 + 子 shell 里的 trap 语义

**触发**：v1.4.1 用「同一套 API 两份实现，差集就是缺陷清单」的方法挖出 4 条分叉
（lock ×2 / ver_cmp / retry），但那只覆盖了 POSIX 子集 32 个同名函数里的 **4 个** ⇒
剩下二十来个从没对拍过。本轮把这套方法补齐，顺带挖出一条**主库**的真缺陷。

| 交付 | 判据 |
|---|---|
| 差分对拍门禁：同一份调用在两边跑，退出码 + stdout + stderr 必须**逐字**一致 | `tests/posix_parity.sh`（纯 POSIX sh 的探针，按主库口径写调用）+ `tests/test_posix_parity.sh`（门禁）：29 个用例、绝对期望表（防「两边一起漂」）、两条变异自证、dash / busybox ash 解释器对拍 |
| POSIX 子集与主库对齐 | 差分门禁绿；`lib/posix/capabilities.tsv` 的备注写清每条的差异（为什么没有 / 有什么限制） |
| 主库：子 shell 里的 `trap_install` 不再替父进程收尾 | `tests/test_trap_subshell.sh`：**三个场景**（调用方自设的 EXIT handler / 父进程装过 trap 后继承来的那份 / 父进程入栈后继承来的清理条目）× **三条变异自证**（守卫、继承状态的两道防线、清理栈的层级过滤）；每个场景跑在**独立进程**里（父进程那一步必须是顶层 shell，否则继承层根本不存在 ⇒ 断言恒绿） |

挖出来并修掉的分叉：

1. **`die` / `fail` 参数序反了**：POSIX 子集是 `die 消息 [码]`，主库是 `die 码 消息`
   ⇒ 同一份 `die 3 "boom"` 在设备侧退 **255** 并报
   `exit: boom: numeric argument required`（主库退 3）。
2. **`log_*` 只收第一个参数** ⇒ 多参数消息的后半截被**静默丢掉**。
3. **`log_ok` 的标签**是 `[OK]`（主库 `[ OK ]`）；**`log_section`** 是 `== 标题 ==`
   （主库 `==> 标题`）⇒ 同一份脚本在两边跑，日志长得不一样。
4. **`status_emit`** 用 `%s` 打印（主库 `%b` ⇒ 转义被当字面量），且缺参时退 2（主库退 0）。
5. **`trap_push` 只存第一个参数** ⇒ `trap_push rm -rf /tmp/x` 登记的只剩 `rm`，
   退出时执行的是错的命令。
6. **`net_verify` 期望值为空**时不单独报错 ⇒ 「文件不存在 + 没配校验和」会被判成**校验通过**。
7. **`conf_get_any` 强制两个参数**（主库允许省略默认值）；**`conf_init` 不认 `--format`**
   ⇒ 现在显式拒绝不支持的格式，而不是默默当 env 解析（默默解析会让取到的值悄悄不同）。
8. **主库的真缺陷**：`trap_install` 在**子 shell** 里把调用方的 EXIT handler 链进来
   ⇒ 子 shell 退出时替父进程执行父进程的清理 ⇒ 父进程还在跑，它的临时目录已经被删了
   （后续写文件直接 "No such file or directory"）。
   **命令替换形态下 bash 3.2 与 5 都会复现**（子 shell 里 `trap -p` 两版都读到完整形态
   ⇒ 都会捕获）；括号子 shell 形态下只有 bash 5 复现（3.2 在那里读到空）。
   ⇒ 判据一律用命令替换：那是两个版本都会中招的写法，断言在两边都有牙齿。
   **继承状态有两层**：① 调用方自设的 EXIT handler（`_SK_TRAP_SAVED_EXIT`）；
   ② **库里清理栈里的条目**（`_SK_TRAP_CMDS`，普通数组 ⇒ 子 shell 继承一份副本）。
   第一版修法只堵了「不捕获」，且把「清继承状态」写在捕获分支里 ⇒ 父进程自己装过
   一次 trap 时子 shell 走不到那条分支 ⇒ **缺陷照旧复现**（实测：加了守卫仍 DELETED）。
   ⇒ 修法：每条清理动作与调用方 handler 都记「归属层级」，清理时只执行**本层**的；
   子 shell 里既不捕获、也不执行继承来的那份。
   ⇒ 另有两处跨版本陷阱：**`BASHPID` 只有 bash 4+ 才有**（用它判「在不在子 shell」
   ⇒ bash 3.2 上守卫静默失效 ⇒ 本机绿 / macOS CI 红）；
   **bash 3.2 执行「函数型」EXIT handler 时会把 `BASH_SUBSHELL` 复位成 0**
   ⇒ 层级必须在正常执行路径上取、存下来用，处理器里不能现读。

⇒ 坑表新增第 37、38、39、40、41 条；迁移说明见 `docs/MIGRATING.md` 的 1.5.0 → 1.6.0 一节。

**结果**：v1.6.0（tag → `86011a0f`，PR #178）已发布 —— 17 项资产（含 `.deb` / `.rpm`）全部签名，
`tools/verify_release.sh v1.6.0` 逐份验签通过（rc=0），`tools/release_selfcheck.sh v1.6.0
--require-packages` 也通过（rc=0），`releases/latest` 已指向 v1.6.0；Homebrew tap 已回填
1.6.0（`b5a6c04`）；本机 CLI 与 claude / codex / mcode 三处 skill 已升到 1.6.0。

**本轮审计里发现、但**不在**这一版范围的三条**（按仓库规矩记在「计划」里，不写成已完成）：

| 候选 | 现状 | 为什么这版不做 |
|---|---|---|
| 「弃用满一个 minor」的机器判据 | `docs/COMPATIBILITY.md` 自认这条承诺，但**没有任何门禁盯着**；`lib/` 里一个 `@deprecated` 都没有 ⇒ 承诺暂时无对象 | 要先有真实弃用样本；凭空造一个弃用 API 会污染承诺面 |
| CLI 本体约 470 条未覆盖分支（1227 条里占 38%） | `shellkit` 主 CLI 的分支覆盖明显偏低；`lib/core/archive.sh` 另有 68 条 | 本轮已把 POSIX 对拍与 trap 判据补齐；CLI 的分支补齐是独立一批，量太大不宜混在语义变更里 |
| `archive` 模块进 POSIX 子集 | `archive_extract` / `archive_list` 只在 bash 侧 | 设备侧解包要面对的路径穿越/软链语义要在 ash 上**实测**（busybox 的 tar 与 unzip 行为不同）⇒ 不能凭 bash 侧结论照抄 |


### v1.6.1 —— 发版链自身的失败处理（两处静默失效 + 一处配额断路）

**触发**：v1.6.0 的发版窗口里，本机连着撞上两件事 —— 容器里跑发版脚本**瞬间**失败，
屏幕上只有 git 的裸 fatal；随后 `shellkit update` 报「读不到最新版本」。两件都不是
「运气不好」，是发版链上**少了一条判据**。

| 现象 | 根因 | 修法 |
|---|---|---|
| 容器里 `tools/release.sh` 瞬间退出 128，屏幕上只有 `fatal: ambiguous argument 'HEAD'` | 容器与宿主共用同一个 `.git`；宿主刚做的 `git pull` 触发后台 `git gc --auto` 重写 `refs/heads/`，而 Docker 的 bind mount 带目录缓存 ⇒ 容器读到了「旧 ref 已删、新 packed-refs 还没生效」的那一瞬 | 环境竞态没法在库里根治，但脚本必须给出**能指导下一步**的诊断：所有 git 调用过 `_git_fail`，失败时先打 git 的 stderr 原话，再按我们自己的退出码表判（0/1/2/3/5，表格写进 `docs/RELEASING.md`） |
| `git status` 失败被**静默当成「工作树干净」**，发版照跑 | `[ -n "$(git status --porcelain)" ]` 里命令替换把退出码吞了：git 失败 ⇒ 空串 ⇒ 判定成「干净」⇒ 在**状态未知**的工作树上提交并打 tag | 退出码单独判：先 `if ! OUT=$(cmd)` 再判 `$OUT`；失败直接退 3，且工作树一个字都不许动 |
| push 失败退的是 git 的退出码，而文档写的是 1 | `set -e` 直接带走 git 的退出码（凭据/网络类 128、rejected 1 —— 两个值都出现过） | push 失败统一退 1，与文档对上 |
| `shellkit update` 报「读不到最新版本」 | 它打的是 api.github.com 的**未认证**请求，配额 60 次/小时**每个 IP** ⇒ 共享出口很容易用光（这次就撞上：403）；而同一个库里本来就有 token-aware 的实现，CLI 绕过了它 | 查最新版本改成两道：API（带 token ⇒ 5000/小时）→ `/releases/latest` 的**重定向**兜底（**不吃配额**）；真机自证：把 API 地址指向 404 端点，`update --check` 仍解析出 1.6.0 |

⚠️ 合并前复核时又抓到一处**这一版自己引入的**语义回归：给「查最新版本」加了兜底之后，
`install.sh` / `demo.sh` 在两条路都失败时一律退 5 —— 而改前「API 那一问失败」退的是 4
（网络失败）。退出码约定是「4 = 网络失败，重试可能有用；5 = 校验失败，重试同一个地址
永远不会成功」（`docs/API-FREEZE.md`）⇒ 抹平之后调用方把「断网」当成「这个版本号不可信」，
重试逻辑与告警都跟着走错。已修回：API 那一步**没拿到东西** ⇒ 4；服务器答了但内容里没有
版本号 ⇒ 5；相对 main 的行为**逐条对账后完全一致**，只有「兜底成功」是新路径。
判据补了三条（退出码必须是 4 / 必须是 5 / demo.sh 同样），外加一条变异自证
（把调用点的 `"$?"` 换回写死的 `"$SK_VERIFY"` ⇒ 用例必须变红 —— 实测报
「expected <4>, got <5>」）。教训写进坑表第 44 条。
⇒ 坑表新增第 42、43、44 条；判据是 `tests/test_release_preflight.sh`（沙箱 + PATH 上的假 git
把三种失败稳定造出来）与 `tests/test_update_latest_tag.sh`（假 curl 按 URL 分派两种响应），
两条都带**变异自证**。

⚠️ 写第一条判据时踩了一次：变异锚点只改了检查的一半（留下一个不成对的 `if`），
脚本变成语法错误退 `2` —— 而「退出码不是 3」那条断言照样绿 ⇒ **判据要成对**：
一条说「退出码对」，另一条必须说「工作树有没有被动过」。

**本轮审计里发现、但**不在**这一版范围的四条**（按仓库规矩记在「计划」里，不写成已完成）：

| 候选 | 现状 | 为什么这版不做 |
|---|---|---|
| `shellkit update` **不验 minisign 签名** | `install.sh` 配了 `SHELLKIT_MINISIGN_PUBKEY` 就验 `SHA256SUMS.minisig` 与 tarball 签名；`update` 这条路**只有 sha256**，而 `SHA256SUMS` 与包走同一个下载通道 ⇒ 签名在升级路径上等于没用（库里连验签原语都没有，`lib/` 里搜不到 minisign） | 要先在库里加一个**内部**验签原语（`_sk_*`，不进公开 API 面）并接到 `cmd_update` 上 ⇒ 新功能，值一个 minor |
| `shellkit update` 把**网络失败**也报成 5 | `cmd_update` 把 `_sk_http_latest_tag` 的 4 压成 5（`install.sh` / `demo.sh` 修好之后是 4）⇒ 三条入口的退出码口径不一致 | 改它就是**改公开可观察的退出码** ⇒ 按 `docs/COMPATIBILITY.md` 必须走 minor + 迁移表，不能塞进一个 patch |
| `install.sh` 查版本那一问**超时 900 秒** | 未认证路径复用了 `fetch` 的 `--max-time 900`（下载 tarball 用它合理，查版本不合理）⇒ 主路径「连上了但没有响应」时，兜底那条路要等 15 分钟才轮得到 | 改 `fetch_release_api` 会动到它的分支臂编号 ⇒ 覆盖率基线要重生成；与上面两条一起放到 minor 那版更划算 |
| `_sk_upgrade_journal_write` 里 `__keep` 没声明 local | 赋值落在**全局**上（同一文件里 `_sk_own_sync` 的 `__keep` 是 local，两处不互相污染）⇒ 当前无害，但这是个雷：将来谁在全局读 `__keep` 就会踩到 | 纯清理、零风险，但与本版主题无关 ⇒ 不混进同一个 patch |

**结果**：v1.6.1（tag → `81413c9`，PR #179 / #180）已发布 —— 17 项资产（含 `.deb` / `.rpm`）全部签名，
`tools/verify_release.sh v1.6.1` 逐份验签通过（rc=0），`tools/release_selfcheck.sh v1.6.1
--require-packages` 也通过（rc=0），`releases/latest` 已指向 v1.6.1；Homebrew tap 已回填
1.6.1（`bda73f9`）；本机 CLI 与 claude / codex / mcode 三处 skill 已升到 1.6.1。

### v1.7.0 —— 升级链加固（验签 + 退出码口径 + 兜底超时）

**触发**：v1.6.1 收口复核时把「发版链 / 升级链」又过了一遍，四条缺口全是**同源**的：
主路径修好了，兜底路径与另一条入口没跟上 —— 上面「四条不在这一版范围」的清单就是它。

| 缺口 | 现状 | 修法 |
|---|---|---|
| `shellkit update` **不验 minisign 签名** | `install.sh` 配了公钥就验两个 `.minisig`；`update` 只有 sha256 —— 而 `SHA256SUMS` 与包走**同一个下载通道**，中间人可以一起换掉 ⇒ 签名在升级路径上等于没用（库里连验签原语都没有） | 库里加**内部**原语 `_sk_sig_pub_configured` / `_sk_sig_verify`（`net.sh`，不进公开 API 面），接到 `_sk_update_run`：验不过 / 缺签名资产 ⇒ 5，配了公钥但没有 minisign ⇒ 3；**没配公钥 ⇒ 行为不变** |
| `shellkit update` 把**网络失败**也报成 5 | v1.6.1 给 `install.sh` / `demo.sh` 修回了 4/5 区分，CLI 却把 `_sk_http_latest_tag` 的返回码一律压成 5 ⇒ 三条入口口径不一致 | `_sk_http_latest_tag` 改**两步走**：`net_request` 在父 shell 里拿 `SK_HTTP_CODE`（命令替换是子 shell，状态码带不回来 —— 坑 42），按状态码分类：4xx/5xx 或连不上 ⇒ 4；200 没 `tag_name` ⇒ 5；没有解析器 ⇒ 3；`cmd_update` 原样透传 |
| `install.sh` / `demo.sh` 查版本复用 **900 秒**超时 | 下载 tarball 用 `--max-time 900` 合理，查版本不合理 ⇒ 主路径挂起时兜底要白等 15 分钟才轮到 | `fetch_release_api` 自己的 60 秒（与重定向那一问同口径）；两处同源函数一起改 |
| `_sk_upgrade_journal_write` 的 `__keep` 漏成全局 | 赋值落在**全局**上；当前没人从全局读它 ⇒ 无害，但是个雷 | 补 `local`；行为测不出来 ⇒ **形状守卫**钉在 `tests/test_upgrade_crash.sh` |

**判据先行**（四份，全部先红后绿，三份带变异自证）：`test_update_exitcode`（4 与 5 分开）、
`test_update_signature`、`test_install_latest_fallback`（超时 60 + demo 同口径）、
`test_upgrade_crash`（`__keep` 形状守卫）。

⚠️ 写判据时踩到两处，记下来：
① **`--check` 在解析出版本号之后就返回** —— 拿它测验签永远走不到验签段，
   第一次跑全绿不是「实现了」，是**判据没咬住**（真机复现才定位到：curl 日志里只有
   一问、一个下载都没有）；
② 假 curl 对**不带 `-w` 的下载调用**也打了状态码 ⇒ `"200"` 混进被测命令的 stdout
   把断言搅黄 —— 假命令要按**调用形态**分派（带不带 `-w`），只按 URL 分派不够。

**结果**：v1.7.0（tag → `35961ae`，PR #181）已发布 —— 17 项资产（含 `.deb` / `.rpm`）全部签名，
`tools/verify_release.sh v1.7.0` 逐份验签通过（rc=0），`tools/release_selfcheck.sh v1.7.0
--require-packages` 也通过（rc=0），`releases/latest` 已指向 v1.7.0；Homebrew tap 已回填
1.7.0（`6606a1e`）；本机 CLI 与 claude / codex / mcode 三处 skill 已升到 1.7.0。

⚠️ 发版窗口记一笔环境事故：测试容器镜像被清理后按印象重建，**漏装 curl** ⇒
`make examples` 里 `fetch-release` 报「curl or wget is required」—— 而示例的判据
`assert_stdout_empty` 只看 stdout、**吞掉退出码与 stderr**，失败直到下一条断言
（`current should be 1.0.0`）才暴露。补上 `curl wget zip` 后一次通过。
⇒ 教训：重建环境要按「套件实际用到的工具」对账，别按印象装；判据吞掉的失败
会把根因推到离现场两步远的地方。

### v1.8.0 —— 承诺兑现与口径修正（已发布 2026-11-23）

全景扫描（A 质量纵深 5 项 / B 扩面 4 项 / C DX 3 项 / D 顺手 1 项）之后，本版取「把已承诺的做扎实」，三个目标：

| 目标 | 判据 |
|---|---|
| **设备侧前置批**：能力清单口径修正（os_* 的「包管理器」套话）+ 5 个前置/平台小原语进 POSIX 子集（`os_name` / `os_arch` / `os_is_root` / `os_has_cmd` / `require_cmd`） | `tests/posix_parity.sh` 同名对拍（新增 10 用例，绝对期望表 + 解释器对拍，39 个用例）；`tests/test_posix_reasons.sh`（理由口径断言 + 变异自证：理由表改回套话必须红） |
| **弃用机器判据**：COMPATIBILITY 承诺的「弃用满一个 minor」过去零门禁 | `tools/check_deprecation.sh`（`make deprecation-check` 进 check）：注解 ↔ 台账 ↔ 迁移表 ↔ 移除窗口四向对账；`tests/test_deprecation_gate.sh` 十条夹具双向 + 两处变异自证（含规则 (d) 反向与悬空注解红覆盖）；空状态合法（当前 0 个弃用 = 已武装无目标） |
| **stable 扩充**：28 个三条件候选全升（50 → 78 stable） | 既有三道门禁：`api-baseline-check` / `api-freeze-check` / `compatibility-check`；MIGRATING 有 1.7.0 → 1.8.0 承诺扩张段 |

设计文档：`docs/superpowers/specs/2026-11-22-v1.8.0-contract-depth-design.md`。

### v1.13.0 —— 设备侧深度对齐第四批（已发布 2026-12-12）

| 交付 | 判据 |
| --- | --- |
| **锁组对齐 + `lock_held`**：修路径穿越校验、占用退 3、文案与空 pid 拒删、静默退出清理 | 同名对拍 +9 个用例；设备侧绝对期望（ash 上跑，容器内用后台 sleep 造「别人持锁」现场） |
| **清理栈管理 3 个**：`trap_pop` / `trap_list` / `trap_cleanup`（栈顶=最近登记，支持空命令，退出处理器复用 `trap_cleanup`） | 同名对拍 +7 个用例；设备侧绝对期望 |
| **前置条件 2 个**：`require_root` / `require_file` | 同名对拍 +5 个用例（函数注入 `id` 判 root/非 root）；设备侧绝对期望 |
| **能力清单 79 → 85**；变异自证 **8 → 11 处且全部去假阳性** | `_mutate` 加三道自检：awk rc=0、`sh -n` 合法、diff ≤ 20 行 |

**对拍抓出的既有问题**：

- `lock_release` 原来不校验锁名（`../evil` 可拼出锁目录之外的路径）⇒ 补与主库 `_sk_lock_name_ok` 同一口径的校验。
- `lock_acquire` 被活着的实例占用时 POSIX 退 1，主库退 3（`SK_PRECOND`）；`test_posix.sh` 还把 1 钉成了期望 ⇒ 改为 3。
- `_sk_posix_trap_forget` 的 `sed -n '2,\$p'` 在 macOS BSD sed 上报 `unterminated regular expression` ⇒ 改为 `'2,$p'`。
- **变异自证假阳性**：awk `pattern { action }` 不默认打印行 ⇒ 原 M1/M3/M4/M5/M7 生成的是空文件；修正后补上了
  `01.1.1.1` 两位前导零与 `conf_set_after_load` 漏调 `conf_init` 两个真实判据缺口。

**下一批候选**：剩余 99 个主库公开函数（清单 101 个 `no` 条目）里，评估 `archive_list` / `archive_extract`
（离线包解包，主库 791 行，需单独一版做路径穿越与合并对拍）与 `run`（命令执行与脱敏）。

### v1.12.0 —— 设备侧深度对齐第三批（已发布 2026-12-12）

| 交付 | 判据 |
| --- | --- |
| **发行版与桌面探测 6 个**：`os_release_field` / `os_distro_id` / `os_distro_name` / `os_distro_family` / `os_desktop_env` / `os_is_desktop` | 同名对拍 +11 个用例；设备侧绝对期望（ash 上跑） |
| **备份与临时目录 2 个**：`fs_backup` / `fs_tmp_init` | 同名对拍 +6 个用例（轮转、同一秒防覆盖、排除 `.tmp.??????`、退出清理）；轮转不用 `sort \| while read` 提前退管道（防 SIGPIPE） |
| **`validate_version`**：主库 ERE 的严格等价翻译（`v` 前缀 + 数字串 + 空或 `[-+.]` 开头的后缀，其余字符限 `[0-9A-Za-z.-]`） | 同名对拍 +3 个用例 + **409 样本模糊差分**（主库 ERE vs POSIX 判定 0 分歧） |
| **能力清单 70 → 79**；变异自证 **6 → 8 处** | 新增「`validate_version` 误放行 `+`」与「`fs_backup` 轮转不排除 `.tmp.??????`」 |

**过程中的两处修正**：

- `validate_version` 第一版误把 `+` 放进后缀字符集 ⇒ `1.2.3-rc.1+build` 被误放行 ⇒ 对拍当场抓出并修正。
- `test_posix_reasons.sh` 的变异自证原来改 `os.sh` 的 `no` 兜底理由；`os_distro_id` 升 `yes` 后那条路够不到了 ⇒
  改打 `os_sha256` 的理由（去掉 `net_sha256` 指向），并把 `os_distro_id` 纳入「必须是 yes」断言。

**下一批候选**：`cli` / `run` / `git` / `archive` 等剩余 105 个主库公开函数（清单共 107 个 `no` 条目，含 `_t` / `_tn`）里，优先评估设备侧部署真正会用到的
`run`（命令执行与脱敏）、`archive_extract` / `archive_list`（离线包解包）与 `require_file` / `require_root`。

### v1.11.0 —— 设备侧深度对齐第二批（已发布 2026-12-12）

延续「主库有的公开函数，设备侧也要有同名同义的那一份」：本版把 `conf` 模块**完整**搬进 POSIX 子集，
并把 v1.10.0 记下的 `net_download` 语义分叉收口。

| 交付 | 判据 |
| --- | --- |
| **配置层全量 10 个**：`conf_file` / `conf_format` / `conf_get` / `conf_has` / `conf_load_dotenv` / `conf_source` / `conf_set` / `conf_unset` / `conf_disable` / `conf_keys`，且 `conf_init` 支持 `auto` / `env` / `dotenv` | 同名对拍 +30 个用例（配置层多键删除、no-op 写、export/引号/尾空白写回）；设备侧绝对期望（ash 上跑） |
| **动态配置层**：POSIX 没有数组 ⇒ 用 `SK_CONF_KEY_<i>` / `SK_CONF_VAL_<i>` 与 `SK_CONF_N` 存键值；`conf_get_any` 读 shell 变量本身（与主库一致，不要求已 export） | 覆盖棘轮（70 个 `yes` 全有判据）；`_sk_posix_valid_name` 拒绝数字开头（防 `${1ABC-}` 报 bad substitution） |
| **`net_download` 对齐**：缓存命中复用、`.part.<pid>` 临时文件、镜像回退、`downloading:` 日志、四个退出码分开 | 同名对拍 +5 个用例；`tests/test_net.sh` 补「缺下载工具退 3」 |
| **主库 `tr` 收口**：`os` / `http` / `prompt` 走 `_sk_str_lower`，`i18n` 域名后缀用显式 ASCII 范围 | `tests/test_tr_fallback.sh`：不认字符类的 `tr` 替身 + 结构判据 + 变异自证 |
| **能力清单 60 → 70** | `bash tools/check_posix.sh --write` 重生成；分支覆盖基线在 `ubuntu-latest` 重生成（白名单 1242 → 1231） |

**变异自证扩到 6 处**：新增「配置层删除平移起点」与「`conf_set` 后同步配置层」，改坏后对拍必红。

**对拍抓出的两处主库真 bug**：

1. `_sk_conf_layer_del` 平移起点写成 `0` 而不是命中下标 `__i` —— `conf_load_dotenv` 载入多个键后，
   `conf_unset` / `conf_disable` 删中间键会**弄丢首元素、留下被删的键**。修为从 `__i` 开始平移。
2. `net_download` 用 `if ! _sk_download_raw ...` 拿不到子命令退出码 ⇒ `@exitcode 3`（没有 curl 或 wget）
   **不可达**。现在缺工具退 3，下载失败退 4。

**CI 抓到的判据缺陷**：`net_download_no_tools` 原来靠清空 PATH 造「没有下载工具」的现场 ——
但 **busybox ash 以 standalone 模式跑时 `wget` 是内置 applet**，PATH 为空照样找到 `wget`！
改成在子 shell 里用 POSIX 函数拦截 `command -v curl/wget`（dash / busybox ash / bash 实测一致）。
本机也用 `busybox:latest` 容器实测了 151 个对拍用例与设备侧绝对期望。

**下一批（已立项）**：`os_release_field` / `os_distro_*` 发行版探测进子集 + `fs_backup` / `fs_tmp_init` + `validate_version`。

### v1.10.0 —— 设备侧深度对齐（POSIX 子集扩面第一批，已发布 2026-12-12）

主线延续 v1.4.0 / v1.4.1 / v1.6.0 / v1.8.0 的「设备侧那一层」：**主库有的公开函数，
设备侧也要有同名同义的那一份**。本版只做**扩面**（不加新的公开 API 面，只把既有
API 在设备侧补齐），主库语义零变化。

| 交付 | 判据 |
| --- | --- |
| **fs 组 6 个**：`fs_atomic_write` / `fs_atomic_copy` / `fs_ensure_line` / `fs_ensure_block` / `fs_ensure_symlink` / `fs_tmpdir` | 同名对拍 +21 个用例；设备侧绝对期望（ash 上跑）断言结构事实（内容逐字、权限位、幂等不增行、拒绝覆盖普通文件后原文件没被动过） |
| **str 组 7 个**：`str_trim` / `str_lower` / `str_upper` / `str_repeat` / `str_contains` / `str_starts_with` / `str_ends_with` | 同名对拍 +22 个用例；POSIX 没有 `printf -v` ⇒ 用 `eval` 写回（值是字面量）；主库的 25 个保留名逐字镜像 |
| **validate 组 8 个**：`validate_not_empty` / `validate_single_line` / `validate_key` / `validate_port` / `validate_ip` / `validate_abs_path` / `validate_url` / `validate_enum` | 同名对拍 +21 个用例；失败原因写进 `SK_VALIDATE_ERR`，消息逐字对齐主库英文原文 |
| **覆盖棘轮**（新）：清单里标 `yes` 的每个函数都必须有判据 | `tests/test_posix_parity_coverage.sh`：四份判据文件（对拍 / 语义分叉 / 设备侧绝对期望 / POSIX 通用用例）逐个点名；不设豁免名单 |
| **变异自证** ×4：`str_lower` 的 tr 方向 / `fs_atomic_write` 的 chmod / `validate_ip` 的段集合 / `str_repeat` 的计数 | 每处改坏后对拍必须出现差异；「变异没落到源码上」也要判红 |
| 能力清单 37 → **60** | `bash tools/check_posix.sh --write` 重生成；第三列逐条写明限制（不是 `-`） |

**过程中的两处实现取舍**（都写进了设计档）：

1. `validate_single_line` 判「值里带 CR」：原计划用源码里的**字面 CR 字节** ——
   但那个字节在编辑链路里会被悄悄弄丢（工具链重写这一行时它就没了）⇒ 门禁会退化成
   「谁碰过这行谁负责补回来」。改成 `tr` 去掉 LF/CR 再比对，并把门禁从「查字节个数」
   改成**查能力**（带 LF/CR 的值必须被拒）⇒ 实现怎么写都不影响判据的有效性。
2. `validate_ip`：主库用一条 ERE 正则；POSIX 的 `case` 里 `|` 是**语法层**的分隔符，
   展开出来的交替不成立（实测 dash 直接不匹配）⇒ 改成**逐段判定**（每段六个模式穷举），
   与主库 ERE 的集合等价。

**顺带修掉的门禁假阳性**：`check_posix.sh` 的 bashism 扫描是行级正则，把**字符串字面量**
里的词也当成了 bash 语法（`awk` 程序里的 `function` 与双括号、错误消息里的 `source` 一词）
⇒ 扫描改成先剥掉字符串再匹配，并给它加**自证**：代码里的 `local` 必须仍被抓到，
字符串里的词必须不再被抓到。

**顺带修掉的一处主库静默失效（CI 当场抓到的）**：`str_lower` / `str_upper` 依赖 `tr` 的
POSIX 字符类，而**某些 busybox 构建的 `tr` 不认字符类** ⇒ `tr '[:upper:]' '[:lower:]'`
把方括号当成 8 个**字面字符**去映射 ⇒ **字母原样返回**（返回码 0、输出看着正常）。
设备侧更隐蔽：**busybox ash 以 standalone 模式跑时用的是 busybox 自带的 tr（不走 PATH）**
⇒ 同一份脚本在普通 Linux 上转得好好的，在设备上不动；CI 的普通 runner 上也永远看不到
（它有 GNU coreutils）⇒ 本地怎么测都是绿的，只有 ubuntu-22.04 那一档红。
⇒ 修法：先探一次这个 `tr` 认不认字符类（拿 `A` 试），认就用字符类（Unicode locale 下
也能转非 ASCII 字母），不认就退回显式 ASCII 范围。主库与 POSIX 子集同一套逻辑
⇒ 两侧永远同义。判据：`tests/lib/classless_tr.sh`（一个不认字符类的 `tr` 替身）
放在 PATH 前面跑一遍 —— 主库与设备侧各判一次，且都做了**变异自证**
（把修复回退成旧写法，判据必须变红）。

**下一批遗留**：主库里另外 4 处 `tr '[:upper:]' '[:lower:]'`（`i18n` 的域名后缀、
`os` 的发行版 ID、`http` 的请求头名、`prompt` 的 y/n 答案）也是同一根因 ——
它们都是 **ASCII 域**（改成显式范围即可，语义不变），但要改就一起改，
避免同一版里两种写法并存 ⇒ 留给下一批。

**对拍当场抓到的两处真缺陷**（不是本版引入，是既有缺陷被对拍翻出来）：

- POSIX 的 `str_trim` 因为模式里多了一对转义引号 ⇒ 模式里带了字面引号 ⇒ 永远匹配不上
  ⇒ 设备侧 `str_trim` 静默不生效（主库是对的）；
- POSIX 的 `net_download` 少了主库的 `downloading:` 日志，且没有缓存复用、
  `.part` 临时文件与镜像回退 ⇒ **语义不一致**。本版把它写成**声明过的差异**
  （判据挪到设备侧绝对期望，不进同名对拍），对齐留给下一批。

**下一批（已立项）**：os / net / conf 三组进子集 + `validate_version`（主库用 ERE 正则，
POSIX 无正则 ⇒ 单独做）+ `net_download` 与主库对齐 + `fs_backup` / `fs_tmp_init`。

### 覆盖率长跑（立项，首批后置）

CLI 与核心模块的分支缺口量太大，不混进语义变更版（v1.6.0 审计的结论）。按批推进、每批独立 PR：

| 批次 | 目标 | 当前缺口（`tools/coverage_branch_baseline.txt` 实测） |
|---|---|---|
| 1 | `shellkit` CLI，按子命令组切（install/update/vendor / scaffold/upgrade / doctor/repair …） | 471 |
| 2 | `lib/core/os.sh` + `http.sh` | 79 + 58 |
| 3 | `lib/core/archive.sh` + `proc.sh` | 68 + 56 |
| 4 | `config.sh` + `run.sh` + 长尾（scaffold 44 / fs 42 / install.sh 45 / repair.sh 34 / git 27 …） | 53 + 51 + … |

纪律（每批必须全部满足）：

1. 一个批次 = 一个独立 PR，**只加测试、不动语义**；
2. 不与语义变更混批；
3. 基线在与 CI runner 同环境重生成（坑 16：基线是运行时结论）；
4. 批末白名单行数必须**下降**（棘轮双向：已覆盖的必须移出）。

**首批不进 v1.8.0**（立项但后置）。

**结果**：v1.8.0（tag → `76b03ab`，PR #183）已发布 —— 17 项资产（含 `.deb` / `.rpm`）全部签名，
`tools/verify_release.sh v1.8.0` 逐份验签通过（rc=0），
`tools/release_selfcheck.sh v1.8.0 --require-packages` 通过（rc=0），`releases/latest` 已指向
v1.8.0；Homebrew tap 已回填 1.8.0（`804749c`）；本机 CLI 与 claude / codex / mcode 三处
skill 已升到 1.8.0；两处项目内副本（`~/unix_script` / `~/tools` 的 `vendor/shellkit`）
同步升到 1.8.0，各自的 L1 清单与版本钉版同步重生成（两仓 `make check` 全绿）。

⚠️ 发版窗口记两笔环境事故：

1. **分支覆盖基线在本地容器里重生成不出来**：本机是 arm64 Mac，容器要跑 `--platform
   linux/amd64`（qemu 模拟）⇒ 全套件里 `test_install.sh` 撞它自己的 900 秒单文件预算
   超时（它要真下载安装包），脚本在写基线之前就退（exit 3）⇒ **容器跑完基线文件
   根本没变**。加上 `docker run --rm` 把容器日志一起删了，失败原因一度查不到。
   ⇒ 正解就是 `tools/coverage.sh` 头部写的那条：「**最稳的做法是在 CI 里重生成**
   （与门禁同一个 runner）」—— CI 的 `coverage ratchet` 在门禁同环境上算出的未覆盖集
   是 1230 条（原基线 1231 条减去已被 parity 探针覆盖的 `lib/core/os.sh:os_is_root:1`，
   反向规则一条没报），据此改基线，CI 复跑转绿。⇒ 教训：**基线这种事别在本地模拟里重造**，
   门禁同环境已经算过一次了；容器跑这类活儿要么别用 `--rm`（日志留证），要么别跑。
2. **`~/tools` 仓推不上去**：它的远端是内网 GitLab（`om-gitlab.kylinos.cn`），本机网络
   到不了 ⇒ vendor 升级的提交只能留在本地（`51ff7df`），工作树干净、待有网时再推。

## 三、战略取舍

**值得继续投入**：Bash 工程标准化 —— 让运维、部署、安装与自动化脚本具备一致的
错误处理、文件安全、测试、升级与发行规范。这是 ShellKit 最清晰的定位。

AI Skill 是重要的分发与开发入口（让 AI 编码工具生成符合 ShellKit 约束的代码），
但**不把 ShellKit 做成通用 Agent 平台或任务编排系统** —— 那会吃掉 Bash 3.2 兼容与
轻量化优势。

**不吸收的能力**：跨主机编排、声明式资源管理、长生命周期控制循环
（Ansible / Taskfile / Go Task / Kubernetes 运维控制器的范畴）——
这些不属于 ShellKit 最有竞争力的范围。

**TUI / 菜单层（两级导航 + fzf 模糊搜索 + 状态图标 + 多选）：留在应用层，不进库**。
这是 #161 要求的取舍讨论，结论按真实工程的数据给：`~/unix_script` 那 1955 行重写层
逐段拆下来，**约 90% 是工程内容**（图标、注册表查询、动作键、分类布局），
可复用的机制只有 fzf 参数拼装、预览支持探测、行拼装几处（约 60–80 行）。
⇒ 进库只能给工程一小块机制，却要背上「一整套 UI 框架」的承诺面：
终端控制、可选依赖 fzf、POSIX / 设备侧根本用不上、还得进 API 冻结清单。
⇒ 库的职责是**让这类能力可发现**（`docs/CAPABILITIES.md` + skill 包里的能力索引），
而不是替工程写菜单；工程自己写菜单时，应当直接复用库里的原语。
⇒ 真正该进库的判据是「**纯逻辑、UI 无关**」：多选/区间解析这类原语就符合，
已在 v1.5.0 收进库。

## 四、迭代节奏（教训写成规则）

v0.18.0 一次性引入六个门禁、同时制造 11 个跨平台红灯 —— **速度不能以「跨平台不可复现」
为代价**。以后固定走这条线：

    一个版本确定少量核心目标
      → 先建立可复现测试（本机 + 至少一个容器）
      → 分批合并（每批都能独立回滚）
      → 全矩阵通过
      → 最后发布

配套纪律：

- 新门禁**先在 Linux 与 macOS 各跑一次再合**；失败日志必须能看到第一因；
- 判据不许依赖 Runner 预装的软件集合（#72 就是这么红的）；
- **重活用例在机器负载高时会假红**：单文件时限（默认 300 秒）撞上时表现为没有 `FAIL:`
  明细的 `FAILED: <file>`。判红前先看 `uptime`，并在空闲机或容器里复验一次，
  否则会去修一个不存在的缺陷；
- **本地开发用 `TEST_TIMEOUT=<n>` 放宽单文件时限**，而不是改测试本身；
- 发布前必须验**真产物**（见 v0.25.0），只验工作树是不够的。
