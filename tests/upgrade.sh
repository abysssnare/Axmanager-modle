#!/usr/bin/env bash
# =============================================================================
# tests/upgrade.sh — 「不移除模块直接更新」往返一致性回归
# -----------------------------------------------------------------------------
# 对照宿主 install_plugin() 的真实时序：
#   rm -rf "$AXERONDIR/plugins/<id>"   ← 旧模块目录（含 .state）整包删除
#   unzip 新 zip 到同一路径
#   . customize.sh                     ← 不执行 uninstall.sh
#   touch update / plugins_update/<id>/update_install
#   Igniter: stopPlugin → 删 update → startPlugin（service.sh 重放档位）
#
# 验证三条硬承诺：
#   1. 升级过程不回滚、不重写任何系统设置（快照逐字节不变）；
#   2. 回滚日志、档位、用户配置由状态镜像继承，新版本仍能一键精确还原；
#   3. 回滚完成后镜像自动清理，不会让以后的全新安装误判成升级。
# =============================================================================
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/ax-upgrade.XXXXXX")
# Git Bash 的 TMPDIR 可能是 Windows 路径，转成 POSIX 路径才能放进 PATH
command -v cygpath >/dev/null 2>&1 && WORK=$(cygpath -u "$WORK")
BIN="$WORK/bin"
export MOCK_STATE="$WORK/state"
export MOCK_BIN="$BIN"
export AXERONDIR="$WORK/axeron"
export AX_MIRROR_DIR="$WORK/ax_state"
export AXERON=true
export MOCK_SDK=34
export AXNP_SKIP_PREFETCH=1
export MOCK_PING_MS=40
MOCK="$ROOT/tests/mock/mock.sh"

if [ ! -d "$ROOT/dist/scene_mode_ax" ]; then
    echo "✖ 缺少 dist/scene_mode_ax，请先运行 node tools/build.mjs" >&2
    exit 1
fi

mkdir -p "$BIN" "$MOCK_STATE" "$AXERONDIR/plugins" "$AX_MIRROR_DIR"
for c in settings appops pm am cmd media wm device_config getprop setprop dumpsys id svc ping; do
    cat >"$BIN/$c" <<EOF
#!/bin/sh
exec env MOCK_CMD=$c sh "$MOCK" "\$@"
EOF
    chmod +x "$BIN/$c" 2>/dev/null
done
export PATH="$BIN:$PATH"

ID=scene_mode_ax
PROFILE=game
MODPATH="$AXERONDIR/plugins/$ID"
MIRROR="$AX_MIRROR_DIR/$ID"

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "✔ $1"; }
no() { fail=$((fail + 1)); echo "✖ $1 — $2"; }
eq() { [ "$2" = "$3" ] && ok "$1" || no "$1" "期望 [$2] 实际 [$3]"; }

snapshot() {
    ( cd "$MOCK_STATE" && find . -type f ! -name 'svc.log' ! -name '*.t' | LC_ALL=C sort | while IFS= read -r f; do
        printf '== %s\n' "$f"; cat "$f"; echo
    done )
}

seed() {
    rm -rf "$MOCK_STATE"; mkdir -p "$MOCK_STATE"
    cat >"$MOCK_STATE/packages" <<'EOF'
com.example.game
com.example.vpn
EOF
    while IFS= read -r p; do echo 1 >"$MOCK_STATE/pkg.$p"; done <"$MOCK_STATE/packages"
    printf 'low_power\t1\nhttp_proxy\t:0\n' >"$MOCK_STATE/settings.global"
    printf 'false\n' >"$MOCK_STATE/netpolicy"
    printf '10100\n' >"$MOCK_STATE/netpolicy.wl"
    printf 'off\n' >"$MOCK_STATE/dnd"
}

run_customize() {
    cat >"$WORK/installer.sh" <<EOF
#!/bin/sh
MODPATH='$MODPATH'
AXERON=true
API=34
ARCH=arm64
AXERONDIR='$AXERONDIR'
AX_MIRROR_DIR='$AX_MIRROR_DIR'
ui_print() { echo "\$@"; }
abort() { echo "\$@"; exit 1; }
set_perm() { :; }
set_perm_recursive() { :; }
. "\$MODPATH/customize.sh"
EOF
    sh "$WORK/installer.sh"
}

install_fresh() {
    rm -rf "$MODPATH"
    mkdir -p "$MODPATH"
    cp -R "$ROOT/dist/$ID/." "$MODPATH/"
    rm -rf "$MODPATH/.state"
}

echo "── 原地升级回归 ──"

# 0. 更新清单静态校验（updateJson / versionCode / zipUrl / index）
if node "$ROOT/tools/verify-updates.mjs" >"$WORK/verify.out" 2>&1; then
    ok "更新清单与 repo.json 一致"
else
    no "更新清单校验" "$(head -10 "$WORK/verify.out")"
fi

# 1. 全新安装 + 应用档位：模拟用户已用了一段时间的旧版本
seed
rm -rf "$MIRROR"
install_fresh
run_customize >"$WORK/install1.out" 2>&1
[ -f "$MODPATH/.state/update.info" ] && no "全新安装不应产生 update.info" "误判为升级" || ok "全新安装不误判为升级"
[ -f "$MIRROR/meta" ] && no "全新安装不应产生状态镜像" "无日志却写了镜像" || ok "全新安装不产生空镜像"
snapshot >"$WORK/before.txt"
sh "$MODPATH/scripts/api.sh" apply "$PROFILE" >"$WORK/apply.out" 2>&1
grep -q '^::result:ok' "$WORK/apply.out" || no "旧版本 apply" "$(tail -5 "$WORK/apply.out")"
[ -s "$MODPATH/.state/journal.tsv" ] || no "旧版本应产生回滚日志" "日志为空"
[ -f "$MIRROR/meta" ] || no "运行时应写入状态镜像" "镜像缺失"
OLD_JOURNAL=$(cat "$MODPATH/.state/journal.tsv")
OLD_PROFILE=$(cat "$MODPATH/.state/profile")
OLD_VER=$(sed -n 's/^version=//p' "$MODPATH/module.prop" | head -1)
printf 'cooldown=2400\n' >"$MODPATH/.state/guard.conf"
# 用户配置写入不会自动同步镜像，显式触发一次（真实运行时由下一次写入/切档触发）
sh "$MODPATH/scripts/api.sh" apply "$PROFILE" >/dev/null 2>&1
snapshot >"$WORK/applied.txt"

# 2. 模拟宿主 install_plugin：删掉整个旧目录，解压新版本（这里改版本号表示下一版）
rm -rf "$MODPATH"
install_fresh
NEW_VER=$(node -p "JSON.parse(require('fs').readFileSync('repo.json','utf8')).version.replace(/(\d+)$/, (m,n)=>String(Number(n)+1))")
NEW_CODE=$(( $(node -p "JSON.parse(require('fs').readFileSync('repo.json','utf8')).versionCode") + 1 ))
sed -i "s/^version=.*/version=$NEW_VER/" "$MODPATH/module.prop"
sed -i "s/^versionCode=.*/versionCode=$NEW_CODE/" "$MODPATH/module.prop"
rm -rf "$MODPATH/.state"
[ -f "$MIRROR/meta" ] || no "宿主删目录不应清掉状态镜像" "镜像被误删"
run_customize >"$WORK/install2.out" 2>&1

# 3. 断言：不碰系统设置、继承日志/档位/配置
snapshot >"$WORK/after-install.txt"
if diff -u "$WORK/applied.txt" "$WORK/after-install.txt" >"$WORK/diff.txt"; then
    ok "升级过程未写任何系统设置（状态快照逐字节一致）"
else
    no "升级过程未写任何系统设置" "$(head -20 "$WORK/diff.txt")"
fi
eq "回滚日志完整继承" "$OLD_JOURNAL" "$(cat "$MODPATH/.state/journal.tsv" 2>/dev/null)"
eq "档位完整继承" "$OLD_PROFILE" "$(cat "$MODPATH/.state/profile" 2>/dev/null)"
eq "用户配置继承" "cooldown=2400" "$(cat "$MODPATH/.state/guard.conf" 2>/dev/null)"
eq "update.info 记录来源版本" "from=$OLD_VER" "$(sed -n 's/^\(from=.*\)$/\1/p' "$MODPATH/.state/update.info" | head -1)"
grep -q "to=$NEW_VER" "$MODPATH/.state/update.info" && ok "update.info 记录目标版本 $NEW_VER" || no "update.info 记录目标版本" "缺失"
grep -q '原地升级' "$WORK/install2.out" && ok "安装日志提示原地升级" || no "安装日志提示原地升级" "$(tail -8 "$WORK/install2.out")"

# 4. 新版本里点一键回滚：必须能还原到最初状态（这才是继承日志的意义）
sh "$MODPATH/scripts/api.sh" revert >"$WORK/revert.out" 2>&1
grep -q '^::result:ok' "$WORK/revert.out" || no "新版本回滚" "$(tail -6 "$WORK/revert.out")"
snapshot >"$WORK/after-revert.txt"
if diff -u "$WORK/before.txt" "$WORK/after-revert.txt" >"$WORK/diff2.txt"; then
    ok "继承的日志可精确还原到最初状态"
else
    no "继承的日志可精确还原到最初状态" "$(head -20 "$WORK/diff2.txt")"
fi
[ -d "$MIRROR" ] && no "回滚后镜像应自动清理" "残留 $(ls -A "$MIRROR" 2>/dev/null | tr '\n' ' ')" || ok "回滚后镜像自动清理"

# 5. 格式不认识时拒绝回迁（不能拿看不懂的日志去写系统设置）
seed
rm -rf "$MIRROR"
install_fresh
mkdir -p "$MIRROR"
printf 'schema=99\nversion=1.0\nversionCode=1\n' >"$MIRROR/meta"
printf 'garbage\tline\n' >"$MIRROR/journal.tsv"
run_customize >"$WORK/install3.out" 2>&1
[ -s "$MODPATH/.state/journal.tsv" ] && no "schema 不认识应拒绝回迁" "仍写入了日志" || ok "schema 不认识时拒绝回迁"
grep -q '保留镜像' "$WORK/install3.out" && ok "拒绝回迁时保留镜像以便人工补救" || no "拒绝回迁时保留镜像" "缺少提示"

echo ""
if [ "$fail" -gt 0 ]; then
    echo "升级回归失败：$pass 通过 / $fail 失败"
    exit 1
fi
echo "升级回归通过：$pass 项（原地更新不移除模块 · 日志继承 · 可精确还原）"
