#!/usr/bin/env bash
#
# check_traps.sh —— 静态扫「运行期才炸」的 bash 陷阱
#
# 扫三类 shellcheck 拦不全的坑：
#   1. $var 紧贴中文/全角标点（set -u 下 unbound variable）
#   2. bash4+ 语法混入（3.2 上直接报错）
#   3. set -e 链尾陷阱（[ ] && cmd 末次未命中即退）
#
# 用法：
#   bash tools/check_traps.sh <dir-or-file>...
#   bash tools/check_traps.sh lib/ commands/
#
# 退出码：0 无陷阱 / 1 发现陷阱 / 2 用法错
set -u

RC=0

_check_file() {
  local __f=$1
  [ -f "$__f" ] || return 0
  case "$__f" in
    *.sh | *) ;; # 检查所有文本文件
  esac

  # 陷阱 1：$var 紧贴非 ASCII（中文/全角标点）
  # Bash 3.2 会把多字节字符拼进变量名
  local __hits
  __hits=$(perl -ne 'print "$.: $_" if /(?<![\{\$])\$[A-Za-z_][A-Za-z0-9_]*[^\x00-\x7f]/ && !/^\s*#/' "$__f" 2>/dev/null)
  if [ -n "$__hits" ]; then
    echo "[TRAP-1] $__f: \$var 紧贴非 ASCII（用 \${var}）"
    printf '%s\n' "$__hits" | sed 's/^/  /'
    RC=1
  fi

  # 陷阱 2：bash4+ 语法
  __hits=$(grep -nE 'declare -A|local -n |mapfile |readarray |\[\[ -v ' "$__f" 2>/dev/null \
    | grep -vE '^\s*[0-9]+:\s*#' \
    | grep -v '禁\|不要\|forbid\|banned' || true)
  if [ -n "$__hits" ]; then
    echo "[TRAP-2] $__f: bash4+ 语法（3.2 不支持）"
    printf '%s\n' "$__hits" | sed 's/^/  /'
    RC=1
  fi

  # 陷阱 3：set -e 下 [ ] && cmd 链尾
  # 末次命令失败会让整个脚本退出
  __hits=$(grep -nE '^\s*\[ .+ \] && [a-z]' "$__f" 2>/dev/null \
    | grep -vE '^\s*[0-9]+:\s*#' \
    | grep -v '|| true' || true)
  if [ -n "$__hits" ]; then
    echo "[TRAP-3] $__f: set -e 下 [ ] && cmd 链尾风险"
    printf '%s\n' "$__hits" | sed 's/^/  /'
    RC=1
  fi
}

_main() {
  if [ "$#" -eq 0 ]; then
    echo "用法: check_traps.sh <dir-or-file>..." >&2
    return 2
  fi

  local __target
  for __target in "$@"; do
    if [ -f "$__target" ]; then
      _check_file "$__target"
    elif [ -d "$__target" ]; then
      while IFS= read -r __f; do
        _check_file "$__f"
      done < <(find "$__target" -name '*.sh' -type f 2>/dev/null)
    else
      echo "不存在: $__target" >&2
      return 2
    fi
  done

  if [ "$RC" -eq 0 ]; then
    echo "check_traps: ok（未发现陷阱）"
  else
    echo "check_traps: 发现陷阱（见上方）"
  fi
  return "$RC"
}

_main "$@"
