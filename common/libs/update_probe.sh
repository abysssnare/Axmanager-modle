#!/system/bin/sh
# =============================================================================
# update_probe.sh — 原地更新下载链路探测（只读共享库）
# -----------------------------------------------------------------------------
# 为什么需要它：
#   1. updates/<id>.json 的 zipUrl 指向 github.com/releases/download/...，
#      实际下载会 302 跳转到 objects.githubusercontent.com / release-assets.*。
#      代理规则只匹配 github.com 时，真正的文件下载仍走国内线路。
#   2. Android 的 `settings global http_proxy` 只影响系统URLConnection /
#      DownloadManager；AxManager 内置下载器与 shell wget/curl 默认不读它，
#      VPN 模式节点则按 UID 分流，若未包含 AxManager/shell 就会绕过节点。
#   3. ICMP ping 测的是另一条路径的延迟，不能代表 HTTP 下载吞吐，
#      所以「下载测速」必须用真实 HTTP 请求，拿不到工具就如实报未知。
#
# 约定：所有函数只读系统状态，不写任何 settings / 文件；
#       测速临时文件只落在 TMPDIR 且用完即删。
#       可用 AXUP_CURL / AXUP_WGET / AXUP_PING / AXUP_PROXY / AXUP_DNS1 /
#       AXUP_DOT / AXUP_SOURCES_FILE 在离线回归中注入替身。
# =============================================================================

AXUP_CN_HOSTS='ghproxy|ghfast|gh-proxy|gitee|jsdelivr|npmmirror|fastly|cdn\.jsdelivr'
AXUP_INT_HOSTS='github\.com|githubusercontent\.com|raw\.githubusercontent|objects\.githubusercontent|release-assets\.githubusercontent'
AXUP_TIMEOUT=12

# ---------------------------------------------------------------- 国内/国外标签
# 按最终主机名判定线路归属，输出：国内 / 国外 / 未标记
axup_region_of() {
    _axup_u=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
    # case 模式不支持变量内的 | 分支，这里用 grep -E 做主机匹配
    if printf '%s\n' "$_axup_u" | grep -Eq "$AXUP_CN_HOSTS"; then
        echo '国内'
    elif printf '%s\n' "$_axup_u" | grep -Eq "$AXUP_INT_HOSTS"; then
        echo '国外'
    else
        echo '未标记'
    fi
}

# ---------------------------------------------------------------- 代理与 DNS 状态
# 输出用 | 分隔的 5 段：系统HTTP代理|Shell代理|DNS1|PrivateDNS|VPN迹象
axup_proxy_state() {
    _axup_sys=${AXUP_PROXY:-}
    if [ -z "$_axup_sys" ] && command -v settings >/dev/null 2>&1; then
        _axup_sys=$(settings get global http_proxy 2>/dev/null | tr -d '\r')
    fi
    [ "$_axup_sys" = 'null' ] && _axup_sys=''
    [ "$_axup_sys" = ':0' ] && _axup_sys=''

    _axup_env="${https_proxy:-${HTTPS_PROXY:-${http_proxy:-${HTTP_PROXY:-}}}}"
    _axup_dns=${AXUP_DNS1:-}
    if [ -z "$_axup_dns" ] && command -v getprop >/dev/null 2>&1; then
        _axup_dns=$(getprop net.dns1 2>/dev/null | tr -d '\r')
    fi
    _axup_dot=${AXUP_DOT:-}
    if [ -z "$_axup_dot" ] && command -v settings >/dev/null 2>&1; then
        _axup_dot=$(settings get global private_dns_specifier 2>/dev/null | tr -d '\r')
    fi
    [ "$_axup_dot" = 'null' ] && _axup_dot=''

    _axup_vpn='无'
    if command -v ip >/dev/null 2>&1; then
        ip addr 2>/dev/null | grep -q 'tun0' && _axup_vpn='tun0'
    fi
    printf '%s|%s|%s|%s|%s\n' \
        "${_axup_sys:-未设置}" "${_axup_env:-未设置}" "${_axup_dns:-未知}" \
        "${_axup_dot:-未启用}" "$_axup_vpn"
}

# ---------------------------------------------------------------- 单主机延迟
axup_ping_anchor() {
    _axup_h="$1"
    _axup_p=${AXUP_PING:-ping}
    command -v "$_axup_p" >/dev/null 2>&1 || { echo '?'; return 1; }
    _axup_o=$("$_axup_p" -c 1 -W 2 "$_axup_h" 2>/dev/null | grep 'time=' | head -1)
    _axup_v=$(printf '%s' "$_axup_o" | sed 's/.*time=\([0-9.]*\).*/\1/' | cut -d. -f1)
    case "$_axup_v" in
    ''|*[!0-9]*) echo '?' ; return 1 ;;
    *) printf '%s' "$_axup_v" ;;
    esac
}

# ---------------------------------------------------------------- 线路判定
# 用「国内锚点 223.5.5.5」与「国外锚点 1.1.1.1」的延迟差判断大致出口；
# 有代理时仍对比锚点，以识别「设了代理但流量没走代理」。
# 结果写入 AXUP_ROUTE / AXUP_ROUTE_REASON，stdout 输出 AXUP_ROUTE。
axup_route_classify() {
    _axup_st=$(axup_proxy_state)
    _axup_sys=$(printf '%s' "$_axup_st" | cut -d'|' -f1)
    _axup_env=$(printf '%s' "$_axup_st" | cut -d'|' -f2)
    _axup_vpn=$(printf '%s' "$_axup_st" | cut -d'|' -f5)
    _axup_proxied=0
    case "$_axup_sys:$_axup_env:$_axup_vpn" in
    *未设置*未设置*无*) _axup_proxied=0 ;;
    *) _axup_proxied=1 ;;
    esac

    _axup_cn=$(axup_ping_anchor 223.5.5.5)
    _axup_intl=$(axup_ping_anchor 1.1.1.1)
    AXUP_CN_MS="$_axup_cn"
    AXUP_INTL_MS="$_axup_intl"

    if [ "$_axup_cn" = '?' ] && [ "$_axup_intl" = '?' ]; then
        AXUP_ROUTE='未判定'
        AXUP_ROUTE_REASON='国内外锚点均不可达，无法判断出口线路（不等于下载失败）'
    elif [ "$_axup_intl" = '?' ]; then
        AXUP_ROUTE='国外受限'
        AXUP_ROUTE_REASON="国外锚点不可达（国内 ${_axup_cn}ms），GitHub 直连大概率慢或超时"
    elif [ "$_axup_cn" != '?' ] && [ "$_axup_intl" -gt "$((_axup_cn + 80))" ] 2>/dev/null; then
        AXUP_ROUTE="$([ "$_axup_proxied" -eq 1 ] && echo '国内·代理未生效' || echo '国内直连')"
        AXUP_ROUTE_REASON="国外锚点 ${_axup_intl}ms 明显高于国内 ${_axup_cn}ms，出口仍偏国内"
    else
        AXUP_ROUTE="$([ "$_axup_proxied" -eq 1 ] && echo '国外·代理' || echo '国外直连')"
        AXUP_ROUTE_REASON="国外锚点 ${_axup_intl}ms / 国内 ${_axup_cn}ms，出口可达境外"
    fi
    printf '%s' "$AXUP_ROUTE"
}

# ---------------------------------------------------------------- 真实 HTTP 测速
# 输入 URL，输出：KB/s|字节|耗时秒|HTTP状态|最终主机
# 无 curl / wget 时一律输出 ?|?|?|no-tool|?，绝不拿 ICMP ping 冒充下载速度。
axup_http_probe() {
    _axup_url="$1"
    _axup_curl=${AXUP_CURL:-curl}
    _axup_wget=${AXUP_WGET:-wget}

    if command -v "$_axup_curl" >/dev/null 2>&1; then
        _axup_raw=$("$_axup_curl" -sS -L -o /dev/null -m "$AXUP_TIMEOUT" \
            -w '%{size_download}\t%{time_total}\t%{http_code}\t%{url_effective}' "$_axup_url" 2>/dev/null)
        _axup_b=$(printf '%s' "$_axup_raw" | cut -f1)
        _axup_t=$(printf '%s' "$_axup_raw" | cut -f2)
        _axup_c=$(printf '%s' "$_axup_raw" | cut -f3)
        _axup_e=$(printf '%s' "$_axup_raw" | cut -f4)
        case "$_axup_b" in
        ''|*[!0-9]*) echo '?|?|?|fail|?'; return 1 ;;
        esac
        _axup_host=$(printf '%s' "${_axup_e:-$_axup_url}" | sed 's#^https\?://##' | cut -d/ -f1)
        _axup_kbps='?'
        if [ -n "$_axup_t" ] && [ "$_axup_t" != '0' ] 2>/dev/null; then
            _axup_kbps=$(awk -v b="$_axup_b" -v t="$_axup_t" 'BEGIN{printf "%d", (b/1024)/t}')
        fi
        printf '%s|%s|%s|%s|%s\n' "$_axup_kbps" "$_axup_b" "${_axup_t:-?}" "${_axup_c:-?}" "$_axup_host"
        return 0
    fi

    if command -v "$_axup_wget" >/dev/null 2>&1; then
        _axup_tmp="${TMPDIR:-/data/local/tmp}/axup_probe.$$"
        _axup_s=$(date +%s 2>/dev/null || echo 0)
        "$_axup_wget" -q -O "$_axup_tmp" -T "$AXUP_TIMEOUT" "$_axup_url" >/dev/null 2>&1
        _axup_rc=$?
        _axup_e=$(date +%s 2>/dev/null || echo 0)
        _axup_b=$([ -f "$_axup_tmp" ] && wc -c <"$_axup_tmp" | tr -d ' ' || echo 0)
        rm -f "$_axup_tmp" 2>/dev/null
        [ "$_axup_rc" -ne 0 ] && { echo '?|?|?|fail|?'; return 1; }
        _axup_dt=$((_axup_e - _axup_s))
        [ "$_axup_dt" -lt 1 ] && _axup_dt=1
        _axup_kbps=$((_axup_b / 1024 / _axup_dt))
        printf '%s|%s|%s|200|%s\n' "$_axup_kbps" "$_axup_b" "$_axup_dt" "$(printf '%s' "$_axup_url" | sed 's#^https\?://##' | cut -d/ -f1)"
        return 0
    fi

    echo '?|?|?|no-tool|?'
    return 1
}

# ---------------------------------------------------------------- 节点生效判定
# 结合「是否配置代理」与「国内外锚点延迟差」给出可执行的结论。
axup_verdict() {
    _axup_st=$(axup_proxy_state)
    _axup_sys=$(printf '%s' "$_axup_st" | cut -d'|' -f1)
    _axup_env=$(printf '%s' "$_axup_st" | cut -d'|' -f2)
    _axup_vpn=$(printf '%s' "$_axup_st" | cut -d'|' -f5)
    _axup_cn=${AXUP_CN_MS:-}
    _axup_intl=${AXUP_INTL_MS:-}
    [ -z "$_axup_cn" ] && _axup_cn=$(axup_ping_anchor 223.5.5.5)
    [ -z "$_axup_intl" ] && _axup_intl=$(axup_ping_anchor 1.1.1.1)

    case "$_axup_sys:$_axup_env:$_axup_vpn" in
    *未设置*未设置*无*)
        AXUP_VERDICT='未检测到节点'
        AXUP_VERDICT_REASON='系统/壳层均未设置代理且无 tun0；GitHub 直连通常走国内出口'
        ;;
    *)
        if [ "$_axup_cn" != '?' ] && [ "$_axup_intl" != '?' ] &&
           [ "$_axup_intl" -gt "$((_axup_cn + 80))" ] 2>/dev/null; then
            AXUP_VERDICT='节点未生效于下载'
            AXUP_VERDICT_REASON='已设置代理/VPN，但境外锚点仍明显慢于国内：请检查分流规则是否放行 AxManager(shell/2000) 与 objects.githubusercontent.com'
        else
            AXUP_VERDICT='节点可能已生效'
            AXUP_VERDICT_REASON='境外锚点延迟接近或优于国内；仍应以 HTTP 实测速率为准（见 bench 结果）'
        fi
        ;;
    esac
    printf '%s' "$AXUP_VERDICT"
}

# ---------------------------------------------------------------- 排障说明
axup_diagnose() {
    cat <<'EOF'
GitHub Release 下载的实际链路是 github.com → 302 跳转 → objects.githubusercontent.com，
所以「开了节点还只有国内速度」通常不是测速误差，而是以下之一：
1) 节点按 APP/UID 分流，未包含 AxManager 或 com.android.shell(uid 2000)；
2) 分流规则只匹配 github.com，漏掉 objects.githubusercontent.com / release-assets.*；
3) settings global http_proxy 只影响系统 DownloadManager，不影响内置下载器与 shell；
4) DNS / TCP 连接复用旧线路：开节点后建议短暂开关飞行模式或刷新 DoT 再测；
5) ICMP ping 不代表 HTTP 吞吐，必须用 bench 的真实 HTTP 下载速率判断。
EOF
}
