# 对比分析：Axmanager-modle vs Network_Enhance

> 对照对象：`ScarletHanami/Network_Enhance`（v1.1.6，单体网络增强模块）
> 本仓库：`abysssnare/Axmanager-modle`（本次 PR 前 v2.2.0 / 40 插件）
> 结论先行：**对方在「蜂窝网络纵深」上明显领先，我方在「工程化与可逆性」上领先。**
> 本次 PR 把前者补齐，并用后者的方法论重做一遍，因此补齐后的能力不是移植，而是升级。

---

## 一、PR 前我方的短板（逐条对照）

| # | 短板 | 对方已有的做法 | 我方 PR 前状况 |
|---|------|----------------|----------------|
| 1 | 没有蜂窝信号采集 | `se_get_nr_rsrp / se_get_nr_sinr / se_get_nr_rsrq`，从 `dumpsys telephony.registry` 解析并做区间校验 | 网络类 4 个插件全部只碰 WiFi / DNS / 代理，不读蜂窝信号 |
| 2 | 没有「5G 假满格」自动降级 | `handle_fake_5g` + 120s 调度器，RSRP/SINR/Ping 三选一判定，降 `mode=9` | 无守护进程，无任何自动降级 |
| 3 | 没有防振荡与死锁回退 | 30 分钟冷却 + 连续 3 次正常才恢复 + 连续 2 次无网自动回 5G | 无 |
| 4 | 没有运营商制式权威表 | `AOSP RILConstants.java` 修正电信 27 / 移动 32 / 联通 26 / 广电 33，双卡 `_mode1` 同步、备份值恢复 | 无运营商相关插件 |
| 5 | 没有厂商兼容矩阵 | 6 厂商 × 5G NR 键 / WiFi 私有键 / PNM 支持 / 键名替换 / 写入验证 | 只有统一的 `settings` 封装，不做厂商差异判定 |
| 6 | 没有四级调度与场景模式 | `strong/normal/weak/critical`（含 SINR 维度）、视频/游戏/社交/下载/代理稳定 5+ 场景、DNS 预热 | 有 `game_toolbox_ax` 等静态档位，但无按信号等级动态调参 |
| 7 | DoT 键名与优选能力弱 | 6 家 DoT 测速优选（但其 `dns.sh` 写的是 **`private_dns_spec`**）、853 自检 | `network_optimize_ax` / `ad_block_ax` 只做静态 DoT 开关 |
| 8 | 没有代理稳定模式与白名单 | `apply_vpn_mode` + `add/remove_vpn_whitelist`（按包名取 UID 操作 Data Saver 白名单） | `proxy_switch_ax` 只有 `http_proxy` 与排除列表 |
| 9 | 没有链路诊断与可粘贴报告 | `diag_dump.sh`、`network_info.sh`、32 项菜单 | 无 |
| 10 | 插件体系不支持常驻守护 | 单体模块自带 `service.sh` + PID 文件 | `service.sh` 模板只做开机重放档位，没有守护型生命周期 |

**一句话**：对方是一个「功能很满的单体模块」，我方是一个「工程化很好但网络维度偏薄」的插件合集。
功能广度上差距是真实存在的，不掩饰。

---

## 二、对方的结构性弱点（正是我方可以反超的地方）

| 弱点 | 证据 | 后果 |
|------|------|------|
| 无统一回滚日志 | 全仓库没有 `journal`；仅 `dns.sh` 在写入失败时即时回退、`carrier.sh` 用手工 `backup_mode` 恢复 | 场景模式、Data Saver、白名单等改动卸载/退出后可能残留；「恢复默认」是硬编码 reset 而非还原用户原值 |
| 白名单不可回滚 | `add_vpn_whitelist / remove_vpn_whitelist` 直接 `cmd netpolicy add/remove`，不记录 UID 原状态 | 代理软件被永久放行（或被永久限制），用户无从得知改动前状态 |
| DoT 键名错误 | `scripts/dns.sh` 写 `settings global private_dns_spec`，AOSP 实际读取的是 `private_dns_specifier` | 界面显示「已启用」但指定主机不生效；其写入后回读校验读的也是错误键，因此校验通过也不代表生效 |
| CI 只打包不验证 | `.github/workflows/build.yml` 仅 `rsync` 到 staging 并上传 artifact | 无语法校验、无回滚往返测试、无归属冲突门禁；脚本回归靠人工 |
| 单体耦合 | 8 个脚本各自 `_se_find_common` 做 6 级路径 fallback，`config.sh` 14 类参数集中在一个文件 | 新增一个能力要改全套脚本；无法按插件启停，也无法隔离写入冲突 |
| 写入失败语义不统一 | `se_put_verify` 有回读，但 `cmd netpolicy`、`cmd notification` 等裸调用散落各处 | 部分失败被当成成功，界面无三态反馈 |

> 注：对方在能力边界上是诚实的（明确列出 `persist.*` 不生效、CA 无法完全禁用、LTE Only 语音副作用等），
> 这点值得尊重；本 PR 保留了同样的诚实度，并把它做成可实测的四态探针。

---

## 三、本 PR 的补齐映射（对方每一项能力都有落点）

| 对方能力 | 本 PR 落点 |
|----------|------------|
| 5G 假满格降级 / 冷却 / 无网回退 / 四级调度 | `cellular_guard_ax`（守护型插件）+ `common/libs/net_probe.sh` |
| AOSP 运营商数值表 / 双卡 / LTE Only | `carrier_mode_ax` |
| 6 厂商 × 键矩阵 / PNM 写入验证 | `oem_compat_ax` + `common/libs/oem_matrix.sh` |
| 5 场景模式 / DNS 预热 / 游戏锁 LTE | `scene_mode_ax` |
| 6 家 DoT 优选 / 853 自检 | `smart_dns_ax`（改用正确的 `private_dns_specifier`） |
| 链路诊断 / 导出报告 | `network_diag_ax` |
| 代理稳定模式 + 白名单工具 | `vpn_stable_ax` |
| `config.sh` 14 类参数 | 拆进 7 个 `plugin.json` 的声明式 WebUI + 共享库常量，档位可热更新 |
| 32 项菜单 | 每个插件的 WebUI 动作网格 + `ax_custom` 动词 |

---

## 四、补齐后为什么比它强

1. **所有写入可精确回滚**：`settings`、Data Saver 开关、白名单 UID、PNM 双卡键全部走
   `ax_set_global / ax_netpolicy / ax_netpolicy_wl`，记真实原值并写入后回读；
   一键回滚按日志逆序还原。对方只有局部的手工备份与硬编码 reset。
2. **白名单是逐 UID 可回滚的**：`ax_netpolicy_wl` 记录改动前「在表 / 不在表」，
   回滚精确还原到加白之前，不留下永久放行后门。
3. **修正了对方的 DoT 键名错误**：只用 `private_dns_specifier`，并在 6 家全部不可达时
   退回 `opportunistic`，不硬写一个连不上的主机。
4. **跨插件互斥而非单体耦合**：场景档 / 代理档共用让位标志，
   `cellular_guard_ax` 在档位激活时完全不碰 PNM；卸载或回滚后标志自愈。
   构建期 `dist/ownership.json` + `tools/ownership-baseline.json` 让新增共享键冲突直接失败。
5. **守护生命周期体系化**：`bootService` 守护型 `service.sh` 模板、单实例 PID 锁、
   开机幂等拉起、`ax_before_revert` 先停守护再回滚，避免刚还原的键被下一轮写回。
6. **三态结果与能力探针**：写入被静默拒绝时如实报 `partial`，不假装成功；
   `capability_probe_ax` 把「点了没反应」变成可用/无回显/被拒/不支持四态结论。
7. **CI 真验证**：47 个模块的 POSIX 语法 / LF 换行 / 版本单一数据源 / zip 可解压校验，
   34 个「apply → revert → 状态快照逐字节比对」用例、27 项核心库断言、
   37 项共享库断言，全部离线可复现（mock 替身 + 注入信号快照），CI 必经。
8. **按插件启停**：7 个新能力互相独立，用户可以只装 `cellular_guard_ax`，
   不必接受一个改了 14 类参数的大模块；每个插件 2 个源文件，公共逻辑只在共享层一份。

---

## 五、仍然成立的边界（不吹）

- 免 Root = `shell (uid 2000)`，做不到 `persist.*` 属性写入、`service call phone`、
  完全禁用 CA、各品牌私有 `cmd` 子命令、CPU/GPU 频率、hosts 修改等，这一点双方一致。
- LTE Only 的语音副作用、Data Saver 的全局影响、华为/荣耀/三星 PNM 写入可能受限，
  均已在插件界面明确告知，并在 OEM 矩阵里按厂商跳过或替换键名。
- `preferred_network_mode*` 等键被多个插件共用，虽由让位标志保证同一时刻只有一个写入者，
  仍建议用户避免同时启用功能重叠的插件；已知冲突全部登记在基线里。
- `service.sh` 的开机行为是「重放档位」，不是「还原重启前状态」——重启后系统本身已重置大部分设置。
