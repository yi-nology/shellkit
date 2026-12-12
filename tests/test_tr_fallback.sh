#!/usr/bin/env bash
# tr 的 POSIX 字符类不是所有构建都认 —— 判据与变异自证。
#
# 根因：某些 busybox 构建的 tr **不认 POSIX 字符类** ——
# tr '[:upper:]' '[:lower:]' 会把方括号里的内容当成 8 个**字面字符**去映射，
# 字母原样不动 ⇒ 「转了但没转」，**静默失效**（返回码 0、输出看着正常）。
# 设备侧更隐蔽：busybox ash 以 standalone 模式跑时用的是 **busybox 自带的 tr**
# （不走 PATH）⇒ 同一份脚本在普通 Linux 上转得好好的，在设备上不动；
# 本地和普通 CI runner 上也永远看不到（它有 GNU coreutils）。
#
# 所以判据不能只在「正常 tr」上跑：这里造一个**不认字符类的 tr 替身**
# （tests/lib/classless_tr.sh），把它放在 PATH 前面跑一遍 ——
# 这些路径仍要转得动。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"
. "$TEST_ROOT/lib/bootstrap.sh"

d="$(tmpdir)"
sh "$TEST_ROOT/tests/lib/classless_tr.sh" "$d/stub"

# 在**子进程**里跑：tr 能力探测的结果是缓存的，子进程才是干净的
_lower_with_stub() {
  PATH="$d/stub:$PATH" bash -c '
    . "$1/lib/bootstrap.sh"
    "$2" "$3"
  ' _ "$TEST_ROOT" "$1" "${2:-}" 2>/dev/null
}

# ---- 共享助手（str 模块）----
_out="$(_lower_with_stub _sk_str_lower "MiXeD")"
assert_eq "mixed" "$_out" "the shared helper must lower the value even when tr has no character classes"

# ---- os 模块的发行版 ID 小写化 ----
_out="$(_lower_with_stub _sk_os_lower "MiXeD")"
assert_eq "mixed" "$_out" "os must lower the value even when tr has no character classes"

# ---- i18n 的域名后缀规范化 ----
# 这一条最要紧：域名里的大写字母转不下去 ⇒ 后缀表查不到 ⇒ 译文退回英文。
_out="$(_lower_with_stub _sk_i18n_fn_suffix "Example.COM")"
assert_eq "example_com" "$_out" "i18n must normalize the domain suffix even when tr has no character classes"

# ---- 结构判据：代码里不该再有「直接用字符类」的地方 ----
# （str.sh 的助手是**故意**用字符类的：它先探一次，探不到才退回范围）
__hits="$(
  grep -rnE "tr '\[:upper:\]'" "$TEST_ROOT/lib/core/" 2>/dev/null |
    grep -v '/str.sh:' |
    grep -v ':[[:space:]]*#' || true
)"
if [ -n "$__hits" ]; then
  _fail "the library must not call tr with POSIX character classes outside the probe helper: $__hits"
fi

# ---- 变异自证：把 i18n 改回字符类 ⇒ 上面那条断言必须不成立 ----
d2="$(tmpdir)/mutant"
mkdir -p "$d2"
cp -R "$TEST_ROOT/lib" "$d2/"
sed "s|tr 'A-Z' 'a-z'|tr '[:upper:]' '[:lower:]'|" "$d2/lib/core/i18n.sh" >"$d2/lib/core/i18n.new"
mv "$d2/lib/core/i18n.new" "$d2/lib/core/i18n.sh"
if cmp -s "$TEST_ROOT/lib/core/i18n.sh" "$d2/lib/core/i18n.sh"; then
  _fail "the mutation did not apply (i18n still uses the explicit range) —— the judgment is broken"
fi
_out="$(
  PATH="$d/stub:$PATH" bash -c '
    . "$1/lib/bootstrap.sh"
    _sk_i18n_fn_suffix "Example.COM"
  ' _ "$d2" 2>/dev/null
)"
if [ "$_out" = "example_com" ]; then
  _fail "the mutation proof failed: reverting i18n to character classes must break the judgment"
fi

echo "OK: 大小写转换在「tr 不认字符类」的环境下仍生效（判据 + 变异自证）"
