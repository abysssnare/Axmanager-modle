#!/system/bin/sh
# =============================================================================
# cellular_guard_ax — 5G 假满格守护与智能调度
# -----------------------------------------------------------------------------
# 状态机：normal ⇄ degraded
#   normal   → degraded：5G 且判定为假满格（RSRP 强 + Ping 高/失败 或 SINR 差）
#   degraded → normal  ：冷却结束且连续 recover 次正常，或连续 rollback 次完全无网
#
# 我方体系带来的四道保险（单体模块通常没有）：
#   · 每次 PNM 写入都走 ax_set_global，记真实原值 + 回读校验 + 一键精确回滚；
#   · 单实例 PID 锁 + 开机幂等 bootstart，不会产生多个守护互相打架；
#   · 跨插件互斥标志：场景模式激活时完全让位，不碰 PNM；
#   · WebUI 轮询只读 .state/last.tsv 快照，不因刷新页面反复拉 dumpsys。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
. "$MODDIR/scripts/oem_matrix.sh"
. "$MODDIR/scripts/net_probe.sh"
ax_init "$MODDIR"

AX_NOTIFY_TAG=cellular_guard_ax
GUARD_PID="$AX_STATE/guard.pid"
GUARD_STATE="$AX_STATE/guard.state"
GUARD_CONF="$AX_STATE/guard.conf"
GUARD_EVENTS="$AX_STATE/guard.events"
GUARD_LAST="$AX_STATE/last.tsv"
GUARD_RESTRICTED="$AX_STATE/pnm_restricted"
# 与 scene_mode_ax 约定的跨插件让位标志（内容为场景进程 PID，退出即自动清理）
SCENE_FLAG=/data/local/tmp/axmanager_scene_active

# ---------------------------------------------------------------------------
# 状态机 / 阈值 / 采集快照：全部落在模块自己的 .state 下，卸载即清理
# ---------------------------------------------------------------------------
_st_get() { [ -f "$GUARD_STATE" ] && sed -n "s/^$1=//p" "$GUARD_STATE" | head -1; }
_last_get() { [ -f "$GUARD_LAST" ] && sed -n "s/^$1=//p" "$GUARD_LAST" | head -1; }

_st_load() {
    G_ACTIVE=$(_st_get active); [ -z "$G_ACTIVE" ] && G_ACTIVE=0
    G_TS=$(_st_get ts);         [ -z "$G_TS" ] && G_TS=0
    G_OK=$(_st_get ok);         [ -z "$G_OK" ] && G_OK=0
    G_FAIL=$(_st_get fail);     [ -z "$G_FAIL" ] && G_FAIL=0
    G_LEVEL=$(_st_get level);   [ -z "$G_LEVEL" ] && G_LEVEL=init
    G_ROLL=$(_st_get roll);     [ -z "$G_ROLL" ] && G_ROLL=0
}

_st_save() {
    printf 'active=%s\nts=%s\nok=%s\nfail=%s\nlevel=%s\nroll=%s\n' \
        "$G_ACTIVE" "$G_TS" "$G_OK" "$G_FAIL" "$G_LEVEL" "$G_ROLL" >"$GUARD_STATE" 2>/dev/null
}

_last_save() {
    printf 'time=%s\nnet=%s\nrsrp=%s\nsinr=%s\nping=%s\nrssi=%s\ndbm=%s\nlevel=%s\n' \
        "$(date +%s 2>/dev/null || echo 0)" "$1" "$2" "$3" "$4" "$5" "$6" "$7" \
        >"$GUARD_LAST" 2>/dev/null
}

# 阈值热更新：改完下一轮生效，不需要「重启调度器菜单」
_cfg() {
    _v=""
    [ -f "$GUARD_CONF" ] && _v=$(sed -n "s/^$1=//p" "$GUARD_CONF" | head -1)
    case "$_v" in ''|*[!0-9-]*) printf '%s' "$2" ;; *) printf '%s' "$_v" ;; esac
}

_event() {
    printf '%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" >>"$GUARD_EVENTS" 2>/dev/null
    [ -f "$GUARD_EVENTS" ] || return 0
    _n=$(wc -l <"$GUARD_EVENTS" 2>/dev/null | tr -d ' ')
    if [ "${_n:-0}" -gt 60 ] 2>/dev/null; then
        tail -50 "$GUARD_EVENTS" >"$GUARD_EVENTS.t" 2>/dev/null &&
            mv "$GUARD_EVENTS.t" "$GUARD_EVENTS"
    fi
}

_running() {
    [ -f "$GUARD_PID" ] || return 1
    _p=$(cat "$GUARD_PID" 2>/dev/null)
    case "$_p" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$_p" 2>/dev/null
}

# 场景模式激活时守护完全让位。
# 标志格式：scene|<场景模块目录>|<epoch>。与「PID 存活」式标志不同，写档位的
# 短命进程早已退出，场景本身却是持续生效的；因此这里校验模块目录与其
# .state/profile 是否仍是场景档，既能正确让位，也能在插件卸载/回滚后自愈。
_scene_active() {
    [ -f "$SCENE_FLAG" ] || return 1
    _c=$(cat "$SCENE_FLAG" 2>/dev/null)
    _d=$(printf '%s' "$_c" | cut -d'|' -f2)
    case "$_d" in
    '') rm -f "$SCENE_FLAG" 2>/dev/null; return 1 ;;
    esac
    if [ -d "$_d" ]; then
        _p=$(cat "$_d/.state/profile" 2>/dev/null | tr -d '\r\n')
        case "$_p" in
        video|game|social|download|vpn_stable) return 0 ;;
        esac
    fi
    rm -f "$SCENE_FLAG" 2>/dev/null
    return 1
}

_stop_daemon() {
    if _running; then
        _p=$(cat "$GUARD_PID" 2>/dev/null)
        kill "$_p" 2>/dev/null
        ax_info "已停止守护 (PID=$_p)"
    else
        ax_info "守护未在运行"
    fi
    rm -f "$GUARD_PID" 2>/dev/null
    return 0
}

_start_daemon() {
    if _running; then ax_info "守护已在运行 (PID=$(cat "$GUARD_PID"))"; return 0; fi
    rm -f "$GUARD_PID" 2>/dev/null
    ( sh "$MODDIR/scripts/api.sh" _loop >"$AX_STATE/guard.out" 2>&1 ) &
    _i=0
    while [ "$_i" -lt 20 ]; do
        _running && break
        sleep 0.1 2>/dev/null || sleep 1
        _i=$((_i + 1))
    done
    if _running; then
        ax_ok "守护已启动 (PID=$(cat "$GUARD_PID"))"
        return 0
    fi
    ax_err "守护启动失败，请查看 .state/guard.out"
    return 1
}

# 回滚前钩子：先停守护，否则下一轮会把刚还原的 PNM 又写回去
ax_before_revert() {
    _stop_daemon >/dev/null 2>&1
    _st_load
    G_ACTIVE=0; G_TS=0; G_OK=0; G_FAIL=0; G_ROLL=0
    _st_save
    rm -f "$GUARD_RESTRICTED" 2>/dev/null
    return 0
}

# ---------------------------------------------------------------------------
# 降级 / 恢复：所有系统写入均经 ax_set_global，日志可精确回滚
# ---------------------------------------------------------------------------
_degrade() {
    _reason="$1"
    ax_step "5G 假满格：$_reason"
    ax_set_global preferred_network_mode1 9
    ax_set_global preferred_network_mode 9
    if [ "$(ax_get global preferred_network_mode)" != "9" ]; then
        ax_warn "PNM 写入被忽略，标记受限并停止后续尝试（避免反复无效切换）"
        : >"$GUARD_RESTRICTED" 2>/dev/null
        _event "写入受限" "$(axom_brand) 忽略了 PNM=9，已停止自动降级" "受限" "warn"
        return 1
    fi
    G_ACTIVE=1; G_OK=0; G_FAIL=0; G_ROLL=0
    G_TS=$(date +%s 2>/dev/null || echo 0)
    ax_ok "已降级到 4G 优先 (mode=9)，冷却 $(_cfg cooldown 1800)s 内不恢复"
    ax_notify "网络守护 → 5G 假满格降级" "$_reason；已降级到 4G，冷却期内不会恢复 5G。"
    _event "降级 4G" "$_reason" "mode=9" "warn"
    return 0
}

_restore() {
    _reason="$1"
    ax_step "恢复 5G：$_reason"
    # 按日志精确还原 PNM（含双卡），失败时保留日志，用户可手动补救
    if ! ax_revert_all; then
        ax_err "PNM 还原未完成，守护将停止以避免状态混杂"
        _event "还原失败" "$_reason；日志已保留" "失败" "warn"
        return 1
    fi
    G_ACTIVE=0; G_TS=0; G_OK=0; G_FAIL=0; G_ROLL=1
    ax_notify "网络守护 → 已恢复 5G" "$_reason；已按回滚日志精确还原原制式。"
    _event "恢复 5G" "$_reason" "已还原" "ok"
    return 0
}

# ---------------------------------------------------------------------------
# 单轮检测
# ---------------------------------------------------------------------------
_guard_tick() {
    _st_load
    if _scene_active; then
        ax_info "[让位] 场景模式激活，本轮不执行任何 PNM 操作"
        return 0
    fi
    [ -f "$GUARD_RESTRICTED" ] && { ax_info "PNM 受限标记存在，仅采集不判定"; }

    axnp_snapshot
    _net=$(axnp_network_type)
    _rsrp=$(axnp_rsrp "$AXNP_REG") || _rsrp=''
    _sinr=$(axnp_sinr "$AXNP_REG") || _sinr=''
    _rssi=$(axnp_wifi_rssi "$AXNP_WIFI")
    _dbm="$_rsrp"
    _ping=$(axnp_ping_ms)
    _lvl=$(axnp_level "$_net" "$_rssi" "$_dbm" "$_ping" "$_sinr")
    _last_save "$_net" "${_rsrp:-?}" "${_sinr:-?}" "$_ping" "${_rssi:-?}" "${_dbm:-?}" "$_lvl"

    if [ "$_lvl" != "$G_LEVEL" ]; then
        ax_info "链路等级 $G_LEVEL → $_lvl（net=$_net ping=${_ping}ms sinr=${_sinr:-?}）"
        _event "等级切换" "$G_LEVEL → $_lvl · ping=${_ping}ms · sinr=${_sinr:-?}" "$_lvl" "dim"
        G_LEVEL="$_lvl"
    fi

    _now=$(date +%s 2>/dev/null || echo 0)
    if [ "$G_ACTIVE" = "1" ]; then
        # 无网络死锁回退：降级后完全不通，不能把用户困在 4G
        if [ "$_ping" = "?" ] || [ "$_net" = "none" ]; then
            G_FAIL=$((G_FAIL + 1))
        else
            G_FAIL=0
        fi
        _need=$(_cfg rollback 2)
        if [ "$G_FAIL" -ge "$_need" ] 2>/dev/null; then
            _restore "降级后连续 $_need 次完全无网，避免死锁" || return 1
            _st_save
            return 0
        fi
        # 冷却期内绝不恢复
        _cool=$(_cfg cooldown 1800)
        _elapsed=$((_now - G_TS))
        if [ "$_elapsed" -lt "$_cool" ] 2>/dev/null; then
            ax_info "[冷却] 已降级 ${_elapsed}s，还需 $((_cool - _elapsed))s"
            _st_save
            return 0
        fi
        if _reason=$(axnp_fake_5g "$_rsrp" "$_sinr" "$_ping"); then
            G_OK=0
            ax_info "[冷却结束] 仍为假满格：$_reason"
        else
            G_OK=$((G_OK + 1))
            ax_info "[恢复计数] $G_OK/$(_cfg recover 3)：$_reason"
        fi
        if [ "$G_OK" -ge "$(_cfg recover 3)" ] 2>/dev/null; then
            _restore "冷却结束且连续 $(_cfg recover 3) 次正常" || return 1
        fi
    else
        # 刚发生死锁回退，本轮跳过判定，避免「回退→立刻降级」同轮振荡
        if [ "$G_ROLL" = "1" ]; then
            G_ROLL=0
            ax_info "刚完成无网回退，本轮跳过假满格判定"
        elif [ "$_net" = "5G" ] && [ ! -f "$GUARD_RESTRICTED" ]; then
            if _reason=$(axnp_fake_5g "$_rsrp" "$_sinr" "$_ping"); then
                _degrade "$_reason" || return 1
            else
                ax_info "5G 正常：$_reason"
            fi
        fi
    fi
    _st_save
    return 0
}

_guard_loop() {
    # 单实例保护：第二个循环绝不启动
    if _running; then echo "已有守护在运行，退出"; exit 0; fi
    echo $$ >"$GUARD_PID" 2>/dev/null
    trap 'rm -f "$GUARD_PID" 2>/dev/null; exit 0' INT TERM
    ax_info "守护启动：间隔 $(_cfg interval 120)s · 冷却 $(_cfg cooldown 1800)s · 恢复需 $(_cfg recover 3) 次 · 无网回退 $(_cfg rollback 2) 次"
    while true; do
        _guard_tick || ax_warn "本轮检测出现异常，下轮继续"
        sleep "$(_cfg interval 120)" 2>/dev/null
    done
}

# ---------------------------------------------------------------------------
# WebUI 动词
# ---------------------------------------------------------------------------
ax_custom() {
    case "$1" in
    start)
        if _start_daemon; then ax_result ok; else ax_result fail; fi
        ;;
    bootstart)
        # 开机幂等入口：已运行则静默退出，不会产生第二个循环
        if _running; then ax_result ok; else _start_daemon >/dev/null 2>&1; ax_result ok; fi
        ;;
    stop)
        _stop_daemon
        ax_result ok
        ;;
    _loop)
        _guard_loop
        ;;
    once)
        ax_head "单次检测"
        _guard_tick || { ax_result fail; return 1; }
        ax_info "制式=$_net · RSRP=${_rsrp:-?} · SINR=${_sinr:-?} · Ping=${_ping}ms · 等级=$_lvl"
        ax_result ok
        ;;
    events)
        [ -f "$GUARD_EVENTS" ] && tail -30 "$GUARD_EVENTS" 2>/dev/null
        ax_result ok
        ;;
    config)
        ax_head "当前阈值（热更新，无需重启守护）"
        for _k in interval cooldown recover rollback rsrp ping sinr; do
            ax_info "$_k = $(_cfg "$_k" 0)"
        done
        ax_result ok
        ;;
    setconfig)
        _k="$2" _v="$3"
        case "$_k" in
        interval|cooldown|recover|rollback|rsrp|ping|sinr) ;;
        *) ax_err "未知阈值 $_k（可选 interval/cooldown/recover/rollback/rsrp/ping/sinr）"; ax_result fail; return 1 ;;
        esac
        case "$_v" in ''|*[!0-9-]*) ax_err "阈值必须是整数：$_v"; ax_result fail; return 1 ;; esac
        [ -f "$GUARD_CONF" ] || : >"$GUARD_CONF" 2>/dev/null
        grep -v "^$_k=" "$GUARD_CONF" >"$GUARD_CONF.t" 2>/dev/null &&
            mv "$GUARD_CONF.t" "$GUARD_CONF"
        printf '%s=%s\n' "$_k" "$_v" >>"$GUARD_CONF"
        ax_ok "$_k 已更新为 $_v，下一轮生效"
        ax_result ok
        ;;
    export)
        _st_load
        ax_head "守护状态报告（可复制）"
        printf '### 5G 假满格守护 · %s %s (API %s)\n\n' \
            "$(axnp_prop ro.product.brand)" "$(axnp_prop ro.product.model)" "$(axom_api)"
        printf '| 项目 | 值 |\n|------|------|\n'
        printf '| 守护进程 | %s |\n' "$(_running && echo 运行中 || echo 未运行)"
        printf '| 状态机 | %s |\n' "$([ "$G_ACTIVE" = 1 ] && echo 已降级-4G优先 || echo 正常-5G)"
        printf '| 最近制式 / 等级 | %s / %s |\n' "$(_last_get net)" "$(_last_get level)"
        printf '| RSRP / SINR / Ping | %s / %s / %s |\n' "$(_last_get rsrp)" "$(_last_get sinr)" "$(_last_get ping)"
        printf '| 厂商矩阵 | %s |\n' "$(axom_summary)"
        printf '| 阈值 | 间隔 %ss · 冷却 %ss · 恢复 %s 次 · 无网回退 %s 次 |\n' \
            "$(_cfg interval 120)" "$(_cfg cooldown 1800)" "$(_cfg recover 3)" "$(_cfg rollback 2)"
        printf '\n<sub>由 cellular_guard_ax 生成；PNM 改动均有回滚日志。</sub>\n'
        ax_result ok
        ;;
    reset)
        ax_before_revert
        : >"$GUARD_EVENTS" 2>/dev/null
        ax_ok "状态机与受限标记已清除（系统设置未改动，如需还原请点一键回滚）"
        ax_result ok
        ;;
    *) return 1 ;;
    esac
}

ax_status() {
    _st_load
    _cd=0
    if [ "$G_ACTIVE" = "1" ]; then
        _el=$(( $(date +%s 2>/dev/null || echo 0) - G_TS ))
        _cd=$(( $(_cfg cooldown 1800) - _el ))
        [ "$_cd" -lt 0 ] 2>/dev/null && _cd=0
    fi
    _phase=正常
    [ "$G_ACTIVE" = "1" ] && _phase=已降级
    [ "$G_ACTIVE" = "1" ] && [ "$_cd" -gt 0 ] 2>/dev/null && _phase=冷却中
    [ -f "$GUARD_RESTRICTED" ] && _phase=PNM受限
    _scene_active && _phase=场景让位
    ax_json_begin
    ax_json_kv state "$(_running && echo 运行中 || echo 已停止)"
    ax_json_kv phase "$_phase"
    ax_json_kv level "$(_last_get level)"
    ax_json_kv net "$(_last_get net)"
    ax_json_kv rsrp "$(_last_get rsrp)"
    ax_json_kv sinr "$(_last_get sinr)"
    ax_json_kv ping "$(_last_get ping)"
    ax_json_kv cooldown "$_cd"
    ax_json_end
}

. "$MODDIR/scripts/dispatch.sh"
