#!/bin/sh
# 写一个「不认 POSIX 字符类」的 tr 替身（写到给定目录）。
#
# 为什么需要它：某些 busybox 构建的 tr **不认 POSIX 字符类** ——
# tr '[:upper:]' '[:lower:]' 会把方括号里的内容当成 8 个字面字符去映射，
# 字母原样不动 ⇒ 「转了但没转」，**静默失效**。
# 设备侧更隐蔽：busybox ash 以 standalone 模式跑时用的是 **busybox 自带的 tr**
# （不走 PATH）⇒ 同一份脚本在普通 Linux 上转得好好的，在设备上不动。
#
# 用法：sh tests/lib/classless_tr.sh <目标目录>   ⇒ 写出 <目标目录>/tr
set -eu
dir=${1:-}
if [ -z "$dir" ]; then
  printf 'usage: %s <dir>\n' "${0##*/}" >&2
  exit 2
fi
mkdir -p "$dir"
# 替身自己也要能用 tr 的其它形态（如 -c 取补集）⇒ 兜底交给**真实的 tr**
# （路径在生成时钉死，避免替身自己调自己 ⇒ 无限递归）。
_real_tr="$(command -v tr)"
cat >"$dir/tr" <<STUB
#!/bin/sh
# 一个「不认 POSIX 字符类」的 tr：SET1/SET2 按**字面**逐字符映射。
# '[:upper:]' → '[:lower:]' 的字面映射是 u→l、p→o、e→w、r→e（其余原样）。
case "\$1:\$2" in
  '[:upper:]:[:lower:]') exec sed -e 'y/up/lo/' -e 'y/er/we/' ;;
  '[:lower:]:[:upper:]') exec sed -e 'y/lo/up/' -e 'y/we/er/' ;;
  'A-Z:a-z') exec sed 'y/ABCDEFGHIJKLMNOPQRSTUVWXYZ/abcdefghijklmnopqrstuvwxyz/' ;;
  'a-z:A-Z') exec sed 'y/abcdefghijklmnopqrstuvwxyz/ABCDEFGHIJKLMNOPQRSTUVWXYZ/' ;;
  *) exec "$_real_tr" "\$@" ;;
esac
STUB
chmod +x "$dir/tr"
