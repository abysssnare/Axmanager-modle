#!/usr/bin/env bash
# =============================================================================
# tests/core.sh — axcore 单元回归
# -----------------------------------------------------------------------------
# 这里覆盖三件「插件级往返测试看不出、但一错就全错」的底层逻辑：
#   1. 日志字段解析必须按真实制表符切分（旧版 IFS='\t' 会把 setting 拆成
#      "me" / "a\tglobal\ts" …, 导致回滚写回垃圾值）；
#   2. 同一目标重复写入时只记录第一次的原值（去重），否则逆序回滚会把
#      「上一次应用的值」当成原值；
#   3. 写入失败时结果必须是 partial / fail，且日志必须保留。
# =============================================================================
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/ax-core.XXXXXX")
# Git Bash 的 TMPDIR 可能是 Windows 路径，转成 POSIX 路径才能放进 PATH
command -v cygpath >/dev/null 2>&1 && WORK=$(cygpath -u "$WORK")
BIN="$WORK/bin"
export MOCK_STATE="$WORK/state"
export MOCK_BIN="$BIN"
MOCK="$ROOT/tests/mock/mock.sh"

mkdir -p "$BIN" "$MOCK_STATE" "$WORK/mod"
for c in settings appops pm am cmd media wm device_config getprop setprop dumpsys id svc; do
    cat >"$BIN/$c" <<EOF
#!/bin/sh
exec env MOCK_CMD=$c sh "$MOCK" "\$@"
EOF
    chmod +x "$BIN/$c" 2>/dev/null
done
export PATH="$BIN:$PATH"

printf 'id=unit\nname=unit\nversion=9.9\n' >"$WORK/mod/module.prop"
export MODDIR="$WORK/mod"
# shellcheck disable=SC1091
. "$ROOT/common/axcore.sh"

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "✔ $1"; }
no() { fail=$((fail + 1)); echo "✖ $1 — $2"; }

check_eq() { # 名称 期望 实际
    if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "期望 [$2] 实际 [$3]"; fi
}

# 每个用例重新初始化，避免日志与计数串味
fresh() {
    ax_init "$MODDIR"
    rm -f "$AX_JOURNAL" "$AX_PROFILE"
    : >"$MOCK_STATE/settings.global"
    echo "null" >"$MOCK_STATE/dummy"
}

# ---------------------------------------------------------------- 1. 字段解析
fresh
_ax_journal_add setting global screen_brightness 120
_line=$(head -1 "$AX_JOURNAL")
check_eq "日志第 1 字段" "setting" "$(_ax_jfield "$_line" 1)"
check_eq "日志第 2 字段" "global" "$(_ax_jfield "$_line" 2)"
check_eq "日志第 4 字段" "120" "$(_ax_jfield "$_line" 4)"

# ---------------------------------------------------------------- 2. 去重
fresh
_ax_journal_add setting global low_power 1
_ax_journal_add setting global low_power 1
check_eq "同一目标只记一条" "1" "$(grep -c . "$AX_JOURNAL")"
_ax_journal_add setting global low_power 0   # 不同原值也不应重复记录
check_eq "已记录的目标不再追加" "1" "$(grep -c . "$AX_JOURNAL")"

# ---------------------------------------------------------------- 3. 原值读取
fresh
printf 'low_power\t1\n' >"$MOCK_STATE/settings.global"
ax_set global low_power 0 >/dev/null
check_eq "ax_set 记录真实原值" "1" "$(_ax_jfield "$(head -1 "$AX_JOURNAL")" 4)"
ax_revert_all >/dev/null
check_eq "回滚写回原值" "1" "$(settings get global low_power)"

# ---------------------------------------------------------------- 4. 键不存在
fresh
ax_set global not_exist_key 1 >/dev/null
check_eq "缺省键记录 AX_NULL" "$AX_NULL" "$(_ax_jfield "$(head -1 "$AX_JOURNAL")" 4)"
ax_revert_all >/dev/null
check_eq "缺省键回滚为删除" "null" "$(settings get global not_exist_key)"

# ---------------------------------------------------------------- 5. ax_unset
fresh
printf 'policy_control\timmersive.full=*\n' >"$MOCK_STATE/settings.global"
ax_unset global policy_control >/dev/null
check_eq "ax_unset 删除键" "null" "$(settings get global policy_control)"
ax_revert_all >/dev/null
check_eq "ax_unset 回滚恢复原值" "immersive.full=*" "$(settings get global policy_control)"

# ---------------------------------------------------------------- 6. appops 原值
fresh
echo 1 >"$MOCK_STATE/pkg.com.demo"
printf 'CAMERA\tignore\n' >"$MOCK_STATE/appops.com.demo"
ax_appops com.demo CAMERA deny
check_eq "appops 记录真实 mode" "ignore" "$(_ax_jfield "$(head -1 "$AX_JOURNAL")" 4)"
ax_revert_all >/dev/null
check_eq "appops 回滚为原 mode" "ignore" "$(appops get com.demo CAMERA | sed 's/.*: \([a-z]*\);.*/\1/')"

# ---------------------------------------------------------------- 7. 回滚失败
fresh
printf 'low_power\t1\n' >"$MOCK_STATE/settings.global"
ax_set global low_power 0 >/dev/null
MOCK_DENY_PUT='global/low_power' ax_revert_all >"$WORK/out.txt" 2>&1
check_eq "回滚失败返回非 0" "1" "$?"
check_eq "回滚失败保留日志" "1" "$(grep -c . "$AX_JOURNAL")"

# ---------------------------------------------------------------- 8. 三态
fresh
AX_TOUCHED=2; AX_FAILED=0; AX_SKIPPED=0
check_eq "全部成功 → ok" "::result:ok" "$(ax_finish test 2>/dev/null | tail -1)"
fresh
AX_TOUCHED=2; AX_FAILED=1; AX_SKIPPED=0
check_eq "部分成功 → partial" "::result:partial" "$(ax_finish test 2>/dev/null | tail -1)"
fresh
AX_TOUCHED=0; AX_FAILED=1; AX_SKIPPED=0
check_eq "全部失败 → fail" "::result:fail" "$(ax_finish test 2>/dev/null | tail -1)"

# ---------------------------------------------------------------- 9. 未知类型
fresh
printf 'weird\ta\tb\tc\n' >>"$AX_JOURNAL"
ax_revert_all >"$WORK/out2.txt" 2>&1
check_eq "未知类型如实告警" "1" "$(grep -c '无法精确还原' "$WORK/out2.txt")"

# ---------------------------------------------------- 10. netpolicy（Data Saver）
# 把原值设成 true（用户本来开着省流量），回滚必须精确写回 true 而不是硬编码 false
fresh
printf 'true\n' >"$MOCK_STATE/netpolicy"
ax_netpolicy false >/dev/null
check_eq "netpolicy 记录真实原值" "true" "$(_ax_jfield "$(head -1 "$AX_JOURNAL")" 4)"
check_eq "netpolicy 写入后回读" "false" "$(_ax_netpolicy_get)"
ax_revert_all >/dev/null
check_eq "netpolicy 回滚为原值" "true" "$(_ax_netpolicy_get)"

# ---------------------------------------------------- 11. netpolicywl（白名单逐 UID）
fresh
: >"$MOCK_STATE/netpolicy.wl"
ax_netpolicy_wl add 10200 >/dev/null
check_eq "白名单 UID 已写入" "10200" "$(cat "$MOCK_STATE/netpolicy.wl" 2>/dev/null | tr -d '\n')"
check_eq "白名单记录真实原状态" "0" "$(_ax_jfield "$(head -1 "$AX_JOURNAL")" 4)"
ax_revert_all >/dev/null
check_eq "白名单回滚为原状态" "" "$(cat "$MOCK_STATE/netpolicy.wl" 2>/dev/null | tr -d '\n')"

fresh
printf '10200\n' >"$MOCK_STATE/netpolicy.wl"
ax_netpolicy_wl remove 10200 >/dev/null
check_eq "移出白名单记录原状态" "1" "$(_ax_jfield "$(head -1 "$AX_JOURNAL")" 4)"
ax_revert_all >/dev/null
check_eq "移出后回滚为放行" "10200" "$(cat "$MOCK_STATE/netpolicy.wl" 2>/dev/null | tr -d '\n')"

# ---------------------------------------------------- 12. 数值兜底边界
check_eq "ax_num 空值" "0" "$(ax_num '')"
check_eq "ax_num 非法字符" "0" "$(ax_num '1-2')"
check_eq "ax_num 单独负号" "0" "$(ax_num '-')"
check_eq "ax_num 负数保留" "-5" "$(ax_num '-5')"
check_eq "ax_num 默认值" "7" "$(ax_num 'abc' 7)"

# ---------------------------------------------------- 13. 自定义动词结果行
# 多数自定义动词只输出 ax_ok/ax_warn，dispatch 必须补出三态结果，
# 否则 WebUI 会把「操作被拒绝」也显示成绿色成功。
fresh
ax_custom() { ax_ok "一切正常"; }
( . "$ROOT/common/dispatch.sh" custom_ok ) >"$WORK/d.out" 2>&1
check_eq "自定义动词补齐 ok" "::result:ok" "$(tail -1 "$WORK/d.out")"
ax_custom() { ax_err "操作被拒绝"; }
( . "$ROOT/common/dispatch.sh" custom_fail ) >"$WORK/d.out" 2>&1
check_eq "自定义动词失败不伪装成功" "::result:fail" "$(tail -1 "$WORK/d.out")"
ax_custom() { ax_warn "部分受限"; ax_result partial; }
( . "$ROOT/common/dispatch.sh" custom_explicit ) >"$WORK/d.out" 2>&1
check_eq "不覆盖插件显式结果" "::result:partial" "$(tail -1 "$WORK/d.out")"

echo ""
if [ "$fail" -gt 0 ]; then
    echo "单元回归失败：$pass 通过 / $fail 失败"
    exit 1
fi
echo "单元回归通过：$pass 项"
exit 0