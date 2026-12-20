#!/system/bin/sh
# =============================================================================
# net_probe.sh — 网络制式 / 运营商 / 5G NR 信号 / 延迟 采集与判定（共享层）
# -----------------------------------------------------------------------------
# 由 build.mjs 按 plugin.json 的 "libs" 声明注入到 scripts/。
# 纯只读：不写 settings、不写属性、不改任何系统状态。写入一律留给 api.sh
# 里的 ax_* 封装，保证每一笔改动都进 .state/journal.tsv。
#
# 与常见实现的三处关键差异（也是「点了没反应」的根因）：
#   1. 失败统一用 "?" 哨兵。返回字符串 "timeout" 会让上游的
#      `[ "$ping" != "?" ]` 判空分支走进数字 case，既不算「Ping 高」也不算
#      「Ping 失败」，丢包场景的假满格判定被整体漏掉。
#   2. NR 数值做范围校验：CellSignalStrengthNr 用 2147483647 表示 UNKNOWN，
#      RSRP 有效域 -156~-31 dBm、SINR -23~40 dB。不过滤会把「未知」当成
#      「信号极好」，进而误判成假满格。
#   3. dumpsys 结果在一次检测里只取一次（axnp_snapshot），避免 6 个 getter
#      各自拉一遍 telephony.registry，把 120s 的调度周期变成高频轮询。
# =============================================================================

AXNP_VERSION=1
AXNP_REG=''
AXNP_WIFI=''
AXNP_CONN=''

axnp_prop() { getprop "$1" 2>/dev/null | tr -d '\r' | head -1; }

# 一次检测只调用一次，各 getter 复用同一份快照
axnp_snapshot() {
    # AXNP_TEST_REG：只用于回归测试与离线诊断，注入一段 registry 文本，
    # 不会写任何系统状态；真机上该变量为空。
    if [ -n "${AXNP_TEST_REG:-}" ]; then AXNP_REG="$AXNP_TEST_REG";
    else AXNP_REG=$(dumpsys telephony.registry 2>/dev/null | tr -d '\r'); fi
    AXNP_WIFI=$(dumpsys wifi 2>/dev/null | tr -d '\r')
    AXNP_CONN=$(dumpsys connectivity 2>/dev/null | tr -d '\r')
}

axnp_registry() {
    [ -n "$AXNP_REG" ] || AXNP_REG=$(dumpsys telephony.registry 2>/dev/null | tr -d '\r')
    printf '%s' "$AXNP_REG"
}

# ---------------------------------------------------------------------------
# AOSP RILConstants.java 权威数值表
#   https://android.googlesource.com/platform/frameworks/base/+/master/telephony/java/com/android/internal/telephony/RILConstants.java
# 旧实现常见错误：电信 26（不含 CDMA，丢语音）、移动 23（NR only，丢 4G 回退）
# ---------------------------------------------------------------------------
axnp_carrier_mode() {
    case "$1" in
    telecom) echo 27 ;;   # NETWORK_MODE_NR_LTE_CDMA_EVDO_GSM_WCDMA
    mobile)  echo 32 ;;   # NETWORK_MODE_NR_LTE_TDSCDMA_GSM_WCDMA
    unicom)  echo 26 ;;   # NETWORK_MODE_NR_LTE_GSM_WCDMA
    ctn)     echo 33 ;;   # NETWORK_MODE_NR_LTE_TDSCDMA_CDMA_EVDO_GSM_WCDMA
    *)       echo 26 ;;   # 未知运营商按联通兼容值兜底
    esac
}

axnp_mode_const() {
    case "$1" in
    9)  echo NETWORK_MODE_LTE_GSM_WCDMA ;;
    11) echo NETWORK_MODE_LTE_ONLY ;;
    26) echo NETWORK_MODE_NR_LTE_GSM_WCDMA ;;
    27) echo NETWORK_MODE_NR_LTE_CDMA_EVDO_GSM_WCDMA ;;
    32) echo NETWORK_MODE_NR_LTE_TDSCDMA_GSM_WCDMA ;;
    33) echo NETWORK_MODE_NR_LTE_TDSCDMA_CDMA_EVDO_GSM_WCDMA ;;
    *)  echo UNKNOWN ;;
    esac
}

axnp_carrier_name() {
    case "$1" in
    telecom) echo 中国电信 ;;
    mobile)  echo 中国移动 ;;
    unicom)  echo 中国联通 ;;
    ctn)     echo 中国广电 ;;
    *)       echo 未知/自动 ;;
    esac
}

# 输出权威表，供 WebUI / 导出报告使用（格式：运营商|值|常量名|说明）
axnp_mode_table() {
    printf '中国电信|27|NETWORK_MODE_NR_LTE_CDMA_EVDO_GSM_WCDMA|含 CDMA/EvDo，避免失语音\n'
    printf '中国移动|32|NETWORK_MODE_NR_LTE_TDSCDMA_GSM_WCDMA|含 TD-SCDMA 与 4G 回退\n'
    printf '中国联通|26|NETWORK_MODE_NR_LTE_GSM_WCDMA|NR/LTE/GSM/WCDMA\n'
    printf '中国广电|33|NETWORK_MODE_NR_LTE_TDSCDMA_CDMA_EVDO_GSM_WCDMA|全制式兼容\n'
    printf '4G 优先（降级）|9|NETWORK_MODE_LTE_GSM_WCDMA|允许 3G 回退，假满格自救用\n'
    printf 'LTE Only（游戏）|11|NETWORK_MODE_LTE_ONLY|严格锁 LTE，非 VoLTE 来电不可达\n'
}

# ---------------------------------------------------------------------------
# 运营商识别：MCC-MNC（双卡逗号）→ alpha 名称 → auto
# ---------------------------------------------------------------------------
axnp_carrier() {
    _axnp_m=$(axnp_prop gsm.sim.operator.numeric)
    [ -z "$_axnp_m" ] && _axnp_m=$(axnp_prop gsm.operator.numeric)
    _axnp_m=$(printf '%s' "$_axnp_m" | cut -d',' -f1 | tr -d ' ')
    case "$_axnp_m" in
    46003|46005|46011|46012)                 echo telecom; return 0 ;;
    46001|46006|46009)                       echo unicom;  return 0 ;;
    46000|46002|46004|46007|46008|46013|46017) echo mobile; return 0 ;;
    46015|46020)                             echo ctn;     return 0 ;;
    esac
    _axnp_a=$(axnp_prop gsm.sim.operator.alpha)
    [ -z "$_axnp_a" ] && _axnp_a=$(axnp_prop gsm.operator.alpha)
    _axnp_a=$(printf '%s' "$_axnp_a" | tr '[:upper:]' '[:lower:]' | cut -d',' -f1)
    case "$_axnp_a" in
    *cmcc*|*china\ mobile*|*中国移动*|*移动*) echo mobile;  return 0 ;;
    *cucc*|*china\ unicom*|*中国联通*|*联通*) echo unicom;  return 0 ;;
    *ctcc*|*china\ telecom*|*中国电信*|*电信*) echo telecom; return 0 ;;
    *cbn*|*broadcasting*|*中国广电*|*广电*)   echo ctn;     return 0 ;;
    esac
    echo auto
}

# ---------------------------------------------------------------------------
# 网络制式：5G / 4G / 3G / 2G / wifi / none
# ---------------------------------------------------------------------------
axnp_network_type() {
    # 与 AXNP_TEST_REG 配套：离线回归时直接给定制式，避免依赖真机 dumpsys
    [ -n "${AXNP_TEST_TYPE:-}" ] && { echo "$AXNP_TEST_TYPE"; return 0; }
    _axnp_c=${AXNP_CONN:-}
    [ -n "$_axnp_c" ] || _axnp_c=$(dumpsys connectivity 2>/dev/null | tr -d '\r')
    _axnp_w=0 _axnp_m=0
    printf '%s' "$_axnp_c" | grep -qE 'NetworkAgentInfo.*WIFI.*(CONNECTED|VALIDATED)' && _axnp_w=1
    printf '%s' "$_axnp_c" | grep -qE 'NetworkAgentInfo.*MOBILE.*(CONNECTED|VALIDATED)' && _axnp_m=1
    _axnp_t=$(axnp_prop gsm.network.type)
    if [ "$_axnp_m" = "1" ] || [ -n "$_axnp_t" ]; then
        case "$_axnp_t" in
        *NR*|*nr*)                    echo 5G; return 0 ;;
        *LTE*|*lte*)                  echo 4G; return 0 ;;
        *HSDPA*|*HSUPA*|*HSPA*|*UMTS*|*CDMA*|*EvDo*|*TDSCDMA*) echo 3G; return 0 ;;
        *EDGE*|*GPRS*|*GSM*)         echo 2G; return 0 ;;
        *)                            echo 4G; return 0 ;;
        esac
    fi
    [ "$_axnp_w" = "1" ] && { echo wifi; return 0; }
    cmd wifi status 2>/dev/null | grep -i 'Wi-Fi is' | grep -qi 'connected\|enabled' && { echo wifi; return 0; }
    echo none
}

# ---------------------------------------------------------------------------
# NR 信号：多格式 fallback + 范围校验
# ---------------------------------------------------------------------------
# 参数：$1 已采集的 registry 文本（可省略）；输出纯数字或空
_axnp_field() {
    _axnp_txt="$1"; shift
    for _axnp_pat in "$@"; do
        _axnp_v=$(printf '%s' "$_axnp_txt" | grep -oE "$_axnp_pat" | head -1)
        [ -z "$_axnp_v" ] && continue
        _axnp_v=$(printf '%s' "$_axnp_v" | grep -oE '[-]?[0-9]+' | tail -1)
        [ -z "$_axnp_v" ] && continue
        [ "$_axnp_v" = "2147483647" ] && continue
        printf '%s' "$_axnp_v"
        return 0
    done
    return 1
}

# 校验数值是否落在 AOSP 定义的合法域内，避免把 UNKNOWN / 脏值当真值
axnp_in_range() {
    case "$1" in
    ''|*[!0-9-]*) return 1 ;;
    esac
    [ "$1" -ge "$2" ] 2>/dev/null && [ "$1" -le "$3" ] 2>/dev/null
}

# SS-RSRP / CSI-RSRP / LTE RSRP 兜底，有效域 -156..-31
axnp_rsrp() {
    _axnp_r=${1:-$(axnp_registry)}
    _axnp_v=$(_axnp_field "$_axnp_r" 'ssRsrp = -?[0-9]+' 'mSsRsrp=-?[0-9]+' \
        'csiRsrp = -?[0-9]+' 'mCsiRsrp=-?[0-9]+' 'lteRsrp = -?[0-9]+' \
        'mLteRsrp=-?[0-9]+' 'mDbm=-?[0-9]+') || return 1
    axnp_in_range "$_axnp_v" -156 -31 || return 1
    printf '%s' "$_axnp_v"
}

# SS-SINR / CSI-SINR / LTE RSSNR 兜底，有效域 -23..40
axnp_sinr() {
    _axnp_r=${1:-$(axnp_registry)}
    _axnp_v=$(_axnp_field "$_axnp_r" 'ssSinr = -?[0-9]+' 'mSsSinr=-?[0-9]+' \
        'csiSinr = -?[0-9]+' 'mCsiSinr=-?[0-9]+' 'lteRssnr = -?[0-9]+' \
        'mLteRssnr=-?[0-9]+') || return 1
    axnp_in_range "$_axnp_v" -23 40 || return 1
    printf '%s' "$_axnp_v"
}

# SS-RSRQ / CSI-RSRQ / LTE RSRQ，有效域 -43..20
axnp_rsrq() {
    _axnp_r=${1:-$(axnp_registry)}
    _axnp_v=$(_axnp_field "$_axnp_r" 'ssRsrq = -?[0-9]+' 'mSsRsrq=-?[0-9]+' \
        'csiRsrq = -?[0-9]+' 'mCsiRsrq=-?[0-9]+' 'lteRsrq = -?[0-9]+' \
        'mLteRsrq=-?[0-9]+') || return 1
    axnp_in_range "$_axnp_v" -43 20 || return 1
    printf '%s' "$_axnp_v"
}

axnp_wifi_rssi() {
    _axnp_w=${1:-${AXNP_WIFI:-$(dumpsys wifi 2>/dev/null | tr -d '\r')}}
    printf '%s' "$_axnp_w" | grep -oE 'RSSI: [-]?[0-9]+' | head -1 | grep -oE '[-]?[0-9]+' | tail -1
}

axnp_wifi_speed() {
    _axnp_w=${1:-${AXNP_WIFI:-$(dumpsys wifi 2>/dev/null | tr -d '\r')}}
    printf '%s' "$_axnp_w" | grep -oE 'Link speed: [0-9]+' | head -1 | grep -oE '[0-9]+' | tail -1
}

# ---------------------------------------------------------------------------
# 公网延迟：成功输出整数毫秒，失败一律 "?"（不返回 "timeout" 这类混合哨兵）
# 依次尝试 223.5.5.5 / 119.29.29.29 / 114.114.114.114，可控超时
# ---------------------------------------------------------------------------
axnp_ping_ms() {
    [ -n "${AXNP_PING:-}" ] && { printf '%s' "$AXNP_PING"; return 0; }
    command -v ping >/dev/null 2>&1 || { echo '?'; return 1; }
    for _axnp_h in 223.5.5.5 119.29.29.29 114.114.114.114; do
        _axnp_o=$(ping -c 1 -W 2 "$_axnp_h" 2>/dev/null | grep 'time=' | head -1)
        [ -z "$_axnp_o" ] && continue
        _axnp_v=$(printf '%s' "$_axnp_o" | sed 's/.*time=\([0-9.]*\).*/\1/' | cut -d. -f1)
        case "$_axnp_v" in
        ''|*[!0-9]*) continue ;;
        *) printf '%s' "$_axnp_v"; return 0 ;;
        esac
    done
    echo '?'
    return 1
}

# ---------------------------------------------------------------------------
# 5G 假满格判定
#   RSRP ≥ -85（信号好）且满足任一：Ping > 200ms / SINR < 0 / Ping 失败
# stdout 输出原因（供日志与通知），返回 0=假满格 1=正常/数据不足
# ---------------------------------------------------------------------------
axnp_fake_5g() {
    _axnp_rsrp="$1" _axnp_sinr="$2" _axnp_ping="$3"
    case "$_axnp_rsrp" in
    ''|*[!0-9-]*) printf 'RSRP 不可用，不做假满格判定'; return 1 ;;
    esac
    # 越接近 0 越强：-80 强于 -85
    [ "$_axnp_rsrp" -ge -85 ] 2>/dev/null || { printf 'RSRP=%s 属真实弱信号'; return 1; }

    if [ "$_axnp_ping" = "?" ] || [ -z "$_axnp_ping" ]; then
        printf 'RSRP=%s(强) 但 Ping 完全失败（丢包）' "$_axnp_rsrp"
        return 0
    fi
    case "$_axnp_ping" in
    ''|*[!0-9]*) ;;
    *) [ "$_axnp_ping" -gt 200 ] 2>/dev/null && {
           printf 'RSRP=%s(强) 但 Ping=%sms > 200ms' "$_axnp_rsrp" "$_axnp_ping"; return 0; } ;;
    esac
    case "$_axnp_sinr" in
    ''|*[!0-9-]*) ;;
    *) [ "$_axnp_sinr" -lt 0 ] 2>/dev/null && {
           printf 'RSRP=%s(强) 但 SINR=%s < 0' "$_axnp_rsrp" "$_axnp_sinr"; return 0; } ;;
    esac
    printf 'RSRP=%s Ping=%s SINR=%s 均正常' "$_axnp_rsrp" "$_axnp_ping" "${_axnp_sinr:-?}"
    return 1
}

# ---------------------------------------------------------------------------
# 4 级综合判定（含 SINR 维度）
#   strong   RSSI ≥ -60 且 Ping < 80 且 SINR ≥ 10
#   critical SINR < 0 或 Ping > 200 或 RSSI < -90
#   weak     RSSI -75~-90 或 Ping 150~200
#   normal   其余
# ---------------------------------------------------------------------------
axnp_level() {
    _axnp_net="$1" _axnp_rssi="$2" _axnp_dbm="$3" _axnp_ping="$4" _axnp_sinr="$5"
    [ "$_axnp_net" = "none" ] && { echo no_network; return 0; }

    _axnp_abs=0
    case "$_axnp_rssi" in
    ''|*[!0-9-]*) ;;
    *)  if [ "$_axnp_rssi" -lt 0 ] 2>/dev/null; then _axnp_abs=$((-_axnp_rssi));
        else _axnp_abs="$_axnp_rssi"; fi ;;
    esac
    # 无 Wi-Fi 时用移动 dBm 兜底
    [ "$_axnp_abs" = "0" ] && case "$_axnp_dbm" in
    ''|*[!0-9-]*) ;;
    *)  if [ "$_axnp_dbm" -lt 0 ] 2>/dev/null; then _axnp_abs=$((-_axnp_dbm));
        else _axnp_abs="$_axnp_dbm"; fi ;;
    esac

    case "$_axnp_sinr" in
    ''|*[!0-9-]*) ;;
    *) [ "$_axnp_sinr" -lt 0 ] 2>/dev/null && { echo critical; return 0; } ;;
    esac
    case "$_axnp_ping" in
    ''|*[!0-9]*) [ "$_axnp_ping" = "?" ] && { echo critical; return 0; } ;;
    *)  [ "$_axnp_ping" -gt 200 ] 2>/dev/null && { echo critical; return 0; }
        [ "$_axnp_ping" -ge 150 ] 2>/dev/null && { echo weak; return 0; } ;;
    esac
    if [ "$_axnp_abs" -gt 0 ] 2>/dev/null; then
        [ "$_axnp_abs" -gt 90 ] 2>/dev/null && { echo critical; return 0; }
        [ "$_axnp_abs" -ge 75 ] 2>/dev/null && { echo weak; return 0; }
        [ "$_axnp_abs" -le 60 ] 2>/dev/null && [ "$_axnp_ping" != "?" ] &&
            [ "$_axnp_ping" -lt 80 ] 2>/dev/null &&
            case "$_axnp_sinr" in
            ''|*[!0-9-]*) ;;
            *) [ "$_axnp_sinr" -ge 10 ] 2>/dev/null && { echo strong; return 0; } ;;
            esac
    fi
    echo normal
}

# ---------------------------------------------------------------------------
# DoT 提供商表（Private DNS 用 private_dns_specifier，不是 private_dns_spec）
# ---------------------------------------------------------------------------
axnp_dot_table() {
    printf 'ali|dns.alidns.com|阿里 DNS（国内推荐）\n'
    printf 'tencent|dot.pub|腾讯 DNS\n'
    printf '360|dns.360.cn|360 DNS\n'
    printf 'adguard|dns.adguard.com|AdGuard（去广告）\n'
    printf 'dnspod|dns.pub|DNSPod\n'
    printf 'suning|dnshand.suning.com|苏宁 DNS\n'
}

axnp_dot_host() {
    case "$1" in
    ali|alidns)     echo dns.alidns.com ;;
    tencent|dot)    echo dot.pub ;;
    360|qihoo)      echo dns.360.cn ;;
    adguard|adg)    echo dns.adguard.com ;;
    dnspod|dns.pub) echo dns.pub ;;
    suning|mopo)    echo dnshand.suning.com ;;
    *)              echo "$1" ;;
    esac
}

# 逐家测速，输出 "主机|毫秒|结论"（供 bench / auto 使用）
axnp_dot_bench() {
    command -v ping >/dev/null 2>&1 || return 1
    axnp_dot_table | while IFS='|' read -r _axnp_id _axnp_h _axnp_n; do
        _axnp_o=$(ping -c 2 -W 2 "$_axnp_h" 2>/dev/null | grep 'time=' | tail -1)
        _axnp_v=$(printf '%s' "$_axnp_o" | sed 's/.*time=\([0-9.]*\).*/\1/' | cut -d. -f1)
        case "$_axnp_v" in
        ''|*[!0-9]*) printf '%s|?|%s 不可达\n' "$_axnp_h" "$_axnp_n" ;;
        *)           printf '%s|%s|%s\n' "$_axnp_h" "$_axnp_v" "$_axnp_n" ;;
        esac
    done
}

# 场景 DNS 预热域名表（用 ping -c1 触发系统解析缓存，不改任何设置）
axnp_prefetch_domains() {
    case "$1" in
    video)    echo www.douyin.com v.douyin.com api.amemv.com www.bilibili.com api.bilibili.com www.kuaishou.com www.ixigua.com www.iqiyi.com www.youku.com dns.alidns.com dot.pub ;;
    game)     echo dns.alidns.com dot.pub www.tencent.com www.netease.com www.mihoyo.com api.tencentcloudapi.com ;;
    social)   echo dns.alidns.com dot.pub dns.pub www.weixin.qq.com wx.qq.com www.qq.com mobile.qq.com im.qq.com ;;
    download) echo dns.alidns.com dot.pub www.baidu.com www.taobao.com www.jd.com pan.baidu.com www.123pan.com cdn.jsdelivr.net ;;
    vpn)      echo dns.alidns.com dot.pub www.cloudflare.com api.cloudflare.com www.google.com ;;
    *)        return 1 ;;
    esac
}
