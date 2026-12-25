#!/system/bin/sh
# =============================================================================
# carrier_mode_ax — 运营商制式与 LTE 锁定
# -----------------------------------------------------------------------------
# 【边界】PNM（preferred_network_mode）可被 shell 写入，但厂商 ROM 有权忽略；
#        5G NR 私有键在不同品牌上可能崩溃、改名或静默失效。
# 【手段】AOSP RILConstants 权威数值 + 双卡同步写入 + OEM 键矩阵 +
#        写入回读校验 + 受限品牌制式功能性验证，全部经 ax_set_global 记日志。
# 【不做的】不写 mobile_data_always_on 等已被其它插件独占的键（职责分离，
#          避免构建期归属冲突）；不提供「恢复默认」档位，交给一键回滚精确还原。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
. "$MODDIR/scripts/oem_matrix.sh"
. "$MODDIR/scripts/net_probe.sh"
ax_init "$MODDIR"

AX_DEFAULT_PROFILE=auto
AX_NOTIFY_TAG=carrier_mode_ax

# 按 OEM 矩阵写单个键：skip / replace / ok 三态，写入一律走 ax_set_global
_w() {
    _k="$1"; _v="$2"
    _st=$(axom_key_state "$_k")
    case "$_st" in
    skip)
        ax_info "跳过 $_k（$(axom_brand) / $(axom_soc) 不支持）"
        AX_SKIPPED=$((AX_SKIPPED + 1))
        return 0
        ;;
    replace:*) _k=${_st#replace:} ;;
    esac
    ax_set_global "$_k" "$_v"
}

# 功能性验证：受限品牌写入成功 ≠ 制式真的切了，回读网络制式才算数
_verify_rat() {
    _expect="$1"
    axnp_snapshot
    _now=$(axnp_network_type)
    case "$_expect" in
    LTE) [ "$_now" = "4G" ] && { ax_ok "制式已切换到 LTE"; return 0; } ;;
    NR)  [ "$_now" = "5G" ] && { ax_ok "制式已切换到 NR"; return 0; } ;;
    *)   ax_info "当前制式 $_now"; return 0 ;;
    esac
    ax_warn "PNM 已写入但制式仍为 $_now（ROM 忽略或无覆盖），不视为成功"
    return 1
}

_apply_mode() {
    _m="$1"
    ax_step "写入 preferred_network_mode=$_m ($(axnp_mode_const "$_m"))，双卡同步"
    # 部分 ROM 在写 mode1 后会自动同步 mode，故先副卡后主卡
    _w preferred_network_mode1 "$_m"
    _w preferred_network_mode "$_m"
    if axom_need_verify; then
        ax_info "$(axom_brand) 需要写入验证"
        [ "$(ax_get global preferred_network_mode)" = "$_m" ] ||
            ax_warn "回读值与目标不一致，ROM 可能改写了 PNM"
    fi
}

apply_profile() {
    case "$1" in
    auto)
        _c=$(axnp_carrier)
        [ "$_c" = "auto" ] && ax_warn "未识别运营商，按联通兼容值 26 兜底"
        ax_step "自动识别：$(axnp_carrier_name "$_c") ($_c)"
        _apply_mode "$(axnp_carrier_mode "$_c")"
        case "$_c" in
        mobile|ctn) _w nr_sa_mode 1 ;;
        esac
        _w volte_vt_enabled 1
        _w vonr_enabled 1
        axom_need_verify && _verify_rat NR
        ;;
    telecom)
        _apply_mode 27
        _w volte_vt_enabled 1
        _w vonr_enabled 1
        axom_need_verify && _verify_rat NR
        ;;
    mobile)
        _apply_mode 32
        _w nr_sa_mode 1
        _w volte_vt_enabled 1
        axom_need_verify && _verify_rat NR
        ;;
    unicom)
        _apply_mode 26
        _w volte_vt_enabled 1
        axom_need_verify && _verify_rat NR
        ;;
    ctn)
        _apply_mode 33
        _w nr_sa_mode 1
        _w volte_vt_enabled 1
        axom_need_verify && _verify_rat NR
        ;;
    lte_only)
        _apply_mode 11
        _w endc_capability 0
        _w enable_nr_dc 0
        _w nr_handover_enabled 0
        _w volte_vt_enabled 1
        ax_warn "LTE Only 语音副作用：非 VoLTE 来电可能无法接通，游戏结束后请点「一键回滚」"
        ax_notify "运营商制式 → 已锁定 LTE Only" "已关闭 ENDC；非 VoLTE 来电可能无法接通，结束后请回滚。"
        axom_need_verify && _verify_rat LTE
        ;;
    lte_pref)
        _apply_mode 9
        ax_info "4G 优先模式保留 3G/2G 回退，语音能力不受影响"
        axom_need_verify && _verify_rat LTE
        ;;
    *) return 1 ;;
    esac
    return 0
}

ax_custom() {
    case "$1" in
    detect)
        ax_head "运营商识别"
        axnp_snapshot
        _c=$(axnp_carrier)
        ax_info "识别结果：$(axnp_carrier_name "$_c") ($_c)"
        ax_info "MCC-MNC：$(axnp_prop gsm.sim.operator.numeric)"
        ax_info "SIM 名称：$(axnp_prop gsm.sim.operator.alpha)"
        ax_info "推荐数值：$(axnp_carrier_mode "$_c") · $(axnp_mode_const "$(axnp_carrier_mode "$_c")")"
        ax_info "当前制式：$(axnp_network_type) · PNM=$(ax_get global preferred_network_mode)"
        ax_info "$(axom_summary)"
        ax_result ok
        ;;
    table)
        axnp_mode_table | while IFS='|' read -r _n _v _c _d; do
            printf '%s|%s · %s|%s|dim\n' "$_n" "$_v" "$_d" "$_c"
        done
        ax_result ok
        ;;
    matrix)
        ax_head "本机 OEM 兼容性矩阵"
        ax_info "$(axom_summary)"
        for _k in preferred_network_mode preferred_network_mode1 nr_sa_mode \
                  endc_capability enable_nr_dc nr_handover_enabled vonr_enabled; do
            _st=$(axom_key_state "$_k")
            ax_info "$_k → $(axom_key_desc "$_st")"
        done
        ax_result ok
        ;;
    verify)
        ax_head "制式功能性验证"
        axnp_snapshot
        ax_info "PNM(主卡) = $(ax_get global preferred_network_mode)"
        ax_info "PNM(副卡) = $(ax_get global preferred_network_mode1)"
        ax_info "实际网络 = $(axnp_network_type)"
        ax_info "gsm.network.type = $(axnp_prop gsm.network.type)"
        ax_result ok
        ;;
    export)
        ax_head "兼容性报告（可复制）"
        printf '### %s %s · Android API %s · %s\n\n' \
            "$(axnp_prop ro.product.brand)" "$(axnp_prop ro.product.model)" \
            "$(axom_api)" "$(axom_soc)"
        printf '| 项目 | 结论 |\n|------|------|\n'
        printf '| 运营商 | %s (%s) |\n' "$(axnp_carrier_name "$(axnp_carrier)")" "$(axnp_carrier)"
        printf '| 推荐数值 | %s · %s |\n' "$(axnp_carrier_mode "$(axnp_carrier)")" "$(axnp_mode_const "$(axnp_carrier_mode "$(axnp_carrier)")")"
        printf '| 厂商矩阵 | %s |\n' "$(axom_summary)"
        printf '| 当前 PNM | %s / %s |\n' "$(ax_get global preferred_network_mode)" "$(ax_get global preferred_network_mode1)"
        printf '\n<sub>由 carrier_mode_ax 生成；所有写入均有回滚日志。</sub>\n'
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    ax_json_begin
    ax_json_kv profile "$(ax_profile_load)"
    ax_json_kv carrier "$(axnp_carrier_name "$(axnp_carrier)")"
    ax_json_kv brand "$(axom_brand)/$(axom_soc)"
    ax_json_kv pnm "$(ax_get global preferred_network_mode)"
    ax_json_kv mode "$(axnp_carrier_mode "$(axnp_carrier)")"
    ax_json_kv const "$(axnp_mode_const "$(axnp_carrier_mode "$(axnp_carrier)")")"
    ax_json_kv verify "$(axom_need_verify && echo 需要 || echo 回读校验)"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
