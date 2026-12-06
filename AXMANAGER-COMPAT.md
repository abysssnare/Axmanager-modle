# 与 AxManager 宿主的对接事实

本文件记录对宿主工程 [`fahrez182/AxManager`](https://github.com/fahrez182/AxManager)
（Axeron 管理器，3.0 线）源码与随包文档的核对结果。凡是「我们以为」与「宿主实际」
不一致的地方，以这里为准；本文写的是**事实**，不是愿望。

## 1. 运行身份

| 项 | 值 |
|---|---|
| 启动方式 | 无线调试 / 电脑 adb / 另一台手机 OTG / 已 root 设备可选 shell 模式 |
| 非 root 身份 | `uid 2000 (shell)`；root 模式为 `uid 0`，同一套脚本换权限跑 |
| 我们的写法 | 全部只调用 `settings` / `cmd` / `pm` / `am` / `appops` / `device_config` / `dumpsys` / `wm`，不写 `/sys`、`/proc/sys`、`/system` |

结论：本仓库「免 root」的前提成立；但**不能** `chown`、不能改 SELinux 标签、不能写
`/sys/devices/system/cpu/**`。README 中所有声称「改调速器」「改频率上下限」的话都必须
收回 —— 我们只用 `cmd power` / `cmd thermalservice` 这类 shell 侧接口。

## 2. 安装与目录

- 插件装进 **`$AXERONDIR/plugins/<id>`**，不是 `/data/adb/modules`：
  - root 模式 `$AXERONDIR` = `/data/adb/axeron`
  - shell 模式 `$AXERONDIR` = `/data/user_de/0/com.android.shell/axeron`
- 插件包（zip）内**不得有顶层目录**，`module.prop` 必须在根部，否则安装器
  `unzip module.prop` 找不到即 abort。
- `module.prop` 字段：`id` / `name` / `version` / `versionCode` / `author` /
  `description` / `axeronPlugin`。全部单行。
  - `id` 必须匹配 `^[a-zA-Z][a-zA-Z0-9._-]+$`，且与目录名一致，否则 `rm -rf` 会指错地方。
  - `axeronPlugin` 非数字直接 abort；`axeronPlugin > $AXERONVER` 也会 abort
    （`[ "$MODPLUGIN" -gt "$AXERONVER" ]`）。本仓库现填 `1`，即对任何版本都不设门槛。
- 安装期会 `source customize.sh`，其中可用 `ui_print`、`abort`、`set_perm`、
  `set_perm_recursive`；`chown` 是 best-effort（shell 改不了属主，失败不致命）。
- `disable` / `remove` 是标志文件：存在即禁用 / 下次启动移除。

## 3. 运行时

- 所有插件脚本都跑在 **BusyBox `ash`（Standalone Mode）** 下：`ls`、`grep`、`awk`、
  `sed` 都直接用 BusyBox applet，不受 `PATH` 影响。所以：
  - **`IFS='\t'` 是字面量「反斜杠 + t」**，不是制表符 —— 本仓库此前用它拆日志，
    在真机上必然把字段拆碎。已改为真实制表符 + `awk -F'\t'`。
  - `grep` 是 BusyBox grep，BRE 里的 `\t` 不可靠；匹配制表符要写真实制表符或 `[[:space:]]`。
- 环境变量（脚本与 WebUI 命令都能拿到）：`AXERON=true`、`AXERONVER`（如 `30000`）、
  `AXERONDIR`、`AXERONBIN=$AXERONDIR/bin`、`AXERONXBIN=$AXERONDIR/xbin`、
  `TMPDIR=$AXERONDIR/cache`、`AXERONLIB`、`HOSTNAME=axeron`。
- 插件启动的每个进程带 `AXERON_PLUGIN=<id>`；禁用 / 更新 / 移除时按此标记杀进程树。
  **不要清掉或覆写这个变量**，否则宿主找不到进程。本仓库的监控守护进程由
  `service.sh` 派生，天然继承该标记，无需额外处理。
- 生命周期：`post-fs-data.sh`（每次开机一次，最长 40 秒，输出到
  `$AXERONDIR/logs/<id>.post-fs-data.log`）→ `service.sh`（`BOOT_COMPLETED` 的
  late_start 阶段，常驻）→ `action.sh`（用户点「操作」按钮）→ `uninstall.sh`。
- 因此 `service.sh` 里「等 `sys.boot_completed` 再 sleep 12」是多余的：它本来就在
  开机完成后才被调用。已把等待上限收到 10 秒、去掉固定 12 秒 sleep。

## 4. WebUI

- 页面在 `webroot/` 下，以 `ax://plugin.local/index.html` 提供；**`webroot` 之外的文件不可加载**。
- JS 侧注入两个对象：
  - `ksu`：KernelSU 兼容 API。`ksu.exec(cmd)` 同步阻塞返回 stdout；
    `ksu.exec(cmd, optionsJson, callbackName)` 异步，回调 `(errno, stdout, stderr)`；
    `ksu.spawn(...)` 流式；`ksu.moduleInfo()` 返回含 `moduleDir` 的 JSON；
    `ksu.toast` / `fullScreen` / `listPackages` / `getPackagesIcons` 等。
  - `Axeron`：AxManager 自有。`exec(cmd, options)` 同步返回
    `{errno, stdout, stderr}` 的 JSON 串；三参数形式为异步。
- **命令字符串会被宿主交给 `sh -c "…"`，整条命令处在双引号里。** 所以：
  - 每个参数必须先用单引号包住（`'\''` 转义内部单引号）；
  - 整条命令还要再为外层双引号转义 `\` `"` `$` `` ` ``，否则用户输入
    `$(reboot)` 会被外层 shell 先展开 —— 这是命令注入，不是理论风险。
  - 本仓库已在 `ax-args.js` 提供 `shq()` 与 `escOute()`，并有 10 项双层 sh 端到端用例。
- 页面 JS 调用会**阻塞**；能用回调形式就用回调形式。本仓库的 `exec()` 启动时用一条
  `:` 探测宿主是否支持回调（2 秒内回调即认定异步），拿不到就退回同步，避免整页卡死。
- CSP：跨站 `<iframe>` 与 `<form>` 被禁；脚本、样式、图片可跨站加载，因此 WebUI
  不要把不可信文本塞进 `innerHTML`。
- 已 root 与 shell 模式各有一套目录，切换模式不会互相污染。

## 5. 本仓库据此做的修正

| 原先 | 现在 |
|---|---|
| 文档写 `/data/adb/modules` | 改为 `$AXERONDIR/plugins/<id>`，并注明两种模式的实际路径 |
| `module.prop` 拼写混用 | 统一 `module.prop`（宿主只认这个文件名） |
| `service.sh` 固定等 72 秒 | 上限 10 秒，且说明它本来就在开机完成后被调用 |
| WebUI 只做单引号包裹 | 增加外层双引号转义，杜绝 `$(…)` 注入 |
| `IFS='\t'` 拆日志 | 真实制表符；文档写明 BusyBox ash 下 `\t` 是字面量 |
| 未声明宿主能力边界 | 本文 + `COMPATIBILITY.md` 的能力矩阵 |

## 6. 仍未验证

- 以上结论来自宿主源码与随包文档的静态核对，**没有在真机上跑过**。
- `am get-current-user` 在多用户 / 工作资料下的返回未实测。
- BusyBox ash 对 `set -o pipefail`、`local` 的具体支持未逐条实测；本仓库脚本已避开。