#!/usr/bin/env bash
# =============================================================================
# tests/updateprobe.sh — 更新下载测速与国内/国外标签回归
# -----------------------------------------------------------------------------
# 验证：
#   1. 国内/国外标签按主机正确归类（含 github.com 302 后的 CDN 主机）
#   2. 代理已设置但境外锚点仍慢时，如实判定「节点未生效于下载」
#   3. HTTP 真实测速解析 curl/wget 输出；无工具时返回 ? 而非伪造 ping 速度
#   4. update_speed_ax 的 sources / bench / status 契约完整
# =============================================================================
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/ax-up.XXXXXX")
command -v cygpath >/dev/null 2>&1 && WORK=$(cygpath -u "$WORK")
BIN="$WORK/bin"
mkdir -p "$BIN" "$WORK/mod"
export TMPDIR="$WORK"

# 排除测试机自身代理环境变量干扰
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY AXUP_PROXY AXUP_DNS1 AXUP_DOT
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "✔ $1"; }
no() { fail=$((fail + 1)); echo "✖ $1 — $2"; }
eq() { [ "$2" = "$3" ] && ok "$1" || no "$1" "期望 [$2] 实际 [$3]"; }

# ---------------------------------------------------------------- 命令替身
cat >"$BIN/fake_ping" <<'EOF'
#!/bin/sh
for last in "$@"; do :; done
case "$last" in
223.5.5.5) echo "64 bytes from 223.5.5.5: icmp_seq=1 ttl=54 time=12.3 ms" ;;
1.1.1.1)   echo "64 bytes from 1.1.1.1: icmp_seq=1 ttl=54 time=238.7 ms" ;;
*)         echo "64 bytes from $last: icmp_seq=1 ttl=54 time=45 ms" ;;
esac
EOF
cat >"$BIN/fake_curl" <<'EOF'
#!/bin/sh
# 模拟 curl -w 输出：size \t time \t code \t effective_url
printf '40960\t2.00\t200\thttps://objects.githubusercontent.com/github-release/download\n'
EOF
cat >"$BIN/fake_settings" <<'EOF'
#!/bin/sh
echo ":0"
EOF
cat >"$BIN/fake_getprop" <<'EOF'
#!/bin/sh
echo "223.5.5.5"
EOF
chmod +x "$BIN"/*

printf 'id=update_speed_ax\nname=更新下载测速\nversion=2.8.0\nversionCode=31\n' >"$WORK/mod/module.prop"
export MODDIR="$WORK/mod"
export AXUP_PING="$BIN/fake_ping"
export AXUP_CURL="$BIN/fake_curl"
export AXUP_WGET="$BIN/no-such-wget"
export AXUP_SETTINGS="$BIN/fake_settings" 2>/dev/null

# ---------------------------------------------------------------- 1. 标签
. "$ROOT/common/libs/update_probe.sh"
eq "github.com 直连 → 国外" "国外" "$(axup_region_of 'https://github.com/a/b/releases/download/v2.8.0/x.zip')"
eq "302 CDN 主机 → 国外" "国外" "$(axup_region_of 'https://objects.githubusercontent.com/x')"
eq "release-assets CDN → 国外" "国外" "$(axup_region_of 'https://release-assets.githubusercontent.com/x')"
eq "ghproxy 镜像 → 国内" "国内" "$(axup_region_of 'https://ghfast.top/https://github.com/a/b')"
eq "未知主机 → 未标记" "未标记" "$(axup_region_of 'https://example.com/x')"

# ---------------------------------------------------------------- 2. 出口判定
export AXUP_PROXY='127.0.0.1:7890'
export AXUP_DNS1='223.5.5.5'
export AXUP_DOT='dns.alidns.com'
_route=$(axup_route_classify)
eq "有代理但境外锚点仍慢 → 代理未生效" "国内·代理未生效" "$_route"
eq "对应节点判定" "节点未生效于下载" "$(axup_verdict)"

export AXUP_PROXY=''
eq "无代理 → 国内直连" "国内直连" "$(axup_route_classify)"
eq "无代理判定" "未检测到节点" "$(axup_verdict)"

# ---------------------------------------------------------------- 3. HTTP 测速
_res=$(axup_http_probe 'https://github.com/a/b/releases/download/v2.8.0/update_speed_ax.zip')
eq "curl 实测速率" "20" "$(printf '%s' "$_res" | cut -d'|' -f1)"
eq "curl 捕获 302 后 CDN" "objects.githubusercontent.com" "$(printf '%s' "$_res" | cut -d'|' -f5)"

export AXUP_CURL="$BIN/no-such-curl"
eq "无 HTTP 工具如实报未知" "?|?|?|no-tool|?" "$(axup_http_probe 'https://github.com/a/b')"

# ---------------------------------------------------------------- 4. 插件契约
API="$ROOT/dist/update_speed_ax/scripts/api.sh"
[ -f "$API" ] || { no "构建产物存在" "缺少 $API"; }
if [ -f "$API" ]; then
    # 用构建产物自带的 update_sources.sh，注入 mock 命令
    out=$(AXUP_PING="$BIN/fake_ping" AXUP_CURL="$BIN/fake_curl" AXUP_PROXY='127.0.0.1:7890' \
        sh "$API" sources 2>&1)
    printf '%s' "$out" | grep -q '^GitHub 直连|.*|国外|intl|' && ok "下载源列表带国外小标签" \
        || no "下载源列表带国外小标签" "$(printf '%s' "$out" | tail -5)"
    printf '%s' "$out" | grep -q '^::result:ok' && ok "sources 返回 ok" || no "sources 返回 ok" "$out"

    out=$(AXUP_PING="$BIN/fake_ping" AXUP_CURL="$BIN/fake_curl" AXUP_PROXY='127.0.0.1:7890' \
        sh "$API" bench 2>&1)
    printf '%s' "$out" | grep -q 'HTTP 实测 20 KB/s' && ok "bench 输出真实 HTTP 速率" \
        || no "bench 输出真实 HTTP 速率" "$(printf '%s' "$out" | tail -8)"
    printf '%s' "$out" | grep -q '最终 CDN：objects.githubusercontent.com（国外 标签）' \
        && ok "bench 识别最终 CDN 与国外标签" || no "bench 识别最终 CDN 与国外标签" "$out"
    printf '%s' "$out" | grep -q '节点未生效于下载' && ok "bench 给出节点未生效判定" \
        || no "bench 给出节点未生效判定" "$out"

    out=$(sh "$API" status 2>&1)
    for k in route proxy dns speed cdn verdict; do
        printf '%s' "$out" | grep -q "\"$k\":" && ok "status 包含 $k" || no "status 包含 $k" "$out"
    done
fi

echo ""
if [ "$fail" -gt 0 ]; then
    echo "更新测速回归失败：$pass 通过 / $fail 失败"
    exit 1
fi
echo "更新测速回归通过：$pass 项"
