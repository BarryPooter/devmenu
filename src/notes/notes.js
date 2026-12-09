// Devmenu notes page. All file access goes through devnotes.ps1: call(type, args) posts a request to the
// WebView2 host and resolves with its answer. The host also pushes messages: theme, show, focus, flush.
'use strict';
const { Editor, codeSyntaxHighlight, Prism } = NotesLib;
const $ = s => document.querySelector(s);
const wv = window.chrome.webview;

let seq = 0;
const waiting = new Map();
function call(type, args = {}) {
  return new Promise((resolve, reject) => {
    const id = ++seq;
    waiting.set(id, { resolve, reject });
    wv.postMessage({ ...args, type, rid: id });
  });
}
wv.addEventListener('message', e => {
  const m = e.data;
  if (m.re) {
    const w = waiting.get(m.re);
    if (!w) return;
    waiting.delete(m.re);
    if (m.ok) w.resolve(m.data); else w.reject(new Error(m.error));
  } else onPush(m);
});
// PowerShell unrolls one-element arrays and sends an empty one as null.
const arr = x => Array.isArray(x) ? x : (x ? [x] : []);

const state = {
  notes: [], projects: [], code: false,
  filter: 'all',          // 'all' | '' (general) | project key
  q: '',
  cur: null,              // { id, scope, mtime }
  dirty: false, loading: false, conflict: false,
  saving: null, again: false, timer: 0, listedAt: 0,
};

// ======================= editor =======================

const editor = new Editor({
  el: $('#ed'), height: '100%', language: 'nl-NL',
  initialEditType: 'wysiwyg', previewStyle: 'tab', usageStatistics: false, autofocus: false,
  placeholder: 'Typ je notitie. De eerste regel wordt de titel.',
  toolbarItems: [['heading', 'bold', 'italic', 'strike'], ['hr', 'quote'], ['ul', 'ol', 'task', 'indent', 'outdent'], ['table', 'image', 'link'], ['code', 'codeblock']],
  plugins: [[codeSyntaxHighlight, { highlighter: Prism }]],
  hooks: { addImageBlobHook: (blob, done) => { saveImage(blob).then(p => p && done(p, '')); return false; } },
  events: { change: onChange },
});

function onChange() {
  if (state.loading || !state.cur) return;
  state.dirty = true;
  status('Niet opgeslagen');
  clearTimeout(state.timer);
  if (!state.conflict) state.timer = setTimeout(() => save(), 800);
}

async function save(force = false) {
  clearTimeout(state.timer);
  if (!state.cur || (!state.dirty && !force)) return;
  if (state.saving) { state.again = true; return state.saving; }
  const cur = state.cur, md = editor.getMarkdown();
  state.dirty = false;
  state.saving = call('save', { id: cur.id, md, mtime: cur.mtime, force })
    .then(r => {
      if (r.status === 'conflict') { state.dirty = true; showConflict(true); status('Niet opgeslagen'); return; }
      showConflict(false);
      const oldId = cur.id;
      Object.assign(cur, { id: r.id, mtime: r.mtime });
      upsert(oldId, { ...r, text: md });   // the answer has no text: we just sent it
      if (!state.dirty) status('Opgeslagen');
    })
    .catch(err => { state.dirty = true; status('Opslaan mislukt', true); toast(err.message, true); })
    .finally(() => { state.saving = null; if (state.again) { state.again = false; save(); } });
  return state.saving;
}

// Leaves the current note: saves it, or removes it when nothing was typed.
async function leave() {
  if (!state.cur) return;
  if (!editor.getMarkdown().trim()) {
    const id = state.cur.id;
    state.cur = null; state.dirty = false;
    state.notes = state.notes.filter(n => n.id !== id);
    await call('delete', { id }).catch(() => {});
    return;
  }
  await save();
}

function setBase(scope) { $('#base').href = 'https://notes.data/' + (scope ? encodeURIComponent(scope) + '/' : ''); }

function load(note) {
  state.loading = true;
  setBase(note.scope);
  editor.setMarkdown(note.text ?? '', false);
  state.cur = { id: note.id, scope: note.scope, mtime: note.mtime };
  state.dirty = false;
  showConflict(false);
  setTimeout(() => { state.loading = false; }, 0);
  status('');
  renderBar(); renderList();
}

async function open(id) {
  if (state.cur && state.cur.id === id) return;
  await leave();
  try { load(await call('open', { id })); }
  catch (err) { toast(err.message, true); await refresh(); }
  showEditor(true);
}

async function create(scope) {
  await leave();
  const n = await call('create', { scope: scope || '' });
  state.notes.unshift(n);
  if (state.filter !== 'all' && state.filter !== n.scope) state.filter = n.scope;
  load(n);
  showEditor(true);
  renderChips();
  editor.focus();
}

async function refresh() {
  state.notes = arr(await call('list'));
  state.listedAt = Date.now();
  if (state.cur && !state.notes.some(n => n.id === state.cur.id)) state.cur = null;
  renderAll();
}

function upsert(oldId, info) {
  const i = state.notes.findIndex(n => n.id === oldId);
  const note = { id: info.id, scope: info.scope, title: info.title, mtime: info.mtime, text: info.text };
  // An autosave of the newest note with the same title changes nothing visible: skip the list rebuild.
  const same = i === 0 && state.notes[0].title === note.title && state.notes[0].id === note.id;
  if (i >= 0) state.notes.splice(i, 1);
  state.notes.unshift(note);
  if (!same) renderList();
}

// ======================= conflicts (edited in VS Code or elsewhere) =======================

function showConflict(on) { state.conflict = on; $('#conflict').hidden = !on; }

// The window got focus: pick up changes made elsewhere. Unsaved edits here are never thrown away silently.
async function checkDisk() {
  if (!state.cur || state.saving) return;
  const cur = state.cur;
  const s = await call('stat', { id: cur.id }).catch(() => null);
  if (!s || state.cur !== cur) return;
  if (!s.exists) { toast('Deze notitie is buiten devmenu verwijderd of hernoemd.', true); state.cur = null; await refresh(); return; }
  if (s.mtime === cur.mtime) return;
  if (state.dirty) { showConflict(true); return; }
  const n = await call('open', { id: cur.id });
  load(n); upsert(cur.id, n);
  toast('Bijgewerkt met de wijzigingen van buiten devmenu.');
}

$('#reload').onclick = async () => { const n = await call('open', { id: state.cur.id }); load(n); upsert(n.id, n); };
$('#overwrite').onclick = () => { showConflict(false); save(true); };

// ======================= list, filter, search =======================

const labelOf = key => key ? (state.projects.find(p => p.key === key)?.label ?? key) : 'Algemeen';

function ago(ms) {
  const s = (Date.now() - ms) / 1000;
  if (s < 60) return 'zojuist';
  if (s < 3600) return `${Math.floor(s / 60)} min geleden`;
  if (s < 86400) return `${Math.floor(s / 3600)} uur geleden`;
  if (s < 7 * 86400) { const d = Math.floor(s / 86400); return d === 1 ? 'gisteren' : `${d} dagen geleden`; }
  return new Date(ms).toLocaleDateString('nl-NL', { day: 'numeric', month: 'short', year: 'numeric' });
}

function visible() {
  const q = state.q.toLowerCase();
  return state.notes.filter(n =>
    (state.filter === 'all' || n.scope === state.filter) &&
    (!q || n.title.toLowerCase().includes(q) || (n.text || '').toLowerCase().includes(q)));
}

// The line around the first hit, for search results.
function snippet(n) {
  const q = state.q.toLowerCase();
  if (!q) return '';
  const line = (n.text || '').split(/\r?\n/).find(l => l.toLowerCase().includes(q));
  if (!line) return '';
  const clean = line.replace(/^\s*(#+|[-*+]|\d+\.|>)\s*/, '').trim();
  const i = clean.toLowerCase().indexOf(q), from = Math.max(0, i - 30);
  return (from ? '...' : '') + clean.slice(from, from + 90);
}

function el(tag, cls, text) { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }

function renderChips() {
  const box = $('#chips');
  box.textContent = '';
  const used = new Set(state.notes.map(n => n.scope));
  const chips = [['all', 'Alles'], ['', 'Algemeen'],
    ...state.projects.filter(p => used.has(p.key) || p.key === state.filter).map(p => [p.key, p.label])];
  for (const [key, label] of chips) {
    const c = el('button', 'chip' + (state.filter === key ? ' on' : ''), label);
    const count = key === 'all' ? state.notes.length : state.notes.filter(n => n.scope === key).length;
    c.append(el('span', 'count', String(count)));
    c.setAttribute('role', 'tab'); c.setAttribute('aria-selected', state.filter === key);
    c.onclick = () => { state.filter = key; renderChips(); renderList(); };
    box.append(c);
  }
}

function renderList() {
  const list = $('#list'), items = visible();
  list.textContent = '';
  for (const n of items) {
    const li = el('li', 'item' + (state.cur && state.cur.id === n.id ? ' on' : ''));
    li.setAttribute('role', 'option'); li.tabIndex = 0; li.dataset.id = n.id;
    li.append(el('div', 'title', n.title));
    const snip = snippet(n);
    if (snip) li.append(el('div', 'snip', snip));
    const meta = el('div', 'meta');
    if (state.filter === 'all') meta.append(el('span', 'tag' + (n.scope ? '' : ' general'), labelOf(n.scope)));
    meta.append(el('span', null, ago(n.mtime)));
    li.append(meta);
    li.onclick = () => open(n.id);
    li.onkeydown = e => { if (e.key === 'Enter') open(n.id); };
    list.append(li);
  }
  const none = state.filter === 'all' || state.filter === '' ? 'Nog geen notities.' : `Nog geen notities voor ${labelOf(state.filter)}.`;
  if (!items.length) list.append(el('li', 'none', state.q ? 'Niets gevonden.' : none));
  $('#emptyText').textContent = none;
  if (!state.cur) showEditor(false);
}

function renderBar() {
  const sel = $('#scope');
  sel.textContent = '';
  const opts = [['', 'Algemeen'], ...state.projects.map(p => [p.key, p.label])];
  if (state.cur && !opts.some(o => o[0] === state.cur.scope)) opts.push([state.cur.scope, state.cur.scope]);   // project no longer configured
  for (const [key, label] of opts) {
    const o = el('option', null, label); o.value = key; sel.append(o);
  }
  if (state.cur) sel.value = state.cur.scope;
  $('#vscode').hidden = !state.code;
}

function renderAll() { renderChips(); renderList(); renderBar(); }

function showEditor(on) { $('#bar').hidden = !on; $('#ed').hidden = !on; $('#empty').hidden = on; if (!on) showConflict(false); }

let statusTimer = 0;
function status(text, bad) {
  const s = $('#status');
  s.textContent = text; s.classList.toggle('bad', !!bad);
  clearTimeout(statusTimer);
  if (text === 'Opgeslagen') statusTimer = setTimeout(() => { s.textContent = ''; }, 2500);
}

let toastTimer = 0;
function toast(text, bad) {
  const t = $('#toast');
  t.textContent = text; t.classList.toggle('bad', !!bad); t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.hidden = true; }, 3500);
}

// ======================= actions =======================

$('#new').onclick = $('#new2').onclick = () => create(state.filter === 'all' ? '' : state.filter);
let searchTimer = 0;
$('#q').oninput = e => { clearTimeout(searchTimer); searchTimer = setTimeout(() => { state.q = e.target.value.trim(); renderList(); }, 120); };

$('#scope').onchange = async e => {
  if (!state.cur) return;
  const scope = e.target.value;
  await save();
  try {
    const r = await call('move', { id: state.cur.id, scope });
    const oldId = state.cur.id;
    Object.assign(state.cur, { id: r.id, scope: r.scope, mtime: r.mtime });
    setBase(r.scope);
    upsert(oldId, r);
    renderChips();
    toast(`Verplaatst naar ${labelOf(r.scope)}.`);
  } catch (err) { toast(err.message, true); e.target.value = state.cur.scope; }
};

$('#del').onclick = async () => {
  if (!state.cur) return;
  const id = state.cur.id, title = state.notes.find(n => n.id === id)?.title ?? '';
  clearTimeout(state.timer);
  state.cur = null; state.dirty = false;
  try { await call('delete', { id }); toast(`"${title}" staat in de Prullenbak.`); }
  catch (err) { toast(err.message, true); }
  await refresh();
  const next = visible()[0];
  if (next) open(next.id);
};

$('#reveal').onclick = async () => { if (state.cur) { await save(); call('reveal', { id: state.cur.id }); } };
$('#vscode').onclick = async () => { if (state.cur) { await save(); call('vscode', { id: state.cur.id }); } };
$('#copyMd').onclick = async () => { await call('clip', { html: '', text: editor.getMarkdown() }); toast('Markdown gekopieerd.'); };
$('#copyRich').onclick = () => copyRich();

// ======================= formatted copy =======================

// Outlook and Teams drop class names: put the computed look of every element in its style attribute.
const STYLE_PROPS = ['color', 'background-color', 'font-weight', 'font-style', 'font-family', 'font-size', 'text-decoration-line',
  'padding', 'margin-top', 'margin-bottom', 'border-left', 'border-radius', 'white-space', 'border', 'border-collapse'];
function inlineStyles(html) {
  const box = el('div', 'toastui-editor-contents copy-stage');
  box.innerHTML = html;
  document.body.append(box);
  const all = [box, ...box.querySelectorAll('*')];
  const styles = all.map(node => {
    const cs = getComputedStyle(node), out = [];
    const tag = node.tagName;
    for (const p of STYLE_PROPS) {
      // Fonts only where they matter (the root and code); the table look only on tables.
      if (p === 'font-family' && node !== box && tag !== 'PRE' && tag !== 'CODE') continue;
      if (p === 'border-collapse' && tag !== 'TABLE') continue;
      const v = cs.getPropertyValue(p);
      if (!v || v === 'none' || v === 'normal' || v === 'rgba(0, 0, 0, 0)' || v === '0px' || v.startsWith('0px none')) continue;
      out.push(`${p}:${v}`);
    }
    return out.join(';');
  });
  all.forEach((node, i) => { node.removeAttribute('class'); if (styles[i]) node.setAttribute('style', styles[i]); });
  box.querySelectorAll('[data-language],[data-nodeid]').forEach(n => { n.removeAttribute('data-language'); n.removeAttribute('data-nodeid'); });
  const result = box.outerHTML;
  box.remove();
  return result;
}

async function copyRich() {
  await call('clip', { html: inlineStyles(editor.getHTML()), text: editor.getMarkdown() });
  toast('Opgemaakt gekopieerd: plak in Outlook, Teams of Word.');
}

// Ctrl+C inside the editor: same treatment for the selection, so colours survive a paste in Outlook.
document.addEventListener('copy', e => {
  if (!e.clipboardData || !$('#ed').contains(document.activeElement)) return;
  const html = e.clipboardData.getData('text/html');
  if (html && html.length < 200000) e.clipboardData.setData('text/html', inlineStyles(html));
});

// ======================= images =======================

function saveImage(blob) {
  if (!state.cur) return Promise.resolve(null);
  const ext = (blob.type.split('/')[1] || 'png').replace('jpeg', 'jpg');
  return new Promise(resolve => {
    const r = new FileReader();
    r.onload = async () => {
      try { resolve(await call('image', { id: state.cur.id, data: String(r.result).split(',')[1], ext })); }
      catch (err) { toast(err.message, true); resolve(null); }
    };
    r.readAsDataURL(blob);
  });
}

// Ctrl+click on a link opens it in the browser (a plain click places the cursor).
$('#ed').addEventListener('click', e => {
  const a = e.target.closest('a[href]');
  if (a && (e.ctrlKey || !a.closest('[contenteditable="true"]'))) { e.preventDefault(); call('url', { url: a.href }); }
});

// ======================= keys and host messages =======================

document.addEventListener('keydown', e => {
  const k = e.key.toLowerCase();
  if (e.ctrlKey && !e.shiftKey && !e.altKey && k === 'n') { e.preventDefault(); $('#new').click(); }
  else if (e.ctrlKey && !e.shiftKey && k === 'f') { e.preventDefault(); $('#q').focus(); $('#q').select(); }
  else if (e.ctrlKey && e.shiftKey && k === 'c') { e.preventDefault(); copyRich(); }
  else if (e.ctrlKey && k === 's') { e.preventDefault(); save(); }
  else if (e.key === 'Escape' && !document.querySelector('.toastui-editor-popup:not([style*="none"])')) {
    if (document.activeElement === $('#q') && state.q) { $('#q').value = ''; state.q = ''; renderList(); }
    else { save(); call('hide'); }
  }
});

function applyTheme(t) {
  document.documentElement.dataset.theme = t.key;
  document.querySelector('.toastui-editor-defaultUI')?.classList.toggle('toastui-editor-dark', !!t.dark);
}

async function onPush(m) {
  if (m.type === 'theme') applyTheme(m);
  else if (m.type === 'focus') checkDisk();
  else if (m.type === 'flush') { await save().catch(() => {}); call('flushed'); }
  else if (m.type === 'show') {
    if (m.projects) { state.projects = arr(m.projects); }
    if (m.new) { await create(m.scope); return; }
    // Fresh list on every show (notes may have changed elsewhere), but not right after 'ready' delivered one.
    if (Date.now() - state.listedAt > 2000) await refresh();
    if (m.scope) {
      state.filter = m.scope;
      renderChips(); renderList();
      if (!state.cur || state.cur.scope !== m.scope) {
        const first = visible()[0];
        if (first) open(first.id); else { await leave(); state.cur = null; showEditor(false); }
      }
    }
  }
}

(async () => {
  const init = await call('ready');
  state.projects = arr(init.projects);
  state.notes = arr(init.notes);
  state.listedAt = Date.now();
  state.code = !!init.code;
  applyTheme(init.theme);
  renderAll();
  const first = state.notes[0];
  if (first && !state.cur) load(first);
  showEditor(!!state.cur);
})();
