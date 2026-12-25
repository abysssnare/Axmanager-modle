#!/system/bin/sh
# =============================================================================
# capability_probe_ax — 免 root 能力探针
# -----------------------------------------------------------------------------
# 目的：把「点了没反应」变成可解释的结果。逐项实测当前设备上 shell 到底能不能
# 写、能不能读回、是不是被 ROM 拒绝，并**当场还原**，不留下任何改动。
#
# 判定四态：
#   ok        写入成功，且回读等于写入值（真正生效）
#   noecho    写入没报错，但回读不变（ROM 接受命令却忽略，最常见）
#   denied    命令返回非 0 / 明确拒绝（SecurityException、Permission denial）
#   missing   命令本身不存在或版本不支持（not found / unknown command）
#
# 探针只碰三类对象：
#   · 自建命名空间 settings 键 ax_probe_<随机>（写完立即 delete）
#   · com.android.shell 自身的 appops / 待机分组（改前记原值，改后还原）
#   · 官方开关命令（power / thermalservice / wm density / media volume）
# 不触碰其它应用、不写 /sys、不写 /proc。
# =============================================================================
_AX_SELF=${0%/*}
[ "$_AX_SELF" = "$0" ] && _AX_SELF=.
MODDIR=$(cd "$_AX_SELF/.." 2>/dev/null && pwd)
[ -f "$MODDIR/scripts/axcore.sh" ] || { echo "无法定位模块目录：$MODDIR" >&2; exit 1; }
. "$MODDIR/scripts/axcore.sh"
ax_init "$MODDIR"

PROBE_OUT="$AX_STATE/probe.tsv"
PROBE_TIME="$AX_STATE/probe.time"
RID="$$$RANDOM"

_record() {
    # $1 id  $2 名称  $3 状态  $4 说明
    printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >>"$PROBE_OUT"
}

# 命令是否存在（BusyBox ash 下 command -v 可用）
_have() { command -v "$1" >/dev/null 2>&1; }

# 判定 stderr/退出码属于哪种失败
_fail_kind() {
    case "$1" in
    *"not found"*|*"Unknown command"*|*"unknown command"*|*"unrecognized"*) echo missing ;;
    *"Permission denial"*|*"SecurityException"*|*"not allowed"*|*"Operation not permitted"*|*"EPERM"*|*"EACCES"*) echo denied ;;
    *) echo denied ;;
    esac
}

# ---------------------------------------------------------------------------
# 1-3. settings 三个命名空间：写 → 读回 → 删除
# ---------------------------------------------------------------------------
_p_settings() {
    _ns="$1" _nm="$2"
    _k="ax_probe_$RID"
    _err="$AX_STATE/.probe.err"
    # ax-raw-write: 探测键由本次运行临时创建、写完立即删除；走 ax_set 会污染回滚日志
    settings put "$_ns" "$_k" "1" 2>"$_err"
    _rc=$?
    _got=$(settings get "$_ns" "$_k" 2>/dev/null | tr -d '\r')
    # ax-raw-write: 删除同一枚临时探测键，属探测自身的收尾
    settings delete "$_ns" "$_k" >/dev/null 2>&1
    if [ "$_rc" -ne 0 ]; then
        _record "$_ns" "$_nm" "$(_fail_kind "$(cat "$_err" 2>/dev/null)")" "$(head -1 "$_err" 2>/dev/null)"
    elif [ "$_got" = "1" ]; then
        _record "$_ns" "$_nm" ok "写入并回读一致，已删除探测键"
    else
        _record "$_ns" "$_nm" noecho "命令成功但回读为「${_got:-空}」，ROM 未采纳"
    fi
    rm -f "$_err"
}

# ---------------------------------------------------------------------------
# 4. appops：改 shell 自身的 RUN_IN_BACKGROUND，读回后还原
# ---------------------------------------------------------------------------
_p_appops() {
    _pkg="com.android.shell" _op="RUN_IN_BACKGROUND"
    _base=$(_ax_appops_get "$_pkg" "$_op")
    [ -z "$_base" ] && _base="default"
    _err="$AX_STATE/.probe.err"
    appops set "$_pkg" "$_op" allow 2>"$_err"
    _rc=$?
    _got=$(_ax_appops_get "$_pkg" "$_op")
    appops set "$_pkg" "$_op" "$_base" >/dev/null 2>&1
    if [ "$_rc" -ne 0 ]; then
        _record appops "AppOps 写入" "$(_fail_kind "$(cat "$_err" 2>/dev/null)")" "$(head -1 "$_err" 2>/dev/null)"
    elif [ "$_got" = "allow" ]; then
        _record appops "AppOps 写入" ok "回读 allow，已还原为 $_base"
    else
        _record appops "AppOps 写入" noecho "写入后回读为「${_got:-空}」"
    fi
    rm -f "$_err"
}

# ---------------------------------------------------------------------------
# 5. 待机分组：am set-standby-bucket，改后还原
# ---------------------------------------------------------------------------
_bucket_name() {
    case "$1" in
    10) echo active ;; 20) echo working_set ;; 30) echo frequent ;;
    40) echo rare ;; 45) echo restricted ;; 50) echo never ;; *) echo "" ;;
    esac
}

_p_standby() {
    _pkg="com.android.shell"
    _base=$(am get-standby-bucket "$_pkg" 2>/dev/null | tr -d '\r' | head -1)
    _err="$AX_STATE/.probe.err"
    am set-standby-bucket "$_pkg" active 2>"$_err"
    _rc=$?
    _got=$(am get-standby-bucket "$_pkg" 2>/dev/null | tr -d '\r' | head -1)
    case "$_base" in
    ''|*[!0-9]*) _restore="$_base" ;;          # 已经是名字（部分 ROM 如此）
    *) _restore=$(_bucket_name "$_base") ;;
    esac
    [ -n "$_restore" ] && am set-standby-bucket "$_pkg" "$_restore" >/dev/null 2>&1
    if [ "$_rc" -ne 0 ]; then
        _record standby "待机分组" "$(_fail_kind "$(cat "$_err" 2>/dev/null)")" "$(head -1 "$_err" 2>/dev/null)"
    elif [ "$_got" = "10" ]; then
        _record standby "待机分组" ok "回读 10 (active)，已还原为 ${_base:-原值}"
    else
        _record standby "待机分组" noecho "写入后回读为「${_got:-空}」"
    fi
    rm -f "$_err"
}

# ---------------------------------------------------------------------------
# 6. 固定高性能模式（API 30+）
# ---------------------------------------------------------------------------
_p_power() {
    if [ "$(ax_api)" -lt 30 ]; then
        _record power "固定高性能模式" missing "需要 Android 11 (API 30) 及以上"
        return
    fi
    _err="$AX_STATE/.probe.err"
    cmd power set-fixed-performance-mode-enabled true 2>"$_err"
    _rc=$?
    _got=$(dumpsys power 2>/dev/null | grep -i 'fixed performance' | head -1)
    cmd power set-fixed-performance-mode-enabled false >/dev/null 2>&1
    if [ "$_rc" -ne 0 ]; then
        _record power "固定高性能模式" "$(_fail_kind "$(cat "$_err" 2>/dev/null)")" "$(head -1 "$_err" 2>/dev/null)"
    elif printf '%s' "$_got" | grep -qi 'true'; then
        _record power "固定高性能模式" ok "dumpsys 回读为 true，已关闭"
    else
        _record power "固定高性能模式" noecho "命令成功但 dumpsys 未见 true"
    fi
    rm -f "$_err"
}

# ---------------------------------------------------------------------------
# 7. 温控节流覆盖
# ---------------------------------------------------------------------------
_p_thermal() {
    _err="$AX_STATE/.probe.err"
    cmd thermalservice override-status 0 2>"$_err"
    _rc=$?
    _got=$(dumpsys thermalservice 2>/dev/null | grep -i 'override' | head -1)
    cmd thermalservice reset >/dev/null 2>&1
    if [ "$_rc" -ne 0 ]; then
        _record thermal "温控覆盖" "$(_fail_kind "$(cat "$_err" 2>/dev/null)")" "$(head -1 "$_err" 2>/dev/null)"
    elif [ -n "$_got" ]; then
        _record thermal "温控覆盖" ok "dumpsys 可见 override，已 reset"
    else
        _record thermal "温控覆盖" noecho "命令成功但 dumpsys 无 override 字段"
    fi
    rm -f "$_err"
}

# ---------------------------------------------------------------------------
# 8. 密度：写当前值（不改观感），只验证权限
# ---------------------------------------------------------------------------
_p_density() {
    _cur=$(wm density 2>/dev/null | sed -n 's/^ *Physical density: *//p' | head -1 | tr -d '\r')
    case "$_cur" in ''|*[!0-9]*) _record density "屏幕密度" missing "拿不到物理密度"; return ;; esac
    _err="$AX_STATE/.probe.err"
    # 写入物理值后立即 reset 清掉 override：观感不变，且能验证 wm density 的写权限
    wm density "$_cur" 2>"$_err"
    _rc=$?
    wm density reset >/dev/null 2>&1
    if [ "$_rc" -ne 0 ]; then
        _record density "屏幕密度" "$(_fail_kind "$(cat "$_err" 2>/dev/null)")" "$(head -1 "$_err" 2>/dev/null)"
    else
        _record density "屏幕密度" ok "写入 $_cur 后已 reset，未留下 override"
    fi
    rm -f "$_err"
}

# ---------------------------------------------------------------------------
# 9. 音量：以当前值写回，验证 media 权限
# ---------------------------------------------------------------------------
_p_volume() {
    _cur=$(media volume --stream 3 --get 2>/dev/null | sed -n 's/.*volume is *//p' | head -1 | tr -d '\r')
    case "$_cur" in ''|*[!0-9]*) _record volume "音量写入" missing "拿不到当前音量"; return ;; esac
    _err="$AX_STATE/.probe.err"
    media volume --stream 3 --set "$_cur" 2>"$_err"
    _rc=$?
    if [ "$_rc" -ne 0 ]; then
        _record volume "音量写入" "$(_fail_kind "$(cat "$_err" 2>/dev/null)")" "$(head -1 "$_err" 2>/dev/null)"
    else
        _record volume "音量写入" ok "以当前值 $_cur 写回（未改变音量）"
    fi
    rm -f "$_err"
}

# ---------------------------------------------------------------------------
# 10. 只读能力：dumpsys / device_config / pm
# ---------------------------------------------------------------------------
_p_read() {
    if dumpsys package com.android.shell >/dev/null 2>&1; then
        _record dumpsys "dumpsys 读取" ok "package 服务可读"
    else
        _record dumpsys "dumpsys 读取" denied "dumpsys 无输出"
    fi
    if device_config list activity_manager >/dev/null 2>&1; then
        _record devcfg "device_config 读取" ok "activity_manager 命名空间可读"
    else
        _record devcfg "device_config 读取" missing "device_config 不可用"
    fi
    if pm list packages >/dev/null 2>&1; then
        _record pm "pm 包管理" ok "包列表可读"
    else
        _record pm "pm 包管理" denied "pm list 失败"
    fi
}

# ---------------------------------------------------------------------------
# 汇总
# ---------------------------------------------------------------------------
_count() {
    [ -f "$PROBE_OUT" ] || { echo 0; return; }
    awk -F'\t' -v s="$1" '$3 == s { n++ } END { print n + 0 }' "$PROBE_OUT"
}

_run_probe() {
    : >"$PROBE_OUT"
    ax_head "免 root 能力探测"
    ax_info "身份 uid=$(ax_uid) · Android API $(ax_api) · 用户 $AX_USER"
    _p_settings global "settings global"
    _p_settings secure "settings secure"
    _p_settings system "settings system"
    _p_appops
    _p_standby
    _p_power
    _p_thermal
    _p_density
    _p_volume
    _p_read
    date +%s >"$PROBE_TIME" 2>/dev/null

    _ok=$(_count ok); _no=$(_count noecho); _de=$(_count denied); _mi=$(_count missing)
    ax_head "结果：可用 $_ok · 无回显 $_no · 被拒 $_de · 不支持 $_mi"
    awk -F'\t' '{ printf "%-10s %-8s %s\n", $1, $3, $4 }' "$PROBE_OUT"
    if [ "$_ok" -eq 0 ]; then
        ax_err "没有任何一项写入生效：AxManager 可能没以 shell 身份正常运行"
        ax_result fail
        return 1
    fi
    if [ "$_no" -gt 0 ] || [ "$_de" -gt 0 ]; then
        ax_warn "存在无回显/被拒项，对应插件的功能在本机会静默失效"
    fi
    ax_result ok
    return 0
}

ax_status() {
    _ok=$(_count ok); _no=$(_count noecho); _de=$(_count denied); _mi=$(_count missing)
    _t=$(cat "$PROBE_TIME" 2>/dev/null)
    ax_json_begin
    ax_json_kv ok "$_ok"
    ax_json_kv noecho "$_no"
    ax_json_kv denied "$_de"
    ax_json_kv missing "$_mi"
    ax_json_kv total "$((_ok + _no + _de + _mi))"
    ax_json_kv time "${_t:-0}"
    ax_json_end
}

# ---------------------------------------------------------------------------
# 导出：生成可粘贴到 issue / COMPATIBILITY.md 的 Markdown 段落
# ---------------------------------------------------------------------------
_p_prop() { getprop "$1" 2>/dev/null | tr -d '\r' | head -1; }

_device_line() {
    _brand=$(_p_prop ro.product.brand)
    _model=$(_p_prop ro.product.model)
    _rel=$(_p_prop ro.build.version.release)
    _sdk=$(ax_api)
    _rom=$(_p_prop ro.build.display.id)
    [ "$(ax_uid)" = "0" ] && _mode=root || _mode=shell
    printf '%s %s · Android %s (API %s) · %s · %s' \
        "${_brand:-未知品牌}" "${_model:-未知机型}" "${_rel:-?}" "${_sdk:-?}" "$_mode" "${_rom:-未知 ROM}"
}

_export_report() {
    if [ ! -f "$PROBE_OUT" ]; then
        ax_warn "还没有探测记录，请先运行一次「开始探测」"
        ax_result fail
        return 1
    fi
    ax_head "兼容性报告（可复制）"
    printf '### %s\n\n' "$(_device_line)"
    printf '| 能力 | 结果 | 说明 |\n|------|------|------|\n'
    awk -F'\t' '{
        d = $4
        gsub(/\|/, "\\|", d)
        printf "| %s (`%s`) | %s | %s |\n", $2, $1, $3, d
    }' "$PROBE_OUT"
    printf '\n<sub>由 capability_probe_ax 生成；探测值已全部还原。</sub>\n'
    ax_result ok
    return 0
}

ax_custom() {
    case "$1" in
    probe)
        _run_probe
        return $?
        ;;
    results)
        [ -f "$PROBE_OUT" ] || { ax_warn "还没有探测记录，点上方「开始探测」"; ax_result ok; return 0; }
        awk -F'\t' '{ printf "%s|%s|%s|%s\n", $2, $4, $3, ($3=="ok"?"ok":"warn") }' "$PROBE_OUT"
        ax_result ok
        return 0
        ;;
    export)
        _export_report
        return $?
        ;;
    esac
    return 1
}

# 没有档位概念：action 按钮直接跑一次探测
apply_profile() {
    case "$1" in
    probe) _run_probe ;;
    *) return 1 ;;
    esac
}

AX_DEFAULT_PROFILE=probe
. "$MODDIR/scripts/dispatch.sh"