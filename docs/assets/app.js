(function () {
  'use strict';

  var rows = Array.prototype.slice.call(document.querySelectorAll('.row'));
  var groups = Array.prototype.slice.call(document.querySelectorAll('.cat-group'));
  var total = rows.length;
  var search = document.getElementById('search');
  var clearBtn = document.getElementById('searchClear');
  var filtersBox = document.getElementById('filters');
  var countEl = document.getElementById('resultCount');
  var emptyEl = document.getElementById('emptyState');
  var activeCat = 'all';

  /* ---- category filters ---- */
  var cats = [{ name: '全部', key: 'all', count: total }].concat(
    groups.map(function (g) {
      return {
        name: g.dataset.cat,
        key: g.dataset.cat,
        count: g.querySelectorAll('.row').length
      };
    })
  );

  cats.forEach(function (c) {
    var b = document.createElement('button');
    b.type = 'button';
    b.dataset.cat = c.key;
    b.setAttribute('aria-pressed', String(c.key === 'all'));
    b.textContent = c.name + ' ' + String(c.count).padStart(2, '0');
    b.addEventListener('click', function () {
      activeCat = c.key;
      Array.prototype.forEach.call(filtersBox.children, function (x) {
        x.setAttribute('aria-pressed', String(x === b));
      });
      apply();
    });
    filtersBox.appendChild(b);
  });

  function apply() {
    var q = (search.value || '').trim().toLowerCase();
    var visibleTotal = 0;

    groups.forEach(function (g) {
      var groupRows = Array.prototype.slice.call(g.querySelectorAll('.row'));
      var visible = 0;
      groupRows.forEach(function (r) {
        var okCat = activeCat === 'all' || r.dataset.cat === activeCat;
        var okQuery = !q || (r.dataset.search || '').indexOf(q) !== -1;
        var show = okCat && okQuery;
        r.hidden = !show;
        if (show) visible++;
      });
      visibleTotal += visible;
      g.hidden = visible === 0;
      var c = g.querySelector('.cat-count');
      if (c) {
        c.textContent = (!q && activeCat === 'all')
          ? String(groupRows.length).padStart(2, '0') + ' / ' + total
          : String(visible).padStart(2, '0') + ' / ' + String(groupRows.length).padStart(2, '0');
      }
    });

    countEl.textContent = visibleTotal + ' / ' + total;
    clearBtn.hidden = !q;
    emptyEl.hidden = visibleTotal !== 0;
  }

  search.addEventListener('input', apply);
  clearBtn.addEventListener('click', function () {
    search.value = '';
    apply();
    search.focus();
  });
  document.getElementById('resetAll').addEventListener('click', function () {
    search.value = '';
    activeCat = 'all';
    Array.prototype.forEach.call(filtersBox.children, function (x) {
      x.setAttribute('aria-pressed', String(x.dataset.cat === 'all'));
    });
    apply();
    search.focus();
  });
  document.addEventListener('keydown', function (e) {
    var tag = (e.target.tagName || '').toLowerCase();
    if (e.key === '/' && tag !== 'input' && tag !== 'textarea') {
      e.preventDefault();
      search.focus();
      document.getElementById('index').scrollIntoView({ behavior: 'smooth', block: 'start' });
    }
    if (e.key === 'Escape' && document.activeElement === search) {
      search.value = '';
      apply();
      search.blur();
    }
  });

  /* ---- theme ---- */
  var root = document.documentElement;
  var themeBtn = document.getElementById('themeToggle');
  var stored = null;
  try { stored = localStorage.getItem('ax-theme'); } catch (e) {}
  var initial = stored || (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');

  function setTheme(t) {
    root.dataset.theme = t;
    themeBtn.innerHTML = (t === 'dark' ? '日读' : '夜读') + ' <span aria-hidden="true">' + (t === 'dark' ? '◑' : '◐') + '</span>';
    var meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.setAttribute('content', t === 'dark' ? '#161613' : '#f7f5f0');
    try { localStorage.setItem('ax-theme', t); } catch (e) {}
  }
  setTheme(initial);
  themeBtn.addEventListener('click', function () {
    setTheme(root.dataset.theme === 'dark' ? 'light' : 'dark');
  });

  /* ---- reading progress ---- */
  var bar = document.getElementById('progress');
  var ticking = false;
  function progress() {
    var h = document.documentElement.scrollHeight - window.innerHeight;
    bar.style.width = (h > 0 ? Math.min(100, (window.scrollY / h) * 100) : 0) + '%';
    ticking = false;
  }
  window.addEventListener('scroll', function () {
    if (!ticking) { ticking = true; window.requestAnimationFrame(progress); }
  }, { passive: true });
  progress();

  /* ---- reveal on scroll ---- */
  if ('IntersectionObserver' in window && !window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
    var targets = document.querySelectorAll('.sec-head, .fact, .limit-col, .cat-head, .principle-left, .principle-right, .steps, .cta-row, .community-grid');
    Array.prototype.forEach.call(targets, function (el) { el.classList.add('reveal'); });
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (en) {
        if (en.isIntersecting) { en.target.classList.add('in'); io.unobserve(en.target); }
      });
    }, { threshold: 0.06, rootMargin: '0px 0px -30px 0px' });
    Array.prototype.forEach.call(targets, function (el) { io.observe(el); });
    window.setTimeout(function () {
      Array.prototype.forEach.call(targets, function (el) { el.classList.add('in'); });
    }, 3000);
  }

  apply();
})();
