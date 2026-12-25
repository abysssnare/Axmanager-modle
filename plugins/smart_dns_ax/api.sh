#!/system/bin/sh
# =============================================================================
# smart_dns_ax — 智能 DoT 与 DNS 预热
# -----------------------------------------------------------------------------
# 【边界】Private DNS (DoT) 只能通过 settings global private_dns_mode +
#        private_dns_specifier 控制；改 /system/etc/hosts 需要 root，做不到。
# 【修正】private_dns_spec 是旧键，新版 Android 不读取；本插件只用 specifier。
# 【稳妥】自动优选必须真的测得通；全部不可达时退回 opportunistic，
#        而不是把用户指向一个连不上的 DoT 主机（对方实现的做法）。
# 【可逆】mode 与 specifier 都走 ax_set_global / ax_unset，记真实原值。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
. "$MODDIR/scripts/net_probe.sh"
ax_init "$MODDIR"

AX_DEFAULT_PROFILE=auto
DNS_BENCH="$AX_STATE/dns.tsv"

_dns_host() {
    ax_set_global private_dns_mode hostname
    ax_set_global private_dns_specifier "$1"
    if [ "$(ax_get global private_dns_specifier)" = "$1" ]; then
        ax_ok "Private DNS 已指向 $1（private_dns_specifier 回读一致）"
    else
        ax_warn "specifier 回读不一致，ROM 可能改写了该键"
    fi
}

_dns_auto_mode() {
    ax_set_global private_dns_mode opportunistic
    ax_unset global private_dns_specifier
    ax_ok "已切换为自动 DoT（opportunistic），保留防泄漏能力"
}

# 测速：结果写 dns.tsv 供 WebUI 状态读取，最优主机输出到 stdout
_bench() {
    : >"$DNS_BENCH" 2>/dev/null
    axnp_dot_bench >"$AX_STATE/.bench.raw" 2>/dev/null || { rm -f "$AX_STATE/.bench.raw"; return 1; }
    _best='' _bestms=99999
    while IFS='|' read -r _h _ms _note; do
        printf '%s|%s|%s\n' "$_h" "$_ms" "$_note" >>"$DNS_BENCH"
        case "$_ms" in ''|*[!0-9]*) continue ;; esac
        if [ "$_ms" -lt "$_bestms" ] 2>/dev/null; then _bestms="$_ms"; _best="$_h"; fi
    done <"$AX_STATE/.bench.raw"
    rm -f "$AX_STATE/.bench.raw"
    printf '%s' "$_best"
}

_prefetch() {
    _scene="$1"
    [ -n "${AXNP_SKIP_PREFETCH:-}" ] && return 0
    command -v ping >/dev/null 2>&1 || { ax_info "系统未提供 ping，跳过 DNS 预热"; return 0; }
    case "$_scene" in
    video|game|social|download) ;;
    *) _scene=game ;;
    esac
    _list=$(axnp_prefetch_domains "$_scene")
    ( for _d in $_list; do ping -c 1 -W 1 "$_d" >/dev/null 2>&1; done ) &
    ax_info "已后台预热 $_scene 场景域名"
}

apply_profile() {
    case "$1" in
    auto)
        ax_step "智能优选：逐家测速 6 个 DoT 提供商"
        _h=$(_bench)
        if [ -n "$_h" ]; then
            ax_info "最优主机 $_h"
            _dns_host "$_h"
        else
            ax_warn "6 家提供商全部不可达，不硬写不可达主机，改用自动 DoT"
            _dns_auto_mode
        fi
        ;;
    ali)      _dns_host dns.alidns.com ;;
    tencent)  _dns_host dot.pub ;;
    360)      _dns_host dns.360.cn ;;
    adguard)  _dns_host dns.adguard.com ;;
    dnspod)   _dns_host dns.pub ;;
    suning)   _dns_host dnshand.suning.com ;;
    opportunistic)
        _dns_auto_mode
        ;;
    off)
        ax_set_global private_dns_mode off
        ax_unset global private_dns_specifier
        ax_ok "Private DNS 已关闭（主机键已按原值记录，可回滚）"
        ;;
    *) return 1 ;;
    esac
    return 0
}

ax_custom() {
    case "$1" in
    bench)
        ax_head "DoT 提供商测速"
        _h=$(axnp_dot_bench)
        if [ -z "$_h" ]; then
            ax_warn "系统未提供 ping，无法测速"
            ax_result fail
            return 1
        fi
        printf '%s\n' "$_h" | while IFS='|' read -r _a _b _c; do
            ax_info "$_a → ${_b}ms · $_c"
        done
        _best=$(printf '%s\n' "$_h" | awk -F'|' '$2 ~ /^[0-9]+$/ { if (!n || $2+0 < n) { n=$2+0; h=$1 } } END { print h }')
        [ -n "$_best" ] && ax_ok "最优：$_best" || ax_warn "全部不可达，建议保持自动 DoT"
        ax_result ok
        ;;
    providers)
        axnp_dot_table | while IFS='|' read -r _id _h _n; do
            printf '%s|%s · %s|%s|dim\n' "$_n" "$_h" "$_id" "DoT"
        done
        ax_result ok
        ;;
    setdns)
        _h="$2"
        [ -n "$_h" ] || { ax_err "缺少 DoT 主机名"; ax_result fail; return 1; }
        case "$_h" in
        *[!A-Za-z0-9.-]*) ax_err "主机名含非法字符：$_h"; ax_result fail; return 1 ;;
        esac
        ax_head "自定义 DoT 主机"
        _dns_host "$_h"
        ax_result ok
        ;;
    check)
        ax_head "DoT 853 端口自检"
        _h=$(ax_get global private_dns_specifier)
        [ "$_h" = "null" ] || [ -z "$_h" ] && _h=$(ax_get global private_dns_mode)
        ax_info "当前模式 = $(ax_get global private_dns_mode)"
        ax_info "当前主机 = $(ax_get global private_dns_specifier)"
        if [ -n "$_h" ] && [ "$_h" != "null" ] && [ "$_h" != "off" ] &&
           [ "$_h" != "opportunistic" ] && [ "$_h" != "hostname" ]; then
            if command -v nc >/dev/null 2>&1 && nc -w 3 -z "$_h" 853 2>/dev/null; then
                ax_ok "$_h:853 可达"
            elif command -v ping >/dev/null 2>&1 && ping -c 1 -W 2 "$_h" >/dev/null 2>&1; then
                ax_warn "$_h 主机可达，但 853 端口未能确认（nc 不可用或被过滤）"
            else
                ax_err "$_h 不可达，当前 Private DNS 会导致解析失败"
            fi
        else
            ax_info "未指定 DoT 主机，无需端口检查"
        fi
        ax_result ok
        ;;
    prefetch)
        _scene="$2"
        [ -z "$_scene" ] && _scene=game
        _prefetch "$_scene"
        ax_ok "已触发 $_scene 场景 DNS 预热"
        ax_result ok
        ;;
    export)
        ax_head "DNS 状态报告（可复制）"
        printf '### 智能 DoT · %s %s (API %s)\n\n' \
            "$(axnp_prop ro.product.brand)" "$(axnp_prop ro.product.model)" "$(ax_api)"
        printf '| 项目 | 值 |\n|------|------|\n'
        printf '| DNS 模式 | %s |\n' "$(ax_get global private_dns_mode)"
        printf '| 生效主机键 private_dns_specifier | %s |\n' "$(ax_get global private_dns_specifier)"
        printf '| 提供商数量 | 6（阿里/腾讯/360/AdGuard/DNSPod/苏宁） |\n'
        printf '| 上次测速最优 | %s |\n' "$(awk -F'|' '$2 ~ /^[0-9]+$/ { if (!n || $2+0 < n) { n=$2+0; h=$1 } } END { print h ? h " (" n "ms)" : "无记录" }' "$DNS_BENCH" 2>/dev/null)"
        printf '\n<sub>由 smart_dns_ax 生成；所有写入均有回滚日志。</sub>\n'
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    _h=$(ax_get global private_dns_specifier)
    [ "$_h" = "null" ] && _h=''
    _best=$(awk -F'|' '$2 ~ /^[0-9]+$/ { if (!n || $2+0 < n) { n=$2+0; h=$1 } } END { print h }' "$DNS_BENCH" 2>/dev/null)
    _ms=$(awk -F'|' '$2 ~ /^[0-9]+$/ { if (!n || $2+0 < n) { n=$2+0 } } END { print n }' "$DNS_BENCH" 2>/dev/null)
    ax_json_begin
    ax_json_kv profile "$(ax_profile_load)"
    ax_json_kv mode "$(ax_get global private_dns_mode)"
    ax_json_kv host "${_h:-未指定}"
    ax_json_kv provider "${_best:-自动/未测速}"
    ax_json_kv latency "${_ms:-?}"
    ax_json_kv spec private_dns_specifier
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
