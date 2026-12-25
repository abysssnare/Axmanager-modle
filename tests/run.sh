#!/usr/bin/env bash
# =============================================================================
# tests/run.sh — apply → revert 往返一致性回归
# -----------------------------------------------------------------------------
# 每个用例的判定标准只有一条：**回滚后的系统状态必须与运行前逐字节一致**。
# 这正好守住本次修复的核心承诺「所有改动均可一键精确回滚」：
#   · 若某个写入没有被日志记录（旧版的 cmd / thermal / meta 就是这样），
#     回滚后状态必然残留 → diff 失败；
#   · 若日志解析写错（旧版 IFS='\t' 把每个字段拆碎），回滚会写回垃圾值 → 失败；
#   · 若原值被硬编码成 default / enabled，也会在 diff 里暴露。
#
# 用法：bash tests/run.sh            全部用例
#       bash tests/run.sh cpu_tuner  仅跑 id 含该子串的用例
# =============================================================================
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/ax-mock.XXXXXX")
# Git Bash 的 TMPDIR 可能是 Windows 路径，转成 POSIX 路径才能放进 PATH
command -v cygpath >/dev/null 2>&1 && WORK=$(cygpath -u "$WORK")
BIN="$WORK/bin"
export MOCK_STATE="$WORK/state"
export MOCK_BIN="$BIN"
MOCK="$ROOT/tests/mock/mock.sh"

# 离线回归：注入一段 telephony.registry 快照与制式/延迟，覆盖「假满格 → 降级
# → 回滚」与 NR 数值范围校验，无需真机 dumpsys / 真实公网 ping。
export AXNP_TEST_REG='ssRsrp = -80 ssRsrq = -11 ssSinr = -5'
export AXNP_TEST_TYPE=5G
export AXNP_PING=260
export AXNP_SKIP_PREFETCH=1
export MOCK_PING_MS=40

if [ ! -d "$ROOT/dist" ] || [ -z "$(ls -A "$ROOT/dist" 2>/dev/null)" ]; then
    echo "· dist/ 为空，先执行构建"
    node "$ROOT/tools/build.mjs" >/dev/null || { echo "✖ 构建失败"; exit 1; }
fi

mkdir -p "$BIN" "$MOCK_STATE"
for c in settings appops pm am cmd media wm device_config getprop setprop dumpsys id svc ping; do
    # 用包装脚本而不是软链：这样不依赖 mock.sh 的可执行位，检出权限不一致也不会误判
    cat >"$BIN/$c" <<EOF
#!/bin/sh
exec env MOCK_CMD=$c sh "$MOCK" "\$@"
EOF
    chmod +x "$BIN/$c" 2>/dev/null
done
export PATH="$BIN:$PATH"

# ---------------------------------------------------------------- 状态快照
snapshot() {
    ( cd "$MOCK_STATE" && find . -type f ! -name 'svc.log' ! -name '*.t' | LC_ALL=C sort | while IFS= read -r f; do
        printf '== %s\n' "$f"
        case "$f" in
        ./appops.*) LC_ALL=C sort "$f" ;;   # appops 是集合语义，行序不代表状态
        *) cat "$f" ;;
        esac
        echo
    done )
}

# ---------------------------------------------------------------- 初始状态
# 刻意把每一项都设成「非出厂默认」，这样只有真正读到原值并写回才能 diff 通过。
seed() {
    rm -rf "$MOCK_STATE"
    mkdir -p "$MOCK_STATE"
    cat >"$MOCK_STATE/packages" <<'EOF'
com.android.chrome
com.android.shell
com.tencent.mm
com.tencent.mobileqq
com.example.game
com.example.shop
com.example.news
com.example.vpn
com.example.msa.analytics
EOF
    while IFS= read -r p; do echo 1 >"$MOCK_STATE/pkg.$p"; echo working_set >"$MOCK_STATE/bucket.$p"; done \
        <"$MOCK_STATE/packages"

    printf 'low_power\t1\ncached_apps_freezer\tenabled\nadaptive_battery_management_enabled\t1\nwindow_animation_scale\t1.0\ntransition_animation_scale\t1.0\nanimator_duration_scale\t1.0\nlow_power_trigger_level\t20\nheads_up_notifications_enabled\t1\nzen_mode\t0\nhttp_proxy\t:0\n' \
        >"$MOCK_STATE/settings.global"
    printf 'peak_refresh_rate\t60\nmin_refresh_rate\t60\nscreen_brightness\t128\nscreen_brightness_mode\t1\naccelerometer_rotation\t1\nmaster_balance\t0\nsound_effects_enabled\t1\nhaptic_feedback_enabled\t1\ndtmf_tone\t1\n' \
        >"$MOCK_STATE/settings.system"
    printf 'icon_blacklist\t\nsysui_nav_bar\t\nstatus_bar_show_battery_percent\t0\nsysui_qqs_count\t5\n' \
        >"$MOCK_STATE/settings.secure"

    for s in 0 2 3 4 5 6; do echo $((s + 3)) >"$MOCK_STATE/vol.$s"; done

    for p in $(cat "$MOCK_STATE/packages"); do
        printf 'POST_NOTIFICATION\tallow\nWAKE_LOCK\tignore\nRUN_IN_BACKGROUND\tallow\nRUN_ANY_IN_BACKGROUND\tallow\n' \
            >"$MOCK_STATE/appops.$p"
    done

    printf 'false\n' >"$MOCK_STATE/perf"
    printf 'false\n' >"$MOCK_STATE/netpolicy"
    printf '10100\n' >"$MOCK_STATE/netpolicy.wl"
    printf '10200\n' >"$MOCK_STATE/uid.com.example.vpn"
    printf 'off\n' >"$MOCK_STATE/dnd"

    cat >"$MOCK_STATE/comps" <<'EOF'
com.example.game/.BootReceiver
com.example.shop/.BootReceiver
com.example.news/.BootReceiver
EOF
    cat >"$MOCK_STATE/receivers" <<'EOF'
com.example.game/.BootReceiver
com.example.shop/.BootReceiver
com.example.news/.BootReceiver
EOF
}

# ------------------------------------------------------------------- 用例
# 格式：模块 id:档位（自定义动词用例用 "id::verb args" 写法由 run_custom 处理）
CASES="
cpu_tuner_ax:performance
game_toolbox_ax:extreme
thermal_monitor_ax:cool1
charge_thermal_ax:cool
game_gpu_tune_ax:battery
notification_control_ax:focus
doze_tuner_ax:aggressive
background_optimize_ax:aggressive
battery_guardian_ax:endurance
audio_balance_ax:boost
bluetooth_audio_ax:hifi
system_ui_tweak_ax:compact
app_freeze_ax:deep
boot_control_ax:smart
gpu_tune_ax:performance
proxy_switch_ax:capture
carrier_mode_ax:auto
carrier_mode_ax:lte_only
scene_mode_ax:game
smart_dns_ax:auto
vpn_stable_ax:stable
"

pass=0
fail=0
failed_cases=""

report_fail() {
    fail=$((fail + 1))
    failed_cases="$failed_cases $1"
    echo "✖ $1"
    [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /'
}

run_case() {
    _id=$1
    _prof=$2
    _label="$_id/$_prof"
    _api="$ROOT/dist/$_id/scripts/api.sh"
    [ -f "$_api" ] || { report_fail "$_label" "缺少构建产物 $_api"; return; }

    seed
    snapshot >"$WORK/before.txt"
    _out="$WORK/$_id.out"

    sh "$_api" apply "$_prof" >"$_out" 2>&1
    _rc=$?
    if ! grep -q '^::result:ok' "$_out"; then
        report_fail "$_label" "apply 结果不是 ok（rc=$_rc）：
$(tail -6 "$_out")"
        return
    fi
    if [ ! -s "$ROOT/dist/$_id/.state/journal.tsv" ]; then
        report_fail "$_label" "apply 后日志为空，说明没有可回滚的改动"
        return
    fi

    sh "$_api" revert >>"$_out" 2>&1
    _rc=$?
    if ! grep -q '^::result:ok' "$_out"; then
        report_fail "$_label" "revert 结果不是 ok（rc=$_rc）：
$(tail -6 "$_out")"
        return
    fi

    snapshot >"$WORK/after.txt"
    if ! diff -u "$WORK/before.txt" "$WORK/after.txt" >"$WORK/diff.txt"; then
        report_fail "$_label" "回滚后状态与运行前不一致：
$(head -40 "$WORK/diff.txt")"
        return
    fi
    if [ -s "$ROOT/dist/$_id/.state/journal.tsv" ]; then
        report_fail "$_label" "回滚成功后日志仍然存在"
        return
    fi

    pass=$((pass + 1))
    echo "✔ $_label"
}

# 自定义动词：同样要求「操作 → revert → 状态复原」
run_custom() {
    _id=$1; shift
    _label="$_id/$*"
    _api="$ROOT/dist/$_id/scripts/api.sh"
    seed
    snapshot >"$WORK/before.txt"
    _out="$WORK/$_id.custom.out"

    sh "$_api" "$@" >"$_out" 2>&1
    # AX_EXPECT_JOURNAL=1：该动作必须真的产生可回滚的写入，
    # 否则「apply → revert 状态一致」会在什么都没改的情况下假通过
    if [ -n "${AX_EXPECT_JOURNAL:-}" ] && [ ! -s "$ROOT/dist/$_id/.state/journal.tsv" ]; then
        report_fail "$_label" "动作未产生回滚日志，说明降级等关键写入没有发生"
        return
    fi
    if ! grep -q '::result:ok' "$_out"; then
        report_fail "$_label" "自定义动作未返回 ok：
$(tail -6 "$_out")"
        return
    fi
    sh "$_api" revert >>"$_out" 2>&1
    if ! grep -q '::result:ok' "$_out"; then
        report_fail "$_label" "revert 未返回 ok：
$(tail -6 "$_out")"
        return
    fi
    snapshot >"$WORK/after.txt"
    if ! diff -u "$WORK/before.txt" "$WORK/after.txt" >"$WORK/diff.txt"; then
        report_fail "$_label" "回滚后状态不一致：
$(head -40 "$WORK/diff.txt")"
        return
    fi
    pass=$((pass + 1))
    echo "✔ $_label"
}

# 失败路径：写入被拒时必须报 partial 且保留日志，不能显示绿色成功
run_partial() {
    _label="cpu_tuner_ax/partial-on-denied-write"
    _api="$ROOT/dist/cpu_tuner_ax/scripts/api.sh"
    seed
    snapshot >"$WORK/before.txt"
    _out="$WORK/partial.out"

    MOCK_DENY_PUT='global/low_power' sh "$_api" apply performance >"$_out" 2>&1
    if ! grep -q '^::result:partial' "$_out"; then
        report_fail "$_label" "写入被拒时未返回 partial：
$(tail -8 "$_out")"
        return
    fi
    if [ ! -s "$ROOT/dist/cpu_tuner_ax/.state/journal.tsv" ]; then
        report_fail "$_label" "partial 状态下日志被清空了，用户无法补救"
        return
    fi

    sh "$_api" revert >"$_out" 2>&1
    if ! grep -q '^::result:ok' "$_out"; then
        report_fail "$_label" "解除拒绝后回滚仍失败：
$(tail -8 "$_out")"
        return
    fi
    snapshot >"$WORK/after.txt"
    diff -u "$WORK/before.txt" "$WORK/after.txt" >"$WORK/diff.txt" || {
        report_fail "$_label" "回滚后状态不一致：
$(head -40 "$WORK/diff.txt")"
        return
    }
    pass=$((pass + 1))
    echo "✔ $_label"
}

filter=${1:-}
for line in $CASES; do
    [ -z "$line" ] && continue
    id=${line%%:*}
    prof=${line#*:}
    [ -n "$filter" ] && case "$id" in *"$filter"*) ;; *) continue ;; esac
    run_case "$id" "$prof"
done

if [ -z "$filter" ] || case "app_ops_manager" in *"$filter"*) true ;; *) false ;; esac; then
    run_custom app_ops_manager_ax deny com.example.shop CAMERA
    run_custom app_ops_manager_ax allow com.example.news READ_CONTACTS
    run_custom app_ops_manager_ax reset com.example.game
    run_partial
fi

if [ -z "$filter" ] || case "capability_probe" in *"$filter"*) true ;; *) false ;; esac; then
    run_custom capability_probe_ax probe
    run_custom capability_probe_ax export
fi

if [ -z "$filter" ] || case "network_suite" in *"$filter"*) true ;; *) false ;; esac; then
    # 注入的 RSRP=-80 / SINR=-5 / Ping=260 会触发假满格降级，
    # 随后 revert 必须按日志把 PNM 双键精确还原。
    # 先清掉上一次运行可能残留的受限标记/状态机，保证用例幂等。
    rm -f "$ROOT/dist/cellular_guard_ax/.state/pnm_restricted" \
          "$ROOT/dist/cellular_guard_ax/.state/guard.state" \
          "$ROOT/dist/cellular_guard_ax/.state/journal.tsv" \
          "$ROOT/dist/cellular_guard_ax/.state/guard.pid" 2>/dev/null
    AX_EXPECT_JOURNAL=1 run_custom cellular_guard_ax once
    run_custom oem_compat_ax probe
    run_custom network_diag_ax full
    run_custom dns_health_ax full
    run_custom netpolicy_audit_ax audit
    run_custom smart_dns_ax bench
    # 白名单 addwl 必须真的产生可回滚写入，否则回滚往返会假通过
    AX_EXPECT_JOURNAL=1 run_custom vpn_stable_ax addwl com.example.vpn
    run_custom vpn_stable_ax wllist
    run_custom vpn_stable_ax export
fi

if [ -z "$filter" ] || case "privacy_suite" in *"$filter"*) true ;; *) false ;; esac; then
    run_custom privacy_audit_ax scan com.example.game
    run_custom privacy_audit_ax items
    AX_EXPECT_JOURNAL=1 run_custom appops_privacy_preset_ax applypreset com.example.game
    run_custom appops_privacy_preset_ax query com.example.game
fi

if [ -z "$filter" ] || case "game_suite" in *"$filter"*) true ;; *) false ;; esac; then
    run_custom game_netcheck_ax bench
    AX_EXPECT_JOURNAL=1 run_custom game_focus_ax start com.example.game
fi

echo ""
if [ "$fail" -gt 0 ]; then
    echo "回归失败：$pass 通过 / $fail 失败 —$failed_cases"
    exit 1
fi
echo "回归通过：$pass 个用例（apply → revert 状态逐字节复原）"
exit 0