/* Upshifts Bible live updates.
   The app downloads only the files that changed since the installed bundle (checked against SHA-256 hashes), keeps them in
   the WebView's cache, and uses them the next time the app opens. No prompt and no full download. index.html and this file
   change only with a full bundle. If a live update ever fails to start, the app falls back to the installed files.
   Published by live_release.py to https://upshifts.github.io/bible-study-app/live/ */
(function () {
  'use strict';
  var BUNDLE = 107; /*@BUNDLE*/
  var SITE = 'https://upshifts.github.io/bible-study-app/live/';
  var CN = 'upshifts-live';
  var g = function (k) { try { return localStorage.getItem(k); } catch (e) { return null; } };
  var s = function (k, v) { try { localStorage.setItem(k, v); } catch (e) {} };
  var ROOT = location.href.replace(/[?#].*$/, '').replace(/[^\/]*$/, '');
  var onSite = /(^|\.)github\.io$/.test(location.hostname) || location.protocol === 'file:' || /^(localhost|127\.0\.0\.1)$/.test(location.hostname) && !window.__liveTest;
  var able = !onSite && BUNDLE > 0 && 'caches' in window && !!(window.crypto && crypto.subtle) && !!window.fetch && !!window.Promise;
  var cur = null; try { cur = JSON.parse(g('live.cur') || 'null'); } catch (e) {}
  var use = !!(able && cur && cur.files && cur.v > BUNDLE && cur.base <= BUNDLE && String(cur.v) !== g('live.bad'));
  var files = use ? cur.files : {};
  var has = function (p) { return Object.prototype.hasOwnProperty.call(files, p); };
  var rel = function (u) { try { var x = new URL(u, ROOT).href; if (x.indexOf(ROOT) !== 0) return null; return decodeURIComponent(x.slice(ROOT.length).split(/[?#]/)[0]); } catch (e) { return null; } };
  var key = function (p, h) { return SITE + 'files/' + p.split('/').map(encodeURIComponent).join('/') + '?h=' + h; };
  var f0 = window.fetch ? window.fetch.bind(window) : null;
  var L = window.__live = { bundle: BUNDLE, v: use ? cur.v : BUNDLE, name: use ? cur.name : null, using: use, files: files, urls: {}, ready: null, check: null };

  // files fetched by the app (data, plans, the Hebrew and Greek) come from the cache when a newer copy is there
  if (use && f0) window.fetch = function (input, init) {
    var u = typeof input === 'string' ? input : input && input.url, p = u && rel(u);
    if (p && has(p)) return caches.open(CN).then(function (c) { return c.match(key(p, files[p])); }).then(function (r) { return r || f0(input, init); }, function () { return f0(input, init); });
    return f0(input, init);
  };
  // scripts and pages the app adds later use the newer copy too
  var absolutize = function (css) { return css.replace(/url\((['"]?)(?!data:|https?:|blob:|#|\/)([^'")]+)\1\)/g, function (m, q, u) { return 'url(' + q + ROOT + u + q + ')'; }); };
  var page = function (html) { // a page shown from the cache still finds its pictures and scripts next to it
    html = html.replace(/(<(?:script|img|link)\b[^>]*?\s(?:src|href)=")([^"#:?]+)((?:\?[^"]*)?")/g, function (m, a, p, b) { return L.urls[p] ? a + L.urls[p] + '"' : m; });
    return html.replace(/<head([^>]*)>/i, '<head$1><base href="' + ROOT + '">');
  };
  window.__liveURL = function (u) { var p = rel(u); if (p && L.urls[p]) { var hsh = String(u).indexOf('#'); return L.urls[p] + (hsh >= 0 ? String(u).slice(hsh) : ''); } return u; };
  if (use) try {
    var d = Object.getOwnPropertyDescriptor(HTMLScriptElement.prototype, 'src');
    if (d && d.set) Object.defineProperty(HTMLScriptElement.prototype, 'src', { configurable: true, enumerable: d.enumerable, get: d.get, set: function (v) { var p = rel(v); d.set.call(this, p && L.urls[p] ? L.urls[p] : v); } });
  } catch (e) {}
  var mime = function (p) { return /\.js$/.test(p) ? 'text/javascript' : /\.css$/.test(p) ? 'text/css' : /\.html?$/.test(p) ? 'text/html' : /\.json$/.test(p) ? 'application/json' : /\.svg$/.test(p) ? 'image/svg+xml' : /\.png$/.test(p) ? 'image/png' : /\.jpe?g$/.test(p) ? 'image/jpeg' : /\.webp$/.test(p) ? 'image/webp' : /\.woff2$/.test(p) ? 'font/woff2' : 'application/octet-stream'; };
  // read the newer scripts, styles and pages from the cache before the app's own code runs
  L.ready = !use ? Promise.resolve(false) : caches.open(CN).then(function (c) {
    var ps = Object.keys(files), css = null;
    var order = ps.filter(function (p) { return !/\.html?$/.test(p); }).concat(ps.filter(function (p) { return /\.html?$/.test(p); }));
    return order.reduce(function (pr, p) {
      return pr.then(function () {
        if (!/\.(js|css|html?|png|jpe?g|webp|svg)$/.test(p)) return;
        return c.match(key(p, files[p])).then(function (r) {
          if (!r) throw new Error('missing ' + p);
          if (/\.(png|jpe?g|webp|svg)$/.test(p)) return r.blob().then(function (b) { L.urls[p] = URL.createObjectURL(b); });
          return r.text().then(function (t) {
            if (p === 'upgrade.css') { css = absolutize(t); return; }
            if (/\.css$/.test(p)) t = absolutize(t); else if (/\.html?$/.test(p)) t = page(t);
            L.urls[p] = URL.createObjectURL(new Blob([t], { type: mime(p) + ';charset=utf-8' }));
          });
        });
      });
    }, Promise.resolve()).then(function () {
      if (css != null) { var st = document.createElement('style'); st.id = 'upcss-live'; st.textContent = css; (document.head || document.documentElement).appendChild(st); var old = document.getElementById('upcss'); if (old) old.disabled = true; }
      return true;
    });
  }).catch(function () { s('live.bad', String(cur.v)); return false; });

  // the app's main layer: the newer copy when there is one, the installed one otherwise. If the newer one fails, go back.
  L.load = function (src) {
    if (!use) { document.write('<script src="' + src + '"><\/script>'); return; }
    var add = function (u, isLive) {
      var sc = document.createElement('script'); sc.src = u;
      sc.onload = function () { if (isLive && !window.__upgradeOK) fail(); else if (isLive) s('live.ok', String(cur.v)); };
      sc.onerror = function () { if (isLive) fail(); };
      document.body.appendChild(sc);
    };
    var fail = function () { s('live.bad', String(cur.v)); if (!sessionStorage.getItem('live.reloaded')) { sessionStorage.setItem('live.reloaded', '1'); location.reload(); } };
    L.ready.then(function (okd) { if (okd && L.urls['upgrade.js']) add(L.urls['upgrade.js'], true); else if (okd) add(src, false); else { add(src, false); } });
  };

  // look for an update in the background, a few seconds after the app opens
  var hex = function (b) { var a = new Uint8Array(b), o = ''; for (var i = 0; i < a.length; i++) o += (a[i] < 16 ? '0' : '') + a[i].toString(16); return o; };
  var busy = false;
  L.check = function () {
    if (!able || busy || (navigator.onLine === false)) return Promise.resolve(null);
    busy = true;
    return f0(SITE + 'live.json?t=' + Date.now(), { cache: 'no-store' }).then(function (r) { if (!r.ok) throw new Error('http'); return r.json(); }).then(function (m) {
      var have = use ? cur.v : BUNDLE, got = null; try { got = JSON.parse(g('live.cur') || 'null'); } catch (e) {}
      if (!m || !m.files || !(m.v > BUNDLE) || m.base > BUNDLE || String(m.v) === g('live.bad')) return null;
      if (got && got.v >= m.v) return got.v > have ? 'ready' : null;
      var ps = Object.keys(m.files), i = 0;
      return caches.open(CN).then(function (c) {
        var one = function () {
          if (i >= ps.length) return Promise.resolve();
          var p = ps[i++], h = m.files[p];
          return c.match(key(p, h)).then(function (r) {
            if (r) return one();
            return f0(key(p, h)).then(function (res) { if (!res.ok) throw new Error('http ' + p); return res.arrayBuffer(); })
              .then(function (buf) { return crypto.subtle.digest('SHA-256', buf).then(function (dg) { if (hex(dg) !== h) throw new Error('hash ' + p); return c.put(key(p, h), new Response(buf, { headers: { 'Content-Type': mime(p) } })); }); })
              .then(one);
          });
        };
        return Promise.all([one(), one(), one()]).then(function () {
          s('live.cur', JSON.stringify({ v: m.v, base: m.base, name: m.name || '', files: m.files })); s('live.got', String(Date.now()));
          var want = {}; ps.forEach(function (p) { want[key(p, m.files[p])] = 1; }); Object.keys(files).forEach(function (p) { want[key(p, files[p])] = 1; });
          return c.keys().then(function (ks) { return Promise.all(ks.filter(function (k) { return !want[k.url]; }).map(function (k) { return c.delete(k); })); }).then(function () { return 'ready'; });
        });
      });
    }).then(function (x) { busy = false; return x; }, function () { busy = false; return null; });
  };
  var hiddenAt = 0;
  if (able) {
    addEventListener('load', function () { setTimeout(L.check, 6000); });
    // when the app comes back after a long time away, check again; if a new version is ready and nothing is being typed, switch to it
    document.addEventListener('visibilitychange', function () {
      if (document.hidden) { hiddenAt = Date.now(); return; }
      if (hiddenAt && Date.now() - hiddenAt > 30 * 60000) {
        L.check().then(function (x) {
          var a = document.activeElement, typing = a && (a.tagName === 'TEXTAREA' || a.tagName === 'INPUT' || a.isContentEditable);
          if (x === 'ready' && !typing && !document.hidden) location.reload();
        });
      }
    });
  }
})();
