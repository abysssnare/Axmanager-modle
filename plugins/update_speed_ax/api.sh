#!/system/bin/sh
# =============================================================================
# update_speed_ax — 更新下载测速与线路诊断（只读）
# -----------------------------------------------------------------------------
# 全部写入仅限本模块 .state/ 下的本地缓存与可选镜像地址，不触碰任何系统设置，
# 因此无需回滚日志；测速结果同时供 WebUI metrics 与 sources 列表读取。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
. "$MODDIR/scripts/update_probe.sh"
. "$MODDIR/scripts/update_sources.sh"
ax_init "$MODDIR"

CACHE="$AX_STATE/probe.tsv"
MIRROR_CONF="$AX_STATE/mirror.conf"

# 读取上次测速缓存的某一列（route|proxy|dns|speed|cdn|verdict）
_cached() {
    [ -f "$CACHE" ] || { printf '未测速'; return; }
    awk -F'\t' -v k="$1" '$1==k { print $2; exit }' "$CACHE" 2>/dev/null | head -1
}
_cache_set() {
    mkdir -p "$AX_STATE" 2>/dev/null
    printf '%s\t%s\n' "$1" "$2" >>"$CACHE"
}

# 优先选体积略大的校验和文件还是小插件包？小插件包更能反映吞吐，
# 但 SHA256SUMS.txt 一定存在；bench 默认用脚本注入的 AXUP_PROBE_ZIP。
_probe_url() {
    [ -n "$1" ] && { printf '%s' "$1"; return 0; }
    printf '%s' "${AXUP_PROBE_ZIP:-${AXUP_PROBE_SHA:-}}"
}

# 展开下载源：GitHub 直连（国外） + 用户自配镜像（国内/未标记）
_sources_list() {
    _base="$AXUP_DIRECT_BASE"
    printf 'GitHub 直连|国外 · 官方 Release，302 跳转至 objects.githubusercontent.com|国外|intl|%s\n' "$_base"

    _extra=''
    [ -f "$MIRROR_CONF" ] && _extra=$(cat "$MIRROR_CONF" 2>/dev/null | tr -d '\r\n')
    [ -z "$_extra" ] && _extra="${AXUP_MIRROR:-}"
    [ -z "$_extra" ] && _extra="${AXUP_MIRROR_BASES:-}"
    if [ -n "$_extra" ]; then
        oldIFS=$IFS; IFS=','
        for _m in $_extra; do
            IFS=$oldIFS
            _m=$(printf '%s' "$_m" | sed 's#^/*##; s#/$##')
            [ -z "$_m" ] && continue
            _rg=$(axup_region_of "$_m")
            [ "$_rg" = '未标记' ] && _rg='未标记'
            _pill=$([ "$_rg" = '国内' ] && echo 'cn' || echo 'intl')
            printf '自定义镜像|用户自配前缀 · 请确认可信后再使用|%s|%s|%s\n' \
                "$_rg" "$_pill" "$_m"
            IFS=','
        done
        IFS=$oldIFS
    fi
}

_do_bench() {
    _url=$(_probe_url "$1")
    if [ -z "$_url" ]; then
        ax_err "未找到探测目标地址（update_sources.sh 缺失）"
        ax_result fail
        return 1
    fi
    ax_head "HTTP 下载实测"
    ax_step "目标：$_url"
    axup_route_classify >/dev/null
    axup_verdict >/dev/null
    _st=$(axup_proxy_state)
    _res=$(axup_http_probe "$_url")
    _kbps=$(printf '%s' "$_res" | cut -d'|' -f1)
    _bytes=$(printf '%s' "$_res" | cut -d'|' -f2)
    _secs=$(printf '%s' "$_res" | cut -d'|' -f3)
    _code=$(printf '%s' "$_res" | cut -d'|' -f4)
    _cdn=$(printf '%s' "$_res" | cut -d'|' -f5)
    _rg=$(axup_region_of "$_cdn")

    rm -f "$CACHE" 2>/dev/null
    _cache_set route "$AXUP_ROUTE"
    _cache_set proxy "$(printf '%s' "$_st" | cut -d'|' -f1)"
    _cache_set dns "$(printf '%s' "$_st" | cut -d'|' -f4)"
    _cache_set speed "$_kbps"
    _cache_set cdn "$_cdn"
    _cache_set verdict "$AXUP_VERDICT"

    ax_info "出口线路：$AXUP_ROUTE（$AXUP_ROUTE_REASON）"
    ax_info "代理状态：$(printf '%s' "$_st" | cut -d'|' -f1) / 壳层 $(printf '%s' "$_st" | cut -d'|' -f2) / VPN $(printf '%s' "$_st" | cut -d'|' -f5)"
    if [ "$_kbps" = '?' ]; then
        ax_warn "无法取得 HTTP 下载速率（状态 $_code）：系统缺少 curl/wget 或请求失败；不以 ping 冒充速度"
        ax_info "排障建议见「线路与节点诊断」"
        ax_result partial
        return 0
    fi
    ax_ok "HTTP 实测 ${_kbps} KB/s · ${_bytes} 字节 / ${_secs}s · HTTP ${_code}"
    ax_info "最终 CDN：$_cdn（$_rg 标签）"
    ax_info "节点判定：$AXUP_VERDICT — $AXUP_VERDICT_REASON"
    ax_result ok
}

_do_route() {
    ax_head "线路与节点诊断"
    _st=$(axup_proxy_state)
    axup_route_classify >/dev/null
    axup_verdict >/dev/null
    ax_info "系统 HTTP 代理：$(printf '%s' "$_st" | cut -d'|' -f1)"
    ax_info "壳层代理变量：$(printf '%s' "$_st" | cut -d'|' -f2)"
    ax_info "DNS1 / Private DNS：$(printf '%s' "$_st" | cut -d'|' -f3) / $(printf '%s' "$_st" | cut -d'|' -f4)"
    ax_info "VPN 接口：$(printf '%s' "$_st" | cut -d'|' -f5)"
    ax_info "国内锚点 223.5.5.5：${AXUP_CN_MS}ms · 国外锚点 1.1.1.1：${AXUP_INTL_MS}ms"
    ax_info "线路：$AXUP_ROUTE — $AXUP_ROUTE_REASON"
    ax_warn "判定：$AXUP_VERDICT — $AXUP_VERDICT_REASON"
    axup_diagnose | while IFS= read -r _l; do [ -n "$_l" ] && ax_info "$_l"; done
    ax_result ok
}

_do_export() {
    ax_head "更新下载诊断报告（可复制）"
    _st=$(axup_proxy_state)
    axup_route_classify >/dev/null
    axup_verdict >/dev/null
    printf '### 更新下载诊断 · %s\n\n' "$(getprop ro.product.model 2>/dev/null)"
    printf '| 项目 | 结果 |\n|------|------|\n'
    printf '| 出口线路 | %s（%s） |\n' "$AXUP_ROUTE" "$AXUP_ROUTE_REASON"
    printf '| 节点判定 | %s（%s） |\n' "$AXUP_VERDICT" "$AXUP_VERDICT_REASON"
    printf '| 系统/壳层代理 | %s / %s |\n' "$(printf '%s' "$_st" | cut -d'|' -f1)" "$(printf '%s' "$_st" | cut -d'|' -f2)"
    printf '| DNS1 / DoT | %s / %s |\n' "$(printf '%s' "$_st" | cut -d'|' -f3)" "$(printf '%s' "$_st" | cut -d'|' -f4)"
    printf '| 锚点延迟 | 国内 %sms / 国外 %sms |\n' "$AXUP_CN_MS" "$AXUP_INTL_MS"
    printf '| HTTP 实测 | %s KB/s · 最终 CDN %s |\n' "$(_cached speed)" "$(_cached cdn)"
    printf '\n<sub>由 update_speed_ax 生成；只读诊断，未修改任何系统设置。</sub>\n'
    ax_result ok
}

ax_status() {
    _st=$(axup_proxy_state)
    ax_json_begin
    ax_json_kv "route" "$(_cached route)"
    ax_json_kv "proxy" "$(_cached proxy)"
    ax_json_kv "dns" "$(_cached dns)"
    ax_json_kv "speed" "$(_cached speed)"
    ax_json_kv "cdn" "$(_cached cdn)"
    ax_json_kv "verdict" "$(_cached verdict)"
    ax_json_end
}

ax_custom() {
    case "$1" in
    bench) _do_bench "$2" ;;
    route|diagnose) _do_route ;;
    sources)
        _sources_list
        ax_result ok
        ;;
    items)
        _sources_list
        ax_result ok
        ;;
    export) _do_export ;;
    setmirror)
        [ -z "$2" ] && { ax_err "用法：setmirror https://你的镜像前缀"; ax_result fail; return 1; }
        case "$2" in
        https://*) ;;
        *) ax_err "镜像地址必须使用 https://"; ax_result fail; return 1 ;;
        esac
        mkdir -p "$AX_STATE" 2>/dev/null
        printf '%s\n' "${2%/}" >"$MIRROR_CONF"
        ax_ok "已记录自定义镜像（仅本模块本地状态，可随时清除）"
        ax_result ok
        ;;
    clearmirror)
        rm -f "$MIRROR_CONF" 2>/dev/null
        ax_ok "已清除自定义镜像"
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

. "$MODDIR/scripts/dispatch.sh"
