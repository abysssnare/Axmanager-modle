#!/system/bin/sh
# =============================================================================
# vpn_stable_ax — 代理稳定模式与 Data Saver 白名单
# -----------------------------------------------------------------------------
# 对照单体网络模块的「代理稳定模式 + 白名单工具」，本插件把每处系统写入都
# 纳入共享层的回滚契约：
#   · settings 全局键 → ax_set_global（真实原值 + 回读校验 + 日志）
#   · Data Saver 开关 → ax_netpolicy（真实原值 + 日志）
#   · 白名单 UID      → ax_netpolicy_wl（逐 UID 记原状态 + 日志）
#   · 厂商不支持的键 → axom_key_state 判定 skip / 键名替换，如实报 skip
#   · 与 5G 守护互斥 → 复用 scene 跨插件让位标志，激活期间守护不碰 PNM
# 恢复默认不是硬编码 reset，而是 ax_revert_all 按日志精确还原。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
. "$MODDIR/scripts/oem_matrix.sh"
. "$MODDIR/scripts/net_probe.sh"
ax_init "$MODDIR"

AX_NOTIFY_TAG=vpn_stable_ax
AX_DEFAULT_PROFILE=stable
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

# ---------------------------------------------------------------------------
# 跨插件让位标志（与 scene_mode_ax / cellular_guard_ax 约定同一格式）
# ---------------------------------------------------------------------------
_set_flag() {
    printf '%s|%s|%s\n' vpn_stable "$MODDIR" "$(date +%s 2>/dev/null || echo 0)" \
        >"$SCENE_FLAG" 2>/dev/null ||
        ax_warn "场景标志写入失败，5G 守护可能无法让位（不影响本档其它设置）"
}
_clear_flag() { rm -f "$SCENE_FLAG" 2>/dev/null; }
ax_before_revert() { _clear_flag; return 0; }

# ---------------------------------------------------------------------------
# 包名 / UID 校验：与对方工具的规则一致，但写入侧带回滚
# ---------------------------------------------------------------------------
_pkg_ok() {
    case "${1:-}" in
    '') return 1 ;;
    *[!a-zA-Z0-9._-]*) return 1 ;;
    esac
    case "${1%%[!a-zA-Z]*}" in
    '') return 1 ;;
    *) return 0 ;;
    esac
}

_uid_of() {
    _p="$1"
    _o=$(pm list packages -U "$_p" 2>/dev/null | head -1)
    [ -n "$_o" ] || return 1
    _u=$(printf '%s\n' "$_o" | grep -oE 'uid:[0-9]+' | cut -d: -f2 | head -1)
    case "${_u:-}" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s' "$_u"
}

_wl_do() {
    _act="$1"; _p="$2"
    if ! _pkg_ok "$_p"; then
        ax_err "包名格式非法：${_p:-空}（仅字母/数字/点/下划线/连字符，且须以字母开头）"
        ax_result fail
        return 1
    fi
    _u=$(_uid_of "$_p") || {
        ax_err "无法获取 $_p 的 UID，请确认应用已安装"
        ax_result fail
        return 1
    }
    ax_step "${_p} (UID=$_u) → $( [ "$_act" = add ] && echo 加入 || echo 移出 )白名单"
    if ax_netpolicy_wl "$_act" "$_u"; then
        ax_ok "白名单已更新（可按日志精确回滚）"
        ax_notify "代理稳定 → 白名单${_act}" "$_p (UID=$_u) 的后台流量放行状态已变更，回滚可精确还原。"
    fi
    ax_result ok
}

_wl_list() {
    _o=$(cmd netpolicy list restrict-background-whitelist 2>/dev/null | tr -d '\r' |
        grep -oE '[0-9]+' | sort -un)
    [ -n "$_o" ] || { ax_info "白名单为空或本机不提供读取接口"; ax_result ok; return 0; }
    printf '%s\n' "$_o" | while IFS= read -r _u; do
        [ -n "$_u" ] && printf 'UID %s|后台流量不受 Data Saver 限制|已放行|dim\n' "$_u"
    done
    ax_result ok
}

_prefetch() {
    [ -n "${AXNP_SKIP_PREFETCH:-}" ] && return 0
    command -v ping >/dev/null 2>&1 || { ax_info "系统未提供 ping，跳过域名预热"; return 0; }
    _list=$(axnp_prefetch_domains vpn) || return 0
    (
        for _d in $_list; do ping -c 1 -W 1 "$_d" >/dev/null 2>&1; done
    ) &
    ax_info "已后台预热代理场景域名（不产生任何设置改动）"
}

# ---------------------------------------------------------------------------
# 档位
# ---------------------------------------------------------------------------
apply_profile() {
    case "$1" in
    stable)
        ax_step "代理稳定模式：锁 LTE + 移动数据保活 + 后台压制"
        _w mobile_data_always_on 1
        _w preferred_network_mode1 11
        _w preferred_network_mode 11
        _w endc_capability 0
        _w low_power_mode 0
        _w low_power_sticky 0
        _w wifi_suspend_optimizations_enabled 0
        _w wifi_scan_throttle_enabled 0
        _w wifi_networks_score_enabled 0
        _w wifi_persistent_group_remove_delay_ms 60000
        _w volte_vt_enabled 1
        ax_netpolicy true
        ax_warn "语音副作用：LTE Only 下非 VoLTE 来电可能无法接通；Data Saver 会限制全部应用后台数据"
        ax_notify "代理稳定 → 已启用" "锁定 LTE、压后台、数据保活；非 VoLTE 来电可能无法接通，结束使用请切回恢复默认。"
        _prefetch
        _set_flag
        ;;
    default)
        ax_step "恢复默认：按回滚日志精确还原设置与白名单"
        ax_revert_all || return 1
        _clear_flag
        ax_notify "代理稳定 → 已恢复" "设置与 Data Saver 白名单均按日志精确还原。"
        ;;
    *) return 1 ;;
    esac
    return 0
}

ax_custom() {
    case "$1" in
    addwl) _wl_do add "$2" ;;
    rmwl)  _wl_do remove "$2" ;;
    wllist) _wl_list ;;
    export)
        ax_head "代理稳定 · 诊断报告（可复制）"
        printf '### 代理稳定模式 · %s %s (API %s)\n\n' \
            "$(axnp_prop ro.product.brand)" "$(axnp_prop ro.product.model)" "$(ax_api)"
        printf '| 项目 | 值 |\n|------|------|\n'
        printf '| 厂商 / 平台 | %s / %s |\n' "$(axom_brand)" "$(axom_soc)"
        printf '| 当前档位 | %s |\n' "$(ax_profile_load)"
        printf '| 网络制式 (双卡) | %s / %s |\n' \
            "$(ax_get global preferred_network_mode)" "$(ax_get global preferred_network_mode1)"
        printf '| ENDC | %s |\n' "$(ax_get global endc_capability)"
        printf '| Data Saver | %s |\n' "$(cmd netpolicy get restrict-background 2>/dev/null | tr -d '\r' | grep -oE 'true|false' | head -1)"
        printf '| 白名单 UID | %s |\n' "$(cmd netpolicy list restrict-background-whitelist 2>/dev/null | tr -d '\r' | grep -oE '[0-9]+' | sort -un | tr '\n' ' ')"
        printf '| 场景让位标志 | %s |\n' "$([ -f "$SCENE_FLAG" ] && echo 已激活-守护让位 || echo 未激活)"
        printf '\n<sub>由 vpn_stable_ax 生成；设置、Data Saver 与白名单均由日志精确回滚。</sub>\n'
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    _sv=$(cmd netpolicy get restrict-background 2>/dev/null | tr -d '\r' | grep -oE 'true|false' | head -1)
    [ -z "$_sv" ] && _sv=false
    _wl=$(cmd netpolicy list restrict-background-whitelist 2>/dev/null | tr -d '\r' |
        grep -oE '[0-9]+' | sort -un | tr '\n' ' ')
    ax_json_begin
    ax_json_kv scene "$(ax_profile_load)"
    ax_json_kv saver "$_sv"
    ax_json_kv pnm "$(ax_get global preferred_network_mode)"
    ax_json_kv wl "${_wl:-无}"
    ax_json_kv brand "$(axom_brand)/$(axom_soc)"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
