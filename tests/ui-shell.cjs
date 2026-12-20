#!/usr/bin/env node
'use strict';

const fs = require('fs');
const path = require('path');

const root = path.join(__dirname, '..');
const dist = path.join(root, 'dist');
const ids = fs.readdirSync(dist, { withFileTypes: true })
  .filter((d) => d.isDirectory())
  .map((d) => d.name)
  .sort();

if (!ids.length) throw new Error('dist/ 为空，请先运行 node tools/build.mjs');

let checks = 0;
for (const id of ids) {
  const dir = path.join(dist, id);
  const html = fs.readFileSync(path.join(dir, 'webroot/index.html'), 'utf8');
  const js = fs.readFileSync(path.join(dir, 'webroot/ax-ui.js'), 'utf8');
  const css = fs.readFileSync(path.join(dir, 'webroot/ax-ui.css'), 'utf8');
  const qr = fs.readFileSync(path.join(dir, 'webroot/assets/kuaishou-qr.png'));

  if (!html.includes('https://qm.qq.com/q/BXKm6dNDYk')) throw new Error(`${id}: 缺少 QQ 群链接`);
  if (!html.includes('5202863139')) throw new Error(`${id}: 缺少快手号`);
  if (!js.includes('axAbout') || !js.includes('axTheme') || !js.includes('ax-capabilities')) {
    throw new Error(`${id}: 缺少 About / 主题 / 能力概览运行时`);
  }
  if (!css.includes('html[data-theme="light"]') || !css.includes('.ax-about')) {
    throw new Error(`${id}: 缺少浅色主题或 About 样式`);
  }
  if (qr.subarray(0, 8).toString('hex') !== '89504e470d0a1a0a') throw new Error(`${id}: 快手二维码不是有效 PNG`);
  checks += 6;
}

console.log(`WebUI 壳层检查通过：${ids.length} 个插件 / ${checks} 项断言`);
