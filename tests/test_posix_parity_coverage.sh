#!/usr/bin/env bash
# POSIX 子集的**覆盖棘轮**与**变异自证**。
#
# 一、覆盖棘轮
#   能力清单（lib/posix/capabilities.tsv）里标 yes 的每个函数，都必须
#   **有判据**。判据文件是四份：
#     tests/posix_parity.sh    同名对拍（两侧逐字比对）
#     tests/posix_semantics.sh 语义分叉（锁 / 版本比较 / 重试）
#     tests/posix_smoke.sh     设备侧绝对期望（ash 上跑）
#     tests/test_posix.sh      POSIX 侧通用用例
#   没有这条，「实现了但没对拍」是**静默**的：清单说 yes、判据里没有它，
#   两边一起漂也没人知道 —— 而 POSIX 子集的全部价值就是「设备侧跑的确实是
#   主库那套语义」。
#   本文件不设豁免名单：真要有豁免，先在这里写明「函数名 + 理由」，
#   再改断言 —— 不许静默扩大。
#
# 二、变异自证
#   把 POSIX 侧改坏 ⇒ 对拍必须出现差异。四处各挑一个**会静默失效**的写法：
#     M1 str_lower 的 tr 方向反了（大小写互换 ⇒ 界面上的名字全反）
#     M2 fs_atomic_write 不 chmod（权限不对 ⇒ 配置文件的权限悄悄变了）
#     M3 validate_ip 放宽段集合（接受前导零 ⇒ 010.1.1.1 被当成合法 IP）
#     M4 str_repeat 的计数写死（重复次数不对 ⇒ 生成的内容短了）
#     M5 配置层删除的平移起点从命中下标改成 0（删 B 丢 A）
#     M6 conf_set 写完不同步配置层（配置层盖住文件 ⇒ 读到旧值）
#   「改了实现但判据没变红」＝ 判据没有判据能力。
set -u
. "$(cd "$(dirname "$0")" && pwd)/test_helper.sh"

ROOT="$TEST_ROOT"
CAP="$ROOT/lib/posix/capabilities.tsv"
PROBE="$ROOT/tests/posix_parity.sh"
POSIX_LIB="$ROOT/lib/posix/shellkit-posix.sh"
JUDGE_FILES="tests/posix_parity.sh tests/posix_semantics.sh tests/posix_smoke.sh tests/test_posix.sh"

d="$(tmpdir)"

# ---------------------------------------------------------------------------
# 1) 覆盖棘轮
# ---------------------------------------------------------------------------
__missing=""
while IFS="$(printf '\t')" read -r __fn __has __reason; do
  [ "$__has" = "yes" ] || continue
  [ -n "$__fn" ] || continue
  __found=0
  for __jf in $JUDGE_FILES; do
    if grep -q -- "$__fn" "$ROOT/$__jf" 2>/dev/null; then
      __found=1
      break
    fi
  done
  if [ "$__found" != "1" ]; then
    __missing="$__missing $__fn"
  fi
done <"$CAP"

if [ -n "$__missing" ]; then
  _fail "能力清单里标 yes 的函数没有判据（要么补判据，要么写明豁免理由）:$__missing"
fi

# ---------------------------------------------------------------------------
# 2) 变异自证
# ---------------------------------------------------------------------------
if ! SK_PARITY_SIDE=bash bash "$PROBE" >"$d/bash.txt" 2>/dev/null; then
  _fail "对拍探针的 bash 一侧跑挂了"
fi

# _mutate NAME AWK_PROGRAM —— 按表达式改坏 POSIX 侧，产出变异库
_mutate() {
  # awk 程序本身写错时会产出**截断文件** ⇒ 文件当然和原文件不同、跑起来也当然
  # 不一样 ⇒ 会被误记成「变异被抓到」（假阳性）。所以必须两道都过：
  # ① awk 退出码为 0；② 变异后的文件仍是合法 shell 语法（sh -n 通过）。
  if ! awk "$2" "$POSIX_LIB" >"$d/$1.sh" 2>"$d/$1.awkerr"; then
    _fail "变异 $1 的 awk 程序报错：$(cat "$d/$1.awkerr")"
    return 1
  fi
  if cmp -s "$POSIX_LIB" "$d/$1.sh"; then
    _fail "变异 $1 没落到源码上 —— 判据自己坏了"
    return 1
  fi
  if ! sh -n "$d/$1.sh" 2>"$d/$1.sherr"; then
    _fail "变异 $1 产出的文件不是合法 shell 语法：$(cat "$d/$1.sherr")"
    return 1
  fi
  # ③ 改动面必须小（≤ 20 行）：awk 漏写默认 print 会把未命中行丢掉 ⇒
  # 文件变短几千行、语义全变 ⇒ 那是「假变异」。单点变异最多动几行。
  __changed=$(diff "$POSIX_LIB" "$d/$1.sh" | grep -c '^[<>]' || true)
  if [ "$__changed" -gt 20 ]; then
    _fail "变异 $1 改动了 $__changed 行（> 20）—— awk 程序丢了行或匹配范围失控"
    return 1
  fi
  return 0
}

# _must_be_caught NAME —— 变异库必须让对拍出现差异
_must_be_caught() {
  SK_POSIX_LIB="$d/$1.sh" sh "$PROBE" >"$d/$1.txt" 2>/dev/null
  if diff -q "$d/bash.txt" "$d/$1.txt" >/dev/null 2>&1; then
    _fail "变异 $1 没被差分抓到 —— 这道门禁没有判据能力"
    return 1
  fi
  return 0
}

# M1：str_lower 的 tr 方向反了
_m1='{ if ($0 ~ /^_sp_str_lower\(\)/) insl=1; if (insl && index($0, "tr ") && index($0, "upper")) { gsub(/\[:upper:\]/, "@U@"); gsub(/\[:lower:\]/, "@L@"); gsub(/@U@/, "[:lower:]"); gsub(/@L@/, "[:upper:]") } print }'
# M2：fs_atomic_write 不 chmod（权限不再是 MODE）
_m2='{ if (index($0, "chmod") && index($0, "_sp_aw_mode")) print "  :"; else print }'
# M3：validate_ip 的段集合放宽（接受前导零）
_m3='{ if (index($0, "0 | [1-9] | [1-9][0-9]")) gsub(/\[1-9\]\[0-9\]/, "[0-9][0-9]"); print }'
# M4：str_repeat 的计数写死为 1
_m4='{ if (index($0, "-lt") && index($0, "_sp_sr_count")) gsub(/-lt "\$_sp_sr_count"/, "-lt 1"); print }'
# M5：配置层删除的平移起点写死为 0
_m5='{ if (index($0, "_sp_cldel_j=$_sp_cldel_i")) sub(/=\$_sp_cldel_i/, "=0"); print }'
# M6：conf_set 写完不同步配置层
# 模式里**不要带引号与转义**：Debian 的 mawk 对 index() 里含 \" 与 \$ 的字面串匹配不到
# （同一份文件在 macOS 的 awk 与 busybox awk 下都匹配得上 ⇒ 只有 mawk 翻车）。
# 改成两个纯子串的 AND 匹配：三种 awk 通吃，且仍然只命中 conf_set 的那一行。
_m6='{ if (index($0, "_sp_conf_layer_set") && index($0, "_sp_cset_key")) print "    :"; else print }'
# M7：validate_version 把 + 也放进后缀字符集（主库只允许 + 在首字符 ⇒ 1.2.3-rc.1+build 被误放行）
_m7='{ if (index($0, "[!0-9A-Za-z.-]")) sub(/\[!0-9A-Za-z\.\-\]/, "[!0-9A-Za-z.+-]"); print }'
# M8：fs_backup 轮转时不排除原子写的 .tmp.?????? 临时文件 ⇒ 临时文件顶掉真备份
_m8='{ if (index($0, "*.tmp.??????) continue ;;")) sub(/continue/, ":"); print }'
# M9：lock_release 不校验锁名 ⇒ ../evil 可拼出锁目录之外的路径
_m9='{ if ($0 ~ /^lock_release\(\)/) inrel=1; if (inrel && $0 ~ /^  case/) skip=1; if (skip && $0 ~ /^  esac/) { print "  :"; skip=0; inrel=0; next } if (!skip) print }'
# M10：lock_acquire 被别人占用时退 1（主库退 3 = SK_PRECOND）
_m10='{ if (index($0, "another instance is running:") && index($0, "_sp_lk_path")) { print; getline; if ($0 ~ /return 3/) sub(/return 3/, "return 1"); print; next } print }'
# M11：trap_pop 弹掉的是最早一条而不是最近一条 ⇒ LIFO 语义反了
_m11='{ if ($0 ~ /^trap_pop\(\)/) inpop=1; if (inpop && index($0, "2,$p")) { print "      :"; inpop=0; next } print }'

_mutate m1 "$_m1" && _must_be_caught m1
_mutate m2 "$_m2" && _must_be_caught m2
_mutate m3 "$_m3" && _must_be_caught m3
_mutate m4 "$_m4" && _must_be_caught m4
_mutate m5 "$_m5" && _must_be_caught m5
_mutate m6 "$_m6" && _must_be_caught m6
_mutate m7 "$_m7" && _must_be_caught m7
_mutate m8 "$_m8" && _must_be_caught m8
_mutate m9 "$_m9" && _must_be_caught m9
_mutate m10 "$_m10" && _must_be_caught m10
_mutate m11 "$_m11" && _must_be_caught m11

__yes_count=$(awk -F'\t' '$2=="yes"' "$CAP" | wc -l | tr -d ' ')
echo "OK: 能力清单里 $__yes_count 个 yes 函数都有判据；十一处变异自证全部变红"
