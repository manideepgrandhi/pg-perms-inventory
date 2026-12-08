(function () {
  var root = document.documentElement;
  function esc(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;'); }

  // the privilege table: the rows come as data (PGDATA, written by lib/html.jq): d = the distinct values, c = one array per column with
  // positions in d. Rows are drawn 500 at a time as the page scrolls; the filters and the search run on the data.
  // The --members-of page has no privilege table (PGDATA is null): only the theme code at the end runs there.
  var DATA = typeof PGDATA === 'object' ? PGDATA : null;
  var tb = document.getElementById('inv-body');
  if (DATA && tb) (function () {
    var D = DATA.d, C = DATA.c, MEM = DATA.mem || {}, N = C.length ? C[0].length : 0;
    var role = document.getElementById('f-role'), level = document.getElementById('f-level'), db = document.getElementById('f-db'),
        text = document.getElementById('f-text'), shown = document.getElementById('shown'), inv = document.getElementById('inv-count'),
        more = document.getElementById('inv-more'), moreText = document.getElementById('inv-more-text'), moreBtn = document.getElementById('inv-more-btn');
    var PAGE = 500, AUTO_MAX = 20000;   // rows drawn per step; beyond AUTO_MAX drawn rows the page stops adding rows by itself (memory guard)
    // column numbers (the order of rowkeys in lib/html.jq)
    var DB = 0, LEVEL = 1, OTYPE = 2, SCHEMA = 3, OBJ = 4, COL = 5, GRANTEE = 6, LOGIN = 7, PRIV = 8, GRANTABLE = 9, BY = 10, PATH = 11, EFF = 12, SETR = 13, NOTES = 14;
    var ID_ATTR = D.indexOf('role_attribute'), ID_MEMB = D.indexOf('role_membership'), ID_YES = D.indexOf('yes'), ID_NO = D.indexOf('no');
    // the search looks in these columns, in this order (a phrase with spaces may span neighbouring columns, as before)
    var TEXT_COLS = [DB, LEVEL, OTYPE, SCHEMA, OBJ, COL, GRANTEE, PRIV, PATH, NOTES, BY];

    // each role's own server row (role_attribute): the only row with the arrow
    var roleRow = Object.create(null);
    for (var i = 0; i < N; i++) if (C[OTYPE][i] === ID_ATTR && roleRow[D[C[OBJ][i]]] === undefined) roleRow[D[C[OBJ][i]]] = i;

    var idx = [], pos = 0, lower = null;
    function compute() {
      var r = role.value, lv = level.value, d = db.value, q = (text.value || '').trim().toLowerCase();
      var rid = r === '' ? -1 : D.indexOf(r), lid = lv === '' ? -1 : D.indexOf(lv), did = d === '' ? -1 : D.indexOf(d);
      idx = [];
      if ((r !== '' && rid < 0) || (lv !== '' && lid < 0) || (d !== '' && did < 0)) return;
      // one word: mark the matching values once; a phrase with spaces: match the row's values joined by spaces
      if (q !== '' && !lower) lower = D.map(function (s) { return s.toLowerCase(); });
      var mark = null, k;
      if (q !== '' && q.indexOf(' ') === -1) { mark = new Uint8Array(D.length); for (k = 0; k < D.length; k++) if (lower[k].indexOf(q) !== -1) mark[k] = 1; }
      var inSet = q !== '' && 'needs set role'.indexOf(q) !== -1, inEff = q !== '' && 'not effective'.indexOf(q) !== -1;
      for (var i = 0; i < N; i++) {
        if (rid >= 0 && C[GRANTEE][i] !== rid) continue;
        if (lid >= 0 && C[LEVEL][i] !== lid) continue;
        if (did >= 0 && C[DB][i] !== did) continue;
        if (q !== '') {
          var hit = false, c;
          if (mark) {
            for (c = 0; c < TEXT_COLS.length && !hit; c++) if (mark[C[TEXT_COLS[c]][i]]) hit = true;
            if (!hit && inSet && C[SETR][i] === ID_YES) hit = true;
            if (!hit && inEff && C[EFF][i] === ID_NO) hit = true;
          } else {
            var parts = [];
            for (c = 0; c < TEXT_COLS.length; c++) parts.push(lower[C[TEXT_COLS[c]][i]]);
            parts.push(C[SETR][i] === ID_YES ? 'needs set role' : '', C[EFF][i] === ID_NO ? 'not effective' : '');
            hit = parts.join(' ').indexOf(q) !== -1;
          }
          if (!hit) continue;
        }
        idx.push(i);
      }
    }

    function pill(v) { return v === 'yes' ? '<span class="pill yes">yes</span>' : '<span class="pill no">no</span>'; }
    function setpill(v) { return v === 'yes' ? '<span class="pill set">yes</span>' : '<span class="pill no">no</span>'; }
    function hasPanel(n) { return Object.prototype.hasOwnProperty.call(MEM, n); }
    // a role name: the arrow on the role's own server row; elsewhere a link to that row
    function jump(n) { return hasPanel(n) && roleRow[n] !== undefined ? '<button type="button" class="rolejump" data-jump="' + esc(n) + '" title="Go to ' + esc(n) + ': its members and the roles it belongs to">' + esc(n) + '</button>' : esc(n); }
    function arrow(n) { return hasPanel(n) ? '<button type="button" class="rolelink" data-open="' + esc(n) + '" aria-expanded="false" title="Show the members of ' + esc(n) + ' and the roles it belongs to">' + esc(n) + '</button>' : esc(n); }
    function rowHtml(i) {
      var v = function (c) { return D[C[c][i]]; }, ot = C[OTYPE][i];
      var obj = ot === ID_ATTR ? arrow(v(OBJ)) : ot === ID_MEMB ? jump(v(OBJ)) : esc(v(OBJ));
      return '<tr data-i="' + i + '" data-level="' + esc(v(LEVEL)) + '"><td>' + esc(v(DB)) + '</td><td>' + esc(v(LEVEL)) + '</td><td>' + esc(v(OTYPE)) + '</td><td>' + esc(v(SCHEMA)) + '</td><td class="wrap">' + obj + '</td><td>' + esc(v(COL)) + '</td>'
        + '<td>' + (ot === ID_ATTR ? esc(v(GRANTEE)) : jump(v(GRANTEE))) + '</td><td>' + esc(v(LOGIN)) + '</td><td class="wrap">' + esc(v(PRIV)) + '</td><td>' + esc(v(GRANTABLE)) + '</td><td>' + esc(v(BY)) + '</td>'
        + '<td class="wrap">' + esc(v(PATH)) + '</td><td>' + pill(v(EFF)) + '</td><td>' + setpill(v(SETR)) + '</td><td class="notes">' + esc(v(NOTES)) + '</td></tr>';
    }
    function counts() {
      var t = idx.length + ' of ' + N + ' rows';
      inv.textContent = t; shown.textContent = t;
      var left = idx.length - pos;
      more.hidden = left <= 0;
      moreText.textContent = left > 0 ? pos + ' of ' + idx.length + ' rows drawn' + (pos >= AUTO_MAX ? '; narrow the filters, or' : '; scroll for more, or') : '';
    }
    function draw(upTo) {
      var end = Math.min(Math.max(pos + PAGE, upTo === undefined ? 0 : upTo + 1), idx.length), h = '';
      for (var k = pos; k < end; k++) h += rowHtml(idx[k]);
      if (h) tb.insertAdjacentHTML('beforeend', h);
      pos = end; counts();
    }
    function redraw() { closePanel(); tb.innerHTML = ''; pos = 0; compute(); draw(); }
    function nearEnd() { return pos < idx.length && pos < AUTO_MAX; }
    if ('IntersectionObserver' in window) new IntersectionObserver(function (e) { if (e[0].isIntersecting && nearEnd()) draw(); }, { rootMargin: '1500px' }).observe(more);
    else window.addEventListener('scroll', function () { if (nearEnd() && window.innerHeight + window.scrollY > document.body.offsetHeight - 1500) draw(); });
    moreBtn.addEventListener('click', function () { draw(); });

    // the panel under a role's server row: the roles it belongs to, and its members
    function mp(v) { return v === 'yes' ? '<span class="pill yes">yes</span>' : v === 'no' ? '<span class="pill no">no</span>' : v === 'unknown' ? '<span class="pill set">unknown</span>' : '<span class="muted">-</span>'; }
    function yn(b) { return mp(b ? 'yes' : 'no'); }
    function flags(risky, stale) {
      var f = risky.map(function (x) { return '<span class="pill risk" title="Risky: ' + esc(x) + '">' + esc(x) + '</span>'; })
        .concat(stale.map(function (x) { return '<span class="pill stale" title="Stale: ' + esc(x) + '">' + esc(x) + '</span>'; }));
      return f.length ? f.join(' ') : '<span class="muted">-</span>';
    }
    function count(l, f) { return l.filter(f).length; }
    function panelHtml(n) {
      var m = MEM[n], h = '';
      if (m.b.length) {
        var bd = count(m.b, function (x) { return x.direct; });
        h += '<div class="mtitle">Roles ' + esc(n) + ' belongs to <span class="q">&middot; ' + m.b.length + (m.b.length === 1 ? ' role' : ' roles') + ' (' + bd + ' direct, ' + (m.b.length - bd) + ' only through other roles) &middot; ' + count(m.b, function (x) { return x.risky.length; }) + ' risky</span></div>'
          + '<table class="members"><thead><tr><th>Role</th><th>How it got in</th><th>Inherits without SET ROLE</th><th>SET ROLE</th><th>Admin option</th><th>Risky, gained through it</th></tr></thead><tbody>'
          + m.b.map(function (x) { return '<tr><td>' + jump(x.role) + ' <span class="q">(' + esc(x.role_type) + ')</span></td><td class="wrap">' + esc(x.how) + '</td><td>' + yn(x.inherits) + '</td><td>' + yn(x.set) + '</td><td>' + yn(x.admin) + '</td><td class="flags">' + flags(x.risky, []) + '</td></tr>'; }).join('')
          + '</tbody></table>';
      }
      if (m.m.length) {
        var n2 = m.m.length, lg = count(m.m, function (x) { return x.can_login; }), md = count(m.m, function (x) { return x.direct; });
        h += '<div class="mtitle"' + (h ? ' style="margin-top:12px"' : '') + '>Members of ' + esc(n) + ' <span class="q">&middot; ' + n2 + ' members (' + lg + ' logins, ' + (n2 - lg) + ' groups; ' + md + ' direct, ' + (n2 - md) + ' only through other roles) &middot; '
          + count(m.m, function (x) { return x.risky.length; }) + ' risky &middot; ' + count(m.m, function (x) { return x.stale.length; }) + ' with stale flags</span></div>'
          + '<table class="members"><thead><tr><th>Member</th><th>How it got in</th><th>Can log in</th><th>Inherits without SET ROLE</th><th>Admin option</th><th>Connected now</th><th>Flags</th></tr></thead><tbody>'
          + m.m.map(function (x) { return '<tr><td>' + jump(x.member) + ' <span class="q">(' + esc(x.member_type) + ')</span></td><td class="wrap">' + esc(x.how) + '</td><td>' + yn(x.can_login) + '</td><td>' + yn(x.inherits) + '</td><td>' + yn(x.admin) + (x.admin_note ? ' <span class="q">(' + esc(x.admin_note) + ')</span>' : '') + '</td><td>' + mp(x.connected_now) + '</td><td class="flags">' + flags(x.risky, x.stale) + '</td></tr>'; }).join('')
          + '</tbody></table>';
      }
      return h;
    }
    function closePanel() {
      var p = tb.querySelector('tr.mrow'); if (p) p.remove();
      var b = tb.querySelector('button.rolelink[aria-expanded="true"]'); if (b) b.setAttribute('aria-expanded', 'false');
    }
    function openPanel(tr, btn) {
      var was = btn.getAttribute('aria-expanded') === 'true';
      closePanel(); if (was) return;
      var r = document.createElement('tr'); r.className = 'mrow';
      var td = document.createElement('td'); td.colSpan = tr.children.length; td.innerHTML = panelHtml(btn.getAttribute('data-open'));
      r.appendChild(td); tr.parentNode.insertBefore(r, tr.nextElementSibling); btn.setAttribute('aria-expanded', 'true');
    }
    // a role name elsewhere: go to the role's own row (clearing the filters when they hide it) and open its panel
    function goTo(n) {
      var ri = roleRow[n]; if (ri === undefined) return;
      var k = idx.indexOf(ri);
      if (k < 0) { role.value = ''; level.value = ''; db.value = ''; text.value = ''; markPick(''); redraw(); k = idx.indexOf(ri); }
      if (k < 0) return;
      if (k >= pos) draw(k);
      var tr = tb.querySelector('tr[data-i="' + ri + '"]'); if (!tr) return;
      var btn = tr.querySelector('button.rolelink');
      if (btn && btn.getAttribute('aria-expanded') !== 'true') openPanel(tr, btn);
      var bar = document.querySelector('.toolbar');
      window.scrollTo(0, tr.getBoundingClientRect().top + window.scrollY - (bar ? bar.offsetHeight : 0) - 60);
      tr.classList.add('flash'); setTimeout(function () { tr.classList.remove('flash'); }, 1600);
      if (btn) btn.focus({ preventScroll: true });
    }
    tb.addEventListener('click', function (e) {
      var o = e.target.closest('button.rolelink'), j = e.target.closest('button.rolejump');
      if (o) openPanel(o.closest('tr'), o); else if (j) goTo(j.getAttribute('data-jump'));
    });

    role.addEventListener('change', redraw); level.addEventListener('change', redraw); db.addEventListener('change', function () { markPick(db.value); redraw(); });
    var tm = null; text.addEventListener('input', function () { clearTimeout(tm); tm = setTimeout(redraw, 120); });
    // the database list: a click filters the table to that database, a second click clears it
    var picks = Array.prototype.slice.call(document.querySelectorAll('tr.dbpick'));
    function markPick(v) { picks.forEach(function (p) { p.classList.toggle('selected', v !== '' && p.getAttribute('data-pick') === v); }); }
    function setDb(v) {
      db.value = v; markPick(v); redraw();
      var el = document.getElementById('inventory'); if (v && el) el.scrollIntoView({ block: 'start', behavior: 'smooth' });
    }
    picks.forEach(function (p) {
      p.addEventListener('click', function () { var v = p.getAttribute('data-pick'); setDb(db.value === v ? '' : v); });
      p.addEventListener('keydown', function (e) { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); p.click(); } });
    });
    redraw();
  })();

  // jumping to the table must not hide its title behind the sticky filter bar
  var bar = document.querySelector('.toolbar');
  function placeBar() { if (bar) root.style.setProperty('--toolbar-h', bar.offsetHeight + 'px'); }
  placeBar();
  window.addEventListener('resize', placeBar);

  function setTheme(t) {
    root.setAttribute('data-theme', t);
    document.querySelectorAll('[data-theme-btn]').forEach(function (b) {
      b.setAttribute('aria-pressed', b.getAttribute('data-theme-btn') === t ? 'true' : 'false');
    });
  }
  document.querySelectorAll('[data-theme-btn]').forEach(function (b) {
    b.addEventListener('click', function () { setTheme(b.getAttribute('data-theme-btn')); });
  });
})();
