#!/bin/sh
#
# POSIX 子集与 bash core 的**差分对拍**探针。
#
# 为什么要有它：v1.4.1 那轮对拍只查了 4 个函数（lock ×2 / ver_cmp / retry），
# 就挖出 4 条真分叉（含一条静默失效）。剩下二十来个同名函数**从没对拍过** ——
# 「同名不同义」的缺陷在设备侧是静默的：脚本从主库抄到 POSIX 子集（或反过来），
# 退出码、消息、清理内容悄悄变了，而现场装不了 shellkit 补救。
#
# 用法（两侧各跑一次，输出逐行比对）：
#   sh   tests/posix_parity.sh                     # POSIX 子集一侧
#   SK_PARITY_SIDE=bash bash tests/posix_parity.sh  # bash core 一侧
#
# 输出格式：一行一条，字段用 TAB 分隔：
#   用例名 <TAB> 退出码 <TAB> stdout（压成一行） <TAB> stderr（压成一行）
#
# **调用一律按主库口径写**（die 先退出码后消息、trap_push 收全部参数…）：
# 这份文件要能原样在两边跑 —— 它测的就是「同一份调用在两边是否同义」。
#
# 不在差集里的：conf_init。主库支持 dotenv，POSIX 子集只支持 env ⇒ 这是
# **声明过的能力边界**（capabilities.tsv 里写明），不是隐藏分叉。
set -u

_pp_root=$(cd "$(dirname "$0")/.." && pwd)
_pp_side="${SK_PARITY_SIDE:-posix}"

# 两边都要安静可比：把会改变输出的环境变量钉死
SHELLKIT_LANG=en
SHELLKIT_LOG_LEVEL=info
SHELLKIT_LOG_FORMAT=text
SHELLKIT_STATUS_MODE=human
SHELLKIT_COLOR=never
SK_COLOR_ON=0
SHELLKIT_DEBUG=0
export SHELLKIT_LANG SHELLKIT_LOG_LEVEL SHELLKIT_LOG_FORMAT SHELLKIT_STATUS_MODE
export SHELLKIT_COLOR SK_COLOR_ON SHELLKIT_DEBUG

# SK_POSIX_LIB 指向别的副本（变异自证要用）；不设就是仓库里那份
_pp_posix_lib="${SK_POSIX_LIB:-$_pp_root/lib/posix/shellkit-posix.sh}"

if [ "$_pp_side" = "bash" ]; then
  # shellcheck disable=SC1090
  . "$_pp_root/lib/bootstrap.sh" || exit 1
else
  # shellcheck disable=SC1090
  . "$_pp_posix_lib" || exit 1
fi

# 判据用例有时要在**子进程**里再跑一遍（tr 能力探测的结果是缓存的，子进程
# 才是干净的）⇒ 记下「这一侧用哪个解释器、加载哪份库」。
_pp_self_shell="sh"
_pp_self_lib=$_pp_posix_lib
if [ "$_pp_side" = "bash" ]; then
  _pp_self_shell=bash
  _pp_self_lib="$_pp_root/lib/bootstrap.sh"
fi

_pp_tmp=$(mktemp -d "${TMPDIR:-/tmp}/sk-parity.XXXXXX") || exit 1
trap 'rm -rf "$_pp_tmp"' 0 1 2 15

printf 'hello\n' >"$_pp_tmp/known"

# ---- 输出压成一行（换行 → '|'），便于逐行比对 ----
_pp_flat() {
  # 外部工具自己的诊断**不算**库的行为：sha256sum 的报错措辞各家不同
  # （GNU 说 "No such file or directory"，busybox 说 "can't open"）
  # ⇒ 过滤掉，只比库自己的输出与退出码。
  _pp_flat_v=$(grep -v -e '^sha256sum:' -e '^shasum:' "$1" 2>/dev/null | tr '\n' '|')
  case "$_pp_flat_v" in
    *'|') _pp_flat_v=${_pp_flat_v%|} ;;
  esac
  # 把本次运行的临时目录路径抹成 <TMP>：两次运行的路径不同，不抹就永远对不上
  # fs_tmpdir 的输出按 UID+进程号命名 ⇒ 两次运行的进程号也不同 ⇒ 一并抹掉
  # .part.<pid> 里的进程号两次运行不同 ⇒ 一并抹掉（否则是假分叉）
  printf '%s' "$_pp_flat_v" | sed -e "s|$_pp_tmp|<TMP>|g" -e "s|/shellkit-[0-9][0-9]*-[0-9][0-9]*|<TMPDIR>|g" -e "s|\.part\.[0-9][0-9]*|.part.<PID>|g"
}

_pp_run() {
  _pp_name=$1
  # 每个用例用**自己的**输出文件：一个用例把临时目录删掉，不会连累后面的用例
  (eval "_pp_case_$_pp_name") >"$_pp_tmp/out.$_pp_name" 2>"$_pp_tmp/err.$_pp_name"
  _pp_rc=$?
  printf '%s\t%s\t%s\t%s\n' "$_pp_name" "$_pp_rc" \
    "$(_pp_flat "$_pp_tmp/out.$_pp_name")" "$(_pp_flat "$_pp_tmp/err.$_pp_name")"
}

# ================== 用例（全部按主库口径写） ==================

# ---- die / fail：主库是「先退出码，后消息」----
_pp_case_die_code() { die 3 "boom"; }
_pp_case_die_msg_only() { die "boom"; }
_pp_case_die_code_zero() { die 0 "bye"; }
_pp_case_fail_code() { fail 3 "boom"; }
_pp_case_fail_msg_only() { fail "boom"; }
_pp_case_fail_noargs() { fail; }

# ---- 日志：主库收**全部**参数；OK 的标签是 " OK "（带空格）----
_pp_case_log_info_multi() { log_info "a" "b"; }
_pp_case_log_ok() { log_ok "done"; }
_pp_case_log_warn() { log_warn "careful"; }
_pp_case_log_error() { log_error "bad"; }
_pp_case_log_error_errmsg() {
  log_error "bad"
  printf 'errmsg=%s\n' "${SK_ERRMSG:-<unset>}"
}
_pp_case_log_section() { log_section "Title"; }

# ---- status：人类/机器两种模式、转义、缺参 ----
_pp_case_status_emit_human() { status_emit running "Service is up"; }
_pp_case_status_emit_escape() { status_emit running 'a\nb'; }
_pp_case_status_emit_noargs() { status_emit; }
_pp_case_status_emit_machine() {
  SHELLKIT_STATUS_MODE=machine
  export SHELLKIT_STATUS_MODE
  status_emit running "x"
}
_pp_case_status_state_valid_ok() { status_state_valid installed; }
_pp_case_status_state_valid_bad() { status_state_valid bogus; }
_pp_case_status_version_machine() {
  SHELLKIT_STATUS_MODE=machine
  export SHELLKIT_STATUS_MODE
  status_version 1.2.3
}

# ---- 清理栈：登记的**命令与参数**必须完整 ----
_pp_case_trap_push_noargs() { trap_push; }
_pp_case_trap_push_args() {
  trap_push echo hello
  trap_install
}
_pp_case_trap_push_order() {
  trap_push "echo A"
  trap_push "echo B"
  trap_install
}

# ---- fs ----
_pp_case_fs_ensure_dir_noargs() { fs_ensure_dir; }
_pp_case_fs_ensure_dir_ok() { fs_ensure_dir "$_pp_tmp/d"; }

# ---- net ----
_pp_case_net_sha256_missing() { net_sha256 "$_pp_tmp/nope"; }
_pp_case_net_verify_empty() { net_verify "$_pp_tmp/known" ""; }
_pp_case_net_verify_missing() { net_verify "$_pp_tmp/nope" "deadbeef"; }

# ---- conf ----
_pp_case_conf_get_any_one_arg() { conf_get_any SK_PARITY_PROBE_KEY; }
_pp_case_conf_get_any_bad_key() { conf_get_any "bad-key" "dflt"; }

# ---- os / 前置检查：同名同义；id() 函数注入让 root 判定在任何机器上都可判 ----
# 为什么是函数不是 PATH 假 id（2026-11-22 CI 实证）：PATH 里的假 id 在
# busybox-static（applet 解析优先于 PATH）上被内置 id 盖掉 ⇒ busybox 腿
# 永远 notroot、sh 腿 root ⇒ 对拍必红。POSIX 命令解析顺序是
# 函数 → 内置/applet → PATH，函数在三处都赢；且 os_is_root 的
# $(id -u) 是命令替换（子 shell），子 shell 继承函数定义。
_pp_case_os_name_ok() { os_name; }
_pp_case_os_arch_ok() { os_arch; }
_pp_case_os_is_root_as_root() {
  id() { printf '0\n'; }
  if os_is_root; then printf 'root'; else printf 'notroot'; fi
}
_pp_case_os_is_root_as_user() {
  id() { printf '1000\n'; }
  if os_is_root; then printf 'root'; else printf 'notroot'; fi
}
_pp_case_os_has_cmd_present() { os_has_cmd sh; }
_pp_case_os_has_cmd_missing() { os_has_cmd shellkit-no-such-cmd-xyz; }
_pp_case_os_has_cmd_noargs() { os_has_cmd; }
_pp_case_require_cmd_present() { require_cmd sh; }
_pp_case_require_cmd_missing() { require_cmd shellkit-no-such-cmd-xyz; }
_pp_case_require_cmd_noargs() { require_cmd; }

# ---- fs：原子写 / 幂等追加 / 标记块 / 软链 / 临时目录 ----
_pp_case_fs_atomic_write_ok() {
  fs_atomic_write "$_pp_tmp/aw.txt" "hello" && cat "$_pp_tmp/aw.txt"
}
_pp_case_fs_atomic_write_mode() {
  fs_atomic_write "$_pp_tmp/aw2.txt" "x" 644 && ls -l "$_pp_tmp/aw2.txt" | cut -c1-10
}
_pp_case_fs_atomic_write_noargs() { fs_atomic_write; }
_pp_case_fs_atomic_write_one_arg() { fs_atomic_write "$_pp_tmp/aw3.txt"; }
_pp_case_fs_atomic_copy_ok() {
  printf 'payload\n' >"$_pp_tmp/src.txt"
  fs_atomic_copy "$_pp_tmp/src.txt" "$_pp_tmp/dst.txt" && cat "$_pp_tmp/dst.txt"
}
_pp_case_fs_atomic_copy_missing() { fs_atomic_copy "$_pp_tmp/nope.txt" "$_pp_tmp/dst2.txt"; }
_pp_case_fs_atomic_copy_noargs() { fs_atomic_copy; }
_pp_case_fs_ensure_line_ok() {
  fs_ensure_line "$_pp_tmp/lines1.txt" "alpha" && cat "$_pp_tmp/lines1.txt"
}
_pp_case_fs_ensure_line_idempotent() {
  fs_ensure_line "$_pp_tmp/lines2.txt" "alpha"
  fs_ensure_line "$_pp_tmp/lines2.txt" "alpha"
  cat "$_pp_tmp/lines2.txt"
}
_pp_case_fs_ensure_line_append() {
  printf 'first\n' >"$_pp_tmp/lines3.txt"
  fs_ensure_line "$_pp_tmp/lines3.txt" "second" && cat "$_pp_tmp/lines3.txt"
}
_pp_case_fs_ensure_line_empty() { fs_ensure_line "$_pp_tmp/lines4.txt" ""; }
_pp_case_fs_ensure_line_newline() {
  fs_ensure_line "$_pp_tmp/lines5.txt" "a
b"
}
_pp_case_fs_ensure_line_noargs() { fs_ensure_line; }
_pp_case_fs_ensure_block_ok() {
  fs_ensure_block "$_pp_tmp/blk1.txt" "#BEGIN" "#END" "inside" && cat "$_pp_tmp/blk1.txt"
}
_pp_case_fs_ensure_block_replace() {
  printf '#BEGIN\nold\n#END\n' >"$_pp_tmp/blk2.txt"
  fs_ensure_block "$_pp_tmp/blk2.txt" "#BEGIN" "#END" "new" && cat "$_pp_tmp/blk2.txt"
}
_pp_case_fs_ensure_block_same_marker() { fs_ensure_block "$_pp_tmp/blk3.txt" "#X" "#X" "c"; }
_pp_case_fs_ensure_block_noargs() { fs_ensure_block; }
_pp_case_fs_ensure_symlink_ok() {
  printf 'x\n' >"$_pp_tmp/target.txt"
  fs_ensure_symlink "$_pp_tmp/target.txt" "$_pp_tmp/link1" && readlink "$_pp_tmp/link1" && cat "$_pp_tmp/link1"
}
_pp_case_fs_ensure_symlink_idempotent() {
  printf 'x\n' >"$_pp_tmp/target2.txt"
  fs_ensure_symlink "$_pp_tmp/target2.txt" "$_pp_tmp/link2"
  fs_ensure_symlink "$_pp_tmp/target2.txt" "$_pp_tmp/link2" && readlink "$_pp_tmp/link2"
}
_pp_case_fs_ensure_symlink_refuse() {
  printf 'keep\n' >"$_pp_tmp/plain.txt"
  fs_ensure_symlink "$_pp_tmp/target3.txt" "$_pp_tmp/plain.txt"
  cat "$_pp_tmp/plain.txt"
}
_pp_case_fs_tmpdir_ok() { fs_tmpdir; }

# ---- str：原地改写（eval 写回）/ 返回码型匹配 ----
_pp_case_str_trim_ok() {
  _pp_v='  padded  '
  str_trim _pp_v
  printf '[%s]\n' "$_pp_v"
}
_pp_case_str_trim_tab() {
  _pp_v='	tab	'
  str_trim _pp_v
  printf '[%s]\n' "$_pp_v"
}
_pp_case_str_trim_empty() {
  _pp_v='   '
  str_trim _pp_v
  printf '[%s]\n' "$_pp_v"
}
_pp_case_str_trim_reserved() {
  __out='x'
  str_trim __out
}
_pp_case_str_trim_badname() { str_trim 1abc; }
_pp_case_str_trim_noargs() { str_trim; }
_pp_case_str_lower_ok() {
  _pp_v='MiXeD Case'
  str_lower _pp_v
  printf '%s\n' "$_pp_v"
}
_pp_case_str_lower_dollar() {
  _pp_v='a$b`c'
  str_lower _pp_v
  printf '%s\n' "$_pp_v"
}
_pp_case_str_lower_trailing_newline() {
  _pp_v='AB
'
  str_lower _pp_v
  printf '%s\n' "$_pp_v" | wc -c
}
_pp_case_str_upper_ok() {
  _pp_v='MiXeD Case'
  str_upper _pp_v
  printf '%s\n' "$_pp_v"
}
_pp_case_str_contains_true() { str_contains 'hello world' 'lo wo'; }
_pp_case_str_contains_false() { str_contains 'hello world' 'zzz'; }
_pp_case_str_contains_empty() { str_contains 'hello world' ''; }
_pp_case_str_starts_with_true() { str_starts_with 'hello world' 'hello'; }
_pp_case_str_starts_with_false() { str_starts_with 'hello world' 'world'; }
_pp_case_str_starts_with_empty() { str_starts_with 'hello world' ''; }
_pp_case_str_ends_with_true() { str_ends_with 'hello world' 'world'; }
_pp_case_str_ends_with_false() { str_ends_with 'hello world' 'hello'; }
_pp_case_str_ends_with_empty() { str_ends_with 'hello world' ''; }
_pp_case_str_repeat_ok() {
  _pp_v=''
  str_repeat _pp_v 3 'ab'
  printf '%s\n' "$_pp_v"
}
_pp_case_str_repeat_zero() {
  _pp_v=''
  str_repeat _pp_v 0 'ab'
  printf '[%s]\n' "$_pp_v"
}
_pp_case_str_repeat_badcount() { str_repeat _pp_v x 'ab'; }

# ---- validate：失败原因写进 SK_VALIDATE_ERR（与主库同名同义）----
_pp_case_validate_not_empty_ok() {
  validate_not_empty "x"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_not_empty_empty() {
  validate_not_empty ""
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_single_line_ok() {
  validate_single_line "plain value"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_single_line_newline() {
  _pp_v=$(printf 'a\nb')
  validate_single_line "$_pp_v"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_single_line_cr() {
  _pp_v=$(printf 'a\rb')
  validate_single_line "$_pp_v"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_key_ok() {
  validate_key "my_key_1"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_key_bad() {
  validate_key "1bad-key"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_port_ok() {
  validate_port 8080
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_port_zero() {
  validate_port 0
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_port_nonnum() {
  validate_port "80a"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_ip_ok() {
  validate_ip "192.168.1.1"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_ip_max() {
  validate_ip "255.255.255.255"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_ip_bad() {
  validate_ip "256.1.1.1"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_ip_leading_zero() {
  validate_ip "010.1.1.1"
  validate_ip "01.1.1.1"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_abs_path_ok() {
  validate_abs_path "/etc/thing"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_abs_path_relative() {
  validate_abs_path "etc/thing"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_url_ok() {
  validate_url "https://example.com/path"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_url_bad() {
  validate_url "ftp://example.com"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_url_no_host() {
  validate_url "https://"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_enum_ok() {
  validate_enum "b" "a|b|c"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}
_pp_case_validate_enum_bad() {
  validate_enum "z" "a|b|c"
  printf 'rc=%s err=[%s]\n' "$?" "$SK_VALIDATE_ERR"
}

# ---- 状态输出 / 版本比较 / 日志级别 / 下载 ----
_pp_case_status_is_machine_human() {
  status_is_machine
}
_pp_case_status_is_machine_machine() {
  SHELLKIT_STATUS_MODE=machine
  export SHELLKIT_STATUS_MODE
  status_is_machine
}
_pp_case_status_extra_machine() {
  SHELLKIT_STATUS_MODE=machine
  export SHELLKIT_STATUS_MODE
  status_extra "key=value"
}
_pp_case_ver_eq_same() { ver_eq 1.2.3 1.2.3; }
_pp_case_ver_eq_diff() { ver_eq 1.2.3 1.2.4; }
_pp_case_ver_gt_greater() { ver_gt 2.0.0 1.9.9; }
_pp_case_ver_gt_smaller() { ver_gt 1.0.0 2.0.0; }
_pp_case_ver_lt_less() { ver_lt 1.0.0 2.0.0; }
_pp_case_ver_lt_greater() { ver_lt 2.0.0 1.0.0; }
_pp_case_log_debug_off() { log_debug "quiet"; }
_pp_case_log_debug_on() {
  SHELLKIT_LOG_LEVEL=debug
  export SHELLKIT_LOG_LEVEL
  log_debug "loud"
}
# fs_ensure_file 是**只有 POSIX 子集有**的函数（主库没有）⇒ 不进对拍
# （对拍的两边必须都有同一个函数才谈得上「同名同义」）。
# net_download 与主库的语义有**已声明的差异**（见 capabilities.tsv 的理由列）
# ⇒ 它的判据在 tests/posix_smoke.sh（设备侧绝对期望），不进对拍。

# ---- tr 不认 POSIX 字符类时（某些 busybox 构建）仍要转得动 ----
# 为什么要有这条：某些 busybox 构建的 tr 不认 POSIX 字符类 ⇒
# tr '[:upper:]' '[:lower:]' 把方括号当成 8 个字面字符 ⇒ 字母原样不动
# ⇒ 「转了但没转」的静默失效。设备侧更隐蔽：busybox ash 以 standalone 模式
# 跑时用的是 busybox 自带的 tr（不走 PATH）⇒ 普通 runner 上永远看不到。
_pp_case_str_lower_classless_tr() {
  sh "$_pp_root/tests/lib/classless_tr.sh" "$_pp_tmp/stub" || return 1
  PATH="$_pp_tmp/stub:$PATH" "$_pp_self_shell" -c '
    . "$1"
    v="MiXeD Case"
    str_lower v
    printf "%s" "$v"
  ' _ "$_pp_self_lib" 2>/dev/null
}
_pp_case_str_upper_classless_tr() {
  sh "$_pp_root/tests/lib/classless_tr.sh" "$_pp_tmp/stub" || return 1
  PATH="$_pp_tmp/stub:$PATH" "$_pp_self_shell" -c '
    . "$1"
    v="MiXeD Case"
    str_upper v
    printf "%s" "$v"
  ' _ "$_pp_self_lib" 2>/dev/null
}

# ---- net_download：与主库同名同义（缓存复用 / 四个退出码）----
_pp_case_net_download_ok() {
  printf 'hello\n' >"$_pp_tmp/dl-src.txt"
  net_download "file://$_pp_tmp/dl-src.txt" "$_pp_tmp/dl-dst.txt" && cat "$_pp_tmp/dl-dst.txt"
}
_pp_case_net_download_cached() {
  printf 'hello\n' >"$_pp_tmp/dl-src2.txt"
  printf 'cached\n' >"$_pp_tmp/dl-dst2.txt"
  net_download "file://$_pp_tmp/dl-src2.txt" "$_pp_tmp/dl-dst2.txt" && cat "$_pp_tmp/dl-dst2.txt"
}
_pp_case_net_download_badsum() {
  printf 'hello\n' >"$_pp_tmp/dl-src3.txt"
  net_download "file://$_pp_tmp/dl-src3.txt" "$_pp_tmp/dl-dst3.txt" "0000000000000000000000000000000000000000000000000000000000000000"
}
_pp_case_net_download_noargs() { net_download; }
_pp_case_net_download_no_tools() {
  # 「没有 curl / wget」⇒ 走前置条件不满足（退 3）。
  # 不能只清空 PATH：**busybox ash 以 standalone 模式跑时，wget 是内置 applet**，
  # PATH 里什么都不放，command -v wget 照样找到它（CI 的 busybox 解释器对拍实测抓到）。
  # 在子 shell 里拦截 command -v curl/wget ⇒ dash / busybox ash / bash 三处一致。
  (
    command() {
      if [ "${1:-}" = "-v" ]; then
        case "${2:-}" in
          curl | wget) return 1 ;;
        esac
        type "$2"
        return $?
      fi
      # 参数是原样 "$@"（未拼成字符串），仅作非 -v 调用的兜底
      # shellcheck disable=SC2294
      eval "$@"
    }
    net_download "https://example.invalid/x" "$_pp_tmp/nt-dst"
  )
}

# ---- conf：取值链 / dotenv / 写回一致性 / 配置层 ----
# 这些变量由被 source 的库（主库或 POSIX 子集）读写 ⇒ shellcheck 单文件看不到使用点
# shellcheck disable=SC2034
_pp_conf_reset() {
  SK_CONF_FILE=""
  SK_CONF_FORMAT="auto"
  SK_CONF_N=0
  _sp_ci_i=0
  while [ "$_sp_ci_i" -lt 16 ]; do
    unset "SK_CONF_KEY_${_sp_ci_i}" "SK_CONF_VAL_${_sp_ci_i}"
    _sp_ci_i=$((_sp_ci_i + 1))
  done
}
_pp_inode() {
  if stat -f '%i' "$1" >/dev/null 2>&1; then
    stat -f '%i' "$1"
  else
    stat -c '%i' "$1"
  fi
}

_pp_case_conf_get_before_init() {
  _pp_conf_reset
  conf_get ANY_KEY fallback
}
_pp_case_conf_init_and_file() {
  _pp_conf_reset
  printf 'A=1\n' >"$_pp_tmp/cf1.conf"
  conf_init "$_pp_tmp/cf1.conf"
  conf_file
  conf_format
}
_pp_case_conf_init_dotenv() {
  _pp_conf_reset
  printf 'APP_NAME="demo app"\n' >"$_pp_tmp/cf2.env"
  conf_init "$_pp_tmp/cf2.env" --format dotenv
  conf_get APP_NAME
  conf_format
}
_pp_case_conf_init_bad_format() {
  _pp_conf_reset
  conf_init "$_pp_tmp/cf3.env" --format yaml
}
_pp_case_conf_init_noargs() {
  _pp_conf_reset
  conf_init
}
_pp_case_conf_set_get() {
  _pp_conf_reset
  conf_init "$_pp_tmp/cf4.conf"
  conf_set DB_HOST "127.0.0.1"
  conf_get DB_HOST
}
_pp_case_conf_set_noop() {
  _pp_conf_reset
  conf_init "$_pp_tmp/cf5.conf"
  conf_set DB_HOST "10.0.0.1"
  _pp_i1=$(_pp_inode "$_pp_tmp/cf5.conf")
  conf_set DB_HOST "10.0.0.1"
  _pp_i2=$(_pp_inode "$_pp_tmp/cf5.conf")
  [ "$_pp_i1" = "$_pp_i2" ] && printf 'same-inode\n' || printf 'changed-inode\n'
}
_pp_case_conf_set_bad_key() {
  _pp_conf_reset
  conf_init "$_pp_tmp/cf6.conf"
  conf_set "BAD-KEY" "v"
}
_pp_case_conf_set_multiline() {
  _pp_conf_reset
  conf_init "$_pp_tmp/cf7.conf"
  conf_set "GOOD_KEY" "$(printf 'a\nb')"
}
_pp_case_conf_set_uninit() {
  _pp_conf_reset
  conf_set "GOOD_KEY" "v"
}
_pp_case_conf_has_present() {
  _pp_conf_reset
  conf_init "$_pp_tmp/cf8.conf"
  conf_set "KEY" "val"
  conf_has KEY
}
_pp_case_conf_has_missing() {
  _pp_conf_reset
  conf_init "$_pp_tmp/cf9.conf"
  conf_has MISSING_KEY
}
_pp_case_conf_has_bad_key() {
  _pp_conf_reset
  conf_has "BAD-KEY"
}
_pp_case_conf_get_any_env() {
  _pp_conf_reset
  # shellcheck disable=SC2034
  SK_PARITY_KEY="from-env"
  conf_get_any SK_PARITY_KEY "fallback"
}
_pp_case_conf_get_any_digit() {
  _pp_conf_reset
  conf_get_any 1BAD dflt
}
_pp_case_conf_load_dotenv() {
  _pp_conf_reset
  cat >"$_pp_tmp/ce1.env" <<'EOF'
# a comment
PLAIN=value
QUOTED="double quoted"
SQUOTED='single quoted'
EXPORTED=exported value
EMPTY=
invalid line here
EOF
  conf_load_dotenv "$_pp_tmp/ce1.env" 2>/dev/null
  conf_get PLAIN
  conf_get QUOTED
  conf_get SQUOTED
  conf_get EXPORTED
  conf_get EMPTY
  conf_has EMPTY
}
_pp_case_conf_load_dotenv_missing() {
  _pp_conf_reset
  conf_load_dotenv "$_pp_tmp/missing.env"
}
_pp_case_conf_source() {
  _pp_conf_reset
  printf 'EXPORTED_KEY=exported_value\n' >"$_pp_tmp/cs1.env"
  conf_source "$_pp_tmp/cs1.env" >/dev/null 2>&1
  printf '%s\n' "$EXPORTED_KEY"
}
_pp_case_conf_disable() {
  _pp_conf_reset
  conf_init "$_pp_tmp/cd1.conf"
  conf_set "DB_PORT" "3306"
  conf_disable "DB_PORT"
  conf_has "DB_PORT"
  cat "$_pp_tmp/cd1.conf"
}
_pp_case_conf_unset() {
  _pp_conf_reset
  conf_init "$_pp_tmp/cu1.conf"
  conf_set "TEMP_KEY" "x"
  conf_unset "TEMP_KEY"
  conf_has "TEMP_KEY"
  cat "$_pp_tmp/cu1.conf"
}
_pp_case_conf_keys() {
  _pp_conf_reset
  conf_init "$_pp_tmp/ck1.conf"
  conf_set "A1" "1"
  conf_set "A2" "2"
  conf_keys
}
_pp_case_conf_layer_multi() {
  _pp_conf_reset
  printf 'A=1\nB=2\nC=3\n' >"$_pp_tmp/cm1.env"
  conf_load_dotenv "$_pp_tmp/cm1.env"
  conf_unset "B"
  conf_keys
  conf_get "A"
  conf_get "C"
}
_pp_case_conf_set_after_load() {
  _pp_conf_reset
  printf 'A=1\n' >"$_pp_tmp/csl.env"
  conf_init "$_pp_tmp/csl.env"
  conf_load_dotenv "$_pp_tmp/csl.env"
  conf_set A 2
  conf_get A
}
_pp_case_conf_set_export() {
  _pp_conf_reset
  printf 'export W_TOKEN=old-secret\n' >"$_pp_tmp/cwe.env"
  conf_init "$_pp_tmp/cwe.env" --format dotenv
  conf_set W_TOKEN new-secret
  cat "$_pp_tmp/cwe.env"
}
_pp_case_conf_unset_export() {
  _pp_conf_reset
  printf 'export W_TOKEN=old-secret\nW_PLAIN=plain-value\n' >"$_pp_tmp/cwu.env"
  conf_init "$_pp_tmp/cwu.env" --format dotenv
  conf_unset W_TOKEN
  cat "$_pp_tmp/cwu.env"
}
_pp_case_conf_set_quoted() {
  _pp_conf_reset
  printf 'Q_ONE="quoted value"\n' >"$_pp_tmp/cq.env"
  conf_init "$_pp_tmp/cq.env" --format dotenv
  conf_set Q_ONE "other value"
  conf_get Q_ONE
}
_pp_case_conf_set_trailing_space() {
  _pp_conf_reset
  printf 'W_SPACED=plain\n' >"$_pp_tmp/cws.env"
  conf_init "$_pp_tmp/cws.env" --format dotenv
  conf_set W_SPACED "trailing "
  conf_get W_SPACED
}
_pp_case_conf_set_duplicate() {
  _pp_conf_reset
  printf 'DUP=one\nDUP=two\n' >"$_pp_tmp/cdup.conf"
  conf_init "$_pp_tmp/cdup.conf"
  conf_set DUP three
  cat "$_pp_tmp/cdup.conf"
}
_pp_case_conf_env_shape() {
  _pp_conf_reset
  printf 'Q_KEY="quoted"\n' >"$_pp_tmp/cshape.env"
  conf_init "$_pp_tmp/cshape.env" --format env
  conf_get Q_KEY
}
_pp_case_conf_init_strict_warn() {
  _pp_conf_reset
  printf 'GOOD=1\nBAD-KEY=2\n' >"$_pp_tmp/cwarn.env"
  conf_init "$_pp_tmp/cwarn.env" --format env
  conf_get GOOD
}

# ---- os：os-release 解析 / 发行版族 / 桌面环境 ----
_pp_case_os_release_quoted() {
  cat >"$_pp_tmp/os1" <<'EOF'
ID="Ubuntu"
ID_LIKE=debian
PRETTY_NAME="Ubuntu 24.04 LTS"
EOF
  os_release_field ID "$_pp_tmp/os1"
  os_release_field PRETTY_NAME "$_pp_tmp/os1"
  os_release_field NAME "$_pp_tmp/os1"
}
_pp_case_os_release_inner_quote() {
  printf 'X="a\"b"\n' >"$_pp_tmp/os2"
  os_release_field X "$_pp_tmp/os2"
}
_pp_case_os_release_missing_file() { os_release_field ID "$_pp_tmp/no-such-os-release"; }
_pp_case_os_release_noargs() { os_release_field; }
_pp_case_os_distro_id_upper() {
  printf 'ID=OpenEuler\n' >"$_pp_tmp/os3"
  os_distro_id "$_pp_tmp/os3"
}
_pp_case_os_distro_name_fallback() {
  printf 'ID=kylin\nNAME=Kylin Linux\n' >"$_pp_tmp/os4"
  os_distro_name "$_pp_tmp/os4"
}
_pp_case_os_distro_family_debian() {
  printf 'ID=kylin\nID_LIKE="ubuntu debian"\n' >"$_pp_tmp/os5"
  os_distro_family "$_pp_tmp/os5"
}
_pp_case_os_distro_family_rhel() {
  printf 'ID=openEuler\n' >"$_pp_tmp/os6"
  os_distro_family "$_pp_tmp/os6"
}
_pp_case_os_distro_family_kylin_unknown() {
  printf 'ID=kylin\n' >"$_pp_tmp/os7"
  os_distro_family "$_pp_tmp/os7"
}
_pp_case_os_desktop_env_none() {
  (
    unset XDG_CURRENT_DESKTOP XDG_SESSION_DESKTOP DESKTOP_SESSION
    os_desktop_env
    os_is_desktop
  )
}
_pp_case_os_desktop_env_priority() {
  (
    XDG_CURRENT_DESKTOP="GNOME:UKUI"
    export XDG_CURRENT_DESKTOP
    os_desktop_env
    os_is_desktop
  )
}

# ---- fs：备份轮转 / 临时目录初始化与清理 ----
_pp_case_fs_backup_rotate() {
  printf 'v1\n' >"$_pp_tmp/bk1.txt"
  fs_backup "$_pp_tmp/bk1.txt" 2
  printf 'v2\n' >"$_pp_tmp/bk1.txt"
  fs_backup "$_pp_tmp/bk1.txt" 2
  printf 'v3\n' >"$_pp_tmp/bk1.txt"
  fs_backup "$_pp_tmp/bk1.txt" 2
  _pp_n=0
  for _pp_f in "$_pp_tmp"/bk1.txt.bak.*; do
    [ -e "$_pp_f" ] && _pp_n=$((_pp_n + 1))
  done
  printf 'count=%s\n' "$_pp_n"
  cat "$_pp_tmp"/bk1.txt.bak.*
}
_pp_case_fs_backup_ignore_tmp() {
  printf 'v1\n' >"$_pp_tmp/bk2.txt"
  : >"$_pp_tmp/bk2.txt.bak.20990101000000.1.tmp.ABCDEF"
  fs_backup "$_pp_tmp/bk2.txt" 1
  _pp_n=0
  for _pp_f in "$_pp_tmp"/bk2.txt.bak.*; do
    case "$_pp_f" in *.tmp.??????) continue ;; esac
    [ -e "$_pp_f" ] && _pp_n=$((_pp_n + 1))
  done
  printf 'real_backups=%s\n' "$_pp_n"
}
_pp_case_fs_backup_bad_keep() { fs_backup "$_pp_tmp/bk1.txt" abc; }
_pp_case_fs_backup_noargs() { fs_backup; }
_pp_case_fs_backup_missing() { fs_backup "$_pp_tmp/no-such-file" 2; }
_pp_case_fs_tmp_init_cleanup() {
  mkdir -p "$_pp_tmp/troot"
  (
    TMPDIR="$_pp_tmp/troot"
    export TMPDIR
    fs_tmp_init
    [ -d "$SK_TMPDIR" ] && printf 'created\n'
  )
  _pp_left=0
  for _pp_d in "$_pp_tmp/troot"/shellkit-*; do
    [ -d "$_pp_d" ] && _pp_left=1
  done
  if [ "$_pp_left" = "0" ]; then printf 'cleaned\n'; else printf 'leaked\n'; fi
}

# ---- validate_version：与主库 ERE 同一判定集合 ----
_pp_case_validate_version_ok() {
  for _pp_v in 1 1.2 1.2.3 v1.2.3 1.2.3-rc.1 1+build 1.2.3.4; do
    validate_version "$_pp_v" && printf '%s ' "$_pp_v"
  done
  printf '\n'
}
_pp_case_validate_version_quirks() {
  for _pp_v in 1.2a 1.2.3- 1..2 1-.. 1.-a 1-- 1+build; do
    validate_version "$_pp_v" && printf '%s ' "$_pp_v"
  done
  printf '\n'
}
_pp_case_validate_version_bad() {
  _pp_rc=0
  for _pp_v in "" "V1.2.3" "1a" "1-" "1_" "1.2.3-rc.1+build" "x.y.z" "1++"; do
    validate_version "$_pp_v" 2>/dev/null || _pp_rc=$((_pp_rc + 1))
  done
  printf 'rejected=%s last_err=[%s]\n' "$_pp_rc" "$SK_VALIDATE_ERR"
}

# ---- lock：同名同义（占用退 3 / 名字校验 / 空 pid 不删 / lock_held）----
_pp_case_lock_acquire_ok() {
  SHELLKIT_LOCK_DIR="$_pp_tmp/lk1"
  export SHELLKIT_LOCK_DIR
  mkdir -p "$SHELLKIT_LOCK_DIR"
  lock_acquire demo
  if [ "$(lock_held demo)" = "$$" ]; then printf 'self\n'; else printf 'other\n'; fi
  lock_release demo
}
_pp_case_lock_acquire_busy() {
  SHELLKIT_LOCK_DIR="$_pp_tmp/lk2"
  export SHELLKIT_LOCK_DIR
  mkdir -p "$SHELLKIT_LOCK_DIR"
  lock_acquire demo
  lock_acquire demo
}
_pp_case_lock_acquire_badname() { lock_acquire "../evil"; }
_pp_case_lock_acquire_noargs() { lock_acquire; }
_pp_case_lock_held_free() {
  SHELLKIT_LOCK_DIR="$_pp_tmp/lk3"
  export SHELLKIT_LOCK_DIR
  mkdir -p "$SHELLKIT_LOCK_DIR"
  lock_held demo
}
_pp_case_lock_held_badname() { lock_held "../evil"; }
_pp_case_lock_release_badname() { lock_release "../evil"; }
_pp_case_lock_release_other() {
  SHELLKIT_LOCK_DIR="$_pp_tmp/lk4"
  export SHELLKIT_LOCK_DIR
  mkdir -p "$SHELLKIT_LOCK_DIR"
  lock_acquire demo
  printf '1\n' >"$_pp_tmp/lk4/shellkit-demo.lock/pid"
  lock_release demo
  _pp_rc=$?
  [ -d "$_pp_tmp/lk4/shellkit-demo.lock" ] && printf 'kept\n'
  return "$_pp_rc"
}
_pp_case_lock_release_empty_pid() {
  SHELLKIT_LOCK_DIR="$_pp_tmp/lk5"
  export SHELLKIT_LOCK_DIR
  mkdir -p "$SHELLKIT_LOCK_DIR"
  lock_acquire demo
  : >"$_pp_tmp/lk5/shellkit-demo.lock/pid"
  lock_release demo
  _pp_rc=$?
  [ -d "$_pp_tmp/lk5/shellkit-demo.lock" ] && printf 'kept\n'
  return "$_pp_rc"
}

# ---- 清理栈管理：LIFO / pop / list / cleanup 幂等与容错 ----
_pp_case_trap_pop_lifo() {
  trap_push 'echo a'
  trap_push 'echo b'
  trap_pop
  trap_cleanup
}
_pp_case_trap_pop_empty() {
  trap_pop
  trap_list
}
_pp_case_trap_list_order() {
  trap_push 'echo a'
  trap_push 'echo b'
  trap_list
}
_pp_case_trap_cleanup_lifo() {
  trap_push 'echo one'
  trap_push 'echo two'
  trap_push 'echo three'
  trap_cleanup
}
_pp_case_trap_cleanup_idempotent() {
  trap_push 'echo once'
  trap_cleanup
  trap_cleanup
}
_pp_case_trap_cleanup_survives_failure() {
  trap_push 'echo survived'
  trap_push 'false'
  trap_cleanup
}
_pp_case_trap_push_empty() {
  trap_push ""
  trap_list
  trap_cleanup
}

# ---- 前置条件：require_root / require_file ----
_pp_case_require_root_as_root() {
  id() { printf '0\n'; }
  require_root
}
_pp_case_require_root_as_user() {
  id() { printf '1000\n'; }
  require_root
}
_pp_case_require_file_ok() {
  printf 'x\n' >"$_pp_tmp/rf1"
  require_file "$_pp_tmp/rf1" "$_pp_tmp/rf1"
}
_pp_case_require_file_missing() { require_file "$_pp_tmp/rf1" "$_pp_tmp/no-such-file"; }
_pp_case_require_file_noargs() { require_file; }

for _pp_name in \
  die_code die_msg_only die_code_zero \
  fail_code fail_msg_only fail_noargs \
  log_info_multi log_ok log_warn log_error log_error_errmsg log_section \
  status_emit_human status_emit_escape status_emit_noargs status_emit_machine \
  status_state_valid_ok status_state_valid_bad status_version_machine \
  trap_push_noargs trap_push_args trap_push_order \
  fs_ensure_dir_noargs fs_ensure_dir_ok \
  net_sha256_missing net_verify_empty net_verify_missing \
  conf_get_any_one_arg conf_get_any_bad_key \
  os_name_ok os_arch_ok os_is_root_as_root os_is_root_as_user \
  os_has_cmd_present os_has_cmd_missing os_has_cmd_noargs \
  require_cmd_present require_cmd_missing require_cmd_noargs \
  fs_atomic_write_ok fs_atomic_write_mode fs_atomic_write_noargs fs_atomic_write_one_arg \
  fs_atomic_copy_ok fs_atomic_copy_missing fs_atomic_copy_noargs \
  fs_ensure_line_ok fs_ensure_line_idempotent fs_ensure_line_append fs_ensure_line_empty \
  fs_ensure_line_newline fs_ensure_line_noargs \
  fs_ensure_block_ok fs_ensure_block_replace fs_ensure_block_same_marker fs_ensure_block_noargs \
  fs_ensure_symlink_ok fs_ensure_symlink_idempotent fs_ensure_symlink_refuse \
  fs_tmpdir_ok \
  str_trim_ok str_trim_tab str_trim_empty str_trim_reserved str_trim_badname str_trim_noargs \
  str_lower_ok str_lower_dollar str_lower_trailing_newline str_upper_ok \
  str_contains_true str_contains_false str_contains_empty \
  str_starts_with_true str_starts_with_false str_starts_with_empty \
  str_ends_with_true str_ends_with_false str_ends_with_empty \
  str_repeat_ok str_repeat_zero str_repeat_badcount \
  validate_not_empty_ok validate_not_empty_empty \
  validate_single_line_ok validate_single_line_newline validate_single_line_cr \
  validate_key_ok validate_key_bad \
  validate_port_ok validate_port_zero validate_port_nonnum \
  validate_ip_ok validate_ip_max validate_ip_bad validate_ip_leading_zero \
  validate_abs_path_ok validate_abs_path_relative \
  validate_url_ok validate_url_bad validate_url_no_host \
  validate_enum_ok validate_enum_bad \
  status_is_machine_human status_is_machine_machine status_extra_machine \
  ver_eq_same ver_eq_diff ver_gt_greater ver_gt_smaller ver_lt_less ver_lt_greater \
  log_debug_off log_debug_on \
  str_lower_classless_tr str_upper_classless_tr \
  net_download_ok net_download_cached net_download_badsum net_download_noargs \
  net_download_no_tools \
  conf_get_before_init conf_init_and_file conf_init_dotenv conf_init_bad_format conf_init_noargs \
  conf_set_get conf_set_noop conf_set_bad_key conf_set_multiline conf_set_uninit \
  conf_has_present conf_has_missing conf_has_bad_key conf_get_any_env conf_get_any_digit \
  conf_load_dotenv conf_load_dotenv_missing conf_source conf_disable conf_unset \
  conf_keys conf_layer_multi conf_set_after_load conf_set_export conf_unset_export conf_set_quoted \
  conf_set_trailing_space conf_set_duplicate conf_env_shape conf_init_strict_warn \
  os_release_quoted os_release_inner_quote os_release_missing_file os_release_noargs \
  os_distro_id_upper os_distro_name_fallback \
  os_distro_family_debian os_distro_family_rhel os_distro_family_kylin_unknown \
  os_desktop_env_none os_desktop_env_priority \
  fs_backup_rotate fs_backup_ignore_tmp fs_backup_bad_keep fs_backup_noargs \
  fs_backup_missing fs_tmp_init_cleanup \
  validate_version_ok validate_version_quirks validate_version_bad \
  lock_acquire_ok lock_acquire_busy lock_acquire_badname lock_acquire_noargs \
  lock_held_free lock_held_badname lock_release_badname lock_release_other \
  lock_release_empty_pid \
  trap_pop_lifo trap_pop_empty trap_list_order trap_cleanup_lifo \
  trap_cleanup_idempotent trap_cleanup_survives_failure trap_push_empty \
  require_root_as_root require_root_as_user require_file_ok require_file_missing \
  require_file_noargs; do
  _pp_run "$_pp_name"
done
