#!/system/bin/sh
# 由 tools/build.mjs 自动同步，请勿直接编辑（源文件：common/templates/customize.sh）
# -----------------------------------------------------------------------------
# 安装期校验：AxManager 会在解压并套用默认权限后 source 本脚本。
# 这里只做环境检查与权限修正，不做任何系统设置改动 ——
# 系统改动一律由用户在 WebUI 中显式触发，避免「装上就偷偷改设置」。
# -----------------------------------------------------------------------------

ui_print " "
ui_print "  ┌────────────────────────────────────────┐"
ui_print "  │  $(sed -n 's/^name=//p' "$MODPATH/module.prop" | head -1)"
ui_print "  │  版本 $(sed -n 's/^version=//p' "$MODPATH/module.prop" | head -1)  ·  作者 MJH"
ui_print "  └────────────────────────────────────────┘"
ui_print " "

# --- 环境校验 --------------------------------------------------------------
if [ "$AXERON" != "true" ]; then
    ui_print "⚠ 未检测到 AxManager 环境标记"
    ui_print "  本插件专为 AxManager 非 root 环境设计，"
    ui_print "  在 Magisk / KernelSU 中安装不会报错但功能受限。"
fi

if [ -n "$API" ] && [ "$API" -lt 26 ]; then
    abort "✖ 需要 Android 8.0 (API 26) 及以上，当前 API $API"
fi

if [ -n "$API" ] && [ "$API" -lt 29 ]; then
    ui_print "⚠ 当前 Android API $API 低于 29"
    ui_print "  device_config 运行时开关不可用，部分档位效果会被跳过。"
fi

ui_print "· 架构 $ARCH · API $API"

# --- 权限 ------------------------------------------------------------------
# webroot 由 AxManager 自行设置权限与 SELinux 上下文，切勿在此覆盖。
set_perm_recursive "$MODPATH/scripts" 0 0 0755 0755
[ -f "$MODPATH/action.sh" ] && set_perm "$MODPATH/action.sh" 0 0 0755
[ -f "$MODPATH/service.sh" ] && set_perm "$MODPATH/service.sh" 0 0 0755
[ -f "$MODPATH/uninstall.sh" ] && set_perm "$MODPATH/uninstall.sh" 0 0 0755

mkdir -p "$MODPATH/.state" 2>/dev/null

# --- 升级状态交接 ----------------------------------------------------------
# 宿主更新插件时会先 rm -rf "$AXERONDIR/plugins/<id>"，且不执行 uninstall.sh，
# 旧模块 .state 会被整包删除。旧版本运行时把可继承状态镜像到宿主不会清理的
# $AXERONDIR/ax_state/<id>/；这里回迁，让新版本继续持有写入前的真实原值。
# 关键：升级过程不回滚、不重写任何系统设置，用户当前生效的配置原样保留。
_ax_id=$(sed -n 's/^id=//p' "$MODPATH/module.prop" | head -1 | tr -d '\r')
_ax_new_v=$(sed -n 's/^version=//p' "$MODPATH/module.prop" | head -1 | tr -d '\r')
_ax_new_vc=$(sed -n 's/^versionCode=//p' "$MODPATH/module.prop" | head -1 | tr -d '\r')
_ax_mirror=''
if [ -n "${AX_MIRROR_DIR:-}" ] && [ -n "$_ax_id" ]; then
    _ax_mirror="$AX_MIRROR_DIR/$_ax_id"
elif [ -n "${AXERONDIR:-}" ] && [ -n "$_ax_id" ]; then
    _ax_mirror="$AXERONDIR/ax_state/$_ax_id"
fi

if [ -n "$_ax_mirror" ] && [ -f "$_ax_mirror/meta" ]; then
    _ax_schema=$(sed -n 's/^schema=//p' "$_ax_mirror/meta" | head -1 | tr -d '\r')
    _ax_old_v=$(sed -n 's/^version=//p' "$_ax_mirror/meta" | head -1 | tr -d '\r')
    _ax_old_vc=$(sed -n 's/^versionCode=//p' "$_ax_mirror/meta" | head -1 | tr -d '\r')
    if [ "$_ax_schema" != "1" ]; then
        ui_print "⚠ 旧状态格式不认识（schema=${_ax_schema:-空}），已保留镜像不回迁"
        ui_print "  请先手动回滚旧版本设置，再重新安装"
    else
        _ax_n=0
        if [ -s "$_ax_mirror/journal.tsv" ]; then
            cp "$_ax_mirror/journal.tsv" "$MODPATH/.state/journal.tsv" 2>/dev/null
            chmod 0644 "$MODPATH/.state/journal.tsv" 2>/dev/null
            _ax_n=$(grep -c . "$MODPATH/.state/journal.tsv" 2>/dev/null)
        fi
        [ -s "$_ax_mirror/profile" ] && cp "$_ax_mirror/profile" "$MODPATH/.state/profile" 2>/dev/null
        [ -s "$_ax_mirror/guard.conf" ] && cp "$_ax_mirror/guard.conf" "$MODPATH/.state/guard.conf" 2>/dev/null
        # 重复安装时保留第一次升级记录，避免把来源版本覆盖成同一版本
        if [ ! -f "$MODPATH/.state/update.info" ]; then
            printf 'from=%s\nto=%s\noldVersionCode=%s\nnewVersionCode=%s\ninherited=%s\n' \
                "${_ax_old_v:-未知}" "$_ax_new_v" "${_ax_old_vc:-0}" "$_ax_new_vc" "${_ax_n:-0}" \
                >"$MODPATH/.state/update.info" 2>/dev/null
        fi
        ui_print "✔ 原地升级：${_ax_old_v:-旧版} → $_ax_new_v（无需移除模块）"
        ui_print "  已继承 ${_ax_n:-0} 条回滚记录与档位，系统设置保持原样"
        if [ -n "$_ax_old_vc" ] && [ -n "$_ax_new_vc" ] &&
           [ "$_ax_new_vc" -lt "$_ax_old_vc" ] 2>/dev/null; then
            ui_print "⚠ 检测到降级安装，请确认新版本与回滚日志格式兼容"
        fi
        ui_print "  一键回滚仍可还原到最初状态；瞬时状态（守护 PID 等）由开机脚本重建"
    fi
else
    ui_print "· 首次安装（未发现上一版本的状态镜像）"
fi

ui_print " "
ui_print "✔ 安装完成"
ui_print " "
ui_print "  下一步：在 AxManager 插件列表中打开本插件的"
ui_print "  「WebUI」面板，选择档位后点击应用。"
ui_print " "
ui_print "  所有改动均写入修改日志，可在面板内一键回滚。"
ui_print " "
