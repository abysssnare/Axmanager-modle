/* Generated from plugins/*/plugin.json — do not edit by hand. */
window.AX_DATA = {
  "version": "v2.8.0",
  "count": 54,
  "categories": [
    {
      "name": "系统调优",
      "en": "System Tuning",
      "intro": "调度、温控、内存与续航，用官方 shell 级接口替代无效的伪属性写入。",
      "count": 9
    },
    {
      "name": "网络优化",
      "en": "Network",
      "intro": "蜂窝信号、制式、运营商、场景、诊断与代理稳定的完整链路。",
      "count": 12
    },
    {
      "name": "显示与音频",
      "en": "Display & Audio",
      "intro": "刷新率、色温、灰度、音量与声道，一切改动均可回读。",
      "count": 4
    },
    {
      "name": "应用管理",
      "en": "Applications",
      "intro": "导出、备份、冻结与通知管控，关键系统组件受保护名单约束。",
      "count": 9
    },
    {
      "name": "系统工具",
      "en": "System Tools",
      "intro": "截图、日志、仪表盘、OTA 开关与游戏环境准备。",
      "count": 7
    },
    {
      "name": "扩展插件",
      "en": "Extensions",
      "intro": "待机分组、广告拦截、AOT 编译与界面微调的组合玩法。",
      "count": 4
    },
    {
      "name": "新增玩法",
      "en": "New Playground",
      "intro": "appops 单项授权、简易自动化、只读信息与流量统计。",
      "count": 9
    }
  ],
  "plugins": [
    {
      "id": "ad_block_ax",
      "name": "广告与追踪拦截",
      "category": "扩展插件",
      "summary": "过滤型私有 DNS 拦截 + 停用广告追踪组件（hosts 需 root，已说明）",
      "subtitle": "私有 DNS 拦截 · 组件停用 · 可自定义",
      "chips": [
        "DoT 拦截",
        "组件停用",
        "自定义 DNS",
        "可逆"
      ],
      "accent": "#f472b6",
      "version": "2.8.0"
    },
    {
      "id": "adb_toolbox_ax",
      "name": "ADB 常用工具箱",
      "category": "系统工具",
      "summary": "截图、录屏、DPI/分辨率、网络开关、重启 SystemUI 与设备信息",
      "subtitle": "截图 · 录屏 · DPI · 网络开关 · 设备信息",
      "chips": [
        "screencap",
        "screenrecord",
        "wm",
        "svc"
      ],
      "accent": "#4ade80",
      "version": "2.8.0"
    },
    {
      "id": "apk_manager_ax",
      "name": "APK 提取与权限审计",
      "category": "应用管理",
      "summary": "导出已安装 APK、审计危险权限、查看应用清单（系统应用卸载需 root）",
      "subtitle": "导出 APK · 权限审计 · 应用清单",
      "chips": [
        "pm path",
        "权限审计",
        "批量导出",
        "只读安全"
      ],
      "accent": "#22d3ee",
      "version": "2.8.0"
    },
    {
      "id": "app_backup_ax",
      "name": "应用备份与恢复",
      "category": "应用管理",
      "summary": "备份 APK 与公共存储数据，恢复时重新安装并还原（私有数据需 root）",
      "subtitle": "APK + 公共数据备份 · 一键恢复",
      "chips": [
        "pm path",
        "tar 打包",
        "单应用/全量",
        "可恢复"
      ],
      "accent": "#60a5fa",
      "version": "2.8.0"
    },
    {
      "id": "app_freeze_ax",
      "name": "预装冗余冻结",
      "category": "应用管理",
      "summary": "扫描并冻结厂商/运营商预装与广告上报组件，关键系统组件受保护",
      "subtitle": "可扫描 · 可冻结 · 可恢复 · 关键组件受保护",
      "chips": [
        "pm disable-user",
        "保护名单",
        "可逆",
        "不卸载"
      ],
      "accent": "#34d399",
      "version": "2.8.0"
    },
    {
      "id": "app_ops_manager_ax",
      "name": "应用行为精细管控",
      "category": "新增玩法",
      "summary": "基于 appops 对单个应用的单项操作授权进行查询、拒绝与恢复",
      "subtitle": "appops 查询 · 单项拒绝 · 一键重置",
      "chips": [
        "appops",
        "单项管控",
        "操作名速查",
        "可重置"
      ],
      "accent": "#34d399",
      "version": "2.8.0"
    },
    {
      "id": "appops_privacy_preset_ax",
      "name": "隐私一键收紧",
      "category": "应用管理",
      "summary": "对单个第三方应用批量收紧相机、麦克风、定位、剪贴板等敏感 appops，可精确回滚",
      "subtitle": "单包预设 · 逐条记录 · 精确回滚",
      "chips": [
        "appops",
        "隐私预设",
        "单包收紧",
        "可回滚"
      ],
      "accent": "#fb7185",
      "version": "2.8.0"
    },
    {
      "id": "audio_balance_ax",
      "name": "音量与声道平衡",
      "category": "显示与音频",
      "summary": "各音频流音量、左右声道平衡与触感反馈控制",
      "subtitle": "多流音量 · 声道平衡 · 触感反馈",
      "chips": [
        "media volume",
        "master_balance",
        "7 个音频流",
        "可回滚"
      ],
      "accent": "#f472b6",
      "version": "2.8.0"
    },
    {
      "id": "auto_input_ax",
      "name": "输入与手势自动化",
      "category": "新增玩法",
      "summary": "文本输入、按键事件、坐标点击与滑动，实现免 root 的简易自动化",
      "subtitle": "文本 · 按键 · 点击 · 滑动",
      "chips": [
        "input text",
        "keyevent",
        "tap/swipe",
        "自定义"
      ],
      "accent": "#a78bfa",
      "version": "2.8.0"
    },
    {
      "id": "background_optimize_ax",
      "name": "后台活动管控",
      "category": "扩展插件",
      "summary": "待机分组、后台运行与唤醒锁管控，通讯应用白名单豁免",
      "subtitle": "待机分组 · 后台运行 · 唤醒锁 · 白名单",
      "chips": [
        "standby bucket",
        "WAKE_LOCK",
        "白名单",
        "可回滚"
      ],
      "accent": "#a78bfa",
      "version": "2.8.0"
    },
    {
      "id": "battery_guardian_ax",
      "name": "电池守护",
      "category": "新增玩法",
      "summary": "省电阈值、自适应电池、唤醒锁与待机分组组合的续航方案",
      "subtitle": "省电阈值 · 唤醒锁 · 待机分组 · 耗电排行",
      "chips": [
        "low_power",
        "WAKE_LOCK",
        "batterystats",
        "白名单"
      ],
      "accent": "#4ade80",
      "version": "2.8.0"
    },
    {
      "id": "bluetooth_audio_ax",
      "name": "蓝牙与无线音频",
      "category": "网络优化",
      "summary": "蓝牙开关、后台扫描、媒体与 SCO 音量、声道平衡（编解码需 root）",
      "subtitle": "蓝牙开关 · 音量 · 声道平衡 · 扫描管控",
      "chips": [
        "svc bluetooth",
        "media volume",
        "master_balance",
        "SCO 音量"
      ],
      "accent": "#818cf8",
      "version": "2.8.0"
    },
    {
      "id": "boot_control_ax",
      "name": "开机自启管控",
      "category": "应用管理",
      "summary": "组件级停用 BOOT_COMPLETED 接收器，应用仍可手动打开，可一键恢复",
      "subtitle": "组件级停用 · 可手动打开 · 白名单豁免",
      "chips": [
        "query-intent-receivers",
        "组件级",
        "白名单",
        "可恢复"
      ],
      "accent": "#f472b6",
      "version": "2.8.0"
    },
    {
      "id": "capability_probe_ax",
      "name": "能力探针",
      "category": "系统调优",
      "summary": "逐项实测本机 shell 能写什么、能不能读回，把「点了没反应」变成四态结论",
      "subtitle": "写入 → 回读 → 还原 · 四态结论",
      "chips": [
        "settings",
        "appops",
        "cmd",
        "回读验证"
      ],
      "accent": "#22d3ee",
      "version": "2.8.0"
    },
    {
      "id": "carrier_mode_ax",
      "name": "运营商制式与 LTE 锁定",
      "category": "网络优化",
      "summary": "AOSP RILConstants 权威数值表 · 运营商自动识别 · 双卡同步 · 游戏锁 LTE Only",
      "subtitle": "AOSP 权威数值 · 双卡同步 · 写入可验证",
      "chips": [
        "RILConstants",
        "preferred_network_mode",
        "LTE Only",
        "OEM 矩阵"
      ],
      "accent": "#818cf8",
      "version": "2.8.0"
    },
    {
      "id": "cellular_guard_ax",
      "name": "5G 假满格守护与智能调度",
      "category": "网络优化",
      "summary": "120 秒检测 RSRP/SINR/Ping · 假满格自动降 4G · 冷却防振荡 · 无网死锁回退",
      "subtitle": "检测 → 降级 → 冷却 → 恢复 · 状态机可解释",
      "chips": [
        "RSRP / SINR",
        "假满格判定",
        "防振荡冷却",
        "死锁回退"
      ],
      "accent": "#34d399",
      "version": "2.8.0"
    },
    {
      "id": "charge_thermal_ax",
      "name": "充电温控与耗电策略",
      "category": "系统调优",
      "summary": "覆盖温控节流档位、省电触发阈值与充电保持唤醒（充电电流需 root）",
      "subtitle": "温控覆盖 · 省电阈值 · 电池实时数据",
      "chips": [
        "thermalservice",
        "low_power",
        "实时电流",
        "可回滚"
      ],
      "accent": "#fbbf24",
      "version": "2.8.0"
    },
    {
      "id": "cpu_tuner_ax",
      "name": "CPU 调度与性能模式",
      "category": "系统调优",
      "summary": "以官方 power / thermalservice 接口调节调度与节流，附 ART 预编译提速",
      "subtitle": "固定高性能 · 温控覆盖 · 冻结器 · ART 预编译",
      "chips": [
        "cmd power",
        "thermalservice",
        "冻结器",
        "ART 编译"
      ],
      "accent": "#fb7185",
      "version": "2.8.0"
    },
    {
      "id": "device_info_ax",
      "name": "设备信息总览",
      "category": "新增玩法",
      "summary": "只读汇总机型、系统、硬件、电池与运行环境信息，可导出存档",
      "subtitle": "全量只读 · 硬件汇总 · 可导出存档",
      "chips": [
        "只读",
        "getprop",
        "传感器",
        "导出"
      ],
      "accent": "#22d3ee",
      "version": "2.8.0"
    },
    {
      "id": "display_color_ax",
      "name": "屏幕亮度与色彩",
      "category": "显示与音频",
      "summary": "亮度 / 自动亮度 / 夜间色温 / 灰度 / 色彩反转（饱和度需 root）",
      "subtitle": "亮度 · 夜间色温 · 灰度 · 色彩反转",
      "chips": [
        "night_display",
        "灰度",
        "色彩反转",
        "可回滚"
      ],
      "accent": "#fb923c",
      "version": "2.8.0"
    },
    {
      "id": "dns_health_ax",
      "name": "DNS 健康体检",
      "category": "网络优化",
      "summary": "只读检查 Private DNS 是否真开启、DoT 主机可达性与延迟，导出健康报告",
      "subtitle": "严格 DoT 校验 · 延迟探测 · 只读报告",
      "chips": [
        "Private DNS",
        "DoT",
        "只读",
        "导出"
      ],
      "accent": "#38bdf8",
      "version": "2.8.0"
    },
    {
      "id": "doze_tuner_ax",
      "name": "后台行为与待机分组",
      "category": "系统调优",
      "summary": "以 standby bucket 与后台运行权限管控待机耗电，通讯应用自动豁免",
      "subtitle": "待机分组 · 后台运行 · 唤醒锁 · 白名单豁免",
      "chips": [
        "standby bucket",
        "appops",
        "白名单",
        "Doze 状态"
      ],
      "accent": "#818cf8",
      "version": "2.8.0"
    },
    {
      "id": "game_focus_ax",
      "name": "游戏专注会话",
      "category": "新增玩法",
      "summary": "对单个游戏包开启专注会话：前台优先、后台运行、免打扰；结束即按日志精确还原",
      "subtitle": "单包会话 · 显式结束 · 精确还原",
      "chips": [
        "单包会话",
        "standby",
        "appops",
        "可回滚"
      ],
      "accent": "#a3e635",
      "version": "2.8.0"
    },
    {
      "id": "game_gpu_tune_ax",
      "name": "游戏专项优化",
      "category": "扩展插件",
      "summary": "识别已安装游戏并做 AOT 编译与豁免，配合刷新率与温控策略",
      "subtitle": "自动识别游戏 · AOT 编译 · 单独优化",
      "chips": [
        "speed 编译",
        "自动识别",
        "刷新率",
        "温控"
      ],
      "accent": "#f97316",
      "version": "2.8.0"
    },
    {
      "id": "game_netcheck_ax",
      "name": "游戏链路体检",
      "category": "新增玩法",
      "summary": "只读 ping 游戏服与 CDN 域名，区分游戏卡顿是链路问题还是设备性能问题",
      "subtitle": "游戏服测速 · CDN 可达性 · 只读",
      "chips": [
        "游戏链路",
        "CDN",
        "ping",
        "只读"
      ],
      "accent": "#facc15",
      "version": "2.8.0"
    },
    {
      "id": "game_toolbox_ax",
      "name": "游戏场景工具箱",
      "category": "系统工具",
      "summary": "为游戏准备运行环境：高性能调度、节流、免打扰、释放内存（画质由游戏决定）",
      "subtitle": "高性能调度 · 免打扰 · 释放内存 · 温控",
      "chips": [
        "fixed perf mode",
        "DND",
        "温控覆盖",
        "一键恢复"
      ],
      "accent": "#fb7185",
      "version": "2.8.0"
    },
    {
      "id": "gps_optimizer_ax",
      "name": "定位模式与辅助定位",
      "category": "系统工具",
      "summary": "定位模式、定位源与扫描辅助开关（GPS 更新频率需 root，已说明）",
      "subtitle": "定位模式 · 定位源 · 扫描辅助",
      "chips": [
        "location_mode",
        "providers",
        "扫描辅助",
        "可回滚"
      ],
      "accent": "#34d399",
      "version": "2.8.0"
    },
    {
      "id": "gpu_tune_ax",
      "name": "渲染与帧率调度",
      "category": "系统调优",
      "summary": "调节屏幕刷新率上限与合成负载，替代无效的免 root GPU 超频",
      "subtitle": "刷新率 · 合成负载 · 动画时长",
      "chips": [
        "peak_refresh_rate",
        "自适应刷新率",
        "60/120Hz",
        "可回滚"
      ],
      "accent": "#a78bfa",
      "version": "2.8.0"
    },
    {
      "id": "logcat_toolbox_ax",
      "name": "日志查看与导出",
      "category": "系统工具",
      "summary": "按级别/标签/关键词过滤日志，导出日志与系统诊断信息",
      "subtitle": "过滤 · 导出 · 诊断包 · 清空缓冲",
      "chips": [
        "logcat",
        "标签过滤",
        "导出文件",
        "诊断包"
      ],
      "accent": "#818cf8",
      "version": "2.8.0"
    },
    {
      "id": "memory_cleaner_ax",
      "name": "缓存回收与进程清理",
      "category": "系统调优",
      "summary": "trim-caches 回收 + 后台进程清理 + 临时文件清理，含只读分析模式",
      "subtitle": "回收缓存 · 结束后台 · 清理临时文件",
      "chips": [
        "trim-caches",
        "am kill",
        "/data/local/tmp",
        "只读分析"
      ],
      "accent": "#4ade80",
      "version": "2.8.0"
    },
    {
      "id": "netpolicy_audit_ax",
      "name": "Data Saver 白名单审计",
      "category": "网络优化",
      "summary": "只读反查 Data Saver 白名单 UID 到包名，看清哪些应用绕过后台流量限制",
      "subtitle": "UID 反查包名 · 只读审计 · 可导出",
      "chips": [
        "Data Saver",
        "白名单",
        "UID→包名",
        "只读"
      ],
      "accent": "#22d3ee",
      "version": "2.8.0"
    },
    {
      "id": "network_diag_ax",
      "name": "网络链路诊断",
      "category": "系统工具",
      "summary": "只读采集 NR 信号 / 制式 / 运营商 / 延迟 / 实时速率，导出可粘贴诊断报告",
      "subtitle": "纯只读 · 结构化 JSON · 一键导出报告",
      "chips": [
        "telephony.registry",
        "RSRP / SINR",
        "JSON",
        "诊断导出"
      ],
      "accent": "#a78bfa",
      "version": "2.8.0"
    },
    {
      "id": "network_optimize_ax",
      "name": "网络参数与私有 DNS",
      "category": "网络优化",
      "summary": "私有 DNS (DoT) / 息屏网络策略 / 后台扫描管控（TCP 参数需 root）",
      "subtitle": "私有 DNS · 息屏策略 · 扫描管控 · 链路信息",
      "chips": [
        "Private DNS",
        "DoT",
        "wifi_sleep_policy",
        "ping 测试"
      ],
      "accent": "#60a5fa",
      "version": "2.8.0"
    },
    {
      "id": "notification_control_ax",
      "name": "通知与免打扰",
      "category": "应用管理",
      "summary": "悬浮通知 / 免打扰 / 单应用通知权限批量管控，通讯应用豁免",
      "subtitle": "悬浮通知 · 免打扰 · 单应用权限 · 白名单",
      "chips": [
        "set_dnd",
        "POST_NOTIFICATION",
        "API 33+",
        "白名单"
      ],
      "accent": "#c084fc",
      "version": "2.8.0"
    },
    {
      "id": "oem_compat_ax",
      "name": "OEM 兼容性探针",
      "category": "系统调优",
      "summary": "厂商 × 键矩阵 · 四态写入实测 · PNM 键名替换结论 · 导出兼容性报告",
      "subtitle": "哪把钥匙能拧，实测给你看",
      "chips": [
        "OEM 矩阵",
        "四态实测",
        "键名替换",
        "兼容报告"
      ],
      "accent": "#fb923c",
      "version": "2.8.0"
    },
    {
      "id": "ota_guard_ax",
      "name": "OTA 升级阻断",
      "category": "系统工具",
      "summary": "扫描并停用系统与厂商的 OTA / FOTA 更新组件，可随时恢复",
      "subtitle": "扫描更新组件 · 可逆停用 · 一键放行",
      "chips": [
        "pm disable-user",
        "GMS 组件级",
        "保护名单",
        "可逆"
      ],
      "accent": "#f87171",
      "version": "2.8.0"
    },
    {
      "id": "privacy_audit_ax",
      "name": "隐私态势审计",
      "category": "应用管理",
      "summary": "只读汇总广告 ID、定位、敏感 appops 与运行时权限，导出可粘贴隐私报告",
      "subtitle": "只读态势 · 敏感 appops · 权限报告",
      "chips": [
        "隐私审计",
        "appops",
        "权限报告",
        "只读"
      ],
      "accent": "#f472b6",
      "version": "2.8.0"
    },
    {
      "id": "process_guard_ax",
      "name": "进程查看与清理",
      "category": "应用管理",
      "summary": "进程占用排行、按 PID/包名结束进程、降低回收概率（锁定 OOM 需 root）",
      "subtitle": "进程排行 · 结束进程 · 降低回收概率",
      "chips": [
        "ps 排行",
        "am kill",
        "关键进程保护",
        "OOM 说明"
      ],
      "accent": "#f87171",
      "version": "2.8.0"
    },
    {
      "id": "proxy_switch_ax",
      "name": "全局 HTTP 代理",
      "category": "网络优化",
      "summary": "系统级 HTTP 代理切换与排除列表管理，支持自定义与一键直连",
      "subtitle": "系统级代理 · 排除列表 · 一键直连",
      "chips": [
        "http_proxy",
        "排除列表",
        "抓包",
        "可回滚"
      ],
      "accent": "#facc15",
      "version": "2.8.0"
    },
    {
      "id": "quick_settings_ax",
      "name": "快捷开关面板",
      "category": "新增玩法",
      "summary": "Wi-Fi / 数据 / 蓝牙 / NFC / 飞行模式 / 旋转等系统开关集中控制",
      "subtitle": "系统开关 · 实时状态 · 集中控制",
      "chips": [
        "svc",
        "飞行模式",
        "自动旋转",
        "实时状态"
      ],
      "accent": "#4ade80",
      "version": "2.8.0"
    },
    {
      "id": "reading_mode_ax",
      "name": "阅读与护眼模式",
      "category": "显示与音频",
      "summary": "灰度显示、夜间色温、色彩反转与亮度组合的护眼方案",
      "subtitle": "灰度 · 色温 · 色彩反转 · 亮度组合",
      "chips": [
        "灰度显示",
        "night_display",
        "色彩反转",
        "可回滚"
      ],
      "accent": "#a3e635",
      "version": "2.8.0"
    },
    {
      "id": "scene_mode_ax",
      "name": "弱网场景模式",
      "category": "网络优化",
      "summary": "视频 / 游戏 / 社交 / 下载 / 恢复默认 · DNS 预热 · 游戏锁 LTE + Data Saver",
      "subtitle": "五档场景 · 自动让位 · 切档即精确回滚",
      "chips": [
        "场景模式",
        "DNS 预热",
        "Data Saver",
        "LTE Only"
      ],
      "accent": "#f59e0b",
      "version": "2.8.0"
    },
    {
      "id": "sensor_tuner_ax",
      "name": "传感器功能与体感",
      "category": "系统调优",
      "summary": "管控调用传感器的体感功能以降低待机耗电（采样率需 root，已说明）",
      "subtitle": "抬起亮屏 · 手势唤醒 · 自动旋转 · 传感器清单",
      "chips": [
        "doze_pulse",
        "wake_gesture",
        "省电",
        "sensorservice"
      ],
      "accent": "#2dd4bf",
      "version": "2.8.0"
    },
    {
      "id": "smart_dns_ax",
      "name": "智能 DoT 与 DNS 预热",
      "category": "网络优化",
      "summary": "6 家 DoT 测速优选 · private_dns_specifier 正确键 · 853 自检 · 场景域名预热",
      "subtitle": "测速优选 · 正确键名 · 失败不假装成功",
      "chips": [
        "Private DNS",
        "DoT 853",
        "6 家测速",
        "DNS 预热"
      ],
      "accent": "#38bdf8",
      "version": "2.8.0"
    },
    {
      "id": "storage_cleaner_ax",
      "name": "存储空间清理",
      "category": "应用管理",
      "summary": "缓存回收、临时文件清理与占用分析（私有缓存需 root，已说明）",
      "subtitle": "缓存回收 · 临时文件 · 占用分析",
      "chips": [
        "trim-caches",
        "占用分析",
        "日志清理",
        "只读分析"
      ],
      "accent": "#f59e0b",
      "version": "2.8.0"
    },
    {
      "id": "swap_tuner_ax",
      "name": "内存水位与后台进程",
      "category": "系统调优",
      "summary": "以缓存进程上限与冻结器调节内存压力（ZRAM 需 root，已如实说明）",
      "subtitle": "进程上限 · 冻结器 · 缓存回收",
      "chips": [
        "activity_manager",
        "freezer",
        "trim-caches",
        "实时水位"
      ],
      "accent": "#38bdf8",
      "version": "2.8.0"
    },
    {
      "id": "system_monitor_ax",
      "name": "实时系统监控",
      "category": "系统工具",
      "summary": "CPU / 内存 / 电池 / 存储 / 网络速率实时仪表盘，含截图与缓存回收",
      "subtitle": "CPU · 内存 · 电池 · 存储 · 网络速率",
      "chips": [
        "/proc 采样",
        "dumpsys",
        "3s 刷新",
        "只读安全"
      ],
      "accent": "#22d3ee",
      "version": "2.8.0"
    },
    {
      "id": "system_ui_tweak_ax",
      "name": "系统界面微调",
      "category": "扩展插件",
      "summary": "沉浸全屏、显示密度、导航栏布局与状态栏微调，全部可逆",
      "subtitle": "沉浸全屏 · 显示密度 · 导航栏 · 状态栏",
      "chips": [
        "immersive",
        "wm density",
        "nav_bar",
        "可回滚"
      ],
      "accent": "#38bdf8",
      "version": "2.8.0"
    },
    {
      "id": "thermal_monitor_ax",
      "name": "温度与节流监控",
      "category": "新增玩法",
      "summary": "读取真实温区温度与节流状态，支持手动覆盖节流档位",
      "subtitle": "温区温度 · 节流状态 · 手动覆盖",
      "chips": [
        "thermalservice",
        "温区读取",
        "节流覆盖",
        "实时刷新"
      ],
      "accent": "#fb923c",
      "version": "2.8.0"
    },
    {
      "id": "traffic_stats_ax",
      "name": "流量统计",
      "category": "新增玩法",
      "summary": "接口级流量统计、实时速率与按 UID 用量排行（统计无法重置）",
      "subtitle": "接口统计 · 实时速率 · 按应用排行",
      "chips": [
        "/proc/net/dev",
        "netstats",
        "实时速率",
        "只读"
      ],
      "accent": "#60a5fa",
      "version": "2.8.0"
    },
    {
      "id": "ui_customizer_ax",
      "name": "界面定制",
      "category": "显示与音频",
      "summary": "状态栏图标显隐、字号与字重、暗色模式与通知/铃声/闹钟音效选择，全部可逆",
      "subtitle": "状态栏 · 字体 · 暗色 · 音效",
      "chips": [
        "icon_blacklist",
        "font_scale",
        "ui_night_mode",
        "音效选择"
      ],
      "accent": "#f472b6",
      "version": "2.8.0"
    },
    {
      "id": "update_speed_ax",
      "name": "更新下载测速",
      "category": "网络优化",
      "summary": "真实 HTTP 实测更新下载速度、识别国内/国外线路与节点是否生效，附排障结论",
      "subtitle": "HTTP 真实测速 · 国内/国外标签 · 节点诊断",
      "chips": [
        "下载测速",
        "国内/国外",
        "节点诊断",
        "只读"
      ],
      "accent": "#f97316",
      "version": "2.8.0"
    },
    {
      "id": "vpn_stable_ax",
      "name": "代理稳定模式与白名单",
      "category": "网络优化",
      "summary": "代理稳定模式 · LTE 锁定防隧道断流 · Data Saver 白名单可回滚 · 语音副作用告知",
      "subtitle": "隧道不断流 · 白名单可回滚 · 写入后回读校验",
      "chips": [
        "代理稳定",
        "LTE Only",
        "Data Saver",
        "白名单回滚"
      ],
      "accent": "#a78bfa",
      "version": "2.8.0"
    },
    {
      "id": "wifi_boost_ax",
      "name": "Wi-Fi 保持与扫描策略",
      "category": "网络优化",
      "summary": "减少系统断网与自动切网行为，提升实际可用体验（信号强度需 root）",
      "subtitle": "息屏保持 · 关闭自动切网 · 扫描管控",
      "chips": [
        "wifi_sleep_policy",
        "watchdog",
        "avoid_bad_wifi",
        "实时 RSSI"
      ],
      "accent": "#34d399",
      "version": "2.8.0"
    }
  ]
};
