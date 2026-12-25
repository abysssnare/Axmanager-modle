#!/system/bin/sh
# =============================================================================
# privacy_audit_ax — 隐私态势审计（纯只读）
# -----------------------------------------------------------------------------
# 汇总全局隐私开关与单个包的敏感 appops / 运行时权限授予情况。
# 只报告，不修改任何设置；需要修正请到 app_ops_manager_ax 等操作型插件。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
ax_init "$MODDIR"

_v() { [ -n "$1" ] && printf '%s' "$1" || printf '?'; }

_sensitive_ops() {
    appops get "$1" 2>/dev/null | tr -d '\r' |
        grep -E '^ *(CAMERA|RECORD_AUDIO|ACCESS_FINE_LOCATION|READ_CLIPBOARD|WRITE_CLIPBOARD|READ_SMS|READ_CONTACTS):' |
        head -20
}

_granted() {
    dumpsys package "$1" 2>/dev/null | tr -d '\r' |
        grep 'granted=true' | sed 's/^ *//' | head -20
}

_global() {
    G_ADID=$(ax_get global ad_id_enabled)
    G_LOC=$(ax_get secure location_mode)
    G_PROV=$(ax_get secure location_providers_allowed)
    G_APPS=$(pm list packages -3 2>/dev/null | grep -c .)
}

ax_custom() {
    case "$1" in
    scan)
        [ -z "$2" ] && { ax_err "缺少包名"; ax_result fail; return 1; }
        ax_pkg_exists "$2" || { ax_err "未安装：$2"; ax_result fail; return 1; }
        ax_head "隐私态势：$2"
        _global
        ax_info "第三方应用数：$G_APPS"
        ax_info "广告 ID：$(_v "$G_ADID")（0=关闭）· 定位模式：$(_v "$G_LOC") · 定位来源：$(_v "$G_PROV")"
        ax_info "敏感 appops："
        _sensitive_ops "$2" || ax_info "  （无记录或 ROM 不支持）"
        ax_info "已授予的运行时权限："
        _granted "$2" || ax_info "  （无记录或 ROM 不支持）"
        ax_result ok
        ;;
    items)
        _global
        printf '%s|%s|%s|%s\n' "广告 ID" "$(_v "$G_ADID")" "$G_ADID" "$([ "$G_ADID" = 0 ] && echo ok || echo dim)"
        printf '%s|%s|%s|%s\n' "定位模式" "$(_v "$G_LOC")" "$G_LOC" "dim"
        printf '%s|%s|%s|%s\n' "定位来源" "$(_v "$G_PROV")" "$G_PROV" "dim"
        printf '%s|%s|%s|%s\n' "第三方应用数" "$G_APPS" "$G_APPS" "dim"
        ax_result ok
        ;;
    export)
        [ -z "$2" ] && { ax_err "缺少包名"; ax_result fail; return 1; }
        ax_pkg_exists "$2" || { ax_err "未安装：$2"; ax_result fail; return 1; }
        ax_head "隐私报告（可复制）"
        _global
        printf '### 隐私态势报告：%s\n\n' "$2"
        printf '| 项目 | 值 |\n|------|------|\n'
        printf '| 广告 ID | %s |\n' "$(_v "$G_ADID")"
        printf '| 定位模式 / 来源 | %s / %s |\n' "$(_v "$G_LOC")" "$(_v "$G_PROV")"
        printf '| 第三方应用数 | %s |\n\n' "$G_APPS"
        printf '**敏感 appops**\n\n```\n'
        _sensitive_ops "$2"
        printf '```\n\n**已授予权限**\n\n```\n'
        _granted "$2"
        printf '```\n\n<sub>由 privacy_audit_ax 生成；全程只读，未改动任何系统设置。</sub>\n'
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    _global
    ax_json_begin
    ax_json_kv adid "$(_v "$G_ADID")"
    ax_json_kv loc "$(_v "$G_LOC")"
    ax_json_kv apps "$G_APPS"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
