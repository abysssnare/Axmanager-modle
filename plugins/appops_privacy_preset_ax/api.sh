#!/system/bin/sh
# =============================================================================
# appops_privacy_preset_ax — 单包隐私一键收紧
# -----------------------------------------------------------------------------
# 对用户选中的单个第三方包批量拒绝敏感 appops；每一条都走 ax_appops，
# 记录操作前真实模式并可一键精确回滚。系统关键组件拒绝操作。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
ax_init "$MODDIR"

OPS='CAMERA RECORD_AUDIO ACCESS_FINE_LOCATION READ_CLIPBOARD WRITE_CLIPBOARD READ_SMS READ_CONTACTS'

_pkg_check() {
    [ -z "$1" ] && { ax_err "缺少包名"; return 1; }
    ax_pkg_exists "$1" || { ax_err "未安装：$1"; return 1; }
    ax_pkg_protected "$1" && { ax_err "系统关键组件，拒绝操作"; return 1; }
    return 0
}

ax_custom() {
    case "$1" in
    query)
        _pkg_check "$2" || { ax_result fail; return 1; }
        ax_head "隐私操作授权：$2"
        for _op in $OPS; do
            _m=$(appops get "$2" "$_op" 2>/dev/null | tr -d '\r' | sed -n 's/.*: \([a-z]*\);.*/\1/p' | head -1)
            [ -z "$_m" ] && _m=default
            ax_info "$_op = $_m"
        done
        ax_result ok
        ;;
    applypreset)
        _pkg_check "$2" || { ax_result fail; return 1; }
        ax_head "一键收紧隐私预设：$2"
        _n=0
        for _op in $OPS; do
            if ax_appops "$2" "$_op" ignore; then _n=$((_n + 1)); fi
        done
        if [ "$_n" -gt 0 ]; then
            ax_ok "已收紧 $_n 项（原值已记录，可回滚）"
            ax_result ok
        else
            ax_err "没有成功写入任何 appops（ROM 可能不支持这些操作名）"
            ax_result fail
        fi
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    ax_json_begin
    ax_json_kv apps "$(pm list packages -3 2>/dev/null | grep -c .)"
    ax_json_kv ops "$(printf '%s' "$OPS" | wc -w | tr -d ' ')"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
