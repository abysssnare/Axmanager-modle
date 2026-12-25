#!/system/bin/sh
# =============================================================================
# game_focus_ax — 单包游戏专注会话
# -----------------------------------------------------------------------------
# 与 game_toolbox_ax 的全局档不同：这里只对一个游戏包建立显式会话，
# 结束或回滚时按 journal 精确还原 standby/appops/DND，不碰 AOT 与刷新率。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
ax_init "$MODDIR"

_pkg_check() {
    [ -z "$1" ] && { ax_err "缺少包名"; return 1; }
    ax_pkg_exists "$1" || { ax_err "未安装：$1"; return 1; }
    ax_pkg_protected "$1" && { ax_err "系统关键组件，拒绝操作"; return 1; }
    return 0
}

ax_custom() {
    case "$1" in
    start)
        _pkg_check "$2" || { ax_result fail; return 1; }
        ax_head "游戏专注会话：$2"
        ax_standby "$2" active
        ax_appops "$2" WAKE_LOCK allow
        ax_appops "$2" RUN_IN_BACKGROUND allow
        ax_dnd on
        ax_finish "$2"
        ;;
    end)
        ax_head "结束游戏专注会话"
        if ax_revert_all; then
            ax_profile_save ''
            ax_result ok
        else
            ax_result fail
        fi
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    _p=$(ax_profile_load)
    ax_json_begin
    ax_json_kv profile "$(_v "$_p")"
    ax_json_kv dnd "$(ax_get global zen_mode)"
    ax_json_end
}

_v() { [ -n "$1" ] && printf '%s' "$1" || printf 'none'; }

. "$MODDIR/scripts/dispatch.sh"
