#!/usr/bin/env python3
"""Send a change to every Upshifts Bible app silently: no prompt, no full download.

  python3 live_release.py <code> <name> <notes.json> [--dry]

The apps check live/live.json a few seconds after they open, download only the files listed there that they don't have
yet (each checked by its SHA-256), and use them the next time they open. Only files that differ from the installed
bundle are listed, so a typical update is a few hundred KB.

  - <code> must be newer than the last release (full or live). WHATSNEW in out/upgrade.js must start with it.
  - index.html and live.js can't change this way: if they did, run release.py instead (a full bundle).
  - update.json is not touched, so the apps' own "new version" prompt does not appear.
  - the iPhone copy in iphone/ is refreshed too. The moza/ folder is never touched.
"""
import json, os, re, shutil, subprocess, sys, hashlib
sys.path.insert(0, '/home/claude')
from release import OUT, REPO, run, file_hashes


def main():
    if len(sys.argv) < 4: sys.exit(__doc__)
    code, name, notes_file = int(sys.argv[1]), sys.argv[2], sys.argv[3]
    dry = '--dry' in sys.argv
    items = [i[0] if isinstance(i, list) else i for i in json.load(open(notes_file))['items']]
    js = open(os.path.join(OUT, 'upgrade.js'), encoding='utf8').read()
    m = re.search(r"var WN = window\.WHATSNEW = \[\s*\{ v: (\d+), n: '([^']+)'", js)
    if not m or int(m.group(1)) != code or m.group(2) != name: sys.exit('WHATSNEW does not start with v %d / %s (found %s)' % (code, name, m and m.groups()))
    if not js.rstrip().endswith('window.__upgradeOK = 1;'): sys.exit('upgrade.js must end with window.__upgradeOK = 1;')
    r = subprocess.run(['node', '-e', "new Function(require('fs').readFileSync(process.argv[1],'utf8'))", os.path.join(OUT, 'upgrade.js')], capture_output=True, text=True)
    if r.returncode: sys.exit('upgrade.js does not parse:\n' + r.stderr[-1500:])

    run('git', 'fetch', '-q', 'origin', 'main')
    run('git', 'checkout', '-q', 'main', check=False)
    r = run('git', 'rebase', 'origin/main', check=False)
    if r.returncode: run('git', 'rebase', '--abort', check=False); run('git', 'reset', '-q', '--hard', 'origin/main')
    live = os.path.join(REPO, 'live')
    base = json.load(open(os.path.join(live, 'base.json')))
    prev = json.load(open(os.path.join(live, 'live.json')))
    if code <= prev['v']: sys.exit('version %d is not newer than %d' % (code, prev['v']))
    # the shell must be the one in the installed bundle
    ios_index = os.path.join(REPO, 'iphone', 'index.html')
    lj = open(os.path.join(OUT, 'live.js'), encoding='utf8').read()
    if ('var BUNDLE = %d;' % base['v']) not in lj: sys.exit('live.js changed (or is not from bundle %d): run release.py' % base['v'])
    bundled = subprocess.run(['git', 'show', 'HEAD:iphone/live.js'], cwd=REPO, capture_output=True, text=True).stdout
    if bundled and bundled != lj: sys.exit('live.js differs from the released bundle: run release.py')
    idx = open(os.path.join(OUT, 'index.html'), encoding='utf8').read()
    shipped = open(ios_index, encoding='utf8').read()
    if re.sub(r'<meta name="apple.*?</script>', '', shipped, count=1, flags=re.S) != idx: sys.exit('index.html changed since the bundle: run release.py')

    now = file_hashes()
    changed = {p: h for p, h in now.items() if base['files'].get(p) != h}
    if not changed: sys.exit('nothing changed since bundle %d' % base['v'])
    size = sum(os.path.getsize(os.path.join(OUT, p)) for p in changed)
    print('live %d: %d files, %.1f MB before compression' % (code, len(changed), size / 1048576))
    for p in sorted(changed): print('  ', p)
    if dry: return

    files = os.path.join(live, 'files')
    shutil.rmtree(files); os.makedirs(files); open(os.path.join(files, '.keep'), 'w').close()
    for p in changed:
        dst = os.path.join(files, p); os.makedirs(os.path.dirname(dst), exist_ok=True); shutil.copy(os.path.join(OUT, p), dst)
    json.dump({'v': code, 'base': base['v'], 'name': name, 'files': changed, 'notes': items}, open(os.path.join(live, 'live.json'), 'w'), ensure_ascii=False, indent=1)
    up = json.load(open(os.path.join(REPO, 'update.json'))); up['live'] = code; up['liveName'] = name
    json.dump(up, open(os.path.join(REPO, 'update.json'), 'w'), indent=1, ensure_ascii=False)
    # the iPhone web app is served straight from the site, so it simply gets the new files
    ios = os.path.join(REPO, 'iphone')
    for p in now:
        src = os.path.join(OUT, p); dst = os.path.join(ios, p)
        if not os.path.exists(dst) or hashlib.sha256(open(dst, 'rb').read()).hexdigest() != now[p]:
            os.makedirs(os.path.dirname(dst), exist_ok=True); shutil.copy(src, dst)
    st = run('git', 'status', '--porcelain').stdout
    if any(l[3:].startswith('moza/') for l in st.splitlines()): sys.exit('refusing: moza/ would change')
    run('git', 'add', '-A', '.')
    run('git', 'commit', '-q', '-m', 'Upshifts Bible %s (live update)' % name)
    for i in range(3):
        r = run('git', 'push', '-q', 'origin', 'HEAD:main', check=False)
        if not r.returncode: break
        run('git', 'fetch', '-q', 'origin', 'main'); run('git', 'rebase', 'origin/main')
    else: sys.exit('push failed')
    print('live update', name, '(%d) sent: the apps pick it up the next time they open' % code)


if __name__ == '__main__':
    main()
