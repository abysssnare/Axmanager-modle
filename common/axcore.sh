#!/system/bin/sh
# =============================================================================
# axcore.sh — AxManager 插件公共核心库
# -----------------------------------------------------------------------------
# 设计约束（必须遵守，勿删）：
#   1. AxManager 是「非 root」环境，脚本以 shell(uid 2000) 身份运行。
#      => 不可写 /system、/proc/sys、/sys/devices/system/cpu/**
#      => 只能使用 settings / cmd / pm / am / appops / device_config / dumpsys
#   2. 本库被 action.sh、service.sh、scripts/*.sh 以 `. axcore.sh` 方式引入。
#   3. ui_print 仅在「安装器」上下文中由 AxManager 定义；从 WebUI 调用脚本时
#      并不存在。因此这里必须提供回退实现，否则每行输出都会变成
#      "ui_print: not found"（这是旧版本插件的致命缺陷）。
#   4. 纯 POSIX sh / busybox ash 语法，禁止 bash 专有特性（[[ ]]、数组等）。
#   5. 回滚日志一律以「制表符」分隔，解析必须用 awk -F'\t' 或真实的 tab，
#      禁止写 IFS='\t' —— 在 dash / busybox ash 中它表示「反斜杠 + t」，
#      会把 setting / meta 这类字段拆碎（v3 修复的关键缺陷）。
# =============================================================================

AXCORE_VERSION=3

# ---------------------------------------------------------------------------
# ui_print 回退：仅在未定义时补充，避免覆盖安装器的实现
# ---------------------------------------------------------------------------
if ! command -v ui_print >/dev/null 2>&1; then
    ui_print() { echo "$@"; }
fi

# ---------------------------------------------------------------------------
# 结构化输出：WebUI 依据行首字形着色，终端里同样可读
# ---------------------------------------------------------------------------
ax_ok()   { ui_print "✔ $*"; }
ax_err()  { ui_print "✖ $*"; }
ax_warn() { ui_print "⚠ $*"; }
ax_info() { ui_print "· $*"; }
ax_step() { ui_print "▸ $*"; }
ax_head() { ui_print ""; ui_print "── $* ──"; }

# 供 WebUI 精确提取的结果行（始终位于输出末尾）。取值固定为三态：
#   ok       全部写入成功，无失败项
#   partial  有成功项也有失败项（WebUI 显示为橙色警告，而不是绿色成功）
#   fail     没有任何成功项，或前序回滚未完成导致本次未执行
ax_result() { ui_print "::result:$*"; }

# ---------------------------------------------------------------------------
# ax_init [模块目录]
#   初始化 MODDIR / MODID / AX_STATE / AX_JOURNAL 等全局变量
# ---------------------------------------------------------------------------
ax_init() {
    if [ -n "$1" ]; then
        MODDIR="$1"
    elif [ -z "$MODDIR" ]; then
        MODDIR="$AX_SELF_DIR"
    fi
    # 归一化：去掉结尾斜杠，解析出绝对路径
    MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR="$1"

    MODID=$(ax_prop_get_local id)
    [ -z "$MODID" ] && MODID=$(basename "$MODDIR")

    AX_STATE="$MODDIR/.state"
    AX_JOURNAL="$AX_STATE/journal.tsv"
    AX_PROFILE="$AX_STATE/profile"
    mkdir -p "$AX_STATE" 2>/dev/null

    AX_TOUCHED=0
    AX_FAILED=0
    AX_SKIPPED=0
    AX_UNRECOVERABLE=0

    # -------------------------------------------------------------------
    # 目标用户：以前 10 处调用把 `--user 0` 写死，工作资料 / 多用户设备上
    # 要么漏管要么管错人。这里统一解析当前用户，允许外部用 AX_USER 覆盖；
    # am 不可用时退回 0，保持单用户设备的既有行为。
    # -------------------------------------------------------------------
    if [ -z "${AX_USER:-}" ]; then
        AX_USER=$(am get-current-user 2>/dev/null | tr -d '\r' | head -1)
        case "$AX_USER" in
        ''|*[!0-9]*) AX_USER=0 ;;
        esac
    fi

    # 跨版本状态镜像：宿主更新插件时会 rm -rf 整个 plugins/<id>，
    # 且不执行 uninstall.sh，.state 会被整包删掉。镜像放在宿主不会清理的
    # $AXERONDIR/ax_state/<id>/，由 customize.sh 在安装期回迁。
    # 非宿主环境（离线回归）不设置 AXERONDIR / AX_MIRROR_DIR 时禁用镜像。
    AX_MIRROR=''
    if [ -n "${AX_MIRROR_DIR:-}" ]; then
        AX_MIRROR="$AX_MIRROR_DIR/$MODID"
    elif [ -n "${AXERONDIR:-}" ]; then
        AX_MIRROR="$AXERONDIR/ax_state/$MODID"
    fi
    ax_mirror_save
}

# 读取本模块 module.prop 中的字段
ax_prop_get_local() {
    [ -f "$MODDIR/module.prop" ] || return 1
    sed -n "s/^$1=//p" "$MODDIR/module.prop" 2>/dev/null | head -1 | tr -d '\r'
}

# ---------------------------------------------------------------------------
# 状态镜像：只镜像「回滚日志 / 档位 / 用户配置」这三类可继承状态。
# PID、守护状态机、受限标记、事件、采集快照都是瞬时状态，刻意不镜像，
# 更新后由 service.sh / bootstart 重建，避免把过期状态带进新版本。
# 镜像失败绝不能影响正常写入与回滚，因此所有操作静默且失败不致命。
# ---------------------------------------------------------------------------
AX_STATE_SCHEMA=1

ax_mirror_clear() {
    [ -n "${AX_MIRROR:-}" ] && rm -rf "$AX_MIRROR" 2>/dev/null
    return 0
}

ax_mirror_save() {
    [ -n "${AX_MIRROR:-}" ] || return 0
    if [ ! -s "$AX_JOURNAL" ] && [ ! -s "$AX_PROFILE" ] &&
       [ ! -s "${AX_STATE:-}/guard.conf" ]; then
        rm -rf "$AX_MIRROR" 2>/dev/null
        return 0
    fi
    mkdir -p "$AX_MIRROR" 2>/dev/null || return 0
    chmod 0700 "$AX_MIRROR" 2>/dev/null
    printf 'schema=%s\nversion=%s\nversionCode=%s\n' \
        "$AX_STATE_SCHEMA" "$(ax_prop_get_local version)" "$(ax_prop_get_local versionCode)" \
        >"$AX_MIRROR/meta" 2>/dev/null || return 0
    if [ -s "$AX_JOURNAL" ]; then
        cp "$AX_JOURNAL" "$AX_MIRROR/journal.tsv" 2>/dev/null || return 0
    else
        rm -f "$AX_MIRROR/journal.tsv" 2>/dev/null
    fi
    if [ -s "$AX_PROFILE" ]; then
        cp "$AX_PROFILE" "$AX_MIRROR/profile" 2>/dev/null || return 0
    else
        rm -f "$AX_MIRROR/profile" 2>/dev/null
    fi
    if [ -s "$AX_STATE/guard.conf" ]; then
        cp "$AX_STATE/guard.conf" "$AX_MIRROR/guard.conf" 2>/dev/null
    else
        rm -f "$AX_MIRROR/guard.conf" 2>/dev/null
    fi
    return 0
}

# ---------------------------------------------------------------------------
# 环境与能力探测
# ---------------------------------------------------------------------------

# 是否运行于 AxManager（由 AxManager 注入 AXERON=true）
ax_in_axmanager() { [ "$AXERON" = "true" ]; }

# 当前 uid：0=root 2000=shell
ax_uid() { id -u 2>/dev/null || echo "-1"; }

# 校验权限层级；AxManager 不支持 root 级模块，shell 即为预期状态
ax_check_privilege() {
    _u=$(ax_uid)
    case "$_u" in
    0)    ax_info "运行身份：root（AxManager 不依赖此权限，脚本按 shell 语义执行）" ;;
    2000) ax_info "运行身份：shell (uid 2000) · ADB 级权限" ;;
    *)    ax_warn "运行身份异常 (uid=$_u)，部分命令可能被拒绝" ;;
    esac
}

# 命令是否可用
ax_has() { command -v "$1" >/dev/null 2>&1; }

# Android API 等级
ax_api() { getprop ro.build.version.sdk 2>/dev/null; }

# API 下限检查：ax_need_api 29 "分区存储"
ax_need_api() {
    _a=$(ax_api)
    [ -z "$_a" ] && return 0
    if [ "$_a" -lt "$1" ] 2>/dev/null; then
        ax_warn "${2:-该功能}需要 Android API $1 及以上（当前 $_a），已跳过"
        AX_SKIPPED=$((AX_SKIPPED + 1))
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# 回滚日志
#   格式：类型 \t 参数1 \t 参数2 \t 原始值（记录写入前的真实值）
#   同一目标只记录首次修改前的值，确保回滚到真正的原始状态
# ---------------------------------------------------------------------------
AX_NULL='__ax_null__'

_ax_journal_has() {
    [ -f "$AX_JOURNAL" ] || return 1
    awk -F'\t' -v a="$1" -v b="$2" -v c="$3" \
        '$1==a && $2==b && $3==c { f=1 } END { exit(f?0:1) }' "$AX_JOURNAL" 2>/dev/null
}

_ax_journal_add() {
    _ax_journal_has "$1" "$2" "$3" && return 0
    printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >>"$AX_JOURNAL"
    # 守护型插件的降级写入不经过 ax_finish，必须在这里同步镜像
    ax_mirror_save
}

# 取日志行的第 N 个字段（1..4）。用 cut 而不是 IFS，避免 tab 语义差异。
_ax_jfield() { printf '%s' "$1" | cut -f"$2"; }

# ---------------------------------------------------------------------------
# settings：shell 身份可稳定读写 global / system / secure
#   ax_set <namespace> <key> <value>
# ---------------------------------------------------------------------------
ax_set() {
    _ns="$1"; _k="$2"; _v="$3"
    _old=$(settings get "$_ns" "$_k" 2>/dev/null | tr -d '\r')
    [ -z "$_old" ] || [ "$_old" = "null" ] && _old="$AX_NULL"

    if settings put "$_ns" "$_k" "$_v" 2>/dev/null; then
        _new=$(settings get "$_ns" "$_k" 2>/dev/null | tr -d '\r')
        if [ "$_new" = "$_v" ]; then
            _ax_journal_add setting "$_ns" "$_k" "$_old"
            AX_TOUCHED=$((AX_TOUCHED + 1))
            return 0
        fi
        ax_warn "$_ns/$_k 写入后被系统改写为 \"$_new\""
        AX_FAILED=$((AX_FAILED + 1))
        return 1
    fi
    ax_warn "$_ns/$_k 写入被拒绝"
    AX_FAILED=$((AX_FAILED + 1))
    return 1
}

ax_set_global() { ax_set global "$1" "$2"; }
ax_set_system() { ax_set system "$1" "$2"; }
ax_set_secure() { ax_set secure "$1" "$2"; }

ax_get() { settings get "$1" "$2" 2>/dev/null | tr -d '\r'; }

# 删除一个 settings 键（等价于恢复系统缺省），但仍记录原值以便回滚。
# 裸 `settings delete` 属于破坏性且不可恢复的操作，一律改用本函数。
ax_unset() {
    _ns="$1"; _k="$2"
    _old=$(settings get "$_ns" "$_k" 2>/dev/null | tr -d '\r')
    [ -z "$_old" ] || [ "$_old" = "null" ] && return 0   # 本来就不存在，无需改动也无需记录
    if settings delete "$_ns" "$_k" >/dev/null 2>&1; then
        _ax_journal_add setting "$_ns" "$_k" "$_old"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    ax_warn "$_ns/$_k 删除失败"
    AX_FAILED=$((AX_FAILED + 1))
    return 1
}

# ---------------------------------------------------------------------------
# setprop：绝大多数 persist.* 属性对 shell 是只读的（SELinux neverallow）
#   因此必须「写入后回读校验」，失败即如实告知，不写入回滚日志。
# ---------------------------------------------------------------------------
ax_setprop() {
    _k="$1"; _v="$2"
    _old=$(getprop "$_k" 2>/dev/null)
    setprop "$_k" "$_v" 2>/dev/null
    _new=$(getprop "$_k" 2>/dev/null)
    if [ "$_new" = "$_v" ]; then
        [ -z "$_old" ] && _old="$AX_NULL"
        _ax_journal_add prop "$_k" '-' "$_old"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    ax_warn "属性 $_k 不可写（SELinux 限制或内核不支持），已跳过"
    AX_SKIPPED=$((AX_SKIPPED + 1))
    return 1
}

# ---------------------------------------------------------------------------
# device_config：Android 10+ 的运行时特性开关，shell 可写，效果真实
#   ax_devcfg <namespace> <key> <value>
# ---------------------------------------------------------------------------
ax_devcfg() {
    ax_need_api 29 "device_config" || return 1
    _ns="$1"; _k="$2"; _v="$3"
    _old=$(device_config get "$_ns" "$_k" 2>/dev/null | tr -d '\r')
    [ -z "$_old" ] || [ "$_old" = "null" ] && _old="$AX_NULL"
    if device_config put "$_ns" "$_k" "$_v" 2>/dev/null; then
        _ax_journal_add devcfg "$_ns" "$_k" "$_old"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    ax_warn "device_config $_ns/$_k 写入失败"
    AX_FAILED=$((AX_FAILED + 1))
    return 1
}

# ---------------------------------------------------------------------------
# appops：非 root 环境下最有效的行为管控接口（真实生效、可逆）
#   ax_appops <pkg> <op> <mode>   mode: allow|ignore|deny|default
#   v3：写入前读取该操作的当前 mode 并记入日志；旧版硬编码 default，
#       若用户原本是 ignore/allow，回滚会被改成 default，属于假还原。
# ---------------------------------------------------------------------------
_ax_appops_get() {
    # 行格式：READ_CONTACTS: deny; time=+1h2m3s
    appops get "$1" "$2" 2>/dev/null | tr -d '\r' | awk -F: '
        /:/ {
            s = $2
            sub(/^[ \t]+/, "", s)
            split(s, p, /[; \t]/)
            if (p[1] != "") { print p[1]; exit }
        }' 2>/dev/null
}

ax_appops() {
    _p="$1"; _o="$2"; _m="$3"
    ax_pkg_exists "$_p" || { AX_SKIPPED=$((AX_SKIPPED + 1)); return 1; }
    _old=$(_ax_appops_get "$_p" "$_o")
    [ -z "$_old" ] && _old="default"
    if appops set "$_p" "$_o" "$_m" 2>/dev/null; then
        _ax_journal_add appops "$_p" "$_o" "$_old"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    AX_FAILED=$((AX_FAILED + 1))
    return 1
}

# 逐项记录某包全部「非 default」的 appops 之后再整体 reset。
# 旧版直接 appops reset，等于把用户自定义的全部模式清空且无法恢复。
ax_appops_reset() {
    _p="$1"
    ax_pkg_exists "$_p" || { AX_SKIPPED=$((AX_SKIPPED + 1)); return 1; }
    _n=0
    appops get "$_p" 2>/dev/null | tr -d '\r' | while IFS= read -r _l; do
        case "$_l" in
        ''|*'No operations.'*|'Uid mode:'*) continue ;;
        esac
        _op=$(printf '%s' "$_l" | cut -d: -f1 | tr -d ' ')
        case "$_op" in
        *[!A-Z_]*) continue ;;   # 只接受 OP 名（大写/下划线）
        esac
        _mode=$(printf '%s' "$_l" | cut -d: -f2 | cut -d';' -f1 | tr -d ' ')
        [ "$_mode" = "default" ] && continue
        printf 'appops\t%s\t%s\t%s\n' "$_p" "$_op" "$_mode" >>"$AX_JOURNAL"
        _n=$((_n + 1))
    done
    if appops reset --user "$AX_USER" "$_p" >/dev/null 2>&1 || appops reset "$_p" >/dev/null 2>&1; then
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    ax_warn "$_p 的 appops 重置失败"
    AX_FAILED=$((AX_FAILED + 1))
    return 1
}

# ---------------------------------------------------------------------------
# 包管理
# ---------------------------------------------------------------------------
ax_pkg_exists() {
    pm path "$1" >/dev/null 2>&1 && return 0
    pm list packages "$1" 2>/dev/null | grep -q "^package:$1$"
}

ax_pkg_disabled() {
    pm list packages -d 2>/dev/null | grep -q "^package:$1$"
}

# 关键包保护名单：冻结这些会导致系统无法使用甚至无法开机
AX_PROTECTED='com.android.systemui
com.android.settings
com.android.phone
com.android.server.telecom
com.android.providers.settings
com.android.providers.contacts
com.android.providers.media
com.android.providers.downloads
com.android.providers.telephony
com.android.externalstorage
com.android.documentsui
com.android.permissioncontroller
com.android.packageinstaller
com.google.android.permissioncontroller
com.android.shell
com.android.keychain
com.android.inputdevices
com.android.location.fused
android'

ax_pkg_protected() {
    # 输入法一律保护，否则冻结后无法输入
    case "$1" in
    *inputmethod*|*.ime|*ime.*|*keyboard*) return 0 ;;
    esac
    echo "$AX_PROTECTED" | grep -qx "$1"
}

# ax_pkg_disable <pkg>  停用（可逆，不删除任何文件）
ax_pkg_disable() {
    _p="$1"
    if ax_pkg_protected "$_p"; then
        ax_warn "$_p 属于系统关键组件，已拒绝冻结"
        AX_SKIPPED=$((AX_SKIPPED + 1))
        return 1
    fi
    if ! ax_pkg_exists "$_p"; then
        AX_SKIPPED=$((AX_SKIPPED + 1))
        return 1
    fi
    if ax_pkg_disabled "$_p"; then
        AX_SKIPPED=$((AX_SKIPPED + 1))
        return 0
    fi
    if pm disable-user --user "$AX_USER" "$_p" >/dev/null 2>&1; then
        _ax_journal_add pkg "$_p" '-' enabled
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    ax_warn "$_p 冻结失败（可能受厂商保护）"
    AX_FAILED=$((AX_FAILED + 1))
    return 1
}

ax_pkg_enable() {
    ax_pkg_exists "$1" || return 1
    pm enable --user "$AX_USER" "$1" >/dev/null 2>&1 || pm enable "$1" >/dev/null 2>&1
}

# 停止应用（不杀白名单）
ax_pkg_stop() {
    ax_pkg_protected "$1" && return 1
    am force-stop --user "$AX_USER" "$1" >/dev/null 2>&1 || am force-stop "$1" >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# 组件级控制：可精确冻结广告/自启接收器而不影响应用主体
# ---------------------------------------------------------------------------
# 组件启用状态取值与 PackageManager 常量一致：
#   0=default 1=enabled 2=disabled 3=disabled-user 4=disabled-until-used
# shell 无法通过 pm 直接读取，只能从 dumpsys package 尽力解析；
# 解析不到时返回 unknown（回滚时按「原本启用」处理并给出警告）。
_ax_comp_state() {
    _p=${1%%/*}
    dumpsys package "$_p" 2>/dev/null | tr -d '\r' | awk -v c="$1" '
        index($0, c) { f = 1; n = 0 }
        f {
            if (match($0, /enabled=[0-9]/)) {
                print substr($0, RSTART + 8, 1)
                exit
            }
            n++
            if (n > 12) f = 0
        }' 2>/dev/null | head -1
}

ax_comp_disable() {
    _c="$1"
    _p=${_c%%/*}
    ax_pkg_protected "$_p" && return 1
    ax_pkg_exists "$_p" || return 1
    _st=$(_ax_comp_state "$_c")
    [ -z "$_st" ] && _st="unknown"
    # 原本已停用：无需再改，也不记录（回滚时保持停用）
    case "$_st" in
    2|3|4) AX_SKIPPED=$((AX_SKIPPED + 1)); return 0 ;;
    esac
    if pm disable-user --user "$AX_USER" "$_c" >/dev/null 2>&1 || pm disable --user "$AX_USER" "$_c" >/dev/null 2>&1; then
        _ax_journal_add comp "$_c" '-' "$_st"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    AX_FAILED=$((AX_FAILED + 1))
    return 1
}

ax_comp_enable() { pm default-state --user "$AX_USER" "$1" >/dev/null 2>&1 || pm enable --user "$AX_USER" "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------------------------
# cmd / 温控 / 免打扰 / 音量 / 待机分组 / 显示密度：v3 新增的可回滚封装
#   这些接口旧版本「只改不记」，导致一键回滚后设置仍残留。
# ---------------------------------------------------------------------------

# 固定高性能调度（无查询接口，只能按「关闭」作为还原值）
ax_perf_mode() {
    _v="$1"
    ax_need_api 30 "固定高性能模式" || return 1
    if cmd power set-fixed-performance-mode-enabled "$_v" >/dev/null 2>&1; then
        _ax_journal_add cmd "power-fixed-perf" '-' "false"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    ax_warn "固定高性能模式不被本机支持"
    AX_SKIPPED=$((AX_SKIPPED + 1))
    return 1
}

# 温控节流覆盖：0=无节流 1..6=逐级加重；reset=交还系统托管（不记录）
ax_thermal() {
    if [ "$1" = "reset" ]; then
        cmd thermalservice reset >/dev/null 2>&1
        return $?
    fi
    if cmd thermalservice override-status "$1" >/dev/null 2>&1; then
        _ax_journal_add thermal "$1" '-' "reset"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    ax_warn "温控覆盖失败（厂商可能已锁定 thermalservice）"
    AX_SKIPPED=$((AX_SKIPPED + 1))
    return 1
}

# 免打扰开关：原值从 settings global zen_mode 推断（0=关闭）
ax_dnd() {
    _v="$1"
    _z=$(ax_get global zen_mode)
    case "$_z" in
    ''|0|*[!0-9]*) _old="off" ;;
    *)             _old="on" ;;
    esac
    if cmd notification set_dnd "$_v" >/dev/null 2>&1; then
        _ax_journal_add meta dnd '-' "$_old"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    ax_warn "免打扰设置失败（部分 ROM 限制 shell 调用）"
    AX_SKIPPED=$((AX_SKIPPED + 1))
    return 1
}

_ax_vol_get() {
    _out=$(media volume --get --stream "$1" 2>/dev/null | tr -d '\r')
    # 优先取 "volume is N" / "volume: N" 里的数字，避免把 stream 编号当成音量
    _v=$(printf '%s' "$_out" | sed -n 's/.*[Vv]olume[^0-9]*\([0-9][0-9]*\).*/\1/p' | head -1)
    [ -n "$_v" ] || _v=$(printf '%s' "$_out" | grep -oE '[0-9]+' | head -1)
    printf '%s' "$_v"
}

# 音量：原值通过 media volume --get 读取，可精确还原
ax_volume() {
    _s="$1"; _v="$2"
    _old=$(_ax_vol_get "$_s")
    [ -z "$_old" ] && _old="$AX_NULL"
    if media volume --stream "$_s" --set "$_v" >/dev/null 2>&1; then
        _ax_journal_add meta volume "stream$_s" "$_old"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    ax_warn "stream $_s 音量设置失败"
    AX_SKIPPED=$((AX_SKIPPED + 1))
    return 1
}

# 待机分组：原值通过 am get-standby-bucket 读取
ax_standby() {
    _p="$1"; _b="$2"
    _old=$(am get-standby-bucket "$_p" 2>/dev/null | tr -d '\r' |
        grep -oE 'active|working_set|frequent|rare|restricted|never' | head -1)
    [ -z "$_old" ] && _old="active"
    if am set-standby-bucket "$_p" "$_b" >/dev/null 2>&1; then
        _ax_journal_add meta bucket "$_p" "$_old"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    return 1
}

# 显示密度：记录「覆盖值」；无覆盖时记录 reset，回滚即恢复物理密度
_ax_density_get() {
    wm density 2>/dev/null | tr -d '\r' | awk -F: '
        /[Oo]verride density/ { gsub(/[^0-9]/, "", $2); if ($2 != "") { print $2; exit } }
        /[Pp]hysical density/ {
            if (phys == "") { gsub(/[^0-9]/, "", $2); phys = $2 }
        }
        END { if (phys != "") print "reset:" phys }' 2>/dev/null | head -1
}

ax_density() {
    _v="$1"
    _cur=$(_ax_density_get)
    case "$_cur" in
    reset:*) _old="reset" ;;
    '')      _old="reset" ;;
    *)       _old="$_cur" ;;
    esac
    if wm density "$_v" >/dev/null 2>&1; then
        _ax_journal_add meta density '-' "$_old"
        AX_TOUCHED=$((AX_TOUCHED + 1))
        return 0
    fi
    ax_warn "显示密度设置失败"
    AX_FAILED=$((AX_FAILED + 1))
    return 1
}

ax_wm_reset() {
    wm density reset >/dev/null 2>&1
    wm size reset >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Data Saver（cmd netpolicy restrict-background）：v3.1 新增的可回滚封装
#   这是系统级开关，会影响所有应用的后台数据。裸 `cmd netpolicy set` 不记录
#   原值，回滚后会残留「后台应用全部断网」，是最危险的不可逆改动之一。
#   这里写入前读回真实原值、写入后再回读校验，并记入日志供 ax_revert_all 还原。
# ---------------------------------------------------------------------------
_ax_netpolicy_get() {
    cmd netpolicy get restrict-background 2>/dev/null | tr -d '\r' |
        grep -oE 'true|false' | head -1
}

ax_netpolicy() {
    _v="$1"
    case "$_v" in true|false) ;; *) ax_warn "Data Saver 只接受 true/false"; return 1 ;; esac
    _old=$(_ax_netpolicy_get)
    [ -z "$_old" ] && _old="false"
    if cmd netpolicy set restrict-background "$_v" >/dev/null 2>&1; then
        _now=$(_ax_netpolicy_get)
        if [ "$_now" = "$_v" ]; then
            _ax_journal_add netpolicy restrict-background '-' "$_old"
            AX_TOUCHED=$((AX_TOUCHED + 1))
            return 0
        fi
        ax_warn "Data Saver 写入后回读为「${_now:-空}」，ROM 可能忽略了本次调用"
        AX_FAILED=$((AX_FAILED + 1))
        return 1
    fi
    ax_warn "Data Saver 开关不被本机支持（部分 ROM 限制 shell 调用 netpolicy）"
    AX_SKIPPED=$((AX_SKIPPED + 1))
    return 1
}

# ---------------------------------------------------------------------------
# Data Saver 白名单（cmd netpolicy add/remove restrict-background-whitelist）
#   v3.1：白名单同样是系统级持久状态。裸 add/remove 不记录原状态，回滚后
#   代理类应用要么继续被放行、要么永久失去后台流量。这里按 UID 记录改动前的
#   在表状态（1/0），由 ax_revert_all 精确还原，并同样做写入后回读校验。
# ---------------------------------------------------------------------------
_ax_netpolicy_wl_has() {
    cmd netpolicy list restrict-background-whitelist 2>/dev/null |
        tr -d '\r' | grep -oE '[0-9]+' | grep -qx "$1"
}

ax_netpolicy_wl() {
    _act="$1"; _u="$2"
    case "$_act" in add|remove) ;; *) ax_warn "白名单只接受 add/remove"; return 1 ;; esac
    case "$_u" in ''|*[!0-9]*) ax_warn "UID 必须是纯数字：${_u:-空}"; return 1 ;; esac
    _old=0
    _ax_netpolicy_wl_has "$_u" && _old=1
    case "$_act:$_old" in
    add:1|remove:0) ax_info "UID=$_u 已处于目标状态，无需写入"; return 0 ;;
    esac
    if cmd netpolicy "$_act" restrict-background-whitelist "$_u" >/dev/null 2>&1; then
        _want=0; [ "$_act" = add ] && _want=1
        _now=0
        _ax_netpolicy_wl_has "$_u" && _now=1
        if [ "$_now" = "$_want" ]; then
            _ax_journal_add netpolicywl "$_u" '-' "$_old"
            AX_TOUCHED=$((AX_TOUCHED + 1))
            return 0
        fi
        ax_warn "白名单写入后回读不符（UID=$_u），ROM 可能忽略了本次调用"
        AX_FAILED=$((AX_FAILED + 1))
        return 1
    fi
    ax_warn "白名单写入不被本机支持（部分 ROM 限制 shell 调用 netpolicy）"
    AX_SKIPPED=$((AX_SKIPPED + 1))
    return 1
}

# ---------------------------------------------------------------------------
# 通知：瞬时副作用，没有可回滚的持久状态，因此刻意不写回滚日志。
#   调用方不应把它当作「已生效的设置」，它只负责把状态变化告知用户。
# ---------------------------------------------------------------------------
ax_notify() {
    [ -n "$1" ] || return 0
    cmd notification post -S bigtext -t "$1" "${AX_NOTIFY_TAG:-axmanager}" \
        "${2:- }" >/dev/null 2>&1
    return 0
}

ax_notify_cancel() {
    cmd notification cancel "${AX_NOTIFY_TAG:-axmanager}" >/dev/null 2>&1
    return 0
}

# ---------------------------------------------------------------------------
# ax_revert_all — 按日志逆序回滚全部改动
#   返回 0：全部还原成功，日志已清空
#   返回 1：存在失败项，日志保留并输出失败清单（用户可手动补救）
# ---------------------------------------------------------------------------
_ax_restore_one() {
    _t="$1"; _a1="$2"; _a2="$3"; _ov="$4"
    case "$_t" in
    setting)
        if [ "$_ov" = "$AX_NULL" ]; then
            settings delete "$_a1" "$_a2" >/dev/null 2>&1
        else
            settings put "$_a1" "$_a2" "$_ov" >/dev/null 2>&1 || return 1
            _now=$(settings get "$_a1" "$_a2" 2>/dev/null | tr -d '\r')
            [ "$_now" = "$_ov" ] || return 1
        fi
        ;;
    prop)
        [ "$_ov" = "$AX_NULL" ] && return 0
        setprop "$_a1" "$_ov" 2>/dev/null || return 1
        ;;
    devcfg)
        if [ "$_ov" = "$AX_NULL" ]; then
            device_config delete "$_a1" "$_a2" >/dev/null 2>&1
        else
            device_config put "$_a1" "$_a2" "$_ov" >/dev/null 2>&1 || return 1
        fi
        ;;
    pkg)
        ax_pkg_enable "$_a1" || return 1
        ;;
    comp)
        # 原本就是停用状态：保持原样；否则恢复默认启用
        case "$_ov" in
        2|3|4) return 0 ;;
        esac
        ax_comp_enable "$_a1" || return 1
        ;;
    appops)
        appops set "$_a1" "$_a2" "$_ov" >/dev/null 2>&1 || return 1
        ;;
    cmd)
        case "$_a1" in
        power-fixed-perf)
            cmd power set-fixed-performance-mode-enabled "${_ov:-false}" >/dev/null 2>&1 || return 1
            ;;
        *)
            return 2 ;;
        esac
        ;;
    thermal)
        cmd thermalservice reset >/dev/null 2>&1 || return 1
        ;;
    netpolicy)
        cmd netpolicy set restrict-background "$_ov" >/dev/null 2>&1 || return 1
        [ "$(_ax_netpolicy_get)" = "$_ov" ] || return 1
        ;;
    netpolicywl)
        if [ "$_ov" = "1" ]; then
            cmd netpolicy add restrict-background-whitelist "$_a1" >/dev/null 2>&1 || return 1
            _ax_netpolicy_wl_has "$_a1" || return 1
        else
            cmd netpolicy remove restrict-background-whitelist "$_a1" >/dev/null 2>&1 || return 1
            _ax_netpolicy_wl_has "$_a1" && return 1
        fi
        ;;
    meta)
        case "$_a1" in
        volume)
            [ "$_ov" = "$AX_NULL" ] && return 2
            _s=${_a2#stream}
            media volume --stream "$_s" --set "$_ov" >/dev/null 2>&1 || return 1
            ;;
        dnd)
            cmd notification set_dnd "${_ov:-off}" >/dev/null 2>&1 || return 1
            ;;
        bucket)
            [ "$_ov" = "$AX_NULL" ] && _ov="active"
            am set-standby-bucket "$_a2" "$_ov" >/dev/null 2>&1 || return 1
            ;;
        density)
            if [ "$_ov" = "$AX_NULL" ] || [ "$_ov" = "reset" ]; then
                wm density reset >/dev/null 2>&1 || return 1
            else
                wm density "$_ov" >/dev/null 2>&1 || return 1
            fi
            ;;
        size)
            if [ "$_ov" = "$AX_NULL" ] || [ "$_ov" = "reset" ]; then
                wm size reset >/dev/null 2>&1 || return 1
            else
                wm size "$_ov" >/dev/null 2>&1 || return 1
            fi
            ;;
        *)
            # 旧版本留下的 op / wakelock / post_notification 记录没有包名，
            # 无法逐条还原，如实报告而不假装成功。
            return 2 ;;
        esac
        ;;
    *)
        return 2 ;;
    esac
    return 0
}

ax_revert_all() {
    if [ ! -s "$AX_JOURNAL" ]; then
        ax_info "没有需要回滚的记录，当前已是原始状态"
        rm -f "$AX_PROFILE" 2>/dev/null
        ax_mirror_clear
        return 0
    fi

    _total=$(grep -c . "$AX_JOURNAL" 2>/dev/null)
    _rev="$AX_STATE/.revert.$$"
    # tac 在 toybox 中可用；不可用时用 awk 逆序，二者都比 sed 的 G;h 可靠
    if ax_has tac; then
        tac "$AX_JOURNAL" >"$_rev" 2>/dev/null
    else
        awk '{ l[NR] = $0 } END { for (i = NR; i > 0; i--) print l[i] }' "$AX_JOURNAL" >"$_rev"
    fi

    _n=0; _bad=0; _lost=0
    while IFS= read -r _line; do
        case "$_line" in ''|'#'*) continue ;; esac
        _t=$(_ax_jfield "$_line" 1)
        _a1=$(_ax_jfield "$_line" 2)
        _a2=$(_ax_jfield "$_line" 3)
        _ov=$(_ax_jfield "$_line" 4)
        _ax_restore_one "$_t" "$_a1" "$_a2" "$_ov"
        case $? in
        0) ;;
        2)
            _lost=$((_lost + 1))
            ax_warn "无法精确还原：$_t $_a1 $_a2（该项由旧版本写入，缺少原始值）"
            ;;
        *)
            _bad=$((_bad + 1))
            ax_err "回滚失败：$_t $_a1 $_a2"
            ;;
        esac
        _n=$((_n + 1))
    done <"$_rev"
    rm -f "$_rev" 2>/dev/null

    AX_UNRECOVERABLE=$_lost

    if [ "$_bad" -gt 0 ]; then
        ax_err "回滚未完成：$_n 项中 $_bad 项失败，日志已保留以便手动补救"
        ax_info "日志：$AX_JOURNAL（可用文本编辑器查看，或重新点一次回滚重试）"
        return 1
    fi

    rm -f "$AX_JOURNAL" "$AX_PROFILE" 2>/dev/null
    # 回滚完成即回到原始状态，镜像必须一起清掉，避免下次安装误判成升级
    ax_mirror_clear
    if [ "$_lost" -gt 0 ]; then
        ax_warn "已回滚 $_n 项；其中 $_lost 项因缺少原始值只能保持现状"
        return 0
    fi
    ax_ok "已回滚 $_n 项改动，恢复到原始状态"
    return 0
}

# ---------------------------------------------------------------------------
# 档位状态：记录/读取当前生效的方案，供 WebUI 高亮与开机自恢复使用
# ---------------------------------------------------------------------------
ax_profile_save() { echo "$1" >"$AX_PROFILE" 2>/dev/null; ax_mirror_save; }
ax_profile_load() { cat "$AX_PROFILE" 2>/dev/null | tr -d '\r\n'; }

# 应用收尾：输出统计并保存档位，结果行按三态返回
ax_finish() {
    [ -n "$1" ] && ax_profile_save "$1"
    ui_print ""
    ax_info "生效 $AX_TOUCHED 项 · 跳过 $AX_SKIPPED 项 · 失败 $AX_FAILED 项"
    if [ "$AX_TOUCHED" -eq 0 ] && [ "$AX_FAILED" -gt 0 ]; then
        ax_result "fail"
        return 1
    fi
    if [ "$AX_FAILED" -gt 0 ]; then
        ax_result "partial"
        return 0
    fi
    ax_result "ok"
    return 0
}

# ---------------------------------------------------------------------------
# JSON 输出：供 WebUI 的监控/列表类接口使用
# ---------------------------------------------------------------------------
ax_json_esc() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' \
        -e 's/\t/\\t/g' -e 's/\r//g' | tr '\n' ' '
}
_AX_JFIRST=1
ax_json_begin() { _AX_JFIRST=1; printf '{'; }
ax_json_kv() {
    [ "$_AX_JFIRST" -eq 1 ] || printf ','
    _AX_JFIRST=0
    printf '"%s":"%s"' "$(ax_json_esc "$1")" "$(ax_json_esc "$2")"
}
ax_json_kvraw() {
    [ "$_AX_JFIRST" -eq 1 ] || printf ','
    _AX_JFIRST=0
    printf '"%s":%s' "$(ax_json_esc "$1")" "$2"
}
ax_json_end() { printf '}\n'; }

# 数字兜底：空值或非数字统一返回 0，避免 WebUI 出现 NaN
ax_num() {
    case "$1" in
    '') echo "${2:-0}" ;;
    -*)
        case "${1#-}" in
        ''|*[!0-9]*) echo "${2:-0}" ;;
        *) echo "$1" ;;
        esac
        ;;
    *[!0-9]*) echo "${2:-0}" ;;
    *) echo "$1" ;;
    esac
}

# ---------------------------------------------------------------------------
# 常用只读采集
# ---------------------------------------------------------------------------
ax_battery() { dumpsys battery 2>/dev/null; }
ax_battery_field() { ax_battery | sed -n "s/^ *$1: *//p" | head -1 | tr -d '\r'; }

# 内存（单位 KB）
ax_mem_field() { sed -n "s/^$1: *\([0-9]*\).*/\1/p" /proc/meminfo 2>/dev/null | head -1; }

# CPU 核心数
ax_cpu_cores() { grep -c '^processor' /proc/cpuinfo 2>/dev/null; }