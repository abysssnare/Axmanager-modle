#!/usr/bin/env node
/* ============================================================================
 * tests/ui-cmd.cjs — WebUI 命令构造的端到端校验
 * ----------------------------------------------------------------------------
 * WebUI 把命令字符串交给宿主，宿主是在 `sh -c "…"`（双引号内）执行的。
 * 参数里含 `$(…)`、反引号、双引号、单引号、反斜杠时，如果没有为外层双引号
 * 语境转义，就会被外层 shell 先展开 —— 用户输入 `$(reboot)` 等于执行命令。
 * 本用例真的起两个 shell 层（模拟宿主 + 插件 api.sh），核对插件收到的是
 * 逐字原样的一串参数。
 * ========================================================================== */
const { spawnSync } = require('node:child_process');
const { join } = require('node:path');
const { shq, escOute } = require('../common/webroot/ax-args.js');

const STUB = join(__dirname, 'mock', 'echo-args.sh');
const VERB = 'apply';

let pass = 0;
const bad = [];

function check(name, args, want) {
    // 与 ax-ui.js 的 call() 同构：sh <脚本> <verb> <参数…>
    let cmd = 'sh ' + shq(STUB) + ' ' + shq(VERB);
    for (const a of args) cmd += ' ' + shq(a);

    // 宿主层：sh -c "…"（双引号语境），内层再 sh -c 一次即为真实执行
    const hoist = 'sh -c "' + escOute(cmd) + '"';
    const r = spawnSync('sh', ['-c', hoist], { encoding: 'utf8' });

    const got = (r.stdout || '').replace(/\n$/, '').split('\n');
    const exp = [VERB, ...want].map((s) => `[${s}]`);
    if (r.status === 0 && JSON.stringify(got) === JSON.stringify(exp)) {
        pass++;
    } else {
        bad.push(`${name}\n    送出: ${JSON.stringify(args)}\n    期望: ${JSON.stringify(exp)}\n    实际: ${JSON.stringify(got)}\n    码: ${r.status} ${r.stderr}`);
    }
}

check('普通参数', ['balanced', '1'], ['balanced', '1']);
check('含空格', ['night mode', 'a b'], ['night mode', 'a b']);
check('命令替换不得执行', ['$(reboot)'], ['$(reboot)']);
check('反引号不得执行', ['`reboot`'], ['`reboot`']);
check('美元变量不得展开', ['$AXERONDIR', 'a$b'], ['$AXERONDIR', 'a$b']);
check('双引号保持字面', ['a"b', 'say "hi"'], ['a"b', 'say "hi"']);
check('单引号保持字面', ["it's", "a'b'c"], ["it's", "a'b'c"]);
check('反斜杠保持字面', ['C:\\a b', 'a\\b'], ['C:\\a b', 'a\\b']);
check('分号与管道不得分隔命令', ['a;reboot', 'x|y'], ['a;reboot', 'x|y']);
check('中文含空格', ['夜间 模式'], ['夜间 模式']);

if (bad.length) {
    console.error(`✖ 命令构造失败 ${bad.length} 项：`);
    bad.forEach((b) => console.error('  · ' + b));
    process.exit(1);
}
console.log(`✔ 命令构造通过：${pass} 项（双层 sh，参数逐字原样）`);