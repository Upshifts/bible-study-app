import json, sys, re
K = json.load(open('kjv.json'))['kjv']
TAGS = set('cr cv pr fa ob sn ju me fo wo py lw ho de wi fm ma le su hp ki mi lv gr wa pv ph re un se'.split())
ok = True; data = {}
for f in sys.argv[1:]:
    b = None
    for ln in open(f, encoding='utf8'):
        ln = ln.rstrip('\n')
        if not ln.strip(): continue
        if ln.startswith('B:'): b = ln[2:].strip(); data[b] = []; continue
        t, _, tg = ln.partition('|')
        bad = [x for x in tg.split(',') if x not in TAGS]
        if bad or not t.strip(): print('BAD', b, len(data[b]) + 1, ln); ok = False
        data[b].append((t.strip(), tg.split(',')))
for b, v in data.items():
    if b not in K: print('NO BOOK', b); ok = False; continue
    if len(v) != len(K[b]): print('COUNT', b, len(v), 'should be', len(K[b])); ok = False
print('ok' if ok else 'problems', len(data), 'books', sum(len(v) for v in data.values()), 'chapters')
