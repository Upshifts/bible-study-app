import json, re
from sched import build, load, words, K, B
rx = re.compile(r'^(.+?) (\d+)(?::(\d+)(?:-(\d+))?|-(\d+))?$')
def read_titles(files):
    T, G = {}, {}
    for f in files:
        b = None
        for ln in open(f, encoding='utf8'):
            ln = ln.rstrip('\n')
            if not ln.strip(): continue
            if ln.startswith('B:'): b = ln[2:].strip(); T[b] = []; G[b] = []; continue
            t, _, tg = ln.partition('|'); T[b].append(t.strip()); G[b].append(tg.strip())
    return T, G
T, G = read_titles(['t%d.txt' % i for i in range(1, 7)])
C = {}
for ln in open('christ.txt', encoding='utf8'):
    ln = ln.strip()
    if ln: ch, note, ref = ln.split('|'); C[ch] = [note.replace('"', ''), ref]
N = json.load(open('names.json'))
for b in N:  # drop group words that slipped through
    N[b] = [[w for w in L if w not in ('Philistine', 'Pharaoh\u2019s')] for L in N[b]]
Q = json.load(open('questions.json'))['aud']
def stats(days):
    ch = 0; vs = 0; rd = 0; tot = 0
    for d in days:
        for r in d:
            m = rx.match(r); b, c = m[1], int(m[2]); rd += 1
            if m[5]: cs = range(c, int(m[5]) + 1); ch += len(cs); vs += sum(len(K[b][str(x)]) for x in cs)
            elif m[3]: vs += int(m[4] or m[3]) - int(m[3]) + 1; ch += 0
            else: ch += 1; vs += len(K[b][str(c)])
        tot += load(d)
    return {'days': len(days), 'readings': rd, 'chapters': ch, 'verses': vs, 'minutes': max(1, round(tot / len(days) / 200))}
def check(days):
    for d in days:
        for r in d:
            m = rx.match(r); assert m and m[1] in K, r
            b, c = m[1], int(m[2]); assert str(c) in K[b], r
            if m[5]: assert str(int(m[5])) in K[b], r
            if m[3]: assert int(m[4] or m[3]) <= len(K[b][str(c)]), r
# kids: one Kids Bible story a day, read from the passages the story tells (merged per chapter)
S = json.load(open('kstories.json'))
def kid_units(s):
    spans = {}
    order = []
    for pr in s['p']:
        for part in re.split(r';\s*', pr.replace('\u2013', '-')):
            m = re.match(r'^(?:(.+?) )?(\d+):(\d+)(?:-(\d+))?((?:,\s*\d+(?:-\d+)?)*)$', part.strip())
            if not m: continue
            b = m[1] or (order[-1][0] if order else None)
            if b == 'Psalm': b = 'Psalms'
            if b == 'Song of Songs': b = 'Song of Solomon'
            if not b or b not in K: continue
            c = int(m[2]); nums = [int(m[3]), int(m[4] or m[3])] + [int(x) for x in re.findall(r'\d+', m[5] or '')]
            key = (b, c)
            if key not in spans: spans[key] = [min(nums), max(nums)]; order.append(key)
            else: spans[key] = [min(spans[key][0], min(nums)), max(spans[key][1], max(nums))]
    out = []
    for (b, c) in order[:3]:
        a, z = spans[(b, c)]; z = min(z, len(K[b][str(c)])); out.append(f'{b} {c}:{a}-{z}' if a != 1 or z != len(K[b][str(c)]) else f'{b} {c}')
    return out
kdays = []; klab = []; kids_ids = []
for s in S:
    u = kid_units(s)
    if not u:
        rr = re.sub(r'^Psalm ', 'Psalms ', s['r'].replace('\u2013', '-')); m = rx.match(rr)
        u = [rr] if m and m[1] in K else []
    if not u: continue
    kdays.append(u); klab.append(s['n']); kids_ids.append(s['id'])
check(kdays)
PL = [
 ('couples-125', 'Christ & His Bride: Couples', 'couples', 125, 2, 'heart', 'Read the whole Bible together in 125 days: a psalm to open and close each day, the Old Testament from Genesis, and the New Testament twice. Each day starts with a mind map and ends with questions on Christ and the church, growing each other, and memory cards. Read with your spouse on two phones.'),
 ('family-365', 'Family Bible Year', 'family', 365, 1, 'home', 'The whole Bible as a family in a year: a psalm, the Old Testament, the New Testament and a closing psalm, about 13 minutes a day. A mind map to start, and questions for parents and children to finish.'),
 ('teens-180', 'Teens: The Whole Story', 'teens', 180, 1, 'bolt', 'The whole Bible in 180 days for teenagers, with questions about identity, friends, temptation and following Jesus today.'),
 ('church-365', 'Church Together: Bible in a Year', 'church', 365, 1, 'hands', 'Read the whole Bible together as a church in a year, with questions for small groups about life together as Christ\u2019s body.'),
 ('leaders-180', 'Shepherds: Leaders\u2019 Bible Plan', 'leaders', 180, 2, 'crown', 'For pastors, elders and ministry leaders: the whole Bible in 180 days with the New Testament twice, and questions on shepherding God\u2019s flock and caring for your own soul.'),
]
plans = []
for pid, title, aud, days, nt, icon, desc in PL:
    d = build(days, nt_times=nt); check(d)
    plans.append({'id': pid, 'title': title, 'cat': 'guided', 'desc': desc, 'days': d, 'labels': None, 'featured': pid == 'couples-125',
                  'tags': ['guided', aud, 'whole bible'], 'icon': icon, 'stats': stats(d), 'guide': aud})
plans.append({'id': 'kids-151', 'title': 'Kids: Bible Stories Plan', 'cat': 'guided', 'desc': 'One Bible story a day for children, from Creation to the New Jerusalem: read the story in Kids Bible, then the Bible passage itself, with simple questions and a memory verse.',
              'days': kdays, 'labels': klab, 'featured': False, 'tags': ['guided', 'kids', 'stories'], 'icon': 'leaf', 'stats': stats(kdays), 'guide': 'kids', 'kids': kids_ids})
LZ = json.load(open('lens.json')); del LZ['_doc']
for r in LZ['found']:
    m = re.match(r'^(.+?) (\d+):(\d+)(?:-(\d+))?$', r); assert m and int(m[4] or m[3]) <= len(K[m[1]][m[2]]), r
assert set(LZ['lens']) == set('cr cv pr fa ob sn ju me fo wo py lw ho de wi fm ma le su hp ki mi lv gr wa pv ph re un se'.split())
guide = {'v': 2, 'T': T, 'G': G, 'N': N, 'C': C, 'Q': Q, 'L': LZ}
json.dump(guide, open('/home/claude/out/guide.json', 'w'), ensure_ascii=False, separators=(',', ':'))
P = json.load(open('/home/claude/out/plans.json'))
P['plans'] = [p for p in P['plans'] if p.get('cat') != 'guided'] + plans
json.dump(P, open('/home/claude/out/plans.json', 'w'), ensure_ascii=False, separators=(',', ':'))
for p in plans: print(p['id'], p['stats'], p['days'][0])
