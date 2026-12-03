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

  function apply() {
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
