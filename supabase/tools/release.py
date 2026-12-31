#!/usr/bin/env python3
"""Release a new version of Upshifts Bible as a web update.

  python3 release.py <code> <name> <notes.json> [--dry]

What it does (and nothing more):
  1. checks that WHATSNEW in out/upgrade.js starts with this version (that is what the app reports as its version)
  2. stamps a fresh ?v= on upgrade.css / upgrade.js / scenes.js in out/index.html so no old copy is served
  3. builds web-<code>.zip from out/ (the bundle the Android and Windows apps download and install themselves)
  4. resets the live channel (live/) to this bundle: live/base.json holds the hash of every file in the bundle, and
     live/live.json says there is nothing newer yet. Later small changes go out with live_release.py, with no prompt.
  5. in the site repo: brings in the latest commits first (MOZA BUYING is released from another conversation),
     replaces the previous web-*.zip, updates update.json (web version, bundle, size, notes; the Android
     installer and Windows installer entries stay as they are), refreshes the iPhone copy in iphone/,
     commits and pushes.  The moza/ folder is never touched.
The claude.ai artifact is updated separately.
"""
import json, os, re, shutil, subprocess, sys, time, zipfile

OUT = '/home/claude/out'
REPO = '/home/claude/bible-study-app'
STORE = ('.png', '.jpg', '.jpeg', '.webp', '.woff2', '.woff', '.mp3', '.m4a', '.zip', '.gz', '.gif')
IOS_HEAD = ('<meta name="apple-mobile-web-app-capable" content="yes"><meta name="mobile-web-app-capable" content="yes">'
            '<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent"><meta name="apple-mobile-web-app-title" content="Upshifts Bible">'
            '<script>window.__iosweb=1;if("serviceWorker" in navigator)navigator.serviceWorker.register("sw.js").catch(function(){});</script>')


def file_hashes():
    """SHA-256 of every file the live channel can replace (everything but index.html, live.js and the audio)."""
    import hashlib
    out = {}
    for root, dirs, files in os.walk(OUT):
        for f in files:
            full = os.path.join(root, f); rel = os.path.relpath(full, OUT).replace(os.sep, '/')
            if rel in ('index.html', 'live.js') or rel.startswith('audio/'): continue
            out[rel] = hashlib.sha256(open(full, 'rb').read()).hexdigest()
    return out


def run(*a, cwd=REPO, check=True):
    print('+', ' '.join(a))
    r = subprocess.run(a, cwd=cwd, text=True, capture_output=True)
    if r.stdout.strip(): print(r.stdout.strip()[-2000:])
    if r.returncode and check:
        print(r.stderr.strip()[-3000:]); sys.exit('failed: ' + ' '.join(a))
    return r


def main():
    if len(sys.argv) < 4: sys.exit(__doc__)
    code, name, notes_file = int(sys.argv[1]), sys.argv[2], sys.argv[3]
    dry = '--dry' in sys.argv
    notes = json.load(open(notes_file))
    items = [i[0] if isinstance(i, list) else i for i in notes['items']]

    js = open(os.path.join(OUT, 'upgrade.js'), encoding='utf8').read()
    m = re.search(r"var WN = window\.WHATSNEW = \[\s*\{ v: (\d+), n: '([^']+)'", js)
    if not m or int(m.group(1)) != code or m.group(2) != name:
        sys.exit('WHATSNEW does not start with v %d / %s (found %s)' % (code, name, m and m.groups()))
    for f in ('upgrade.js',):
        r = subprocess.run(['node', '-e', "new Function(require('fs').readFileSync(process.argv[1],'utf8'))", os.path.join(OUT, f)], capture_output=True, text=True)
        if r.returncode: sys.exit(f + ' does not parse:\n' + r.stderr[-1500:])

    livej = os.path.join(REPO, 'live', 'live.json')
    if os.path.exists(livej) and json.load(open(livej)).get('v', 0) >= code:
        sys.exit('version %d is not newer than the live version %d' % (code, json.load(open(livej))['v']))
    p = os.path.join(OUT, 'index.html'); s = open(p, encoding='utf8').read()
    stamp = str(int(time.time()))
    s = re.sub(r'(upgrade\.css|upgrade\.js|scenes\.js|live\.js)\?v=\d+', lambda mm: mm.group(1) + '?v=' + stamp, s)
    open(p, 'w', encoding='utf8').write(s)
    lp = os.path.join(OUT, 'live.js'); ls = open(lp, encoding='utf8').read()
    ls2 = re.sub(r'var BUNDLE = \d+; /\*@BUNDLE\*/', 'var BUNDLE = %d; /*@BUNDLE*/' % code, ls)
    if ls2 == ls and ('var BUNDLE = %d;' % code) not in ls: sys.exit('live.js has no BUNDLE marker')
    open(lp, 'w', encoding='utf8').write(ls2)
    hashes = file_hashes()

    zname = 'web-%d.zip' % code
    zpath = os.path.join('/tmp', zname)
    if os.path.exists(zpath): os.remove(zpath)
    n = 0
    with zipfile.ZipFile(zpath, 'w') as z:
        for root, dirs, files in os.walk(OUT):
            dirs.sort()
            for f in sorted(files):
                full = os.path.join(root, f); rel = os.path.relpath(full, OUT)
                z.write(full, rel, zipfile.ZIP_STORED if f.lower().endswith(STORE) else zipfile.ZIP_DEFLATED)
                n += 1
    with zipfile.ZipFile(zpath) as z:
        bad = z.testzip()
        if bad or 'index.html' not in z.namelist(): sys.exit('bundle check failed: ' + str(bad))
    mb = max(1, round(os.path.getsize(zpath) / 1048576))
    print('bundle', zname, n, 'files', mb, 'MB')
    if dry: return

    run('git', 'fetch', '-q', 'origin', 'main')
    run('git', 'checkout', '-q', 'main', check=False)
    r = run('git', 'rebase', 'origin/main', check=False)
    if r.returncode: run('git', 'rebase', '--abort', check=False); run('git', 'reset', '-q', '--hard', 'origin/main')

    for f in os.listdir(REPO):
        if re.match(r'web-\d+\.zip$', f): os.remove(os.path.join(REPO, f))
    shutil.copy(zpath, os.path.join(REPO, zname))

    up = json.load(open(os.path.join(REPO, 'update.json')))
    up.update({'web': code, 'bundle': zname, 'bundleMB': mb, 'notes': '\n'.join('• ' + i for i in items)})
    up['apkName'] = name  # older app versions show this name in "Upshifts Bible <name> is ready"
    up['webName'] = name  # newer app versions read this one for web updates
    json.dump(up, open(os.path.join(REPO, 'update.json'), 'w'), indent=1, ensure_ascii=False)

    live = os.path.join(REPO, 'live')
    if os.path.isdir(live): shutil.rmtree(live)
    os.makedirs(os.path.join(live, 'files'))
    json.dump({'v': code, 'files': hashes}, open(os.path.join(live, 'base.json'), 'w'), separators=(',', ':'))
    json.dump({'v': code, 'base': code, 'name': name, 'files': {}, 'notes': items}, open(livej, 'w'), ensure_ascii=False, indent=1)
    open(os.path.join(live, 'files', '.keep'), 'w').close()

    ios = os.path.join(REPO, 'iphone')
    keep = {'sw.js', '.nojekyll'}
    for f in os.listdir(ios):
        if f in keep: continue
        fp = os.path.join(ios, f)
        shutil.rmtree(fp) if os.path.isdir(fp) else os.remove(fp)
    for f in os.listdir(OUT):
        src = os.path.join(OUT, f)
        (shutil.copytree if os.path.isdir(src) else shutil.copy)(src, os.path.join(ios, f))
    ih = open(os.path.join(ios, 'index.html'), encoding='utf8').read()
    ih = ih.replace('<html lang="en"><head>', '<html lang="en"><head>' + IOS_HEAD, 1)
    open(os.path.join(ios, 'index.html'), 'w', encoding='utf8').write(ih)

    st = run('git', 'status', '--porcelain').stdout
    if any(l[3:].startswith('moza/') for l in st.splitlines()): sys.exit('refusing: moza/ would change')
    run('git', 'add', '-A', '.')
    run('git', 'commit', '-q', '-m', 'Upshifts Bible %s' % name)
    for i in range(3):
        r = run('git', 'push', '-q', 'origin', 'HEAD:main', check=False)
        if not r.returncode: break
        run('git', 'fetch', '-q', 'origin', 'main'); run('git', 'rebase', 'origin/main')
    else:
        sys.exit('push failed')
    print('released', name, '(web %d)' % code)


if __name__ == '__main__':
    main()
