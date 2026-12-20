#!/usr/bin/env node
/* ============================================================================
 * gen-docs.mjs — 由 repo.json + plugins 下的 plugin.json 生成 Pages 文档索引
 * ----------------------------------------------------------------------------
 * 保持 docs/index.html 的静态可读性（无 JS 也能浏览），同时避免手工维护
 * 47 个插件时出现版本、数量、分类与下载链接漂移。
 * ========================================================================== */

import { readFileSync, writeFileSync, readdirSync, statSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const PLUGINS = join(ROOT, 'plugins');
const DOCS = join(ROOT, 'docs');
const HTML = join(DOCS, 'index.html');
const DATA = join(DOCS, 'assets', 'data.js');

const repo = JSON.parse(readFileSync(join(ROOT, 'repo.json'), 'utf8'));
const tag = process.env.RELEASE_TAG || `v${repo.version}`;
const base = `https://github.com/${repo.owner}/${repo.repo}/releases/download/${tag}`;
const order = ['系统调优', '网络优化', '显示与音频', '应用管理', '系统工具', '扩展插件', '新增玩法'];
const meta = {
  '系统调优': ['System Tuning', '调度、温控、内存与续航，用官方 shell 级接口替代无效的伪属性写入。'],
  '网络优化': ['Network', '蜂窝信号、制式、运营商、场景、诊断与代理稳定的完整链路。'],
  '显示与音频': ['Display & Audio', '刷新率、色温、灰度、音量与声道，一切改动均可回读。'],
  '应用管理': ['Applications', '导出、备份、冻结与通知管控，关键系统组件受保护名单约束。'],
  '系统工具': ['System Tools', '截图、日志、仪表盘、OTA 开关与游戏环境准备。'],
  '扩展插件': ['Extensions', '待机分组、广告拦截、AOT 编译与界面微调的组合玩法。'],
  '新增玩法': ['New Playground', 'appops 单项授权、简易自动化、只读信息与流量统计。']
};

const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const items = [];
for (const dir of readdirSync(PLUGINS)) {
  const p = join(PLUGINS, dir);
  if (!statSync(p).isDirectory()) continue;
  const f = join(p, 'plugin.json');
  if (!existsSync(f)) continue;
  const cfg = JSON.parse(readFileSync(f, 'utf8'));
  if (cfg.id !== dir) throw new Error(`${dir}: plugin.json id 不一致`);
  items.push({
    id: cfg.id,
    name: cfg.name || cfg.id,
    category: cfg.category || '其它',
    summary: cfg.summary || cfg.description || '',
    subtitle: cfg.subtitle || '',
    chips: cfg.chips || [],
    accent: cfg.accent || '#818cf8',
    version: repo.version
  });
}
items.sort((a, b) => a.id.localeCompare(b.id));

const groups = new Map();
for (const it of items) {
  if (!groups.has(it.category)) groups.set(it.category, []);
  groups.get(it.category).push(it);
}
const cats = [...groups.keys()].sort((a, b) => {
  const ia = order.indexOf(a), ib = order.indexOf(b);
  return (ia < 0 ? 999 : ia) - (ib < 0 ? 999 : ib) || a.localeCompare(b);
});

const data = {
  version: tag,
  count: items.length,
  categories: cats.map((name) => ({ name, en: meta[name]?.[0] || 'More', intro: meta[name]?.[1] || '', count: groups.get(name).length })),
  plugins: items
};
writeFileSync(DATA, `/* Generated from plugins/*/plugin.json — do not edit by hand. */\nwindow.AX_DATA = ${JSON.stringify(data, null, 2)};\n`);

const rows = [];
cats.forEach((cat, ci) => {
  const list = groups.get(cat);
  const [en, intro] = meta[cat] || ['More', ''];
  rows.push(`      <article class="cat-group" data-cat="${esc(cat)}" id="cat-${ci + 1}">`);
  rows.push('        <header class="cat-head">');
  rows.push(`          <span class="cat-num">${String(ci + 1).padStart(2, '0')}</span>`);
  rows.push(`          <div class="cat-title"><h3>${esc(cat)} <span class="cat-en">${esc(en)}</span></h3><p>${esc(intro)}</p></div>`);
  rows.push(`          <span class="cat-count">${String(list.length).padStart(2, '0')} / ${items.length}</span>`);
  rows.push('        </header>');
  rows.push('        <div class="rows">');
  list.forEach((it, ri) => {
    const chips = it.chips.slice(0, 4);
    const search = [it.id, it.name, it.category, it.summary, it.subtitle, ...chips].join(' ').toLowerCase();
    rows.push(`          <a class="row" data-cat="${esc(it.category)}" data-search="${esc(search)}" href="${base}/${it.id}.zip" target="_blank" rel="noopener" aria-label="下载 ${it.id}.zip">`);
    rows.push(`            <span class="row-idx">${String(ci + 1).padStart(2, '0')}.${String(ri + 1).padStart(2, '0')}</span>`);
    rows.push(`            <span class="row-name"><span class="row-dot" style="--dot:${esc(it.accent)}"></span><b>${it.id}</b><small>${esc(it.name)}</small></span>`);
    rows.push(`            <span class="row-sum">${esc(it.summary)}</span>`);
    rows.push(`            <span class="row-chips">${chips.map(esc).join(' <span class="chip-sep">·</span> ')}</span>`);
    rows.push('            <span class="row-arrow" aria-hidden="true">↗</span>');
    rows.push('          </a>');
  });
  rows.push('        </div>');
  rows.push('      </article>');
});

let html = readFileSync(HTML, 'utf8');
const swap = (name, body) => {
  const re = new RegExp(`<!-- ${name}:START -->[\\s\\S]*?<!-- ${name}:END -->`);
  if (!re.test(html)) throw new Error(`docs/index.html 缺少 ${name} 标记`);
  html = html.replace(re, `<!-- ${name}:START -->\n${body}\n  <!-- ${name}:END -->`);
};
swap('INDEX', rows.join('\n'));

const c = repo.community;
const community = `  <section id="community" class="section wrap" aria-labelledby="community-title">
    <div class="sec-head">
      <div class="sec-kicker"><span>05</span><span class="sec-line"></span><span>COMMUNITY</span></div>
      <h2 id="community-title">加入社区，<br><em>一起把工具做好。</em></h2>
      <p class="sec-intro">问题反馈、玩法分享与版本通知，都可以在下面找到我们。</p>
    </div>
    <div class="community-grid">
      <a class="community-card qq" href="${esc(c.qqGroup)}" target="_blank" rel="noopener">
        <span class="community-mark">QQ</span>
        <span class="community-copy"><strong>${esc(c.qqLabel)}</strong><small>【技术交流群】 · 问题反馈 / 玩法分享 / 版本通知</small></span>
        <span class="community-arrow">↗</span>
      </a>
      <a class="community-card ks" href="${esc(c.kuaishouUrl)}" target="_blank" rel="noopener">
        <img src="assets/kuaishou-qr.png" alt="快手创作者二维码">
        <span class="community-copy"><strong>关注创作者快手</strong><small>点击查看二维码 · 快手号 ${esc(c.kuaishouId)}</small></span>
        <span class="community-arrow">↗</span>
      </a>
    </div>
  </section>`;
swap('COMMUNITY', community);

html = html
  .replace(/content="\d+ 个免 Root/g, `content="${items.length} 个免 Root`)
  .replace(/VERSION \d+\.\d+\.\d+/g, `VERSION ${repo.version}`)
  .replace(/当前版本 v\d+\.\d+\.\d+/g, `当前版本 ${tag}`)
  .replace(/NO\. 001 — \d+/g, `NO. 001 — ${String(items.length).padStart(3, '0')}`)
  .replace(/(<span class="fact-num">)\d+(<\/span><span class="fact-label">插件)/, `$1${items.length}$2`)
  .replace(/(class="hero-lead">)\d+ 个只使用/, `$1${items.length} 个只使用`)
  .replace(/(id="resultCount"[^>]*>)\d+ \/ \d+/i, `$1${items.length} / ${items.length}`)
  .replace(/\d+ × 2 FILES/g, `${items.length} × 2 FILES`)
  .replace(/(<span class="foot-label">PROJECT<\/span><p>)\d+ 个免 Root/, `$1${items.length} 个免 Root`)
  .replace(/(<span class="foot-label">VERSION<\/span><p>)v\d+\.\d+\.\d+ · 2026<br>\d+ plugins/, `$1${tag} · 2026<br>${items.length} plugins`)
  .replace(/\d+ 个插件共享一套\s+收敛为一套/g, `${items.length} 个插件共享一套`)
  .replace(/\d+ 份重复 HTML 收敛为一套/g, `${items.length} 个插件共享一套`);

writeFileSync(HTML, html.replace(/\r\n/g, '\n'));
console.log(`已更新 docs/index.html 与 assets/data.js：${items.length} 个插件 / ${cats.length} 个分类（${tag}）`);
