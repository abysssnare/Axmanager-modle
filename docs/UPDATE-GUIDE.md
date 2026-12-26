# 原地更新指南：下一版本不用移除模块

> 结论先行：**可以。AxManager 宿主本来就是覆盖式安装，不需要先移除模块。**
> 但裸用宿主的覆盖安装会丢掉 `.state`（回滚日志 / 档位 / 守护配置），
> 本仓库因此补了「`updateJson` 更新通道 + 状态镜像回迁」两层，
> 让“直接更新”变成“带着旧账本一起升级”。

---

## 1. 宿主实际怎么做的

核对 AxManager 3.0 源码：

| 步骤 | 位置 | 行为 |
|---|---|---|
| 1 | `manager/src/main/assets/scripts/functions.sh` `install_plugin()` | `rm -rf "$MODPATH"` —— 旧模块目录被删除，包括 `.state/journal.tsv` 与 `profile` |
| 2 | 同上 | `unzip -o "$ZIPFILE"` 到同一路径；`set_perm_recursive`；`source customize.sh` |
| 3 | 同上 | 不执行 `uninstall.sh`（它只在 `remove` 标志时由 Igniter 调用） |
| 4 | 同上 | `touch "$MODPATH"/update` 与 `plugins_update/<id>/update_install` |
| 5 | `reignite/.../Igniter.kt` | 见 `update` 标志 → `stopPlugin` → `startPlugin`（重跑 `post-fs-data.sh` / `service.sh`） |

宿主还提供 `updateJson` 通道：`PluginViewModel.checkUpdate()` 定期拉取
`module.prop` 的 `updateJson`，比较 `versionCode`；大于已安装版本时显示「更新」，
确认 changelog 后下载 `zipUrl` 并走同一个 `install_plugin`。

裸更新的坑：回滚日志被删、档位丢失、守护配置丢失、不会执行 `uninstall.sh`。
结果就是旧设置仍在生效，但新版本提示“没有需要回滚的记录”。

---

## 2. 本仓库的解法

### 2.1 `updateJson` 自动更新通道

`tools/build.mjs` 为每个插件写入：

```text
updateJson=https://raw.githubusercontent.com/abysssnare/Axmanager-modle/main/updates/<id>.json
```

并生成 `updates/<id>.json`：

```json
{
  "version": "2.6.0",
  "versionCode": 27,
  "zipUrl": "https://github.com/abysssnare/Axmanager-modle/releases/download/v2.6.0/<id>.zip",
  "changelog": "https://raw.githubusercontent.com/abysssnare/Axmanager-modle/main/updates/changelog.md"
}
```

同时生成 `updates/index.json` 与 `updates/changelog.md`。地址与版本全部来自
`repo.json` 单一数据源；`tools/verify-updates.mjs` 校验 `updateJson`、
`versionCode`、`zipUrl`、`changelog` 与插件清单一致性，`tools/check.sh` 会调用它。

需要联网检查 Release / raw 文件是否真实可达时，发布前手动执行：

```bash
CHECK_UPDATE_URLS=1 node tools/verify-updates.mjs
```

### 2.1.1 下载测速与「开了节点还是国内速度」

`updates/<id>.json` 的 `zipUrl` 指向 `github.com/releases/download/v<version>/<id>.zip`，
但真正的文件下载会 302 跳转到 `objects.githubusercontent.com` / `release-assets.githubusercontent.com`。
因此「开了节点后下载仍是国内速度」通常不是测速误差，而是：

1. 节点按 APP / UID 分流，未放行 AxManager 或 `com.android.shell`（uid 2000）；
2. 分流规则只匹配 `github.com`，漏掉上述 302 后的 CDN 主机；
3. `settings global http_proxy` 只影响系统 `URLConnection` / `DownloadManager`，
   内置下载器与 shell `wget`/`curl` 默认不读它；VPN 模式则按 UID 路由；
4. DNS / TCP 连接复用旧线路：开节点后建议短暂开关飞行模式或刷新 DoT 再测。

配套插件 **`update_speed_ax`（更新下载测速）** 提供只读诊断：

- 用真实 HTTP 请求（`curl` 或 `wget`）测下载速率并捕获最终 CDN 主机；
  系统无 HTTP 工具时如实显示 `?`，**不拿 ICMP ping 冒充下载速度**；
- 对比国内锚点 `223.5.5.5` 与国外锚点 `1.1.1.1` 的延迟，结合代理 / DNS 状态，
  输出 `国内直连` / `国内·代理未生效` / `国外·代理` 与「节点是否生效于下载」的判定；
- 下载源列表带「国内」「国外」小标签；`updates/sources.json` 给出多源模板，
  默认仅列 GitHub 官方直连（国外），`repo.json` 的 `download.mirrors` 可登记你信任的国内镜像；
- `updates/<id>.json` 保持 `version / versionCode / zipUrl / changelog` 四字段不变，
  兼容 AxManager 的 `updateJson` 解析；`releases/SHA256SUMS.txt` 由构建器生成，供完整性核验与测速目标。

### 2.2 状态镜像：让新版本继承旧账本

宿主删除的是 `$AXERONDIR/plugins/<id>`，不会碰 `$AXERONDIR/ax_state/<id>`。
于是 `common/axcore.sh` 在运行时把可继承状态同步镜像到后者：

- `ax_init` 解析镜像路径：`AX_MIRROR_DIR/<id>` 优先，否则 `$AXERONDIR/ax_state/<id>`
- `ax_mirror_save`：写 `journal.tsv`、`profile`、`guard.conf` 与 `meta`
  （`schema=1` + 版本信息），并显式 `chmod 0700`
- 触发点在 `_ax_journal_add` 与 `ax_profile_save`，守护进程直写日志的路径也能同步
- **刻意不镜像** PID、守护状态机、受限标记、事件、采集快照 —— 这些是瞬时状态，
  更新后由 `service.sh` / `bootstart` 的单实例锁重建
- `ax_mirror_clear`：回滚完成（或卸载）后删掉镜像，避免下次全新安装误判成升级

`common/templates/customize.sh` 在安装期做回迁：

- 有 `meta` 且 `schema=1` → 判定为原地升级，把日志 / 档位 / 用户配置复制回
  `$MODPATH/.state/`，写 `.state/update.info`（from / to / inherited 条数）
- 重复安装保留第一次 `update.info`，不把来源版本覆盖成同一版本
- **不回滚、不重写任何系统设置**，用户当前生效的配置原样保留
- `schema` 不认识 → 拒绝回迁、保留镜像并提示人工补救
- `versionCode` 倒退 → 提示降级风险

`uninstall.sh` 额外清理镜像（支持 `AX_MIRROR_DIR`）；
`service.sh` / `service-daemon.sh` 照常重放档位与拉起守护。

### 2.3 回归保障

`tests/upgrade.sh`（CI 必经）按宿主真实时序模拟：

1. 全新安装 + 应用档位；
2. 删除模块目录，模拟宿主覆盖安装并改版本号；
3. 断言系统状态快照逐字节不变、日志 / 档位 / 配置继承；
4. 新版本一键回滚，断言回到最初状态且镜像清理；
5. `schema` 不认识时拒绝回迁；
6. 静态校验更新清单与 `repo.json` 一致。

---

## 3. 发布下一个版本的 SOP（自动发布）

1. 改 `repo.json` 的 `version` / `versionCode`（单一数据源），同步 `CHANGELOG.md`，
   然后 `node tools/build.mjs` → `bash tools/check.sh` → `node tools/gen-readme.mjs`
   → `node tools/gen-docs.mjs` → 全套测试（含 `bash tests/upgrade.sh`）。
2. 提 PR：PR Check 跑构建与回归，PR Review 自动审查 diff 并发布检查清单；
   两者通过后合并进 `main`。
3. `auto-release.yml` 检测 `main` 的 `versionCode` 是否高于最新 `v*` tag：
   - 是 → 自动打 `v<version>` tag 并调用 `build-release.yml` 创建 Release，
     上传全部 53 个 zip、`SHA256SUMS.txt` 与发布说明；
   - 否或 tag 已存在 → 跳过，重复推送不会重复发布。
4. 因为 `updates/*.json` 与 tag 来自同一次 `main` 提交，
   **不再有「Release 还没建好、用户先看到更新」的竞态窗口**。
5. 可选联网核验：`CHECK_UPDATE_URLS=1 node tools/verify-updates.mjs`。
6. 用户端：AxManager 插件卡片出现「更新」→ 确认 changelog → 自动下载覆盖安装；
   或直接导入新 zip。两者都不需要移除模块，也不需要重新选档位。

> 手动兜底：在 Actions 里运行 `Build & Release` 并填写 `version`，
> 或本地打 tag 推送，仍可单独发布指定版本。

---

## 4. 边界与注意

- 宿主的 `install_plugin` 不比较 `versionCode` 决定是否允许刷入，只比较
  `axeronPlugin ≤ AXERONVER`；所以手动导入旧 zip 也会覆盖，`updateJson` 通道才会比较版本。
- 降级安装会回迁日志但给出警告：若新版本删掉了某类写入的回滚支持，
  该日志条目会被如实报成「无法精确还原」（`_ax_restore_one` 返回 2），不会乱写。
- 回滚日志按插件独立，`updates` 与插件 id 一一对应，不要改已发布插件的 id。
- 换分支、改仓库名或 fork 发版时，只需改 `repo.json` 的 `owner` / `repo` 再重新构建，
  `verify-updates.mjs` 会兜住漂移。
- 状态镜像位于 `$AXERONDIR/ax_state/`，由宿主的 shell 用户持有；
  root 模式与 shell 模式目录不同，互不污染。
