#!/usr/bin/env node
/* ============================================================================
 * build.mjs — AxManager 插件构建器
 * ----------------------------------------------------------------------------
 * 源码布局（每个插件仅需 2 个文件，公共部分不再重复 30 遍）：
 *   plugins/<id>/plugin.json   元数据 + WebUI 声明式配置
 *   plugins/<id>/api.sh        业务逻辑（apply_profile / ax_custom / ax_status）
 *
 * 构建产物：
 *   dist/<id>/                 完整可刷入模块目录
 *   releases/<id>.zip          可在 AxManager 中直接刷入的安装包
 *
 * 关键点：
 *   - 所有 .sh / .prop / .html 一律以 LF 换行写出。AxManager 要求 module.prop
 *     使用 UNIX 换行，CRLF 会导致 versionCode 解析失败、插件不被识别。
 *   - zip 内不含顶层目录（模块文件位于压缩包根）。
 *   - 校验 id 合法性、axeronPlugin 字段、profile 与 UI 配置的一致性。
 * ========================================================================== */

import { readFileSync, writeFileSync, mkdirSync, rmSync, existsSync, readdirSync, statSync } from 'node:fs';
import { join, dirname, relative, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { deflateRawSync, crc32 } from 'node:zlib';
import { createHash } from 'node:crypto';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const PLUGINS = join(ROOT, 'plugins');
const COMMON = join(ROOT, 'common');
const LIBS = join(COMMON, 'libs');
const DIST = join(ROOT, 'dist');
const RELEASES = join(ROOT, 'releases');
const UPDATES = join(ROOT, 'updates');

const ID_RE = /^[a-zA-Z][a-zA-Z0-9._-]+$/;

/* --------------------------------------------------------------- 小工具 */
const read = (p) => readFileSync(p, 'utf8');
const lf = (s) => s.replace(/\r\n/g, '\n').replace(/\r/g, '\n');

/* ---------------------------------------------------------------------------
 * 单一数据源：仓库地址 / 版本号只写在 repo.json 一处。
 * 之前 README 徽章、下载链接、module.prop 分别硬编码，结果出现了
 * 「39 个插件仍写 2.0.0 / 20，README 却写 v2.1.0，下载链接还指向上游仓库」
 * 的三处不一致。这里统一读取并在构建期校验，发现漂移直接失败。
 * ------------------------------------------------------------------------- */
const REPO_CFG = JSON.parse(read(join(ROOT, 'repo.json')));
for (const k of ['owner', 'repo', 'version', 'versionCode']) {
    if (!REPO_CFG[k]) {
        console.error(`✖ repo.json 缺少字段 ${k}`);
        process.exit(1);
    }
}
for (const k of ['qqGroup', 'qqLabel', 'kuaishouId', 'kuaishouUrl', 'kuaishouQr']) {
    if (!REPO_CFG.community?.[k]) {
        console.error(`✖ repo.json 缺少 community.${k}`);
        process.exit(1);
    }
}
if (!REPO_CFG.developer?.github || !REPO_CFG.developer?.url || !REPO_CFG.developer?.name) {
    console.error('✖ repo.json 缺少 developer.name / developer.github / developer.url');
    process.exit(1);
}
if (REPO_CFG.developer.url !== `https://github.com/${REPO_CFG.developer.github}`) {
    console.error('✖ developer.url 必须与 https://github.com/<developer.github> 一致');
    process.exit(1);
}
if (!REPO_CFG.download?.region || !Array.isArray(REPO_CFG.download?.mirrors)) {
    console.error('✖ repo.json 缺少 download.region / download.mirrors');
    process.exit(1);
}
for (const m of REPO_CFG.download.mirrors) {
    if (!m.id || !m.name || !m.region || !/^https:\/\//.test(m.base || '')) {
        console.error('✖ download.mirrors 条目需包含 id/name/region 与 https:// base');
        process.exit(1);
    }
}

const REPO_URL = `https://github.com/${REPO_CFG.owner}/${REPO_CFG.repo}`;
const RAW_BASE = `https://raw.githubusercontent.com/${REPO_CFG.owner}/${REPO_CFG.repo}/main`;

/* 可复现构建：固定时间戳，可用 SOURCE_DATE_EPOCH 覆盖 */
const EPOCH = Number(process.env.SOURCE_DATE_EPOCH) || 1700000000;
const BUILD_DATE = new Date(EPOCH * 1000).toISOString();

function writeLF(p, content) {
    mkdirSync(dirname(p), { recursive: true });
    writeFileSync(p, lf(content), 'utf8');
}

function walk(dir, base = dir, out = []) {
    for (const name of readdirSync(dir)) {
        const full = join(dir, name);
        if (statSync(full).isDirectory()) walk(full, base, out);
        else out.push(relative(base, full).split(sep).join('/'));
    }
    return out;
}

/* ---------------------------------------------------------------- ZIP 打包
 * 手写 store/deflate ZIP，避免引入依赖。所有条目使用 UTF-8 标记位。 */
function zip(files) {
    const chunks = [];
    const central = [];
    let offset = 0;

    /* 使用固定时间戳，让构建可复现：
       此前每次打包都写入当前时间，导致 39 个 zip 每次提交都显示变更，
       产生大量无意义的 diff 噪音。支持 SOURCE_DATE_EPOCH 覆盖。 */
    const src = Number(process.env.SOURCE_DATE_EPOCH) || 1700000000; // 2023-11-15
    const d = new Date(src * 1000);
    const time = ((d.getUTCHours() & 31) << 11) | ((d.getUTCMinutes() & 63) << 5) | ((d.getUTCSeconds() / 2) & 31);
    const date = (((d.getUTCFullYear() - 1980) & 127) << 9) | (((d.getUTCMonth() + 1) & 15) << 5) | (d.getUTCDate() & 31);

    for (const { name, data } of files) {
        const raw = Buffer.isBuffer(data) ? data : Buffer.from(data, 'utf8');
        const comp = deflateRawSync(raw, { level: 9 });
        const useDeflate = comp.length < raw.length;
        const body = useDeflate ? comp : raw;
        const method = useDeflate ? 8 : 0;
        const crc = crc32(raw);
        const nameBuf = Buffer.from(name, 'utf8');

        const local = Buffer.alloc(30);
        local.writeUInt32LE(0x04034b50, 0);
        local.writeUInt16LE(20, 4);
        local.writeUInt16LE(0x0800, 6);           // UTF-8 文件名
        local.writeUInt16LE(method, 8);
        local.writeUInt16LE(time, 10);
        local.writeUInt16LE(date, 12);
        local.writeUInt32LE(crc, 14);
        local.writeUInt32LE(body.length, 18);
        local.writeUInt32LE(raw.length, 22);
        local.writeUInt16LE(nameBuf.length, 26);
        chunks.push(local, nameBuf, body);

        const cd = Buffer.alloc(46);
        cd.writeUInt32LE(0x02014b50, 0);
        cd.writeUInt16LE(0x031e, 4);              // Unix, zip 3.0
        cd.writeUInt16LE(20, 6);
        cd.writeUInt16LE(0x0800, 8);
        cd.writeUInt16LE(method, 10);
        cd.writeUInt16LE(time, 12);
        cd.writeUInt16LE(date, 14);
        cd.writeUInt32LE(crc, 16);
        cd.writeUInt32LE(body.length, 20);
        cd.writeUInt32LE(raw.length, 24);
        cd.writeUInt16LE(nameBuf.length, 28);
        cd.writeUInt32LE((0o100644 << 16) >>> 0, 38);  // 外部属性：普通文件 644
        cd.writeUInt32LE(offset, 42);
        central.push(cd, nameBuf);

        offset += local.length + nameBuf.length + body.length;
    }

    const cdBuf = Buffer.concat(central);
    const end = Buffer.alloc(22);
    end.writeUInt32LE(0x06054b50, 0);
    end.writeUInt16LE(files.length, 8);
    end.writeUInt16LE(files.length, 10);
    end.writeUInt32LE(cdBuf.length, 12);
    end.writeUInt32LE(offset, 16);

    return Buffer.concat([...chunks, cdBuf, end]);
}

/* -------------------------------------------------------------- 校验逻辑 */
// 只告警不阻断：部分插件的 ax_status 用变量拼 key，静态匹配不到但运行时是对的
const metricWarnings = [];

function validate(id, cfg, api) {
    const errs = [];
    if (!ID_RE.test(cfg.id)) errs.push(`id "${cfg.id}" 不符合 ^[a-zA-Z][a-zA-Z0-9._-]+$`);
    if (cfg.id !== id) errs.push(`plugin.json 的 id "${cfg.id}" 与目录名 "${id}" 不一致（AxManager 以目录名定位模块，必须相同）`);
    if (!cfg.name) errs.push('缺少 name');
    if (!cfg.version) errs.push('缺少 version');
    if (!Number.isInteger(cfg.versionCode)) errs.push('versionCode 必须是整数');
    if (!Number.isInteger(cfg.axeronPlugin)) errs.push('axeronPlugin 必须是整数');
    if (!cfg.description) errs.push('缺少 description');
    // module.prop 是逐行 key=value，description 含换行会把后续字段顶成新行
    if (/[\r\n]/.test(String(cfg.description))) errs.push('description 含换行，会破坏 module.prop 的字段解析');

    // 版本号单一数据源：插件内不允许各自漂移
    if (cfg.version !== REPO_CFG.version) {
        errs.push(`version "${cfg.version}" 与 repo.json 的 "${REPO_CFG.version}" 不一致`);
    }
    if (cfg.versionCode !== REPO_CFG.versionCode) {
        errs.push(`versionCode ${cfg.versionCode} 与 repo.json 的 ${REPO_CFG.versionCode} 不一致`);
    }

    // 共享层声明：libs 必须是 common/libs/ 下真实存在的 .sh，
    // 避免插件 source 一个不存在的库，运行时才静默失效。
    if (cfg.libs !== undefined) {
        if (!Array.isArray(cfg.libs)) errs.push('libs 必须是文件名数组');
        else for (const lib of cfg.libs) {
            if (!/^[a-zA-Z0-9_.-]+\.sh$/.test(lib)) errs.push(`libs 文件名不合法：${lib}`);
            else if (!existsSync(join(LIBS, lib))) errs.push(`libs 声明的 ${lib} 不存在于 common/libs/`);
        }
    }

    // 声明式写入键清单：动态键（由变量拼出）无法被静态正则捕获，
    // 因此要求插件显式列出会写的键，归属门禁才能覆盖全部写入。
    if (cfg.writes !== undefined) {
        if (!Array.isArray(cfg.writes)) errs.push('writes 必须是键名数组');
        else for (const k of cfg.writes) {
            if (!/^(settings:)?(global|system|secure)\/[A-Za-z0-9_.\-]+$/.test(k) &&
                !/^devcfg:[A-Za-z0-9_.\-]+\/[A-Za-z0-9_.\-]+$/.test(k) &&
                !/^appops:[A-Z_]+$/.test(k)) {
                errs.push(`writes 条目格式不合法：${k}（应为 global/键、devcfg:ns/键 或 appops:OP）`);
            }
        }
    }

    const secs = cfg.ui?.sections || [];
    const profiles = secs.find((s) => s.type === 'profiles');

    // 若声明了档位，api.sh 必须实现 apply_profile 且覆盖全部分支
    if (profiles) {
        if (!/apply_profile\s*\(\)/.test(api)) errs.push('声明了 profiles 但 api.sh 未定义 apply_profile()');
        for (const it of profiles.items || []) {
            if (!new RegExp(`(^|[|(\\s])${it.id}\\)`, 'm').test(api)) {
                errs.push(`档位 "${it.id}" 在 api.sh 中没有对应的 case 分支`);
            }
        }
    } else if (cfg.ui?.apply !== false) {
        errs.push('未声明 profiles，需在 ui 中设置 "apply": false');
    }

    // 所有 UI 引用到的动词都必须能被 api.sh 处理
    const builtin = new Set(['apply', 'revert', 'current', 'action', 'reapply', 'status']);
    const verbs = new Set();
    for (const s of secs) {
        if (s.verb) verbs.add(s.verb);
        for (const it of s.items || []) if (it.verb) verbs.add(it.verb);
    }
    for (const b of cfg.ui?.extraButtons || []) if (b.verb) verbs.add(b.verb);
    const custom = [...verbs].filter((v) => !builtin.has(v));
    if (custom.length && !/ax_custom\s*\(\)/.test(api)) {
        errs.push(`使用了自定义动词 ${custom.join(', ')} 但 api.sh 未定义 ax_custom()`);
    }
    for (const v of custom) {
        if (!new RegExp(`(^|[|(\\s])${v}\\)`, 'm').test(api)) {
            errs.push(`自定义动词 "${v}" 在 ax_custom 中没有对应分支`);
        }
    }
    if (secs.some((s) => s.type === 'metrics') && !/ax_status\s*\(\)/.test(api)) {
        errs.push('声明了 metrics 面板但 api.sh 未定义 ax_status()');
    }
    // metrics 的每个字段都必须真的出现在 ax_status 的 JSON 输出里，否则 WebUI 永远显示空。
    // key 允许带引号或不带引号（ax_json_kv model "..." 与 ax_json_kv "model" "..." 等价），
    // 旧实现只认带引号写法，导致 196 条误报把真正的漏字段淹没。
    for (const s of secs.filter((x) => x.type === 'metrics')) {
        for (const f of s.fields || []) {
            if (!f.key) { errs.push('metrics.fields 存在缺少 key 的字段'); continue; }
            const k = f.key.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
            const hit = new RegExp(`\\bax_json_kv(?:raw)?\\s+['"]?${k}['"]?\\s+`, 'm').test(api);
            if (!hit) metricWarnings.push(`${id}: metrics 字段 "${f.key}" 未在 ax_status 中直接输出（可能由变量拼接，请自查）`);
        }
    }
    return errs;
}

/* ------------------------------------------------------------------ 主流程 */
const only = process.argv.slice(2).filter((a) => !a.startsWith('-'));
const skipZip = process.argv.includes('--no-zip');

const axcore = read(join(COMMON, 'axcore.sh'));
const dispatch = read(join(COMMON, 'dispatch.sh'));
const uiCss = read(join(COMMON, 'webroot', 'ax-ui.css'));
const uiJs = read(join(COMMON, 'webroot', 'ax-ui.js'));
const argsJs = read(join(COMMON, 'webroot', 'ax-args.js'));
const htmlTpl = read(join(COMMON, 'templates', 'index.html'));
const tpl = (n) => read(join(COMMON, 'templates', n));

if (existsSync(DIST)) {
    // 只构建部分插件时做增量清理：整目录清空会让 check.sh 只能看到「本次构建的
    // 那几个模块」，dist/ 与 releases/ 也会不同步。
    if (only.length) {
        for (const id of only) rmSync(join(DIST, id), { recursive: true, force: true });
        rmSync(join(DIST, 'index.json'), { force: true });
    } else {
        rmSync(DIST, { recursive: true, force: true });
    }
}
mkdirSync(DIST, { recursive: true });
mkdirSync(RELEASES, { recursive: true });

const ids = readdirSync(PLUGINS)
    .filter((d) => statSync(join(PLUGINS, d)).isDirectory())
    .filter((d) => existsSync(join(PLUGINS, d, 'plugin.json')))
    .filter((d) => !only.length || only.includes(d))
    .sort();

let failed = 0;
const built = [];

for (const id of ids) {
    const src = join(PLUGINS, id);
    let cfg;
    try {
        cfg = JSON.parse(read(join(src, 'plugin.json')));
    } catch (e) {
        console.error(`✖ ${id}: plugin.json 解析失败 — ${e.message}`);
        failed++;
        continue;
    }
    const apiPath = join(src, 'api.sh');
    if (!existsSync(apiPath)) {
        console.error(`✖ ${id}: 缺少 api.sh`);
        failed++;
        continue;
    }
    const api = read(apiPath);

    const errs = validate(id, cfg, api);
    if (errs.length) {
        console.error(`✖ ${id}:`);
        errs.forEach((e) => console.error(`    - ${e}`));
        failed++;
        continue;
    }

    /* ---- module.prop ---- */
    const prop = [
        `id=${cfg.id}`,
        `name=${cfg.name}`,
        `version=${REPO_CFG.version}`,
        `versionCode=${REPO_CFG.versionCode}`,
        `author=${cfg.author || 'MJH'}`,
        `description=${cfg.description}`,
        `axeronPlugin=${cfg.axeronPlugin}`,
        // AxManager 定期拉取该 JSON 比较 versionCode，大于已安装版本时显示「更新」；
        // 确认后走 install_plugin 原地覆盖，无需用户先移除模块。
        `updateJson=${RAW_BASE}/updates/${cfg.id}.json`,
        ''
    ].join('\n');

    /* ---- WebUI 配置 ---- */
    const sections = [...(cfg.ui?.sections || [])];
    if (!sections.some((s) => s.type === 'note')) {
        sections.unshift({
            type: 'note',
            heading: '使用须知',
            text: '本插件仅使用 shell (uid 2000) 权限下真实可用的接口，不需要 Root。所有写入都会记录原值并回读校验；若系统或厂商 ROM 拒绝执行，界面会如实提示，不会假装成功。'
        });
    }
    const ui = {
        id: cfg.id,
        title: cfg.name,
        subtitle: cfg.subtitle || '',
        badge: cfg.badge || `${cfg.category || '系统工具'} · 免 Root`,
        accent: cfg.accent || '#818cf8',
        accent2: cfg.accent2 || cfg.accent || '#a855f7',
        chips: cfg.chips || [],
        footer: cfg.footer || '仅使用 shell 级接口 · 无需 root · 全部改动可一键回滚',
        description: cfg.description || cfg.summary || '',
        category: cfg.category || '其它',
        version: REPO_CFG.version,
        versionCode: REPO_CFG.versionCode,
        developer: REPO_CFG.developer,
        repoUrl: REPO_URL,
        community: REPO_CFG.community,
        capabilities: {
            permission: 'shell (uid 2000)',
            root: false,
            rollback: true,
            boot: cfg.bootService === true ? '守护开机拉起' : (cfg.bootRestore !== false ? '开机重放档位' : '手动控制'),
            declaredWrites: (cfg.writes || []).length,
            sharedLibs: (cfg.libs || []).length
        },
        ...cfg.ui,
        sections
    };

    const files = new Map();
    // 文本统一转 LF；图片等二进制资源原样写入，避免 String(Buffer) 破坏内容。
    const put = (name, data) => files.set(name, Buffer.isBuffer(data) ? data : lf(String(data)));

    put('module.prop', prop);
    put('customize.sh', tpl('customize.sh'));
    put('action.sh', tpl('action.sh'));
    put('uninstall.sh', tpl('uninstall.sh'));
    // bootService：守护型插件开机后除重放档位外，还要拉起单实例后台调度器
    if (cfg.bootService === true) put('service.sh', tpl('service-daemon.sh'));
    else if (cfg.bootRestore !== false) put('service.sh', tpl('service.sh'));
    put('scripts/axcore.sh', axcore);
    put('scripts/dispatch.sh', dispatch);
    put('scripts/api.sh', api);
    for (const lib of cfg.libs || []) put(`scripts/${lib}`, read(join(LIBS, lib)));
    // 下载探测库需要仓库地址/版本/镜像单一数据源；由构建期注入 POSIX sh 变量，
    // 避免插件源码硬编码 URL 或在 shell 里解析 JSON。
    if ((cfg.libs || []).includes('update_probe.sh')) {
        const directBase = `${REPO_URL}/releases/download/v${REPO_CFG.version}`;
        const sq = (v) => `'${String(v).replace(/'/g, "'\\''")}'`;
        put('scripts/update_sources.sh', [
            `# 由 tools/build.mjs 从 repo.json 生成，勿手工修改`,
            `AXUP_REPO_URL=${sq(REPO_URL)}`,
            `AXUP_VERSION=${sq(REPO_CFG.version)}`,
            `AXUP_REGION=${sq(REPO_CFG.download.region)}`,
            `AXUP_DIRECT_BASE=${sq(directBase)}`,
            `AXUP_PROBE_SHA=${sq(`${directBase}/SHA256SUMS.txt`)}`,
            `AXUP_PROBE_ZIP=${sq(`${directBase}/${id}.zip`)}`,
            `AXUP_MIRROR_BASES=${sq(REPO_CFG.download.mirrors.map((m) => `${m.base}/releases/download/v${REPO_CFG.version}`).join(','))}`,
            ''
        ].join('\n'));
    }
    put('webroot/ax-ui.css', uiCss);
    put('webroot/ax-args.js', argsJs);
    put('webroot/ax-ui.js', uiJs);
    // 所有插件共享的社区素材（QQ 群 / 快手二维码）随包注入，About 页离线可用。
    const sharedAssets = join(COMMON, 'webroot', 'assets');
    if (existsSync(sharedAssets)) {
        for (const rel of walk(sharedAssets)) {
            put(`webroot/assets/${rel}`, readFileSync(join(sharedAssets, rel)));
        }
    }
    put('webroot/index.html',
        htmlTpl
            .replace('__TITLE__', cfg.name.replace(/[<>&]/g, ''))
            .replace('__DESCRIPTION__', String(cfg.summary || cfg.description || '').replace(/[<>&"]/g, ''))
            // 把 </script> 转义掉：配置里一旦出现该字面量（描述、选项标题、
            // 用户可填的 HTML 区块）就会提前闭合脚本标签，导致整页白屏。
            .replace('__CONFIG__', JSON.stringify(ui, null, 0).replace(/<\//g, '<\\/'))
    );

    // 插件可携带额外资源（如 assets/ 数据文件）
    const extraDir = join(src, 'extra');
    if (existsSync(extraDir)) {
        for (const rel of walk(extraDir)) put(rel, readFileSync(join(extraDir, rel)));
    }

    /* ---- 写 dist ---- */
    for (const [name, data] of files) {
        const out = join(DIST, id, name);
        mkdirSync(dirname(out), { recursive: true });
        writeFileSync(out, data);
    }

    /* ---- 打 zip ---- */
    if (!skipZip) {
        const entries = [...files.entries()]
            .sort(([a], [b]) => a.localeCompare(b))
            .map(([name, data]) => ({ name, data: Buffer.isBuffer(data) ? data : Buffer.from(data, 'utf8') }));
        writeFileSync(join(RELEASES, `${id}.zip`), zip(entries));
    }

    built.push({ id, name: cfg.name, category: cfg.category || '其它', desc: cfg.summary || cfg.description });
    console.log(`✔ ${id.padEnd(26)} ${cfg.name}`);
}

console.log('');
if (failed) {
    console.error(`构建失败：${failed} 个插件存在问题，成功 ${built.length} 个`);
    process.exit(1);
}
console.log(`构建完成：${built.length} 个插件 → dist/ 与 releases/`);
if (metricWarnings.length) {
    console.warn(`⚠ metrics 字段告警 ${metricWarnings.length} 项：`);
    metricWarnings.forEach((w) => console.warn(`    - ${w}`));
}

/* ---------------------------------------------------------- 写入归属地图
 * 39 份 api.sh 里有 25 个 settings 键被 ≥2 个插件写。每个插件有独立日志，
 * 于是 A 记录的「原值」可能已经是 B 改过的值，回滚会互相覆盖。
 * 这里在构建期把「键 → 插件」映射固化下来：
 *   · dist/ownership.json  供 WebUI / 排查使用
 *   · tools/ownership-baseline.json 记录已知冲突，新增冲突直接让构建失败
 * 这样无需运行时账本也能先挡住「新插件又去抢同一把钥匙」。
 * ------------------------------------------------------------------------- */
const OWN_RE = [
    { re: /ax_set_(global|system|secure)\s+"?([A-Za-z0-9_.\-]+)"?/g, map: 'settings', ns: 1, key: 2 },
    { re: /ax_unset\s+"?(global|system|secure)"?\s+"?([A-Za-z0-9_.\-]+)"?/g, map: 'settings', ns: 1, key: 2 },
    { re: /ax_devcfg\s+"?([A-Za-z0-9_.\-]+)"?\s+"?([A-Za-z0-9_.\-]+)"?/g, map: 'devcfg', ns: 1, key: 2 },
    { re: /ax_appops\s+"?[^"\s]+"?\s+"?([A-Z_]+)"?\s+/g, map: 'appops', ns: null, key: 1 },
    { re: /(?:^|[|\s])settings\s+(?:put|delete)\s+(\S+)\s+(\S+)/gm, map: 'rawSettings', ns: 1, key: 2 }
];

const allIds = readdirSync(PLUGINS)
    .filter((d) => statSync(join(PLUGINS, d)).isDirectory())
    .filter((d) => existsSync(join(PLUGINS, d, 'plugin.json')))
    .sort();

const ownership = { generated: BUILD_DATE, settings: {}, devcfg: {}, appops: {}, rawSettings: {}, conflicts: [] };
const rawViolations = [];
const rawExempt = [];
for (const id of allIds) {
    const api = read(join(PLUGINS, id, 'api.sh'));
    const cfg = JSON.parse(read(join(PLUGINS, id, 'plugin.json')));
    // 声明式键清单并入归属表：动态写入（变量拼键）也要参与跨插件冲突门禁
    for (const w of cfg.writes || []) {
        if (w.startsWith('devcfg:')) {
            const k = w.slice(7);
            (ownership.devcfg[k] ||= []).includes(id) || ownership.devcfg[k].push(id);
        } else if (w.startsWith('appops:')) {
            const k = w.slice(7);
            (ownership.appops[k] ||= []).includes(id) || ownership.appops[k].push(id);
        } else {
            const k = w.replace(/^settings:/, '');
            (ownership.settings[k] ||= []).includes(id) || ownership.settings[k].push(id);
        }
    }
    const lines = api.split('\n');
    for (const { re, map, ns, key } of OWN_RE) {
        re.lastIndex = 0;
        let m;
        while ((m = re.exec(api)) !== null) {
            const k = ns ? `${m[ns]}/${m[key]}` : m[key];
            if (map === 'rawSettings') {
                // 允许在源码用 `# ax-raw-write: <原因>` 显式豁免（写在语句上一行或同行），且必须写明理由
                const upto = api.slice(0, m.index);
                const lineNo = upto.split('\n').length - 1;
                const ctx = `${lines[lineNo - 1] || ''}\n${lines[lineNo] || ''}`;
                if (/ax-raw-write:\s*\S/.test(ctx)) rawExempt.push(`${id}: ${k}`);
                else rawViolations.push(`${id}: settings ${k}`);
                continue;
            }
            (ownership[map][k] ||= []).includes(id) || ownership[map][k].push(id);
        }
    }
}
for (const [k, v] of Object.entries(ownership.settings)) {
    if (v.length > 1) ownership.conflicts.push(`settings/${k} ← ${v.join(', ')}`);
}

writeLF(join(DIST, 'ownership.json'), JSON.stringify(ownership, null, 2));

/* index.json 附带每个插件「会影响哪些系统键」，WebUI / 未来的协调器可直接用，
 * 也方便用户判断两个插件是否会互相抢写。 */
const affectsOf = (id) => {
    const keys = [];
    for (const map of ['settings', 'devcfg', 'appops']) {
        for (const [k, owners] of Object.entries(ownership[map])) {
            if (owners.includes(id)) keys.push(map === 'settings' ? k : `${map}:${k}`);
        }
    }
    return keys.sort();
};

writeLF(join(DIST, 'index.json'), JSON.stringify({
    generated: BUILD_DATE,
    count: built.length,
    version: REPO_CFG.version,
    versionCode: REPO_CFG.versionCode,
    plugins: built.map((p) => ({ ...p, affects: affectsOf(p.id) }))
}, null, 2));

/* ---------------------------------------------------------- 原地更新清单
 * module.prop 的 updateJson 指向 updates/<id>.json。AxManager 比较 versionCode，
 * 大于已安装版本时显示「更新」，确认 changelog（Markdown URL）后下载 zipUrl
 * 并调用 install_plugin 原地覆盖。地址与版本全部来自 repo.json 单一数据源。
 * ------------------------------------------------------------------------- */
mkdirSync(UPDATES, { recursive: true });
for (const id of allIds) {
    writeLF(join(UPDATES, `${id}.json`), JSON.stringify({
        version: REPO_CFG.version,
        versionCode: REPO_CFG.versionCode,
        zipUrl: `${REPO_URL}/releases/download/v${REPO_CFG.version}/${id}.zip`,
        changelog: `${RAW_BASE}/updates/changelog.md`
    }, null, 2));
}
writeLF(join(UPDATES, 'index.json'), JSON.stringify({
    generated: BUILD_DATE,
    version: REPO_CFG.version,
    versionCode: REPO_CFG.versionCode,
    count: allIds.length,
    updateJsonBase: `${RAW_BASE}/updates`,
    plugins: allIds.map((id) => ({ id, updateJson: `${RAW_BASE}/updates/${id}.json` }))
}, null, 2));
// 下载源目录（独立文件，不塞进 updates/<id>.json，避免破坏 AxManager 的四字段解析）
const directBase = `${REPO_URL}/releases/download/v${REPO_CFG.version}`;
writeLF(join(UPDATES, 'sources.json'), JSON.stringify({
    generated: BUILD_DATE,
    version: REPO_CFG.version,
    versionCode: REPO_CFG.versionCode,
    sources: [
        {
            id: 'github_direct', name: 'GitHub 直连', region: REPO_CFG.download.region,
            urlTemplate: `${directBase}/{id}.zip`,
            note: '302 跳转至 objects.githubusercontent.com；节点分流需同时放行该域名'
        },
        ...REPO_CFG.download.mirrors.map((m) => ({
            id: m.id, name: m.name, region: m.region,
            urlTemplate: `${m.base}/releases/download/v${REPO_CFG.version}/{id}.zip`,
            note: m.note || '用户自配镜像，请自行确认可信性'
        }))
    ],
    probeTargets: [
        { name: '校验和文件', region: REPO_CFG.download.region, url: `${directBase}/SHA256SUMS.txt` },
        { name: '示例插件包', region: REPO_CFG.download.region, url: `${directBase}/${allIds[0]}.zip` }
    ]
}, null, 2));

// 可复现的校验和清单：本地与 CI 同格式，供 HTTP 真实测速与用户校验完整性
if (!skipZip && !only.length) {
    const sums = readdirSync(RELEASES).filter((n) => n.endsWith('.zip')).sort()
        .map((n) => `${createHash('sha256').update(readFileSync(join(RELEASES, n))).digest('hex')}  ${n}`);
    writeLF(join(RELEASES, 'SHA256SUMS.txt'), sums.join('\n') + '\n');
}

writeLF(join(UPDATES, 'changelog.md'), [
    `# v${REPO_CFG.version} 更新说明`,
    '',
    `- 共 ${allIds.length} 个插件，可直接点「更新」原地升级，**无需先移除模块**。`,
    '- 升级过程不回滚、不重写任何系统设置；回滚日志与当前档位由状态镜像自动继承，',
    '  新版本里点「一键回滚」仍可还原到最初状态。',
    '- 守护型插件的后台进程由开机脚本按单实例锁重建，不会残留多个循环。',
    '',
    `完整变更见 [CHANGELOG.md](${REPO_URL}/blob/main/CHANGELOG.md)，`,
    `发布包见 [Releases](${REPO_URL}/releases/latest)。`,
    ''
].join('\n'));

if (rawViolations.length) {
    console.error('✖ 检测到绕过日志的裸 settings 写入（必须改用 ax_set / ax_unset）：');
    rawViolations.forEach((v) => console.error(`    - ${v}`));
    process.exit(1);
}

const BASE = join(ROOT, 'tools', 'ownership-baseline.json');
if (!only.length && existsSync(BASE)) {
    const known = new Set(JSON.parse(read(BASE)).conflicts || []);
    const added = ownership.conflicts.filter((c) => !known.has(c));
    if (added.length) {
        console.error('✖ 新增了 settings 键的跨插件冲突（同一把钥匙被多个插件写）：');
        added.forEach((c) => console.error(`    - ${c}`));
        console.error('  请改为各自独占的键，或在 tools/ownership-baseline.json 中显式登记并说明同步策略。');
        process.exit(1);
    }
    console.log(`✔ 归属检查通过：${ownership.conflicts.length} 组已知冲突，无新增`);
}
