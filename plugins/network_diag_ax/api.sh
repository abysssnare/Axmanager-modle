#!/system/bin/sh
# =============================================================================
# network_diag_ax — 网络链路诊断（纯只读）
# -----------------------------------------------------------------------------
# 一次 axnp_snapshot 复用三份 dumpsys 文本，所有 getter 从内存读取；
# WebUI 的 6 秒轮询不会变成 6 次 telephony.registry 转储。
# 输出既有给人看的全量诊断，也有给脚本用的 JSON 与可粘贴到 issue 的 Markdown。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
. "$MODDIR/scripts/oem_matrix.sh"
. "$MODDIR/scripts/net_probe.sh"
ax_init "$MODDIR"

_collect() {
    axnp_snapshot
    D_NET=$(axnp_network_type)
    D_CARRIER=$(axnp_carrier)
    D_RSRP=$(axnp_rsrp "$AXNP_REG") || D_RSRP=''
    D_SINR=$(axnp_sinr "$AXNP_REG") || D_SINR=''
    D_RSRQ=$(axnp_rsrq "$AXNP_REG") || D_RSRQ=''
    D_RSSI=$(axnp_wifi_rssi "$AXNP_WIFI")
    D_SPEED=$(axnp_wifi_speed "$AXNP_WIFI")
    D_PING=$(axnp_ping_ms)
    D_LEVEL=$(axnp_level "$D_NET" "$D_RSSI" "$D_RSRP" "$D_PING" "$D_SINR")
    D_REASON=$(axnp_fake_5g "$D_RSRP" "$D_SINR" "$D_PING")
}

_val() { [ -n "$1" ] && printf '%s' "$1" || printf '?'; }

ax_custom() {
    case "$1" in
    full)
        ax_head "网络链路全量诊断"
        _collect
        ax_info "设备：$(axnp_prop ro.product.brand) $(axnp_prop ro.product.model) · Android API $(axom_api)"
        ax_info "厂商矩阵：$(axom_summary)"
        ax_info "运营商：$(axnp_carrier_name "$D_CARRIER") ($D_CARRIER) · MCC-MNC=$(axnp_prop gsm.sim.operator.numeric)"
        ax_info "网络制式：$D_NET · gsm.network.type=$(axnp_prop gsm.network.type)"
        ax_info "NR：RSRP=$(_val "$D_RSRP") SINR=$(_val "$D_SINR") RSRQ=$(_val "$D_RSRQ")"
        ax_info "Wi-Fi：RSSI=$(_val "$D_RSSI") · 速率=$(_val "$D_SPEED") Mbps"
        ax_info "公网延迟：$D_PING ms · 综合等级：$D_LEVEL"
        ax_info "假满格判定：$D_REASON"
        ax_info "PNM(主/副)=$(ax_get global preferred_network_mode)/$(ax_get global preferred_network_mode1) · $(axnp_mode_const "$(ax_get global preferred_network_mode)")"
        ax_info "Private DNS：$(ax_get global private_dns_mode) / $(ax_get global private_dns_specifier)"
        ax_result ok
        ;;
    json)
        _collect
        ax_json_begin
        ax_json_kv net "$D_NET"
        ax_json_kv carrier "$D_CARRIER"
        ax_json_kv rsrp "$(_val "$D_RSRP")"
        ax_json_kv sinr "$(_val "$D_SINR")"
        ax_json_kv rsrq "$(_val "$D_RSRQ")"
        ax_json_kv rssi "$(_val "$D_RSSI")"
        ax_json_kv speed "$(_val "$D_SPEED")"
        ax_json_kv ping "$D_PING"
        ax_json_kv level "$D_LEVEL"
        ax_json_kv fake5g "$D_REASON"
        ax_json_kv brand "$(axom_brand)/$(axom_soc)"
        ax_json_end
        ax_result ok
        ;;
    items)
        _collect
        printf '%s|%s · %s|%s|%s\n' "网络制式" "$(axnp_prop gsm.network.type)" "$D_NET" "NET" "dim"
        printf '%s|%s|%s|%s\n' "运营商" "$(axnp_carrier_name "$D_CARRIER") ($D_CARRIER)" "$D_CARRIER" "dim"
        printf '%s|%s dBm（有效域 -156~-31）|%s|%s\n' "NR RSRP" "$(_val "$D_RSRP")" "RSRP" "dim"
        printf '%s|%s dB（有效域 -23~40）|%s|%s\n' "NR SINR" "$(_val "$D_SINR")" "SINR" "dim"
        printf '%s|%s ms（?=失败）|%s|%s\n' "公网延迟" "$D_PING" "PING" "dim"
        printf '%s|%s|%s|%s\n' "综合等级" "$D_LEVEL" "$D_LEVEL" "$([ "$D_LEVEL" = critical ] && echo warn || echo ok)"
        printf '%s|%s|%s|%s\n' "假满格判定" "$D_REASON" "$D_NET" "dim"
        printf '%s|%s|%s|%s\n' "当前 PNM" "$(ax_get global preferred_network_mode)" "$(axnp_mode_const "$(ax_get global preferred_network_mode)")" "dim"
        ax_result ok
        ;;
    rat)
        ax_head "制式与 AOSP 权威数值表"
        _collect
        ax_info "当前制式 $D_NET · PNM=$(ax_get global preferred_network_mode) · $(axnp_mode_const "$(ax_get global preferred_network_mode)")"
        axnp_mode_table | while IFS='|' read -r _n _v _c _d; do
            printf '%s|%s · %s|%s|dim\n' "$_n" "$_v" "$_d" "$_c"
        done
        ax_result ok
        ;;
    export)
        _collect
        ax_head "诊断报告（可复制）"
        printf '### %s %s · Android API %s · %s\n\n' \
            "$(axnp_prop ro.product.brand)" "$(axnp_prop ro.product.model)" "$(axom_api)" "$(axom_soc)"
        printf '| 项目 | 值 |\n|------|------|\n'
        printf '| 网络制式 / PNM | %s / %s (%s) |\n' "$D_NET" "$(ax_get global preferred_network_mode)" "$(axnp_mode_const "$(ax_get global preferred_network_mode)")"
        printf '| 运营商 | %s (%s) |\n' "$(axnp_carrier_name "$D_CARRIER")" "$D_CARRIER"
        printf '| RSRP / SINR / RSRQ | %s / %s / %s |\n' "$(_val "$D_RSRP")" "$(_val "$D_SINR")" "$(_val "$D_RSRQ")"
        printf '| 公网延迟 / 等级 | %s ms / %s |\n' "$D_PING" "$D_LEVEL"
        printf '| Wi-Fi RSSI / 速率 | %s dBm / %s Mbps |\n' "$(_val "$D_RSSI")" "$(_val "$D_SPEED")"
        printf '| 假满格判定 | %s |\n' "$D_REASON"
        printf '| 厂商矩阵 | %s |\n' "$(axom_summary)"
        printf '\n<sub>由 network_diag_ax 生成；全程只读，未改动任何系统设置。</sub>\n'
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    _collect
    ax_json_begin
    ax_json_kv net "$D_NET"
    ax_json_kv carrier "$(axnp_carrier_name "$D_CARRIER")"
    ax_json_kv rsrp "$(_val "$D_RSRP")"
    ax_json_kv sinr "$(_val "$D_SINR")"
    ax_json_kv ping "$D_PING"
    ax_json_kv rssi "$(_val "$D_RSSI")"
    ax_json_kv speed "$(_val "$D_SPEED")"
    ax_json_kv brand "$(axom_brand)/$(axom_soc)"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
