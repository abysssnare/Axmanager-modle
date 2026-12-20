#!/system/bin/sh
# 由 tools/build.mjs 自动同步，请勿直接编辑（源文件：common/templates/service-daemon.sh）
# -----------------------------------------------------------------------------
# AxManager 在 BOOT_COMPLETED 的 late_start 阶段执行本脚本。
# 供 plugin.json 声明 "bootService": true 的守护型插件使用：
#   1. 重放上次档位（若插件有档位）
#   2. 拉起单实例后台调度器（bootstart 自带 PID 锁，重复调用不会产生第二个循环）
# 调度器所有系统写入仍走 scripts/api.sh 的 ax_* 封装，回滚日志照常生效。
# -----------------------------------------------------------------------------
MODDIR=${0%/*}

[ -f "$MODDIR/disable" ] && exit 0

(
    i=0
    while [ "$i" -lt 5 ]; do
        [ "$(getprop sys.boot_completed)" = "1" ] && break
        sleep 2
        i=$((i + 1))
    done
    if [ -s "$MODDIR/.state/profile" ]; then
        sh "$MODDIR/scripts/api.sh" reapply >>"$MODDIR/.state/boot.log" 2>&1
    fi
    sh "$MODDIR/scripts/api.sh" bootstart >>"$MODDIR/.state/boot.log" 2>&1
) &

exit 0
