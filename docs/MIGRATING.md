# 把 shellkit 接进既有项目

不要求你先重写脚本。三种接入姿势从"零承诺"到"全套"，按你能接受的风险选。

## 三分钟决策

| 姿势 | 改动量 | 适合 | 代价 |
|---|---|---|---|
| **A. 只借测试** | 拷 2 个文件 | 已有脚本能跑但没测试 | 拿不到 log/config/prompt |
| **B. vendor 整个库**（推荐） | 一条命令 + 每个脚本 2 行 | 绝大多数项目 | 库里镜像进仓库（约 400KB，含 CLI 与模板） |
| **C. 全局安装** | 一条命令，脚本靠 PATH 找库 | 只在自己机器上跑的脚本 | 别人/CI 必须先装，版本不可控 |

一句话：**要分发给别人的项目一律选 B**，因为库跟着代码走，git 里能 diff、能回滚、离线能跑。

## A. 只借测试（最小侵入）

只拷两个文件，不碰业务代码，立刻有断言能力和逐文件执行器：

```bash
mkdir -p tests
cp <shellkit>/tests/test_helper.sh <shellkit>/tests/run.sh tests/
```

然后照着它写第一个测试：

```bash
#!/usr/bin/env bash
. "$(cd "$(dirname "$0")" && pwd)/test_helper.sh"

out=$(bin/mytool --version 2>/dev/null)
assert_ne "" "$out" "--version 不该为空"
assert_exit_code 2 bin/mytool no-such-command
```

`tests/run.sh` 会自动发现 `tests/test_*.sh` 并逐个 `@bash` 执行，
每个文件固定从 `/dev/null` 取 stdin（不会因为等输入挂死），有 `timeout` 就给单文件上限。

**这一步的收益**：你现在就能对既有脚本做回归，不用先引入任何依赖。

## B. vendor 整个库（推荐）

```bash
cd /path/to/your-project
shellkit vendor .
```

产出：

```
your-project/
└─ vendor/shellkit/
   ├─ lib/           27 个模块（bootstrap.sh + core/*.sh）
   ├─ locale/        gettext 译文（en / zh_CN / zh_Hant）
   ├─ templates/     脚手架模板（副本自己就能 new / upgrade）
   ├─ tests/         测试基建（test_helper.sh + run.sh）
   ├─ shellkit       CLI 本身（副本自己就能升级工程）
   └─ VERSION        锁定的版本号
```

副本自带 CLI 与模板，所以工程被拷到一台**没装 shellkit 的机器**上时，
`./vendor/shellkit/shellkit upgrade .` 照样能离线升级。

脚本里两行接入：

```bash
#!/usr/bin/env bash
set -euo pipefail

. "$(cd "$(dirname "$0")/.." && pwd)/vendor/shellkit/lib/bootstrap.sh"
```

就这些。`bootstrap.sh` 会按拓扑序把 27 个模块加载好，设置 `SK_*` 常量与退出码，
**不改你的 shell 选项、不改 cwd**——你的脚本还是你说了算。

### 为什么是 `vendor/` 而不是装到系统里

- **可复现**：CI 不用先装东西，`git clone` 完就能跑。
- **可追溯**：库的每次升级都是一个可以 diff 的提交，不是"某天机器上的版本变了"。
- **可共存**：不同项目可以锁不同版本，互不影响。

## C. 全局安装（自用脚本可以）

```bash
shellkit install-self --prefix ~/.local
```

脚本里就得靠 PATH 找库（脆弱，不推荐给要分发的项目）：

```bash
SHELLKIT_HOME=${SHELLKIT_HOME:-$(cd "$(dirname "$(command -v shellkit)")/../share/shellkit" && pwd)}
. "$SHELLKIT_HOME/lib/bootstrap.sh"
```

## 升级与防漂移

库更新后，把新版本同步进项目：

```bash
shellkit vendor .            # 幂等：整目录替换，模块被删掉也不留残骸
shellkit vendor . --check    # 只比对，不写盘
```

`--check` 是**逐字节 diff**（不是比版本号），任何漂移都会报出来并返回 `5`。
把它放进 CI，就再也不会出现"仓库里是旧版、本机是新版"：

`@yaml
      - name: vendored shellkit is in sync
        run: shellkit vendor . --check
```

（CI 里没有 `shellkit` 命令时，用 `diff -r` 直接比等价内容也行。）

同步前还会做一次**同名体检**：库这一版新加的公开函数，会不会撞上工程里**自己写的**那个？
撞上了，两份定义的语义往往不同，谁生效取决于「谁后被 source」——
加载顺序一变，工程的行为就静默变了（菜单空、模块扫不到，而退出码还是 0）。

这种「新引入的撞名」会**拦住同步**：退出码 `5`，副本一个字节都不动，并点名报出
工程侧在哪个文件哪一行、库侧在哪个文件哪一行。改个名再同步即可；
确实确认过「工程那份就是要赢」，可以加 `--allow-shadow` 放行（照旧同步，只打警告）。
本来就撞的（工程早就在这么写）只提示、不拦。

### 0.4.x → 0.5.0：会改变结果的行为变化

0.5.0 修了 19 个缺陷。其中七处会让既有代码算出不一样的结果，升级后**先跑一遍你自己的测试**，
下面逐条给判据：

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `conf_get` 区分空值与缺失 | 键存在但值为空时回落到默认值 | 只有键不存在才回落默认值 | 以前靠「空值→默认值」兜底的代码，现在拿到空串 |
| `validate_ip` | 接受 `010.1.1.1`、`1.2.3.256` | 只接受 0-255 且无前导零 | 带前导零的历史配置会被判非法 |
| `die` / `fail` 校验退出码 | `die abc` 以 255 退出 | 非法码按用法错 `2` 退出 | CI 里断言过 255 的地方要改 |
| `trap_install` 接管 INT/TERM/HUP | 只保留 EXIT | 三个信号也接管：先清理栈、再跑你的 handler、最后 `exit 128+sig` | 自己另装信号 handler 的，改走 `trap_push` 或接受这个顺序 |
| `cli_opt` 查重 | 重名静默只命中最后一个 | 报 `duplicate option` 并返回 2 | 原来靠「后注册覆盖前一个」的用法会当场失败 |
| `cli_opts` 布尔选项带值 | `--verbose=1` 静默写进变量 | 报 `option does not take a value` 并返回 2 | 给开关传值的调用方要删掉 `=值` |
| `fs_backup` 校验保留份数 | 非数字时 bash 报错且静默不轮转 | 报 `invalid keep count` 并返回 2 | 传 `$KEEP` 前先确认是纯数字 |

不会改变结果的修复（可以直接升）：`fs_ensure_line` / `fs_ensure_block` 对含反斜杠的文本不再
重复追加；`net_wait_port` 不再关调用方的 fd 3、也不再永久改掉 stderr；`_tn` 的复数分支真的
走 gettext 了；`shellkit list` 列全 9 个子命令；`docs --check` 缺 `tools/comment_coverage.awk` 时
不再静默变绿；`install-self` 补装 `tools/`、`docs/`、`AGENTS.md`。`cli_run` 里那段「补印
`SK_ERRMSG`」的死代码删掉了 —— `log_error` 本来就打印过，这份永远不触发，`SK_ERRMSG` 仍然
保留为「最后一条错误」。

新增门禁：`make messages-check`（pot 与源码一致性，缺 `xgettext` 时跳过）已并入 `make check` 与 CI。

### 0.5.0 → 0.6.0：会改变结果的行为变化

0.6.0 修了 10 个缺陷。其中五处会让既有代码算出不一样的结果，升级后**先跑一遍你自己的测试**：

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `run` 的打印文本 | dry-run 与失败消息用 `$*` 拼接，引号丢失 | 逐参数引号化，带空格的参数会打印成 `'a b'` | 断言过 `[dry-run] touch /a b` 字面量的测试 |
| `fs_backup` 的文件名 | `FILE.bak.YYYYmmddHHMMSS` | `FILE.bak.YYYYmmddHHMMSS.$$[.N]` | 用正则从备份名里抠时间戳的要改；`*.bak.*` 与「按名升序 == 时间序」不变 |
| `lock_acquire` 对无 pid 的锁目录 | `SHELLKIT_LOCK_STALE` 默认 0 ⇒ **永不回收**，锁名永久不可用 | 默认 5 秒宽限，超过即回收 | 以前靠「永不回收」当互斥标记的用法会失效 |
| `retry` 的首次延迟 | 只夹紧后退后的值，首次按原值睡 | 首次也吃 `SHELLKIT_RETRY_MAX_DELAY` | 拿「初始延迟 >> 上限」当一次性等待的用法会变快 |
| 少传参数 | 零参的 `require_cmd` / `os_has_cmd` 返回 0；其余被 `set -u` 打死成 `1` | 一律返回用法错 `2` | `case "$rc" in 2)` 分流的地方；`require_cmd "$EMPTY"` 不再静默通过 |

只加不改的部分（不用改代码就能升）：`run` 新增 `--no-die`，让 `if run --no-die ...` 与
`run --no-die ... || ...` 真的成立（默认行为仍是「失败即 die」）；`install-self` 补装 `tests/`，
装好的副本 `new` 出来的工程 `make test` 不再 127；`shellkit new` 落盘失败时返回非 0 且不再打印
`[ OK ] project created`；pot 里不再有 `#:` 位置注释（行号注释每改一次代码就整片漂移），
因此也不再有本机绝对路径。

新增门禁：`make versions-check`（`VERSION` 与 pot 头、README、站点的版本引用是否一致）已并入
`make check`。新增命令：`make release VERSION=x.y.z` / `make release-dry VERSION=x.y.z`。


### 0.13.0 → 0.14.0：会改变结果的行为变化

这一版按第三方技术评审修了一批**可靠性与接口语义**问题。凡是行为变了的地方都列在下表里。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `svc_install_unit` 的 NAME | 任意字符串直接拼进 `/etc/systemd/system/` 后面 —— 带 `../` 能把 unit 文件写到那个目录之外（还是用 root 权限写） | 必须是单个合法文件名（字母数字与 `:_.@+-`）；带路径组件返回 2 并说明原因 | 用目录形态或奇怪字符当 unit 名的调用方 |
| `svc_install_unit` 在 root 下 | 仍然强制调 `sudo` —— 极简容器里常有 root 但没有 sudo 命令，明明有权限却失败 | root 直接写、不套 sudo | 无 sudo 的容器、root 用户 |
| `ver_cmp` / `ver_gt` / `ver_lt` / `ver_eq` 的非法输入 | 「当相等」：`ver_cmp` 返回 0、`ver_eq` 判真 ⇒ **没法比较与版本相等混为一谈** | 返回 2（用法错），不输出比较结果；判否仍是 1 —— 「不等」与「没法比较」可区分 | 依赖「非法当相等」的调用方（合法输入的行为一字未变） |
| `registry_deps` / `registry_topo` 遇到未注册的依赖 | 把缺失的依赖当**普通节点**混进排序结果 —— 照着结果执行的顺序是错的 | 报 `missing dependency` 并返回非 0 | 依赖图里有悬空引用的注册表 |
| 旧清单（v0.10 时代）里「旧模板校验通过」的文件 | 第一次升级**不更新文件**、却把清单升成新版格式，第二次升级才真正更新 | 第一次升级就更新到位 | 从 0.10.x 升上来、文件没被改过的工程 |
| 旧清单里「对照渲染不出来」的文件 | 基线照记旧指纹 ⇒ 第二次升级把它当「没动过」而**覆盖** | 与「对不上」同款处置：不动 + 基线清空，永远不覆盖 | 旧工程里模板渲染不出来的文件 |
| 同一个工程并发跑升级 / vendor | 两个进程互踩固定的暂存目录名（`.shellkit-new` / `.shellkit-old`） | 拿不到工程锁就拒绝（退出码 3，提示 another instance）；`upgrade --check` 只读不抢锁 | 有并发跑升级的脚本 / CI |
| 升级 / `install-self` 被杀在两次 rename 之间 | 下次运行把唯一完整的旧副本当残骸**删掉**，工程从此没有库 | 先把旧副本恢复回去，再继续安装；用户在副本里自加的文件不丢 | 断电、SIGKILL 后重跑 |
| 生成工程的 Makefile 用户可见文案（`make help` 说明行、找不到 shellkit / 生成不了补全 / 没有库副本等报错） | 一律硬编码中文 —— 英文用户拿到中文提示 | 按**生成 / 升级工程那一刻**的语言定下来：zh 译文与旧文案逐字一致（中文用户零变化），en 拿到英文；可用 `--set MSG_*=...` 逐条覆盖 | 用新版重新生成或升级工程后，Makefile 文案跟着那次命令的语言走 |

只加不改的部分：正常升级路径、单文件原子写的语义、`--check` 的输出口径都没变。
测试基建顺带修了一个假绿（stub 的 `--body` 里 `exit` 会杀掉整个测试脚本且退出码为 0），
这不影响库的使用者。

### 0.14.0 → 0.15.0：会改变结果的行为变化

这一版按第四轮技术评审收口了**崩溃一致性**与**质量门禁的有效性**。
凡是行为变了的地方都列在下表里。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 升级中途被 SIGKILL 之后重跑 | 文件已经换成新版、清单还记着旧指纹 ⇒ 下次升级把这些文件判成「用户改过」，**从此再也拿不到模板更新**（冻结） | 升级前先写升级日志（`.shellkit-upgrade-journal`），重跑时按磁盘实际指纹比对日志，命中就说明「这是上一轮换上去的」，基线推进到它，文件解冻 | 在升级中途被杀的工程（断电、SIGKILL、磁盘满） |
| 工程目录里的新文件 | —— | 升级进行中会有 `.shellkit-upgrade-journal`；升级成功（清单提交后）自动删除。升级被中断时它会留下 —— 那是恢复的依据，不是垃圾，可以手工删 | 升级被中断后重跑成功，文件自动消失 |
| `upgrade --check` 的输出 | —— | 命中恢复时会多一行 `recovered from an interrupted upgrade` | 断言升级输出行数的脚本 |
| 安装目录里的新文件 | —— | 装好的副本里多一份 `repair.sh`，`PREFIX/bin/` 下多一个 `shellkit-repair` 软链 | 卸载会按 MANIFEST 一并删掉；`install-self` 的 MANIFEST 里多一行（**0.26.0 起改为按所有权指纹删除，用户自己的文件默认保留** —— 见「0.25.0 → 0.26.0」一节） |

只加不改的部分：正常升级路径的判定与输出、单文件原子写的语义、`--check` 的口径都没变。
另外三条只动工具与门禁，不影响库的使用者：

- `tools/coverage.sh` 的白名单棘轮改成**双向**：未覆盖的函数必须在名单里，
  **已经覆盖的必须不在名单里**（否则将来测试被误删、覆盖消失，CI 照样绿）。
  新增 `--write-baseline`：按本次结果一键重写白名单。
- `tools/mutation.sh` 的报告与 stdout 多写明四层口径（枚举 / campaign 窗口 /
  计分 / 白名单跳过）。得分仍然只对计分位点负责 —— 100% 不等于「全都验过了」。
- `tests/run.sh` 支持在文件头写 `# TEST_TIMEOUT: 900` 单独放宽某个文件的时间上限
  （变异测试的 campaign 天然就慢），全局上限不变。

### 0.16.0 → 0.17.0：会改变结果的行为变化

这一版把「不误删用户数据」「不越界写入」「不静默覆盖」三条契约补到 skill
安装/卸载与 repair 上，发版流水线加了质量准入（#39-#45）。四处会让既有
操作算出**不一样但更安全**的结果：

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `skill uninstall` 的删除判据 | 按「文件名对得上」删：用户自加的文件被静默删除、用户改过的 `SKILL.md` 一并没了，退出码 0 | 只删「所有权清单（`.shellkit-skill-manifest`）里有、且内容指纹一致」的文件；清单缺失的旧安装退化到「与当前 skill 包逐字节一致才删」。有保留项时退出码仍为 0，但输出列出保留了什么 | 0.16.x 装过 skill 且在目录里加过东西的人：重装一次（`skill install`）就有清单了 |
| `skill install` 的覆盖判据 | 目标目录里已有同名文件一律覆盖，无任何提示 | 目标内容 == 模板原文（含上次安装的基线）才覆盖；用户改过的**默认跳过并告警**，`--force` 才覆盖。内容已是目标内容时不再重复写（幂等） | 手改过已装 skill 的人：更新会被跳过并告警，确认要覆盖就 `skill install --force` |
| `skill install` 的路径边界 | `references/` 预置一个软链，安装会把文件写到目标根之外（退出码 0） | 目标根之下每一级**已存在的目录**都必须是真目录 —— 是符号链接（无论指向根内还是根外）就拒绝安装，退出码 3 | 用软链共享 skills 目录的人：改用 `--dir` 指到真实目录，或用硬目录 |
| `repair.sh` 的完整性判据 | 只有 `lib/bootstrap.sh` 在就算「完整」—— 会把唯一的完整备份删掉，再报告「已恢复可用」 | 判据升级为「这份副本能不能真的跑起来」（bootstrap + `lib/modules.txt` + 清单点名的每个模块 + VERSION + 可执行 CLI）；恢复改成状态机：旧副本挪回去**验证通过**才清坏副本，两份都坏就明说要重装、什么都不删 | 主副本半份、旧副本完整时：现在会真的把好副本恢复回来 |
| `repair.sh` 对符号链接 | 会跟着链接判完整性 | 目标本身是符号链接一律判不完整（不跟随） | —— |
| 升级日志（write-ahead journal） | 损坏静默跳过；记录只增不减 | 损坏行逐条计数并告警；旧记录只留「指纹还与磁盘对得上」的（反复升级失败不再无限累积）；落盘后对文件与目录做一次 `sync` | 反复升级失败的工程：`.shellkit-upgrade-journal` 不再长尾巴；日志坏过会有 WARN |

只加不改的部分：`lib/core/fs.sh` 新增的路径校验与所有权清单函数都是私有内部能力
（`_sk_fs_*`），公开 API 一律未动；`vendor` / `install-self` 的目录换名收敛成同一个
内部实现，行为（含恢复提示文案）与 0.16.0 一字不差。`skill list` 新增「已被改动」
状态标注（有清单时指纹对不上才显示），既有输出格式不变。

### 0.15.0 → 0.16.0：会改变结果的行为变化

这一版做的是**让别人更容易用起来**：AI skill 装进客户端、一条命令试一遍、
Homebrew 分发、站点给 AI 直读的 llms.txt。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| AI skill 包 | 只有 `skills/shellkit/SKILL.md` 一个文件 | 整目录：`SKILL.md` 是入口，细节在 `references/`（完整 API / 场景手册 / Bash 3.2 写法 / CLI 速查） | 拷过或 vendor 过 `skills/` 的人：内容与目录结构都变了，重新拷一次 |
| `shellkit docs` 的产物 | 四个**文件**（REFERENCE / AGENTS / templates AGENTS / skill） | 多一种产物类型：**整目录**。skill 包整目录生成、整目录校验（`diff -r`），不再逐文件比对 | 自己改过 `skills/shellkit/` 里文件的人：`shellkit docs --check` 会报 out of date |
| Bash 3.2 指南的真相源 | `site/guide/bash32.md`（手写） | `docs/BASH32.md`；站点页与 skill 的 `references/bash32.md` 都是它的投影 | 直接改站点页的人：那次改动会被下次 `site_sync` 覆盖，要改 `docs/BASH32.md` |
| release 资产 | tarball、SHA256SUMS、install.sh、repair.sh | 多两个：`demo.sh`（一条命令试一遍）、`shellkit-skill-<版本>.tar.gz`（skill 包，解开即装） | 按固定资产列表取文件的脚本 |
| 站点 | —— | 多一份 `/llms.txt`（中英各一份），导航栏与每页页脚各挂一个入口 | —— |

只加不改的部分：库函数的行为、退出码、`new` / `vendor` / `upgrade` 的语义都没变；
已有的 `install.sh` 与 `repair.sh` 照旧。

新命令（纯加法，不影响既有路径）：

- `shellkit skill <list|install|uninstall|print>`：把 skill 装进 AI 客户端
  （只往已存在的客户端目录装；目标已是软链就跳过并报错，退出码 3）。
- `shellkit demo [DIR]`：生成一个工程、跑它自己的测试、打印导览。
  目标目录已存在时退出码 3（不搅乱用户已有的东西）。

### 0.12.1 → 0.13.0：会改变结果的行为变化

这一版修一批**静默失效/自毁**：模板变量的值里带了换行时，值会被悄悄丢掉一半，
而 `shellkit new` 照样退出 0、照样报「project created」。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 模板变量的值里有换行（`--set "DESC=第一行\n第二行"`、`scaffold_vars_set`） | 收下这个值，但变量表是「换行分隔」的 —— 值的后半截变成一行垃圾，渲染时整段被丢掉：生成的工程**少了内容却看不出来**，`new` 退出码 0 | 直接拒绝：退出码 2，并说明是值里有换行；`new` 失败，且**不留下半成品工程** | 用 `--set` 传多行描述、从别处粘来一段说明的人 |
| `shellkit new` 的交互提问（模板变量默认值为空时） | 提问循环挂在 heredoc 上，fd 0 被抢走：**真终端里也永远不提问**，变量静默留空、`{{KEY}}` 渲染成空串，`new` 退出码 0 | 提问真的发生（两阶段：先快照要问的键，再在没有重定向的循环里问）；非交互且没有默认值时，明确 warn 哪个变量保持为空 | 模板里声明 `GREETING=` 这类「生成时问一次」的变量、在终端里跑 `new` 的人 |
| `install-self --prefix <正在运行的那个 prefix>` | 逐棵树先删后拷，删掉的正是运行中的 `lib/`：`cp` 报 No such file or directory，安装当场半残且无回滚 | 整份副本先铺进 `<dest>.new` 再原子换名：自装成功且安装全程可用；失败时旧副本留在原位 | 用装好的副本「重装/修复」同一 prefix 的人 |
| `SHELLKIT_MODULES` 设在环境里时跑 CLI（如 `shellkit doctor`） | CLI 跟着只加载部分模块：`os_has_cmd` 全部 command not found，doctor 把它伪装成「缺 sha256sum/curl/xgettext」的假诊断 | CLI 恒定全量加载，该变量只影响「直接用库」的脚本；doctor 的诊断与不设时一字不差 | 直接用库（设了按需加载）又同一台机器上跑 CLI 的人 |

值里带换行本来就装不下：变量表是一行一个 `KEY=VALUE`，而模板里的 `{{KEY}}`
是一次 sed 替换 —— sed 的替换侧放不下一段真实换行（GNU sed 能、BSD sed 不能，
两边行为还不一样）。所以这里选择**明确报错**，而不是悄悄丢一半。

### 0.12.0 → 0.12.1：不改变结果的改进
这一版只做了一件事：**把热路径上的 fork 砍掉**。
函数的行为、输出、退出码一个都没变 —— 生成出来的工程逐字节相同。

| 改进 | 以前 | 现在 | 你会看到 |
|---|---|---|---|
| `shellkit new` | 渲染每个模板文件都要对每个变量做一次命令替换（6 个变量 × 8 个文件 = 48 次），还要为每个文件建一个 sed 脚本临时文件（`mktemp` + `rm` 各一次） | 替换规则直接交给 `sed -e`，转义改成出参形式（零 fork） | 本机实测 6~8 秒 → **约 1 秒**（绝对值随机器而变） |
| `shellkit upgrade --check` | 每个文件要算两次摘要，每次 `sha256sum \| awk` 两次 fork | 算摘要改成一次命令替换、不接管道 | 本机实测 0.76 秒 → **0.47 秒** |

除此之外没有别的变化：没有新增公开函数，没有新增命令，
`docs/REFERENCE.md` 不变，退出码与输出文本都不变。

### 0.11.0 → 0.12.0：会改变结果的行为变化

> 0.11.1 是维护版（只改了 `trap_install` 的临时文件清理），升级行为与 0.11.0 一样 ——
> 这一节对 0.11.0 与 0.11.1 的用户同样成立。

这一版修的是**升级会把文件写到工程之外**、以及**写盘失败时直接崩掉**这两类问题。
凡是行为变了的地方都列在下表里。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `shellkit upgrade` 读清单里的工程名 | 不校验，直接拼进 `bin/<name>` 这样的相对路径 | 名字不合法（带 `../`、带路径分隔符）就报错退出（码 5），**一个文件都不写** | 清单是别人给的、或手工改过 `.shellkit-manifest` 的工程 |
| `shellkit upgrade` 写目标文件时 | `cp -f` 跟随目标的符号链接 ⇒ 内容被写到工程之外，退出码还是 0 | 目标是符号链接就**跳过并提示**（`--force` 也不写穿），工程外的文件不动 | 工程里 `README.md` 是指向别处的软链 |
| `shellkit upgrade` 写盘失败时 | bash 崩在 `unbound variable`：退出码 1 但 stderr 看不懂，清单不落盘，临时目录留在 `$TMPDIR` | 报出是哪个文件写失败，退出码 1，**清单照落盘**（与磁盘实际状态一致），临时目录清干净 | 磁盘满、权限不足、目录只读 |
| `shellkit upgrade` / `shellkit vendor` 里的 vendor 目录 | `vendor/` 是指向工程外的软链时，`rm -rf` 与拷贝都发生在工程之外 | 拒绝安装并报错退出 | `vendor/` 被软链到共享目录的工程 |
| `shellkit upgrade` 的临时目录清理 | 每条 return 路径各写一遍 `rm -rf`，漏一条就泄漏一份工程副本 | 统一走一个清理函数，失败路径也清 | — |
| `shellkit upgrade` 写盘的方式 | `cp -f` 逐个覆盖：先 truncate 目标再写 —— 写到一半被打断（断电、磁盘满、进程被杀）留下的是**半截文件**（实测 0 字节到 5MB 不等），既不是旧内容也不是新内容 | 走新增的 `fs_atomic_copy`：同目录落临时文件再 `rename` —— 失败要么什么都没发生、要么整体换新；目标始终是**完整的旧内容或完整的新内容** | 磁盘满、断电、升级中途被 kill |
| `shellkit upgrade` 写盘失败的报错文案 | 更新路径：`failed to update the file`；补文件路径**一声不吭**（只有退出码 1） | 两条路径统一成 `failed to write the file: <文件>` | 有脚本在 grep 旧文案 |
| `shellkit upgrade` 撞上写不下去的目标时 | 边判边写：撞上问题时前面的文件已经改了 —— 工程停在**半升状态**，清单也对不上磁盘 | 先把所有目标判完、校验完（**一个文件都不动**）：目标是目录、父路径建不出来、目录不可写 ⇒ 报错退出（码 5），**一个文件都不改** | 工程里有目录占了模板文件的位置、目录权限不对 |
| `shellkit upgrade` 同步 `vendor/shellkit` 时 | 先 `rm -rf` 再 `cp -R`：中途失败留下**半份库** —— 工程的脚本当场就找不到 `vendor/shellkit/lib/bootstrap.sh` | 先铺到 `vendor/.shellkit-new` 再整体换上去：中途失败**旧副本完好无损**，工程照常能跑 | vendor 同步失败（磁盘满、权限不足、被中断） |
| `shellkit upgrade` 中途失败后的清单 | vendor 同步失败时清单不落盘 —— 已改的文件在下次升级里被判成「用户改过」，**永远冻结** | 清单按磁盘的实际状态落盘（vendor 同步失败也落盘） | 上一次升级失败过、想重试 |
| `run` 的日志脱敏 | 只认三种形态：`KEY=VALUE`、`--password VALUE`、`Authorization:` 头 | 扩到：头名以 key/token/secret/password 结尾（`X-Api-Key:`…）、`Cookie:` / `Set-Cookie:` / `Proxy-Authorization:`、短选项 `-u` / `-uVALUE` / `--user` / `--token` | 日志里有 `-u user:pass`、`-H 'X-Api-Key: …'` 这类写法 |
| `run` 声明「这个参数是敏感的」 | 没有这个接口 —— 启发式没认出来的就漏了 | 新增 `run --secret-arg N`（第 N 个参数必遮，命令名不算）、`run --redact-value V`（按值遮，令牌夹在参数中间也遮得到）、环境变量 `SHELLKIT_SECRET_ARGS="2,3"`（对所有 run 生效） | 令牌藏在参数中间、名字看不出敏感 |
| `run` 的参数解析 | 没有 `--` 分隔符（`run -- foo` 会把 `--` 当成命令去执行） | 支持 `--` 分隔符 | 命令本身以 `-` 开头 |

只加不改的部分（不用改代码就能升）：新增公开函数 `fs_atomic_copy SRC DST [MODE]`
（写文件不写坏：同目录临时文件 + rename，逐字节一致），没有新增命令；
`--check` 与 `--force` 的语义不变。

> 脱敏是**宁枉勿纵**的：认不准的形态会遮掉，代价是日志里少几个字。
> 但过度脱敏也是回归 —— 名字看不出敏感的东西照原样打印
> （`monkey=banana`、`--username=john`、`--count 3` 都不会被遮），
> 否则日志没了细节就没法排障。

> 升级被打断（SIGTERM / 断电）时，**每个文件要么是完整的旧内容、要么是完整的新内容**
>（不会再留半截文件），已经换新的保持新版、没换的保持旧版；
> 清单按磁盘的实际状态落盘，所以下次升级能接着走，不会把这些文件当成「用户改过」。
>
> 但**跨文件没有原子性**：多个文件不是一次换上去的，也不做回滚 ——
> 被打断时工程会停在「一部分新版、一部分旧版」的状态。
> 想要「要么全旧、要么全新」，目前只能先 `--check` 看清楚再跑。
>
> 这套机制的准确名字是**「预检查 + 单文件原子提交 + 可恢复的部分升级」**，
> 不是全局事务 —— 做回滚和故障处置方案时按「部分升级」来设计，
> 别按 ACID 式事务的预期去等「要么全成、要么全不发生」。

### 0.11.0 → 0.11.1：不改变结果的修复
这一版只有一个修复，但它摊在每一个脚本的启动开销上。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `trap_install` 读 trap 定义 | EXIT / INT / TERM / HUP 四个信号各读两遍，每读一遍新建 + 删除一个临时文件 ⇒ **8 次 `rm`** | 一次读完所有信号，临时文件只建一个、只删一次 ⇒ **1 次 `rm`** | `rm` 走回收站包装器、审计钩子或网络文件系统的机器上，光「装一次 trap」就要白等几秒到几十秒 |

行为不变：调用方自己装的 EXIT / INT / TERM / HUP handler 仍然被链式保留，子 shell 里的
「trap 残影」仍然不会被当成调用方的 handler，退出码与信号语义一字未动。

回归用例 `tests/test_trap.sh` 用替身数 `rm` 的调用次数：旧实现 8 次必红，新实现 1 次必绿。

### 0.10.0 → 0.11.0：会改变结果的行为变化

这一版修的是**升级会覆盖用户修改**这一类问题，顺手把「写回与读取不一致」「日志泄密」
两处一起收掉。凡是行为变了的地方都列在下表里。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `shellkit upgrade` 覆盖用户改过的文件 | 第一次升级跳过（提示「modified locally」），**第二次升级就会覆盖掉** —— 清单里记的是「文件当前内容」，不是「模板基线」 | 跳过的文件基线不动，**连续升多少次都保留用户的修改** | 改过 `README.md` / `AGENTS.md` / `bin/*` 等模板自有文件的工程 |
| 旧清单（0.10.x 及以前生成）的升级 | 直接按清单里的指纹判断 | 指纹可能已被旧版写成「用户改过的内容」，无法与旧模板核对的文件**一律保持原样**并给出提示；确认过再用 `--force` 覆盖 | 0.10.x 时代生成、并且升过级的工程 |
| `.shellkit-manifest` 的内容 | 无版本标记 | 多一行 `manifest_version=2`（基线可信的标记） | 直接读这个文件的脚本 |
| `conf_unset` / `conf_disable` / `conf_set` 对 dotenv 文件 | 只认 `KEY=` 开头的行：`export API_KEY=secret` **删不掉**，下次读取又拿回旧值 | 与读取端同一套规则：`export` 前缀、引号、格式语义都认 | 用 `--format dotenv` 的工程 |
| `run` / `run_concurrent` 失败时的日志 | 完整打印命令行 —— 口令与令牌会进日志文件 | 敏感参数脱敏成 `***`（`KEY=VALUE`、`--password VALUE`、`Authorization:` 三种形态）；普通参数照原样打印 | 任何会把命令行写进日志的脚本 |
| `run_concurrent` 里被信号杀死的实例 | 没留下退出状态 ⇒ **当成成功**（成功数虚高） | 判定为失败，并说明是哪个实例没有状态 | 实例被 OOM killer 或超时信号杀掉的场景 |

新增的能力（都是加法，既有行为不变）：

- `parallel_map N [--timeout SEC] -- CMD...` —— 条目从标准输入读（一行一个），每个实例
  跑一条**不同的**目标（条目作为最后一个参数）。与 `run_concurrent` 明确分工：后者跑的是
  同一条命令 N 份。stdout 一行一条结果 `<条目>\t<退出码>`，stderr 是各实例的输出。
- 日志脱敏可以用 `SHELLKIT_REDACT=0` 关掉 —— 调试时用；关掉的这一刻起，口令就会进日志。
- 新增 `tests/bats/` —— bats-core 用例，每个 `@test` 一个独立进程；
  `make bats-check` 跑它（bats 是外部依赖，不进 `make check`；CI 里有专门的 job）。
- CI 的门禁统一走 `make check`（本地与 CI 同一组检查），工具版本全部钉死；
  兼容矩阵扩到 Debian 12 与 Rocky Linux 9（容器里跑同一组门禁）。

### 0.9.0 → 0.10.0：会改变结果的行为变化

这一版修的是**一类静默失效的缺陷**。Bash 的 `printf -v` 写的是「最近一层声明了该名字的
作用域」：出参名一旦和出参链路上某个局部变量同名，内容就写回库自己那层 —— 你的变量
还是旧值，**不报错、不崩**。其中一处已经害得交互式问答**永远拿不到用户输入**。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 交互式 `ask` / `ask_yn` / `ask_choice` / `confirm` | 在真终端里也永远回退默认值，用户输入被丢弃 | 正常拿到用户输入 | 用交互问答的脚本：以前问一百遍拿到的都是默认值 |
| 出参名撞上内部保留名 | 静默失效：结果写丢，函数却返回 0 | 返回 2（用法错），并说明撞了哪个名字 | 只有用了保留名单里那些名字的调用方会变 —— 那些名字以前就是不工作的 |
| 模板里 `cli_opt __target` | `--target` 的值写进库内部变量，调用方永远读到空 | 正常写进调用方的变量 | 生成的工程里用了 `--target` 选项的脚本 |

保留名单是**精确**的：只有真正会撞车的名字在里面，不是「`__` 前缀一律拒绝」。
用别的名字（哪怕带 `__` 前缀）照常能用 —— `ask __my_answer` 不受影响。
名单由 `tools/check_local_names.sh` 守着：库内部新增局部变量却忘了进名单，门禁就红。

新增的能力（都是加法，既有行为不变）：

- `shellkit man` —— 生成 man page：第 1 节是命令总览，第 3 节每个模块一页（函数签名、
  返回码、交叉引用）。数据来自 CLI 注册表与函数注释，**不另维护一份清单** —— 加一个命令、
  改一句函数说明，man 页自动跟着变。`shellkit man --out DIR` 把 `shellkit.1` 与每个模块的
  `shellkit-<模块>.3` 写进目录（vendor 副本里也能生成：副本自带库与清单）。
- `man` 模块 —— `man_page` / `man_module_page` / `man_write_all` / `man_modules` /
  `man_count_functions`，库函数层面也能用。
- `shellkit list` 增一段**能力概览**（模块数、公开函数数、命令数）——数字全部现算，
  不写死。
- 新门禁 `tools/check_module_count.sh` —— 文档里手抄的「N 个模块」必须与 `lib/modules.txt`
  一致（模块数在六个地方手抄，加一个模块必然漂移）。
- 新门禁 `tools/check_local_names.sh` —— 库内部局部变量一律 `__` 前缀；出参链路上的局部
  变量必须进保留名单；公开出参入口必须挡住保留名。
- 新门禁 `tools/check_pipe_safety.sh` —— 管道里不能有会提前退出的消费者（`grep -q` / `head`）。
  它们会把管道上游 SIGPIPE 打死（141），而调用方常开着 `set -o pipefail`：整条管道于是
  按 141 判失败，「查到了」变成「没查到」。库内部已经全部改掉，门禁盯着不再犯。


### 0.8.1 → 0.9.0：会改变结果的行为变化

0.9.0 补的是「生态缺口」：模块按需加载、`shellkit doctor` 自检、vendor 副本自带 CLI。
**库函数的行为一个字没改**（返回码、产出文件名、输出文本都没动），但命令行与工具链有四处
会改变结果，升级后先跑一遍你自己的测试：

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `shellkit vendor` 的产物 | 只有 `lib/` + `locale/` + `VERSION` | 额外带 `templates/`、`tests/`（test_helper.sh 与 run.sh）与 **CLI 本身** | 断言 vendor 目录内容清单的脚本要改；vendor 目录从约 120KB 变成约 400KB |
| `shellkit vendor --check` | 只比 lib / locale / VERSION | 多比 templates / tests / CLI | **老工程第一次跑会返回 5**（副本里还没有 CLI）：先跑一次 `shellkit vendor .` 再把它放进 CI |
| `tests/run.sh --filter` | 匹配不到文件时退出 0（报「All 0 test files passed.」） | 退出 2，并把可用的测试文件列出来 | 靠「filter 没匹配到就算全过」判断的 CI 会红 —— 那本来是假绿 |
| `shellkit docs`（在 vendor 副本里跑） | 跑到一半报「No such file」 | 明确报前置条件错（退出码 3） | 副本里本来就没有文档源（有意为之：副本的职责是「库跟着走 + 工程能自己升级」） |
| `lib/modules.txt` 的格式 | 一行一个模块名 | 两列：**模块名 + 它依赖的模块**（空格分隔，可不写） | 自己往清单里加过模块的脚本或补丁要改；顺序与依赖从此只有这一处真相源 |
| `lib/modules.txt` 读不到 | 静默加载零个模块 | 打印 `cannot read module list` 并返回 1 | 以前「清单读不到 ⇒ 一个模块都不加载」的用法会改成报错 —— 那本来是坏的 |

新增的能力（都是加法，既有行为不变）：

- `SHELLKIT_MODULES="log fs"` —— 只加载需要的模块，依赖会自动带上；不设这个变量时仍是全量加载。
- `shellkit doctor` —— 三类检查：运行环境、库完整性（模块文件齐不齐）、vendor 漂移（逐字节比对）。
- **vendor 副本自带 CLI** —— 工程被拷到一台没装 shellkit 的机器上时，
  `./vendor/shellkit/shellkit upgrade .` 照样能离线升级。

### 0.7.0 → 0.8.0：会改变结果的行为变化

**先说最重要的一条：许可证从 GPL-3.0-or-later 换成了 MIT。**

这一条影响的是**你能不能把 shellkit 放进闭源工程**。GPL-3.0 的传染性会要求你的整个下游产品
也以 GPL-3.0 开源；MIT 没有这个约束。vendor 进来的库不再传染。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 许可证 | GPL-3.0-or-later | MIT（见 `LICENSE`），原上游署名保留在 `NOTICE` | 闭源工程 vendor `shellkit` 时不再被传染；已经按 GPL-3.0 发行的下游**不需要**改（MIT 兼容 GPL-3.0，许可可以并存） |
| `tools/coverage.awk` | 名字叫 coverage，实际查的是注释覆盖率 | 改名 `tools/comment_coverage.awk` | 自己写过引用这个文件名的脚本要改；它从来不是代码覆盖率工具 |
| 模块清单 | `lib/bootstrap.sh` 与 `tools/shdoc.sh` 各有一份，漏一处就红 | 唯一真相源 `lib/modules.txt`，两处都从它读 | 打过 `lib/bootstrap.sh` 补丁的脚本要改；新增 `make module-order-check` 门禁自动查依赖顺序 |
| `_t` 传参 | gettext 直接收 msgid | msgid 以 `-` 开头时自动补 `--` | 只有形如 `--set expects KEY=VALUE` 的提示受影响；其余 msgid 行为不变 |
| `log_debug` 出声条件 | 只有 `SHELLKIT_DEBUG=1` | `SHELLKIT_DEBUG=1` **或** `SHELLKIT_LOG_LEVEL=debug` | 之前设了 `SHELLKIT_LOG_LEVEL=debug` 却没有效果的人现在会看到 debug 输出（这本来就是那个变量的意图） |
| `shellkit list` | 列 9 个子命令 | 列 11 个（多 `upgrade` 与 `completion`） | 拿 `list` 输出做断言的脚本会看到多两行 |
| `shellkit new` | 只有 `--name` / `--cmd` | 多 `--template` / `--set` / `--yes` | 旧调用完全不受影响 |
| `shellkit upgrade` | 不存在 | 新增：把生成的工程升级到当前模板 | 新命令，不影响旧代码 |
| `shellkit completion` | 不存在 | 新增：输出 bash / zsh 补全脚本 | 新命令，不影响旧代码 |

新增的库能力（都是加法，既有函数的行为一个字没改）：

- `net_request` / `net_json` / `net_escape_json` —— HTTP 客户端。`net_request` 把状态码、响应体、
  响应头分开给出；`net_json` 用 jq（没有就 python3）解析，不自己手写 JSON 解析器。
- `run_concurrent N [--timeout SEC] -- CMD...` —— 同一条命令并发跑 N 份。stdout 给成功数，
  stderr 给逐实例标注的输出，返回第一个失败实例的退出码。
- `conf_load_dotenv` / `conf_source` / `conf_init --format env\|dotenv` —— dotenv 解析。
  `conf_load_dotenv` 只进配置层（不 export，避免盖掉调用方自己的环境变量）；要 export 用 `conf_source`。
- `SHELLKIT_LOG_LEVEL` / `SHELLKIT_LOG_FORMAT=json` / `SHELLKIT_LOG_FILE` —— 结构化日志。
  默认值保持今天的样子，既有脚本一行不用改。
- `scaffold_*` —— 脚手架的变量渲染、清单与钩子，被 `shellkit new` 与 `shellkit upgrade` 共用。

### 0.6.0 → 0.7.0：会改变结果的行为变化

**没有会改变结果的行为变化。** 0.7.0 的库函数行为与 0.6.0 完全一致：返回码、产出文件名、
输出文本、退出码语义都没动。所以升级不需要改任何代码。

这次改的是**文档站**与**文档本身**：

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 站点 | 单页手写落地页 | VuePress 文档站，中英双语、带站内搜索、按模块分页 | 书签了 `https://yi-nology.github.io/shellkit/` 的人会看到新界面；URL 前缀不变，深链接不受影响 |
| API 参考 | 83 个公开函数里 37 个只有一行签名 | 每个函数都有中文摘要（做什么、失败返回什么） | 从 `docs/REFERENCE.md` 抄注释的人会看到更长的摘要行 |
| `cli_opts` 的签名注释 | 写的是 `cli_opts NAME ARGS...` | 改成 `cli_opts ARGS...`（实现本来就不接 NAME） | 按注释猜签名的人会发现注释以前是错的；**代码行为没变** |

站点里那四类同步页（Cookbook、迁移、发版、API 参考）由 `tools/site_sync.sh` 从 `docs/`
生成，**不要在 `site/` 里直接改** —— 下次构建会被覆盖。

新增门禁与命令：

- `bash tools/site_links.sh [dist]` —— 构建产物上的内部链接校验。主题自带的 links-check
  不会让坏链导致构建失败，所以另有一道这道门；退出码 5 表示有坏链。
- `make site` / `make site-serve` / `make site-deps` / `make site-sync` —— 构建与本地预览文档站。
  刻意**不进** `make check`：库的门禁不依赖 Node，没装 npm 的机器上也该能全绿。
- `make versions-check` 现在多管四处：两个首页与两个安装页的钉版本示例。

## 渐进迁移：5 步，每步都能单独上线

顺序按"收益 / 风险"排，**不要跳着一次全换**。

### 第 1 步：先杀 stdout 污染（收益最大、风险最低）

你项目里大概率有这种函数：

```bash
log_info()  { echo "[INFO] $*"; }        # ← 写到了 stdout
log_error() { echo "[ERROR] $*" >&2; }
```

只要 `log_info` 走 stdout，`v=$(your_fn)` 就会拿到 `[INFO] ...` 这种脏值，
而这类 bug 通常在几百行外的 `$(...)` 里才炸。

换成：

```bash
. "$PROJECT_ROOT/vendor/shellkit/lib/bootstrap.sh"
# 直接用 log_info / log_ok / log_warn / log_error / log_debug / log_section
```

**判据**：`out=$(你的命令 2>/dev/null)` 里不再出现 `[INFO]`/`[ERROR]`。
加一条测试固定住它：

```bash
out=$(bin/mytool deploy 2>/dev/null)
assert_not_contains "$out" "[INFO]" "日志不能污染 stdout"
```

### 第 2 步：替换配置读写

| 你手写的 | 换成 | 你免费得到的 |
|---|---|---|
| `get_config KEY` | `conf_get KEY [DEFAULT]` | 只输出值；未初始化不报错 |
| 三处分别读 env/文件 | `conf_get_any KEY DEFAULT` | 环境变量 > 配置 > 默认值，一处实现 |
| `set_config K V`（`>>` 追加） | `conf_set K V` | 原子写 + `600` + 值未变不写盘 |
| 手写 `grep` 判断有没有 | `conf_has KEY` | 返回码而不是 `echo 1/0` |
| 注释掉一行禁用 | `conf_disable KEY` | 保留原值，可逆 |

**注意**：`conf_set` 是**幂等**的（值没变就跳过写盘），所以可以放心每次启动调一遍。

### 第 3 步：替换交互

`read -p` / `read -t` 手搓的那套换成 `ask` / `ask_yn` / `ask_choice` / `confirm`，
它们自带三个你在别处一定会漏掉的行为：

- **非交互自动取默认值**（`-y` / `SHELLKIT_NONINTERACTIVE=1` / stdin 不是 tty），
  没默认值则返回 `3` 而不是静默返回空串；
- **真超时才回退默认值**，EOF 算错误（手写实现常把两者混同，于是 `</dev/null` 被当成"用户按了回车"）；
- **`ask_choice` 会校验默认值在选项集里**，写错当场 `2`。

### 第 4 步：接 CLI 框架

把 `case "$1" in` 那张表换成注册式：

```bash
cli_group "运维"
cli_cmd deploy "部署服务" "deploy [--force] <target>"

cmd_deploy() {
  local force=""
  cli_opt_init
  cli_opt force --force -f
  cli_opts "$@" || return $?
  local target="${SK_OPTS_LEFT[0]:-}"
  [ -n "$target" ] || { log_error "缺 target"; return "$SK_USAGE"; }
}

cli_run "$@"
```

**收益**：`--help` 自动生成、未知命令按前缀给候选、`log_error` 只报一次（打印即记录），
新增命令零改分发器——命令名甚至可以带短横，
`install-self` 会自动派发到 `cmd_install_self`。

**代价**：退出码语义要统一。如果你的旧脚本用 `exit 1` 表示"用法错"，
先在外层保持兼容，内层用 `2`（用法）/`3`（前置）/`4`（网络）/`5`（校验），
等调用方都改完再收口。

### 第 5 步：接测试

`tests/run.sh` + 断言库，然后**每迁一类函数就加一个 `test_*.sh`**：

```bash
assert_eq "${expected}" "${actual}"
assert_contains "${haystack}" "${needle}"
assert_exit_code 3 your_command --bad
assert_file_mode config 600
assert_stdout_empty your_command --quiet
```

## 迁移时容易踩的坑

1. **别同时改行为和改库**。一次只迁一类函数，每步跑一遍测试。混着改，
   出问题时分不清是库的锅还是你的锅。
2. **`set -euo pipefail` 只由你的入口开**。库不碰你的选项；但如果你原来的脚本
   依赖 `set -e` 下的隐式退出，换成 `|| return $?` 后语义会变，要显式处理。
3. **Bash 3.2 的边界只约束库，不约束你的业务代码**。库里不用关联数组/nameref/
   `${var^^}`，但你的脚本只要目标平台 bash ≥ 4，继续用没问题，混着用也不冲突。
4. **`source` 之后 `$0` 和 cwd 都没变**——这是刻意的（不少安装脚本一进来就 `cd`，
   把调用方的相对路径全带偏了）。所以路径请自己算，别指望库替你 cd。
5. **i18n 是可选的**。不接 gettext 就只有英文，不会有额外依赖；
   要中文就编 `locale/zh_CN` 的 `.mo`（`bash po/messages.sh`）。

## 一个真实的最小改造

改造前（典型手写版，三个隐患都占全了）：

```bash
#!/bin/bash
log() { echo "[$(date +%T)] $*"; }            # 隐患 1：stdout
get() { grep "^$1=" config | cut -d= -f2; }   # 隐患 2：值空就崩，且不校验键名
set() { echo "$1=$2" >> config; }             # 隐患 3：追加写，重复键越来越多

. ./lib/config.sh
log "deploying to $(get TARGET)"
set TARGET "$1"
```

改造后：

```bash
#!/usr/bin/env bash
set -euo pipefail

APP_ROOT="$(cd "$(dirname "$0")" && pwd)"
. "$APP_ROOT/vendor/shellkit/lib/bootstrap.sh"

conf_init "$APP_ROOT/config" || exit $?

log_section "deploying to $(conf_get_any TARGET localhost)"   # 日志走 stderr
conf_set TARGET "$1"                                          # 原子写、600、幂等
```

同样的功能，但 `$(...)` 干净了、配置写坏了不会半截、非法键名当场报错。

## 最小可用清单

想按最短路径吃满红利：

1. `shellkit vendor .` —— 库进项目（1 分钟）
2. 每个脚本顶部加 2 行 `source`（10 分钟）
3. 把所有写 stdout 的日志函数改到 `log_*`（半天，收益最大）
4. `get_config/set_config` 换 `conf_get/conf_set`（半天）
5. 加 `tests/test_*.sh`，把第 3、4 步的行为固定住（持续）

### 0.17.0 → 0.18.0：会改变结果的行为变化

这一版有四处会改变结果的行为变化：

1. **注册表查询走内存快照**：把「每次 fork 一个 awk 读文件」改成「扫描时一次读进内存」，
   目的是修掉菜单类高频查询的卡顿（unix_script 实测 build_list 21.7s → 秒级）。
2. **错误带上下文**：错误消息在有操作上下文时多一段 `[context: …]`，
   CLI 的软链告警多带目标绝对路径与链接指向（issue #63）。
3. **skill 客户端可配置**：内置那 7 个降级为「默认已知集」，用户配置可扩展；
   `--client <新名字> --dir <目录>` 会把新客户端**记进配置文件**（issue #64）。
4. **已装副本的升级提示**：交互式终端里命令跑完，若查到新版本会多一行提示；
   非交互（CI / 管道）一个字都不出（issue #67）。

凡是行为变了的地方都列在下表里。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `registry_get` / `registry_visible` 读到的数据 | **每次查询重读清单文件** —— 登记之后外部改了文件，下一次查询立刻看到新值 | **扫描/登记那一刻的内存快照** —— 登记后修改清单文件，查询返回的仍是旧值，直到 `registry_scan` / `registry_add` 重新登记 | 在运行中热改清单文件、又不重新 scan 的调用方（正常用法：先 scan 再查询，一字未变） |
| 同一条目的重复登记 | 第一次的路径生效（文件不重读） | 同左；但 blob 快照同样以第一次为准 | 依赖「重复 add 会刷新内容」的调用方（原本也不会刷新路径） |
| `log_error` / `die` / `fail` 的消息 | 只有消息本身 | 有操作上下文时，末尾多一段 `[context: 操作 (参数=值) > …]`；**上下文栈为空时逐字不变** | 按整行匹配错误文本的脚本（键名像 password / token 的参数值会自动遮成 `***`） |
| CLI 的软链告警与拒绝安装的报错 | 只说相对路径，不说指向哪里 | 同一句话，后面补 `(path=绝对路径 symlink=链接指向)` | 按整行匹配告警文本的脚本 |
| `shellkit vendor` / `shellkit install-self` 遇到用户改过的自有文件 | 静默覆盖成新版的 | 保留并告警（`modified locally, left alone`），`--force` 才覆盖 | 改过副本里的库文件、指望升级时被冲掉的调用方 |
| `skill list` / `install` / `uninstall` 认识的客户端 | 只有内置 7 个；`--client 新名字` 报 `unknown AI client`（rc=2） | 内置 7 个 **+** 用户配置文件 `${XDG_CONFIG_HOME:-$HOME/.config}/shellkit/skill-clients`（一行 `名字 路径`）；`skill list` 还会列「发现的候选目录」——**只提示、不创建任何目录** | 依赖「未知客户端必定 rc=2」的脚本（记进配置后就是已知的）；拿 `skill list` 整段输出做断言的脚本（多了发现段） |
| 交互式终端里跑 `shellkit <命令>` | 命令结束后没有任何额外输出 | 已装副本且查到新版本时，stderr 多一行 `a newer version is available: X (run shellkit update)`；**非交互与 `SHELLKIT_NO_UPDATE_HINT=1` 一律不出**，联网结果缓存 7 天、查不到就静默 | 拿整段输出做断言的脚本（只有 tty 下才可能撞到） |

错误上下文本身是**纯内部能力**：不新增任何公开函数，栈由 CLI 在命令入口压栈，
命令结束时弹栈。返回码一律不变，消息文本在无上下文时逐字不变。
新增的内部原语（上下文栈、路径信息、脱敏判定）都不进 API 参考。

只加不改的部分：字段匹配语义（行首 `KEY=` 取第一处、值去首尾空白、字面 KEY）、
未声明返回空、返回码恒 0、`registry_visible` 的平台判定（逗号/空格分隔列表）、
依赖拓扑与环检测，全部逐字未变。查询路径不再 fork 外部命令
（旧实现每次 `registry_get` fork 一个 awk，实测 48ms/次）。


### 0.18.0 → 0.19.0：会改变结果的行为变化

这一版目前有一处会改变结果的行为变化：

1. **所有权清单带 schema 版本**：三类所有权清单（`.shellkit-skill-manifest` /
   `.shellkit-vendor-manifest` / `.shellkit-install-manifest`）写出时首行新增
   `manifest_version=1`（措辞与工程清单 `.shellkit-manifest` 的 `manifest_version=2`
   保持一致），读方先认版本再解析，认不出的版本明确拒读（issue #78）。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 读**新版写出**的所有权清单（旧 shellkit ≤0.18.0） | 每一行都当条目 | 首行的版本行被记成 1 条「损坏」并告警 —— **条目与删除决策完全不受影响** | 用旧副本操作 0.19.0 写出的清单时，会看到一次误导性的 damaged 告警（已知噪音，见 issue #78） |
| 读**未知版本**的所有权清单（新 shellkit） | 按行硬解析、猜着解释 | 告警 + **整份拒读**（数组留空），调用方走「没有清单」的退化判据 | 用更高版本写出的清单再用本版本操作时 |
| 清单里的 `manifest_version=...` 行 | 当成损坏条目（+1 条告警） | 识别为版本行并跳过 | 只有手工往清单里写过这一行才会遇到 |

工程清单 `.shellkit-manifest` **不在本次变化之列** —— 它早就有 `manifest_version=2`
与 v1→v2 迁移逻辑（`lib/core/scaffold.sh`），本次是把同一套约定搬到三类所有权清单上。

### 0.20.0 → 0.21.0：会改变结果的行为变化

这一版是第七轮评审的两批收口：P0 删除边界（#81）与八单批报（#81-#86、#88 落地，
#87 落地资产不可变部分）。以下操作会算出**不一样但更安全**的结果：

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 上游删掉一个文件时的删除判据（`vendor` / `install-self` 同路径） | 只要清单里有、路径字符串合法就 `rm` —— 用户改过的文件被当成「我们的旧文件」一并删掉（无告警，退出码 0） | 删除走统一安全接口 `_sk_fs_safe_remove_owned ROOT REL [EXPECTED_SHA256]`：内容与安装基线一致才删；**用户改过的保留、告警（`modified locally, left alone`）、基线不推进**；`--force` 才按清理语义删 | 副本里有自己改过的「上游已删文件」的人：文件还在，同步输出多一条告警 |
| 删除的路径边界（三个删除入口） | 只查字符串形态的 `../`；清单路径的**父目录被换成符号链接**时，`rm` 顺着链接删到根之外（评审轮实测复现） | 父路径逐级必须是真目录（指向根内的软链也拒绝，告警 `refusing to remove through a symlink`）；目标是软链 / 目录一律保留（`the target is a symlink, left alone` / `not a regular file, left alone`）；删不掉报明确错误 | 用软链把安装目录里某个子目录指到别处的人：卸载 / 同步会拒绝穿过它删除并告警，根外文件不受影响 |
| `uninstall-self` 的清单删除 | 内联 `case` 查 `../` 后裸 `rm -f` —— 父目录是软链时删掉的是**根外的文件**（残留软链照旧报 leftover，退出码 1） | 统一走安全接口：越界路径保留并告警；根外文件一个字节不少（leftover 告警与退出码 1 不变） | 卸载时把安装目录子目录换成了软链的人 |
| `skill uninstall` 的删除 | 自己算哈希再 `rm` —— 哈希对得上就删，父级软链不查 | 同一个安全接口，**路径校验排在哈希之前**；哈希口径本身不变 | —— |
| `install-self` 并发 | 同一 prefix 的两个安装共用 `.new/.old` 残骸名，互相删对方的阶段目录（竞态损坏） | 按 prefix 抢互斥锁（`pfx-` 命名空间），拿不到锁明确报错、退出码 3，不再并发硬闯 | 脚本里并发触发安装 / 更新的人：第二个实例失败而不是互相踩 |
| 换名恢复的完整性判据 | 只看 `lib/bootstrap.sh` 在不在 —— 半份副本被判「完整」而不恢复 | 与 repair 同一套五条判据（bootstrap + modules.txt + 清单点名模块 + VERSION + 可执行 CLI）：主副本完整不动；不完整且旧副本可启动则恢复；**两份都坏时什么都不删**、报错指路重装 | 升级中断后副本缺了 bootstrap 以外文件的人：现在会真的恢复好副本 |
| `update --force` | `--force` 只跳过「同版本提前返回」，真正安装时仍按默认保留本地修改 | `--force` 端到端透传给新副本的 `install-self --force` —— 强制语义覆盖安装段 | 对被本地改过的安装执行 `update --force` 的人：本地改动会被覆盖（这正是 force 的含义） |
| skill 安装的提交方式 | 逐文件原子写，中途失败留下新旧混装的半份 skill | 整组事务：阶段目录（带 pid，互不踩踏）+ 提交前逐条校验 + 两次 rename 整体换上；中断由下次安装恢复 | 装 skill 时被杀 / 磁盘满的人：不再有半份副本 |
| release 门禁对「检查未注册」的判定 | `total_count == 0`（MISSING）当场记 `[FAIL]` —— push 后立刻跑门禁会撞 check-run 注册竞态假红 | 三态：已完成按 conclusion 判；进行中 / 未注册在超时窗口内轮询等待；超时仍缺席才判红并说明原因 | 很早跑 `tools/release_gate.sh` 的人：不再随机红，真缺检查仍会红 |
| 发布资产上传 | `gh release upload --clobber` —— 重跑流水线可静默覆盖同 tag 资产 | 不可变上传（`tools/release_assets.sh`）：不存在才传、同摘要跳过、异摘要拒绝并退出 1 指路人工处理 | 重跑 release 流水线的人：同版本资产不再被悄悄换掉 |

只加不改的部分：公开 API 与既有函数的返回码一律未动（`_sk_fs_safe_remove_owned`
是 CLI 内部私有实现，不进 lib、不进 API 基线）；原生矩阵容器（debian / rockylinux /
openeuler 的包安装冒烟，#88）只加 CI 不改行为；新增告警 msgid 均有 zh_CN / zh_Hant
译文；`docs/SECURITY.md` 路径边界补了删除规则与机器判据。

### 0.21.0 → 0.22.0：会改变结果的行为变化

这一版正式启用 Minisign 签名（供应链可信发布，路线图 v0.22.0）。
资产不可变上传已在上一批落地（#87），本批把信任锚真正立起来：

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| release 资产 | 无 `.minisig` —— SHA256SUMS 与 tarball 同通道下载，防不了整体替换 | 发布时用 secret 里的私钥对 SHA256SUMS、tarball、skill 包、install.sh 逐个签名，附 `.minisig` 与 `shellkit.minisign.pub` | 下载校验的人：多一类资产；验签步骤见 docs/TRUST.md |
| 发布流程的钉入校验 | 无 —— 文档里钉的公钥可以与实际签名钥漂移而无人发觉 | `tools/check_trust_pin.sh` 进 release 流水线：TRUST.md「当前公钥」与本次签名公钥不一致就中止发布，并指名两端 | 换了签名钥匙却忘了更新 TRUST.md 的人：发布会红 |
| 本地构建产物 | `dist/` 与 `*.minisig` 不在忽略清单里，可能被误提交 | `.gitignore` 忽略（私钥 `*.key` 原本就忽略） | 本地跑过打包 / 签名的人：`git status` 干净 |

只加不改的部分：`install.sh` 的可选验签机制、`tools/sign_release.sh` 的无钥跳过
语义（没配私钥照旧 0 退出、绝不伪造签名产物）、公钥三个核对渠道的口径都不变 ——
本批只是把「钥匙与钉入」从待办变成事实。首次带签名的资产随下一个 tag 发布。

### 0.22.0 → 0.23.0：会改变结果的行为变化

这一版是路线图 v0.23.0「性能与覆盖率」两段（#95 / #96）。会让既有调用算出
**不一样结果**的只有一处，其余是纯增量：

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `bench.sh --profile --check` / `--write-baseline` | 用法错（退出码 2）：「profile 不产出可比的耗时值」 | 解禁：profile 走独立的计数基线 `tools/bench_profile_baseline.txt`（默认带宽 ±10%，`--tolerance` 同时覆盖两种口径）；缺基线退出码 3 | 想比对热点计数的人：从「直接报错」变成「写基线 / 查基线」 |
| 分支覆盖白名单的生成口径 | 未进 CI，基线环境随缘 | `make coverage-branch` 进 CI 双跑；基线必须与执行门禁的环境同源（文件头部注明了换环境的重算方法） | 在非 CI 环境重生成基线的人：必须同环境重跑，否则双向棘轮一边红 |

只加不改的部分：计时基线 `bench_baseline.txt` 的口径与判定未动；`coverage.sh`
函数级模式与 #39-#42 守卫语义未动（仅 #39 哈希门的锚点跟随 #81 重构挪进共享
助手）；`tests/test_branch_gap_paths.sh` 30+ 场景是纯测试增量；CI 的 coverage
job 双跑与 bench job 的 profile check 都不改变本地 `make check` 的行为。

**分级的适用范围（issue #79）**：`@stability` 注解落地之后，本表将**只登记 Stable API
的行为变化** —— experimental 级的改动在提交信息与 `CHANGELOG.md` 里说明，不构成
兼容性承诺。当前 184 个公开函数中 **78 个已晋升 Stable**（名单与准入标准见
`docs/STABLE-CANDIDATES.md`），其余 106 个仍是 experimental（豁免名单
`tools/stability_exempt.txt` 只许变短）；Stable 的承诺变更由门禁兜底 —— 不写进本表
就重生成不了行为基线（判据见 `tests/test_api_stability.sh`）。


### 0.25.0 → 0.26.0：会改变结果的行为变化

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `uninstall-self` 的删除范围 | 删掉 `MANIFEST` 里列出的**每一个**文件。而 MANIFEST 由 `find . -type f` 生成 —— 用户自己放进安装目录的文件在重装时被保留、同时被记进清单，于是**卸载时被一并删除** | 按带指纹的所有权清单（`.shellkit-install-manifest`）逐条比对，只删「我们装的、内容还是原样」的：用户新增的文件不在清单里、用户改过的文件指纹对不上 ⇒ 都保留并告警。整体清理用新开关 `--purge` | 装了 shellkit 又在安装目录里放过自己文件的人：以前卸载会连它们一起删，现在会保留并打印 `kept files that are not ours: N` |
| `MANIFEST` 的内容 | 目录里有什么就记什么 | 只记「我们装的」（以所有权指纹清单为准） | 读 `MANIFEST` 做资产清点的人：条目变少了，而且不会再有用户文件 |
| `uninstall-self` 的退出码 | 留下残留即算失败（非 0） | **故意保留**用户文件不算失败（0），并说明保留了几份；只有真的删不掉才是非 0 | 用退出码判断卸载是否干净的脚本：请加 `--purge` 后仍按非 0 判失败 |
| `uninstall-self` 的并发 | 不拿 prefix 锁 | 与 `install-self` 用同一把 prefix 锁 | 并发跑安装与卸载的自动化：现在会串行而不是互相踩 |

```bash
# 想连自己放进去的文件一起清掉
shellkit uninstall-self --purge
```

> 老安装（只有 `MANIFEST`、没有 `.shellkit-install-manifest`）无法区分归属：0.27.0 起普通卸载
> 默认拒绝（退出码 3），不再按旧语义全删。先 `install-self --force` 采纳指纹（会覆盖本地修改）
> 再卸载；确需旧语义时显式用 `uninstall-self --legacy`。

### 0.26.0 → 0.26.1：会改变结果的行为变化

库本身（`lib/core/*.sh`）零变化；变的是发布工具链与 CI job 的前提。**调用方不用改任何代码。**

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 每个签名 job 的运行时依赖 | 以为 runner 自带 `minisign`：`packages` job 直接调 `sign_release.sh` → `exit 3`，又被 `continue-on-error` 吞掉，那一版静默缺 deb/rpm | 凡是调用 `sign_release.sh` 的 job，**必须在同一 job 内先装** `minisign`；`tests/test_release_signing_tool.sh` 做结构判据（扫 workflow 文件） | 新增或改动签名 job 的人：漏装工具会让 CI 红（这是要的） |
| `packages` job 的结论可信度 | 「run 是绿的」不等于「包发了」——可选 job 红了会被 `continue-on-error` 吞 | 0.26.x 时结论仍不挡发布（刻意），发版后必须看 `gh release view` 的资产清单；**后续版本已改为公开前硬门禁（issue #127）**，缺包不再能发布 | 发版的人：验收多一步 |

### 0.26.1 → 下一版（未发布）：`--file` 点名补签不再要求清单整份齐全

`0.26.1` 的 tag **不含**这条修复（它在 `569df9a` 才进 main），所以那一版仍然没带 deb/rpm。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `tools/sign_release.sh --file` | 点名补签也会枚举整份 `SHA256SUMS`：`dist/` 里缺任一清单文件就 `[FAIL] SHA256SUMS lists a missing file: shellkit-skill-x.y.z.tar.gz` | 点名模式**跳过整份枚举**，只签点名的文件（也不再顺手重签 `SHA256SUMS` / `install.sh`） | 发布之后补签 deb/rpm / 镜像清单的流水线：从必红变为可用 |

### 0.27.0 → 1.0.0-rc.1：会改变结果的行为变化

这一版加的是**预发布版本语义**（发 RC 用），库本身的其余行为不变。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `ver_cmp` 接受预发布版本 | `1.0.0-rc.1` 被判非法（返回 `2`），`ver_gt` / `ver_lt` / `ver_eq` 跟着没法比较 | 接受 semver 预发布后缀：同核心时**正式版 > 预发布**，`rc.2 > rc.1`，标识符按 semver 比较（数字段按数值、数字段 < 字母段） | 之前靠「返回 2」来判断「不是版本号」的调用方：RC 现在是合法版本；`1.0.0-` / `1.0.0-rc..1` 这类空后缀仍然返回 2 |

发布侧同步改了三处：`tools/release.sh` 接受 `x.y.z-pre` 且按新规则排序；`tools/check_versions.sh` 的版本引用与替换规则接受后缀；`release.yml` 对带 `-` 的 tag 走 `--prerelease`、**不**占用 `releases/latest`。

### 1.1.0 → 1.2.0：会改变结果的行为变化

库副本（工程自带的 shellkit 副本）的落点从硬编码的 `vendor/shellkit` 改成**可配置**：

    环境变量 SHELLKIT_VENDOR_DIR  >  工程配置文件 .shellkit-vendor-dir  >  默认 vendor/shellkit

起因是 Go 模块仓的仓根**不能**放 `vendor/` 目录 —— Go ≥1.14 看到模块根下的 `vendor/` 就切
vendor 模式，缺 `vendor/modules.txt` 直接报 `inconsistent vendoring`。这类仓以前只能把副本
放在 `third_party/shellkit`，而 doctor 说「没有副本」、upgrade 反而在仓根造出一个新的
`vendor/`，把 Go 仓悄悄弄坏（退出码还是 0，日志里看不出来）。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `shellkit vendor .` 遇到「副本在别处、且没配置落点」 | 静默在默认落点新建一份：仓根多出一个 `vendor/`，Go 仓直接坏掉，而退出码还是 **0** | 明确拒绝，退出码 **3**，并打印副本的实际位置与 `SHELLKIT_VENDOR_DIR=...` 的指法 | 用 `vendor/` 放副本、又在别处留了一份的工程；以及 Go 模块仓 |
| `shellkit upgrade .` 遇到同样的情况 | 同上（静默新建 `vendor/`） | 同样拒绝，**不新建**（退出码非 0），并说明副本在哪儿 | 同上 |
| `shellkit doctor` 的 vendor 那一行 | 固定查 `vendor/shellkit`；副本在 `third_party/shellkit` 时报「没有副本」 | 查**解析出来的**落点；副本在别处时给出可操作提示（实际位置 + `SHELLKIT_VENDOR_DIR=...`）；落点配置非法时该行判 `FAIL`（JSON 里 `vendor.state` 为 `invalid`） | 副本不在默认落点的工程 |
| `shellkit new` 生成的工程 | 副本固定落在 `vendor/shellkit`，模板里写死这个路径 | 落点跟着配置走；非默认落点时工程里多一份 `.shellkit-vendor-dir`（工程自描述：doctor / upgrade / repair.sh 都读它），生成的 Makefile 与入口脚本指向实际落点 | 用 `SHELLKIT_VENDOR_DIR=... shellkit new ...` 生成的工程 |
| `repair.sh --project DIR` | 只认 `vendor/shellkit` 这个形状，别的位置的残骸不收拾 | 按同一套规则解析落点；配置非法时**什么都不删**并明确报错（退出码 1） | 副本在 `third_party/shellkit` 的工程 |
| `archive_list` / `archive_extract` 遇到「列不出成员」的归档（包被截断、损坏） | 1.1.0 里没有这两个函数 | 返回 **5**（校验类：这个包坏了，重试同一个包不会成功）；缺 tar/unzip、文件不存在、格式认不出仍是 **3** | 按退出码分支的解包脚本：只认 3 的分支要同时认 5，否则「包坏了」会被当成「环境没配好」 |

默认落点没变：不写 `.shellkit-vendor-dir`、不设环境变量时，一切与 1.1.0 完全一样。

### 1.1.0 → 1.2.0：新增两个模块（只加不改）

这一版还多了两个模块（**只加不改**，既有函数的行为一个字没动）：

| 模块 | 干什么 | 关键函数 |
|---|---|---|
| `proc` | 进程组与看门狗：后台引导、整组停止、带退避的自愈 | `proc_start` `proc_stop` `proc_is_running` `proc_watchdog` |
| `git` | git 领域的正确姿势：默认分支、脏仓守卫、浅克隆取 tag、受控快进、worktree | `git_default_branch` `git_is_dirty` `git_tag` `git_fetch` `git_fast_forward` `git_reset_hard` `git_worktree_add` |

两族函数都标 `experimental`（不在 1.x 兼容承诺内）。命名上刻意**不叫** `svc_start`/`svc_stop`：
那两个名字已经被 systemd/launchd 的服务单元语义占用了，混用等于悄悄改掉既有调用方的行为。
「进程组级」的原语叫 `proc_*`，与「服务单元级」的 `svc_*` 是一层楼上的关系。

`git_tag` 的浅克隆处理是三层回退，第三层容易被忽略：
**tag 指向的是祖先提交**时（CI 里 `git clone --depth 1` 拉到的 tag 多半如此），
只补 tag 不够 —— 浅边界把祖先链截断了，`git describe` 仍认不出这个 tag 是不是
HEAD 的祖先，于是仍然失败。这一层用 `git fetch --deepen=N` 把边界推回去。

| 环境变量 | 作用 | 默认 |
|---|---|---|
| `SHELLKIT_GIT_NO_FETCH` | `git_tag` 在浅克隆里不联网（跳过补 tag 与补深度） | `0`（联网） |
| `SHELLKIT_GIT_DEEPEN` | `git_tag` 补深度时一次推多少个提交 | `50` |
| `SHELLKIT_PROC_DIR` | `proc_*` 的 pid 文件与日志落点 | `${TMPDIR:-/tmp}/shellkit-proc-<uid>`（权限 700） |

### 1.1.0 → 1.2.0：新增归档模块 + 演练不落盘（只加不改）

这一版再加一块能力：

| 模块 | 干什么 | 关键函数 |
|---|---|---|
| `archive` | 安全解包：路径穿越、软链逃逸、半截包三个坑一次挡住 | `archive_extract` `archive_list` |

两族函数都标 `experimental`（不在 1.x 兼容承诺内）。

`archive_extract` 解决的坑，在真实运维工程里是被手写了十几遍的那一段
（「下载一个 release 包解开」）：

| 坑 | 以前 | 现在 |
|---|---|---|
| 成员名带 `..` 或绝对路径 | 裸 `tar -xzf` 把它写到目标目录之外，而 **tar 退出码是 0** | **连解都不解**，退出码 5 |
| 归档里的软链指向外面 | 同样写到外面 | **连解都不解**，退出码 5 |
| 解到一半失败 | 目标目录留下**半份内容**，而调用方看到的是「目录存在了」 | 先解到临时目录，全通过才搬 ⇒ 目标目录一个字节都没变 |
| 管道半截（`curl \| tar`） | tar 收到残缺输入，可能解压出一半 | 顺序改成「先落盘 → 校验 → 再解」 |
| 校验和不匹配 | 已经解了一半才发现 | 一个字节都不解 |

格式按**魔数**判（不靠扩展名 —— 扩展名是归档作者写的，不是事实），
支持 tar / tar.gz / tar.bz2 / tar.xz / zip。

**另一个新增：`SHELLKIT_DRY_RUN_FILES=1`**（演练不落盘）。

`SHELLKIT_DRY_RUN=1` 只覆盖**跑命令**这一层（`run` / `svc`）—— 干跑就是不打这条命令。
文件与配置这一层以前完全没覆盖，于是「演练」一遍，配置照样被改掉了：

    $ SHELLKIT_DRY_RUN=1 bash -c '. lib/bootstrap.sh; conf_init /tmp/c; conf_set FOO bar'
    $ cat /tmp/c
    FOO=bar          # <= 演练完了，配置照样被改掉了

新开关打开时，`fs_*` 与 `conf_*` 的写原语只打印一行计划（走 stderr，stdout 仍然只给数据）、
**一个字节都不写**、返回 **0**（「跳过」不是错误，脚本的成功路径不该因此变红）。

| 环境变量 | 作用 | 默认 |
|---|---|---|
| `SHELLKIT_DRY_RUN_FILES` | `fs_*` / `conf_*` 的写原语只演练不落盘 | `0`（照常写） |

**为什么是独立开关而不是复用 `SHELLKIT_DRY_RUN`**：
后者是 1.0 之前的兼容承诺面（`run` / `svc` 吃它）。让同一个开关突然开始拦文件写 ⇒
既有脚本在 dry-run 下会**从「照做」变成「不做」** —— 那是改变既有结果，
而且更危险：「演练」悄悄变成「跳过」，人以为它做过了。
所以新能力 **opt-in**：默认行为一个字节都没变，既有脚本不用改任何代码。

两个开关互不干扰，也可以叠加：

    # 只定住文件
    SHELLKIT_DRY_RUN_FILES=1 ./deploy.sh

    # 命令也不跑 + 文件也不写
    SHELLKIT_DRY_RUN=1 SHELLKIT_DRY_RUN_FILES=1 ./deploy.sh

### 1.0.0 → 1.1.0：会改变结果的行为变化

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `shellkit skill install` 装旧版 skill 副本 | 清单机制（0.18.0）之前装的副本没有所有权基线 ⇒ 每个内容变过的文件都被报成「modified locally, left alone」（**用户其实一个字都没改过**），而且安装照样打「installed」、退出码 **0** —— 看着像装成了，实际一个文件没换（fail-open） | 措辞分成两类：用户改过的仍报 `modified locally`；**没有所有权基线**的报 `no ownership baseline, left alone (use --force to overwrite)`。装完核对 `VERSION`：没跟上就**退出码 5** 并点名「N 个文件」与逃逸口（`shellkit skill install --force`） | 0.18.0 之前装过 skill 的机器：以前 `skill install` 静默不生效，现在会红并告诉你怎么修。自动化里跑 `skill install` 的脚本：以前恒 0，现在旧副本会退 5 |
| `shellkit skill install` 的失败退出码 | 软链 / 包残缺 / 目录不可写等「装不成」与「装上了但版本没跟上」都压成同一个码 **3** | 「装不成」仍是 **3**；「装上了但版本没跟上」是 **5**（校验失败） | 按退出码分流「重试」与「人工处理」的脚本：现在能分开了 |

与 `shellkit vendor`（#137）同一套判据：**同步/安装后核对版本，没跟上就 fail-closed 并点名规模**。

### 0.26.2 → 0.27.0：会改变结果的行为变化

这一版除了发布门禁 `tools/release_gate.sh`，还收紧了安装/卸载链路的数据安全语义。
`lib/core/*.sh` 只多了 `@stability` 承诺标注（注释），库函数行为零变化；**调用方不用改任何代码**，
但会跑 `uninstall-self` 的自动化需要读一遍下面四条卸载相关的变化。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 必需检查被 runner 取消（`conclusion=cancelled`） | 直接判失败 —— 一次 macOS runner 的配额取消就得人工盯网页重跑 | 每个检查**自动重跑一次**（从 check-run 的 `details_url` 取 run id，请求 `gh run rerun --failed`）；重跑后仍被取消 ⇒ 按失败处理（fail-closed）。`--no-rerun` 可关掉 | 发版的人：runner 取消不再要手动重来。靠「取消即失败」来提醒自己的脚本，请改看 `[WAIT]` / `one re-run requested` |
| 门禁计数的结果文件 | 结论先写进 `${TMPDIR}/release-gate-results.$$` 再读回来计数（管道右侧是子 shell，计数器出不来） | 结论在同一个 shell 里数，不落盘、不跨进程 | 跑门禁时去盯 `/tmp/release-gate-results.*` 的脚本：那个文件没有了 |
| 门禁**写不出结果文件**时 | 计数全是 0 ⇒ 打出 `verdict: PASSED — all 0 required checks succeeded` 并**放行**（退出码 0）—— 查不了状态却放行 | 门禁照样数清每一条检查；任何一条没结论就 fail-closed（退出码 1） | `TMPDIR` 不可写的老环境：以前是静默放行，现在会红 |
| 必需检查清单为空（`SHELLKIT_GATE_CHECKS='|'`） | 0 条检查 ⇒「全部通过」，退出码 0 | 用法错，退出码 **2**，并点名 `the required-check list is empty` | 误设空清单的发版脚本：从「静默放行」变成「明确报错」 |
| 卸载保留用户修改后的重装/更新 | 所有权基线随卸载被删；重装认不出用户改过，静默覆盖 | 保留项的**旧基线**写回指纹清单（墓碑基线）；没有基线的同名文件默认保留并告警 `no ownership baseline`，只有 `--force` 覆盖 | 卸载后又重装/更新的人：编辑不会再消失 |
| 无指纹清单的旧安装卸载 | 只告警，然后按 `MANIFEST` 全删 | 默认 fail-closed（退出码 3，什么都不删）；显式 `--legacy` 才按旧语义全删 | 从 0.26 之前装的机器：先 `install-self --force` 采纳指纹（会覆盖本地修改），或 `--legacy` |
| 普通卸载后的 `--purge` | `MANIFEST` 已删 ⇒ 直接 `SK_PRECOND`，日志里的 `--purge` 提示做不到 | 允许没有 `MANIFEST` 的 `--purge`，但目标必须是 `PREFIX/share/shellkit` 且留有 shellkit 标记；绝不 `rm -rf` 任意目录 | 想清掉保留下来的用户文件的人：现在真能清 |
| 卸载失败后的重试 | 有删不掉的失败也删清单 ⇒ 下一次没得重试 | 只有 `__fail == 0` 才删/改写清单；失败项与基线留在原处 | 权限不足或父目录是软链导致的失败：修好现场后重跑即可 |

## 0.23.0 → 0.24.0：会改变结果的行为变化

这一版是 v1.0.0 阶段四的门禁收口段。一处会改变结果的修复：

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `conf_set` / `conf_unset` / `conf_disable` 写临时文件时失败（磁盘满、配额超限、`RLIMIT_FSIZE`） | 返回 **0**，并把写了一半（甚至 0 字节）的临时文件 `mv` 成正式配置 —— 配置文件被清空，调用方一无所知 | 返回 **1**，正式配置一个字节都不动，临时文件删掉，stderr 报一句 `failed to write the file` | 磁盘 / 配额出问题的那一刻：以前是「静默损坏」，现在是「明确失败且原值还在」 |
| `fs_backup` 备份文件的落盘 | `cp -p` 直接写最终名字：写到一半被打断就留下**半截备份**（实测 macOS 在 `RLIMIT_FSIZE` 下留 1024 字节），而轮转按名字计数 —— 那份半截文件还会顶掉一份完好的旧备份 | 同目录临时文件 + rename：失败要么没有这份备份、要么完整；轮转列表跳过 `*.tmp.*` 残骸 | 备份时磁盘满 / 被杀的人：不再有半截备份；返回码口径不变（失败仍是 1） |
| `net_request` / `net_json` **失败**时的 stderr | 只有一句 `HTTP request failed: GET <url>` | 多一行 `command failed: curl …` —— 其中的 `Authorization` / `Cookie` 一类请求头已脱敏成 `***`，随后仍是原来那句 | 拿 stderr 做精确比对的脚本；顺带确认令牌不会因为失败日志进日志文件 |

`@exitcode 1 写文件失败` 这三行承诺一直都在，只是实现从来没检查过写入状态 ——
这一版是把承诺兑现，不是改承诺（`tools/api_baseline.txt` 里的返回码集合没有变化）。
私有助手 `_sk_conf_render_line` / `_sk_conf_new_line` 的退出状态现在如实反映
写失败（以前恒为 0），全库只有 `conf_set` 一处调用它们。

回归判据：`tests/test_fault_matrix.sh` 的 `config` 行 —— 三个入口各一格，
在 `RLIMIT_FSIZE` 上限下必须同时满足「返回非 0 + 原文件指纹不变 + 不留临时文件残骸」；
`backup` 行同口径（非 0 + 源文件不变 + 不留 `.bak` 残骸），`tests/test_http.sh`
钉「失败日志里有脱敏后的命令行、且没有令牌原文」。

同版还删掉了一个私有函数 `_sk_copy_legal`（`shellkit` 里的 LICENSE/NOTICE 拷贝，
从来没有调用点）—— 私有符号不属于公开 API，`docs/REFERENCE.md` 不收录，删它不影响任何调用方。

### 1.4.0 → 1.5.0：会改变结果的行为变化

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `shellkit vendor <dir>` 同步前的同名体检 | 不体检：库新加的公开函数与工程里自己写的同名函数撞上时，两份定义谁生效取决于加载顺序 | **新引入**的撞名 ⇒ 退 `5` 且**副本一个字节都不动**，并点名报出两边定义的位置（工程的哪个文件哪一行、库的哪个文件哪一行） | 升级库副本、而工程里正好有同名函数时：以前是「升级完了行为悄悄变了」，现在是「升级被挡住，并告诉你撞了谁」 |
| `shellkit vendor <dir>` 新增 `--allow-shadow` | 无 | 显式放行同名撞名（照旧同步，只打警告） | 你确认过「工程那份就是要赢」的时候 |

回归判据：`tests/test_vendor_shadow.sh` 五个场景 —— 新引入的撞名必须退 5 且副本没被动、
本来就撞的只提示不拦、`--allow-shadow` 放行、没有撞名时不报噪声，
以及**变异自证**：把守卫改坏，同名撞名就不再被拦（说明拦住升级的确实是守卫本身，
这条判据不是一句空话）。

### 1.4.0 → 1.5.0：新增两个选区原语（只加不改）

既有函数的行为一个字没动；这一版只多了两个 `experimental` 的函数
（不在 1.x 兼容承诺内，见 `docs/COMPATIBILITY.md`）：

| 函数 | 干什么 | 关键点 |
|---|---|---|
| `str_parse_indices INPUT MAX` | 把「选区串」解析成编号列表：`1` / `1,3` / `2-5` / `1,3,5-8`（可混合、乱序、重复） | 输出**去重升序**（空格分隔）；区间逆序（5-2）、越界（大于 MAX）、非数字、空段一律返回 `1`；`MAX` 不是正整数返回 `2` |
| `ask_multi VAR PROMPT COUNT [DEFAULT] [TIMEOUT]` | 多选：调用方自己打印编号列表（1..COUNT），本函数负责收输入、解析、重试 | `VAR` 里写的是**编号**（如 `1 3 5`），不是候选项的内容 —— 按序号取内容是调用方的事；默认选区非法按用法错处理 |

为什么把它们收进库：真实工程（`~/unix_script`）里各有一份自己的实现
（`parse_multiselect`，95 行）—— 同一批坑（逆序区间、越界、空段）再踩一遍，
而这类**纯逻辑、UI 无关**的原语正是库该干的活。
两个函数都**零 fork**：选区通常只有几个，插入排序 O(k²) 足够。
交互层（`ask_multi`）不在 POSIX 子集里 —— 设备侧是无人值守的，交互用不上。

### 1.5.0 → 1.6.0：POSIX 子集与主库对齐 + 子 shell 里的 trap 语义（设备侧行为变化）

**一、POSIX 子集（设备侧）**：这一版把 POSIX 子集与主库的同名函数**逐字对齐**。
设备侧脚本照着主库写、或者在两边之间搬运代码，是这套子集本来的用法；
「同名不同义」会让同一份调用在设备侧**静默**跑出别的结果。

| 函数 | 1.5.0 的行为 | 1.6.0 的行为（= 主库口径） |
|---|---|---|
| `die` / `fail` | `die 消息 [码]` ⇒ `die 3 "boom"` 退 255 并报 `exit: boom: numeric argument required` | `die 码 消息...` ⇒ `die 3 "boom"` 退 3；退出码非法按用法错退 2 |
| `log_debug` / `log_info` / `log_warn` / `log_error` / `log_ok` / `log_section` | 只收**第一个**参数 ⇒ 多参数消息的后半截被丢掉；`log_ok` 标签是 `[OK]`；`log_section` 是 `== 标题 ==` | 收**全部**参数；`[ OK ]`；`==> 标题`；`log_error` 同时记下 `SK_ERRMSG` |
| `status_emit` | 人类模式用 `%s` 打印（`\n` 当字面量），缺参退 2 | 用 `%b`（解释转义），缺参退 0 |
| `trap_push` | 只登记**第一个参数** ⇒ `trap_push rm -rf /tmp/x` 登记的只剩 `rm` | 登记**整条命令**（含参数）；缺参数报错退 2 |
| `net_verify` | 期望值为空时不单独报错 ⇒ 「文件不存在 + 没配校验和」会被判成**校验通过** | 期望值为空单独报错退 5 |
| `conf_get_any` | 强制两个参数（主库允许省略默认值） | 默认值可省 |
| `conf_init` | 默默忽略 `--format` | 只支持 env 格式；`--format dotenv` **显式拒绝**退 2（默默当 env 解析会让取到的值悄悄不同） |

设备侧脚本里写过 `die "出错了" 3` 的，请改成 `die 3 "出错了"`；
用过 `trap_push rm -rf /somewhere` 的，升级后登记的才是完整命令（此前丢参数）。

**二、主库（子 shell 语义）**：`trap_install` 在**子 shell** 里不再链调用方的
EXIT handler。此前链了 ⇒ 子 shell 退出时替父进程执行父进程的清理
⇒ 父进程还在跑，它的临时目录已经被删了（后续写文件直接 "No such file or directory"）。
顶层 shell 里的链式行为**不变**（调用方的 EXIT trap 仍在清理栈之后执行）。
若你的脚本**故意**在子 shell 里设 EXIT trap 再调用会装 trap 的库函数，
请改为在子 shell 内部自己收尾。

**清理栈也按层隔离了**：清理栈是普通数组 ⇒ 子 shell 会继承父进程那份副本。
此前子 shell 退出时会把**父进程登记的清理动作**也跑一遍（例如父进程那条
`rm -rf "$work"`）⇒ 同样是替父进程收尾。现在每条清理动作都记「归属层级」，
子 shell 只执行**自己那一层**登记的；父进程那份仍由父进程在退出时执行。
⇒ 不变的一条：子 shell 里用 `lock_acquire` 拿到的锁，仍在**该子 shell 退出时释放**。
⇒ 变了的一条：**父进程**登记的清理动作不再被子 shell 提前执行
（若你的脚本指望「子 shell 退出时代父进程顺带清理」，请改成在父进程里显式收尾）。

判据：`tests/test_posix_parity.sh`（两侧逐字对拍，29 个用例）与
`tests/test_trap_subshell.sh`（子 shell 不得提前收尾）。

### 1.6.1 → 1.7.0：会改变结果的行为变化

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `shellkit update` 查不到最新版本时的退出码 | 一律 `5`（校验失败）—— 断网也被说成「这个版本号不可信」 | 与 `install.sh` / `demo.sh` 同一口径分类：**没拿到东西**（连不上 / 超时 / 4xx / 5xx）⇒ `4`（重试可能有用）；**拿到了回答但里面没有版本号** ⇒ `5`（重试无用）；没有 jq/python3 解析不了回答且兜底也不通 ⇒ `3` | 用退出码决定重试策略的脚本：`4` 该重试，`5` 该换地址或人工介入 |
| `shellkit update` 的可选验签 | 只有 sha256；`SHA256SUMS` 与包走**同一个下载通道**，签名在升级路径上等于没用 | 配了 `SHELLKIT_MINISIGN_PUBKEY[_FILE]` 就与 `install.sh` 同口径验 `SHA256SUMS.minisig` 与 tarball 签名：验不过或缺签名资产 ⇒ `5`；配了公钥但机器上没有 minisign ⇒ `3` | 高保障环境跑 `shellkit update`：以前配了公钥升级也不验，现在验；**没配公钥的默认路径一个字节不变** |
| `install.sh` / `demo.sh` 查最新版本那一问的超时 | 复用 `fetch` 的 `--max-time 900`（那是给下载 tarball 定的） | `fetch_release_api` 自己的 `--max-time 60`，与重定向那一问同口径 | 网络挂起时：以前主路径要卡 15 分钟才轮到 `/releases/latest` 兜底，现在 60 秒就转过去 |

回归判据：`tests/test_update_exitcode.sh`（4 与 5 必须分得开；变异自证：把透传改回写死的
`5` ⇒ 用例变红）、`tests/test_update_signature.sh`（没配公钥一次都不调 minisign、坏签名退 5、
缺 minisign 退 3；变异自证：把「配了公钥就验签」关掉 ⇒ 用例变红）、
`tests/test_install_latest_fallback.sh`（超时不许是 900 秒；变异自证：改回 900 ⇒ 变红）。

### 1.7.0 → 1.8.0：experimental 升 stable（承诺扩张，只加不改）

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 下列 28 个函数的承诺等级 | `experimental`（签名、返回码、产出物都可能在下个版本变） | `stable`（行为、返回码在兼容范围内保持不变；此后的变化须 major / 0.x 走 minor + 迁移表） | 依赖这些函数的脚本：升级时它们的行为变化会被门禁拦下并要求迁移说明 |

升为 stable 的 28 个（三条件实测通过：探针 ✓ / MIGRATING 有记录 ✓ / 探针断言 ⊆ 承诺返回码 ✓，2026-11-22 逐个程序化核对）：
`archive_extract`、`archive_list`、`ask_multi`、`git_default_branch`、
`git_fast_forward`、`git_fetch`、`git_is_dirty`、`git_reset_hard`、
`git_tag`、`git_worktree_add`、`log_debug`、`log_error`、`log_info`、
`log_ok`、`log_section`、`log_warn`、`man_count_functions`、
`man_module_page`、`man_modules`、`man_page`、`net_escape_json`、
`net_verify`、`proc_is_running`、`proc_start`、`proc_stop`、
`proc_watchdog`、`scaffold_vars_set`、`status_emit`。

判据：`api-baseline-check` / `api-freeze-check` / `compatibility-check` 三道既有门禁全绿（无需新门禁）。

### 1.13.0 → 1.14.0：会改变结果的行为变化

GitHub release 查询的退出码语义收口（issue #194），外加包管理器探测与 cli_opt 的兼容性扩展
（#192、#193）与日志文件日期模板（#195）。

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| `http_github_latest_tag` / `http_github_release_asset` 网络失败 | 传输失败与「没有 release」逐字节一样：空串 + 0 | 传输失败或非 200/404 响应返回 4（`SK_NET`）；404（没有 release / 仓库不存在）仍是空串 + 0 | 把「查不到」与「网络故障」当同一回事的调用方 —— 现在可以区分并给出正确的网络错误 |

只加不改的部分（可直接升）：`os_pkg_manager` / `os_pkg_manager_full` 认得 `pacman`/`brew`
且 debian 系机器先 `apt-get`（装了 yum/dnf 兼容层不再被抢判），两个函数共用同一份候选与
排序；`cli_opt __x --long 1` 与 `cli_opt __x --long "" 1` 等价（第三位置参数是 0/1 时按
TAKES_ARG 解析，0=显式布尔）；`SHELLKIT_LOG_FILE` 路径支持 `%Y%m%d` 等 strftime 风格日期
模板（写入时展开、缓存 60 秒，跨天自动换文件），不设模板的行为一字未变。

### 1.12.0 → 1.13.0：锁组对齐 + 清理栈管理 + 前置条件（设备侧有行为变化）

主库一个字没动；设备侧（POSIX 子集）能力清单 **79 → 85**。

**设备侧脚本要注意的两处行为变化**（POSIX 子集向主库对齐）：

| 函数 | 1.12.0 的 POSIX 行为 | 1.13.0 的 POSIX 行为（= 主库口径） |
| --- | --- | --- |
| `lock_acquire`（被别人占用） | 退 **1** | 退 **3**（`SK_PRECOND`），报锁目录路径 |
| `lock_release`（锁名含 `../` / `/`） | 不校验，可能拼出锁目录之外的路径 | **拒绝**，退 **2**，报 `invalid lock name` |

新增能力：

| 组 | 新增 | 干什么 |
|---|---|---|
| 锁 | `lock_held` | 锁着退 0 并输出持有者 pid；没锁退 1；锁名非法静默退 2 |
| 清理栈 | `trap_pop`、`trap_list`、`trap_cleanup` | 丢弃最近一条 / 按登记顺序列出（0 起始）/ 逆序幂等执行（单步失败告警不中断） |
| 前置条件 | `require_root`、`require_file` | 非 root 退 3 / 零参数退 2、文件缺失退 3 |

另修两处设备侧缺陷：`_sk_posix_trap_forget` 的 `sed '2,\$p'` 在 BSD sed 上报错（改为 `'2,$p'`）；
退出清理改走静默的 `_sk_posix_lock_cleanup`（不再对别人的锁多打一条错误）。

判据：同名对拍 **192 个用例**逐字一致；**11 处真单点变异自证**（修掉 5 个空文件假变异）；
设备侧绝对期望（ash 上跑）。

### 1.11.0 → 1.12.0：发行版探测 + 备份/临时目录 + validate_version（只加不改）

主库一个字没动：公开函数仍是 184 个、stable 仍是 78 个、API 冻结清单不变。
设备侧（POSIX 子集）能力清单 **70 → 79**：

| 组 | 新增 | 干什么 |
|---|---|---|
| 发行版与桌面 | `os_release_field`、`os_distro_id`、`os_distro_name`、`os_distro_family`、`os_desktop_env`、`os_is_desktop` | 解析 `os-release`、判发行版族（debian/rhel/suse/arch/alpine/unknown）、判桌面环境 |
| 文件 | `fs_backup`、`fs_tmp_init` | 时间戳备份并保留最新 N 份（同一秒加序号防覆盖、原子写）；初始化临时目录并在退出时清理 |
| 校验 | `validate_version` | 版本号形状校验（与主库 ERE 同一判定集合，经 409 样本模糊差分 0 分歧） |

**你的设备侧脚本要不要改：不要。** 这 9 个函数在主库里本来就有（同一套语义），
POSIX 子集之前只是「设备侧没有」⇒ 现在补上了。

两条给「写 POSIX 子集的人」的注意事项：

- `validate_version` 的判定集合与主库 ERE **逐字一致**（含主库的历史口径：`1.2a`、`1.2.3-` 接受，
  `1.2.3-rc.1+build` 拒绝 —— `+` 只允许出现在后缀的第一个字符）。
- `fs_backup` 轮转时**排除 `*.tmp.??????`**（原子写的临时文件不是备份），且不用 `sort | while read`
  提前退管道（避免 `sort` 吃到 SIGPIPE）。

判据：同名对拍 **171 个用例**逐字一致；`validate_version` 409 样本模糊差分；
设备侧绝对期望（ash 上跑）；**八处变异自证**；覆盖棘轮（79 个 `yes` 全有判据）。

### 1.10.0 → 1.11.0：配置层与下载层对齐 + 两处主库 bug 修复

**设备侧（POSIX 子集）能力清单 60 → 70**：`conf` 模块全量可用（读侧 + 写侧 + dotenv）。

| 函数 | 干什么 |
|---|---|
| `conf_file`、`conf_format` | 读当前配置文件路径与解析格式（`auto` / `env` / `dotenv`） |
| `conf_get`、`conf_has` | 取值链：配置层 > 配置文件；键存在但值为空时不回落默认值 |
| `conf_init --format dotenv` | 支持完整 dotenv 解析（`export` 前缀、成对引号剥离、未加引号去行尾空白）；严格格式下非法行告警跳过 |
| `conf_load_dotenv`、`conf_source` | 前者只进配置层（不 export）；后者导出为环境变量供子进程继承 |
| `conf_set`、`conf_unset`、`conf_disable`、`conf_keys` | 原子写（临时文件 + rename，权限 600）；保留 `export` 前缀与引号风格；值未变不写盘；`export KEY=...` 也能改/删 |

**设备侧脚本要不要改：要。** 两处行为按主库口径收紧（POSIX 子集自己的返回码变化）：

| 函数 | 1.10.0 的 POSIX 行为 | 1.11.0 的 POSIX 行为（= 主库口径） |
| --- | --- | --- |
| `net_download` | 直接下载到目标文件（半截文件会留下）；无缓存复用、无镜像回退 | 先落 `<DEST>.part.<pid>`，校验通过才改名；缓存命中复用；支持 `SHELLKIT_MIRROR_FROM` / `_TO` |
| `net_download` | 缺 curl/wget 与下载失败都混用 | 缺 curl/wget 退 **3**（前置条件不满足），下载失败退 **4** |
| `conf_init --format dotenv` | 退 2（不支持） | 正常解析（退 0） |

**主库两处 bug 修复（由新增对拍抓出）**：

1. `net_download` 的 `@exitcode 3`（没有 curl 或 wget）原来**不可达** ——
   实现用 `if ! _sk_download_raw ...` 拿不到子命令退出码，把「缺工具」也归成了 4。
   现在缺工具退 3，下载失败退 4（`net_download` 是 experimental，行为变化记录在此）。
2. `_sk_conf_layer_del` 平移起点写成了 `0` 而不是命中下标 `__i` ——
   `conf_load_dotenv` 载入多个键后，`conf_unset` / `conf_disable` 删中间键会**弄丢首元素、留下被删的键**。
   现在从命中下标开始平移。

判据：同名对拍 **151 个用例**逐字一致；设备侧绝对期望（ash 上跑）；
**六处变异自证**（新增「配置层删除平移起点」与「`conf_set` 后同步配置层」）；
`tests/test_config.sh` / `tests/test_net.sh` 补主库回归；`tests/test_tr_fallback.sh`
覆盖主库全部大小写转换路径。

### 1.9.0 → 1.10.0：设备侧深度对齐 —— POSIX 子集扩面（只加不改）

主库一个字没动：公开函数仍是 184 个、stable 仍是 78 个、API 冻结清单不变。
这一版只把**设备侧**（busybox ash / dash）能用的能力从 37 个扩到 60 个：

| 组 | 新增 | 干什么 |
|---|---|---|
| 文件 | `fs_atomic_write`、`fs_atomic_copy`、`fs_ensure_line`、`fs_ensure_block`、`fs_ensure_symlink`、`fs_tmpdir` | 原子写（临时文件 + rename）、幂等追加、标记块替换、软链就位、临时目录 |
| 字符串 | `str_trim`、`str_lower`、`str_upper`、`str_repeat`、`str_contains`、`str_starts_with`、`str_ends_with` | 原地改写变量 / 返回码型子串匹配 |
| 校验 | `validate_not_empty`、`validate_single_line`、`validate_key`、`validate_port`、`validate_ip`、`validate_abs_path`、`validate_url`、`validate_enum` | 失败返回 1，并把原因写进 `SK_VALIDATE_ERR` |

**你的设备侧脚本要不要改：不要。** 这 21 个函数在主库里本来就有（同一套语义），
POSIX 子集之前只是「设备侧没有」⇒ 现在补上了。凡是**只**在设备侧跑的脚本，
升级后可直接用。

两条给「写 POSIX 子集的人」的注意事项：

- `str_*` 收**变量名**并原地改写。POSIX 没有 `printf -v`，子集用 `eval` 写回 ——
  值是**字面量**，不会被二次解析（值里的 `$`、反引号、空格都安全）。
- 主库的 25 个**保留名**在 POSIX 侧逐字镜像（撞名照旧退 2）——
  否则同一份调用在设备侧会被静默写错变量。

一处**声明过的差异**：`net_download` 的语义与主库**不一致**（主库有缓存复用、
`.part` 临时文件、镜像回退与 `downloading:` 日志，子集没有）⇒ 它的判据在设备侧
绝对期望里，不进同名对拍；下一批对齐。`fs_atomic_write` / `fs_atomic_copy`
则没有主库的 `SHELLKIT_DRY_RUN` 干跑层。

另有一处**主库**的静默失效一并修掉了：`str_lower` / `str_upper` 依赖 `tr` 的 POSIX
字符类，而**某些 busybox 构建的 `tr` 不认字符类** ⇒ `tr '[:upper:]' '[:lower:]'` 把方括号
当成 8 个字面字符去映射 ⇒ **字母原样返回**（返回码 0、输出看着正常）。
现在先探一次这个 `tr` 认不认字符类（拿 `A` 试），认就用字符类，不认就退回显式
ASCII 范围 ⇒ **在那些设备上大小写转换第一次真的生效**。
认得字符类的环境行为不变（Unicode locale 下仍能转非 ASCII 字母）。

| 环境 | 以前 | 现在 |
| --- | --- | --- |
| `tr` 认字符类（GNU coreutils、多数发行版） | 正常转换 | 正常转换（**不变**） |
| `tr` 不认字符类（某些 busybox 构建） | **静默不转**（原样返回） | 转（ASCII 字母；非 ASCII 字母不转） |

判据新增 `tests/lib/classless_tr.sh`（一个不认字符类的 `tr` 替身）——
把替身放在 PATH 前面跑一遍，`str_lower` / `str_upper` 仍要转得动；
主库与 POSIX 子集两侧各判一次（对拍 + 设备侧绝对期望）。

判据：同名对拍 116 个用例逐字一致（两侧各跑一次比退出码/stdout/stderr）、
设备侧绝对期望（ash 上跑）、**覆盖棘轮**（清单里标 yes 的函数必须都有判据）、
四处**变异自证**（把实现改坏 ⇒ 对拍必须变红）。

### 1.8.0 → 1.9.0：进程层的信任边界（会改变结果的行为变化）

本轮把 `proc_*` 的两条隐含假设变成显式判据。三条都只影响**本来就不可信的状态** ——
正常由 `proc_start` 写出来的 pid 文件不受影响：

| 变化 | 以前 | 现在 | 你会在哪里撞到 |
|---|---|---|---|
| 运行时目录的归属 | 已存在的目录只查「不是软链」—— 别人先建好的 777 目录照用 | 必须属于当前用户、且组与其他人都不可写，否则返回 `3` 且一个文件都不落 | 把 `SHELLKIT_PROC_DIR` 指到共享目录 / 组可写目录的部署：改成 700，或指向自己的目录 |
| pid 文件的内容 | 读出来就当 pid 用 | 只认正整数；不是就当陈旧状态清掉（`proc_stop` 返回 0、`proc_is_running` 返回 1） | 手工往 pid 文件里写过非数字内容的地方 |
| pid 被复用 | 只凭 pid 号就 `kill` | 有 `<name>.start`（启动标识）时先核对；不符就**不 kill**，按陈旧状态清理 | 用外部工具接管过 pid 文件的场景；旧版本起的进程没有身份文件，行为不变（回落到「只凭 pid」） |

为什么必须改：`kill -0 -1` 对「当前用户能发信号的全部进程」返回成功 ⇒
pid 文件里一个 `-1` 就足以让「判活」判成还活着，随后 `kill -TERM -1` 会把
**调用方自己的所有进程**一起打掉。

新增产物（纯增量，可忽略）：`<name>.start` —— 启动标识（Linux 取
`/proc/<pid>/stat` 的启动滴答数，BSD/macOS 取 `ps -o lstart=`）。
POSIX 子集与主库同一口径（返回码、文件布局一致）。

归档侧另有一处**失败语义**修正：`_sk_archive_merge` 现在检查目录枚举
（`find`）的退出码。以前枚举失败会被当成「合并成功」⇒ `archive_extract`
删掉旧目录并返回 0（旧文件永久丢失）；现在返回 5，并把旧副本留在原地、
在日志里报出位置。

判据：`tests/test_proc.sh`（不安全目录 / 异常 pid / 身份不符，均做了变异自证）、
`tests/posix_smoke.sh`（设备侧同三条）、`tests/test_archive.sh` CASE 14（故障注入）。

### 1.13.0 → 1.14.0：会改变结果的行为变化（confirm 返回码扩展）

| 函数 | 旧行为 | 新行为 | 迁移建议 |
|---|---|---|---|
| `confirm` | 非交互取默认值返回 0/1（与「用户真实回答」同构） | 非交互取默认值返回 **4**（新增码），调用方可区分 | 用 `confirm` 做危险确认的地方：检查 `rc=4` 时走「非交互默认」分支 |
| `lock_held` | 不变（仍输出 PID） | 不变 | 新增 `lock_pid` 只输出 PID，布尔检查建议用 `lock_pid name >/dev/null` |
| `ver_cmp` | 输出无换行 | 输出加 `\n` | `$(ver_cmp ...)` 调用方不受影响 |
| `conf_set` | `/dev/null` 等特殊文件报 cryptic mktemp 错误 | 前置检查可写性，报清晰错误 | 无迁移需要 |

新增 API（纯增量，可忽略）：
- `lock_pid NAME` —— 只输出持有者 pid
- `sk_out VAR VALUE` —— 带保留名校验的出参写入
- `tools/check_traps.sh` —— 静态扫 bash 陷阱（中文粘连 / bash4 语法 / set-e 链尾）

判据：`tests/test_lock.sh`、`tests/test_prompt.sh`、`tests/test_ver.sh`、`tests/test_config.sh`。
