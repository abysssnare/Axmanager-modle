#!/system/bin/sh
# =============================================================================
# oem_compat_ax — OEM 兼容性探针
# -----------------------------------------------------------------------------
# 静态矩阵（common/libs/oem_matrix.sh）+ 动态四态实测，二者互补：
#   矩阵回答「这个键在本品牌该不该写」，实测回答「这台机器的 settings 写不写得动」。
# 探测键 ax_oem_probe_* 由本进程临时创建、读完立即删除，不进回滚日志，
# 源码里以 # ax-raw-write 显式豁免构建器的裸写入检查。
# 全程不写任何系统参数键，因此没有回滚按钮。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
. "$MODDIR/scripts/oem_matrix.sh"
ax_init "$MODDIR"

OEM_OUT="$AX_STATE/oem.tsv"
OEM_ERR="$AX_STATE/.oem.err"
OEM_KEY="ax_oem_probe_$$"
OEM_KEYS="preferred_network_mode preferred_network_mode1 nr_sa_mode enable_nr_dc endc_capability nr_handover_enabled vonr_enabled volte_vt_enabled wifi_enhanced_mac_randomization_enabled wifi_persistent_group_remove_delay_ms"

# 四态：可用 / 无回显 / 被拒 / 不支持
_probe_settings() {
    # ax-raw-write: 探测键由本进程临时创建、读完立即删除，不污染回滚日志
    settings put global "$OEM_KEY" 1 2>"$OEM_ERR"
    _rc=$?
    _got=$(settings get global "$OEM_KEY" 2>/dev/null | tr -d '\r')
    # ax-raw-write: 删除同一枚临时探测键，属探测自身的收尾
    settings delete global "$OEM_KEY" >/dev/null 2>&1
    if [ "$_rc" -ne 0 ]; then
        case "$(cat "$OEM_ERR" 2>/dev/null)" in
        *"not found"*|*"Unknown command"*|*"unrecognized"*) echo missing ;;
        *) echo denied ;;
        esac
    elif [ "$_got" = "1" ]; then
        echo ok
    else
        echo noecho
    fi
}

_state_cn() {
    case "$1" in
    ok) echo 可用 ;; noecho) echo 无回显 ;; denied) echo 被拒 ;;
    missing) echo 不支持 ;; *) echo 未测 ;;
    esac
}

_run_probe() {
    ax_head "OEM 兼容性实测"
    ax_info "$(axom_summary)"
    _four=$(_probe_settings)
    ax_info "settings 写入实测：$(_state_cn "$_four")（临时键已删除）"
    : >"$OEM_OUT" 2>/dev/null
    for _k in $OEM_KEYS; do
        _st=$(axom_key_state "$_k")
        printf '%s\t%s\t%s\t%s\n' "$_k" "$_st" "$(axom_key_desc "$_st")" "$_four" >>"$OEM_OUT"
    done
    _okc=0 _skipc=0 _repc=0
    for _k in $OEM_KEYS; do
        case "$(axom_key_state "$_k")" in
        ok) _okc=$((_okc + 1)) ;;
        skip) _skipc=$((_skipc + 1)) ;;
        replace:*) _repc=$((_repc + 1)) ;;
        esac
    done
    ax_head "结果：可写 $_okc · 跳过 $_skipc · 替换 $_repc"
    awk -F'\t' '{ printf "%-46s %s\n", $1, $3 }' "$OEM_OUT"
    if [ "$_four" = "noecho" ] || [ "$_four" = "denied" ]; then
        ax_warn "本机 settings 写入$(_state_cn "$_four")，依赖 settings 的插件会静默失效"
    fi
    ax_result ok
    return 0
}

ax_custom() {
    case "$1" in
    probe)
        _run_probe
        ;;
    matrix)
        ax_head "本机 OEM 兼容性矩阵"
        ax_info "$(axom_summary)"
        for _k in $OEM_KEYS; do
            _st=$(axom_key_state "$_k")
            ax_info "$_k → $(axom_key_desc "$_st")"
        done
        ax_result ok
        ;;
    keys)
        [ -f "$OEM_OUT" ] || { ax_warn "还没有探测记录，点上方「开始实测」"; ax_result ok; exit 0; }
        awk -F'\t' '{
            t = ($2 == "ok" ? "ok" : ($2 == "skip" ? "warn" : "dim"));
            printf "%s|%s · 实测 %s|%s|%s\n", $1, $3, $4, $2, t
        }' "$OEM_OUT"
        ax_result ok
        ;;
    export)
        [ -f "$OEM_OUT" ] || { ax_warn "还没有探测记录，请先运行一次「开始实测」"; ax_result fail; return 1; }
        ax_head "兼容性报告（可复制）"
        printf '### %s %s · Android API %s · %s\n\n' \
            "$(axom_prop ro.product.brand)" "$(axom_prop ro.product.model)" "$(axom_api)" "$(axom_soc)"
        printf '%s\n\n' "$(axom_summary)"
        printf '| 系统键 | 矩阵结论 | settings 实测 |\n|------|------|------|\n'
        awk -F'\t' '{ printf "| `%s` | %s | %s |\n", $1, $3, $4 }' "$OEM_OUT"
        printf '\n<sub>由 oem_compat_ax 生成；探测值已全部还原。</sub>\n'
        ax_result ok
        ;;
    clear)
        rm -f "$OEM_OUT" "$OEM_ERR" 2>/dev/null
        ax_ok "探测记录已清除（系统设置未改动）"
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    _ok=0
    [ -f "$OEM_OUT" ] && _ok=$(awk -F'\t' '$2=="ok" { n++ } END { print n+0 }' "$OEM_OUT")
    ax_json_begin
    ax_json_kv brand "$(axom_brand)"
    ax_json_kv soc "$(axom_soc)"
    ax_json_kv api "$(axom_api)"
    ax_json_kv verify "$(axom_need_verify && echo 需要 || echo 不需要)"
    ax_json_kv pnm "$(axom_brand_pnm && echo 支持 || echo 不支持)"
    ax_json_kv ok "$_ok"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
