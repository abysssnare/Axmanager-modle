#!/bin/sh
# =============================================================================
# tests/mock/mock.sh — Android shell 接口的「文件状态」替身
# -----------------------------------------------------------------------------
# 只用于 CI 与本机回归测试，绝不打进插件包。
#
# 用法：由 tests/run.sh 在临时目录里为每个命令建软链（settings / appops / pm
#       / am / cmd / media / wm / device_config / getprop / setprop / dumpsys
#       / id / svc），本脚本按 $(basename "$0") 分派。
#
# 状态全部落在 $MOCK_STATE 下的普通文件里，因此可以「运行前快照 → 运行 → 回
# 滚 → 再快照 → diff」，用文件字节级比对证明「回滚真的还原了」，而不是只看
# 一眼 ax_result 输出。
#
# 刻意保留的真实行为：
#   · settings get 对不存在的键返回字面量 "null"（与 Android 一致）
#   · persist.* 属性写入失败（SELinux neverallow）
#   · cmd notification set_dnd 会同步改动 global/zen_mode（与系统耦合一致）
#   · appops get <pkg> <op> 对未设置的 op 返回 "No operations."
# =============================================================================
set -u

S=${MOCK_STATE:?MOCK_STATE 未设置}
MOCK=${MOCK_BIN:?MOCK_BIN 未设置}
CMD=${MOCK_CMD:-$(basename "$0")}

die() { echo "mock($CMD): $*" >&2; exit 1; }
has_pkg() { [ -f "$S/pkg.$1" ] && [ "$(cat "$S/pkg.$1")" = "1" ]; }

# ---------------------------------------------------------------- settings
settings_main() {
    _verb=$1; shift
    _ns=$1; _k=$2
    _f="$S/settings.$_ns"
    case "$_verb" in
    get)
        [ -f "$_f" ] || { echo "null"; exit 0; }
        _v=$(awk -F'\t' -v k="$_k" '$1==k { print $2; exit }' "$_f")
        [ -z "$_v" ] && echo "null" || echo "$_v"
        ;;
    put)
        _val=$3
        case "${MOCK_DENY_PUT:-}" in
        '') ;;
        *) case "$_ns/$_k" in $MOCK_DENY_PUT) echo "Error: write denied" >&2; exit 1 ;; esac ;;
        esac
        touch "$_f"
        awk -F'\t' -v k="$_k" -v v="$_val" '
            BEGIN { done = 0 }
            $1 == k { print k "\t" v; done = 1; next }
            { print }
            END { if (!done) print k "\t" v }' "$_f" >"$_f.t" && mv "$_f.t" "$_f"
        ;;
    delete)
        [ -f "$_f" ] || exit 0
        awk -F'\t' -v k="$_k" '$1 != k' "$_f" >"$_f.t" && mv "$_f.t" "$_f"
        # 文件被删空就移除，模拟「键从未存在」的状态
        [ -s "$_f" ] || rm -f "$_f"
        ;;
    *) die "settings $_verb 未实现" ;;
    esac
    exit 0
}

# ------------------------------------------------------------------ appops
appops_main() {
    _verb=$1; shift
    case "$_verb" in
    get)
        _p=$1; _o=${2:-}
        _f="$S/appops.$_p"
        if [ -n "$_o" ]; then
            _m=""
            [ -f "$_f" ] && _m=$(awk -F'\t' -v o="$_o" '$1==o { print $2; exit }' "$_f")
            if [ -z "$_m" ]; then echo "No operations."; else echo "$_o: $_m; time=+0ms"; fi
        else
            if [ ! -s "$_f" ]; then echo "No operations."; else
                awk -F'\t' '{ print $1 ": " $2 "; time=+0ms" }' "$_f"
            fi
        fi
        ;;
    set)
        _p=$1; _o=$2; _m=$3
        case "${MOCK_DENY_APPSET:-}" in
        '') ;;
        *) case "$_o" in $MOCK_DENY_APPSET) echo "Error: appops denied" >&2; exit 1 ;; esac ;;
        esac
        has_pkg "$_p" || { echo "Error: package not found" >&2; exit 1; }
        _f="$S/appops.$_p"
        # 与系统一致：设置为 default 等价于清掉该 op 的显式覆盖
        if [ "$_m" = "default" ]; then
            [ -f "$_f" ] && awk -F'\t' -v o="$_o" '$1 != o' "$_f" >"$_f.t" && mv "$_f.t" "$_f"
            exit 0
        fi
        touch "$_f"
        awk -F'\t' -v o="$_o" -v m="$_m" '
            BEGIN { done = 0 }
            $1 == o { print o "\t" m; done = 1; next }
            { print }
            END { if (!done) print o "\t" m }' "$_f" >"$_f.t" && mv "$_f.t" "$_f"
        ;;
    reset)
        [ "$1" = "--user" ] && shift 2
        _p=$1
        rm -f "$S/appops.$_p"
        ;;
    *) die "appops $_verb 未实现" ;;
    esac
    exit 0
}

# ---------------------------------------------------------------------- pm
pm_list() {
    case "${1:-}" in
    -3)
        [ -f "$S/packages" ] && while IFS= read -r _p; do
            [ -z "$_p" ] && continue
            has_pkg "$_p" && echo "package:$_p"
        done <"$S/packages"
        ;;
    -d)
        [ -f "$S/packages" ] && while IFS= read -r _p; do
            [ -z "$_p" ] && continue
            [ -f "$S/pkg.$_p" ] && [ "$(cat "$S/pkg.$_p")" = "0" ] && echo "package:$_p"
        done <"$S/packages"
        ;;
    '')
        # 第二参数是包名过滤，第三参数是 -U 标志（输出 uid:<n>）
        if [ -n "${2:-}" ]; then
            # 与 Android 一致：已禁用（冻结）的包仍应被 `pm list packages <pkg>` 列出，
            # 否则 ax_pkg_exists 在回滚阶段会误判「包不存在」而拒绝重新启用。
            if [ -f "$S/packages" ] && grep -qxF "$2" "$S/packages"; then
                if [ "${3:-0}" = "1" ]; then
                    echo "package:$2 uid:$(cat "$S/uid.$2" 2>/dev/null || echo 10200)"
                else
                    echo "package:$2"
                fi
            fi
        else
            [ -f "$S/packages" ] && while IFS= read -r _p; do
                [ -n "$_p" ] && echo "package:$_p"
            done <"$S/packages"
        fi
        ;;
    *)
        if has_pkg "$1"; then
            # -U 返回 `package:<pkg> uid:<n>`，UID 可由用例用 $S/uid.<pkg> 指定
            if [ "${3:-0}" = "1" ]; then
                echo "package:$1 uid:$(cat "$S/uid.$1" 2>/dev/null || echo 10200)"
            else
                echo "package:$1"
            fi
        fi
        ;;
    esac
}

pm_main() {
    case "$1" in
    path)
        has_pkg "$2" && { echo "package:/data/app/mock/$2/base.apk"; exit 0; }
        exit 1
        ;;
    list)
        shift
        # 真实语法是 `pm list packages [-U] [-3|-d]`，也可带包名过滤
        [ "${1:-}" = "packages" ] && shift
        _uid=0
        [ "${1:-}" = "-U" ] && { _uid=1; shift; }
        _mode=""
        case "${1:-}" in -3|-d) _mode=$1; shift ;; esac
        pm_list "$_mode" "${1:-}" "$_uid"
        ;;
    disable-user|disable)
        shift
        [ "${1:-}" = "--user" ] && shift 2
        _t=$1
        case "$_t" in
        */*)
            echo "Package $_t new state: disabled-user"
            echo 2 >"$S/comp.$_t"
            ;;
        *)
            has_pkg "$_t" || { echo "Error: package not found" >&2; exit 1; }
            echo 0 >"$S/pkg.$_t"
            echo "Package $_t new state: disabled-user"
            ;;
        esac
        ;;
    enable|default-state)
        shift
        [ "${1:-}" = "--user" ] && shift 2
        _t=$1
        case "$_t" in
        */*)
            echo 1 >"$S/comp.$_t"
            ;;
        *)
            [ -f "$S/pkg.$_t" ] || { echo "Error: package not found" >&2; exit 1; }
            echo 1 >"$S/pkg.$_t"
            ;;
        esac
        ;;
    trim-caches)
        ;;
    *) : ;;
    esac
    exit 0
}

# ---------------------------------------------------------------------- am
am_main() {
    case "$1" in
    set-standby-bucket)
        _p=$2; _b=$3
        echo "$_b" >"$S/bucket.$_p"
        ;;
    get-standby-bucket)
        cat "$S/bucket.${2:-}" 2>/dev/null || echo "active"
        ;;
    get-current-user)
        echo "${MOCK_USER:-0}"
        ;;
    kill-all|kill|force-stop)
        ;;
    *) : ;;
    esac
    exit 0
}

# --------------------------------------------------------------------- cmd
cmd_main() {
    case "$1" in
    power)
        # cmd power set-fixed-performance-mode-enabled true|false
        [ "$2" = "set-fixed-performance-mode-enabled" ] || exit 0
        echo "$3" >"$S/perf"
        ;;
    thermalservice)
        case "$2" in
        override-status) echo "$3" >"$S/thermal" ;;
        reset) rm -f "$S/thermal" ;;
        esac
        ;;
    netpolicy)
        # cmd netpolicy get|set restrict-background：状态落在 $S/netpolicy，
        # 参与「应用 → 回滚 → 快照逐字节比对」，证明 Data Saver 也被精确还原
        case "$2" in
        get) cat "$S/netpolicy" 2>/dev/null || echo false ;;
        set) [ "$3" = "restrict-background" ] && echo "$4" >"$S/netpolicy" ;;
        add)
            [ "$3" = "restrict-background-whitelist" ] || exit 0
            grep -qxF "$4" "$S/netpolicy.wl" 2>/dev/null || echo "$4" >>"$S/netpolicy.wl"
            ;;
        remove)
            [ "$3" = "restrict-background-whitelist" ] || exit 0
            [ -f "$S/netpolicy.wl" ] || exit 0
            grep -vxF "$4" "$S/netpolicy.wl" >"$S/netpolicy.wl.t" 2>/dev/null ||
                : >"$S/netpolicy.wl.t"
            mv "$S/netpolicy.wl.t" "$S/netpolicy.wl"
            ;;
        list)
            [ "$3" = "restrict-background-whitelist" ] || exit 0
            cat "$S/netpolicy.wl" 2>/dev/null || :
            ;;
        esac
        ;;
    notification)
        case "$2" in
        set_dnd)
            echo "$3" >"$S/dnd"
            # 与系统行为一致：免打扰会连带写 global/zen_mode
            touch "$S/settings.global"
            awk -F'\t' -v v="$([ "$3" = "on" ] && echo 1 || echo 0)" '
                $1 == "zen_mode" { print "zen_mode\t" v; f = 1; next }
                { print }
                END { if (!f) print "zen_mode\t" v }' "$S/settings.global" >"$S/settings.global.t" &&
                mv "$S/settings.global.t" "$S/settings.global"
            ;;
        esac
        ;;
    package)
        case "$2" in
        list) shift 2; pm_list "${1:-}" "${2:-}" ;;
        compile) : ;;
        query-intent-receivers)
            [ -f "$S/receivers" ] && cat "$S/receivers"
            ;;
        esac
        ;;
    *) : ;;
    esac
    exit 0
}

# ------------------------------------------------------------------- media
media_main() {
    # media volume --get --stream N   |   media volume --stream N --set V
    _s=""; _act=""; _val=""
    while [ $# -gt 0 ]; do
        case "$1" in
        --stream) _s=$2; shift 2 ;;
        --get) _act=get; shift ;;
        --set) _act=set; _val=$2; shift 2 ;;
        *) shift ;;
        esac
    done
    [ -z "$_s" ] && exit 1
    case "$_act" in
    get) echo "volume is $(cat "$S/vol.$_s" 2>/dev/null || echo 5)" ;;
    set) echo "$_val" >"$S/vol.$_s" ;;
    esac
    exit 0
}

# ---------------------------------------------------------------------- wm
wm_main() {
    case "$1" in
    density)
        if [ -z "${2:-}" ]; then
            echo "Physical density: 420"
            [ -f "$S/density" ] && echo "Override density: $(cat "$S/density")"
        elif [ "$2" = "reset" ]; then
            rm -f "$S/density"
        else
            echo "$2" >"$S/density"
        fi
        ;;
    size)
        if [ -z "${2:-}" ]; then
            echo "Physical size: 1080x2400"
            [ -f "$S/size" ] && echo "Override size: $(cat "$S/size")"
        elif [ "$2" = "reset" ]; then
            rm -f "$S/size"
        else
            echo "$2" >"$S/size"
        fi
        ;;
    esac
    exit 0
}

# ---------------------------------------------------------- device_config
devcfg_main() {
    _verb=$1; shift
    _ns=$1; _k=$2
    _f="$S/devcfg.$_ns"
    case "$_verb" in
    get)
        _v=""
        [ -f "$_f" ] && _v=$(awk -F'\t' -v k="$_k" '$1==k { print $2; exit }' "$_f")
        [ -z "$_v" ] && echo "null" || echo "$_v"
        ;;
    put)
        touch "$_f"
        awk -F'\t' -v k="$_k" -v v="$3" '
            BEGIN { done = 0 }
            $1 == k { print k "\t" v; done = 1; next }
            { print }
            END { if (!done) print k "\t" v }' "$_f" >"$_f.t" && mv "$_f.t" "$_f"
        ;;
    delete)
        [ -f "$_f" ] || exit 0
        awk -F'\t' -v k="$_k" '$1 != k' "$_f" >"$_f.t" && mv "$_f.t" "$_f"
        # 文件被删空就移除，模拟「键从未存在」的状态
        [ -s "$_f" ] || rm -f "$_f"
        ;;
    esac
    exit 0
}

# --------------------------------------------------------------- dumpsys
dumpsys_main() {
    case "$1" in
    battery)
        echo "Current Battery Service state:"
        echo "  AC powered: false"
        echo "  USB powered: true"
        echo "  status: 2"
        echo "  health: 2"
        echo "  level: 76"
        echo "  voltage: 4201"
        echo "  temperature: 300"
        ;;
    display)
        echo "  refreshRate=120.0"
        ;;
    package)
        _p=${2:-}
        has_pkg "$_p" || exit 0
        echo "Packages:"
        echo "  Package [$_p] (mock):"
        echo "    User 0: installed=true enabled=0"
        [ -f "$S/comps" ] && while IFS= read -r _c; do
            case "$_c" in "$_p"/*) ;; *) continue ;; esac
            echo "  $_c:"
            echo "    enabled=$(cat "$S/comp.$_c" 2>/dev/null || echo 0)"
        done <"$S/comps"
        ;;
    thermalservice)
        echo "ThermalStatus: 0"
        ;;
    *)
        echo "(mock dumpsys $*)"
        ;;
    esac
    exit 0
}

# ------------------------------------------------------------------- 入口
case "$CMD" in
settings)      settings_main "$@" ;;
appops)        appops_main "$@" ;;
pm)            pm_main "$@" ;;
am)            am_main "$@" ;;
cmd)           cmd_main "$@" ;;
media)         media_main "$@" ;;
wm)            wm_main "$@" ;;
device_config) devcfg_main "$@" ;;
dumpsys)       dumpsys_main "$@" ;;
getprop)
    case "$1" in
    ro.build.version.sdk) echo "${MOCK_SDK:-34}" ;;
    sys.boot_completed) echo 1 ;;
    *) cat "$S/prop.$1" 2>/dev/null || : ;;
    esac
    ;;
setprop)
    case "$1" in
    persist.*) echo "Failed to set property" >&2; exit 1 ;;
    esac
    echo "${2:-}" >"$S/prop.$1"
    ;;
id) echo 2000 ;;
svc) echo "$*" >>"$S/svc.log" ;;
ping)
    # 可控延迟替身：MOCK_PING_MS 指定毫秒数，MOCK_PING_FAIL=1 模拟完全丢包
    [ "${MOCK_PING_FAIL:-}" = "1" ] && exit 1
    echo "64 bytes from mock: icmp_seq=1 ttl=64 time=${MOCK_PING_MS:-40} ms"
    ;;
*) die "未知命令 $CMD" ;;
esac
exit 0