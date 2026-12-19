# 兼容性与故障恢复

本文件只写**能确定的事**与**怎么自己验证**，不替各家 ROM 打包票。
所有结论以 `shell (uid 2000)`、无 root 为前提。

---

## 1. 能力矩阵（请按机填写）

插件只使用 `settings / cmd / pm / am / appops / device_config / dumpsys` 这些
ADB shell 可用的入口。它们在不同 Android 版本与 OEM ROM 上的表现差异很大，
下表是**待实测模板**：跑一遍 `apply` 再跑 `revert`，把结果填进去，比看文档可靠。

| 能力 | 命令 | A11 | A12 | A13 | A14 | A15+ | 备注 |
|------|------|-----|-----|-----|-----|------|------|
| 固定高性能模式 | `cmd power set-fixed-performance-mode-enabled` | ? | ? | ? | ? | ? | 需 API 30+，部分 ROM 直接拒绝 |
| 温控节流覆盖 | `cmd thermalservice override-status` | ? | ? | ? | ? | ? | 厂商 thermalservice 可能忽略 |
| 待机分组 | `am set-standby-bucket` | ? | ? | ? | ? | ? | 返回 0 不代表生效，需回读 |
| 应用待机（轻量） | `pm suspend` | ? | ? | ? | ? | ? | 比 `disable-user` 温和，保留数据 |
| 组件停用 | `pm disable-user --user N <comp>` | ? | ? | ? | ? | ? | 系统组件可能被保护 |
| AppOps 写入 | `appops set <pkg> <op> <mode>` | ? | ? | ? | ? | ? | A15+ 与运行时权限耦合，可能被归一化 |
| 通知权限 | `appops set <pkg> POST_NOTIFICATION` | — | — | ? | ? | ? | API 33+ |
| 免打扰 | `cmd notification set_dnd` | ? | ? | ? | ? | ? | 部分 ROM 只允许系统应用 |
| 音量 | `media volume --stream N --set V` | ? | ? | ? | ? | ? | 回读用 `--get` |

判定方法：插件的每个写操作都会「写入 → 回读」，回读不符会输出 `⚠` 并计入
`AX_FAILED`；最终结果是 `ok / partial / fail` 三态之一，不会把失败报成成功。

### 贡献一台机器的结果

在「能力探针」(`capability_probe_ax`) 里点 **开始探测** → **导出报告**，把输出的
整段 Markdown 贴到 issue，或直接填进上表对应版本列。报告首行是机型 / Android /
运行模式 / ROM，下面逐项给出四态：

- `ok` 可用：写入并回读一致
- `noecho` 无回显：命令成功但值不变（插件会静默失效）
- `denied` 被拒：非 0 退出或明确拒绝
- `missing` 不支持：命令不存在或版本不够

探针会把所有探测值当场还原，不会改变设备状态；回归用例 `capability_probe_ax/probe`
用快照逐字节比对守住这一点。

---

## 2. 回滚不完整时怎么手动恢复

日志在插件的模块目录：`$AXERONDIR/plugins/<id>/.state/journal.tsv`
（root 模式 `$AXERONDIR` = `/data/adb/axeron`；shell 模式为
`/data/user_de/0/com.android.shell/axeron`。脚本里一律用 `$AXERONDIR` 与 `$0` 反推，不硬编码。）
每行是 `类型<TAB>参数1<TAB>参数2<TAB>原值`，原值 `__ax_null__` 表示「原本不存在，应删除」。

```sh
# 查看还剩什么没还原
cat .state/journal.tsv

# 设置项
settings put  <global|system|secure> <key> <原值>
settings delete <global|system|secure> <key>        # 原值为 __ax_null__ 时

# AppOps
appops set <包名> <操作名> <原 mode>                 # 原 mode 通常是 default/allow/ignore

# 固定高性能模式 / 温控
cmd power set-fixed-performance-mode-enabled false
cmd thermalservice reset

# 待机分组 / 唤醒锁
am set-standby-bucket <包名> active
appops set <包名> WAKE_LOCK allow

# 音量 / 密度 / 免打扰
media volume --stream <n> --set <原值>
wm density reset
cmd notification set_dnd off

# 组件 / 应用
pm default-state --user 0 <组件>
pm enable --user 0 <包名>
```

---

## 3. 不建议同时启用的组合

同一把 settings 键被多个插件写时，后写的会覆盖先写的，回滚也会互相踩。
构建产物 `dist/ownership.json` 是完整的「键 → 插件」映射，`dist/index.json`
里每个插件也带 `affects` 列表。已知冲突最密集的几组：

| 键 | 写入方 | 建议 |
|----|--------|------|
| `global/cached_apps_freezer` | cpu_tuner / battery_guardian / game_gpu_tune / memory_cleaner / swap_tuner | 只启用一个 |
| `global/adaptive_battery_management_enabled` | 同上 5 个 | 只启用一个 |
| `global/low_power` | battery_guardian / charge_thermal / cpu_tuner | 只启用一个 |
| `system/peak_refresh_rate`、`min_refresh_rate` | gpu_tune / game_toolbox / game_gpu_tune | 只启用一个 |
| `system/screen_brightness`、`screen_brightness_mode` | display_color / reading_mode / game_toolbox / quick_settings | 按场景临时切换 |
| `system/master_balance` | audio_balance / bluetooth_audio | 只启用一个 |
| `secure/night_display_*` | display_color / reading_mode | 只启用一个 |
| `global/private_dns_*` | ad_block / network_optimize | 只启用一个 |

完整 26 组见 `tools/ownership-baseline.json`。新增冲突会让构建失败，
这是有意的：与其在用户手机上互相覆盖，不如在 CI 里拦住。

---

## 4. 已知限制

- **多用户**：默认作用于 `am get-current-user` 返回的用户；工作资料中的副本不会自动处理。
  需要指定时导出 `AX_USER=<uid>` 再执行（WebUI 暂未暴露该入口）。
- **开机自恢复**：`reapply` 是「重放上次档位」，不是「还原重启前的状态」。
  重启后系统本身已重置大部分设置，写回过期旧值反而有害。
- **无真机验证**：本仓库的回归测试用文件状态替身覆盖逻辑正确性，
  不能替代具体 ROM 上的行为验证。遇到「命令返回 0 但没生效」，以回读结果为准。
- **系统应用保护**：关键组件（SystemUI / 设置 / 电话 / 输入法等）有硬编码保护名单，
  冻结类插件不会动它们；这是防变砖的底线，不提供关闭开关。