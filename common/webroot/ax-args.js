/* ============================================================================
 * ax-args.js — 命令行载荷解析（引号 / 反斜杠感知）
 * ----------------------------------------------------------------------------
 * WebUI 以前用 `payload.split(/\s+/)` 把输入框与列表载荷拆成参数，凡是含空格
 * 的内容都会被截断：
 *   · 自定义 DNS 主机名、代理地址、URL          "https://a/b?c=d e" → 3 段
 *   · 日志过滤关键词                            "WifiService timeout" → 2 参数
 *   · 带空格的应用名 / 备注                     同上
 * 于是插件收到的是被切碎的字符串，表现为「设置了但没生效」。
 *
 * 这里提供与 POSIX shell 相近但不做变量展开的解析：单引号、双引号、反斜杠
 * 转义，未闭合引号取到行尾（宽容处理，避免用户少打一个引号就整条命令失败）。
 * 纯函数、无 DOM 依赖，因此可以直接在 Node 里做单元测试。
 * ========================================================================== */
(function (root) {
    'use strict';

    function split(line) {
        var out = [];
        var buf = '';
        var has = false;          // 当前是否已累积过内容（用于保留 "" 空参数）
        var quote = '';           // 当前引号字符，空表示不在引号内
        var s = String(line == null ? '' : line);

        for (var i = 0; i < s.length; i++) {
            var c = s.charAt(i);

            if (quote) {
                if (c === quote) { quote = ''; continue; }
                if (c === '\\' && i + 1 < s.length) {
                    var n1 = s.charAt(i + 1);
                    // 双引号内仅 \" \\ \$ ` 有转义语义，其余保留反斜杠（路径常见）
                    if (n1 === '"' || n1 === '\\' || n1 === '$' || n1 === '`') {
                        buf += n1; i++; has = true; continue;
                    }
                    buf += c; has = true; continue;
                }
                buf += c; has = true; continue;
            }

            if (c === '"' || c === "'") { quote = c; has = true; continue; }
            if (c === '\\' && i + 1 < s.length) {
                buf += s.charAt(i + 1); i++; has = true; continue;
            }
            if (c === ' ' || c === '\t' || c === '\n' || c === '\r') {
                if (has) { out.push(buf); buf = ''; has = false; }
                continue;
            }
            buf += c; has = true;
        }
        if (has) out.push(buf);
        return out;
    }

    var api = { split: split, shq: shq, escOute: escOute };
    root.AxArgs = api;

    /* POSIX 单引号包裹：内层 shell 拿到的就是一个完整的参数（含空格、$、引号） */
    function shq(s) {
        return "'" + String(s == null ? '' : s).replace(/'/g, "'\\''") + "'";
    }

    /* 外层转义：WebUI 的命令字符串会被宿主交给 `sh -c "…"`，整条命令处在
     * 双引号之内。若不转义，参数里的 $、反引号会被外层 shell 先展开 ——
     * 用户输入 `$(reboot)` 就成了命令注入。这里把会被外层吃掉的四个字符
     * 转义掉，内层 sh 再按单引号还原为字面量。 */
    function escOute(s) {
        return String(s == null ? '' : s)
            .replace(/\\/g, '\\\\')
            .replace(/"/g, '\\"')
            .replace(/\$/g, '\\$')
            .replace(/`/g, '\\`');
    }
    if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof globalThis !== 'undefined' ? globalThis : this);