/* ==========================================================================
   ax-ui.js — AxManager 插件 WebUI 运行时
   --------------------------------------------------------------------------
   两部分职责：
   1) Bridge：对接 AxManager 注入的 ksu 接口（与 KernelSU WebUI API 一致）
        ksu.exec(cmd)                           -> String   同步，仅 stdout
        ksu.exec(cmd, optionsJson, callbackName) -> void     异步 (errno, out, err)
        ksu.spawn(cmd, argsJson, optionsJson, callbackName)  流式
        ksu.toast(msg) / ksu.fullScreen(bool) / ksu.moduleInfo() -> JSON
        ksu.listPackages(type) / ksu.getPackagesInfo(json)
      旧版本插件直接把 ksu.exec(cmd) 当同步字符串用，拿不到退出码与 stderr，
      出错时只能显示空白；这里统一走异步三参数形式并保留同步兜底。
   2) Renderer：由插件的声明式配置渲染统一的 M3 界面，避免 30+ 份重复代码。
   ========================================================================== */
(function (global) {
    'use strict';

    var seq = 0;
    var bridge = global.ksu || global.$axeron || global.Axeron || null;
    /* 宿主能力探测：AxManager / KernelSU 注入的是 Java 对象，Function.length
     * 未必反映真实重载，靠 arity 猜会把「支持回调」判成同步，整页随之卡死。
     * 改为启动时发一条无副作用的 `:` 试探：2 秒内回调即为异步可用。 */
    var bridgeAsync = null;   // null 未探测 / true 回调可用 / false 只能同步
    function probeAsync() {
        if (!bridge || typeof bridge.exec !== 'function') { bridgeAsync = false; return; }
        if (bridgeAsync !== null) return;
        var n = '__axprobe' + (++seq);
        var done = false;
        var timer = setTimeout(function () {
            if (done) return;
            done = true; bridgeAsync = false; cleanup();
        }, 2000);
        function cleanup() {
            clearTimeout(timer);
            try { delete global[n]; } catch (e) { global[n] = undefined; }
        }
        global[n] = function () {
            if (done) return;
            done = true; bridgeAsync = true; cleanup();
        };
        try { bridge.exec(':', JSON.stringify({}), n); }
        catch (e) { done = true; bridgeAsync = false; cleanup(); }
    }

    // 引号感知的参数解析；旧页面未加载 ax-args.js 时退回按空白切分，至少不出错
    var argSplit = (global.AxArgs && typeof global.AxArgs.split === 'function')
        ? function (v) { return global.AxArgs.split(v); }
        : function (v) { return String(v == null ? '' : v).split(/\s+/); };

    /* ------------------------------------------------------------ 工具函数 */
    function esc(s) {
        return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
            return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
        });
    }

    function el(tag, cls, html) {
        var n = document.createElement(tag);
        if (cls) n.className = cls;
        if (html != null) n.innerHTML = html;
        return n;
    }

    /* KernelSU 侧使用 joinToString("\\n") 拼接多行输出，某些版本会把换行
       传成字面量的反斜杠 n。此处做一次归一化，兼容两种行为。 */
    function normalize(s) {
        s = String(s == null ? '' : s);
        if (s.indexOf('\n') === -1 && s.indexOf('\\n') !== -1) s = s.replace(/\\n/g, '\n');
        return s;
    }

    function hexToRgb(hex) {
        var h = String(hex || '').replace('#', '').trim();
        if (h.length === 3) h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2];
        var n = parseInt(h, 16);
        if (isNaN(n) || h.length !== 6) return '129 140 248';
        return ((n >> 16) & 255) + ' ' + ((n >> 8) & 255) + ' ' + (n & 255);
    }

    function shadeRgb(rgb, ratio) {
        var p = String(rgb || '129 140 248').split(/\s+/).map(Number);
        var r = Math.round((p[0] || 0) * ratio);
        var g = Math.round((p[1] || 0) * ratio);
        var b = Math.round((p[2] || 0) * ratio);
        return r + ' ' + g + ' ' + b;
    }

    function pad2(n) { return String(n < 10 ? '0' + n : n); }

    function moduleCode(cfg) {
        var s = String(cfg && cfg.id || 'ax').replace(/_ax$/i, '').replace(/[^a-z0-9]/gi, '');
        return (s.slice(0, 3) || 'AX').toUpperCase();
    }

    function haptic(ms) {
        try { if (navigator.vibrate) navigator.vibrate(ms || 8); } catch (e) { }
    }

    function storedTheme() {
        try { return localStorage.getItem('ax-ui-theme'); } catch (e) { return null; }
    }

    function setTheme(theme) {
        theme = theme === 'light' ? 'light' : 'dark';
        document.documentElement.dataset.theme = theme;
        var meta = document.querySelector('meta[name="theme-color"]');
        if (meta) meta.setAttribute('content', theme === 'light' ? '#f3f1e8' : '#101310');
        var btn = document.getElementById('axTheme');
        if (btn) {
            btn.innerHTML = theme === 'light'
                ? '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M21 12.8A9 9 0 1 1 11.2 3 7 7 0 0 0 21 12.8Z"/></svg>'
                : '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>';
            btn.setAttribute('aria-label', theme === 'light' ? '切换到深色模式' : '切换到浅色模式');
        }
        try { localStorage.setItem('ax-ui-theme', theme); } catch (e) { }
    }

    function initTheme() {
        var saved = storedTheme();
        var prefersLight = false;
        try { prefersLight = window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches; } catch (e) { }
        setTheme(saved || (prefersLight ? 'light' : 'dark'));
    }

    function safeUrl(u, fallback) {
        u = String(u || '').trim();
        return /^https:\/\//i.test(u) ? u : (fallback || '#');
    }

    /* 国内 / 国外 / 代理 小标签：所有插件共享，按文案自动着色 */
    function regionTagClass(t) {
        t = String(t || '');
        if (/国内|大陆|CN|加速镜像/i.test(t)) return 'region-cn';
        if (/国外|海外|境外|国际|GitHub|直连/i.test(t)) return 'region-intl';
        if (/代理|节点|PROXY|VPN/i.test(t)) return 'region-proxy';
        return '';
    }

    /* ----------------------------------------------------------- 模块目录 */
    var _moddir = null;
    function moddir() {
        if (_moddir) return _moddir;
        try {
            var info = JSON.parse(bridge.moduleInfo());
            if (info && info.moduleDir) { _moddir = info.moduleDir; return _moddir; }
        } catch (e) { }
        // 兜底：由页面自身路径反推（webroot 的父目录即模块根目录）
        try {
            var p = decodeURIComponent(location.pathname).replace(/\/[^/]*$/, '');
            _moddir = p.replace(/\/webroot$/, '');
        } catch (e) { _moddir = ''; }
        return _moddir;
    }

    /* ------------------------------------------------------------ exec */
    function execSync(cmd) {
        try {
            var out = normalize(bridge.exec(cmd));
            // 同步形式拿不到退出码；插件把结果写在 ::result: 行里，UI 以它为准
            return { errno: 0, stdout: out, stderr: '' };
        } catch (e) {
            return { errno: -1, stdout: '', stderr: String(e && e.message || e) };
        }
    }

    function exec(cmd, options) {
        return new Promise(function (resolve) {
            if (!bridge || typeof bridge.exec !== 'function') {
                resolve({ errno: -1, stdout: '', stderr: '未检测到 AxManager 运行环境，请在 AxManager 中打开本页面。' });
                return;
            }
            if (bridgeAsync === false) { resolve(execSync(cmd)); return; }
            probeAsync();
            var name = '__axcb' + (++seq);
            var done = false;
            var timer = setTimeout(function () {
                if (done) return;
                done = true;
                try { delete global[name]; } catch (e) { global[name] = undefined; }
                if (bridgeAsync === null) {   // 宿主不支持回调：退回同步，别让页面干等
                    bridgeAsync = false;
                    resolve(execSync(cmd));
                    return;
                }
                resolve({ errno: -2, stdout: '', stderr: '命令执行超时（120s）' });
            }, 120000);

            global[name] = function (errno, stdout, stderr) {
                if (done) return;
                done = true; bridgeAsync = true;
                clearTimeout(timer);
                try { delete global[name]; } catch (e) { global[name] = undefined; }
                resolve({ errno: Number(errno), stdout: normalize(stdout), stderr: normalize(stderr) });
            };

            try {
                bridge.exec(cmd, JSON.stringify(options || {}), name);
            } catch (e) {
                // 部分实现只提供 (cmd, callbackName) 双参数形式
                try {
                    bridge.exec(cmd, name);
                } catch (e2) {
                    if (!done) {
                        done = true;
                        clearTimeout(timer);
                        try { delete global[name]; } catch (e3) { }
                        try {
                            resolve({ errno: 0, stdout: normalize(bridge.exec(cmd)), stderr: '' });
                        } catch (e4) {
                            resolve({ errno: -1, stdout: '', stderr: String(e4 && e4.message || e4) });
                        }
                    }
                }
            }
        });
    }

    /* ---------------------------------------------------------- spawn 流式 */
    function emitter() {
        return {
            _l: {},
            on: function (ev, fn) { (this._l[ev] = this._l[ev] || []).push(fn); return this; },
            emit: function (ev, d) { (this._l[ev] || []).forEach(function (f) { try { f(d); } catch (e) { } }); }
        };
    }

    function spawn(cmd, args, options) {
        var name = '__axsp' + (++seq);
        var obj = emitter();
        obj.stdout = emitter();
        obj.stderr = emitter();
        global[name] = obj;
        obj.on('exit', function () {
            setTimeout(function () { try { delete global[name]; } catch (e) { } }, 1500);
        });
        try {
            bridge.spawn(cmd, JSON.stringify(args || []), JSON.stringify(options || {}), name);
        } catch (e) {
            setTimeout(function () { obj.emit('error', new Error('当前环境不支持流式执行')); obj.emit('exit', -1); }, 0);
        }
        return obj;
    }

    function toast(msg) {
        try { bridge.toast(String(msg)); } catch (e) { }
    }

    /* =====================================================================
       UI 层
       ===================================================================== */
    var UI = {
        cfg: null,
        _snackT: null,
        logBuf: [],

        /* ------------------------------------------------------- Snackbar */
        snack: function (msg, type, keep) {
            var sb = document.getElementById('axSnack');
            if (!sb) return;
            clearTimeout(UI._snackT);
            var icons = {
                ok: '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M20 6 9 17l-5-5"/></svg>',
                err: '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><circle cx="12" cy="12" r="9"/><path d="M12 8v4M12 16h.01"/></svg>',
                warn: '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"/><path d="M12 9v4M12 17h.01"/></svg>',
                busy: '<div class="ax-spin" style="border-color:rgb(var(--ax-a)/.3);border-top-color:rgb(var(--ax-a))"></div>'
            };
            type = type || 'busy';
            sb.className = 'ax-snack ' + type;
            sb.querySelector('.ax-snack-i').innerHTML = icons[type] || icons.busy;
            sb.querySelector('.ax-snack-t').textContent = msg;
            sb.querySelector('.ax-snack-more').style.display = UI.logBuf.length ? '' : 'none';
            requestAnimationFrame(function () { sb.classList.add('show'); });
            if (!keep && type !== 'busy') {
                UI._snackT = setTimeout(function () { sb.classList.remove('show'); }, 4200);
            }
        },

        /* ----------------------------------------------------- 日志抽屉 */
        log: function (text, append) {
            if (!append) UI.logBuf = [];
            if (text) UI.logBuf = UI.logBuf.concat(String(text).split('\n'));
            var box = document.getElementById('axLog');
            if (!box) return;
            box.innerHTML = UI.logBuf.map(function (line) {
                var t = line.replace(/^::result:.*$/, '');
                if (!t.trim()) return '';
                var c = 'l-info';
                if (/^✔/.test(t)) c = 'l-ok';
                else if (/^✖/.test(t)) c = 'l-err';
                else if (/^⚠/.test(t)) c = 'l-warn';
                else if (/^▸/.test(t)) c = 'l-step';
                else if (/^──/.test(t)) c = 'l-head';
                return '<span class="' + c + '">' + esc(t) + '</span>';
            }).join('\n');
            box.scrollTop = box.scrollHeight;
        },

        sheet: function (open) {
            var s = document.getElementById('axSheet');
            var sc = document.getElementById('axScrim');
            if (!s) return;
            s.classList.toggle('open', open);
            sc.classList.toggle('open', open);
            if (open) UI.log(null, true);
        },

        confirm: function (title, msg, okText) {
            return new Promise(function (resolve) {
                var d = document.getElementById('axDlg');
                d.querySelector('.ax-dlg-t').textContent = title;
                d.querySelector('.ax-dlg-m').textContent = msg;
                var ok = d.querySelector('.ax-dlg-ok');
                var cancel = d.querySelector('.ax-dlg-cancel');
                ok.textContent = okText || '确认';
                function close(v) {
                    d.classList.remove('open');
                    ok.onclick = cancel.onclick = null;
                    resolve(v);
                }
                ok.onclick = function () { haptic(12); close(true); };
                cancel.onclick = function () { close(false); };
                d.classList.add('open');
            });
        },

        busy: function (btn, on, label) {
            if (!btn) return;
            if (on) {
                btn.dataset.html = btn.innerHTML;
                btn.disabled = true;
                btn.innerHTML = '<div class="ax-spin"></div>' + esc(label || '执行中…');
            } else {
                btn.disabled = false;
                if (btn.dataset.html) btn.innerHTML = btn.dataset.html;
            }
        },

        ripple: function (e, node) {
            var r = node.getBoundingClientRect();
            var d = Math.max(r.width, r.height);
            var s = el('span', 'ax-ripple');
            s.style.width = s.style.height = d + 'px';
            s.style.left = ((e.clientX || r.left + r.width / 2) - r.left - d / 2) + 'px';
            s.style.top = ((e.clientY || r.top + r.height / 2) - r.top - d / 2) + 'px';
            node.appendChild(s);
            setTimeout(function () { s.remove(); }, 560);
        }
    };

    /* =====================================================================
       API 调用：统一走 scripts/api.sh <verb> [args...]
       ===================================================================== */
    function shq(s) {
        return (global.AxArgs && global.AxArgs.shq)
            ? global.AxArgs.shq(s)
            : "'" + String(s).replace(/'/g, "'\\''") + "'";
    }

    function escOute(s) {
        return (global.AxArgs && global.AxArgs.escOute) ? global.AxArgs.escOute(s) : String(s);
    }

    function call(verb) {
        var args = Array.prototype.slice.call(arguments, 1);
        var cmd = 'sh ' + shq(moddir() + '/scripts/api.sh') + ' ' + shq(verb);
        args.forEach(function (a) { cmd += ' ' + shq(a); });
        // 宿主把命令交给 `sh -c "…"`：先转义外层双引号语境，再送出
        return exec(escOute(cmd));
    }

    /* 执行一次动作并把输出接到 UI（日志 + snackbar） */
    function run(opts) {
        var verb = opts.verb;
        var args = opts.args || [];
        var btn = opts.btn;
        UI.busy(btn, true, opts.busyLabel);
        UI.snack(opts.busyLabel || '正在执行…', 'busy', true);
        return call.apply(null, [verb].concat(args)).then(function (r) {
            UI.busy(btn, false);
            var out = (r.stdout || '') + (r.stderr ? '\n' + r.stderr : '');
            UI.log(out, false);
            var m = /^::result:(\S+)/m.exec(r.stdout || '');
            var okFlag = m ? m[1] === 'ok' : r.errno === 0;
            // 取最后一条有语义的输出行作为提示
            var lines = (r.stdout || '').split('\n').filter(function (l) {
                return l.trim() && l.indexOf('::result:') !== 0;
            });
            var tip = opts.okLabel || (lines.length ? lines[lines.length - 1].replace(/^[✔✖⚠·▸]\s*/, '') : '执行完成');
            if (r.errno !== 0 && r.errno !== undefined && !m) {
                UI.snack(r.stderr ? r.stderr.split('\n')[0] : '执行失败（退出码 ' + r.errno + '）', 'err');
            } else {
                UI.snack(tip, okFlag ? 'ok' : 'warn');
            }
            haptic(okFlag ? 10 : 25);
            if (opts.then) opts.then(r, okFlag);
            return r;
        });
    }

    /* =====================================================================
       声明式渲染
       ===================================================================== */
    function capabilityHtml(cfg) {
        var c = cfg.capabilities || {};
        var items = [
            ['权限模式', c.permission || 'shell (uid 2000)', c.root ? '' : 'ok'],
            ['Root 需求', c.root ? '需要' : '不需要', c.root ? '' : 'ok'],
            ['回滚日志', c.rollback === false ? '未声明' : '已启用', c.rollback === false ? '' : 'ok'],
            ['开机行为', c.boot || '手动控制', '']
        ];
        if (Number(c.declaredWrites) > 0) items.push(['写入键声明', String(c.declaredWrites) + ' 项', '']);
        if (Number(c.sharedLibs) > 0) items.push(['共享能力库', String(c.sharedLibs) + ' 个', '']);
        return '<section class="ax-capabilities" aria-label="能力概览">'
            + '<div class="ax-cap-bar"><span>MODULE SPEC / 能力清单</span><span>AX—' + esc(moduleCode(cfg)) + '</span></div>'
            + '<div class="ax-cap-grid">' + items.map(function (it, i) {
                return '<div class="ax-cap"><span class="ax-cap-num">' + pad2(i + 1) + '</span>'
                    + '<div class="ax-cap-k">' + esc(it[0]) + '</div>'
                    + '<div class="ax-cap-v ' + esc(it[2]) + '">' + esc(it[1]) + '</div></div>';
            }).join('') + '</div></section>';
    }

    function aboutHtml(cfg) {
        var community = cfg.community || {};
        var dev = cfg.developer || {};
        var qq = safeUrl(community.qqGroup, '#');
        var ks = safeUrl(community.kuaishouUrl, '#');
        var qr = String(community.kuaishouQr || 'assets/kuaishou-qr.png');
        var devUrl = safeUrl(dev.url, '#');
        var repoUrl = safeUrl(cfg.repoUrl, '#');
        var repoFull = (cfg.repoUrl || '').replace(/^https?:\/\//i, '').replace(/\/+$/, '');
        var chips = ['免 Root', '可回滚', cfg.category || '系统工具'];
        if (cfg.capabilities && cfg.capabilities.boot && cfg.capabilities.boot !== '手动控制') chips.push(cfg.capabilities.boot);
        return '<section class="ax-about" id="axAbout" aria-hidden="true">'
            + '<div class="ax-about-head"><button class="ax-about-back" id="axAboutBack" type="button" aria-label="返回">←</button><h2>关于本插件</h2><span class="ax-about-code">AX—' + esc(moduleCode(cfg)) + '</span></div>'
            + '<div class="ax-about-body">'
            + '<div class="ax-about-profile"><div class="ax-about-logo">' + esc(moduleCode(cfg)) + '</div>'
            + '<div><div class="ax-about-kicker">MODULE DOSSIER / 模块档案</div>'
            + '<div class="ax-about-name">' + esc(cfg.title) + '</div>'
            + '<div class="ax-about-meta">v' + esc(cfg.version || '') + ' · ' + esc(cfg.category || 'AxManager 插件') + ' · ' + esc(cfg.id || '') + '</div></div></div>'
            + '<div class="ax-about-desc">' + esc(cfg.description || cfg.subtitle || '') + '</div>'
            + '<div class="ax-about-chips">' + chips.map(function (c) { return '<span class="ax-about-chip">' + esc(c) + '</span>'; }).join('') + '</div>'
            + '<div class="ax-about-section"><h3>开发者与仓库</h3>'
            + '<a class="ax-community-card github" href="' + esc(devUrl) + '" target="_blank" rel="noopener noreferrer"><span class="ax-community-ico">GH</span>'
            + '<span class="ax-community-txt"><span class="ax-community-t">开发者 GitHub · ' + esc(dev.name || 'MJH') + '</span>'
            + '<span class="ax-community-d">@' + esc(dev.github || '') + ' · 源码 / 提交 / 问题反馈</span></span><span class="ax-community-arrow">↗</span></a>'
            + '<a class="ax-community-card github" href="' + esc(repoUrl) + '" target="_blank" rel="noopener noreferrer"><span class="ax-community-ico">REPO</span>'
            + '<span class="ax-community-txt"><span class="ax-community-t">项目仓库地址</span>'
            + '<span class="ax-community-d">' + esc(repoFull) + ' · 更新日志 / 全部插件</span></span><span class="ax-community-arrow">↗</span></a>'
            + '</div>'
            + '<div class="ax-about-section"><h3>技术交流</h3>'
            + '<a class="ax-community-card" href="' + esc(qq) + '" target="_blank" rel="noopener noreferrer"><span class="ax-community-ico">QQ</span>'
            + '<span class="ax-community-txt"><span class="ax-community-t">' + esc(community.qqLabel || '点击加入QQ群') + '</span>'
            + '<span class="ax-community-d">【技术交流群】 · 问题反馈 / 玩法分享 / 版本通知</span></span><span class="ax-community-arrow">↗</span></a>'
            + '<a class="ax-qr-card" href="' + esc(ks) + '" target="_blank" rel="noopener noreferrer"><img src="' + esc(qr) + '" alt="快手创作者二维码">'
            + '<span><span class="ax-qr-title">关注创作者快手</span><span class="ax-qr-desc" style="display:block">点击查看二维码<br>快手号：' + esc(community.kuaishouId || '') + '</span>'
            + '<span class="ax-qr-id" style="display:block">KUAISHOU CREATOR ↗</span></span></a>'
            + '<a class="ax-community-card kuaishou" href="' + esc(qr) + '" target="_blank" rel="noopener noreferrer"><span class="ax-community-ico">快手</span>'
            + '<span class="ax-community-txt"><span class="ax-community-t">点击查看二维码</span><span class="ax-community-d">快手号 ' + esc(community.kuaishouId || '') + ' · 长按或扫码关注</span></span><span class="ax-community-arrow">↗</span></a>'
            + '</div><div class="ax-about-foot">AXManager Plugin Suite · v' + esc(cfg.version || '') + '<br>仅使用 shell 级接口，所有改动均记录原值并可回滚。</div>'
            + '</div></section>';
    }

    function renderShell(cfg) {
        document.title = cfg.title;
        var root = document.getElementById('ax-root') || document.body;

        var accent = hexToRgb(cfg.accent || '#818cf8');
        var accent2 = hexToRgb(cfg.accent2 || cfg.accent || '#a855f7');
        document.documentElement.style.setProperty('--ax-a', accent);
        document.documentElement.style.setProperty('--ax-a2', accent2);
        document.documentElement.style.setProperty('--ax-a-deep', shadeRgb(accent, .56));

        var code = moduleCode(cfg);
        var h = '';
        h += '<div class="ax-statusbar"><span><i></i>AXMANAGER / SHELL UID 2000</span><span>MODULE ' + esc(code) + '</span></div>';
        h += '<header class="ax-hero"><div class="ax-tools">'
            + '<button class="ax-tool" id="axTheme" type="button" aria-label="切换主题"></button>'
            + '<button class="ax-tool" id="axAboutOpen" type="button" aria-label="关于本插件"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 8h.01"/></svg></button></div>'
            + '<div class="ax-hero-grid"><div class="ax-hero-in">';
        h += '<div class="ax-hero-kicker"><span>' + esc(cfg.category || 'AXMANAGER PLUGIN') + '</span><span>v' + esc(cfg.version || '') + '</span></div>';
        h += '<div class="ax-hero-badge"><span class="ax-dot"></span>' + esc(cfg.badge || '免 Root · ADB 级') + '</div>';
        h += '<h1>' + esc(cfg.title) + '</h1>';
        if (cfg.subtitle) h += '<div class="ax-sub">' + esc(cfg.subtitle) + '</div>';
        if (cfg.chips && cfg.chips.length) {
            h += '<div class="ax-chips">' + cfg.chips.map(function (c) {
                return '<span class="ax-chip">' + esc(c) + '</span>';
            }).join('') + '</div>';
        }
        h += '<div class="ax-hero-meta"><span>' + esc(cfg.id || '') + '</span><span>ROLLBACK READY</span><span>NO ROOT</span></div>';
        h += '</div><div class="ax-hero-mark" aria-hidden="true"><span class="ax-hero-mark-code">' + esc(code) + '</span>'
            + '<span class="ax-hero-mark-label">CONTROL<br>MODULE</span><span class="ax-hero-mark-corner">↗</span></div></div></header>';
        h += capabilityHtml(cfg);
        h += '<main id="axBody"></main>';
        h += '<footer class="ax-foot"><b>' + esc(cfg.title) + '</b> · AxManager 插件<br>'
            + esc(cfg.footer || '仅使用 shell 级接口 · 无需 root · 全部改动可一键回滚')
            + '<br><button class="ax-about-link" id="axAboutFoot" type="button">关于与社区</button></footer>';

        // 全局部件
        h += '<div class="ax-snack" id="axSnack"><div class="ax-snack-i"></div>'
            + '<div class="ax-snack-t"></div>'
            + '<button class="ax-snack-more" type="button">详情</button></div>';
        h += '<div class="ax-scrim" id="axScrim"></div>';
        h += '<section class="ax-sheet" id="axSheet"><div class="ax-sheet-grip"></div>'
            + '<div class="ax-sheet-h"><h3>执行日志</h3>'
            + '<button class="ax-sheet-x" type="button" aria-label="关闭">✕</button></div>'
            + '<pre class="ax-log" id="axLog"></pre></section>';
        h += '<div class="ax-dlg" id="axDlg"><div class="ax-dlg-box">'
            + '<div class="ax-dlg-t"></div><div class="ax-dlg-m"></div>'
            + '<div class="ax-dlg-a"><button class="ax-dlg-cancel" type="button">取消</button>'
            + '<button class="ax-dlg-ok" type="button">确认</button></div></div></div>';
        h += aboutHtml(cfg);

        root.innerHTML = h;

        document.querySelector('.ax-snack-more').onclick = function () { UI.sheet(true); };
        document.querySelector('.ax-sheet-x').onclick = function () { UI.sheet(false); };
        document.getElementById('axScrim').onclick = function () { UI.sheet(false); };
        document.getElementById('axTheme').onclick = function () {
            setTheme(document.documentElement.dataset.theme === 'light' ? 'dark' : 'light');
        };
        var about = document.getElementById('axAbout');
        var aboutOpener = null;
        function openAbout() {
            aboutOpener = document.activeElement;
            about.classList.add('open');
            about.setAttribute('aria-hidden', 'false');
            document.body.classList.add('ax-about-open');
            document.getElementById('axAboutBack').focus();
        }
        function closeAbout() {
            if (!about.classList.contains('open')) return;
            about.classList.remove('open');
            about.setAttribute('aria-hidden', 'true');
            document.body.classList.remove('ax-about-open');
            if (aboutOpener && aboutOpener.focus) aboutOpener.focus();
        }
        document.getElementById('axAboutOpen').onclick = openAbout;
        document.getElementById('axAboutFoot').onclick = openAbout;
        document.getElementById('axAboutBack').onclick = closeAbout;
        document.addEventListener('keydown', function (e) { if (e.key === 'Escape') closeAbout(); });

        // 全局波纹
        document.addEventListener('click', function (e) {
            var t = e.target.closest('.ax-btn, .ax-act, .ax-opt');
            if (t && !t.disabled) { UI.ripple(e, t); haptic(6); }
        }, true);
    }

    var state = {};   // 各 section 的选中值

    function renderSection(sec, idx) {
        var body = document.getElementById('axBody');
        var wrapId = 'axSec' + idx;
        var frag = el('div', 'ax-in');
        frag.style.animationDelay = Math.min(idx * 60, 400) + 'ms';
        frag.id = wrapId;

        if (sec.title) {
            var st = el('div', 'ax-sect');
            st.innerHTML = '<span class="ax-sect-num">' + pad2(idx + 1) + '</span>'
                + '<span class="ax-sect-title">' + esc(sec.title) + '</span>'
                + '<span class="ax-sect-type">' + esc(String(sec.type || '').toUpperCase()) + '</span>';
            frag.appendChild(st);
        }

        var box = el('div', 'ax-wrap');
        frag.appendChild(box);

        switch (sec.type) {
            case 'note': {
                var n = el('div', 'ax-note');
                n.style.margin = '0';
                n.innerHTML = '<div class="ax-note-i"><svg width="18" height="18" viewBox="0 0 24 24" fill="none" '
                    + 'stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><circle cx="12" cy="12" r="9"/>'
                    + '<path d="M12 8v4M12 16h.01"/></svg></div>'
                    + '<div><strong>' + esc(sec.heading || '使用须知') + '</strong><span>' + esc(sec.text) + '</span></div>';
                box.appendChild(n);
                break;
            }

            case 'profiles': {
                state[sec.id || 'profile'] = sec.value || (sec.items[0] && sec.items[0].id);
                sec.items.forEach(function (it, pi) {
                    var b = el('button', 'ax-opt' + (it.id === state[sec.id || 'profile'] ? ' sel' : ''));
                    b.type = 'button';
                    b.dataset.v = it.id;
                    b.innerHTML = '<span class="ax-opt-index">' + pad2(pi + 1) + '</span>'
                        + '<div class="ax-opt-row">'
                        + '<div class="ax-opt-ico">' + esc(it.icon || '◆') + '</div>'
                        + '<div class="ax-opt-txt"><div class="ax-opt-t">' + esc(it.title) + '</div>'
                        + '<div class="ax-opt-d">' + esc(it.desc || '') + '</div></div></div>'
                        + '<div class="ax-opt-tags">' + (it.tags || []).map(function (t) {
                            return '<span class="ax-tag ' + regionTagClass(t) + '">' + esc(t) + '</span>';
                        }).join('') + '</div>'
                        + '<div class="ax-opt-check"></div><span class="ax-opt-state">ACTIVE</span>';
                    b.onclick = function () {
                        box.querySelectorAll('.ax-opt').forEach(function (x) { x.classList.remove('sel'); });
                        b.classList.add('sel');
                        state[sec.id || 'profile'] = it.id;
                        if (UI.updateDock) UI.updateDock();
                    };
                    box.appendChild(b);
                });
                break;
            }

            case 'actions': {
                var g = el('div', 'ax-grid');
                sec.items.forEach(function (it, ai) {
                    // 危险动作自动识别：回滚/恢复原厂/卸载/清空/编译这类操作
                    // 即使插件配置忘了写 danger/confirm，也强制二次确认并标红。
                    var risky = it.danger === true || /^(revert|restore|restoreall|uninstall|wipe|clear|clean|reset|compile|eraseall)/i
                        .test(String(it.verb || it.id || ''));
                    var b = el('button', 'ax-act' + (risky ? ' danger' : ''));
                    b.type = 'button';
                    b.innerHTML = '<span class="ax-act-index">' + pad2(ai + 1) + '</span>'
                        + '<div class="ax-act-ico">' + esc(it.icon || '⚙') + '</div>'
                        + '<div class="ax-act-l">' + esc(it.label) + '</div>'
                        + '<span class="ax-act-arrow">↗</span>';
                    b.onclick = function () {
                        var ask = it.confirm || (risky ? '此操作会改动系统设置，可能影响正在运行的应用。确定继续？' : '');
                        (ask ? UI.confirm(it.label, ask, '继续') : Promise.resolve(true))
                        .then(function (go) {
                            if (!go) return;
                            run({
                                verb: it.verb, args: it.args || [], btn: b,
                                busyLabel: it.label + '…',
                                then: function (r, ok) {
                                    if (it.showLog !== false && (r.stdout || '').split('\n').length > 3) UI.sheet(true);
                                    if (it.refresh) refreshAll();
                                }
                            });
                        });
                    };
                    g.appendChild(b);
                });
                box.appendChild(g);
                break;
            }

            case 'metrics': {
                var mg = el('div', 'ax-metrics');
                mg.id = wrapId + 'M';
                sec.fields.forEach(function (f, mi) {
                    var c = el('div', 'ax-metric');
                    c.dataset.k = f.key;
                    c.innerHTML = '<span class="ax-metric-index">' + pad2(mi + 1) + '</span>'
                        + '<div class="ax-metric-h">' + esc(f.icon || '') + '<span>' + esc(f.label) + '</span></div>'
                        + '<div class="ax-metric-v"><span class="v">—</span>'
                        + (f.unit ? '<span class="ax-metric-u">' + esc(f.unit) + '</span>' : '') + '</div>'
                        + (f.bar ? '<div class="ax-bar"><div class="ax-bar-f"></div></div>' : '');
                    mg.appendChild(c);
                });
                box.appendChild(mg);
                registerPoll(sec, mg);
                break;
            }

            case 'list': {
                var lc = el('div', 'ax-card');
                lc.style.padding = '4px 0';
                lc.id = wrapId + 'L';
                lc.innerHTML = '<div class="ax-empty">加载中…</div>';
                box.appendChild(lc);
                registerList(sec, lc);
                break;
            }

            case 'switches': {
                sec.items.forEach(function (it) {
                    var r = el('div', 'ax-row');
                    r.innerHTML = '<div class="ax-row-txt"><div class="ax-row-t">' + esc(it.label) + '</div>'
                        + (it.desc ? '<div class="ax-row-d">' + esc(it.desc) + '</div>' : '') + '</div>';
                    var sw = el('div', 'ax-sw' + (it.value ? ' on' : ''));
                    state[it.id] = !!it.value;
                    sw.onclick = function () {
                        var on = !sw.classList.contains('on');
                        sw.classList.toggle('on', on);
                        state[it.id] = on;
                        haptic(10);
                        if (it.verb) {
                            // 向后兼容：未声明 args 时仍只传 on/off
                            var a = (it.args ? it.args.concat([on ? 'on' : 'off']) : [on ? 'on' : 'off']);
                            run({
                                verb: it.verb, args: a, busyLabel: it.label,
                                then: function () { if (it.syncKey) refreshAll(); }
                            });
                        }
                    };
                    // 可选：由 status 轮询同步设备真实状态（仅同步视觉，不触发动词）
                    if (it.syncKey) {
                        var tgt = { el: sw, id: it.id, key: it.syncKey, invert: !!it.invert };
                        syncTargets.push(tgt);
                        if (lastStatus && lastStatus[it.syncKey] !== undefined) {
                            applySyncOne(tgt, lastStatus);
                        }
                    }
                    r.appendChild(sw);
                    box.appendChild(r);
                });
                break;
            }

            case 'slider': {
                var c2 = el('div', 'ax-card');
                state[sec.id] = sec.value;
                c2.innerHTML = '<div class="ax-slider-head"><div><div class="ax-row-t">' + esc(sec.label) + '</div>'
                    + (sec.desc ? '<div class="ax-row-d">' + esc(sec.desc) + '</div>' : '') + '</div>'
                    + '<div class="ax-slider-val">' + esc(sec.value) + esc(sec.unit || '') + '</div></div>';
                var r2 = el('input');
                r2.type = 'range';
                r2.min = sec.min; r2.max = sec.max; r2.step = sec.step || 1; r2.value = sec.value;
                r2.oninput = function () {
                    state[sec.id] = r2.value;
                    c2.querySelector('.ax-slider-val').textContent = r2.value + (sec.unit || '');
                };
                c2.appendChild(r2);
                box.appendChild(c2);
                break;
            }

            case 'input': {
                var c3 = el('div', 'ax-card');
                var lab = el('div', 'ax-row-t', esc(sec.label || ''));
                c3.appendChild(lab);
                if (sec.hint) c3.appendChild(el('div', 'ax-row-d', esc(sec.hint)));
                var inp = el('input', 'ax-input');
                inp.type = 'text';
                inp.id = 'axIn' + idx;
                inp.placeholder = sec.placeholder || '';
                inp.value = sec.value || '';
                state[sec.id] = inp.value;
                inp.oninput = function () { state[sec.id] = inp.value; };
                c3.appendChild(inp);
                var sub = el('button', 'ax-btn ax-btn-primary');
                sub.type = 'button';
                sub.style.marginTop = '12px';
                sub.textContent = sec.buttonLabel || '执行';
                sub.onclick = function () {
                    var v = (state[sec.id] || '').trim();
                    if (sec.required && !v) { UI.snack('请先输入内容', 'warn'); return; }
                    run({
                        verb: sec.verb, args: v ? argSplit(v) : [], btn: sub,
                        busyLabel: (sec.buttonLabel || '执行') + '…'
                    });
                };
                c3.appendChild(sub);
                box.appendChild(c3);
                break;
            }

            case 'html': {
                box.innerHTML = sec.html;
                break;
            }
        }

        body.appendChild(frag);
    }

    /* ---------------------------------------------------- 监控轮询 / 列表 */
    var polls = [];
    /* ---------------------------------------------------------- 轮询调度
     * 以前直接 `setInterval(tick, sec.interval)`：页面切到后台仍在跑、
     * 38 个 metrics 面板各跑各的、请求失败也不退避，白耗电与宿主进程。
     * 现在统一登记，页面隐藏即暂停、恢复时立刻刷新一次、失败按倍数退避
     * （上限 60s，成功即复位）。
     * ---------------------------------------------------------------- */
    var timers = [];
    var pageHidden = !!(typeof document !== 'undefined' && document.hidden);

    function schedule(fn, ms) {
        var rec = { base: Math.max(1000, ms | 0), id: 0, delay: 0 };

        rec.tick = function () {
            rec.id = 0;
            if (pageHidden) return;
            var r;
            try { r = fn(); } catch (e) { r = null; }
            if (r && typeof r.then === 'function') {
                r.then(function () { rec.delay = 0; }, function () {
                    rec.delay = Math.min((rec.delay || rec.base) * 2, Math.max(rec.base, 60000));
                }).then(rec.next);
            } else rec.next();
        };
        rec.next = function () {
            if (pageHidden || rec.id) return;
            rec.id = setTimeout(rec.tick, rec.delay || rec.base);
        };
        rec.pause = function () { if (rec.id) { clearTimeout(rec.id); rec.id = 0; } };
        rec.resume = function () { if (!rec.id) { rec.delay = 0; rec.tick(); } };

        timers.push(rec);
        rec.next();
        return rec;
    }

    if (typeof document !== 'undefined' && document.addEventListener) {
        document.addEventListener('visibilitychange', function () {
            pageHidden = !!document.hidden;
            timers.forEach(function (t) { pageHidden ? t.pause() : t.resume(); });
        });
    }

    /* status 轮询结果缓存 + 开关同步目标表。
       仅当 switch 声明了 syncKey 时才会注册，不影响既有插件。 */
    var lastStatus = null;
    var syncTargets = [];

    function syncTruthy(v) {
        if (v === true) return true;
        var s = String(v == null ? '' : v).trim().toLowerCase();
        return s === '1' || s === 'true' || s === 'on' || s === 'yes' || s === 'shown';
    }

    function applySyncOne(tgt, data) {
        var v = syncTruthy(data[tgt.key]);
        var on = tgt.invert ? !v : v;
        tgt.el.classList.toggle('on', on);
        state[tgt.id] = on;
    }

    function applySync(data) {
        syncTargets.forEach(function (t) { applySyncOne(t, data); });
    }

    function registerPoll(sec, node) {
        var status = el('div', 'ax-poll-state');
        status.innerHTML = '<span class="ax-dot"></span><span>等待首次刷新…</span>';
        node.parentNode.insertBefore(status, node);
        function mark(text, err) {
            status.classList.toggle('err', !!err);
            status.innerHTML = '<span class="ax-dot"></span><span>' + esc(text) + '</span>';
            if (err) {
                var retry = el('button', 'ax-retry', '重试');
                retry.type = 'button';
                retry.style.margin = '0 0 0 6px';
                retry.style.padding = '3px 10px';
                retry.onclick = function () { tick().catch(function () {}); };
                status.appendChild(retry);
            }
        }
        function tick() {
            return call(sec.verb || 'status').then(function (r) {
                var data;
                try { data = JSON.parse((r.stdout || '').trim().split('\n').pop()); } catch (e) {
                    mark('状态数据解析失败 · 点击重试', true);
                    throw e;
                }
                sec.fields.forEach(function (f) {
                    var card = node.querySelector('[data-k="' + f.key + '"]');
                    if (!card) return;
                    var v = data[f.key];
                    card.querySelector('.v').textContent = (v == null || v === '') ? '—' : v;
                    var tone = String(v == null ? '' : v).toLowerCase();
                    card.classList.toggle('bad', /受限|失败|严重|断网|error|fail|denied|critical/.test(tone));
                    card.classList.toggle('good', /正常|可用|成功|ok|ready|strong|active/.test(tone));
                    var bar = card.querySelector('.ax-bar-f');
                    if (bar) {
                        var pct = Math.max(0, Math.min(100, parseFloat(data[f.barKey || f.key]) || 0));
                        bar.style.width = pct + '%';
                    }
                });
                lastStatus = data;
                applySync(data);
                mark('实时 · ' + new Date().toLocaleTimeString('zh-CN', { hour12: false }), false);
            }).catch(function (e) {
                mark('刷新失败 · 点击重试', true);
                throw e;
            });
        }
        polls.push(tick);
        tick().catch(function () {});
        if (sec.interval) schedule(tick, sec.interval);
    }

    function registerList(sec, node) {
        function load() {
            node.innerHTML = '<div style="padding:16px 14px"><div class="ax-skel" style="width:70%"></div>'
                + '<div class="ax-skel" style="width:45%;margin-top:10px"></div></div>';
            return call.apply(null, [sec.verb].concat(sec.args || [])).then(function (r) {
                var lines = (r.stdout || '').split('\n').filter(function (l) {
                    return l.trim() && l.indexOf('::result:') !== 0;
                });
                if (!lines.length) {
                    node.innerHTML = '<div class="ax-empty">' + esc(sec.empty || '暂无数据') + '</div>';
                    return;
                }
                node.innerHTML = '';
                // 约定格式： 标题 | 副标题 | 徽标 | 徽标类型 | 点击载荷
                lines.slice(0, sec.limit || 200).forEach(function (l, li) {
                    var p = l.split('|');
                    var row = el('div', 'ax-li' + (sec.clickVerb ? ' ax-li-tap' : ''));
                    var tone = (p[3] || 'dim').trim();
                    if (!/^(ok|warn|err|dim|cn|intl|proxy)$/.test(tone)) tone = 'dim';
                    var pill = p[2] ? '<span class="ax-pill ' + tone + ' ' + regionTagClass(p[2]) + '">'
                        + esc(p[2].trim()) + '</span>' : '';
                    row.innerHTML = '<span class="ax-li-index">' + pad2(li + 1) + '</span>'
                        + '<div class="ax-li-txt"><div class="ax-li-t">' + esc((p[0] || '').trim())
                        + '</div>' + (p[1] ? '<div class="ax-li-d">' + esc(p[1].trim()) + '</div>' : '')
                        + '</div>' + pill;
                    if (sec.clickVerb) {
                        // 载荷缺省用第 1 段（标题），旧格式无需改动即可兼容
                        var payload = (p[4] !== undefined ? p[4] : (p[0] || '')).trim();
                        row.onclick = function () {
                            haptic(8);
                            run({
                                verb: sec.clickVerb,
                                args: payload ? argSplit(payload) : [],
                                busyLabel: sec.clickLabel || '正在设置…'
                            });
                        };
                    }
                    node.appendChild(row);
                });
            }).catch(function () {
                node.innerHTML = '<div class="ax-empty">列表刷新失败<br><button class="ax-retry" type="button">点击重试</button></div>';
                var retry = node.querySelector('.ax-retry');
                if (retry) retry.onclick = load;
            });
        }
        polls.push(load);
        load();
    }

    function refreshAll() {
        polls.forEach(function (f) {
            try {
                var r = f();
                if (r && typeof r.catch === 'function') r.catch(function () {});
            } catch (e) { }
        });
    }

    /* --------------------------------------------------------- 主操作区 */
    function renderCta(cfg) {
        var hasApply = cfg.apply !== false;
        var hasRevert = cfg.revert !== false;
        var extras = cfg.extraButtons || [];
        if (!hasApply && !hasRevert && !extras.length) { UI.updateDock = null; return; }

        var wrap = el('div', 'ax-dock ax-in');
        wrap.id = 'axDock';
        wrap.style.animationDelay = '420ms';
        wrap.innerHTML = '<div class="ax-dock-meta"><span class="ax-dock-dot"></span>'
            + '<span id="axDockState" aria-live="polite">模块已就绪</span>'
            + '<span class="ax-dock-code">AX—' + esc(moduleCode(cfg)) + '</span></div><div class="ax-dock-actions"></div>';
        var actions = wrap.querySelector('.ax-dock-actions');

        if (hasApply) {
            var ap = el('button', 'ax-btn ax-btn-primary');
            ap.type = 'button';
            ap.innerHTML = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" '
                + 'stroke-width="2.6" stroke-linecap="round"><path d="M20 6 9 17l-5-5"/></svg>'
                + '<span>' + esc(cfg.applyLabel || '应用所选方案') + '</span>';
            ap.onclick = function () {
                var pid = state[cfg.profileId || 'profile'];
                run({
                    verb: cfg.applyVerb || 'apply',
                    args: pid ? [pid] : [],
                    btn: ap,
                    busyLabel: '正在应用…',
                    then: function (r) { refreshAll(); }
                });
            };
            actions.appendChild(ap);
        }

        extras.forEach(function (b) {
            var n = el('button', 'ax-btn ax-btn-tonal');
            n.type = 'button';
            n.textContent = b.label;
            n.onclick = function () {
                run({ verb: b.verb, args: b.args || [], btn: n, busyLabel: b.label + '…', then: function () { refreshAll(); } });
            };
            actions.appendChild(n);
        });

        if (hasRevert) {
            var rv = el('button', 'ax-btn ax-btn-ghost');
            rv.type = 'button';
            rv.innerHTML = '<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" '
                + 'stroke-width="2.2" stroke-linecap="round"><path d="M3 12a9 9 0 1 0 9-9 9.7 9.7 0 0 0-6.7 2.7L3 8"/>'
                + '<path d="M3 3v5h5"/></svg><span>' + esc(cfg.revertLabel || '一键回滚全部改动') + '</span>';
            rv.onclick = function () {
                UI.confirm('回滚全部改动',
                    '将依据修改日志把本插件改过的每一项设置恢复到原始值，未被本插件修改的内容不受影响。',
                    '确认回滚'
                ).then(function (go) {
                    if (!go) return;
                    run({ verb: 'revert', btn: rv, busyLabel: '正在回滚…', then: function () { refreshAll(); } });
                });
            };
            actions.appendChild(rv);
        }

        UI.updateDock = function () {
            var target = document.getElementById('axDockState');
            if (!target) return;
            var pid = state[cfg.profileId || 'profile'];
            var label = '';
            (cfg.sections || []).forEach(function (s) {
                if (s.type !== 'profiles' || (s.id || 'profile') !== (cfg.profileId || 'profile')) return;
                (s.items || []).forEach(function (it) { if (it.id === pid) label = it.title; });
            });
            target.textContent = label ? ('当前方案 · ' + label) : (cfg.category || '模块已就绪');
        };
        UI.updateDock();
        document.body.classList.add('ax-has-dock');
        document.body.appendChild(wrap);
    }

    /* --------------------------------------------------------------- app */
    function app(cfg) {
        UI.cfg = cfg;
        function boot() {
            initTheme();
            renderShell(cfg);
            setTheme(document.documentElement.dataset.theme || 'dark');
            (cfg.sections || []).forEach(renderSection);
            renderCta(cfg);
            // 同步设备端当前生效档位，让界面反映真实状态而非默认值
            if (cfg.apply !== false) {
                call('current').then(function (r) {
                    var v = (r.stdout || '').trim().split('\n').pop().trim();
                    if (!v) return;
                    var t = document.querySelector('.ax-opt[data-v="' + v + '"]');
                    if (!t) return;
                    t.parentNode.querySelectorAll('.ax-opt').forEach(function (x) { x.classList.remove('sel'); });
                    t.classList.add('sel');
                    state[cfg.profileId || 'profile'] = v;
                    if (UI.updateDock) UI.updateDock();
                });
            }
            if (!bridge) {
                UI.snack('未检测到 AxManager 环境，界面为预览模式', 'warn');
            }
        }
        if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', boot);
        } else boot();
    }

    global.AX = {
        app: app, exec: exec, spawn: spawn, call: call, run: run,
        moddir: moddir, toast: toast, ui: UI, state: state,
        refresh: refreshAll, esc: esc, haptic: haptic
    };
})(window);
