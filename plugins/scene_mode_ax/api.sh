#!/system/bin/sh
# =============================================================================
# scene_mode_ax — 弱网场景模式
# -----------------------------------------------------------------------------
# 【与单体模块的关键差异】
#   对方「恢复默认」要靠手写几十条 se_del / se_put 兜底，还额外准备了卸载脚本
#   去关 Data Saver；这里切档由 dispatch 自动先回滚上一档（逐项精确还原），
#   normal 档只清标志与通知，不重复写任何系统键。
#   所有写入（含 cmd netpolicy 的 Data Saver）都有回滚日志，卸载前自动回滚。
#
# 【互斥】场景激活写跨插件标志 scene|<MODDIR>|<epoch>，5G 守护读到即让位；
#   守护还会校验该目录存在且 .state/profile 仍是场景档，防止残留标志永久卡住。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
. "$MODDIR/scripts/oem_matrix.sh"
. "$MODDIR/scripts/net_probe.sh"
ax_init "$MODDIR"

AX_DEFAULT_PROFILE=normal
AX_NOTIFY_TAG=scene_mode_ax
SCENE_FLAG=/data/local/tmp/axmanager_scene_active

# 按 OEM 矩阵写单个键；动态键由 plugin.json 的 writes 声明参与归属门禁
_w() {
    _k="$1"; _v="$2"
    _st=$(axom_key_state "$_k")
    case "$_st" in
    skip)
        ax_info "跳过 $_k（$(axom_brand) 不支持）"
        AX_SKIPPED=$((AX_SKIPPED + 1))
        return 0
        ;;
    replace:*) _k=${_st#replace:} ;;
    esac
    ax_set_global "$_k" "$_v"
}

_set_flag() {
    printf '%s|%s|%s\n' "$1" "$MODDIR" "$(date +%s 2>/dev/null || echo 0)" \
        >"$SCENE_FLAG" 2>/dev/null ||
        ax_warn "场景标志写入失败，5G 守护可能无法让位（不影响本档其它设置）"
}

_clear_flag() { rm -f "$SCENE_FLAG" 2>/dev/null; }

# 回滚前也要清标志，让守护恢复接管
ax_before_revert() { _clear_flag; return 0; }

# DNS 预热：ping -c1 触发系统解析缓存，不改任何设置；可后台执行不阻塞 WebUI
_prefetch() {
    _scene="$1"
    [ -n "${AXNP_SKIP_PREFETCH:-}" ] && return 0
    command -v ping >/dev/null 2>&1 || { ax_info "系统未提供 ping，跳过 DNS 预热"; return 0; }
    _list=$(axnp_prefetch_domains "$_scene") || return 0
    (
        for _d in $_list; do ping -c 1 -W 1 "$_d" >/dev/null 2>&1; done
    ) &
    ax_info "已后台预热 $_scene 场景域名（不产生任何设置改动）"
}

_common() {
    # 弱信号容忍与扫描节流：这些键在厂商 ROM 上可能被忽略，回读校验如实报告
    _w wifi_suspend_optimizations_enabled 0
    _w wifi_scan_throttle_enabled 0
    _w wifi_networks_score_enabled 0
    _w wifi_framework_scan_interval_ms 10000
    _w mobile_data_always_on 1
    _w data_stall_alarm_aggressive 1
}

apply_profile() {
    case "$1" in
    video)
        ax_step "视频模式：弱信号容忍 + 扫描 10s"
        _common
        _w wifi_bad_rssi_threshold -95
        _w wifi_bad_rssi_threshold_2g -95
        _w wifi_bad_rssi_threshold_5g -92
        _w wifi_idle_ms 14400000
        _w wifi_batched_scan_results_ms 5000
        _w wifi_persistent_group_remove_delay_ms 60000
        _w mobile_data_auto_handover 1
        _w mobile_data_preferred 0
        _w data_stall_alarm_non_aggressive 1
        _w volte_vt_enabled 1
        _set_flag video
        _prefetch video
        ;;
    game)
        ax_step "游戏模式：LTE Only + ENDC=0 + Data Saver"
        _common
        _w wifi_bad_rssi_threshold -90
        _w wifi_bad_rssi_threshold_2g -90
        _w wifi_bad_rssi_threshold_5g -88
        _w wifi_idle_ms 21600000
        _w wifi_batched_scan_results_ms 5000
        _w wifi_persistent_group_remove_delay_ms 60000
        _w mobile_data_auto_handover 1
        _w mobile_data_preferred 1
        # 锁 LTE 与关闭 ENDC：双卡同步，原值可精确回滚
        _w preferred_network_mode1 11
        _w preferred_network_mode 11
        _w endc_capability 0
        _w volte_vt_enabled 1
        # Data Saver：系统级开关，走可回滚封装
        ax_netpolicy true
        ax_warn "语音副作用：LTE Only 下非 VoLTE 来电可能无法接通；Data Saver 会限制全部应用后台数据"
        ax_notify "场景模式 → 游戏档（LTE Only）" "已关闭 ENDC 并开启 Data Saver；非 VoLTE 来电可能无法接通，结束后请切回恢复默认。"
        _set_flag game
        _prefetch game
        ;;
    social)
        ax_step "社交模式：保 Wi-Fi，消息链路优先"
        _common
        _w wifi_bad_rssi_threshold -90
        _w wifi_bad_rssi_threshold_2g -90
        _w wifi_bad_rssi_threshold_5g -88
        _w wifi_idle_ms 14400000
        _w wifi_persistent_group_remove_delay_ms 60000
        _w mobile_data_auto_handover 1
        _w mobile_data_preferred 0
        _w volte_vt_enabled 1
        _set_flag social
        _prefetch social
        ;;
    download)
        ax_step "下载模式：Wi-Fi idle 6h，长连接保活"
        _common
        _w wifi_bad_rssi_threshold -92
        _w wifi_bad_rssi_threshold_2g -92
        _w wifi_bad_rssi_threshold_5g -90
        _w wifi_idle_ms 21600000
        _w wifi_batched_scan_results_ms 5000
        _w wifi_persistent_group_remove_delay_ms 60000
        _w mobile_data_auto_handover 1
        _w mobile_data_preferred 0
        _w data_stall_alarm_non_aggressive 1
        _w volte_vt_enabled 1
        _set_flag download
        _prefetch download
        ;;
    normal)
        # 上一档已由 dispatch 依据日志精确回滚；这里只做收尾，绝不重复写系统键
        ax_step "恢复默认：清理场景标志，交还调度器"
        _clear_flag
        ax_notify_cancel
        ax_ok "Data Saver / PNM / ENDC 等改动均已由回滚日志还原"
        ;;
    *) return 1 ;;
    esac
    return 0
}

ax_custom() {
    case "$1" in
    prefetch)
        _p=$(ax_profile_load)
        case "$_p" in
        video|game|social|download) _prefetch "$_p"; ax_ok "已触发 $_p 场景 DNS 预热" ;;
        *) ax_warn "当前不是场景档（$_p），无可预热域名" ;;
        esac
        ax_result ok
        ;;
    voicewarning)
        ax_head "LTE Only 语音副作用"
        ax_warn "游戏档锁定 NETWORK_MODE_LTE_ONLY(11)，非 VoLTE 来电可能无法接通"
        ax_warn "Data Saver (cmd netpolicy restrict-background) 会限制全部应用的后台数据"
        ax_info "收尾方式：切到「恢复默认」或点「一键回滚」，两者都会精确还原原值"
        ax_notify "场景模式 → 语音副作用提醒" "LTE Only 下非 VoLTE 来电可能无法接通；游戏结束请切回恢复默认。"
        ax_result ok
        ;;
    domains)
        _p=$(ax_profile_load)
        case "$_p" in
        video|game|social|download) ;;
        *) _p=game ;;
        esac
        for _d in $(axnp_prefetch_domains "$_p"); do
            printf '%s|%s 场景预热域名|%s|dim\n' "$_d" "$_p" "DNS"
        done
        ax_result ok
        ;;
    export)
        ax_head "场景状态报告（可复制）"
        printf '### 弱网场景模式 · %s %s (API %s)\n\n' \
            "$(axnp_prop ro.product.brand)" "$(axnp_prop ro.product.model)" "$(axom_api)"
        printf '| 项目 | 值 |\n|------|------|\n'
        printf '| 当前档位 | %s |\n' "$(ax_profile_load)"
        printf '| Data Saver | %s |\n' "$(cmd netpolicy get restrict-background 2>/dev/null | grep -oE 'true|false' | head -1)"
        printf '| PNM 主/副卡 | %s / %s |\n' "$(ax_get global preferred_network_mode)" "$(ax_get global preferred_network_mode1)"
        printf '| 厂商矩阵 | %s |\n' "$(axom_summary)"
        printf '| 场景标志 | %s |\n' "$([ -f "$SCENE_FLAG" ] && echo 已激活-守护让位 || echo 未激活)"
        printf '\n<sub>由 scene_mode_ax 生成；切档与回滚均由日志精确还原。</sub>\n'
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    _sc=$(ax_profile_load)
    case "$_sc" in video|game|social|download) ;; *) _sc=恢复默认 ;; esac
    _sv=$(cmd netpolicy get restrict-background 2>/dev/null | tr -d '\r' | grep -oE 'true|false' | head -1)
    [ -z "$_sv" ] && _sv=false
    axnp_snapshot
    ax_json_begin
    ax_json_kv scene "$_sc"
    ax_json_kv saver "$_sv"
    ax_json_kv pnm "$(ax_get global preferred_network_mode)"
    ax_json_kv brand "$(axom_brand)/$(axom_soc)"
    ax_json_kv net "$(axnp_network_type)"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
