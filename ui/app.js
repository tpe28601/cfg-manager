/* Agents Cfg Manager 1.3 前端（ui-kit 4.0）
 * 4 個分頁：打包／還原／部署複製／紀錄。設定檔在頁首。
 * 條件一改就自動預覽（只讀檔案、不建資料夾）；執行前若預覽過期會先重算。
 * Hub 的 CSP 是 style-src 'self'：innerHTML 裡不要寫 style="…"。 */
(function () {
  'use strict';
  var $ = function (s, r) { return (r || document).querySelector(s); };
  var $$ = function (s, r) { return Array.prototype.slice.call((r || document).querySelectorAll(s)); };
  function esc(t) { return String(t == null ? '' : t).replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }
  function ic(n, s) { return window.TbIcons ? TbIcons.svg(n, { size: s || 16 }) : ''; }
  function fmt(b) {
    b = Number(b) || 0;
    if (b < 1024) return b + ' B';
    if (b < 1048576) return (b / 1024).toFixed(b < 10240 ? 1 : 0) + ' KB';
    if (b < 1073741824) return (b / 1048576).toFixed(1) + ' MB';
    return (b / 1073741824).toFixed(2) + ' GB';
  }
  function debounce(fn, ms) { var t = null; return function () { var a = arguments; clearTimeout(t); t = setTimeout(function () { fn.apply(null, a); }, ms); }; }
  function clone(x) { return JSON.parse(JSON.stringify(x)); }
  function show(el, on) { el.hidden = !on; }
  function leaf(p) { p = String(p || ''); var i = Math.max(p.lastIndexOf('\\'), p.lastIndexOf('/')); return i >= 0 ? p.slice(i + 1) : p; }
  // 只看名字猜是不是資料夾：有副檔名（不是 .opencode 這種點開頭）就當檔案
  function isDirLike(p) { var n = leaf(p); if (/[*?]/.test(n)) return false; var i = n.lastIndexOf('.'); return !(i > 0 && /^[A-Za-z0-9]{1,6}$/.test(n.slice(i + 1))); }
  function parentDir(p) { p = String(p || ''); var i = Math.max(p.lastIndexOf('\\'), p.lastIndexOf('/')); return i > 0 ? p.slice(0, i) : ''; }

  /* ---------- 後端 ---------- */
  var inflight = 0;
  function api(path, opts) {
    inflight++;
    return fetch(path, opts || {}).then(function (r) {
      return r.text().then(function (t) {
        var j = null; try { j = t ? JSON.parse(t) : null; } catch (e) { /* 不是 JSON */ }
        if (!r.ok || (j && j.ok === false)) {
          var err = new Error((j && j.error && (j.error.message || j.error)) || ('伺服器回應 ' + r.status));
          err.code = j && j.error && j.error.code; err.status = r.status;
          throw err;
        }
        return j;
      });
    }, function () { var e = new Error('連不到本機服務，請確認 Agents Cfg Manager 還開著'); e.code = 'OFFLINE'; throw e; })
      .finally(function () { inflight--; });
  }
  function post(path, data) {
    return api(path, { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Toolbox-Request': '1' }, body: JSON.stringify(data || {}) });
  }

  /* ---------- 狀態 ---------- */
  var DEF = { project: [], global: [], all: [] };
  var S = {
    defaults: {}, profiles: [], profile: '', dirty: false,
    pack: { sourceRoot: '', items: [], includeAuth: false, zipDir: '', namePattern: '', label: 'project' },
    restore: { zip: '', mode: 'orig', targetRoot: '', backup: true, info: null },
    copy: { sourceRoot: '', targetRoot: '', backup: true, follow: true },   // follow：還沒改過就跟著打包的來源
    recentZips: []
  };
  var busy = false;
  var KIND = { pack: ['package', '打包'], unpack: ['folder-open', '還原'], copy: ['copy', '部署複製'] };
  var STATUS = { ok: '成功', partial: '部分失敗', fail: '失敗' };

  function normItem(x) {
    return { path: String(x.path || ''), enabled: x.enabled !== false, exclude: (x.exclude || []).filter(Boolean).map(String), base: x.base ? String(x.base) : '' };
  }
  function itemsForApi() {
    return S.pack.items.map(function (x) { var o = { path: x.path, enabled: x.enabled, exclude: x.exclude }; if (x.base) o.base = x.base; return o; });
  }
  // 設定檔與「上次條件」共用的格式（命令列也讀這些欄位）
  function snapshot() {
    return {
      sourceRoot: S.pack.sourceRoot, label: S.pack.label, items: itemsForApi(), includeAuth: S.pack.includeAuth,
      zipDir: S.pack.zipDir, namePattern: S.pack.namePattern,
      targetRoot: S.restore.targetRoot, copySourceRoot: S.copy.follow ? '' : S.copy.sourceRoot, copyTargetRoot: S.copy.targetRoot
    };
  }
  function applyData(d) {
    d = d || {};
    S.pack.sourceRoot = d.sourceRoot || S.defaults.suggestedSource || '';
    S.pack.label = d.label || 'project';
    S.pack.items = (d.items && d.items.length ? d.items : DEF.project).map(normItem);
    S.pack.includeAuth = !!d.includeAuth;
    S.pack.zipDir = d.zipDir || S.defaults.zipDir || '';
    S.pack.namePattern = d.namePattern || S.defaults.namePattern || 'agents-cfg_<ts>_<label>.zip';
    S.restore.targetRoot = d.targetRoot || '';
    S.copy.follow = !d.copySourceRoot;
    S.copy.sourceRoot = d.copySourceRoot || S.pack.sourceRoot;
    S.copy.targetRoot = d.copyTargetRoot || '';
  }
  var saveLast = debounce(function () {
    var d = snapshot(); d._profile = S.profile; d._dirty = S.dirty; d.lastZip = S.restore.zip; d.restoreMode = S.restore.mode;
    d.updated = new Date().toISOString().slice(0, 19);
    post('/api/profiles/last', { data: d }).catch(function () { /* 下次再存 */ });
  }, 600);
  function changed(scope) {
    if (S.profile && !S.dirty) { S.dirty = true; renderProfileSel(); }
    saveLast();
    if (scope === 'pack') schedulePack();
    if (scope === 'scope') { renderScope(); schedulePack(); }
    if (scope === 'scope-soft') { updateScopeStats(); renderPresetSeg(); schedulePack(); }
    if (scope === 'scope' || scope === 'scope-soft') { renderCopyChips(); scheduleCopy(); }
    if (scope === 'restore') scheduleRestore();
    if (scope === 'copy') scheduleCopy();
  }

  /* ---------- 分頁 ---------- */
  var pages = tbTabs('#pageTabs', { key: 'acm.page', onChange: function (id) { if (id === 'pg-log') loadHistory(); } });
  document.addEventListener('click', function (e) {
    var t = e.target.closest && e.target.closest('[data-go]'); if (!t) return;
    e.preventDefault(); pages.select(t.dataset.go);
  });

  /* ---------- 設定檔（頁首） ---------- */
  var profileSel = $('#profileSel');
  function renderProfileSel() {
    var html = S.profiles.map(function (n) { return '<option value="' + esc(n) + '">' + esc(n) + '</option>'; }).join('');
    var none = !S.profile ? '（沒有設定檔）' : '（' + S.profile + '・未儲存的變更）';
    if (!S.profile || S.dirty) html += '<option value="__none">' + esc(S.dirty ? none : (S.profiles.length ? '（未儲存）' : '（沒有設定檔）')) + '</option>';
    profileSel.innerHTML = html;
    profileSel.value = (!S.profile || S.dirty) ? '__none' : S.profile;
  }
  profileSel.addEventListener('change', function () {
    var name = profileSel.value;
    if (name === '__none') return;
    var go = S.dirty ? tbConfirm({ title: '換設定檔', message: '目前的變更還沒存。換成「' + name + '」會把來源、範圍、輸出和目標都換掉，要繼續嗎？', accept: '換過去' }) : Promise.resolve(true);
    go.then(function (ok) {
      if (!ok) { renderProfileSel(); return; }
      loadProfile(name);
    });
  });
  function loadProfile(name, quiet) {
    return post('/api/profiles/load', { name: name }).then(function (r) {
      applyData(r.data); S.profile = name; S.dirty = false;
      renderAll(); saveLast(); refreshAllPreviews();
      if (!quiet) tbToast('已載入設定檔「' + name + '」', { kind: 'info' });
    }).catch(function (e) { tbToast(e.message, { kind: 'danger' }); renderProfileSel(); });
  }
  function refreshProfiles() {
    return api('/api/profiles').then(function (r) {
      S.profiles = (r.profiles || []).map(function (p) { return p.name; });
      if (S.profile && S.profiles.indexOf(S.profile) < 0) { S.profile = ''; S.dirty = false; }
      renderProfileSel();
    });
  }
  function checkName(v, except) {
    v = String(v || '');
    if (!v.trim()) return '請輸入名稱';
    if (/[\\/:*?"<>|]/.test(v)) return '名稱不能有 \\ / : * ? " < > |';
    if (v !== v.trim() || /\.$/.test(v)) return '名稱前後不能有空白，結尾不能是「.」';
    if (v === '_last' || /^\.+$/.test(v)) return '不能用「' + v + '」當名稱';
    if (/^(con|prn|aux|nul|com\d|lpt\d)$/i.test(v)) return '「' + v + '」是 Windows 保留名稱';
    if (v.length > 80) return '名稱最多 80 個字';
    var low = v.toLowerCase();
    if (S.profiles.some(function (n) { return n.toLowerCase() === low && n.toLowerCase() !== String(except || '').toLowerCase(); }))
      return '已經有這個名稱，要取代請先選它，再用「用目前畫面覆寫」';
    return '';
  }
  function saveAs() {
    tbPrompt({ title: '另存成新設定檔', message: '會存下來源、範圍、輸出資料夾和還原、複製的目標。網頁和命令列（-Profile）共用。', label: '名稱',
      value: S.profile ? S.profile + ' 複本' : '', validate: function (v) { return checkName(v); }, accept: '儲存' })
      .then(function (v) {
        if (!v) return;
        var d = snapshot(); d.updated = new Date().toISOString().slice(0, 19);
        post('/api/profiles/save', { name: v, data: d }).then(function () {
          S.profile = v; S.dirty = false; return refreshProfiles();
        }).then(function () { saveLast(); tbToast('已儲存設定檔「' + v + '」', { kind: 'ok' }); })
          .catch(function (e) { tbToast(e.message, { kind: 'danger' }); });
      });
  }
  $('#saveAs').addEventListener('click', saveAs);
  var pMenu = tbMenu('#profileMenu', [], { align: 'end', onSelect: function (it) {
    var cur = S.profile;
    if (it.id === 'save') saveAs();
    else if (it.id === 'over') {
      tbConfirm({ title: '覆寫設定檔', message: '用目前的來源、範圍、輸出和目標覆寫「' + cur + '」？', accept: '覆寫' }).then(function (ok) {
        if (!ok) return;
        var d = snapshot(); d.updated = new Date().toISOString().slice(0, 19);
        post('/api/profiles/save', { name: cur, data: d, overwrite: true }).then(function () {
          S.dirty = false; renderProfileSel(); saveLast(); tbToast('已覆寫「' + cur + '」', { kind: 'ok' });
        }).catch(function (e) { tbToast(e.message, { kind: 'danger' }); });
      });
    } else if (it.id === 'ren') {
      tbPrompt({ title: '重新命名', label: '新名稱', value: cur, validate: function (v) { return checkName(v, cur); }, accept: '改名' }).then(function (v) {
        if (!v || v === cur) return;
        post('/api/profiles/rename', { name: cur, newName: v }).then(function () {
          S.profile = v; return refreshProfiles();
        }).then(function () { saveLast(); tbToast('已改名為「' + v + '」', { kind: 'ok' }); })
          .catch(function (e) { tbToast(e.message, { kind: 'danger' }); });
      });
    } else if (it.id === 'del') {
      tbConfirm({ title: '刪除設定檔', message: '刪除「' + cur + '」？畫面上的條件會留著，已打包的 ZIP 和紀錄不受影響。', accept: '刪除', danger: true }).then(function (ok) {
        if (!ok) return;
        post('/api/profiles/delete', { name: cur }).then(function () {
          S.profile = ''; S.dirty = false; return refreshProfiles();
        }).then(function () { saveLast(); tbToast('已刪除「' + cur + '」', { kind: 'ok' }); })
          .catch(function (e) { tbToast(e.message, { kind: 'danger' }); });
      });
    }
  } });
  $('#profileMenu').addEventListener('pointerdown', function () {
    var has = !!S.profile;
    pMenu.setItems([
      { group: has ? '設定檔「' + S.profile + '」' : '設定檔' },
      { label: '另存成新設定檔…', icon: 'save', id: 'save' },
      { label: '用目前畫面覆寫', icon: 'copy', id: 'over', disabled: !has },
      { label: '重新命名…', icon: 'signature', id: 'ren', disabled: !has },
      '-',
      { label: '刪除這個設定檔', icon: 'trash-2', danger: true, id: 'del', disabled: !has }
    ]);
  }, true);

  /* ---------- 資料夾挑選 ---------- */
  function dpFetchDir(path, opts) {
    return post('/api/browse', { path: path || '', scan: !!opts.scan, depth: opts.depth || 2, limit: opts.limit || 50, files: !!opts.files, extensions: opts.extensions || [] })
      .catch(function (e) { return { error: e.message }; });
  }
  function pick(opts) {
    var start = opts.start || '';
    if (opts.mode === 'file' && /\.[^\\/]+$/.test(start)) start = parentDir(start);
    return TbDirPicker.open({ title: opts.title || (opts.mode === 'file' ? '選擇檔案' : '選擇資料夾'), start: start, mode: opts.mode || 'dir',
      extensions: opts.extensions || [], recentKey: opts.recentKey, fetchDir: dpFetchDir });
  }
  // 「最近用過」：只在挑選器選取或執行成功時記住。
  // 不用 TbDirPicker.attachRecent：它在欄位失焦（change）時就記住並插入一列，版面往下跳，剛好按下去的按鈕會按空。
  function recentBox(input, key) {
    var box = document.createElement('div'); box.className = 'tb-recent';
    (input.closest('.tb-input-row') || input).insertAdjacentElement('afterend', box);
    function render() {
      var list = TbDirPicker.recent(key);
      box.hidden = !list.length;
      box.innerHTML = '<span class="tb-recent__label">最近用過</span>' + list.map(function (p, i) {
        return '<button type="button" class="tb-recent__item" data-i="' + i + '" title="' + esc(p) + '"><bdi>' + esc(p) + '</bdi></button>';
      }).join('');
    }
    box.addEventListener('click', function (e) {
      var b = e.target.closest('.tb-recent__item'); if (!b) return;
      input.value = TbDirPicker.recent(key)[+b.dataset.i] || '';
      input.dispatchEvent(new Event('input', { bubbles: true }));
    });
    document.addEventListener('tb-recent-change', function (e) { if (e.detail && e.detail.key === key) render(); });
    render();
  }
  function remember(key, path) { if (path) TbDirPicker.remember(key, path); }
  function bindDir(inputSel, btnSel, key, title) {
    var input = $(inputSel);
    recentBox(input, key);
    $(btnSel).addEventListener('click', function () {
      pick({ start: input.value.trim(), recentKey: key, title: title }).then(function (p) {
        if (!p) return;
        input.value = p; input.dispatchEvent(new Event('input', { bubbles: true }));
      });
    });
  }

  /* =====================================================================
   * 打包
   * ===================================================================== */
  var packSrc = $('#packSrc'), zipDir = $('#zipDir'), namePat = $('#namePat'), authSw = $('#authSw');
  bindDir('#packSrc', '#packSrcBrowse', 'acm.src', '選擇來源資料夾');
  bindDir('#zipDir', '#zipDirBrowse', 'acm.zipdir', '選擇輸出資料夾');
  packSrc.addEventListener('input', function () {
    S.pack.sourceRoot = packSrc.value.trim();
    if (S.copy.follow) { S.copy.sourceRoot = S.pack.sourceRoot; $('#cpSrc').value = S.copy.sourceRoot; scheduleCopy(); }
    changed('pack');
  });
  zipDir.addEventListener('input', function () { S.pack.zipDir = zipDir.value.trim(); changed('pack'); renderName(); });
  namePat.addEventListener('input', function () { S.pack.namePattern = namePat.value.trim(); changed('pack'); renderName(); });
  authSw.addEventListener('change', function () {
    S.pack.includeAuth = authSw.checked;
    if (authSw.checked) tbToast('auth.json 會收在 ZIP 的 .share\\ 底下。這個 ZIP 不要給別人。', { kind: 'warn', ttl: 6000 });
    changed('pack');
  });
  function tsNow() {
    var d = new Date(), p = function (n) { return (n < 10 ? '0' : '') + n; };
    return d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate()) + '-' + p(d.getHours()) + p(d.getMinutes()) + p(d.getSeconds());
  }
  function localName() { return (S.pack.namePattern || 'agents-cfg_<ts>_<label>.zip').split('<ts>').join(tsNow()).split('<label>').join(S.pack.label || 'project'); }
  function renderName() {
    var pv = packPv.result;
    $('#nameOut').textContent = pv && packPv.key === packKey() ? leaf(pv.zipOut) : localName();
  }

  var scanStats = [];   // 與 S.pack.items 同順序的統計（預覽回來才有）
  function presetOf() {
    var cur = JSON.stringify(S.pack.items.map(function (x) { return [x.path.toLowerCase(), x.enabled, x.exclude.join(','), (x.base || '').toLowerCase()]; }));
    var hit = '';
    ['project', 'global', 'all'].forEach(function (k) {
      var d = JSON.stringify(DEF[k].map(function (x) { var n = normItem(x); return [n.path.toLowerCase(), n.enabled, n.exclude.join(','), (n.base || '').toLowerCase()]; }));
      if (d === cur) hit = k;
    });
    return hit;
  }
  function statOf(it, i) {
    var st = scanStats[i] && scanStats[i].path === it.path ? scanStats[i] : null;
    var bad = !!(st && st.error && /不合法/.test(st.error));
    var miss = !!(st && it.enabled && !st.found && !bad);
    return {
      st: st, bad: bad, cls: 'ac-item' + (it.enabled ? '' : ' is-off') + (miss ? ' is-miss' : '') + (bad ? ' is-bad' : ''),
      text: !it.enabled ? '不收' : !st ? '…' : bad ? '路徑不合法' : miss ? '找不到，略過' : st.count + ' 檔 · ' + fmt(st.bytes),
      title: st && st.error && it.enabled ? st.error : ''
    };
  }
  // 預覽回來只更新每列的統計，不重畫整個清單（避免剛好按下去的按鈕被換掉）
  function updateScopeStats() {
    var lis = $$('#scopeList > li');
    if (lis.length !== S.pack.items.length) { renderScope(); return; }
    S.pack.items.forEach(function (it, i) {
      var o = statOf(it, i), li = lis[i], el = li.querySelector('.ac-item__stat');
      li.className = o.cls; el.textContent = o.text; el.className = 'ac-item__stat' + (o.bad ? ' is-bad' : '');
      if (o.title) el.title = o.title; else el.removeAttribute('title');
    });
  }
  function renderScope() {
    var items = S.pack.items;
    $('#scopeList').innerHTML = items.map(function (it, i) {
      var o = statOf(it, i), st = o.st, bad = o.bad, cls = o.cls, stat = o.text;
      var dir = isDirLike(it.path);
      return '<li class="' + cls + '">' +
        '<label class="tb-switch" title="收進來"><input type="checkbox" data-on="' + i + '"' + (it.enabled ? ' checked' : '') + ' aria-label="收錄 ' + esc(it.path) + '"></label>' +
        '<span class="ac-item__path" title="' + esc(it.path) + '">' + ic(dir ? 'folder' : 'file', 15) + '<span>' + esc(it.path) + '</span>' + (it.base ? '<span class="ac-item__base">在 ~\\.config\\opencode</span>' : '') + '</span>' +
        '<span class="ac-item__ex">' + it.exclude.map(function (p, j) {
          return '<span class="tb-chip" title="排除">' + esc(p) + '<button type="button" class="tb-chip__x" data-exdel="' + i + ':' + j + '" aria-label="移除排除 ' + esc(p) + '">' + ic('x', 12) + '</button></span>';
        }).join('') + '<button type="button" class="tb-btn tb-btn--ghost tb-btn--sm ac-addex" data-exadd="' + i + '">' + ic('plus', 12) + '排除</button></span>' +
        '<span class="ac-item__stat' + (bad ? ' is-bad' : '') + '"' + (st && st.error && it.enabled ? ' title="' + esc(st.error) + '"' : '') + '>' + esc(stat) + '</span>' +
        '<span class="ac-item__acts"><button type="button" class="tb-btn tb-btn--ghost tb-btn--icon tb-btn--sm" title="移除這一項" aria-label="移除 ' + esc(it.path) + '" data-del="' + i + '">' + ic('trash-2', 15) + '</button></span></li>';
    }).join('');
    $('#scopeBadge').textContent = items.length + ' 項';
    renderPresetSeg();
  }
  function renderPresetSeg() {
    var pre = presetOf();
    $$('#presetSeg .tb-seg__btn').forEach(function (b) { b.setAttribute('aria-pressed', b.dataset.preset === pre ? 'true' : 'false'); });
  }
  $('#scopeList').addEventListener('change', function (e) {
    var i = e.target.dataset && e.target.dataset.on; if (i == null) return;
    S.pack.items[+i].enabled = e.target.checked; changed('scope-soft');
  });
  $('#scopeList').addEventListener('click', function (e) {
    var d = e.target.closest('[data-del]'), x = e.target.closest('[data-exdel]'), a = e.target.closest('[data-exadd]');
    if (d) {
      var idx = +d.dataset.del, it = S.pack.items.splice(idx, 1)[0]; scanStats.splice(idx, 1); changed('scope');
      tbToast('已移除「' + it.path + '」', { action: { label: '復原', onClick: function () { S.pack.items.splice(idx, 0, it); scanStats.splice(idx, 0, null); changed('scope'); } } });
    }
    if (x) { var p = x.dataset.exdel.split(':'); S.pack.items[+p[0]].exclude.splice(+p[1], 1); changed('scope'); }
    if (a) {
      var target = S.pack.items[+a.dataset.exadd];
      tbPrompt({ title: '排除樣式', message: '「' + target.path + '」裡檔名符合的檔案不收。可用 * ?，多個用逗號分隔。', label: '樣式', placeholder: '*.log, *.tmp', mono: true,
        validate: function (v) { return v.trim() ? '' : '請輸入樣式'; } })
        .then(function (v) {
          if (!v) return;
          v.split(',').forEach(function (s) { s = s.trim(); if (s && target.exclude.indexOf(s) < 0) target.exclude.push(s); });
          changed('scope');
        });
    }
  });
  function itemPathError(p) {
    if (!p) return '請輸入項目路徑';
    if (/^([a-zA-Z]:|[\\/])/.test(p) || /(^|[\\/])\.\.([\\/]|$)/.test(p)) return '要填來源底下的相對路徑，不能用磁碟機代號、開頭的 \\ 或「..」';
    if (/[<>"|]/.test(p)) return '路徑不能有 < > " |';
    if (S.pack.items.some(function (x) { return !x.base && x.path.toLowerCase() === p.toLowerCase(); })) return '範圍裡已經有「' + p + '」';
    return '';
  }
  function addItem() {
    var p = $('#newPath').value.trim(), err = $('#addErr'), msg = itemPathError(p);
    err.textContent = msg; show(err, !!msg); $('#newPath').classList.toggle('is-invalid', !!msg);
    if (msg) return;
    S.pack.items.push({ path: p, enabled: true, exclude: $('#newEx').value.split(',').map(function (s) { return s.trim(); }).filter(Boolean), base: '' });
    scanStats.push(null);
    $('#newPath').value = ''; $('#newEx').value = ''; changed('scope');
  }
  $('#addItem').addEventListener('click', addItem);
  ['#newPath', '#newEx'].forEach(function (s) {
    $(s).addEventListener('keydown', function (e) { if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); addItem(); } });
  });
  $('#newPath').addEventListener('input', function () { if (!$('#addErr').hidden) { $('#addErr').hidden = true; this.classList.remove('is-invalid'); } });
  $$('#presetSeg .tb-seg__btn').forEach(function (b) {
    b.addEventListener('click', function () {
      var k = b.dataset.preset;
      if (presetOf() === k) return;
      var old = clone(S.pack.items), oldLabel = S.pack.label;
      S.pack.items = DEF[k].map(normItem); S.pack.label = k; scanStats = [];
      changed('scope'); renderName();
      tbToast('範圍換成「' + b.textContent + '」', { action: { label: '復原', onClick: function () { S.pack.items = old; S.pack.label = oldLabel; scanStats = []; changed('scope'); renderName(); } } });
    });
  });
  $('#toggleFiles').addEventListener('click', function () {
    var l = $('#packFiles'); l.hidden = !l.hidden;
    this.textContent = l.hidden ? '檔案清單' : '收起清單'; this.setAttribute('aria-expanded', l.hidden ? 'false' : 'true');
  });

  /* ---------- 自動預覽（打包） ---------- */
  var packPv = { key: null, result: null, error: null, seq: 0, pending: null };
  function packReq(dry) {
    return { sourceRoot: S.pack.sourceRoot, items: itemsForApi(), includeAuth: S.pack.includeAuth, zipDir: S.pack.zipDir,
      namePattern: S.pack.namePattern, label: S.pack.label, dryRun: !!dry };
  }
  function packKey() { var r = packReq(true); return JSON.stringify(r); }
  function runPackPreview() {
    var key = packKey(), seq = ++packPv.seq;
    if (!S.pack.sourceRoot) {
      packPv.key = key; packPv.result = null; packPv.error = '請先填來源資料夾'; scanStats = [];
      renderPackPv(); updateScopeStats(); return Promise.resolve(null);
    }
    $('#packPreview').classList.add('ac-pv-busy'); $('#packPvState').textContent = '計算中…';
    var p = post('/api/pack', packReq(true)).then(function (r) {
      if (seq !== packPv.seq) return packPv.pending;
      packPv.key = key; packPv.result = r; packPv.error = null; scanStats = r.items || [];
      return r;
    }, function (e) {
      if (seq !== packPv.seq) return packPv.pending;
      packPv.key = key; packPv.result = null; packPv.error = e.message; scanStats = [];
      return null;
    }).then(function (r) {
      if (seq === packPv.seq) { packPv.pending = null; renderPackPv(); updateScopeStats(); renderCopyChips(); renderName(); }
      return r;
    });
    packPv.pending = p;
    return p;
  }
  var schedulePack = debounce(runPackPreview, 350);
  function packFresh() {
    if (packPv.key === packKey() && !packPv.pending) return Promise.resolve(packPv.result);
    return runPackPreview();
  }
  function renderPackPv() {
    var r = packPv.result, err = packPv.error;
    $('#packPreview').classList.remove('ac-pv-busy');
    $('#packPvState').textContent = err ? '無法預覽' : '改了範圍會自動重算';
    $('#packPvErr').textContent = err || ''; show($('#packPvErr'), !!err);
    var miss = 0;
    if (r) (r.items || []).forEach(function (st, i) { var it = S.pack.items[i]; if (it && it.enabled && !st.found) miss++; });
    $('#mFiles').textContent = r ? r.count : '—';
    $('#mSize').textContent = r ? fmt(r.bytes) : '—';
    $('#mMiss').textContent = r ? miss : '—';
    $('#mEx').textContent = r ? (r.excluded || 0) : '—';
    $('#mMissBox').className = 'tb-metric' + (r && miss ? ' tb-metric--warn' : '');
    var warns = [];
    if (r && r.zipExists) warns.push('輸出資料夾已經有同名的 ZIP，執行時會先問要不要覆蓋。檔名樣式加上 &lt;ts&gt; 就不會重複。');
    if (r && r.authMissing) warns.push('找不到 auth.json（' + esc((S.defaults.shareRoot || '') + '\\auth.json') + '），這次不會收錄。');
    $('#packWarn').innerHTML = warns.map(function (w) { return ic('triangle-alert', 15) + '<span>' + w + '</span>'; }).join('<br>');
    show($('#packWarn'), warns.length > 0);
    $('#packFiles').innerHTML = r ? (r.sample || []).map(function (f) {
      return '<li class="tb-file"><span class="tb-file__icon">' + ic('file', 14) + '</span><span class="tb-file__path">' + esc(f.rel) + '</span><span class="tb-file__src"></span><span class="tb-file__size">' + fmt(f.length) + '</span></li>';
    }).join('') + (r.truncated ? '<li class="tb-file ac-more">只列前 300 筆，打包時全部收進去</li>' : '') + (!r.count ? '<li class="tb-file ac-more">沒有要收的檔案</li>' : '') : '';
    $('#packSum').innerHTML = r ? '<b>' + r.count + ' 檔</b> · ' + fmt(r.bytes) + ' → <span class="tb-mono">' + esc(leaf(r.zipOut)) + '</span>' : esc(err || '—');
    syncRunButtons();
  }

  /* =====================================================================
   * 還原
   * ===================================================================== */
  var drop = $('#zipDrop'), dropErr = $('#zipDropErr');
  function setDropErr(m) { dropErr.textContent = m || ''; show(dropErr, !!m); }
  function pickZip() {
    if (busy) return;
    pick({ mode: 'file', extensions: ['.zip'], start: S.restore.zip || S.pack.zipDir, title: '選擇 ZIP 檔', recentKey: 'acm.zip' }).then(function (p) { if (p) setZip(p); });
  }
  drop.addEventListener('click', pickZip);
  drop.addEventListener('keydown', function (e) { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); pickZip(); } });
  var depth = 0;
  function hasFiles(e) { return e.dataTransfer && Array.prototype.indexOf.call(e.dataTransfer.types || [], 'Files') >= 0; }
  drop.addEventListener('dragenter', function (e) { if (!hasFiles(e)) return; e.preventDefault(); depth++; drop.classList.add('is-over'); });
  drop.addEventListener('dragover', function (e) { if (!hasFiles(e)) return; e.preventDefault(); e.dataTransfer.dropEffect = 'copy'; });
  drop.addEventListener('dragleave', function (e) { if (!hasFiles(e)) return; depth = Math.max(0, depth - 1); if (!depth) drop.classList.remove('is-over'); });
  drop.addEventListener('drop', function (e) {
    if (!hasFiles(e)) return;
    e.preventDefault(); depth = 0; drop.classList.remove('is-over');
    var f = e.dataTransfer.files && e.dataTransfer.files[0];
    if (!f) return;
    if (!/\.zip$/i.test(f.name)) { setDropErr('只收 .zip 檔'); return; }
    // 瀏覽器拿不到完整路徑，只有檔名：到打包資料夾和紀錄裡找
    post('/api/zip/find', { name: f.name }).then(function (r) {
      if (r.path) setZip(r.path);
      else setDropErr('找不到「' + f.name + '」放在哪裡（瀏覽器只給檔名）。請按「選擇檔案…」指定位置。');
    }).catch(function (er) { setDropErr(er.message); });
  });
  function renderRecentZips() {
    var box = $('#recentZips'), list = S.recentZips || [];
    box.innerHTML = '<span class="tb-recent__label">最近打包</span>' + list.map(function (p, i) {
      return '<button type="button" class="tb-recent__item" data-rz="' + i + '" title="' + esc(p) + '"><bdi>' + esc(leaf(p)) + '</bdi></button>';
    }).join('');
    show(box, list.length > 0 && !S.restore.info);
  }
  $('#recentZips').addEventListener('click', function (e) { var b = e.target.closest('[data-rz]'); if (b) setZip(S.recentZips[+b.dataset.rz]); });
  function setZip(p) {
    setDropErr('');
    return api('/api/zip?path=' + encodeURIComponent(p)).then(function (info) {
      S.restore.zip = info.zip; S.restore.info = info;
      if (!info.sourceExists && S.restore.mode === 'orig') S.restore.mode = 'other';
      renderRestore(); changed('restore');
    }).catch(function (e) { S.restore.zip = ''; S.restore.info = null; renderRestore(); setDropErr(e.message); scheduleRestore(); });
  }
  $('#zipClear').addEventListener('click', function () { S.restore.zip = ''; S.restore.info = null; renderRestore(); changed('restore'); });
  $$('input[name=rt]').forEach(function (r) {
    r.addEventListener('change', function () { S.restore.mode = $('input[name=rt]:checked').value; renderRestore(); changed('restore'); });
  });
  bindDir('#rtTarget', '#rtBrowse', 'acm.restore', '選擇還原目標資料夾');
  $('#rtTarget').addEventListener('input', function () { S.restore.targetRoot = this.value.trim(); changed('restore'); });
  $('#rBak').addEventListener('change', function () { S.restore.backup = this.checked; renderRestorePv(); });
  function restoreTarget() {
    var info = S.restore.info;
    if (S.restore.mode === 'orig') return info && info.sourceExists ? info.sourceRoot : '';
    return S.restore.targetRoot;
  }
  function renderRestore() {
    var info = S.restore.info;
    show($('#zipInfo'), !!info); show(drop, !info);
    if (info) {
      var m = info.manifest || {};
      $('#zipName').textContent = leaf(info.zip); $('#zipName').title = info.zip;
      var badge = $('#zipBadge');
      badge.textContent = info.isOcf ? '本工具打包' : '不是本工具打包';
      badge.className = 'tb-badge ' + (info.isOcf ? 'tb-badge--ok' : 'tb-badge--danger');
      var kv = '<dt>位置</dt><dd class="tb-mono">' + esc(parentDir(info.zip)) + '</dd>';
      if (info.isOcf) {
        kv += '<dt>打包時間</dt><dd>' + esc(m.created || '—') + '</dd>' +
          '<dt>原本位置</dt><dd class="tb-mono">' + esc(m.sourceRoot || '—') + (m.sourceRoot && !info.sourceExists ? ' <span class="tb-badge tb-badge--warn">這台電腦上找不到</span>' : '') + '</dd>' +
          '<dt>內容</dt><dd>' + esc(m.label || '—') + ' · ' + info.count + ' 檔 · ' + fmt(info.bytes) + '</dd>' +
          '<dt>auth.json</dt><dd>' + (m.includeAuth ? '有收錄（在 ZIP 的 .share\\，不會自動還原到登入資料夾）' : '沒有收錄') + '</dd>';
      } else kv += '<dt>內容</dt><dd>裡面沒有 manifest.json，無法還原</dd>';
      $('#zipKv').innerHTML = kv;
    }
    var origOk = !!(info && info.sourceExists);
    var origBox = $('#rtOrigBox'), origInput = $('input[name=rt][value=orig]');
    origInput.disabled = !origOk; origBox.classList.toggle('is-disabled', !origOk);
    $('#rtOrigPath').textContent = !info ? '先選 ZIP' : origOk ? info.sourceRoot : (info.sourceRoot ? '這台電腦上沒有 ' + info.sourceRoot : '沒有記錄');
    $('input[name=rt][value=' + S.restore.mode + ']').checked = true;
    show($('#rtOther'), S.restore.mode === 'other');
    $('#rtTarget').value = S.restore.targetRoot;
    $('#rBak').checked = S.restore.backup;
    renderRecentZips();
  }
  var restorePv = { key: null, result: null, error: null, seq: 0, pending: null };
  function restoreReq(dry) { return { zip: S.restore.zip, targetRoot: restoreTarget(), dryRun: !!dry, noBackup: !S.restore.backup }; }
  function restoreKey() { var r = restoreReq(true); delete r.noBackup; return JSON.stringify(r); }
  function runRestorePreview() {
    var key = restoreKey(), seq = ++restorePv.seq, info = S.restore.info;
    var why = !info ? '先選 ZIP' : !info.isOcf ? '這個 ZIP 不能還原' : !restoreTarget() ? '請選還原目標資料夾' : '';
    if (why) { restorePv.key = key; restorePv.result = null; restorePv.error = why; restorePv.soft = true; renderRestorePv(); return Promise.resolve(null); }
    $('#rPvState').textContent = '計算中…';
    var p = post('/api/unpack', restoreReq(true)).then(function (r) {
      if (seq !== restorePv.seq) return restorePv.pending;
      restorePv.key = key; restorePv.result = r; restorePv.error = null; return r;
    }, function (e) {
      if (seq !== restorePv.seq) return restorePv.pending;
      restorePv.key = key; restorePv.result = null; restorePv.error = e.message; restorePv.soft = false; return null;
    }).then(function (r) { if (seq === restorePv.seq) { restorePv.pending = null; renderRestorePv(); } return r; });
    restorePv.pending = p; return p;
  }
  var scheduleRestore = debounce(runRestorePreview, 300);
  function restoreFresh() { return (restorePv.key === restoreKey() && !restorePv.pending) ? Promise.resolve(restorePv.result) : runRestorePreview(); }
  function overList(list, total, ul, det, sum) {
    show(det, total > 0);
    if (!total) return;
    sum.textContent = '會覆蓋的 ' + total + ' 個檔案';
    ul.innerHTML = list.slice(0, 200).map(function (rel) {
      return '<li class="tb-file"><span class="tb-file__icon">' + ic('file', 14) + '</span><span class="tb-file__path">' + esc(rel) + '</span></li>';
    }).join('') + (total > list.length ? '<li class="tb-file ac-more">還有 ' + (total - list.length) + ' 個…</li>' : '');
  }
  function renderRestorePv() {
    var r = restorePv.result, err = restorePv.error;
    $('#rPvState').textContent = r ? '選好 ZIP 和目標就會算' : (restorePv.soft ? err : '無法預覽');
    $('#rPvErr').textContent = restorePv.soft ? '' : (err || ''); show($('#rPvErr'), !!err && !restorePv.soft);
    $('#rNew').textContent = r ? r.new : '—';
    $('#rOver').textContent = r ? r.overwrite : '—';
    $('#rOverSub').textContent = S.restore.backup ? '檔，會先備份' : '檔，直接覆蓋（不備份）';
    var warns = [];
    if (r && r.willCreate) warns.push('目標資料夾還不存在，執行時會建立。');
    if (r && r.unsafeSkipped) warns.push('ZIP 裡有 ' + r.unsafeSkipped + ' 個檔案的路徑不安全（例如含「..」或「:」），會略過。');
    $('#rWarn').innerHTML = warns.map(function (w) { return ic('info', 15) + '<span>' + esc(w) + '</span>'; }).join('<br>');
    show($('#rWarn'), warns.length > 0);
    overList(r ? r.overwriteList || [] : [], r ? r.overwrite : 0, $('#rOverList'), $('#rOverDetails'), $('#rOverSum'));
    $('#rSum').innerHTML = r ? '<b>' + r.count + ' 檔</b>（新增 ' + r.new + '、覆蓋 ' + r.overwrite + '）→ <span class="tb-mono">' + esc(r.targetRoot) + '</span>' : esc(err || '—');
    syncRunButtons();
  }

  /* =====================================================================
   * 部署複製
   * ===================================================================== */
  bindDir('#cpSrc', '#cpSrcBrowse', 'acm.src', '選擇來源資料夾');
  bindDir('#cpTgt', '#cpTgtBrowse', 'acm.copy', '選擇目標資料夾');
  $('#cpSrc').addEventListener('input', function () { S.copy.sourceRoot = this.value.trim(); S.copy.follow = false; changed('copy'); });
  $('#cpTgt').addEventListener('input', function () { S.copy.targetRoot = this.value.trim(); changed('copy'); });
  $('#cBak').addEventListener('change', function () { S.copy.backup = this.checked; renderCopyPv(); });
  var copyPv = { key: null, result: null, error: null, seq: 0, pending: null };
  function copyReq(dry) { return { sourceRoot: S.copy.sourceRoot, targetRoot: S.copy.targetRoot, items: itemsForApi(), dryRun: !!dry, noBackup: !S.copy.backup }; }
  function copyKey() { var r = copyReq(true); delete r.noBackup; return JSON.stringify(r); }
  function runCopyPreview() {
    var key = copyKey(), seq = ++copyPv.seq;
    var why = !S.copy.sourceRoot ? '請填來源資料夾' : !S.copy.targetRoot ? '請填目標資料夾' : '';
    if (why) { copyPv.key = key; copyPv.result = null; copyPv.error = why; copyPv.soft = true; renderCopyPv(); return Promise.resolve(null); }
    $('#cPvState').textContent = '計算中…';
    var p = post('/api/copy', copyReq(true)).then(function (r) {
      if (seq !== copyPv.seq) return copyPv.pending;
      copyPv.key = key; copyPv.result = r; copyPv.error = null; return r;
    }, function (e) {
      if (seq !== copyPv.seq) return copyPv.pending;
      copyPv.key = key; copyPv.result = null; copyPv.error = e.message; copyPv.code = e.code; copyPv.soft = false; return null;
    }).then(function (r) { if (seq === copyPv.seq) { copyPv.pending = null; renderCopyPv(); renderCopyChips(); } return r; });
    copyPv.pending = p; return p;
  }
  var scheduleCopy = debounce(runCopyPreview, 350);
  function copyFresh() { return (copyPv.key === copyKey() && !copyPv.pending) ? Promise.resolve(copyPv.result) : runCopyPreview(); }
  function note(el, kind, text) {
    if (!text) { el.hidden = true; return; }
    el.hidden = false; el.className = 'ac-note' + (kind ? ' ac-note--' + kind : '');
    el.innerHTML = ic(kind === 'bad' ? 'circle-x' : kind === 'warn' ? 'triangle-alert' : kind === 'muted' ? 'info' : 'circle-check', 15) + '<span>' + esc(text) + '</span>';
  }
  function renderCopyPv() {
    var r = copyPv.result, err = copyPv.error, code = copyPv.code || '';
    $('#cPvState').textContent = r ? '填好來源和目標就會算' : (copyPv.soft ? err : '無法預覽');
    var srcErr = !r && !copyPv.soft && /^SOURCE/.test(code), tgtErr = !r && !copyPv.soft && !srcErr;
    $('#cPvErr').textContent = (!copyPv.soft && err) ? err : ''; show($('#cPvErr'), !!err && !copyPv.soft && !srcErr && !tgtErr);
    var miss = 0, found = 0;
    if (r) (r.items || []).forEach(function (st, i) { var it = S.pack.items[i]; if (it && it.enabled) { if (st.found) found++; else miss++; } });
    note($('#cpSrcNote'), srcErr ? 'bad' : r ? '' : 'muted', srcErr ? err : r ? '找到 ' + found + ' 項、' + r.count + ' 檔' : (S.copy.sourceRoot ? '' : ''));
    note($('#cpTgtNote'), tgtErr ? 'bad' : r && r.willCreate ? 'warn' : '', tgtErr ? err : r ? (r.willCreate ? '資料夾還不存在，執行時會建立' : '資料夾存在，不在來源裡面') : '');
    $('#cNew').textContent = r ? r.new : '—';
    $('#cOver').textContent = r ? r.overwrite : '—';
    $('#cOverSub').textContent = S.copy.backup ? '檔，會先備份' : '檔，直接覆蓋（不備份）';
    $('#cMiss').textContent = r ? miss : '—';
    $('#cMissBox').className = 'tb-metric' + (r && miss ? ' tb-metric--warn' : '');
    overList(r ? r.overwriteList || [] : [], r ? r.overwrite : 0, $('#cOverList'), $('#cOverDetails'), $('#cOverSum'));
    $('#cSum').innerHTML = r ? '<b>' + r.count + ' 檔</b>（新增 ' + r.new + '、覆蓋 ' + r.overwrite + '）→ <span class="tb-mono">' + esc(r.targetRoot) + '</span>' : esc(err || '—');
    syncRunButtons();
  }
  function renderCopyChips() {
    var r = copyPv.result;
    var on = S.pack.items.map(function (x, i) { return [x, i]; }).filter(function (p) { return p[0].enabled; });
    $('#copyChips').innerHTML = on.length ? on.map(function (p) {
      var x = p[0], st = r && r.items && r.items[p[1]];
      var dir = isDirLike(x.path);
      return '<span class="tb-chip">' + ic(dir ? 'folder' : 'file', 13) + esc(x.path) + (st && !st.found ? ' <span class="tb-badge tb-badge--warn">找不到</span>' : '') + '</span>';
    }).join('') : '<span class="tb-muted tb-small">範圍是空的，到「打包」加項目。</span>';
  }

  /* =====================================================================
   * 執行（打包／還原／複製）
   * ===================================================================== */
  function syncRunButtons() {
    var pr = packPv.result, rr = restorePv.result, cr = copyPv.result;
    $('#packRun').disabled = busy || !pr || !pr.count;
    $('#restoreRun').disabled = busy || !rr || !rr.count;
    $('#copyRun').disabled = busy || !cr || !cr.count;
    $('#saveAs').disabled = busy;
    drop.classList.toggle('is-busy', busy);
  }
  function setBusy(b, btn) {
    busy = b;
    $$('.ac-dock .tb-btn--primary').forEach(function (x) { x.classList.toggle('is-busy', b && x === btn); });
    syncRunButtons(); paintSvc();
  }
  function showResult(title, r, okMsg, action) {
    var fails = r.failures || [];
    if (r.status === 'ok') { tbToast(okMsg, { kind: 'ok', ttl: 7000, action: action }); return; }
    var head = r.status === 'partial' ? title + '部分失敗：' + r.count + ' 檔成功，' + fails.length + ' 檔沒處理成功。' : title + '失敗：' + fails.length + ' 檔都沒處理成功。';
    tbToast(head, { kind: r.status === 'partial' ? 'warn' : 'danger', ttl: 9000 });
    tbAlert({ title: title + (r.status === 'partial' ? '部分失敗' : '失敗'), message: head + '沒處理成功的檔案都維持原樣。',
      html: '<ul class="ac-fails">' + fails.slice(0, 50).map(function (f) { return '<li>' + esc(f) + '</li>'; }).join('') + '</ul>' +
        (fails.length > 50 ? '<p class="tb-small tb-muted">只列前 50 筆，完整清單在「紀錄」。</p>' : '') });
  }
  function afterRun() {
    api('/api/state').then(function (st) { S.recentZips = st.recentZips || []; renderRecentZips(); }).catch(function () {});
    if (pages.current() === 'pg-log') loadHistory();
    refreshAllPreviews();
  }
  function copyAction(label, path) {
    return path ? { label: label, onClick: function () { TbKit.copy(path, '已複製路徑'); } } : null;
  }

  $('#packRun').addEventListener('click', function () {
    var btn = this;
    if (busy) return;
    packFresh().then(function (pv) {
      if (!pv || !pv.count) { tbToast(packPv.error || '沒有要收的檔案', { kind: 'warn' }); return; }
      var msg = '把 ' + pv.count + ' 個檔案（' + fmt(pv.bytes) + '）打包成 ' + leaf(pv.zipOut) + '？';
      if (S.pack.includeAuth && !pv.authMissing) msg += '\n裡面會包含 auth.json（登入金鑰）。';
      if (pv.zipExists) msg += '\n已經有同名的 ZIP，會把它覆蓋掉。';
      return tbConfirm({ title: '執行打包', message: msg, accept: pv.zipExists ? '覆蓋並打包' : '打包', danger: !!pv.zipExists }).then(function (ok) {
        if (!ok) return;
        setBusy(true, btn);
        var t = tbToast('打包中…', { kind: 'load', ttl: 0, closable: false });
        var body = packReq(false); body.overwrite = !!pv.zipExists; body.profile = (S.profile && !S.dirty) ? S.profile : '';
        return post('/api/pack', body).then(function (r) {
          t.close();
          if (r.status !== 'fail') { remember('acm.src', S.pack.sourceRoot); remember('acm.zipdir', S.pack.zipDir || parentDir(r.zip)); }
          showResult('打包', r, '打包完成：' + leaf(r.zip) + '（' + r.count + ' 檔，' + fmt(r.zipBytes) + '）', copyAction('複製路徑', r.zip));
        }, function (e) {
          t.close();
          if (e.code === 'ZIP_EXISTS') tbToast('剛剛有人產生了同名的 ZIP，請再按一次「執行打包」確認覆蓋。', { kind: 'warn' });
          else tbAlert({ title: '打包失敗', message: e.message });
        }).finally(function () { setBusy(false); afterRun(); });
      });
    });
  });

  $('#restoreRun').addEventListener('click', function () {
    var btn = this;
    if (busy) return;
    restoreFresh().then(function (pv) {
      if (!pv || !pv.count) { tbToast(restorePv.error || 'ZIP 裡沒有要還原的檔案', { kind: 'warn' }); return; }
      var bak = S.restore.backup;
      var msg = '把 ' + pv.count + ' 個檔案還原到 ' + pv.targetRoot + '？' + (pv.willCreate ? '（資料夾會新建）' : '') +
        (pv.overwrite ? '\n會覆蓋 ' + pv.overwrite + ' 個檔案' + (bak ? '，舊檔先備份。' : '，而且不備份。') : '');
      return tbConfirm({ title: '執行還原', message: msg, accept: '還原', danger: pv.overwrite > 0 && !bak }).then(function (ok) {
        if (!ok) return;
        setBusy(true, btn);
        var t = tbToast('還原中…', { kind: 'load', ttl: 0, closable: false });
        return post('/api/unpack', restoreReq(false)).then(function (r) {
          t.close();
          if (r.status !== 'fail' && S.restore.mode === 'other') remember('acm.restore', S.restore.targetRoot);
          showResult('還原', r, '還原完成：' + r.count + ' 檔' + (r.backupRoot ? '，舊檔在 ' + leaf(r.backupRoot) : ''), copyAction(r.backupRoot ? '複製備份路徑' : '複製目標路徑', r.backupRoot || r.targetRoot));
        }, function (e) { t.close(); tbAlert({ title: '還原失敗', message: e.message }); })
          .finally(function () { setBusy(false); afterRun(); });
      });
    });
  });

  $('#copyRun').addEventListener('click', function () {
    var btn = this;
    if (busy) return;
    copyFresh().then(function (pv) {
      if (!pv || !pv.count) { tbToast(copyPv.error || '沒有要複製的檔案', { kind: 'warn' }); return; }
      var bak = S.copy.backup;
      var msg = '把 ' + pv.count + ' 個檔案從 ' + leaf(S.copy.sourceRoot) + ' 複製到 ' + pv.targetRoot + '？' + (pv.willCreate ? '（資料夾會新建）' : '') +
        (pv.overwrite ? '\n會覆蓋 ' + pv.overwrite + ' 個檔案' + (bak ? '，舊檔先備份。' : '，而且不備份。') : '');
      return tbConfirm({ title: '執行部署複製', message: msg, accept: '複製', danger: pv.overwrite > 0 && !bak }).then(function (ok) {
        if (!ok) return;
        setBusy(true, btn);
        var t = tbToast('複製中…', { kind: 'load', ttl: 0, closable: false });
        var body = copyReq(false); body.profile = (S.profile && !S.dirty) ? S.profile : '';
        return post('/api/copy', body).then(function (r) {
          t.close();
          if (r.status !== 'fail') { remember('acm.src', S.copy.sourceRoot); remember('acm.copy', S.copy.targetRoot); }
          showResult('部署複製', r, '部署複製完成：' + r.count + ' 檔' + (r.backupRoot ? '，舊檔在 ' + leaf(r.backupRoot) : ''), copyAction(r.backupRoot ? '複製備份路徑' : '複製目標路徑', r.backupRoot || r.targetRoot));
        }, function (e) { t.close(); tbAlert({ title: '部署複製失敗', message: e.message }); })
          .finally(function () { setBusy(false); afterRun(); });
      });
    });
  });

  /* =====================================================================
   * 紀錄
   * ===================================================================== */
  var LOG = [], logFilter = 'all';
  function dayLabel(t) {
    var d = String(t || '').slice(0, 10), now = new Date();
    var p = function (n) { return (n < 10 ? '0' : '') + n; };
    var today = now.getFullYear() + '-' + p(now.getMonth() + 1) + '-' + p(now.getDate());
    var y = new Date(now.getTime() - 86400000), yest = y.getFullYear() + '-' + p(y.getMonth() + 1) + '-' + p(y.getDate());
    if (d === today) return '今天';
    if (d === yest) return '昨天';
    var parts = d.split('-');
    return parts.length === 3 ? (parts[0] !== String(now.getFullYear()) ? parts[0] + ' 年 ' : '') + (+parts[1]) + ' 月 ' + (+parts[2]) + ' 日' : d;
  }
  function loadHistory() {
    return api('/api/history').then(function (r) { LOG = r.entries || []; renderLog(); })
      .catch(function (e) { tbToast(e.message, { kind: 'danger' }); });
  }
  function renderLogChips() {
    var n = { all: LOG.length, pack: 0, unpack: 0, copy: 0 };
    LOG.forEach(function (e) { if (n[e.action] != null) n[e.action]++; });
    $('#logChips').innerHTML = [['all', '全部'], ['pack', '打包'], ['unpack', '還原'], ['copy', '複製']].map(function (k) {
      return '<button type="button" class="tb-chip" data-value="' + k[0] + '" aria-pressed="' + (logFilter === k[0]) + '">' + k[1] + ' <span class="tb-chip__n">' + n[k[0]] + '</span></button>';
    }).join('');
  }
  tbChips('#logChips', { mode: 'single', onChange: function (v) { logFilter = (v && v[0]) || 'all'; renderLog(); } });
  function renderLog() {
    renderLogChips();
    var day = null, html = '', list = LOG.filter(function (e) { return logFilter === 'all' || e.action === logFilter; });
    list.forEach(function (e) {
      var dl = dayLabel(e.time);
      if (dl !== day) { day = dl; html += '<li class="tb-timeline__group">' + esc(day) + '</li>'; }
      var i = LOG.indexOf(e), k = KIND[e.action] || ['file', e.action], st = e.status || 'ok';
      var tone = st === 'fail' ? 'danger' : st === 'partial' ? 'warn' : 'ok';
      var title = k[1] + (e.action === 'pack' && e.detail ? ' · ' + e.detail : '');
      var sub = st === 'fail' && !e.count ? '' : e.count + ' 檔' + (e.bytes ? ' · ' + fmt(e.bytes) + (e.action === 'pack' ? '（ZIP）' : '') : '');
      if (st === 'partial') sub += '，' + (e.failureCount || (e.failures || []).length) + ' 檔失敗';
      var fails = e.failures || [];
      html += '<li class="tb-timeline__item tb-timeline__item--' + tone + '"><span class="tb-timeline__time">' + esc(String(e.time || '').slice(11, 16)) + '</span><span class="tb-timeline__dot"></span><div>' +
        '<div class="tb-timeline__title"><span class="ac-tl-kind">' + ic(k[0], 15) + esc(title) +
          (st !== 'ok' ? ' <span class="tb-badge tb-badge--' + (st === 'fail' ? 'danger' : 'warn') + '">' + esc(STATUS[st] || st) + '</span>' : '') +
          (e.profile ? ' <span class="tb-badge">' + esc(e.profile) + '</span>' : '') + '</span></div>' +
        (sub ? '<div class="tb-timeline__sub">' + esc(sub) + '</div>' : '') +
        (e.error ? '<div class="ac-tl-err">' + esc(e.error) + '</div>' : '') +
        '<div class="ac-tl-path">' + esc(e.source || '—') + ' → ' + esc(e.target || '—') + '</div>' +
        (fails.length ? '<details' + (st !== 'ok' ? ' open' : '') + '><summary>失敗的 ' + (e.failureCount || fails.length) + ' 個檔案</summary><ul class="ac-fails">' + fails.map(function (f) { return '<li>' + esc(f) + '</li>'; }).join('') + '</ul></details>' : '') +
        (e.cli ? '<details><summary>命令列指令</summary><pre class="ac-tl-cli">' + esc(e.cli) + '</pre></details>' : '') +
        '<div class="ac-tl-acts">' +
          (e.cli ? '<button type="button" class="tb-btn tb-btn--sm" data-cli="' + i + '">' + ic('terminal', 14) + '複製指令</button>' : '') +
          (e.params ? '<button type="button" class="tb-btn tb-btn--sm" data-redo="' + i + '">' + ic('refresh-cw', 14) + '用同樣條件再做一次</button>' : '') +
          (e.target ? '<button type="button" class="tb-btn tb-btn--ghost tb-btn--sm" data-tb-copy="' + esc(e.target) + '">' + ic('copy', 14) + (e.action === 'pack' ? '複製 ZIP 路徑' : '複製目標路徑') + '</button>' : '') +
          '<button type="button" class="tb-btn tb-btn--ghost tb-btn--icon tb-btn--sm" data-hdel="' + i + '" title="刪除這筆紀錄" aria-label="刪除這筆紀錄">' + ic('trash-2', 14) + '</button>' +
          (!e.cli && e.cliHint ? '<span class="ac-tl-hint">' + esc(e.cliHint) + '</span>' : '') +
        '</div></div></li>';
    });
    $('#timeline').innerHTML = html;
    show($('#logEmpty'), !list.length);
    $('#logEmpty').textContent = LOG.length ? '這個分類沒有紀錄。' : '還沒有紀錄。打包、還原或複製之後會出現在這裡。';
    $('#logCount').textContent = list.length + ' 筆';
  }
  $('#timeline').addEventListener('click', function (ev) {
    var c = ev.target.closest('[data-cli]'), r = ev.target.closest('[data-redo]'), d = ev.target.closest('[data-hdel]');
    if (c) TbKit.copy(LOG[+c.dataset.cli].cli, '已複製命令列指令');
    if (r) redo(LOG[+r.dataset.redo]);
    if (d) {
      var e = LOG[+d.dataset.hdel];
      post('/api/history/delete', { id: e.id }).then(loadHistory).catch(function (er) { tbToast(er.message, { kind: 'danger' }); });
    }
  });
  function redo(e) {
    var p = e.params || {};
    if (e.action === 'unpack') {
      S.restore.targetRoot = p.targetRoot || ''; S.restore.backup = !p.noBackup;
      setZip(p.zip).then(function () {
        var info = S.restore.info;
        S.restore.mode = info && info.sourceExists && String(info.sourceRoot).toLowerCase() === String(p.targetRoot || '').toLowerCase() ? 'orig' : 'other';
        renderRestore(); changed('restore');
      });
      pages.select('pg-restore');
    } else {
      if (p.items) { S.pack.items = p.items.map(normItem); scanStats = []; }
      if (e.action === 'pack') {
        S.pack.sourceRoot = p.sourceRoot || S.pack.sourceRoot; S.pack.includeAuth = !!p.includeAuth;
        if (p.zipDir) S.pack.zipDir = p.zipDir;
        if (p.namePattern) S.pack.namePattern = p.namePattern;
        if (p.label) S.pack.label = p.label;
      } else {
        S.copy.sourceRoot = p.sourceRoot || S.copy.sourceRoot; S.copy.follow = false; S.copy.targetRoot = p.targetRoot || S.copy.targetRoot; S.copy.backup = !p.noBackup;
      }
      if (S.profile) S.dirty = true;
      renderAll(); saveLast(); refreshAllPreviews();
      pages.select(e.action === 'pack' ? 'pg-pack' : 'pg-copy');
    }
    tbToast('已帶入這次的條件' + (e.action === 'copy' && p.items ? '（範圍也一起換了）' : '') + '，確認預覽後再執行', { kind: 'info' });
  }
  tbMenu('#logMenu', [
    { label: '重新整理', icon: 'refresh-cw', id: 'reload' },
    '-',
    { label: '清空全部紀錄', icon: 'trash-2', danger: true, id: 'clear' }
  ], { align: 'end', onSelect: function (it) {
    if (it.id === 'reload') { loadHistory(); return; }
    tbConfirm({ title: '清空紀錄', message: '刪除全部 ' + LOG.length + ' 筆紀錄？已打包的 ZIP 和備份不受影響。', accept: '清空', danger: true }).then(function (ok) {
      if (!ok) return;
      post('/api/history/clear', {}).then(loadHistory).catch(function (e) { tbToast(e.message, { kind: 'danger' }); });
    });
  } });

  /* =====================================================================
   * 畫面同步、初始化
   * ===================================================================== */
  function renderAll() {
    packSrc.value = S.pack.sourceRoot; zipDir.value = S.pack.zipDir; namePat.value = S.pack.namePattern; authSw.checked = S.pack.includeAuth;
    $('#cpSrc').value = S.copy.sourceRoot; $('#cpTgt').value = S.copy.targetRoot; $('#cBak').checked = S.copy.backup;
    renderProfileSel(); renderScope(); renderName(); renderCopyChips(); renderRestore();
  }
  function refreshAllPreviews() { runPackPreview(); runCopyPreview(); runRestorePreview(); }

  // 服務狀態：執行中伺服器在忙，不算「沒回應」
  var svcOk = null;
  function paintSvc() {
    var dot = $('#svcDot'), txt = $('#svcText');
    if (busy) { dot.className = 'tb-dot tb-dot--warn'; txt.textContent = '處理中…'; return; }
    dot.className = 'tb-dot ' + (svcOk === null ? '' : svcOk ? 'tb-dot--ok' : 'tb-dot--danger');
    txt.textContent = svcOk === null ? '連線中…' : svcOk ? '服務正常' : '服務沒有回應';
  }
  function poll() {
    if (busy || inflight > 0) { paintSvc(); setTimeout(poll, 4000); return; }
    api('/api/health').then(function (h) { svcOk = !!(h && h.ok); $('#svc').title = '本機服務 127.0.0.1:' + h.port; },
      function () { svcOk = false; }).then(function () { paintSvc(); setTimeout(poll, 5000); });
  }

  // 深淺色：淺色 → 深色 → 跟隨系統
  (function () {
    var btn = $('#modeBtn');
    if (!btn || !window.TbTheme) return;
    var ORDER = ['light', 'dark', 'system'], LABEL = { light: '淺色', dark: '深色', system: '跟隨系統' }, ICON = { light: 'sun', dark: 'moon', system: 'monitor' };
    function paint() {
      var m = TbTheme.get().mode;
      btn.innerHTML = ic(ICON[m] || 'sun'); btn.title = '主題：' + LABEL[m] + '（點一下切換）'; btn.setAttribute('aria-label', btn.title);
    }
    paint();
    document.addEventListener('tb-theme-change', paint);
    btn.addEventListener('click', function () { TbTheme.set(ORDER[(ORDER.indexOf(TbTheme.get().mode) + 1) % ORDER.length]); });
  })();

  Promise.all([api('/api/state'), api('/api/defaults/items'), api('/api/info')]).then(function (res) {
    var st = res[0], d = res[1], info = res[2];
    S.defaults = st.defaults || {}; S.profiles = st.profileNames || []; S.recentZips = st.recentZips || [];
    DEF.project = d.project || []; DEF.global = d.global || []; DEF.all = d.all || [];
    $('#appVer').textContent = info && info.tool ? info.tool.version : '';
    var last = st.last;
    applyData(last);
    if (last) {
      S.profile = last._profile && S.profiles.indexOf(last._profile) >= 0 ? last._profile : '';
      S.dirty = S.profile ? !!last._dirty : false;
      S.restore.mode = last.restoreMode === 'other' ? 'other' : 'orig';
    }
    renderAll();
    if (last && last.lastZip) setZip(last.lastZip).catch(function () {});
    refreshAllPreviews();
  }).catch(function (e) { tbAlert({ title: '無法啟動', message: '讀取設定失敗：' + e.message }); })
    .finally(function () { if (window.TbIcons) TbIcons.render(document); });

  if (!document.documentElement.dataset.embedded) poll();
  TbIcons.render(document);
})();
