#!/usr/bin/env bash
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"
. "$TEST_ROOT/lib/bootstrap.sh"

v="  hi there  "
str_trim v
assert_eq "hi there" "$v" "str_trim"

v="  "
str_trim v
assert_eq "" "$v" "str_trim all spaces"

v="MiXeD"
str_lower v
assert_eq "mixed" "$v" "str_lower"

v="MiXeD"
str_upper v
assert_eq "MIXED" "$v" "str_upper"

# ---- tr 不认 POSIX 字符类时（某些 busybox 构建）仍要转得动 ----
# 为什么要有这条：某些 busybox 构建的 tr 不认 POSIX 字符类 ⇒
# tr '[:upper:]' '[:lower:]' 把方括号当成 8 个字面字符 ⇒ 字母原样不动
# ⇒ 「转了但没转」的静默失效（设备侧更隐蔽：busybox ash 以 standalone 模式
# 跑时用的是 busybox 自带的 tr，不走 PATH ⇒ 普通 runner 上永远看不到）。
_d="$(tmpdir)"
sh "$TEST_ROOT/tests/lib/classless_tr.sh" "$_d/stub"
_out="$(PATH="$_d/stub:$PATH" bash -c '. "$1/lib/bootstrap.sh"; v="MiXeD Case"; str_lower v; printf "%s" "$v"' _ "$TEST_ROOT" 2>/dev/null)"
assert_eq "mixed case" "$_out" "str_lower must work when tr does not support POSIX character classes"
_out="$(PATH="$_d/stub:$PATH" bash -c '. "$1/lib/bootstrap.sh"; v="MiXeD Case"; str_upper v; printf "%s" "$v"' _ "$TEST_ROOT" 2>/dev/null)"
assert_eq "MIXED CASE" "$_out" "str_upper must work when tr does not support POSIX character classes"

assert_true str_contains "abcdef" "cd"
assert_false str_contains "abcdef" "zz"
assert_false str_contains "abcdef" ""

assert_true str_starts_with "abcdef" "abc"
assert_false str_starts_with "abcdef" "bcd"
assert_true str_ends_with "abcdef" "def"
assert_false str_ends_with "abcdef" "de"

v=""
str_repeat v 3 "ab"
assert_eq "ababab" "$v" "str_repeat"

assert_exit_code 1 _sk_is_name "bad-name"
assert_exit_code 2 str_trim "bad-name"
v="keep"
assert_exit_code 2 str_trim "bad-name"
assert_eq "keep" "$v" "invalid name must not touch the variable"

# 出参名撞上出参链路上的局部变量时必须拒绝：以前是静默失效（值写回函数自己那层，
# 调用方拿到的还是旧值）。名单之外的变量名照常能用 —— 不是「__ 前缀一律拒绝」。
assert_exit_code 2 str_trim __n 2>/dev/null
assert_exit_code 2 str_lower __v 2>/dev/null
assert_exit_code 2 str_upper __n 2>/dev/null
assert_exit_code 2 str_repeat __out 2 "x" 2>/dev/null

__custom="  trim me  "
str_trim __custom
assert_eq "trim me" "$__custom" "a __-prefixed name outside the reserved list still works"

# ---- str_suggest ----
assert_eq "docker" "$(str_suggest dockr docker nginx redis)" "str_suggest picks the closest candidate"
assert_eq "nginx" "$(str_suggest ngx docker nginx redis)" "str_suggest picks the closest candidate"
assert_exit_code 1 str_suggest zzzzz
assert_eq "" "$(str_suggest zzzzz 2>/dev/null || true)" "str_suggest prints nothing when there is no candidate"
# 距离相同时取先给的那个
assert_eq "aa" "$(str_suggest ab aa)" "str_suggest keeps the first candidate on a tie"

# 编辑距离本身
assert_eq "0" "$(_str_edit_distance abc abc)" "edit distance of equal strings"
assert_eq "3" "$(_str_edit_distance abc '')" "edit distance against an empty string"
assert_eq "3" "$(_str_edit_distance '' abc)" "edit distance from an empty string"
assert_eq "1" "$(_str_edit_distance abc abd)" "edit distance of one substitution"
assert_eq "3" "$(_str_edit_distance kitten sitting)" "edit distance of a classic pair"

# ---- 选区串解析（v1.5.0 新增） ----
assert_eq "1" "$(str_parse_indices 1 5)" "a single index"
assert_eq "1 3" "$(str_parse_indices "1,3" 5)" "two indices"
assert_eq "2 3 4 5" "$(str_parse_indices "2-5" 5)" "a range expands"
assert_eq "1 3 5 6 7 8" "$(str_parse_indices "1,3,5-8" 10)" "mixed input"
assert_eq "1 2" "$(str_parse_indices " 2 , 1 , 2 " 5)" "spaces trimmed, duplicates dropped, output sorted"
assert_eq "8" "$(str_parse_indices "08" 10)" "a leading zero is not octal"
# 非法输入一律退 1（且没有输出）
assert_exit_code 1 str_parse_indices "5-2" 10
assert_exit_code 1 str_parse_indices "9" 3
assert_exit_code 1 str_parse_indices "a" 3
assert_exit_code 1 str_parse_indices "1,,2" 3
assert_exit_code 1 str_parse_indices "" 3
assert_eq "" "$(str_parse_indices "5-2" 10 2>/dev/null || true)" "an invalid selection prints nothing"
# 参数错：个数不对 / MAX 不是正整数
assert_exit_code 2 str_parse_indices "1"
assert_exit_code 2 str_parse_indices "1" 0
assert_exit_code 2 str_parse_indices "1" x

# 边界：每一个「非法」都要单独判错（区间逆序、越界、0、空段、非数字、空端点）
assert_exit_code 1 str_parse_indices "0" 4
assert_exit_code 1 str_parse_indices "3-6" 4
assert_exit_code 1 str_parse_indices "1-" 4
assert_exit_code 1 str_parse_indices "-1" 4
assert_exit_code 1 str_parse_indices "a-b" 4
assert_exit_code 1 str_parse_indices "0-0" 4
assert_eq "1 2 3" "$(str_parse_indices "1-3,2" 4)" "a range plus a duplicate is deduplicated"

# ---- sk_out（#187 出参原语；v1.14.0 补覆盖与非法名校验）----
sk_out v "hello"
assert_eq "hello" "$v" "sk_out writes the value"
# 参数不足 / 变量名非法 / 撞保留名 一律退 2（@exitcode 契约）
# 非法名这条是变异自证：去掉 _sk_is_name 后 printf -v 报
# "not a valid identifier" 却被 return 0 吞掉 ⇒ 本用例必须红
assert_exit_code 2 sk_out only_one_arg 2>/dev/null
assert_exit_code 2 sk_out 2>/dev/null
assert_exit_code 2 sk_out "bad-name" "x" 2>/dev/null
assert_exit_code 2 sk_out __n "x" 2>/dev/null
v="keep"
assert_exit_code 2 sk_out "bad-name" "x" 2>/dev/null
assert_eq "keep" "$v" "a rejected name must not touch the variable"
# 名单之外的 __ 名照常能当出参（issue #187 的收尾：调用方传 __target 不撞）
__target="old"
sk_out __target "new"
assert_eq "new" "$__target" "a __ name outside the reserved list still works"
