const $ = (id) => document.getElementById(id);
const el = (tag, props = {}, ...kids) => { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; };
async function api(path, method = 'GET', body) {
  const r = await fetch(path, { method, headers: { 'Content-Type': 'application/json' }, body: body && JSON.stringify(body) });
  const j = await r.json().catch(() => null);
  if (!r.ok) throw new Error(typeof j?.detail === 'string' ? j.detail : 'Erreur ' + r.status);
  return j;
}
const guard = (f) => async (...a) => { try { await f(...a); } catch (e) { alert(e.message); } };

let S = { versions: [], cases: [], runs: [] }, caseId = null, active = 1;

// ---------- one side: the app's own 3D view and its tools ----------
function makeSide(i) {
  const root = document.querySelector(`[data-side="${i}"]`);
  const version = el('select'), runSel = el('select'), go = el('button', { textContent: 'Tester' });
  const view = el('iframe', { title: i ? 'Nouveau' : 'Ancien' }), stats = el('div', { className: 'stats' });
  root.append(el('div', { className: 'bar' }, el('b', { textContent: i ? 'Nouveau' : 'Ancien' }), version, go), el('div', { className: 'bar' }, runSel), view, stats);
  const side = { i, root, version, runSel, stats, view, run: null, shown: '' };
  root.addEventListener('pointerdown', () => { active = i; drawActive(); });
  go.onclick = guard(async () => { const r = await api('/api/runs', 'POST', { case: caseId, version: version.value }); await refresh(); await open(side, r.id); });
  runSel.onchange = guard(() => open(side, runSel.value));
  version.onchange = () => { const last = runsOf(version.value).at(-1); open(side, last?.id); };
  return side;
}
const sides = [makeSide(0), makeSide(1)];
// a click inside a view (an iframe) makes its side the active one
window.addEventListener('blur', () => { const s = sides.find((x) => x.view === document.activeElement); if (s) { active = s.i; drawActive(); } });
// (re)loads a view only when the part to show changes: the camera and the tools in use stay otherwise
function show(side) {
  const turns = side.run?.turns || [], built = turns.filter((t) => t.stl_b64).length;
  const key = built ? `${side.run.id}:${built}` : '';
  if (key === side.shown) return;
  side.shown = key;
  if (key) side.view.src = `/app/?view=${side.run.id}&n=${built}`;
  else side.view.removeAttribute('src');
}

// ---------- runs ----------
const runsOf = (version) => S.runs.filter((r) => r.case === caseId && r.version === version);
async function open(side, id) {
  side.run = id ? await api('/api/runs/' + id) : null;
  if (side.run) { side.run.id = id; side.version.value = side.run.version; }
  fillRuns(side);
  show(side);
  drawStats(side); drawActive();
  if (side.run?.busy) setTimeout(guard(async () => { if (side.run?.id === id) await open(side, id); await refresh(); }), 2500);
}
function fillRuns(side) {
  const list = runsOf(side.version.value);
  side.runSel.replaceChildren(...(list.length ? list.map((r, k) => el('option', { value: r.id, textContent: `Essai ${k + 1} (${r.id.slice(0, 11)})${r.busy ? ' - en cours' : ''}${r.verdict ? ' - ' + r.verdict : ''}` })) : [el('option', { value: '', textContent: 'Aucun essai' })]));
  if (side.run) side.runSel.value = side.run.id;
}
function drawStats(side) {
  const box = side.stats; box.replaceChildren();
  const run = side.run;
  if (!run) return;
  const ts = run.turns, sum = (k) => ts.reduce((a, t) => a + (t[k] || 0), 0);
  const last = [...ts].reverse().find((t) => t.code), err = ts.at(-1)?.error;
  const line = (text, cls = '') => box.append(el('div', { textContent: text, className: cls }));
  if (run.busy) line(run.busy, 'dim');
  line(`${(sum('cost') + sum('answer_cost') + (run.dropped_cost || 0)).toFixed(3)} $ - ${sum('seconds')} s - ${ts.length} echange(s)${sum('searches') ? ' - ' + sum('searches') + ' recherche(s) web' : ''}${last ? ' - construit en ' + last.tries + ' essai(s)' : ''}`);
  if (err) line('Echec : ' + err, 'bad');
  const c = last?.checks;
  if (last && !c) line('Collisions : non mesurees', 'dim');
  if (c) {
    const bad = [...Object.entries(c.with_object).map(([k, v]) => `${k} traverse l'objet reel (${v} mm3)`), ...Object.entries(c.between_parts).map(([k, v]) => `${k} se chevauchent (${v} mm3)`)];
    if (bad.length) bad.forEach((b) => line(b, 'bad')); else line(c.has_object ? 'Aucune collision' : 'Pas de collision entre morceaux (pas de modele de l\'objet reel)', 'ok');
  }
  const missing = [...new Set(ts.flatMap((t) => t.missing || []))];
  if (missing.length) line('Cotes manquantes dans la fiche : ' + missing.join(' ; '), 'bad');
  if (last && !run.busy) box.append(el('div', {}, ...['Bonne', 'A revoir', 'Ratee'].map((v) => el('button', { textContent: v, className: run.verdict === v ? 'on' : '', onclick: guard(async () => { await api(`/api/runs/${run.id}/verdict`, 'POST', { verdict: v }); await refresh(); await open(side, run.id); }) }))));
}

// ---------- the app's screen ----------
const drawActive = () => sides.forEach((s) => s.root.classList.toggle('active', s.i === active));
let seen = '';
// (re)starts the app: a new chat on the current object, or an earlier try carried on
async function startApp(run = null) {
  if (!caseId) { $('app').removeAttribute('src'); return; }
  await api('/api/session', 'POST', { case: caseId, version: $('appVersion').value, run });
  seen = '';
  $('app').src = '/app/?t=' + Date.now();
}
// what the app did shows up on the right side
setInterval(async () => {
  try {
    const now = await api('/api/session');
    if (!now.run || now.case !== caseId) return;
    const run = await api('/api/runs/' + now.run), key = `${now.run}:${run.turns.length}:${run.busy}`;
    if (key === seen) return;
    seen = key;
    await refresh();
    await open(sides[1], now.run);
  } catch { /* the next tick */ }
}, 3000);
$('newChat').onclick = guard(() => startApp());
$('resume').onclick = guard(async () => { const r = sides[active].run; if (!r) return; $('appVersion').value = r.version; await startApp(r.id); });
$('back').onclick = guard(async () => { const now = await api('/api/session'); if (!now.run) return; await api(`/api/runs/${now.run}/back`, 'POST'); await startApp(now.run); });
$('appVersion').onchange = guard(() => startApp());

// ---------- forms ----------
function ask(fields, submit) {
  const form = $('form'); form.replaceChildren(...fields.flatMap(([label, node]) => [el('label', { textContent: label }), node]));
  $('dlg').returnValue = '';
  $('dlg').showModal();
  $('dlg').onclose = guard(async () => { if ($('dlg').returnValue === 'ok') await submit(); });
}
async function shrink(file) {
  const bmp = await createImageBitmap(file), k = Math.min(1, 1600 / Math.max(bmp.width, bmp.height));
  const c = el('canvas', { width: Math.round(bmp.width * k), height: Math.round(bmp.height * k) });
  c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height);
  return c.toDataURL('image/jpeg', 0.85).split(',')[1];
}
function caseForm(c) {
  const name = el('input', { type: 'text', value: c?.name || '', required: true });
  const request = el('textarea', { rows: 3, value: c?.request || '', required: true, placeholder: 'La demande, comme dans l\'app' });
  const sheet = el('textarea', { rows: 10, value: c?.sheet || '', placeholder: 'Une cote par ligne : longueur de la carte 63,5 mm ; trous M3 ; impression 3D FDM...' });
  const files = el('input', { type: 'file', accept: 'image/*', multiple: true });
  ask([['Nom de l\'objet', name], ['Demande', request], ['Fiche : vos cotes et vos choix', sheet], [`Photos (4 au plus)${c?.photos.length ? ' - ' + c.photos.length + ' deja enregistree(s), choisir pour remplacer' : ''}`, files]], async () => {
    const id = c?.id || 'objet-' + Date.now().toString(36);
    const photos = files.files.length ? await Promise.all([...files.files].slice(0, 4).map(shrink)) : null;
    await api('/api/cases/' + id, 'PUT', { name: name.value, request: request.value, sheet: sheet.value, photos });
    caseId = id; await refresh(); await pickCase(); await startApp();
  });
}
$('newCase').onclick = () => caseForm();
$('editCase').onclick = () => caseForm(S.cases.find((c) => c.id === caseId));
$('newVersion').onclick = () => {
  const name = el('input', { type: 'text', required: true, pattern: '[A-Za-z0-9_][A-Za-z0-9_.\\-]*', placeholder: 'v1-sonnet-56' });
  const base = el('select', {}, ...S.versions.map((v) => el('option', { textContent: v.name })));
  const model = el('select', {}, ...['claude-sonnet-5-5', 'claude-sonnet-5-6', 'claude-opus-5-6'].map((m) => el('option', { textContent: m })));
  const note = el('input', { type: 'text' });
  ask([['Nom (sans espace)', name], ['Partir de', base], ['Modele', model], ['Note', note]], async () => { await api('/api/versions', 'POST', { name: name.value, base: base.value, model: model.value, note: note.value }); await refresh(); });
};

async function refresh() {
  S = await api('/api/state');
  caseId = S.cases.some((c) => c.id === caseId) ? caseId : S.cases[0]?.id || null;
  $('case').replaceChildren(...(S.cases.length ? S.cases.map((c) => el('option', { value: c.id, textContent: c.name })) : [el('option', { textContent: 'Aucun objet' })]));
  if (caseId) $('case').value = caseId;
  for (const s of sides) {
    const v = s.version.value;
    s.version.replaceChildren(...S.versions.map((x) => el('option', { value: x.name, textContent: `${x.name} (${x.model.replace('claude-', '')})` })));
    s.version.value = v || (s.i ? S.versions.at(-1).name : S.versions[0].name);
    fillRuns(s);
  }
  const av = $('appVersion').value;
  $('appVersion').replaceChildren(...S.versions.map((x) => el('option', { value: x.name, textContent: `${x.name} (${x.model.replace('claude-', '')})` })));
  $('appVersion').value = av || S.versions.at(-1).name;
  $('total').textContent = `${S.cases.length} objet(s), ${S.runs.length} essai(s)`;
}
async function pickCase() {
  for (const s of sides) { s.run = null; fillRuns(s); await open(s, runsOf(s.version.value).at(-1)?.id); }
}
$('case').onchange = guard(async () => { caseId = $('case').value; await pickCase(); await startApp(); });
$('runAll').onclick = guard(async () => {
  const version = sides[1].version.value;
  if (!S.cases.length || !confirm(`Tester ${S.cases.length} objet(s) avec ${version} ? Cela consomme du credit API.`)) return;
  for (const c of S.cases) await api('/api/runs', 'POST', { case: c.id, version });
  await refresh(); await pickCase(); await startApp();
});
await refresh(); await pickCase(); await startApp();
