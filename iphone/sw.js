/* Upshifts Bible on iPhone: fetches the audio the Android app gets natively.
   - audio/ia/<item>/<file>/<from>-<to>.mp3  one LibriVox chapter: that byte range of the archive.org recording, kept for offline use
   - other audio/ files that are not in this site come from the Android site next door (same address, /bible-study-app/audio/) */
const IA = 'ia-v1';
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));

const BASE = new URL('./', self.registration.scope).pathname;          // /upshifts-bible-iphone/
const LOCAL = /^$/;                                                   // every recording comes from the main site (Genesis too)

function ranged(buf, req, type) {
  const len = buf.byteLength, h = req.headers.get('range');
  const m = h && /bytes=(\d*)-(\d*)/.exec(h);
  if (!m) return new Response(buf, { status: 200, headers: { 'Content-Type': type, 'Content-Length': String(len), 'Accept-Ranges': 'bytes' } });
  let s = m[1] === '' ? Math.max(0, len - (+m[2])) : +m[1];
  let e = m[1] !== '' && m[2] !== '' ? Math.min(+m[2], len - 1) : len - 1;
  if (s >= len) return new Response(null, { status: 416, headers: { 'Content-Range': 'bytes */' + len } });
  return new Response(buf.slice(s, e + 1), { status: 206, headers: {
    'Content-Type': type, 'Content-Length': String(e - s + 1), 'Content-Range': `bytes ${s}-${e}/${len}`, 'Accept-Ranges': 'bytes' } });
}

async function iaChapter(req, rel) {
  const m = /^audio\/ia\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)\/(\d+)-(\d+)\.mp3$/.exec(rel);
  if (!m) return new Response('', { status: 404 });
  const key = new URL(rel, self.registration.scope).href;
  const c = await caches.open(IA);
  let hit = await c.match(key);
  if (!hit) {
    const from = +m[3], to = +m[4];
    const r = await fetch(`https://archive.org/download/${m[1]}/${m[2]}.mp3`, { headers: { Range: `bytes=${from}-${to}` }, mode: 'cors' });
    if (!r.ok) return new Response('', { status: 502 });
    let buf = await r.arrayBuffer();
    if (r.status === 200) buf = buf.slice(from, to + 1);                  // server ignored the range
    hit = new Response(buf, { headers: { 'Content-Type': 'audio/mpeg' } });
    try { await c.put(key, hit.clone()); } catch (e) {}
  }
  return ranged(await hit.arrayBuffer(), req, 'audio/mpeg');
}

self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== self.location.origin || !u.pathname.startsWith(BASE + 'audio/')) return;
  const rel = u.pathname.slice(BASE.length);
  if (rel.startsWith('audio/ia/')) { e.respondWith(iaChapter(e.request, rel)); return; }
  if (LOCAL.test(rel)) return;
  const h = {}; const rg = e.request.headers.get('range'); if (rg) h.Range = rg;
  e.respondWith(fetch('/bible-study-app/' + rel + u.search, { headers: h }));
});
