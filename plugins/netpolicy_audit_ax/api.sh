#!/system/bin/sh
# =============================================================================
# netpolicy_audit_ax — Data Saver 白名单审计（纯只读）
# -----------------------------------------------------------------------------
# vpn_stable_ax 能写白名单但只显示裸 UID；本模块把 UID 反查成包名，
# 让「哪些应用绕过 Data Saver」可读、可导出。全程不写任何系统设置。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
ax_init "$MODDIR"

_uids() {
    cmd netpolicy list restrict-background-whitelist 2>/dev/null | tr -d '\r' |
        grep -oE '[0-9]+' | LC_ALL=C sort -un
}

_pkgs_for_uid() {
    pm list packages -U 2>/dev/null | tr -d '\r' |
        sed -n "s/^package:\([^ ]*\) uid:$1$/\1/p"
}

_items() {
    _n=0
    for _u in $(_uids); do
        _p=$(_pkgs_for_uid "$_u" | tr '\n' ',' | sed 's/,$//')
        [ -z "$_p" ] && _p='（未反查到包名）'
        printf '%s|UID %s|%s|dim\n' "$_p" "$_u" "$_u"
        _n=$((_n + 1))
    done
    if [ "$_n" -eq 0 ]; then
        printf '%s|无人绕过 Data Saver|-|ok\n' "白名单为空"
    fi
}

ax_custom() {
    case "$1" in
    audit)
        ax_head "Data Saver 白名单审计"
        _items
        ax_result ok
        ;;
    items)
        _items
        ax_result ok
        ;;
    export)
        ax_head "白名单报告（可复制）"
        printf '| UID | 包名 |\n|-----|------|\n'
        for _u in $(_uids); do
            _p=$(_pkgs_for_uid "$_u" | tr '\n' ',' | sed 's/,$//')
            [ -z "$_p" ] && _p='（未反查到包名）'
            printf '| %s | %s |\n' "$_u" "$_p"
        done
        printf '\n<sub>由 netpolicy_audit_ax 生成；全程只读，未改动任何系统设置。</sub>\n'
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    ax_json_begin
    ax_json_kv count "$(_uids | grep -c .)"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
