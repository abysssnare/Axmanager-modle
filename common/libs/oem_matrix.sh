#!/system/bin/sh
# =============================================================================
# oem_matrix.sh — 厂商 × 键 兼容性矩阵（共享层，由 build.mjs 按 plugin.json
#                 的 "libs" 声明注入到 scripts/）
# -----------------------------------------------------------------------------
# 为什么需要它：
#   settings put global 对 shell 开放，但「写完有没有系统组件去读」由 ROM 决定。
#   小米把 nr_sa_mode 换成 nr_mode，vivo 写 nr_sa_mode 会让 telephony 崩溃，
#   三星/华为/荣耀会静默忽略一批 5G NR 私有键。 blindly 写这些键轻则无效，
#   重则触发 modem 重启。这里把「哪把钥匙能拧」固化成一张可查询的表。
#
# 设计约束：
#   · 纯只读判定，不做任何写入 —— 所有写入必须由 api.sh 里的 ax_* 封装完成，
#     并记入回滚日志；本库绝不绕过 .state/journal.tsv。
#   · 纯 POSIX sh / busybox ash，无 local / 数组 / [[ ]]。
#   · 变量名一律 _axom_ 前缀，避免与 axcore.sh 和各插件的 _ 前缀变量串味。
#
# 返回值约定：
#   axom_key_state <key>  → ok | skip | replace:<新键名>
#   axom_need_verify       → 0 需要写入后功能性验证，1 不需要
#   axom_brand_pnm         → 0 该品牌支持 preferred_network_mode 切换
# =============================================================================

AXOM_VERSION=1

axom_prop() { getprop "$1" 2>/dev/null | tr -d '\r' | head -1; }

axom_api() {
    [ -n "${AXOM_API:-}" ] && { echo "$AXOM_API"; return 0; }
    _axom_api=$(axom_prop ro.build.version.sdk)
    case "$_axom_api" in
    ''|*[!0-9]*) echo 0 ;;
    *)           echo "$_axom_api" ;;
    esac
}

axom_brand() {
    [ -n "${AXOM_BRAND:-}" ] && { echo "$AXOM_BRAND"; return 0; }
    _axom_b=$(axom_prop ro.product.brand | tr '[:upper:]' '[:lower:]')
    [ -z "$_axom_b" ] && _axom_b=$(axom_prop ro.product.vendor.brand | tr '[:upper:]' '[:lower:]')
    [ -z "$_axom_b" ] && _axom_b=$(axom_prop ro.build.product | tr '[:upper:]' '[:lower:]')
    case "$_axom_b" in
    redmi|poco|xiaomi)          echo xiaomi ;;
    oppo|oneplus|realme)        echo oppo ;;
    vivo|iqoo|bbk)              echo vivo ;;
    samsung)                    echo samsung ;;
    honor)                      echo honor ;;
    huawei|emui)                echo huawei ;;
    meizu)                      echo meizu ;;
    asus)                       echo asus ;;
    *)                          echo "${_axom_b:-unknown}" ;;
    esac
}

axom_soc() {
    [ -n "${AXOM_SOC:-}" ] && { echo "$AXOM_SOC"; return 0; }
    _axom_hw=$(axom_prop ro.hardware | tr '[:upper:]' '[:lower:]')
    case "$_axom_hw" in
    *qcom*|*msm*|*sm*)       echo qualcomm ;;
    *mediatek*|*mtk*|mt[0-9]*) echo mediatek ;;
    *kirin*|hi[0-9]*)        echo hisilicon ;;
    *exynos*)                 echo exynos ;;
    *)                        echo unknown ;;
    esac
}

# 华为/荣耀/三星：PNM 写入常被静默忽略，必须做「写入 → 回读 → 制式验证」
axom_need_verify() {
    case "$(axom_brand)" in
    huawei|honor|samsung) return 0 ;;
    *)                    return 1 ;;
    esac
}

# PNM 是全品牌保留可用的一组键（其它 5G NR 私有键按品牌跳过）
axom_brand_pnm() {
    case "$(axom_brand)" in
    *) return 0 ;;
    esac
}

# ---------------------------------------------------------------------------
# 厂商 × 键 矩阵
#   全局规则优先（API 下限）→ 品牌规则 → SoC 规则 → 默认可写
#   返回字符串而不返回退出码，便于调用方在 case 里直接分派
# ---------------------------------------------------------------------------
axom_key_state() {
    _axom_k="$1"
    _axom_b=$(axom_brand)
    _axom_s=$(axom_soc)
    _axom_a=$(axom_api)

    # Android 10 (API 29) 以前没有 MAC 随机化相关键
    case "$_axom_k" in
    wifi_enhanced_mac_randomization_enabled|wifi_connected_mac_randomization_enabled)
        if [ "$_axom_a" -lt 30 ] 2>/dev/null; then echo skip; return 0; fi
        ;;
    esac

    # PNM 双键：任何品牌都保留（受限品牌由 axom_need_verify 决定额外验证）
    case "$_axom_k" in
    preferred_network_mode|preferred_network_mode1)
        echo ok; return 0 ;;
    esac

    case "$_axom_b" in
    xiaomi)
        case "$_axom_k" in
        nr_sa_mode)                              echo "replace:nr_mode"; return 0 ;;
        data_stall_alarm_aggressive)             echo "replace:data_stall_alarm_interval"; return 0 ;;
        data_stall_alarm_non_aggressive)         echo "replace:data_stall_alarm_interval_long"; return 0 ;;
        mobile_data_auto_handover)               echo "replace:mobile_data_auto_switch"; return 0 ;;
        wifi_pno_frequency_threshold|wifi_recovery_state) echo skip; return 0 ;;
        esac
        ;;
    vivo)
        case "$_axom_k" in
        nr_sa_mode|enable_nr_dc|wifi_enhanced_mac_randomization_enabled|\
        data_stall_alarm_aggressive|data_stall_alarm_non_aggressive) echo skip; return 0 ;;
        esac
        ;;
    samsung)
        case "$_axom_k" in
        nr_sa_mode|enable_nr_dc|endc_capability|nr_handover_enabled|wifi_max_dwell_time_ms)
            echo skip; return 0 ;;
        esac
        ;;
    huawei|honor)
        case "$_axom_k" in
        nr_sa_mode|enable_nr_dc|endc_capability|nr_handover_enabled|vonr_enabled|\
        wifi_persistent_group_remove_delay_ms) echo skip; return 0 ;;
        esac
        ;;
    esac

    case "$_axom_s" in
    mediatek)
        [ "$_axom_k" = "endc_capability" ] && { echo skip; return 0; }
        ;;
    hisilicon|exynos)
        case "$_axom_k" in
        enable_nr_dc|endc_capability|nr_handover_enabled) echo skip; return 0 ;;
        esac
        ;;
    esac

    echo ok
}

# 把矩阵结论打印成人可读的一行（供探针 / 导出报告使用）
axom_key_desc() {
    case "$1" in
    ok)               echo "可写" ;;
    skip)             echo "跳过（厂商/芯片不支持）" ;;
    replace:*)        echo "替换为 ${1#replace:}" ;;
    esac
}

# 一次性输出本机兼容性摘要
axom_summary() {
    printf '品牌=%s · SoC=%s · API=%s · 写入验证=%s · PNM=%s\n' \
        "$(axom_brand)" "$(axom_soc)" "$(axom_api)" \
        "$(axom_need_verify && echo 需要 || echo 不需要)" \
        "$(axom_brand_pnm && echo 支持 || echo 不支持)"
}
