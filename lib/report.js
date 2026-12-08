(function () {
  var root = document.documentElement;
  var role = document.getElementById('f-role');
  var level = document.getElementById('f-level');
  var db = document.getElementById('f-db');
  var text = document.getElementById('f-text');
  var shown = document.getElementById('shown');
  var inv = document.getElementById('inv-count');
  var rows = Array.prototype.slice.call(document.querySelectorAll('tbody tr[data-level]'));
  var picks = Array.prototype.slice.call(document.querySelectorAll('tr.dbpick'));

  // the --members-of page has no filter bar and no privilege table: only the members code below runs there
  var filtering = !!(role && level && db && text && shown && inv);

  function apply() {
    closeMembers();
    var r = role.value, lv = level.value, d = db.value, q = (text.value || '').trim().toLowerCase();
    var n = 0;
    rows.forEach(function (tr) {
      var ok = true;
      if (r && tr.getAttribute('data-role') !== r) ok = false;
      if (ok && lv && tr.getAttribute('data-level') !== lv) ok = false;
      if (ok && d && tr.getAttribute('data-db') !== d) ok = false;
      if (ok && q && (tr.getAttribute('data-text') || '').indexOf(q) === -1) ok = false;
      tr.classList.toggle('hide', !ok);
      if (ok) n++;
    });
    shown.textContent = n + ' of ' + rows.length + ' rows';
    inv.textContent = n + ' of ' + rows.length + ' rows';
    picks.forEach(function (p) {
      p.classList.toggle('selected', d && p.getAttribute('data-pick') === d);
    });
  }

  function setDb(value) {
    db.value = value;
    apply();
    var invEl = document.getElementById('inventory');
    if (value && invEl) invEl.scrollIntoView({block: 'start', behavior: 'smooth'});
  }

  if (filtering) {
  role.addEventListener('change', apply);
  level.addEventListener('change', apply);
  db.addEventListener('change', apply);
  text.addEventListener('input', apply);
  picks.forEach(function (p) {
    p.addEventListener('click', function () {
      var v = p.getAttribute('data-pick');
      setDb(db.value === v ? '' : v);
    });
    p.addEventListener('keydown', function (e) {
      if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); p.click(); }
    });
  });
  apply();
  }

  // role members: a role name marked with an arrow opens its members right under its row (click again to close)
  var stores = new Map();
  document.querySelectorAll('template[data-members-for]').forEach(function (t) { stores.set(t.getAttribute('data-members-for'), t); });
  function closeMembers() {
    document.querySelectorAll('tr.mrow').forEach(function (r) { r.remove(); });
    document.querySelectorAll('button.rolelink[aria-expanded="true"]').forEach(function (b) { b.setAttribute('aria-expanded', 'false'); });
  }
  document.querySelectorAll('button.rolelink').forEach(function (b) {
    b.addEventListener('click', function () {
      var tr = b.closest('tr');
      var wasOpen = b.getAttribute('aria-expanded') === 'true';
      closeMembers();
      var t = stores.get(b.getAttribute('data-members'));
      if (wasOpen || !t) return;
      var row = document.createElement('tr');
      row.className = 'mrow';
      var td = document.createElement('td');
      td.colSpan = tr.children.length;
      td.appendChild(t.content.cloneNode(true));
      row.appendChild(td);
      tr.parentNode.insertBefore(row, tr.nextElementSibling);
      b.setAttribute('aria-expanded', 'true');
    });
  });

  // jumping to the table must not hide its title behind the sticky filter bar
  var bar = document.querySelector('.toolbar');
  function placeBar() { if (bar) root.style.setProperty('--toolbar-h', bar.offsetHeight + 'px'); }
  placeBar();
  window.addEventListener("resize", placeBar);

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
