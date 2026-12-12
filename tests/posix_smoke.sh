#!/bin/sh
#
# POSIX 子集的冒烟判据：设备侧那一层（进程与看门狗）。
#
# 为什么单独一份、而且只用 POSIX sh 语法：
#   tests/test_posix.sh 用 bash 驱动（_posix '...'），只能在本机的 dash 上跑；
#   这一份**自己就是 POSIX sh 脚本** ⇒ 同一份判据能在 busybox ash 上原样跑
#   （CI 的 "posix subset on busybox ash" job 就是这么跑的）
#   ⇒ 设备侧的真环境被真判据验到，而不是「在 macOS 的 bash 上假装是 ash」。
#
# 判据必须有承重：最后一节把缺陷造回去（变异自证），场景必须变红 ——
# 否则这些断言只是在测「文件存在」，测不出「设备侧能不能用」。
#
# shellcheck disable=SC2016
# 下面几处单引号里的 $ 是**要原样传给 sed/grep 的模式**（它们要匹配
# 源码里的 $_sp_go_pgid 这类字面量），不是当前 shell 的变量。
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIB="${SK_POSIX_LIB:-}"
if [ -z "$LIB" ]; then
  LIB="$ROOT/lib/posix/shellkit-posix.sh"
fi
if [ ! -f "$LIB" ]; then
  printf 'FAIL: the POSIX subset is missing: %s
' "$LIB" >&2
  exit 1
fi

TMP="${TMPDIR:-/tmp}/sk-posix-smoke.$$"
rm -rf "$TMP"
mkdir -p "$TMP" || exit 1
trap 'rm -rf "$TMP"' 0 1 2 15

FAILS=0
# 名字叫 smoke_fail 而不是 fail：POSIX 子集自己有一个公开的 fail()
# （库里的 die/fail 那一对）⇒ 这里再定义一个 fail 会**顶掉库里的那个**
# （后定义覆盖先定义）⇒ 失败会被记成「库报了一条错误」，计数不上去 ⇒
# 整份判据变成假绿。这正是 dup-functions 门禁要防的那类事故。
smoke_fail() {
  printf 'FAIL: %s
' "$1" >&2
  FAILS=$((FAILS + 1))
}

# ---- 被测库 ----
# shellcheck disable=SC1090
. "$LIB" || exit 1

PROCDIR="$TMP/proc"
mkdir -p "$PROCDIR"
SHELLKIT_PROC_DIR="$PROCDIR"
export SHELLKIT_PROC_DIR

# 探针：变异自证要用「另一份库」跑同一个判定 ⇒ 判定与库要能分开跑。
# 写成独立文件（而不是把代码塞进 sh -c 的引号里）—— 嵌套引号太脆，
# 一旦引号写错，报的是「语法错误」而不是「判定不成立」。
cat >"$TMP/probe_running.sh" <<'PROBE'
#!/bin/sh
# $1 = 库, $2 = 名字, $3 = pid 文件
. "$1" || exit 99
SHELLKIT_PROC_DIR="$(dirname "$3")" || exit 98
proc_is_running "$2"
PROBE
cat >"$TMP/probe_group.sh" <<'PROBE'
#!/bin/sh
# $1 = 库, $2 = 目标 pid
. "$1" || exit 99
_sk_posix_proc_group_of "$2"
PROBE

# _alive PID —— 这个 pid 上还有**活**进程吗（僵尸不算）
#   用库里那个判据（它把僵尸算死）⇒ 验的是「整组停之后子进程真的没了」，
#   不是「进程表里还有那个条目」。
_alive() {
  _sk_posix_proc_alive "$1"
}

# ---- CASE 1：拉起来、探活、pid 文件 ----
if proc_start demo sh -c 'sleep 300'; then
  :
else
  smoke_fail "proc_start must start the process"
fi
if [ -s "$PROCDIR/demo.pid" ]; then
  :
else
  smoke_fail "proc_start must write the pid file"
fi
DEMO_PID=$(cat "$PROCDIR/demo.pid" 2>/dev/null || true)
if proc_is_running demo; then
  :
else
  smoke_fail "proc_is_running must report the process as running"
fi
if [ -n "$DEMO_PID" ] && _alive "$DEMO_PID"; then
  :
else
  smoke_fail "the pid file must point at a live process"
fi

# ---- CASE 2：已经在跑 ⇒ 不再来一份 ----
proc_start demo sh -c 'sleep 300'
RC=$?
if [ "$RC" != "3" ]; then
  smoke_fail "starting an already running process must exit 3 (got $RC)"
fi

# ---- CASE 3：日志是**追加**，不截断（上次的现场不能被抹掉）----
printf 'marker-from-the-last-run
' >"$PROCDIR/demo.log"
proc_stop demo
if proc_start demo sh -c 'sleep 300'; then
  :
else
  smoke_fail "proc_start must work again after the process was stopped"
fi
if grep -q 'marker-from-the-last-run' "$PROCDIR/demo.log" 2>/dev/null; then
  :
else
  smoke_fail "the log file must be appended to, not truncated"
fi

# ---- CASE 4：停掉 ⇒ pid 文件清掉、进程真的没了 ----
DEMO_PID=$(cat "$PROCDIR/demo.pid" 2>/dev/null || true)
proc_stop demo
RC=$?
if [ "$RC" != "0" ]; then
  smoke_fail "proc_stop must exit 0 (got $RC)"
fi
if [ -f "$PROCDIR/demo.pid" ]; then
  smoke_fail "proc_stop must remove the pid file"
fi
if [ -n "$DEMO_PID" ] && _alive "$DEMO_PID"; then
  smoke_fail "proc_stop must actually stop the process"
fi
# 停一个没在跑的东西是成功，不是错误
proc_stop demo
RC=$?
if [ "$RC" != "0" ]; then
  smoke_fail "stopping a process that is not running must exit 0 (got $RC)"
fi

# ---- CASE 5：名字非法 ⇒ 用法错（名字会变成路径）----
proc_start "../evil" sh -c 'sleep 300' 2>/dev/null
RC=$?
if [ "$RC" != "2" ]; then
  smoke_fail "an invalid process name must exit 2 (got $RC)"
fi
proc_stop "../evil" 2>/dev/null
RC=$?
if [ "$RC" != "2" ]; then
  smoke_fail "an invalid process name must exit 2 on stop (got $RC)"
fi

# ---- CASE 6：命令不存在 ⇒ 前置条件不满足 ----
proc_start missing no-such-command-xyz 2>/dev/null
RC=$?
if [ "$RC" != "3" ]; then
  smoke_fail "a missing command must exit 3 (got $RC)"
fi

# ---- CASE 6b：命令起来就退出 ⇒ 明确报错（不是「成功」）----
#   拉起来就崩（命令不存在、参数错、立刻退出）必须报出来，
#   否则调用方会以为「已经在跑了」⇒ 后面所有步骤都建立在假事实上。
proc_start boom sh -c 'exit 3' 2>/dev/null
RC=$?
if [ "$RC" != "1" ]; then
  smoke_fail "a command that exits immediately must exit 1 (got $RC)"
fi
if [ -f "$PROCDIR/boom.pid" ]; then
  smoke_fail "a command that exited immediately must not leave a pid file behind"
fi

# ---- CASE 7：僵尸 pid 文件（进程早没了）⇒ 判成没在跑并清掉 ----
printf '999999
' >"$PROCDIR/stale.pid"
proc_is_running stale
RC=$?
if [ "$RC" != "1" ]; then
  smoke_fail "a stale pid file must be reported as not running (got $RC)"
fi
if [ -f "$PROCDIR/stale.pid" ]; then
  smoke_fail "a stale pid file must be cleaned up"
fi

# ---- CASE 7c：pid 文件内容不是正整数 ⇒ 绝不当 pid 用 ----
#
#   kill -0 -1 对「当前用户能发信号的全部进程」成功 ⇒ 旧实现判成「活着」⇒
#   随后 kill -TERM -1 会把调用方自己的所有进程一起打掉。
if _sk_posix_proc_alive -1; then
  smoke_fail "-1 is not a pid: kill -0 -1 addresses every process of the user"
fi
if _sk_posix_proc_alive 0; then
  smoke_fail "0 is not a pid: kill -0 0 addresses the whole process group"
fi
for _bad in -1 0 abc "12 34"; do
  printf '%s\n' "$_bad" >"$PROCDIR/badpid.pid"
  proc_is_running badpid
  RC=$?
  if [ "$RC" != "1" ]; then
    smoke_fail "a pid file whose content is not a pid must be reported as not running (got $RC, content: $_bad)"
  fi
  if [ -f "$PROCDIR/badpid.pid" ]; then
    smoke_fail "a pid file whose content is not a pid must be cleaned up (content: $_bad)"
  fi
  printf '%s\n' "$_bad" >"$PROCDIR/badpid.pid"
  proc_stop badpid
  RC=$?
  if [ "$RC" != "0" ]; then
    smoke_fail "proc_stop must report success for a pid file whose content is not a pid (got $RC)"
  fi
done

# ---- CASE 7d：运行目录不可信 ⇒ 拒绝 ----
#
#   别人先把目录建好（自己所有、777）⇒ mkdir -p 什么也不做 ⇒ pid 文件落在
#   他的目录里 ⇒ 他能改写内容。判据承重：去掉 _sk_posix_proc_dir 里那次
#   _sk_posix_proc_dir_trusted 调用 ⇒ 下面的拒绝必须变红。
PSAVEDIR=$SHELLKIT_PROC_DIR
UNSAFE="$TMP/unsafe-proc"
mkdir -p "$UNSAFE"
chmod 777 "$UNSAFE"
SHELLKIT_PROC_DIR="$UNSAFE"
proc_start unsafe1 sh -c 'sleep 300' 2>/dev/null
RC=$?
if [ "$RC" != "3" ]; then
  smoke_fail "an unsafe runtime directory must be refused (got $RC)"
fi
if [ -f "$UNSAFE/unsafe1.pid" ]; then
  smoke_fail "nothing may be written into a runtime directory that is not ours"
fi
chmod 755 "$UNSAFE"
proc_is_running unsafe1
RC=$?
if [ "$RC" != "1" ]; then
  smoke_fail "a safe runtime directory (755) must be accepted (got $RC)"
fi
SHELLKIT_PROC_DIR="$PSAVEDIR"

# ---- CASE 7e：pid 被复用（身份不符）⇒ 不许 kill ----
sleep 60 &
CANARY=$!
CTOK=$(_sk_posix_proc_start_token "$CANARY") || CTOK=""
if [ -n "$CTOK" ]; then
  printf '%s\n' "$CANARY" >"$PROCDIR/reused.pid"
  printf 'lin:not-this-process\n' >"$PROCDIR/reused.start"
  proc_stop reused
  RC=$?
  if [ "$RC" != "0" ]; then
    smoke_fail "stopping a pid whose identity does not match must report success (got $RC)"
  fi
  if ! kill -0 "$CANARY" 2>/dev/null; then
    smoke_fail "a pid whose identity does not match must not be killed (pid reuse)"
  fi
  if [ -f "$PROCDIR/reused.start" ]; then
    smoke_fail "the identity file must be removed together with the pid file"
  fi
  # 反过来：自己的进程必须写身份文件、身份对得上时必须停得掉
  proc_start idp sh -c 'sleep 300' 2>/dev/null
  if [ ! -s "$PROCDIR/idp.start" ]; then
    smoke_fail "proc_start must record the process start token"
  fi
  proc_is_running idp
  RC=$?
  if [ "$RC" != "0" ]; then
    smoke_fail "a process with a matching identity must be reported as running (got $RC)"
  fi
  proc_stop idp
  if [ -f "$PROCDIR/idp.start" ]; then
    smoke_fail "the identity file must be removed after stop"
  fi
else
  printf 'SKIP: this environment cannot compute a process start token\n' >&2
fi
kill "$CANARY" 2>/dev/null || true

# ---- CASE 7b：状态判定按**前缀**认（不依赖各家 ps 怎么写僵尸）----
# macOS 的 ps 报 "Z"，Linux 与 busybox 报 "Z+" 或 "Z<" ⇒ 精确匹配
# 只能认中一种 ⇒ 另一种机器上僵尸就被当成活进程（pid 文件永远清不掉）。
# 这一组断言不依赖平台：直接喂各种写法的状态，看判据认不认。
for _st in "Z" "Z+" "Z<" "X" "X+"; do
  if _sk_posix_proc_state_is_dead "$_st"; then
    :
  else
    smoke_fail "the state $_st must be judged as dead"
  fi
done
for _st in "Ss" "S" "R" "I" "Sl" "T"; do
  if _sk_posix_proc_state_is_dead "$_st"; then
    smoke_fail "the state $_st must not be judged as dead"
  fi
done
if _sk_posix_proc_state_is_dead ""; then
  smoke_fail "an empty state must not be judged as dead"
fi

# ---- CASE 8：真僵尸（进程已退出但还占着进程表）⇒ 判成「没在跑」----
# 这是 issue 点名的负对照：kill -0 对僵尸仍然成功 ⇒ 只用 kill -0 判活
# ⇒ 僵尸 pid 文件永远清不掉、看门狗永远以为进程还在。
#
# 造法（与主库 tests/test_proc.sh 同一套）：子进程退出、父亲还活着且不回收
# ⇒ 进程表里留着 Z 态。exec 是关键：exec 把那个 shell 换掉，
# 换掉的进程才是僵尸原来的父亲 ⇒ 没人回收它。
#
# ⚠ 那个「不回收」的父亲要活到**变异自证跑完**（僵尸必须还在）⇒
#   它的清理放在最后（cleanup 段），不是这里。
ZPIDFILE="$PROCDIR/zombie.pid"
rm -f "$ZPIDFILE"
sh -c 'sleep 1 & echo $! > "$1"; exec sleep 60' sk "$ZPIDFILE" &
ZPARENT=$!
ZI=0
ZPID=""
ZSTATE=""
while [ "$ZI" -lt 60 ]; do
  if [ -s "$ZPIDFILE" ]; then
    ZPID=$(cat "$ZPIDFILE" 2>/dev/null || true)
    if [ -n "$ZPID" ]; then
      ZSTATE=$(_sk_posix_proc_state "$ZPID" 2>/dev/null || true)
      case "$ZSTATE" in
        Z*) break ;;
      esac
    fi
  fi
  sleep 0.1
  ZI=$((ZI + 1))
done
if [ -z "$ZPID" ] || [ "$ZSTATE" = "${ZSTATE#Z}" ]; then
  smoke_fail "the test could not create a real zombie process (state: ${ZSTATE:-none})"
else
  proc_is_running zombie
  RC=$?
  if [ "$RC" != "1" ]; then
    smoke_fail "a zombie process must be reported as not running (got $RC)"
  fi
  if [ -f "$ZPIDFILE" ]; then
    smoke_fail "a zombie pid file must be cleaned up"
  fi
fi

# ---- CASE 9：整组停止（只停主进程 ⇒ 子进程残留、端口还占着）----
#
# 整组停要**拿得到进程组**：进程组来自 setsid（新建一个会话）。
# 没有 setsid 的机器（macOS 没有这个命令）⇒ 这一层按设计退化成
# 「只停主进程」⇒ 子进程会残留 ⇒ 那不是缺陷，是**说好的降级**。
# ⇒ 有 setsid 才断言「子进程也没了」，没有就断言「主进程没了」+ 明说跳过。
CHILDPID="$TMP/child.pid"
rm -f "$CHILDPID"
if proc_start grp sh -c "sleep 300 & echo \$! > '$CHILDPID'; wait" 2>/dev/null; then
  :
else
  smoke_fail "proc_start must start a process with a child"
fi
CI=0
CPID=""
while [ "$CI" -lt 40 ]; do
  if [ -s "$CHILDPID" ]; then
    CPID=$(cat "$CHILDPID" 2>/dev/null || true)
    if [ -n "$CPID" ]; then
      break
    fi
  fi
  sleep 0.1
  CI=$((CI + 1))
done
GRPPID=$(cat "$PROCDIR/grp.pid" 2>/dev/null || true)
proc_stop grp
RC=$?
if [ "$RC" != "0" ]; then
  smoke_fail "proc_stop must exit 0 (got $RC)"
fi
if [ -n "$GRPPID" ] && _alive "$GRPPID"; then
  smoke_fail "proc_stop must actually stop the main process"
fi
if [ -n "$CPID" ]; then
  if command -v setsid >/dev/null 2>&1; then
    if _alive "$CPID"; then
      smoke_fail "the whole process group must be stopped (the child survived)"
    fi
  else
    printf 'SKIP: no setsid on this machine, the group stop degrades to stopping the main process only
' >&2
    kill "$CPID" 2>/dev/null || true
  fi
else
  printf 'SKIP: the child pid was never reported, the group stop was not verified
' >&2
fi

# ---- CASE 10：绝不自杀（整组停不能打到自己所在的组）----
# 判据用**自己所在组的组长**当目标：它的 pgid == 它的 pid（是组长），
# 而那个组就是我们自己的组 ⇒ 必须被拒绝。
# 少了这条守卫 ⇒ kill -TERM -PGID 会把调用方一起打死（静默自杀，退出码 143）。
OURPGID=$(_sk_posix_proc_self_pgid 2>/dev/null || true)
if [ -n "$OURPGID" ]; then
  if _sk_posix_proc_group_of "$OURPGID" >/dev/null 2>&1; then
    smoke_fail "the group stop must refuse to target our own process group (it would be a suicide)"
  fi
else
  printf 'SKIP: cannot read our own process group
' >&2
fi

# ---- CASE 11：看门狗放弃 ⇒ 非 0（无人值守设备上「放弃了」必须有人看得见）----
proc_watchdog --interval 1 --max-backoff 1 --max-restarts 1 wd no-such-command-xyz 2>/dev/null
RC=$?
if [ "$RC" != "1" ]; then
  smoke_fail "the watchdog must give up with exit 1 when the command cannot be started (got $RC)"
fi

# ---- CASE 12：看门狗把挂掉的进程拉起来 ----
proc_watchdog --interval 1 --max-backoff 1 wd2 sh -c 'sleep 300' >/dev/null 2>&1 &
WDPID=$!
WI=0
while [ "$WI" -lt 40 ]; do
  if proc_is_running wd2; then
    break
  fi
  sleep 0.1
  WI=$((WI + 1))
done
if ! proc_is_running wd2; then
  smoke_fail "the watchdog must start the process"
else
  WDPID2=$(cat "$PROCDIR/wd2.pid" 2>/dev/null || true)
  kill "$WDPID2" 2>/dev/null || true
  WJ=0
  BACK=""
  while [ "$WJ" -lt 80 ]; do
    sleep 0.1
    BACK=$(cat "$PROCDIR/wd2.pid" 2>/dev/null || true)
    if [ -n "$BACK" ] && [ "$BACK" != "$WDPID2" ] && _alive "$BACK"; then
      break
    fi
    BACK=""
    WJ=$((WJ + 1))
  done
  if [ -z "$BACK" ]; then
    smoke_fail "the watchdog must restart a process that died"
  fi
fi
kill "$WDPID" 2>/dev/null || true

# ---------------------------------------------------------------------------
# 变异自证：把缺陷造回去，场景必须变红
#
# 做法：复制一份库 → 改坏一处 → 用改坏的库跑同一个判定 ⇒ 判定结果必须变。
# 每处都带**形状守卫**（改动必须真的落到源码上）：变异没生效时
# 这一节会假通过 —— 「断言没变」与「缺陷没造回去」必须分得开。
# ---------------------------------------------------------------------------

# _mutate SRC DST SED_EXPR —— 复制并改坏
_mutate() {
  cp "$1" "$2" || return 1
  sed "$3" "$2" >"$2.new" 2>/dev/null || return 1
  mv "$2.new" "$2" || return 1
  return 0
}

# _running_verdict LIB —— 用 LIB 判「那个真僵尸算不算在跑」
#   stdout: running | stopped
_running_verdict() {
  _rv_lib="$1"
  printf '%s
' "$ZPID" >"$PROCDIR/zv.pid"
  _rv_rc=0
  sh "$TMP/probe_running.sh" "$_rv_lib" zv "$PROCDIR/zv.pid" >/dev/null 2>&1 || _rv_rc=$?
  if [ "$_rv_rc" = "0" ]; then
    printf 'running'
  else
    printf 'stopped'
  fi
}

# _group_verdict LIB PID —— 用 LIB 判「这个 pid 能不能整组停」
#   stdout: allowed | refused
_group_verdict() {
  _gv_lib="$1"
  _gv_pid="$2"
  _gv_out=$(sh "$TMP/probe_group.sh" "$_gv_lib" "$_gv_pid" 2>/dev/null || true)
  if [ -n "$_gv_out" ]; then
    printf 'allowed'
  else
    printf 'refused'
  fi
}

# M1：去掉「僵尸算死」这一支 ⇒ 僵尸会被判成活着
M1="$TMP/mutant1.sh"
if _mutate "$LIB" "$M1" 's/Z\* | X\*) return 0 ;;/Z* | X*) return 1 ;;/'; then
  if ! grep -q 'Z\* | X\*) return 1 ;;' "$M1"; then
    smoke_fail "M1: the mutation did not apply (the shape guard caught it)"
  elif [ "$(_running_verdict "$M1")" != "running" ]; then
    smoke_fail "M1: a zombie must be judged as running once the dead-state branch is broken"
  fi
else
  smoke_fail "M1: cannot build the mutant"
fi

# M2：去掉「那个组不是我们自己的组」这条守卫 ⇒ 会打到自己的组（自杀）
M2="$TMP/mutant2.sh"
if _mutate "$LIB" "$M2" 's/\[ "$_sp_go_pgid" != "$_sp_go_self" \] || return 1//'; then
  if grep -q '_sp_go_pgid" != "$_sp_go_self' "$M2"; then
    smoke_fail "M2: the mutation did not apply (the shape guard caught it)"
  elif [ -z "$OURPGID" ]; then
    printf 'SKIP: M2 cannot be checked without our own process group
' >&2
  elif [ "$(_group_verdict "$M2" "$OURPGID")" != "allowed" ]; then
    smoke_fail "M2: the mutated library must allow our own group once the suicide guard is gone"
  fi
else
  smoke_fail "M2: cannot build the mutant"
fi

# M3：去掉「目标自己就是组长」这条守卫 ⇒ 别人组里的成员也认
#
# 造一个「在别的组里、但自己不是组长」的进程（组长的子进程）：
# 少了组长守卫 ⇒ 会去停**别人**那个组 ⇒ 停错了目标。
NLFILE="$TMP/nonleader.pid"
NLEADER=""
NPARENT=""
if command -v setsid >/dev/null 2>&1; then
  rm -f "$NLFILE"
  setsid sh -c 'sleep 60 & echo $! > "$1"; exec sleep 60' sk "$NLFILE" &
  NPARENT=$!
  NI=0
  while [ "$NI" -lt 40 ]; do
    if [ -s "$NLFILE" ]; then
      NLEADER=$(cat "$NLFILE" 2>/dev/null || true)
      if [ -n "$NLEADER" ]; then
        break
      fi
    fi
    sleep 0.1
    NI=$((NI + 1))
  done
  if [ -z "$NLEADER" ]; then
    printf 'SKIP: M3 cannot create a non-leader process
' >&2
  elif [ "$(_group_verdict "$LIB" "$NLEADER")" != "refused" ]; then
    smoke_fail "the group stop must refuse a target that is not the leader of its group"
  fi
  M3="$TMP/mutant3.sh"
  if _mutate "$LIB" "$M3" 's/\[ "$_sp_go_pgid" = "$_sp_go_pid" \] || return 1//'; then
    if grep -q '_sp_go_pgid" = "$_sp_go_pid' "$M3"; then
      smoke_fail "M3: the mutation did not apply (the shape guard caught it)"
    elif [ -n "$NLEADER" ] && [ "$(_group_verdict "$M3" "$NLEADER")" != "allowed" ]; then
      smoke_fail "M3: the mutated library must allow a non-leader target once the leader guard is gone"
    fi
  else
    smoke_fail "M3: cannot build the mutant"
  fi
else
  printf 'SKIP: M3 needs setsid (a foreign process group)
' >&2
fi

# ---------------------------------------------------------------------------
# fs 组：原子写 / 幂等追加 / 标记块 / 软链 / 临时目录
#
# 断言的是**结构事实**（文件在不在、内容对不对、权限对不对），不是只看退出码 ——
# 退出码 0 但内容写歪了，同样是缺陷。设备侧最怕这个：脚本「跑成功了」，
# 但配置文件已经被改坏。
# ---------------------------------------------------------------------------
FSDIR="$TMP/fs"
mkdir -p "$FSDIR" || exit 1

if fs_atomic_write "$FSDIR/a.txt" "hello" 2>/dev/null; then
  :
else
  smoke_fail "fs_atomic_write must write the file"
fi
if [ "$(cat "$FSDIR/a.txt" 2>/dev/null)" != "hello" ]; then
  smoke_fail "fs_atomic_write must write the content verbatim"
fi
# 不用 ls | grep：那是 pipe-safety 门禁点名的写法（grep -q 命中即退 ⇒
# 上游被 SIGPIPE 打死 ⇒ 调用方一开 pipefail 就误判失败）。用 glob 循环。
__tmp_left=0
for __f in "$FSDIR"/*; do
  case "$__f" in
    *.tmp.*) __tmp_left=1 ;;
  esac
done
if [ "$__tmp_left" != "0" ]; then
  smoke_fail "fs_atomic_write must not leave a temporary file behind"
fi

fs_atomic_write "$FSDIR/b.txt" "x" 600 2>/dev/null
if [ "$(ls -l "$FSDIR/b.txt" | cut -c1-10)" != "-rw-------" ]; then
  smoke_fail "fs_atomic_write must honour MODE (600)"
fi

if fs_ensure_line "$FSDIR/lines.txt" "alpha" 2>/dev/null; then
  :
else
  smoke_fail "fs_ensure_line must append the line"
fi
fs_ensure_line "$FSDIR/lines.txt" "alpha" 2>/dev/null
if [ "$(grep -c '^alpha$' "$FSDIR/lines.txt" 2>/dev/null)" != "1" ]; then
  smoke_fail "fs_ensure_line must be idempotent (the line must appear exactly once)"
fi
if fs_ensure_line "$FSDIR/lines.txt" "" 2>/dev/null; then
  smoke_fail "fs_ensure_line must reject an empty line"
else
  RC=$?
  if [ "$RC" != "2" ]; then
    smoke_fail "fs_ensure_line must exit 2 on an empty line (got $RC)"
  fi
fi

if fs_ensure_block "$FSDIR/blk.txt" "#BEGIN" "#END" "inside" 2>/dev/null; then
  :
else
  smoke_fail "fs_ensure_block must create the block"
fi
if ! grep -q '^inside$' "$FSDIR/blk.txt" 2>/dev/null; then
  smoke_fail "fs_ensure_block must write the content inside the markers"
fi
fs_ensure_block "$FSDIR/blk.txt" "#BEGIN" "#END" "replaced" 2>/dev/null
if grep -q '^inside$' "$FSDIR/blk.txt" 2>/dev/null; then
  smoke_fail "fs_ensure_block must replace the old content"
fi
if ! grep -q '^replaced$' "$FSDIR/blk.txt" 2>/dev/null; then
  smoke_fail "fs_ensure_block must write the new content"
fi

printf 'keep\n' >"$FSDIR/plain.txt"
if fs_ensure_symlink "$FSDIR/target" "$FSDIR/plain.txt" 2>/dev/null; then
  smoke_fail "fs_ensure_symlink must refuse to replace a regular file"
fi
if [ "$(cat "$FSDIR/plain.txt" 2>/dev/null)" != "keep" ]; then
  smoke_fail "fs_ensure_symlink must not touch the regular file it refused to replace"
fi
fs_ensure_symlink "$FSDIR/target" "$FSDIR/link" 2>/dev/null
if [ ! -L "$FSDIR/link" ]; then
  smoke_fail "fs_ensure_symlink must create the symlink"
fi

TD=$(fs_tmpdir 2>/dev/null)
if [ -z "$TD" ] || [ ! -d "$TD" ]; then
  smoke_fail "fs_tmpdir must create and print the temporary directory"
fi

# ---------------------------------------------------------------------------
# str 组：原地改写（POSIX 没有 printf -v ⇒ 用 eval 写回）与返回码型匹配
# ---------------------------------------------------------------------------
SDV='  padded  '
str_trim SDV 2>/dev/null
if [ "$SDV" != "padded" ]; then
  smoke_fail "str_trim must trim the value in place"
fi
SDV='MiXeD'
str_lower SDV 2>/dev/null
if [ "$SDV" != "mixed" ]; then
  smoke_fail "str_lower must lower the value in place"
fi
SDV='MiXeD'
str_upper SDV 2>/dev/null
if [ "$SDV" != "MIXED" ]; then
  smoke_fail "str_upper must upper the value in place"
fi
SDV='a$b`c'
str_lower SDV 2>/dev/null
if [ "$SDV" != 'a$b`c' ]; then
  smoke_fail "str_lower must write the value literally (no expansion of dollar or backtick)"
fi
if str_trim __out 2>/dev/null; then
  smoke_fail "str_trim must reject a reserved variable name"
fi
if str_contains 'hello world' 'lo wo'; then
  :
else
  smoke_fail "str_contains must find the substring"
fi
if str_contains 'hello world' 'zzz'; then
  smoke_fail "str_contains must not find a missing substring"
fi
if str_contains 'hello world' ''; then
  smoke_fail "str_contains must reject an empty needle"
fi
if str_starts_with 'hello world' 'hello'; then
  :
else
  smoke_fail "str_starts_with must match the prefix"
fi
if str_ends_with 'hello world' 'world'; then
  :
else
  smoke_fail "str_ends_with must match the suffix"
fi
SDV=''
str_repeat SDV 3 'ab' 2>/dev/null
if [ "$SDV" != "ababab" ]; then
  smoke_fail "str_repeat must repeat the string N times"
fi
if str_repeat SDV x 'ab' 2>/dev/null; then
  smoke_fail "str_repeat must reject a non-numeric count"
fi

# ---------------------------------------------------------------------------
# validate 组：失败返回 1，原因写进 SK_VALIDATE_ERR（设备侧脚本靠它提示人）
# ---------------------------------------------------------------------------
if validate_not_empty "x"; then
  :
else
  smoke_fail "validate_not_empty must accept a non-empty value"
fi
if validate_not_empty ""; then
  smoke_fail "validate_not_empty must reject an empty value"
fi
if [ "$SK_VALIDATE_ERR" != "value must not be empty" ]; then
  smoke_fail "validate_not_empty must write the reason into SK_VALIDATE_ERR"
fi
VCR=$(printf 'a\rb')
if validate_single_line "$VCR"; then
  smoke_fail "validate_single_line must reject a value carrying CR"
fi
if validate_single_line "plain value"; then
  :
else
  smoke_fail "validate_single_line must accept a plain value"
fi
if validate_ip "192.168.1.1"; then
  :
else
  smoke_fail "validate_ip must accept a dotted quad"
fi
if validate_ip "255.255.255.255"; then
  :
else
  smoke_fail "validate_ip must accept the upper bound"
fi
if validate_ip "010.1.1.1"; then
  smoke_fail "validate_ip must reject a leading zero"
fi
if validate_ip "256.1.1.1"; then
  smoke_fail "validate_ip must reject an out-of-range octet"
fi
if validate_port 65535; then
  :
else
  smoke_fail "validate_port must accept the upper bound"
fi
if validate_port 0; then
  smoke_fail "validate_port must reject 0"
fi
if validate_key "my_key_1"; then
  :
else
  smoke_fail "validate_key must accept a valid key"
fi
if validate_key "1bad"; then
  smoke_fail "validate_key must reject an invalid key"
fi
if validate_abs_path "/etc/thing"; then
  :
else
  smoke_fail "validate_abs_path must accept an absolute path"
fi
if validate_url "https://example.com/path"; then
  :
else
  smoke_fail "validate_url must accept an https URL"
fi
if validate_url "https://"; then
  smoke_fail "validate_url must reject a URL without a host"
fi
if validate_enum "b" "a|b|c"; then
  :
else
  smoke_fail "validate_enum must accept a listed value"
fi
if validate_enum "z" "a|b|c"; then
  smoke_fail "validate_enum must reject an unlisted value"
fi

# ---- net_download：设备侧绝对期望（与主库的语义差异见 capabilities.tsv）----
if command -v curl >/dev/null 2>&1; then
  printf 'hello\n' >"$TMP/dl-src.txt"
  if net_download "file://$TMP/dl-src.txt" "$TMP/dl-dst.txt" 2>/dev/null; then
    if [ "$(cat "$TMP/dl-dst.txt" 2>/dev/null)" != "hello" ]; then
      smoke_fail "net_download must fetch the content verbatim"
    fi
  else
    smoke_fail "net_download must download a file:// URL"
  fi
  # 已有缓存 ⇒ 不重下（与主库同一口径）
  printf 'cached\n' >"$TMP/dl-cached.txt"
  net_download "file://$TMP/dl-src.txt" "$TMP/dl-cached.txt" 2>/dev/null
  if [ "$(cat "$TMP/dl-cached.txt" 2>/dev/null)" != "cached" ]; then
    smoke_fail "net_download must reuse the cached file"
  fi
else
  printf 'SKIP: net_download needs curl\n' >&2
fi

# ---- tr 不认 POSIX 字符类时（某些 busybox 构建）仍要转得动 ----
# 这一条在 busybox ash 上跑最有价值：设备侧跑的正是那个解释器，
# 而 busybox ash 以 standalone 模式跑时用的是 **busybox 自带的 tr**（不走 PATH）
# ⇒ 某些 busybox 构建的 tr 不认 POSIX 字符类 ⇒ 「转了但没转」的静默失效。
STUBDIR="$TMP/stubtr"
if sh "$ROOT/tests/lib/classless_tr.sh" "$STUBDIR" 2>/dev/null; then
  OUT=$(PATH="$STUBDIR:$PATH" sh -c '. "$1"; v="MiXeD Case"; str_lower v; printf "%s" "$v"' _ "$LIB" 2>/dev/null)
  if [ "$OUT" != "mixed case" ]; then
    smoke_fail "str_lower must work when tr does not support POSIX character classes (got [$OUT])"
  fi
  OUT=$(PATH="$STUBDIR:$PATH" sh -c '. "$1"; v="MiXeD Case"; str_upper v; printf "%s" "$v"' _ "$LIB" 2>/dev/null)
  if [ "$OUT" != "MIXED CASE" ]; then
    smoke_fail "str_upper must work when tr does not support POSIX character classes (got [$OUT])"
  fi
else
  smoke_fail "cannot build the class-less tr stub"
fi

# ---------------------------------------------------------------------------
# conf 组：取值链 / dotenv / 原子写回（设备侧绝对期望）
# ---------------------------------------------------------------------------
# 这些变量由被 source 的 POSIX 子集读写 ⇒ shellcheck 单文件看不到使用点
# shellcheck disable=SC2034
SK_CONF_FILE="" SK_CONF_FORMAT="auto" SK_CONF_N=0
CONF_T="$TMP/conf"
mkdir -p "$CONF_T"
if [ "$(conf_get NOPE fallback)" != "fallback" ]; then
  smoke_fail "conf_get must return the default before conf_init"
fi
conf_init "$CONF_T/app.conf"
conf_set DB_HOST "127.0.0.1"
conf_set DB_PORT "3306"
if [ "$(conf_get DB_HOST)" != "127.0.0.1" ]; then
  smoke_fail "conf_set + conf_get must round-trip"
fi
if [ "$(ls -l "$CONF_T/app.conf" | cut -c1-10)" != "-rw-------" ]; then
  smoke_fail "conf_set must write the config with mode 600"
fi
if ! conf_has DB_PORT; then
  smoke_fail "conf_has must find a configured key"
fi
conf_disable DB_PORT
if conf_has DB_PORT; then
  smoke_fail "conf_disable must comment the key out"
fi
if ! grep -q '^# DB_PORT=3306$' "$CONF_T/app.conf"; then
  smoke_fail "conf_disable must keep the original value in the comment"
fi
printf 'export W_TOKEN=old\nQ="double quoted"\n' >"$CONF_T/app.env"
conf_init "$CONF_T/app.env" --format dotenv
conf_set W_TOKEN new-secret
if [ "$(conf_get W_TOKEN)" != "new-secret" ]; then
  smoke_fail "conf_set must keep an exported key readable"
fi
if ! grep -q '^export W_TOKEN=new-secret$' "$CONF_T/app.env"; then
  smoke_fail "conf_set must keep the export prefix"
fi
if [ "$(conf_get Q)" != "double quoted" ]; then
  smoke_fail "conf_init --format dotenv must strip paired quotes"
fi
printf 'L_A=1\nL_B=2\nL_C=3\n' >"$CONF_T/layer.env"
conf_load_dotenv "$CONF_T/layer.env"
conf_unset L_B
if ! conf_has L_A || conf_has L_B || ! conf_has L_C; then
  smoke_fail "deleting L_B from the config layer must leave L_A and L_C"
fi

# ---------------------------------------------------------------------------
# os 组：os-release 解析 / 发行版族 / 桌面环境（设备侧绝对期望）
# ---------------------------------------------------------------------------
OST="$TMP/os"
mkdir -p "$OST"
cat >"$OST/os-release" <<'EOF'
ID="OpenEuler"
ID_LIKE="rhel fedora"
PRETTY_NAME="openEuler 24.03"
EOF
if [ "$(os_release_field PRETTY_NAME "$OST/os-release")" != "openEuler 24.03" ]; then
  smoke_fail "os_release_field must strip the outer quotes"
fi
if [ "$(os_distro_id "$OST/os-release")" != "openeuler" ]; then
  smoke_fail "os_distro_id must lower the ID"
fi
if [ "$(os_distro_family "$OST/os-release")" != "rhel" ]; then
  smoke_fail "os_distro_family must map openEuler to rhel"
fi
printf 'ID=kylin\n' >"$OST/kylin"
if [ "$(os_distro_family "$OST/kylin")" != "unknown" ]; then
  smoke_fail "os_distro_family must not guess kylin without ID_LIKE or a package manager"
fi
(
  unset XDG_CURRENT_DESKTOP XDG_SESSION_DESKTOP DESKTOP_SESSION
  if os_is_desktop; then
    exit 1
  fi
  if [ "$(os_desktop_env)" != "none" ]; then
    exit 1
  fi
) || smoke_fail "os_is_desktop must be false when no desktop clues exist"

# ---- fs_backup / fs_tmp_init：轮转、排除临时文件、退出清理 ----
BK="$TMP/fs/bk.txt"
printf 'v1\n' >"$BK"
fs_backup "$BK" 1 2>/dev/null
printf 'v2\n' >"$BK"
fs_backup "$BK" 1 2>/dev/null
_bk_n=0
for _f in "$TMP"/fs/bk.txt.bak.*; do
  [ -e "$_f" ] && _bk_n=$((_bk_n + 1))
done
if [ "$_bk_n" != "1" ]; then
  smoke_fail "fs_backup must keep only KEEP backups"
fi
if ! grep -q '^v2$' "$TMP"/fs/bk.txt.bak.*; then
  smoke_fail "fs_backup must keep the newest backup (v2)"
fi
if fs_backup "$BK" abc 2>/dev/null; then
  smoke_fail "fs_backup must reject a non-numeric KEEP"
fi
mkdir -p "$TMP/troot"
(
  TMPDIR="$TMP/troot"
  export TMPDIR
  fs_tmp_init 2>/dev/null || exit 1
  [ -d "$SK_TMPDIR" ] || exit 1
) || smoke_fail "fs_tmp_init must create the temporary directory"
_t_left=0
for _d in "$TMP/troot"/shellkit-*; do
  [ -d "$_d" ] && _t_left=1
done
if [ "$_t_left" != "0" ]; then
  smoke_fail "fs_tmp_init must clean up the temporary directory on exit"
fi

# ---- validate_version：与主库 ERE 同一判定集合 ----
for _v in 1 1.2 1.2.3 v1.2.3 1.2.3-rc.1 1+build 1.2a 1.2.3-; do
  validate_version "$_v" || smoke_fail "validate_version must accept [$_v]"
done
for _v in "" V1.2.3 1a 1- 1_ "1.2.3-rc.1+build" 1++ x.y.z; do
  if validate_version "$_v"; then
    smoke_fail "validate_version must reject [$_v]"
  fi
done
if [ "$SK_VALIDATE_ERR" != "invalid version: x.y.z" ]; then
  smoke_fail "validate_version must write the reason into SK_VALIDATE_ERR"
fi

# ---- lock：占用退 3 / 锁名路径穿越拦截 / 空 pid 不删 / lock_held ----
LK="$TMP/locks"
mkdir -p "$LK"
SHELLKIT_LOCK_DIR="$LK"
export SHELLKIT_LOCK_DIR
lock_acquire demo 2>/dev/null
if [ "$(lock_held demo)" != "$$" ]; then
  smoke_fail "lock_held must report our pid"
fi
if lock_acquire demo 2>/dev/null; then
  smoke_fail "lock_acquire must refuse a held lock"
else
  RC=$?
  if [ "$RC" != "3" ]; then
    smoke_fail "lock_acquire must exit 3 when another instance is alive (got $RC)"
  fi
fi
if lock_release "../evil" 2>/dev/null; then
  smoke_fail "lock_release must reject a path-traversing lock name"
fi
if lock_held "../evil" 2>/dev/null; then
  smoke_fail "lock_held must reject a path-traversing lock name"
fi
# 用后台 sleep 的真实 pid 当「另一个活进程」：容器里脚本自己就是 PID 1，
# 写死 1 会撞上 $$（busybox 容器实测踩到）。
sleep 30 &
_other_pid=$!
printf '%s\n' "$_other_pid" >"$LK/shellkit-demo.lock/pid"
if lock_release demo 2>/dev/null; then
  smoke_fail "lock_release must refuse a lock held by another pid"
fi
kill "$_other_pid" 2>/dev/null || true
wait "$_other_pid" 2>/dev/null || true
if [ ! -d "$LK/shellkit-demo.lock" ]; then
  smoke_fail "lock_release must not delete a lock held by another pid"
fi
: >"$LK/shellkit-demo.lock/pid"
if lock_release demo 2>/dev/null; then
  smoke_fail "lock_release must refuse an empty-pid lock"
fi
printf '%s\n' "$$" >"$LK/shellkit-demo.lock/pid"
lock_release demo 2>/dev/null
if lock_held demo >/dev/null 2>&1; then
  smoke_fail "lock_held must return 1 after release"
fi

# ---- 清理栈管理：LIFO / pop / list / 失败不中断 ----
# 前面的用例已在清理栈里登记过条目 ⇒ 先保存并清空，测完再恢复
_saved_trap_cmds=$_SK_POSIX_TRAP_CMDS
_saved_trap_n=$_SK_POSIX_TRAP_N
_SK_POSIX_TRAP_CMDS=""
_SK_POSIX_TRAP_N=0
(
  trap_push 'printf "one\n"'
  trap_push 'printf "two\n"'
  trap_push 'printf "three\n"'
  trap_pop
  trap_cleanup
) >"$TMP/trap_out" 2>/dev/null
if [ "$(cat "$TMP/trap_out")" != "$(printf "two\none")" ]; then
  smoke_fail "trap_pop + trap_cleanup must drop the newest action and run LIFO"
fi
(
  trap_push 'echo a'
  trap_push 'echo b'
  trap_list
) >"$TMP/trap_list" 2>/dev/null
if [ "$(cat "$TMP/trap_list")" != "$(printf "0 echo a\n1 echo b")" ]; then
  smoke_fail "trap_list must print 0-based registration order"
fi
(
  trap_push 'echo survived'
  trap_push 'false'
  trap_cleanup
) >"$TMP/trap_surv" 2>/dev/null
if [ "$(cat "$TMP/trap_surv")" != "survived" ]; then
  smoke_fail "trap_cleanup must continue after a failing step"
fi
_SK_POSIX_TRAP_CMDS=$_saved_trap_cmds
_SK_POSIX_TRAP_N=$_saved_trap_n

# ---- 前置条件：require_root / require_file ----
printf 'x\n' >"$TMP/req_f"
if ! require_file "$TMP/req_f"; then
  smoke_fail "require_file must accept an existing file"
fi
if require_file "$TMP/req_f" "$TMP/req_missing" 2>/dev/null; then
  smoke_fail "require_file must reject a missing file"
else
  RC=$?
  if [ "$RC" != "3" ]; then
    smoke_fail "require_file must exit 3 on a missing file (got $RC)"
  fi
fi
if require_file 2>/dev/null; then
  smoke_fail "require_file must exit 2 without arguments"
else
  RC=$?
  if [ "$RC" != "2" ]; then
    smoke_fail "require_file must exit 2 without arguments (got $RC)"
  fi
fi
(
  id() { printf '0\n'; }
  require_root 2>/dev/null || exit 1
) || smoke_fail "require_root must succeed for uid 0"
(
  id() { printf '1000\n'; }
  require_root 2>/dev/null
  RC=$?
  [ "$RC" = "3" ]
) || smoke_fail "require_root must exit 3 for non-root"

# ---- 清理 ----
# 僵尸的那个「不回收」的父亲到这里才杀：僵尸必须活到变异自证跑完。
kill "$ZPARENT" 2>/dev/null || true
kill "$NPARENT" 2>/dev/null || true
kill "$NLEADER" 2>/dev/null || true

# ---- 收尾 ----
if [ "$FAILS" -gt 0 ]; then
  printf '%s failing
' "$FAILS" >&2
  exit 1
fi
printf 'ok
'
exit 0
