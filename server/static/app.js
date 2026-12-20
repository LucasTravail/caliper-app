import * as THREE from 'three';
import { OrbitControls } from '/static/three/OrbitControls.js';
import { STLLoader } from '/static/three/STLLoader.js';
import { toCreasedNormals } from '/static/three/BufferGeometryUtils.js';

const $ = (id) => document.getElementById(id);
const BLUE = 0x2f8cff;

// ---------- state ----------
const S = {
  id: newId(), name: '', history: [], log: [], code: null, stl: null, step: null,
  questions: [], faces: [], selecting: false, photos: [], busy: false, mesh: null,
};
function newId() { return Date.now().toString(36) + Math.random().toString(36).slice(2, 6); }

// ---------- api ----------
async function api(path, opts = {}, retry = true) {
  const headers = { 'Content-Type': 'application/json', ...(opts.headers || {}) };
  const tok = localStorage.getItem('cad_token');
  if (tok) headers.Authorization = 'Bearer ' + tok;
  const r = await fetch(path, { ...opts, headers });
  if (r.status === 401 && retry) {
    const t = prompt('Jeton d\'acces du serveur :');
    if (t) { localStorage.setItem('cad_token', t.trim()); return api(path, opts, false); }
  }
  let j = null;
  try { j = await r.json(); } catch { /* not json */ }
  if (!r.ok) throw new Error((j && (j.detail || j.message)) || ('Erreur ' + r.status));
  return j;
}

// ---------- 3D view ----------
const view = $('view');
const renderer = new THREE.WebGLRenderer({ antialias: true });
renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
view.prepend(renderer.domElement);
const scene = new THREE.Scene();
scene.background = new THREE.Color(0x10151b);
const camera = new THREE.PerspectiveCamera(40, 1, 0.1, 20000);
camera.up.set(0, 0, 1);
scene.add(camera);
scene.add(new THREE.HemisphereLight(0xeaf2ff, 0x3a4350, 1.7));
const headlight = new THREE.DirectionalLight(0xffffff, 2.4);
headlight.position.set(0.4, 0.6, 1);
camera.add(headlight);
const controls = new OrbitControls(camera, renderer.domElement);
controls.enableDamping = true;
const grid = new THREE.GridHelper(1000, 100, 0x2c3948, 0x1b232d);
grid.rotation.x = Math.PI / 2;
scene.add(grid);
const axes = new THREE.AxesHelper(30);
scene.add(axes);
let partGroup = new THREE.Group();
scene.add(partGroup);
let edges = null, hi = null, geoFlat = null, topo = null, center = new THREE.Vector3(), radius = 50;

function resize() {
  const w = view.clientWidth, h = view.clientHeight;
  renderer.setSize(w, h, false);
  camera.aspect = w / Math.max(h, 1);
  camera.updateProjectionMatrix();
}
new ResizeObserver(resize).observe(view);
(function loop() { controls.update(); renderer.render(scene, camera); requestAnimationFrame(loop); })();

function b64ToBytes(b64) { const bin = atob(b64); const u = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i); return u; }

function showPart(stlB64) {
  scene.remove(partGroup);
  partGroup = new THREE.Group();
  scene.add(partGroup);
  clearFaces();
  const flat = new STLLoader().parse(b64ToBytes(stlB64).buffer);
  geoFlat = flat;
  const smooth = toCreasedNormals(flat.clone(), 38 * Math.PI / 180);
  const mat = new THREE.MeshStandardMaterial({ color: BLUE, roughness: 0.55, metalness: 0.15, polygonOffset: true, polygonOffsetFactor: 1, polygonOffsetUnits: 1 });
  S.mesh = new THREE.Mesh(smooth, mat);
  partGroup.add(S.mesh);
  edges = new THREE.LineSegments(new THREE.EdgesGeometry(flat, 35), new THREE.LineBasicMaterial({ color: 0x0a2d5e, transparent: true, opacity: 0.55 }));
  edges.visible = $('bEdges').classList.contains('on');
  partGroup.add(edges);
  flat.computeBoundingBox();
  const bb = flat.boundingBox;
  bb.getCenter(center);
  radius = Math.max(bb.getSize(new THREE.Vector3()).length() / 2, 1);
  grid.position.z = bb.min.z - 0.05;
  axes.scale.setScalar(Math.max(radius / 30, 0.2));
  axes.position.copy(bb.min);
  topo = buildTopo(flat);
  const size = bb.getSize(new THREE.Vector3());
  $('info').textContent = `${size.x.toFixed(1)} x ${size.y.toFixed(1)} x ${size.z.toFixed(1)} mm`;
  resetView();
  for (const b of ['bStep', 'bStl', 'bCode', 'bSel', 'bReset', 'bEdges']) $(b).disabled = false;
}
function resetView() {
  controls.target.copy(center);
  const d = radius * 2.6;
  camera.position.set(center.x + d * 0.62, center.y - d * 0.78, center.z + d * 0.55);
  camera.near = radius / 100; camera.far = radius * 100; camera.updateProjectionMatrix();
  controls.update();
}

// ---------- faces (a click picks the face around the triangle) ----------
function buildTopo(geo) {
  const pos = geo.attributes.position.array, n = pos.length / 9;
  const nor = new Float32Array(n * 3), cen = new Float32Array(n * 3), area = new Float32Array(n);
  const byCorner = new Map();
  const key = (x, y, z) => Math.round(x * 50) + ',' + Math.round(y * 50) + ',' + Math.round(z * 50);
  for (let i = 0; i < n; i++) {
    const k = i * 9;
    const ux = pos[k + 3] - pos[k], uy = pos[k + 4] - pos[k + 1], uz = pos[k + 5] - pos[k + 2];
    const wx = pos[k + 6] - pos[k], wy = pos[k + 7] - pos[k + 1], wz = pos[k + 8] - pos[k + 2];
    let nx = uy * wz - uz * wy, ny = uz * wx - ux * wz, nz = ux * wy - uy * wx;
    const l = Math.hypot(nx, ny, nz);
    area[i] = l / 2;
    if (l > 0) { nx /= l; ny /= l; nz /= l; }
    nor.set([nx, ny, nz], i * 3);
    for (let q = 0; q < 3; q++) cen[i * 3 + q] = (pos[k + q] + pos[k + 3 + q] + pos[k + 6 + q]) / 3;
    for (let q = 0; q < 3; q++) {
      const kk = key(pos[k + q * 3], pos[k + q * 3 + 1], pos[k + q * 3 + 2]);
      if (!byCorner.has(kk)) byCorner.set(kk, []);
      byCorner.get(kk).push(i);
    }
  }
  return { pos, n, nor, cen, area, byCorner, key };
}

function faceAround(seed) {
  const { pos, n, nor, cen, area, byCorner, key } = topo;
  const n0 = [nor[seed * 3], nor[seed * 3 + 1], nor[seed * 3 + 2]];
  const c0 = [cen[seed * 3], cen[seed * 3 + 1], cen[seed * 3 + 2]];
  const dot = (i) => nor[i * 3] * n0[0] + nor[i * 3 + 1] * n0[1] + nor[i * 3 + 2] * n0[2];
  const dist = (i) => (cen[i * 3] - c0[0]) * n0[0] + (cen[i * 3 + 1] - c0[1]) * n0[1] + (cen[i * 3 + 2] - c0[2]) * n0[2];
  const flood = (ok) => {
    const seen = new Set([seed]), queue = [seed];
    while (queue.length) {
      const i = queue.pop();
      for (let q = 0; q < 3; q++) {
        const k = i * 9 + q * 3;
        for (const j of byCorner.get(key(pos[k], pos[k + 1], pos[k + 2])) || []) {
          if (!seen.has(j) && ok(i, j)) { seen.add(j); queue.push(j); }
        }
      }
    }
    return seen;
  };
  // a plane: same normal, same level
  let tris = flood((_, j) => dot(j) > 0.998 && Math.abs(dist(j)) < 0.15);
  let planar = true;
  if (tris.size < 2 && area[seed] < 4) {
    // a curved surface: neighbours that turn gently, not too far from the touched spot
    planar = false;
    tris = flood((i, j) => (nor[i * 3] * nor[j * 3] + nor[i * 3 + 1] * nor[j * 3 + 1] + nor[i * 3 + 2] * nor[j * 3 + 2]) > 0.96 && dot(j) > 0.5);
  }
  const lo = [1e9, 1e9, 1e9], hiV = [-1e9, -1e9, -1e9];
  let a = 0, cx = 0, cy = 0, cz = 0;
  for (const i of tris) {
    a += area[i];
    cx += cen[i * 3] * area[i]; cy += cen[i * 3 + 1] * area[i]; cz += cen[i * 3 + 2] * area[i];
    for (let q = 0; q < 9; q++) { const v = pos[i * 9 + q]; lo[q % 3] = Math.min(lo[q % 3], v); hiV[q % 3] = Math.max(hiV[q % 3], v); }
  }
  const size = [0, 1, 2].map((q) => hiV[q] - lo[q]);
  return { tris, normal: n0, centre: [cx / a, cy / a, cz / a], size, area: a, planar };
}
function direction(nm) {
  const [ax, ay, az] = nm.map(Math.abs), m = Math.max(ax, ay, az);
  if (m < 0.9) return 'inclinee';
  if (az === m) return nm[2] > 0 ? 'dessus' : 'dessous';
  if (ay === m) return nm[1] > 0 ? 'arriere' : 'avant';
  return nm[0] > 0 ? 'droite' : 'gauche';
}
const f1 = (v) => v.toFixed(1);
function faceLabel(f) {
  const dims = f.size.filter((s) => s > 0.2).map((s) => (Math.abs(s) < 10 ? s.toFixed(1) : s.toFixed(0)));
  return `${f.planar ? 'Face plane' : 'Surface courbe'} ${direction(f.normal)}${dims.length >= 2 ? ' (' + dims.join(' x ') + ' mm)' : ''}`;
}
function faceDescribe(f) {
  return `${f.planar ? 'face plane' : 'surface courbe'} tournee vers le ${direction(f.normal)}, centre (${f.centre.map(f1).join(', ')}) mm, ` +
    `normale (${f.normal.map((v) => v.toFixed(2)).join(',')}), etendue ${f.size.map(f1).join(' x ')} mm, aire ${f1(f.area)} mm2`;
}
function clearFaces() { S.faces = []; renderFaces(); }
function renderFaces() {
  if (hi) { partGroup.remove(hi); hi.geometry.dispose(); hi = null; }
  const box = $('faces');
  box.innerHTML = '';
  S.faces.forEach((f, i) => {
    const c = document.createElement('div');
    c.className = 'chip';
    c.textContent = `${i + 1}. ${faceLabel(f)}  ✕`;
    c.onclick = () => { S.faces.splice(i, 1); renderFaces(); };
    box.appendChild(c);
  });
  if (!S.faces.length || !topo) return;
  const all = [];
  for (const f of S.faces) for (const t of f.tris) all.push(...topo.pos.slice(t * 9, t * 9 + 9));
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.Float32BufferAttribute(all, 3));
  g.computeVertexNormals();
  hi = new THREE.Mesh(g, new THREE.MeshBasicMaterial({ color: 0xff9800, polygonOffset: true, polygonOffsetFactor: -2, polygonOffsetUnits: -2 }));
  partGroup.add(hi);
}
// a click (not a drag) in selection mode
let down = null;
renderer.domElement.addEventListener('pointerdown', (e) => { down = [e.clientX, e.clientY]; });
renderer.domElement.addEventListener('pointerup', (e) => {
  if (!down || !S.selecting || !S.mesh) return;
  if (Math.hypot(e.clientX - down[0], e.clientY - down[1]) > 4) return;
  const r = renderer.domElement.getBoundingClientRect();
  const ndc = new THREE.Vector2(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1);
  const ray = new THREE.Raycaster();
  ray.setFromCamera(ndc, camera);
  const hit = ray.intersectObject(S.mesh)[0];
  if (!hit || hit.faceIndex == null) return;
  const at = S.faces.findIndex((f) => f.tris.has(hit.faceIndex));
  if (at >= 0) S.faces.splice(at, 1);
  else if (S.faces.length < 6) S.faces.push(faceAround(hit.faceIndex));
  renderFaces();
});

// ---------- chat ----------
const chat = $('chat');
function bubble(cls, text) {
  $('hello')?.remove();
  const d = document.createElement('div');
  d.className = 'msg ' + cls;
  d.textContent = text;
  chat.appendChild(d);
  chat.scrollTop = chat.scrollHeight;
  return d;
}
function note(text) { $('hello')?.remove(); const d = document.createElement('div'); d.className = 'note'; d.textContent = text; chat.appendChild(d); chat.scrollTop = chat.scrollHeight; }

function renderQuestions() {
  document.querySelectorAll('.card.q').forEach((c) => c.remove());
  if (!S.questions.length) return;
  const card = document.createElement('div');
  card.className = 'card q';
  const answers = {};
  S.questions.forEach((q, i) => {
    const L = String.fromCharCode(65 + i);
    const lab = document.createElement('label');
    lab.textContent = `${L}. ${q.text}`;
    card.appendChild(lab);
    if (q.kind === 'choice') {
      const o = document.createElement('div');
      o.className = 'opts';
      for (const opt of q.options) {
        const b = document.createElement('button');
        b.textContent = opt;
        b.onclick = () => { answers[q.id] = opt; [...o.children].forEach((x) => x.classList.toggle('sel', x === b)); };
        o.appendChild(b);
      }
      card.appendChild(o);
    } else {
      const inp = document.createElement('input');
      inp.type = q.kind === 'text' ? 'text' : 'number';
      if (inp.type === 'number') inp.step = 'any';
      inp.placeholder = q.unit || '';
      inp.oninput = () => { answers[q.id] = inp.value.trim(); };
      card.appendChild(inp);
    }
  });
  const go = document.createElement('button');
  go.className = 'primary';
  go.style.marginTop = '10px';
  go.textContent = 'Envoyer les reponses';
  go.onclick = () => {
    const lines = S.questions.map((q, i) => {
      const v = (answers[q.id] || '').toString();
      const unit = (q.kind === 'measure' || q.kind === 'number') && v && q.unit ? ' ' + q.unit : '';
      return `${String.fromCharCode(65 + i)}. ${q.text} : ${v ? v + unit : '(pas de reponse : fais une hypothese)'}`;
    });
    send('Mes reponses :\n' + lines.join('\n'));
  };
  card.appendChild(go);
  chat.appendChild(card);
  chat.scrollTop = chat.scrollHeight;
}

async function send(override) {
  if (S.busy) return;
  const text = override ?? $('text').value.trim();
  if (!text && !S.photos.length) return;
  const photos = override ? [] : S.photos.slice();
  const faces = override || !S.faces.length ? '' :
    '\n[Faces choisies par l\'utilisateur sur la piece (memes axes et memes coordonnees que ton code) :\n' +
    S.faces.map((f, i) => `${i + 1}. ${faceDescribe(f)}`).join('\n') + '\nSes indications concernent ces faces.]';
  const shown = text || '(photos)';
  const first = S.history.length === 0;
  bubble('user', (photos.length ? `[${photos.length} photo${photos.length > 1 ? 's' : ''}] ` : '') + shown + (S.faces.length && !override ? `\n(${S.faces.length} face${S.faces.length > 1 ? 's' : ''} choisie${S.faces.length > 1 ? 's' : ''})` : ''));
  S.log.push({ u: true, t: shown, p: photos.length });
  if (!override) { $('text').value = ''; autosize(); S.photos = []; renderThumbs(); }
  S.questions = []; renderQuestions();
  const userText = (text || '(photos seulement)') + faces;
  setBusy(true);
  const wait = bubble('bot', '');
  wait.innerHTML = '<span class="spin"></span>Construction de la piece...';
  try {
    const r = await api('/cad', { method: 'POST', body: JSON.stringify({
      messages: [...S.history, { role: 'user', content: userText }], code: S.code, images: photos }) });
    wait.remove();
    const asked = (r.questions || []).length ? '\nQuestions posees : ' + r.questions.map((q) => q.text).join(' ; ') : '';
    S.history.push({ role: 'user', content: userText }, { role: 'assistant', content: (r.message || '(piece mise a jour)') + asked });
    if (r.message) { bubble('bot', r.message); S.log.push({ u: false, t: r.message, p: 0 }); }
    if (first && r.title && !S.name) setName(r.title);
    S.questions = r.questions || [];
    renderQuestions();
    if (r.code && r.stl_b64) { applyPart(r); clearFaces(); S.selecting = false; $('bSel').classList.remove('on'); await save(); }
  } catch (e) {
    wait.remove();
    bubble('bot', '⚠ ' + e.message);
    if (!override) $('text').value = text;
  } finally { setBusy(false); }
}
function applyPart(r) {
  S.code = r.code; S.stl = r.stl_b64; S.step = r.step_b64;
  $('code').value = r.code;
  showPart(r.stl_b64);
}
function setBusy(b) { S.busy = b; $('bSend').disabled = b; }

// ---------- project ----------
function setName(n) { S.name = n; $('name').textContent = n || 'Nouvelle piece'; document.title = (n ? n + ' - ' : '') + 'CAO par IA'; }
async function save() {
  if (!S.code) return;
  if (!S.name) setName((S.log.find((l) => l.u)?.t || 'Piece').slice(0, 28));
  try { await api('/projects/' + S.id, { method: 'PUT', body: JSON.stringify({ name: S.name, history: S.history, log: S.log, code: S.code, stl_b64: S.stl, step_b64: S.step }) }); }
  catch (e) { note('Enregistrement impossible : ' + e.message); }
  location.hash = 'p=' + S.id;
}
async function openProject(id) {
  const p = await api('/projects/' + id);
  reset();
  S.id = id; setName(p.name); S.history = p.history; S.log = p.log;
  for (const l of S.log) bubble(l.u ? 'user' : 'bot', l.t);
  applyPart({ code: p.code, stl_b64: p.stl_b64, step_b64: p.step_b64 });
  location.hash = 'p=' + id;
}
function reset() {
  Object.assign(S, { id: newId(), name: '', history: [], log: [], code: null, stl: null, step: null, questions: [], faces: [], selecting: false, photos: [] });
  chat.innerHTML = '<div class="note" id="hello">Decrivez la piece : forme, cotes, trous... ou collez une photo.</div>';
  setName(''); renderThumbs(); $('bSel').classList.remove('on');
  scene.remove(partGroup); partGroup = new THREE.Group(); scene.add(partGroup); hi = null; edges = null; topo = null; S.mesh = null;
  $('info').textContent = ''; $('faces').innerHTML = ''; $('code').value = '';
  for (const b of ['bStep', 'bStl', 'bCode', 'bSel', 'bReset', 'bEdges']) $(b).disabled = true;
  $('codebox').style.display = 'none'; $('bCode').classList.remove('on');
  history.replaceState(null, '', location.pathname);
}

// ---------- buttons ----------
$('bNew').onclick = () => { if (!S.busy) reset(); };
$('name').onclick = async () => { const n = prompt('Nom du projet', S.name); if (n && n.trim()) { setName(n.trim()); await save(); } };
$('bSel').onclick = () => { S.selecting = !S.selecting; $('bSel').classList.toggle('on', S.selecting); renderer.domElement.style.cursor = S.selecting ? 'crosshair' : ''; };
$('bReset').onclick = resetView;
$('bEdges').onclick = () => { $('bEdges').classList.toggle('on'); if (edges) edges.visible = $('bEdges').classList.contains('on'); };
function download(name, b64, mime) {
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([b64ToBytes(b64)], { type: mime }));
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 2000);
}
const fileBase = () => (S.name || 'piece').replace(/[\\/:*?"<>|]/g, '_');
$('bStep').onclick = () => download(fileBase() + '.step', S.step, 'model/step');
$('bStl').onclick = () => download(fileBase() + '.stl', S.stl, 'model/stl');
$('bCode').onclick = () => { const on = $('codebox').style.display !== 'block'; $('codebox').style.display = on ? 'block' : 'none'; $('bCode').classList.toggle('on', on); setTimeout(resize, 0); };
$('bRun').onclick = async () => {
  $('err').textContent = '';
  $('bRun').disabled = true;
  try {
    const r = await api('/run', { method: 'POST', body: JSON.stringify({ code: $('code').value }) });
    applyPart(r);
    S.history.push({ role: 'user', content: '[L\'utilisateur a modifie le code a la main et l\'a execute. Le code actuel est celui joint.]' }, { role: 'assistant', content: '(code modifie par l\'utilisateur)' });
    note('Code execute : ' + r.bbox.join(' x ') + ' mm');
    await save();
  } catch (e) { $('err').textContent = e.message; }
  finally { $('bRun').disabled = false; }
};
$('bProj').onclick = async () => {
  const body = $('dlgBody');
  body.innerHTML = '<b>Projets</b><div id="plist">...</div>';
  $('dlg').showModal();
  try {
    const list = await api('/projects');
    const pl = $('plist');
    pl.innerHTML = list.length ? '' : '<div class="note">Aucun projet.</div>';
    for (const p of list) {
      const row = document.createElement('div');
      row.className = 'proj';
      const a = document.createElement('a');
      a.innerHTML = '';
      a.textContent = p.name;
      const small = document.createElement('small');
      small.textContent = new Date(p.updated * 1000).toLocaleString('fr-FR');
      a.appendChild(document.createElement('br')); a.appendChild(small);
      a.onclick = async () => { $('dlg').close(); try { await openProject(p.id); } catch (e) { note(e.message); } };
      const del = document.createElement('button');
      del.textContent = 'Supprimer';
      del.onclick = async () => { if (confirm('Supprimer « ' + p.name + ' » ?')) { await api('/projects/' + p.id, { method: 'DELETE' }); row.remove(); } };
      row.append(a, del);
      pl.appendChild(row);
    }
  } catch (e) { $('plist').textContent = e.message; }
};
$('dlgClose').onclick = () => $('dlg').close();

// ---------- composer: text, photos, voice ----------
const ta = $('text');
function autosize() { ta.style.height = 'auto'; ta.style.height = Math.min(ta.scrollHeight, 220) + 'px'; }
ta.addEventListener('input', autosize);
ta.addEventListener('keydown', (e) => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); send(); } });
$('bSend').onclick = () => send();

function renderThumbs() {
  const t = $('thumbs');
  t.innerHTML = '';
  S.photos.forEach((p, i) => {
    const d = document.createElement('div');
    const im = document.createElement('img');
    im.src = 'data:image/jpeg;base64,' + p;
    const x = document.createElement('b');
    x.textContent = '×';
    x.onclick = () => { S.photos.splice(i, 1); renderThumbs(); };
    d.append(im, x);
    t.appendChild(d);
  });
}
async function addImage(file) {
  if (!file || !file.type.startsWith('image/') || S.photos.length >= 4) return;
  const bmp = await createImageBitmap(file);
  const k = Math.min(1, 1600 / Math.max(bmp.width, bmp.height));
  const c = document.createElement('canvas');
  c.width = Math.round(bmp.width * k); c.height = Math.round(bmp.height * k);
  c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height);
  S.photos.push(c.toDataURL('image/jpeg', 0.85).split(',')[1]);
  renderThumbs();
}
$('bPhoto').onclick = () => $('file').click();
$('file').onchange = async (e) => { for (const f of e.target.files) await addImage(f); e.target.value = ''; };
document.addEventListener('paste', async (e) => { for (const it of e.clipboardData?.items || []) if (it.type.startsWith('image/')) await addImage(it.getAsFile()); });
document.addEventListener('dragover', (e) => e.preventDefault());
document.addEventListener('drop', async (e) => { e.preventDefault(); for (const f of e.dataTransfer?.files || []) await addImage(f); });

// voice (the browser's own recogniser; Chrome / Edge)
const SR = window.SpeechRecognition || window.webkitSpeechRecognition;
let rec = null, wantMic = false, micBase = '';
if (!SR) { $('bMic').style.display = 'none'; }
$('bMic').onclick = () => {
  if (wantMic) { wantMic = false; rec?.stop(); $('bMic').classList.remove('on'); return; }
  rec = new SR();
  rec.lang = 'fr-FR'; rec.continuous = true; rec.interimResults = true;
  micBase = ta.value.trim();
  rec.onresult = (e) => {
    let fin = '', tmp = '';
    for (let i = 0; i < e.results.length; i++) (e.results[i].isFinal ? (fin += e.results[i][0].transcript) : (tmp += e.results[i][0].transcript));
    ta.value = [micBase, fin + tmp].filter(Boolean).join(' ').trim();
    autosize(); ta.scrollTop = ta.scrollHeight;
  };
  rec.onend = () => { if (wantMic) { micBase = ta.value.trim(); try { rec.start(); } catch { /* already started */ } } };
  rec.onerror = (e) => { if (e.error === 'not-allowed') { wantMic = false; $('bMic').classList.remove('on'); } };
  wantMic = true; $('bMic').classList.add('on');
  rec.start();
};

// open a project from the address (#p=...)
const m = location.hash.match(/p=([\w-]+)/);
if (m) openProject(m[1]).catch((e) => note(e.message));
resize();

