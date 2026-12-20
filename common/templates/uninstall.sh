#!/system/bin/sh
# 由 tools/build.mjs 自动同步，请勿直接编辑（源文件：common/templates/uninstall.sh）
# AxManager 移除插件时执行：依据修改日志回滚所有改动，不留残留。
MODDIR=${0%/*}
sh "$MODDIR/scripts/api.sh" revert 2>/dev/null
rm -rf "$MODDIR/.state" 2>/dev/null
# 移除（非更新）必须清掉状态镜像，否则以后重新安装会误判成「原地升级」
_ax_id=$(sed -n 's/^id=//p' "$MODDIR/module.prop" | head -1 | tr -d '\r')
if [ -n "${AX_MIRROR_DIR:-}" ] && [ -n "$_ax_id" ]; then
    rm -rf "$AX_MIRROR_DIR/$_ax_id" 2>/dev/null
elif [ -n "${AXERONDIR:-}" ] && [ -n "$_ax_id" ]; then
    rm -rf "$AXERONDIR/ax_state/$_ax_id" 2>/dev/null
fi
exit 0
