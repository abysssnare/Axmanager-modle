#!/usr/bin/env node
/* ============================================================================
 * tests/ui-args.cjs — WebUI 参数解析单元测试
 * 守住「含空格的载荷不再被截断」这条修复：DNS 主机名、代理地址、URL、
 * 日志关键词都可能带空格或引号。
 * ========================================================================== */
const { split } = require('../common/webroot/ax-args.js');

let pass = 0;
const bad = [];

function eq(name, input, want) {
    const got = split(input);
    if (JSON.stringify(got) === JSON.stringify(want)) {
        pass++;
    } else {
        bad.push(`${name}\n    输入: ${JSON.stringify(input)}\n    期望: ${JSON.stringify(want)}\n    实际: ${JSON.stringify(got)}`);
    }
}

eq('普通两段', 'apply balanced', ['apply', 'balanced']);
eq('多余空白', '   apply    balanced  ', ['apply', 'balanced']);
eq('双引号含空格', 'set "hello world"', ['set', 'hello world']);
eq('单引号含空格', "set 'a b c'", ['set', 'a b c']);
eq('双引号内的转义引号', 'say "he said \\"hi\\""', ['say', 'he said "hi"']);
eq('URL 作为单参数', 'proxy "https://h/p?a=1&b=2" on', ['proxy', 'https://h/p?a=1&b=2', 'on']);
eq('空引号保留空参数', 'cmd "" x', ['cmd', '', 'x']);
eq('反斜杠转义空格', 'a\\ b c', ['a b', 'c']);
eq('未闭合引号取到行尾', 'set "abc', ['set', 'abc']);
eq('空输入', '   ', []);
eq('制表符与换行', 'a\tb\nc', ['a', 'b', 'c']);
eq('Windows 路径保留反斜杠', 'push "C:\\\\Users\\\\a b"', ['push', 'C:\\Users\\a b']);
eq('中文含空格', 'note "夜间 模式"', ['note', '夜间 模式']);
eq('连续引号拼接', 'a"b c"d', ['ab cd']);

if (bad.length) {
    console.error(`✖ 参数解析失败 ${bad.length} 项：`);
    bad.forEach((b) => console.error('  · ' + b));
    process.exit(1);
}
console.log(`✔ 参数解析通过：${pass} 项`);