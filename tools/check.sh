#!/usr/bin/env bash
# =============================================================================
# check.sh — 构建产物静态校验
#   1. POSIX shell 语法检查（所有 dist 下的 .sh）
#   2. 换行符检查（AxManager 要求 module.prop 为 UNIX LF）
#   3. 必要文件检查（module.prop / webroot/index.html / scripts/api.sh）
#   4. module.prop 的 id 必须与目录名一致
# 用法：bash tools/check.sh
# =============================================================================
set -u
cd "$(dirname "$0")/.." || exit 1

fail=0
checked=0
DEV_URL=$(node -p "JSON.parse(require('fs').readFileSync('repo.json','utf8')).developer.url")
REPO_URL=$(node -p "const c=JSON.parse(require('fs').readFileSync('repo.json','utf8'));'https://github.com/'+c.owner+'/'+c.repo")

for d in dist/*/; do
    id=$(basename "$d")
    checked=$((checked + 1))

    # 1. 语法检查
    for f in "$d"scripts/*.sh "$d"action.sh "$d"service.sh "$d"uninstall.sh "$d"customize.sh; do
        [ -f "$f" ] || continue
        if ! out=$(sh -n "$f" 2>&1); then
            echo "✖ [$id] 语法错误 $f"
            echo "  $out"
            fail=$((fail + 1))
        fi
    done

    # 2. 换行符：module.prop 不允许出现 CR
    if [ -f "$d/module.prop" ] && grep -q $'\r' "$d"/module.prop 2>/dev/null; then
        echo "✖ [$id] module.prop 含 CRLF 换行"
        fail=$((fail + 1))
    fi

    # 3. 必要文件
    for need in module.prop webroot/index.html webroot/ax-ui.js webroot/ax-args.js webroot/assets/kuaishou-qr.png scripts/api.sh scripts/axcore.sh scripts/dispatch.sh; do
        if [ ! -f "$d$need" ]; then
            echo "✖ [$id] 缺少 $need"
            fail=$((fail + 1))
        fi
    done

    # 4. id 与目录名一致 + 版本单一数据源
    if [ -f "$d/module.prop" ]; then
        pid=$(sed -n 's/^id=//p' "$d"/module.prop | head -1 | tr -d '\r')
        if [ "$pid" != "$id" ]; then
            echo "✖ [$id] module.prop 中的 id 为 $pid"
            fail=$((fail + 1))
        fi
        if ! grep -q '^axeronPlugin=' "$d"/module.prop; then
            echo "✖ [$id] module.prop 缺少 axeronPlugin"
            fail=$((fail + 1))
        fi
        pver=$(sed -n 's/^version=//p' "$d"/module.prop | head -1 | tr -d '\r')
        rver=$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' repo.json | head -1)
        if [ "$pver" != "$rver" ]; then
            echo "✖ [$id] module.prop 版本 $pver 与 repo.json 的 $rver 不一致"
            fail=$((fail + 1))
        fi
    fi

    # 5b. plugin.json 声明的共享库 / 守护模板必须出现在构建产物里
    if [ -f "plugins/$id/plugin.json" ]; then
        _libs=$(node -e "const c=require('./plugins/$id/plugin.json');console.log((c.libs||[]).join(' '))" 2>/dev/null)
        for _l in $_libs; do
            [ -f "$d/scripts/$_l" ] || {
                echo "✖ [$id] 缺少声明的共享库 scripts/$_l"
                fail=$((fail + 1))
            }
        done
        if node -e "process.exit(require('./plugins/$id/plugin.json').bootService===true?0:1)" 2>/dev/null; then
            grep -q 'bootstart' "$d/service.sh" 2>/dev/null || {
                echo "✖ [$id] bootService=true 但未生成守护型 service.sh"
                fail=$((fail + 1))
            }
        fi
    fi

    # 5. index.html：脚本标签必须成套，内联配置不得含裸 </script；
    #    同时确认统一 About 页所需开发者 GitHub / 仓库地址 / 社区链接已注入。
    if [ -f "$d/webroot/index.html" ]; then
        grep -q 'https://qm.qq.com/q/BXKm6dNDYk' "$d/webroot/index.html" || {
            echo "✖ [$id] WebUI 缺少 QQ 群链接"
            fail=$((fail + 1))
        }
        grep -q '5202863139' "$d/webroot/index.html" || {
            echo "✖ [$id] WebUI 缺少快手号"
            fail=$((fail + 1))
        }
        grep -qF "$DEV_URL" "$d/webroot/index.html" || {
            echo "✖ [$id] WebUI 缺少开发者 GitHub 链接 $DEV_URL"
            fail=$((fail + 1))
        }
        grep -qF "$REPO_URL" "$d/webroot/index.html" || {
            echo "✖ [$id] WebUI 缺少仓库地址 $REPO_URL"
            fail=$((fail + 1))
        }
        grep -q 'axAbout' "$d/webroot/ax-ui.js" || {
            echo "✖ [$id] WebUI 缺少统一 About 页"
            fail=$((fail + 1))
        }
        grep -q '开发者与仓库' "$d/webroot/ax-ui.js" || {
            echo "✖ [$id] WebUI 的 About 页缺少开发者与仓库区块"
            fail=$((fail + 1))
        }
        _open=$(grep -o '<script' "$d/webroot/index.html" | wc -l | tr -d ' ')
        _close=$(grep -o '</script>' "$d/webroot/index.html" | wc -l | tr -d ' ')
        if [ "$_open" != "$_close" ]; then
            echo "✖ [$id] index.html 脚本标签不配对（开 $_open / 闭 $_close），配置里的 </script> 可能提前闭合了脚本"
            fail=$((fail + 1))
        fi
    fi
done

# 6. dist/index.json 与目录数一致
if [ -f dist/index.json ]; then
    n_idx=$(grep -c '"id"' dist/index.json)
    n_dir=$(find dist -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')
    if [ "$n_idx" != "$n_dir" ]; then
        echo "✖ dist/index.json 记录 $n_idx 个插件，实际目录 $n_dir 个"
        fail=$((fail + 1))
    fi
fi

# 7. 原地更新清单：updateJson / versionCode / zipUrl / index 一致性
if [ -f tools/verify-updates.mjs ]; then
    node tools/verify-updates.mjs || fail=$((fail + 1))
fi

# 8. ownership baseline 不得包含已不存在的冲突（防止豁免清单腐烂）
if [ -f tools/ownership-baseline.json ] && [ -f dist/ownership.json ]; then
    stale=$(python3 - <<'PY' 2>/dev/null
import json
cur=set(json.load(open('dist/ownership.json'))['conflicts'])
base=set(json.load(open('tools/ownership-baseline.json'))['conflicts'])
for x in sorted(base-cur): print(x)
PY
)
    [ -n "$stale" ] && echo "· 以下豁免已过期，可从 tools/ownership-baseline.json 删除：$(echo "$stale" | tr '\n' ';')"
fi

# 5. zip 完整性
if command -v unzip >/dev/null 2>&1; then
    for z in releases/*.zip; do
        [ -f "$z" ] || continue
        if ! unzip -t "$z" >/dev/null 2>&1; then
            echo "✖ zip 损坏：$z"
            fail=$((fail + 1))
        fi
    done
else
    echo "· 未找到 unzip，跳过压缩包完整性检查"
fi

echo ""
if [ "$fail" -gt 0 ]; then
    echo "校验失败：发现 $fail 个问题（共检查 $checked 个模块）"
    exit 1
fi
echo "校验通过：$checked 个模块全部符合规范"
