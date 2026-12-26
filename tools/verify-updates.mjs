#!/usr/bin/env node
/* ============================================================================
 * verify-updates.mjs — 原地更新清单静态校验
 * ----------------------------------------------------------------------------
 * 校验 module.prop 的 updateJson、updates/<id>.json、updates/index.json
 * 与 repo.json 是否一致。默认只做静态检查；设置 CHECK_UPDATE_URLS=1 后
 * 额外对 zipUrl / changelog 做 HEAD 可达性检查（发布前手动执行）。
 * ========================================================================== */
import { readFileSync, existsSync, readdirSync, statSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const cfg = JSON.parse(readFileSync(join(ROOT, 'repo.json'), 'utf8'));
const repoUrl = `https://github.com/${cfg.owner}/${cfg.repo}`;
const rawBase = `https://raw.githubusercontent.com/${cfg.owner}/${cfg.repo}/main`;
const errors = [];

const fail = (msg) => errors.push(msg);
const readJson = (p) => JSON.parse(readFileSync(p, 'utf8'));
const prop = (p, key) => {
    const line = readFileSync(p, 'utf8').split(/\r?\n/).find((l) => l.startsWith(`${key}=`));
    return line ? line.slice(key.length + 1) : '';
};

const ids = readdirSync(join(ROOT, 'plugins'))
    .filter((d) => statSync(join(ROOT, 'plugins', d)).isDirectory())
    .filter((d) => existsSync(join(ROOT, 'plugins', d, 'plugin.json')))
    .sort();

const indexPath = join(ROOT, 'updates', 'index.json');
if (!existsSync(indexPath)) {
    fail('缺少 updates/index.json');
} else {
    const idx = readJson(indexPath);
    if (idx.version !== cfg.version) fail(`updates/index.json version=${idx.version}，期望 ${cfg.version}`);
    if (idx.versionCode !== cfg.versionCode) fail(`updates/index.json versionCode=${idx.versionCode}，期望 ${cfg.versionCode}`);
    if (idx.updateJsonBase !== `${rawBase}/updates`) fail(`updates/index.json updateJsonBase=${idx.updateJsonBase}`);
    const listed = (idx.plugins || []).map((p) => p.id).sort();
    if (JSON.stringify(listed) !== JSON.stringify(ids)) {
        fail(`updates/index.json 插件列表与 plugins/ 不一致（${listed.length} vs ${ids.length}）`);
    }
}

const urls = new Set();
for (const id of ids) {
    const distProp = join(ROOT, 'dist', id, 'module.prop');
    const updatePath = join(ROOT, 'updates', `${id}.json`);
    if (!existsSync(distProp)) {
        fail(`缺少 dist/${id}/module.prop，请先运行 node tools/build.mjs`);
        continue;
    }
    const expectedUpdateJson = `${rawBase}/updates/${id}.json`;
    if (prop(distProp, 'updateJson') !== expectedUpdateJson) {
        fail(`${id}: module.prop updateJson 不是 ${expectedUpdateJson}`);
    }
    if (prop(distProp, 'version') !== cfg.version || prop(distProp, 'versionCode') !== String(cfg.versionCode)) {
        fail(`${id}: module.prop 版本与 repo.json 不一致`);
    }
    if (!existsSync(updatePath)) {
        fail(`缺少 updates/${id}.json`);
        continue;
    }
    const u = readJson(updatePath);
    if (u.version !== cfg.version) fail(`${id}: updates JSON version=${u.version}，期望 ${cfg.version}`);
    if (u.versionCode !== cfg.versionCode) fail(`${id}: updates JSON versionCode=${u.versionCode}，期望 ${cfg.versionCode}`);
    const expectedZip = `${repoUrl}/releases/download/v${cfg.version}/${id}.zip`;
    const expectedLog = `${rawBase}/updates/changelog.md`;
    if (u.zipUrl !== expectedZip) fail(`${id}: zipUrl=${u.zipUrl}，期望 ${expectedZip}`);
    if (u.changelog !== expectedLog) fail(`${id}: changelog=${u.changelog}，期望 ${expectedLog}`);
    if (!existsSync(join(ROOT, 'releases', `${id}.zip`))) fail(`${id}: 缺少 releases/${id}.zip`);
    urls.add(expectedZip);
}
urls.add(`${rawBase}/updates/changelog.md`);

// 下载源目录与校验和清单（不进入 updateJson 四字段契约）
const sourcesPath = join(ROOT, 'updates', 'sources.json');
if (!existsSync(sourcesPath)) {
    fail('缺少 updates/sources.json');
} else {
    const s = readJson(sourcesPath);
    if (s.version !== cfg.version || s.versionCode !== cfg.versionCode) {
        fail('updates/sources.json 版本与 repo.json 不一致');
    }
    if (!s.sources?.length || s.sources[0].region !== cfg.download.region ||
        !s.sources[0].urlTemplate.startsWith(`${repoUrl}/releases/download/v${cfg.version}/`)) {
        fail('updates/sources.json 缺少 GitHub 直连源或国内/国外标签不一致');
    }
    if ((s.probeTargets || []).length < 2) fail('updates/sources.json 缺少 HTTP 测速目标');
}
const sumsPath = join(ROOT, 'releases', 'SHA256SUMS.txt');
if (!existsSync(sumsPath) || readFileSync(sumsPath, 'utf8').trim().split('\n').length !== ids.length) {
    fail('releases/SHA256SUMS.txt 缺失或条目数与插件数不一致');
}

if (errors.length) {
    errors.forEach((e) => console.error(`✖ ${e}`));
    process.exit(1);
}

if (process.env.CHECK_UPDATE_URLS === '1' && typeof fetch === 'function') {
    for (const url of urls) {
        try {
            const res = await fetch(url, { method: 'HEAD' });
            if (!res.ok) fail(`HEAD ${res.status} ${url}`);
        } catch (e) {
            fail(`HEAD 失败 ${url}: ${e.message}`);
        }
    }
    if (errors.length) {
        errors.forEach((e) => console.error(`✖ ${e}`));
        process.exit(1);
    }
}

console.log(`✔ 更新清单校验通过：${ids.length} 个插件 · v${cfg.version}/${cfg.versionCode}`);
