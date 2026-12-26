# 变更日志

## v2.8.0（2026-12）— 补丁更新下载测速与国内/国外小标签（53 → 54 插件）

### 新增插件
| 插件 | 分类 | 能力 |
|------|------|------|
| `update_speed_ax` | 网络优化 | 只读 HTTP 真实下载测速、国内/国外线路判定、302 最终 CDN 识别与节点排障 |

### 下载测速与更新通道优化
- 修复「测速无效」：不再拿 ICMP ping 冒充下载速度，改用 `curl` / `wget` 真实 HTTP 请求测吞吐并捕获 302 后的 `objects.githubusercontent.com`；无 HTTP 工具时如实显示未知。
- 针对「开节点后 GitHub 直连仍是国内速度」：对比 `223.5.5.5` 与 `1.1.1.1` 锚点，结合系统 `http_proxy`、壳层代理、DNS/DoT 与 tun0，给出 `节点未生效于下载` 判定及可执行排障步骤（放行 AxManager/shell UID 与 302 CDN 主机、清除 DNS/连接缓存）。
- WebUI 新增「国内」「国外」「代理」小标签（`.ax-tag.region-*` / `.ax-pill.cn|intl|proxy`），`smart_dns_ax` 等已有国内标签同步着色。
- `repo.json` 增加 `download` 单一数据源；`tools/build.mjs` 生成 `releases/SHA256SUMS.txt` 与 `updates/sources.json`（多源模板与测速目标），`updates/<id>.json` 保持四字段契约不变。
- 新增 `tests/updateprobe.sh`（23 项）并接入 PR Check 与 Build & Release；更新清单校验覆盖新文件。

## v2.7.2（2026-12）— 启用 Dependabot 与 PR 协作机器人

按项目实际形态（无 npm/lockfile、无覆盖率插桩、文档由 GitHub Pages 发布）启用一组轻量自动化：

- **Dependabot**（`.github/dependabot.yml`）：每周分组检查并升级 GitHub Actions 依赖版本。
- **actions/labeler**：按 `core` / `plugin` / `webui` / `ci` / `docs` / `release` 路径自动给 PR 分类。
- **PR Size**（`tools/pr-size.mjs`）：按改动行数打 `size/XS` ~ `size/XL` 标签并清理旧标签，无外部 Action 依赖。
- **First Interaction**：欢迎首次提交 issue / PR 的贡献者，给出复现与提交规范。
- **actions/stale**：仅对 60 天无活动的 issue 标记并 14 天后关闭，PR 不自动关闭。
- **PR Review 增强**：补充 PR 描述检查、大 PR 提醒；版本升级缺少 `CHANGELOG.md` 提升为阻断项。
- 修正 README 页脚开发者账号为 `@abysssnare`，并在 `gen-readme.mjs` 中同步该单一数据源。
- 未启用 Codecov/SonarCloud/Renovate/Mergify/Vercel 等不适用或需外部服务授权的工具。
- 同步全部 53 个插件版本、发布包与更新清单至 `2.7.2 / 30`。

## v2.7.1（2026-12）— 修复自动发布调用时的 Release 条件

- 修复 `.github/workflows/build-release.yml` 的发布条件：被 `Auto Release` 以 `workflow_call` 调用时，
  `github.event_name` 沿用调用方的 `push`，原写法把发布任务误判为跳过；
  现改为按 `inputs.version` 是否非空判定，自动发布可真正创建 Release。
- 同步全部 53 个插件版本、发布包与更新清单至 `2.7.1 / 29`（模块代码与 WebUI 与 v2.7.0 一致）。

## v2.7.0（2026-12）— 全模块代码与 WebUI 优化、PR 自动审查与自动发布

本版不新增插件，集中治理 53 个模块的运行契约、统一 About 页与交付流水线。

### WebUI 与模块内部 About 页

- About 页新增「开发者与仓库」区块，直接展示开发者 GitHub 主页（`https://github.com/abysssnare`）
  与项目仓库地址（`https://github.com/abysssnare/Axmanager-modle`），均由 `repo.json` 单一数据源注入，
  随包离线可用；外链统一 `rel="noopener noreferrer"` 并仅允许 HTTPS。
- About 抽屉增加打开/关闭焦点归还与 Escape 关闭；按钮补齐 `:focus-visible` 焦点环。
- 静态校验与 WebUI 壳层回归新增 5 项断言/插件，防止 About 页链接被后续改动删掉。

### 53 个模块代码统一优化

- 统一入口路径解析：修复以裸文件名 `sh api.sh` 调用时 `${0%/*}` 退化为文件名、导致模块目录定位失败的问题，
  并在缺少 `scripts/axcore.sh` 时给出明确错误。
- `common/dispatch.sh` 为自定义动词统一补足 `::result:` 三态结果行：插件未显式声明结果时，
  按真实输出推导 `ok / partial / fail`，避免 WebUI 把「操作被拒绝」显示成绿色成功；
  `capability_probe_ax` 改用 `return` 以适配统一分发。
- 修复 `tools/build.mjs` 对 `ax_json_kv` 无引号键的 196 条误报，并输出真实 metrics 字段告警；
  加固 `ax_num` 数值兜底边界；核心库新增 8 项单元断言。

### CI 与发布

- 新增 `PR Review` 工作流与 `tools/pr-review.mjs`：按 PR diff 审查版本单一数据源、
  插件规范、裸写入/危险模式、About 页完整性，并更新单条审查评论；出现阻断项时提交 Request Changes。
- 新增 `Auto Release` 工作流：main 合并后按 `repo.json` 的 `versionCode` 自动打 tag、
  复用 `build-release.yml` 创建 Release 并上传全部 zip 与 `SHA256SUMS.txt`；幂等、无更新清单竞态。
- Release 说明自动附带 `CHANGELOG.md` 当前版本段落。

## v2.6.0（2026-12）— 网络、隐私与游戏能力补齐（47 → 53 插件）

本版新增 6 个插件，覆盖网络增强、隐私安全与游戏性能三类。所有新能力都按 shell(uid 2000) 真实可用接口实现，不能可靠回读的能力一律改为只读报告，避免「点了没反应」或假装成功。

### 新增插件

| 插件 | 分类 | 能力 |
|------|------|------|
| `dns_health_ax` | 网络优化 | 只读检查 Private DNS 是否真正处于严格 DoT、DoT 主机延迟与可达性，导出健康报告 |
| `netpolicy_audit_ax` | 网络优化 | 把 Data Saver 白名单 UID 反查成包名，审计哪些应用绕过后台流量限制 |
| `privacy_audit_ax` | 应用管理 | 汇总广告 ID、定位、敏感 appops 与已授予权限，导出隐私态势报告 |
| `appops_privacy_preset_ax` | 应用管理 | 对单个第三方包批量收紧敏感 appops，逐条记录原值并精确回滚 |
| `game_netcheck_ax` | 新增玩法 | 只读 ping 游戏服与 CDN 域名，区分链路高延迟与设备性能问题 |
| `game_focus_ax` | 新增玩法 | 单包游戏专注会话：standby + appops + 免打扰，结束即按日志精确还原 |

### 明确不做的能力

- 不做双卡数据切换、VoWiFi 开关、触控采样率、物理传感器开关、剪贴板后台监控：这些在免 root shell 下没有可靠回读接口，容易假装成功。
- 对应替代：双卡 PNM 只读同步、按包 appops 拒绝读取、游戏链路只读体检、刷新率档位。

### 工程

- 新增 6 个插件的构建、静态校验、更新清单与 WebUI 断言；README、docs 与 53 个发布包同步重建。
- 版本升级为 `2.6.0 / 27`。

## v2.5.1（2026-12）— 原地更新与状态镜像回迁

本版不新增插件，解决「下一版本不用移除模块即可更新」的最后一公里问题。

### 原地更新

- `module.prop` 注入 `updateJson`；构建期生成 `updates/<id>.json`、`updates/index.json`
  与 `updates/changelog.md`，版本与仓库地址全部来自 `repo.json`。
- AxManager 比较 `versionCode` 后显示「更新」，确认 changelog 即下载 `zipUrl`
  原地覆盖安装，用户无需先移除模块。
- 新增 `tools/verify-updates.mjs`，静态校验 `updateJson`、版本、URL 模板与插件清单；
  设置 `CHECK_UPDATE_URLS=1` 可额外做联网 HEAD 检查。

### 状态镜像

- `axcore.sh` 把回滚日志、档位与用户配置镜像到 `$AXERONDIR/ax_state/<id>/`，
  显式 `chmod 0700`；日志写入与档位保存都会同步，回滚/卸载后自动清理。
- `customize.sh` 按 `schema=1` 回迁状态，不回滚、不重写任何系统设置；
  重复安装保留第一次 `update.info`，未知 schema 拒绝回迁并保留镜像。
- `uninstall.sh` 同步清理镜像，支持 `AX_MIRROR_DIR` 覆盖路径。

### 工程化

- 新增 `.github/workflows/pr-check.yml`：PR 触发时执行文档一致性、构建、静态校验、
  更新清单校验与全部回归测试；README 增加 PR Check 徽章。
- 新增 `tests/upgrade.sh`，覆盖「应用 → 删目录 → 覆盖安装 → 回迁 → 回滚」宿主时序；
  CI 已纳入必经步骤。
- 修复回归测试在 Git Bash 下 `TMPDIR` 为 Windows 路径导致 mock PATH 失效的问题。
- 版本升级为 `2.5.1 / 26`，47 个插件清单与发布包同步重建。

## v2.5.0（2026-12）— ACID LAB：47 个插件 WebUI 大幅视觉重构

本版不改变插件业务接口，集中重构共享 WebUI 的视觉语言、信息层级与操作反馈。

### 新视觉系统

- 采用 **纸色 / 墨线 / 酸性强调色 / 硬阴影** 的编辑式工具台风格，替代旧的渐变毛玻璃卡片。
- Hero 升级为模块控制台：状态条、分类与版本、插件标识、能力标签、模块代号徽章。
- 能力清单改为带编号的 **MODULE SPEC** 规格表；区块、档位、动作、指标、列表全部加入编号系统。
- 档位、动作、指标、开关、滑块、输入框与按钮统一为可触摸的硬边框控件，按下有真实位移反馈。
- 应用 / 回滚升级为固定底部 **操作台 Dock**，实时显示当前方案，手机端自动切换为纵向布局。
- About 页重做为模块档案：大字代号、版本信息、社区卡片与二维码保持统一品牌语言。
- 浅色与深色主题同步重绘；尊重系统减弱动效偏好，窄屏无横向溢出。

### 验证

- 新增 Playwright 浏览器审计：47 个插件在 390px 手机视口逐一加载，检查运行时错误、横向溢出、Hero、About、QQ 与快手入口，全部通过。
- `tests/ui-shell.cjs` 扩展到 470 项断言，覆盖 ACID LAB、Dock、Hero 标识与编号区块。
- 版本升级为 `2.5.0 / 25`，47 个插件清单与发布包同步重建。

## v2.4.0（2026-12）— 统一 WebUI、About 与社区体验

本版不新增插件，专注把 47 个插件的公共体验与仓库可维护性一起升级。

### WebUI

- 新增统一 **About 页**：插件信息、版本、能力概览、QQ 技术交流群、快手创作者二维码与快手号。
- 新增 **浅色 / 深色主题**：首次跟随系统，之后记住用户选择；卡片、开关、日志、对话框全部适配。
- 新增 **能力概览卡**：权限模式、Root 需求、回滚日志、开机行为、写入键声明与共享能力库。
- 指标轮询显示最后更新时间，失败提供重试；状态值自动标记正常 / 受限 / 失败。
- 动作按钮执行期间进入忙碌态，避免连点造成重复写入。

### 社区与素材

- QQ 群：`https://qm.qq.com/q/BXKm6dNDYk`，About 页显示蓝色「点击加入QQ群」。
- 快手号：`5202863139`，二维码裁剪压缩后作为本地资源注入每个插件包。
- README 增加 Capsule Render 动态头图、GitHub Stats 与 Top Languages 卡片，以及社区入口。

### 构建与校验

- 构建器支持二进制资源，插件 `extra/` 与共享 `assets/` 均可原样打包。
- `repo.json` 新增社区单一数据源，所有插件 WebUI 自动注入同一组链接与二维码。
- `tools/check.sh` 与新增 `tests/ui-shell.cjs` 校验 About、主题、能力卡、QQ 链接、快手号与 PNG 资产。
- 版本升级为 `2.4.0 / 24`，47 个插件清单与发布包同步重建。

## v2.3.0（2026-12）— 网络能力补齐：从「网络参数」到「链路守护」

本版新增 **7 个插件**（40 → 47），把原先只有「私有 DNS / 代理 / WiFi 策略」的
网络优化分类，补齐为覆盖蜂窝信号、制式、运营商、场景与诊断的完整链路，
并把守护型插件与可回滚白名单纳入共享层契约。

### 新增插件

| 插件 | 对应能力 |
|------|----------|
| `cellular_guard_ax` | 120s 检测 RSRP/SINR/Ping，5G 假满格自动降 4G，30 分钟冷却防振荡，连续 3 次正常才恢复，无网死锁自动回退 5G；单实例 PID 锁 + 开机幂等拉起 |
| `carrier_mode_ax` | AOSP `RILConstants.java` 权威数值表（电信 27 / 移动 32 / 联通 26 / 广电 33），运营商自动识别、双卡同步、LTE Only 锁定与语音副作用告知 |
| `scene_mode_ax` | 视频 / 游戏 / 社交 / 下载 / 恢复默认 5 场景，游戏锁 LTE + ENDC=0 + Data Saver，按场景 DNS 预热，跨插件让位标志 |
| `smart_dns_ax` | 6 家 DoT 逐家测速优选，`private_dns_specifier` 正确键（不用失效的 `private_dns_spec`），853 自检，全部不可达时退回 opportunistic |
| `oem_compat_ax` | 6 厂商 × 键矩阵、四态写入实测、PNM 键名替换结论、可粘贴兼容性报告 |
| `network_diag_ax` | 只读采集 NR 信号 / 制式 / 运营商 / 延迟 / 实时速率，导出结构化 JSON 与诊断 Markdown |
| `vpn_stable_ax` | 代理稳定模式（锁 LTE + 数据保活 + 后台压制 + 域名预热），Data Saver 白名单按包名增删，**逐 UID 记录原状态、可精确回滚**，语音副作用通知 |

### 共享层

- `common/libs/net_probe.sh`：信号解析（RSRP/SINR/RSRQ 合法区间校验）、制式常量表、
  四级判定（含 SINR 维度）、假满格判定、DoT 表与测速、场景 DNS 预热域名表。
- `common/libs/oem_matrix.sh`：厂商 / SoC 识别、PNM 支持矩阵、键 skip / replace 结论、
  Android API 门限。
- `plugin.json` 新增 `libs` 与 `writes` 声明：共享库由构建器注入插件包，
  动态拼接的写入键也参与跨插件归属门禁。
- `common/templates/service-daemon.sh` + `bootService`：守护型插件开机后
  除重放档位外，还会拉起单实例后台调度器；`ax_before_revert` 钩子保证
  回滚前先停守护，避免下一轮把刚还原的键写回去。
- `axcore.sh` 新增 `ax_netpolicy`（Data Saver 开关）与 `ax_netpolicy_wl`
  （白名单逐 UID）封装：真实原值 + 写入后回读校验 + 日志精确还原；
  `_ax_restore_one` 对应新增 `netpolicy` / `netpolicywl` 分派。
- `tools/ownership-baseline.json` 登记网络制式与 WiFi 节流类共享键，
  同一时刻只有一个写入者（场景 / 代理档共用让位标志，5G 守护完全让位）。

### 回归测试（CI 必经）

- `tests/netprobe.sh`：37 项共享库纯逻辑断言（信号范围、四级判定、OEM 矩阵、键替换）。
- `tests/core.sh`：27 项，新增 Data Saver 与白名单「记录真实原值 → 回滚还原」断言。
- `tests/run.sh`：34 个「应用档位 / 自定义动作 → 回滚 → 状态快照逐字节复原」用例，
  新增 `AX_EXPECT_JOURNAL=1` 防止「什么都没写却假通过」；离线注入
  `telephony.registry` 快照与可控 ping 替身，无需真机与公网。
- `tests/mock/mock.sh` 补齐 `cmd netpolicy` 白名单状态、`pm list packages -U` UID 解析
  与 `ping` 延迟替身，全部状态文件参与快照比对。

## v2.2.0（2026-12）

本版不新增插件，专注兑现 v2 README 里那条被夸大的承诺：**「所有改动均可一键精确回滚」**。
现在它由回归测试守住，而不是靠文档自称。

### 修复：回滚链路

- **补齐回滚类型**：`ax_revert_all` 以前只处理 `setting / prop / devcfg / pkg / comp / appops`
  六类，而代码里有 20 处写入记的是 `cmd` / `thermal` / `meta`，点「一键回滚」根本不会还原。
  现按类型分派：`cmd power`、`thermalservice`、音量、密度、免打扰、待机分组、唤醒锁、
  `POST_NOTIFICATION`、组件状态全部有对应撤销动作。
- **修正日志字段解析**：旧实现用 `IFS='\t'` 读 TSV，在 dash / busybox ash 中它表示
  「反斜杠 + t」，会把 `setting<TAB>global<TAB>key<TAB>1` 拆成 `me` / `a global  s` …，
  回滚写回的键名与值全是垃圾。改为真实制表符 + `cut -f`，并在 `axcore.sh` 头部写明禁止再用。
- **记录真实原值**：音量（`media volume --get`）、`appops` 模式（`appops get`）、
  待机分组（`am get-standby-bucket`）、密度（`wm density`）都在写入前回读，
  不再硬编码 `default` / `enabled` / `__ax_null__`。
- **批量操作可逆**：`notification_control` 的批量 `deny` 改为逐包记录，
  回滚能按包恢复，而不是只留一条无法定位的 `meta post_notification`。
- **回滚失败保留日志**：以前无论成败都 `rm -f journal.tsv`，失败后用户无从补救。
  现在失败返回非 0、日志保留、逐项列出未还原的条目。
- **结果三态**：`ok / partial / fail`。部分失败不再显示绿色成功；`partial` 时日志不清空。
  同一档位重复应用不再「先整包回滚再重写」，避免用户配置来回震荡。
- **日志去重**：同一「类型 + 目标」只记第一次原值，长时间使用不再无限膨胀。

### 修复：一致性与构建

- **单一数据源**：新增 `repo.json`（owner / repo / version / versionCode）。
  `module.prop`、`dist/index.json`、README 徽章与下载链接、`gen-readme` 全部从它读取；
  构建期校验 39 个 `plugin.json` 的版本号，漂移即失败。
- **README 纠错**：标题「38 个」与统计「39 个」不一致已统一；下载链接此前硬编码
  `AceGuru-mjh/…`，fork 发版会指错仓库，现改为 `repo.json` 中的实际仓库。
- **可复现构建**：`dist/index.json` 的 `generated` 改用 `SOURCE_DATE_EPOCH`，
  CI 固定为 `1700000000`，同源码重复构建不再产生 diff。
- **增量构建**：`build.mjs` 只构建部分插件时不再清空整个 `dist/`，避免 `check.sh`
  只看到一两个模块。
- **归属冲突门禁**：构建期生成 `dist/ownership.json`（键 → 插件），
  已知的 26 组跨插件冲突固化在 `tools/ownership-baseline.json`，
  **新增冲突直接构建失败**。`dist/index.json` 的每个插件附带 `affects` 列表。
- **多用户**：10 处硬编码的 `--user 0` 统一改为 `AX_USER`（默认读取
  `am get-current-user`，可用环境变量覆盖）。
- **校验加强**：`check.sh` 新增 `module.prop` 版本一致性、`index.json` 计数一致性、
  归属豁免清单过期提示；`build.mjs` 拒绝多行 `description` 与裸 `settings put`
  （确需绕过时必须在源码写明 `# ax-raw-write: 原因`）。

### 新增：回归测试（CI 必经）

- `tests/mock/mock.sh`：把 `settings / appops / pm / am / cmd / media / wm /
  device_config / getprop / dumpsys` 替换为写临时文件的替身，保留真实语义
  （如 `settings get` 对缺省键返回 `null`、`persist.*` 写入失败、`set_dnd` 联动 `zen_mode`）。
- `tests/run.sh`：17 个「应用档位 → 回滚 → 状态快照逐字节比对」用例，
  覆盖音量 / 密度 / 温控 / 待机分组 / 批量通知 / 组件冻结 / 卸载冻结；
  另有「写入被拒 → partial → 解除后回滚成功」用例。
- `tests/core.sh`：19 项核心库单元断言（字段解析、去重、原值读取、回滚失败保留日志、三态结果）。

### 新增插件：capability_probe_ax（能力探针）

- 用途：把「点了没反应」变成可解释的四态结论 —— **可用 / 无回显 / 被拒 / 不支持**。
- 逐项实测：`settings` 三个命名空间、`appops`、待机分组、`cmd power` 固定高性能、
  `cmd thermalservice` 覆盖、`wm density`、`media volume`，外加 `dumpsys` /
  `device_config` / `pm` 的只读可用性。
- 所有探测值**当场还原**：settings 用自建命名空间键（写完即删），appops 与待机
  分组改前记原值、改后写回，密度写完立即 `wm density reset`，音量按当前值写回。
- 回归用例 `capability_probe_ax/probe` 走「探测 → 快照比对」，证明探测本身不留残渣。
- 与 `COMPATIBILITY.md` 的分工：探针给本机结论，矩阵给跨版本记录。
- 「导出报告」动词把结果输出为可直接粘贴的 Markdown：首行机型/Android/模式/ROM，
  下接逐项四态表格，用于 issue 或填进 `COMPATIBILITY.md` 的机型列。

### 新增：与宿主（AxManager 3.0）的对接核对

- 逐条核对了宿主源码与随包文档，结论写进 `AXMANAGER-COMPAT.md`：安装目录是
  `$AXERONDIR/plugins/<id>`（非 `/data/adb/modules`）、`module.prop` 的 `axeronPlugin`
  与 `$AXERONVER` 做 `-gt` 比较、脚本跑在 BusyBox ash Standalone 模式。
- 由此确认 `IFS='\t'` 在真机上是字面量「反斜杠 + t」—— 此前 26 处日志全靠它拆字段，
  这是确定性缺陷，不是理论风险。
- `service.sh` 本就在 `BOOT_COMPLETED` 之后被调用，去掉固定 `sleep 12`，等待上限收到 10 秒。
- WebUI 命令由 `sh -c "…"` 执行，整条命令处在双引号里：参数除单引号包裹外，
  还要为外层转义反斜杠、双引号、美元符与反引号，否则用户输入 `$(reboot)` 就是命令注入。
  新增 `escOute()` 与 10 项双层 sh 端到端用例（`tests/ui-cmd.cjs`）。

### 新增：WebUI 交互（P2 的一部分）

- **参数不再被空格截断**：`split(/\s+/)` 会把 `"https://h/p?a=1&b=2"`、带空格的关键词、
  应用名切成多段。新增 `ax-args.js`（引号 / 反斜杠感知，未闭合引号取到行尾），
  输入框与列表载荷统一走它；14 项单元测试（`tests/ui-args.cjs`）。
- **轮询不再空转**：`metrics` 以前直接 `setInterval`，页面切后台仍跑、失败不退款。
  现在页面隐藏即暂停、恢复立刻刷新、失败按倍数退避（上限 60s，成功复位）。
- **危险动作强制确认**：`danger` 样式此前 0 个动作使用。现在按动词自动识别
  （`revert/restore/uninstall/wipe/clear/clean/reset/compile`），即使配置漏写也标红并二次确认。
- **内联配置转义**：`index.html` 里的 `JSON.stringify(ui)` 未处理 `</script>`，
  配置一旦含该字面量就整页白屏；现在构建期转义，并在 `check.sh` 校验脚本标签成对。
- **异步能力探测**：`hasAsyncExec` 不再只看 `bridge.exec.length !== 1`，
  优先认宿主显式声明的 `execAsync`，其次 arity ≥ 3，误判时仍有同步兜底。

### 升级注意

- `versionCode` 从 20 提升到 22；`plugin.json` 的版本号同步为 `2.2.0`。
- `releases/` 中的 zip 仍是 v2.1.0 产物，需要在打 tag 时由 CI 重新构建后再发布。
- 已存在的 26 组跨插件 settings 冲突未在本版消除（见 `COMPATIBILITY.md`），
  同时启用相关插件时仍可能互相覆盖，建议一次只启用一个调优类插件。