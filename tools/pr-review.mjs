#!/usr/bin/env node
/* ============================================================================
 * pr-review.mjs — PR 自动审查（供 .github/workflows/pr-review.yml 调用）
 * ----------------------------------------------------------------------------
 * 与 pr-check.yml 的分工：
 *   · pr-check.yml 负责「跑构建与回归」，不通过直接挂 CI；
 *   · pr-review.mjs 负责「读 diff 给出可执行的审查意见」，把问题定位到文件与行，
 *     汇总成一条可更新的 PR 评论；存在阻断项时提交 Request Changes。
 *
 * 审查规则全部来自仓库自身约束（repo.json 单一数据源、写入归属契约、
 * shell 级权限边界、统一 About 页），不引入外部服务或第三方依赖。
 * ========================================================================== */

import { readFileSync, existsSync, readdirSync, statSync, appendFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';

const ROOT = process.cwd();
const read = (p) => readFileSync(p, 'utf8');
const git = (...args) => execFileSync('git', args, { cwd: ROOT, encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 });

const BLOCKING = [];
const WARNINGS = [];
const INFO = [];
const err = (rule, file, msg) => BLOCKING.push({ rule, file, msg });
const warn = (rule, file, msg) => WARNINGS.push({ rule, file, msg });

function changedFiles() {
    const base = process.env.BASE_SHA;
    const head = process.env.HEAD_SHA;
    const range = base && head ? `${base}...${head}` : 'HEAD~1...HEAD';
    return git('diff', '--name-only', '--diff-filter=ACMR', range)
        .split('\n').map((s) => s.trim()).filter(Boolean);
}

function addedLines(file) {
    const base = process.env.BASE_SHA;
    const head = process.env.HEAD_SHA;
    const range = base && head ? `${base}...${head}` : 'HEAD~1...HEAD';
    let diff;
    try {
        diff = git('diff', '--unified=0', '--no-color', range, '--', file);
    } catch {
        return [];
    }
    const out = [];
    let line = 0;
    for (const l of diff.split('\n')) {
        const h = /^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(l);
        if (h) { line = Number(h[1]) - 1; continue; }
        if (l.startsWith('+++') || l.startsWith('---')) continue;
        if (l.startsWith('+')) out.push({ line: ++line, text: l.slice(1) });
        else if (l.startsWith(' ')) line++;
    }
    return out;
}

const files = changedFiles();
const repo = JSON.parse(read('repo.json'));
const repoUrl = `https://github.com/${repo.owner}/${repo.repo}`;
const allPlugins = readdirSync('plugins')
    .filter((d) => statSync(`plugins/${d}`).isDirectory())
    .filter((d) => existsSync(`plugins/${d}/plugin.json`))
    .sort();

/* ------------------------------------------------------------------ 规则 */
// 1. 版本单一数据源
const repoChanged = files.includes('repo.json');
if (repoChanged) {
    const oldRaw = (() => {
        const base = process.env.BASE_SHA;
        if (!base) return null;
        try { return git('show', `${base}:repo.json`); } catch { return null; }
    })();
    const old = oldRaw ? JSON.parse(oldRaw) : null;
    if (old && old.version === repo.version && old.versionCode === repo.versionCode) {
        warn('version-unchanged', 'repo.json', 'repo.json 被修改但 version / versionCode 未变化，不会触发原地更新推送');
    }
    for (const id of allPlugins) {
        const cfg = JSON.parse(read(`plugins/${id}/plugin.json`));
        if (cfg.version !== repo.version || cfg.versionCode !== repo.versionCode) {
            err('version-drift', `plugins/${id}/plugin.json`,
                `版本 ${cfg.version}/${cfg.versionCode} 与 repo.json 的 ${repo.version}/${repo.versionCode} 不一致`);
        }
    }
    const versionBumped = old && (old.version !== repo.version || old.versionCode !== repo.versionCode);
    if (!files.includes('CHANGELOG.md')) {
        const msg = '版本变更必须同步更新 CHANGELOG.md（每次发布都要有新增/变更说明）';
        versionBumped ? err('changelog', 'CHANGELOG.md', msg) : warn('changelog', 'CHANGELOG.md', msg);
    }
    if (!files.includes('updates/index.json')) warn('update-manifest', 'updates/index.json', '版本变更建议同步重建 updates/ 更新清单');
} else {
    const changedPluginJson = files.filter((f) => /^plugins\/[^/]+\/plugin\.json$/.test(f));
    for (const f of changedPluginJson) {
        const cfg = JSON.parse(read(f));
        if (cfg.version !== repo.version || cfg.versionCode !== repo.versionCode) {
            err('version-drift', f,
                `plugin.json 版本与 repo.json 不一致；如要发版请同时升级 repo.json 并重建全部产物`);
        }
    }
}

// 2. 插件源码 / 元数据规范
for (const f of files) {
    const m = /^plugins\/([^/]+)\/(plugin\.json|api\.sh)$/.exec(f);
    if (!m) continue;
    const [, id, kind] = m;
    if (!existsSync(`plugins/${id}/plugin.json`) || !existsSync(`plugins/${id}/api.sh`)) {
        err('plugin-pair', f, `插件 ${id} 必须同时包含 plugin.json 与 api.sh`);
        continue;
    }
    const cfg = JSON.parse(read(`plugins/${id}/plugin.json`));
    const api = read(`plugins/${id}/api.sh`);
    if (cfg.id !== id) err('plugin-id', f, `plugin.json 的 id "${cfg.id}" 与目录名 "${id}" 不一致`);
    if (kind === 'api.sh') {
        if (!api.includes('ax_init "$MODDIR"')) warn('plugin-init', f, '缺少 ax_init "$MODDIR"，状态镜像与回滚日志可能未初始化');
        if (!api.includes('scripts/dispatch.sh')) warn('plugin-dispatch', f, '缺少 dispatch.sh 引入，WebUI 动词无法分发');
    }
    if (!Array.isArray(cfg.writes) && cfg.writes !== undefined) {
        err('writes-format', f, 'writes 必须是数组');
    }
}

// 3. 新增代码的危险模式与单一数据源检查
const PATTERNS = [
    { re: /(^|[^#])\bsettings\s+(put|delete)\s+/, rule: 'raw-settings', msg: '绕过回滚日志的裸 settings 写入，必须改用 ax_set / ax_unset' },
    { re: /\beval\s+/, rule: 'eval', msg: '禁止使用 eval；用 case 分支或显式参数处理' },
    { re: /\brm\s+-rf\s+\/(?!data\/local\/tmp)/, rule: 'rm-root', msg: '存在危险的 rm -rf 绝对路径' },
    { re: /\bcurl\b[^|]*\|\s*(sh|bash)/, rule: 'pipe-shell', msg: '禁止通过管道直接执行远程脚本' },
    { re: /\bchmod\s+777\b/, rule: 'chmod-777', msg: '禁止放宽到 777 权限' },
    { re: /AceGuru-mjh\/Axmanager-modle/, rule: 'wrong-repo', msg: '出现旧 fork 仓库地址，必须使用 repo.json 的单一数据源' }
];

for (const f of files) {
    if (!/\.(sh|json|html|js|css|md|yml)$/.test(f)) continue;
    if (f === 'tools/ownership-baseline.json' || f === 'CHANGELOG.md') continue;
    for (const { line, text } of addedLines(f)) {
        if (/^\s*#/.test(text)) continue;
        for (const p of PATTERNS) {
            if (p.re.test(text)) err(p.rule, `${f}:${line}`, p.msg);
        }
    }
}

// 4. 统一 About 页（开发者 GitHub 与仓库地址）不被破坏
if (files.includes('common/webroot/ax-ui.js')) {
    const js = read('common/webroot/ax-ui.js');
    if (!js.includes('开发者与仓库') || !js.includes('repoUrl') || !js.includes('developer')) {
        err('about-developer', 'common/webroot/ax-ui.js', '统一 About 页必须保留开发者 GitHub 链接与仓库地址入口');
    }
}
if (files.includes('repo.json')) {
    if (!repo.developer?.url || !repo.developer?.github) {
        err('developer-config', 'repo.json', '缺少 developer.github / developer.url');
    }
}

// 5. 仓库地址单一数据源（README 中允许生成的历史替换文案，不做全量扫描）
const badRepoRefs = files.filter((f) => f.endsWith('.json') || f.endsWith('.sh'))
    .filter((f) => !f.startsWith('tools/ownership-baseline.json'))
    .filter((f) => read(f).includes('AceGuru-mjh/'));
for (const f of badRepoRefs) err('wrong-repo', f, `引用了旧仓库地址，应为 ${repoUrl}`);

// 6. Danger 风格协作规则：PR 描述与体积
const pr = process.env.PR_NUMBER;
if (pr && process.env.GH_TOKEN) {
    try {
        const body = JSON.parse(execFileSync('gh', [
            'api', `repos/${repo.owner}/${repo.repo}/pulls/${pr}`, '--jq', '.body'
        ], { encoding: 'utf8' })) || '';
        if (body.trim().length < 20) {
            warn('pr-description', 'PR', 'PR 描述过短，建议说明改动目的与验证方式');
        }
    } catch (e) {
        console.warn('读取 PR 描述失败：', e.message);
    }
}
const diffStat = (() => {
    const base = process.env.BASE_SHA;
    const head = process.env.HEAD_SHA;
    if (!base || !head) return '';
    try { return git('diff', '--shortstat', `${base}...${head}`).trim(); } catch { return ''; }
})();
const changed = /(\d+) insertions/.exec(diffStat);
const deleted = /(\d+) deletions/.exec(diffStat);
const linesChanged = Number(changed?.[1] || 0) + Number(deleted?.[1] || 0);
if (linesChanged > 1500) {
    INFO.push(`PR 变更 ${linesChanged} 行，体积较大，建议拆分以便审查（size/* 标签已同步标记）`);
}

// 7. 输出 PR 评论
const marker = '<!-- ax-pr-review -->';
const hasToken = !!process.env.GH_TOKEN && !!pr;
const body = [
    marker,
    '### 🤖 自动 PR 审查',
    '',
    BLOCKING.length ? `**阻断项 ${BLOCKING.length}** · 提醒 ${WARNINGS.length}` : `✅ 无阻断项 · 提醒 ${WARNINGS.length}`,
    '',
    BLOCKING.length ? '#### 阻断项（需修复）' : '',
    ...BLOCKING.map((x) => `- **${x.rule}** \`${x.file}\` — ${x.msg}`),
    BLOCKING.length ? '' : '',
    WARNINGS.length ? '#### 提醒' : '',
    ...WARNINGS.map((x) => `- **${x.rule}** \`${x.file}\` — ${x.msg}`),
    INFO.length ? '#### 提示' : '',
    ...INFO.map((x) => `- ${x}`),
    '',
    `> 审查范围：${files.length} 个变更文件 · ${allPlugins.length} 个插件 · 版本 ${repo.version}/${repo.versionCode}`,
    ''
].filter((s) => s !== undefined).join('\n');

if (process.env.GITHUB_STEP_SUMMARY) {
    appendFileSync(process.env.GITHUB_STEP_SUMMARY, body.replace(marker, '') + '\n');
}

console.log(body.replace(marker, ''));

if (hasToken) {
    const api = (path, method, payload) => execFileSync('gh', [
        'api', '--method', method, `repos/${repo.owner}/${repo.repo}/${path}`,
        '--input', '-'
    ], { input: JSON.stringify(payload), encoding: 'utf8' });

    let existingId = null;
    try {
        const comments = JSON.parse(execFileSync('gh', [
            'api', `repos/${repo.owner}/${repo.repo}/issues/${pr}/comments?per_page=100`
        ], { encoding: 'utf8' }));
        const mine = comments.find((c) => c.body && c.body.includes(marker));
        if (mine) existingId = mine.id;
    } catch (e) {
        console.warn('读取已有审查评论失败：', e.message);
    }

    if (existingId) {
        api(`issues/comments/${existingId}`, 'PATCH', { body });
    } else {
        api(`issues/${pr}/comments`, 'POST', { body });
    }

    // 只在阻断项出现时提交 Request Changes；不自动 Approve，人工审查仍必需
    if (BLOCKING.length) {
        try {
            api(`pulls/${pr}/reviews`, 'POST', { event: 'REQUEST_CHANGES', body: '自动审查发现阻断项，请查看上方检查清单。' });
        } catch (e) {
            console.warn('提交 Request Changes 失败（可能无权限或重复提交）：', e.message);
        }
    }
}

if (BLOCKING.length) process.exit(1);
