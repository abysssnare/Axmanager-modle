#!/system/bin/sh
# =============================================================================
# game_netcheck_ax — 游戏服与 CDN 连通性体检（纯只读）
# -----------------------------------------------------------------------------
# 复用 smart_dns_ax 的游戏域名表，逐个 ping 测延迟；只测不改 DNS、
# 不写任何设置。用于区分「游戏卡」是链路问题还是设备性能问题。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
. "$MODDIR/scripts/net_probe.sh"
ax_init "$MODDIR"

_v() { [ -n "$1" ] && printf '%s' "$1" || printf '?'; }

_ping_one() {
    _o=$(ping -c 1 -W 2 "$1" 2>/dev/null | grep 'time=' | head -1)
    _v=$(printf '%s' "$_o" | sed 's/.*time=\([0-9.]*\).*/\1/' | cut -d. -f1)
    case "$_v" in
    ''|*[!0-9]*) printf '?'; return 1 ;;
    *) printf '%s' "$_v"; return 0 ;;
    esac
}

_bench() {
    for _h in $(axnp_prefetch_domains game); do
        _ms=$(_ping_one "$_h")
        case "$_ms" in
        '?') printf '%s|?|不可达|err\n' "$_h" ;;
        *)   printf '%s|%s ms|可达|%s\n' "$_h" "$_ms" "$([ "$_ms" -gt 200 ] && echo warn || echo ok)" ;;
        esac
    done
}

ax_custom() {
    case "$1" in
    bench)
        ax_head "游戏链路测速（只读）"
        _bench
        ax_result ok
        ;;
    items)
        _bench
        ax_result ok
        ;;
    export)
        ax_head "游戏链路报告（可复制）"
        printf '| 域名 | 延迟 | 结论 |\n|------|------|------|\n'
        _bench | while IFS='|' read -r _h _ms _res _tag; do
            printf '| %s | %s | %s |\n' "$_h" "$_ms" "$_res"
        done
        printf '\n<sub>由 game_netcheck_ax 生成；全程只读，未改动 DNS 或任何系统设置。</sub>\n'
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    ax_json_begin
    ax_json_kv base "$(_v "$(axnp_ping_ms)")"
    ax_json_kv domains "$(axnp_prefetch_domains game | wc -w | tr -d ' ')"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
