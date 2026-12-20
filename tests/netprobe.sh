#!/usr/bin/env bash
# =============================================================================
# tests/netprobe.sh — 共享库纯逻辑单元回归（无需真机 / 无需 mock）
# -----------------------------------------------------------------------------
# 覆盖三类「一旦错了整个网络套件都会误判」的逻辑：
#   1. AOSP RILConstants 权威数值与常量名；
#   2. NR 数值范围校验（UNKNOWN=2147483647 不能当成真值）与假满格三条件；
#      特别验证「Ping 失败」必须被判为假满格 —— 用 "timeout" 之类混合哨兵
#      会让上游既不算高延迟也不算丢包，静默漏判。
#   3. 厂商 × 键矩阵（跳过 / 替换）与 4 级链路判定。
# =============================================================================
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/common/libs/oem_matrix.sh"
# shellcheck disable=SC1091
. "$ROOT/common/libs/net_probe.sh"

pass=0; fail=0
eq() { # 名称 期望 实际
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); echo "✔ $1";
    else fail=$((fail + 1)); echo "✖ $1 — 期望 [$2] 实际 [$3]"; fi
}
ret() { # 名称 期望返回码 命令...
    _n=$1; _want=$2; shift 2
    "$@" >/dev/null 2>&1; _got=$?
    eq "$_n" "$_want" "$_got"
}

# ---------------------------------------------------------------- 1. AOSP 数值
eq "电信权威值 27"        27 "$(axnp_carrier_mode telecom)"
eq "移动权威值 32"        32 "$(axnp_carrier_mode mobile)"
eq "联通权威值 26"        26 "$(axnp_carrier_mode unicom)"
eq "广电权威值 33"        33 "$(axnp_carrier_mode ctn)"
eq "LTE Only 常量名"      NETWORK_MODE_LTE_ONLY "$(axnp_mode_const 11)"
eq "4G 优先常量名"        NETWORK_MODE_LTE_GSM_WCDMA "$(axnp_mode_const 9)"
eq "权威表行数"           6 "$(axnp_mode_table | grep -c .)"
eq "DoT 提供商数量"       6 "$(axnp_dot_table | grep -c .)"
eq "DoT 别名解析"         dot.pub "$(axnp_dot_host tencent)"

# ------------------------------------------------------- 2. NR 数值范围与解析
ret "拒绝 UNKNOWN 值" 1 axnp_in_range 2147483647 -156 -31
ret "接受 RSRP 下界"  0 axnp_in_range -156 -156 -31
ret "接受 SINR 上界"  0 axnp_in_range 40 -23 40
eq "Android14 格式 RSRP" -97 "$(axnp_rsrp 'ssRsrp = -97 ssRsrq = -11 ssSinr = 8')"
eq "AOSP 旧格式 SINR"  13 "$(axnp_sinr 'mSsSinr=13 mSsRsrp=-95')"
eq "CSI 格式 RSRQ"     -11 "$(axnp_rsrq 'csiRsrq = -11')"
eq "UNKNOWN 不被当真值" '' "$(axnp_rsrp 'ssRsrp = 2147483647')"
eq "超范围值被丢弃"     '' "$(axnp_sinr 'ssSinr = 999')"

# ------------------------------------------------------------ 3. 假满格判定
ret "条件1 Ping>200"      0 axnp_fake_5g -80 10 260
ret "条件2 SINR<0"        0 axnp_fake_5g -80 -5 60
ret "条件3 Ping 失败"     0 axnp_fake_5g -80 10 '?'
ret "真弱信号不误判"      1 axnp_fake_5g -100 -5 260
ret "全部正常不误判"      1 axnp_fake_5g -80 15 40
ret "RSRP 缺失不误判"     1 axnp_fake_5g '' 15 40
eq "丢包原因可读"  "RSRP=-80(强) 但 Ping 完全失败（丢包）" "$(axnp_fake_5g -80 10 '?')"

# ------------------------------------------------------------ 4. 4 级链路判定
eq "无网络"        no_network "$(axnp_level none 0 0 '?' '')"
eq "SINR 差→critical" critical "$(axnp_level 5G -55 -80 40 -5)"
eq "Ping 失败→critical" critical "$(axnp_level 4G -55 -80 '?' 10)"
eq "强信号→strong"  strong   "$(axnp_level wifi -55 0 40 15)"
eq "弱信号→weak"    weak     "$(axnp_level wifi -80 0 120 10)"

# ------------------------------------------------------------ 5. OEM 键矩阵
AXOM_BRAND=xiaomi AXOM_SOC=qualcomm AXOM_API=34
eq "小米 nr_sa_mode 替换" "replace:nr_mode" "$(axom_key_state nr_sa_mode)"
eq "小米 PNM 保留"        ok "$(axom_key_state preferred_network_mode)"
eq "小米跳过 pno 键"      skip "$(axom_key_state wifi_pno_frequency_threshold)"
AXOM_BRAND=vivo AXOM_SOC=mediatek
eq "vivo 跳过崩溃键"      skip "$(axom_key_state nr_sa_mode)"
eq "MTK 跳过 ENDC"        skip "$(axom_key_state endc_capability)"
AXOM_BRAND=huawei AXOM_SOC=hisilicon
eq "华为 PNM 不跳过"      ok "$(axom_key_state preferred_network_mode1)"
eq "华为跳过 NR 私有键"   skip "$(axom_key_state vonr_enabled)"
AXOM_BRAND=oppo AXOM_API=28
eq "API<30 跳过 MAC 随机化" skip "$(axom_key_state wifi_enhanced_mac_randomization_enabled)"
unset AXOM_BRAND AXOM_SOC AXOM_API

echo ""
if [ "$fail" -gt 0 ]; then
    echo "共享库回归失败：$pass 通过 / $fail 失败"
    exit 1
fi
echo "共享库回归通过：$pass 项"
exit 0
