#!/usr/bin/env node
/* ============================================================================
 * pr-size.mjs — PR 体积标签（pr-size-labeler 能力，零外部依赖实现）
 * ----------------------------------------------------------------------------
 * 通过 GitHub API 读取 PR 文件变更统计，按新增+删除行数打 size/* 标签，
 * 并移除过期的旧 size 标签。无需检出 PR 代码，可安全配合 pull_request_target。
 * ========================================================================== */

import { execFileSync } from 'node:child_process';

const REPO = process.env.REPO || `${process.env.GITHUB_REPOSITORY || ''}`;
const PR = process.env.PR_NUMBER;
const TOKEN = process.env.GH_TOKEN;

if (!REPO || !PR || !TOKEN) {
    console.error('缺少 REPO / PR_NUMBER / GH_TOKEN');
    process.exit(1);
}

const gh = (args, input) => execFileSync('gh', args, {
    encoding: 'utf8',
    maxBuffer: 32 * 1024 * 1024,
    ...(input ? { input } : {})
});

// --paginate 会按页多次输出；用逐行 @tsv 收集，避免多页 JSON 数组无法合并
const rows = gh(['api', '--paginate', `repos/${REPO}/pulls/${PR}/files`, '--jq',
    '.[] | [.additions, .deletions] | @tsv'])
    .trim().split('\n').filter(Boolean).map((l) => l.split('\t'));
const fileCount = rows.length;
const additions = rows.reduce((n, r) => n + Number(r[0] || 0), 0);
const deletions = rows.reduce((n, r) => n + Number(r[1] || 0), 0);
const total = additions + deletions;

const SIZE = total < 10 ? 'size/XS' : total < 100 ? 'size/S' : total < 500 ? 'size/M'
    : total < 1500 ? 'size/L' : 'size/XL';

const labels = JSON.parse(gh(['api', `repos/${REPO}/issues/${PR}/labels`, '--jq', '[.[] | .name]']));
const stale = labels.filter((l) => l.startsWith('size/') && l !== SIZE);

for (const l of stale) {
    gh(['api', '--method', 'DELETE', `repos/${REPO}/issues/${PR}/labels/${encodeURIComponent(l)}`]);
}
if (!labels.includes(SIZE)) {
    gh(['api', '--method', 'POST', `repos/${REPO}/issues/${PR}/labels`, '--input', '-'],
        JSON.stringify({ labels: [SIZE] }));
}

console.log(`PR #${PR}: ${fileCount} 个文件，+${additions}/-${deletions}（共 ${total} 行）→ ${SIZE}` +
    (stale.length ? `，移除 ${stale.join(', ')}` : ''));
