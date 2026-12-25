#!/system/bin/sh
# =============================================================================
# dns_health_ax — Private DNS 健康度体检（纯只读）
# -----------------------------------------------------------------------------
# 只读取 private_dns_mode / private_dns_specifier 与 DoT 主机延迟，
# 判断 DoT 是否真的处于严格模式，不写任何设置、不声称能阻止泄漏。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
. "$MODDIR/scripts/net_probe.sh"
ax_init "$MODDIR"

_v() { [ -n "$1" ] && printf '%s' "$1" || printf '?'; }

_state() {
    case "$1" in
    hostname) echo '严格 DoT（hostname）' ;;
    opportunistic) echo '机会式 DoT' ;;
    off|'') echo '关闭 / 未设置' ;;
    *) echo "未知模式：$1" ;;
    esac
}

_collect() {
    D_MODE=$(ax_get global private_dns_mode)
    D_SPEC=$(ax_get global private_dns_specifier)
    D_PING=$(axnp_ping_ms)
}

ax_custom() {
    case "$1" in
    full)
        ax_head "Private DNS 健康度"
        _collect
        ax_info "当前模式：$(_state "$D_MODE")"
        ax_info "DoT 主机：$(_v "$D_SPEC")"
        ax_info "基础网络延迟：$(_v "$D_PING") ms"
        if [ "$D_MODE" = hostname ] && [ -n "$D_SPEC" ]; then
            ax_ok "系统已启用严格 DoT；本插件仅校验配置与可达性，不保证无泄漏"
        else
            ax_warn "当前不是严格 DoT；DNS 查询可能走明文，本插件不会自动改写"
        fi
        ax_result ok
        ;;
    items)
        _collect
        printf '%s|%s|%s|%s\n' "Private DNS 模式" "$(_state "$D_MODE")" "$D_MODE" "$([ "$D_MODE" = hostname ] && echo ok || echo warn)"
        printf '%s|%s|%s|%s\n' "DoT 主机" "$(_v "$D_SPEC")" "$D_SPEC" "dim"
        printf '%s|%s ms|%s|%s\n' "基础延迟" "$(_v "$D_PING")" "$D_PING" "dim"
        axnp_dot_table | while IFS='|' read -r _id _host _name; do
            printf '%s|%s|%s|dim\n' "$_name" "$_host" "$_id"
        done
        ax_result ok
        ;;
    bench)
        ax_head "DoT 主机延迟（只读 ping）"
        axnp_dot_bench | while IFS='|' read -r _host _ms _name; do
            ax_info "$_host · ${_ms} ms · $_name"
        done
        ax_result ok
        ;;
    export)
        _collect
        ax_head "DNS 健康报告（可复制）"
        printf '| 项目 | 值 |\n|------|------|\n'
        printf '| 模式 | %s |\n' "$(_state "$D_MODE")"
        printf '| DoT 主机 | %s |\n' "$(_v "$D_SPEC")"
        printf '| 基础延迟 | %s ms |\n' "$(_v "$D_PING")"
        printf '\n<sub>由 dns_health_ax 生成；全程只读，未改动任何系统设置。</sub>\n'
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    _collect
    ax_json_begin
    ax_json_kv mode "$(_state "$D_MODE")"
    ax_json_kv host "$(_v "$D_SPEC")"
    ax_json_kv ping "$(_v "$D_PING")"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
