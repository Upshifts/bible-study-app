import json, re, unicodedata, collections, sys
sys.path.insert(0, '/home/claude/work/orig'); from curated import *
O = '/home/claude/out/orig/'
K = json.load(open('/home/claude/work/guided/kjv.json'))['kjv']
BOOKS = list(K.keys()); assert len(BOOKS) == 66
LEX = json.load(open(O + 'lex.json'))['w']
OB = {}
def ob(b):
    if b not in OB: OB[b] = json.load(open(O + '%02d.json' % (BOOKS.index(b) + 1)))['v']
    return OB[b]
def pref(r):
    m = re.match(r'^(.+) (\d+):(\d+)(?:-(\d+))?$', r); assert m, r; return m.group(1), int(m.group(2)), int(m.group(3)), int(m.group(4) or m.group(3))
def plain(t): return re.sub(r'\s+', ' ', re.sub(r'\{[^}]*\}', '', t)).strip()
def tags(b, c, v): return re.findall(r'[HG]\d+', K[b][str(c)][v - 1])
err = []
# ---- idioms
idi = []
for ref, sts, kjv, lit, note in IDIOMS:
    b, c, v, _ = pref(ref); W = ob(b).get('%d:%d' % (c, v))
    if not W: err.append('idiom no verse ' + ref); continue
    ws = [w for w in W if w[3] in sts]
    miss = [s for s in sts if s not in [w[3] for w in W]]
    if miss: err.append('idiom %s missing %s have %s' % (ref, miss, [w[3] for w in W])); continue
    # keep the phrase in text order, first occurrence of each strong (Psalm 104:35 etc)
    seen = set(); keep = []
    for w in W:
        if w[3] in sts and w[3] not in seen: seen.add(w[3]); keep.append(w)
    if kjv.replace('’', "'").split(' ... ')[0].lower().replace('?', '') not in plain(K[b][str(c)][v - 1]).replace('’', "'").lower().replace('?',''):
        err.append('idiom kjv wording not in verse %s: %s | %s' % (ref, kjv, plain(K[b][str(c)][v - 1])))
    idi.append({'r': ref, 'o': ' '.join(w[0] for w in keep), 't': ' '.join(w[1] for w in keep), 'k': kjv, 'l': lit, 'n': note, 's': sts, 'he': BOOKS.index(b) < 39})
# ---- LXX
LX = '/home/claude/eliranwong/lxx-swete-1930/'
vv = [l.rstrip('\n').split('\t') for l in open(LX + '00-Swete_versification.csv', encoding='utf8')]
words = [l.rstrip('\n').split('\t') for l in open(LX + '01-Swete_word_with_punctuations.csv', encoding='utf8')]
wtxt = {int(a): b for a, b in words}
starts = [(int(a), r) for a, r in vv]
LXV = {}
for i, (a, r) in enumerate(starts):
    z = starts[i + 1][0] if i + 1 < len(starts) else len(words) + 1
    LXV[r] = ' '.join(wtxt[k] for k in range(a, z) if k in wtxt)
LXC = {'Genesis': 'Gen', 'Exodus': 'Exo', 'Leviticus': 'Lev', 'Deuteronomy': 'Deu', 'Psalms': 'Psa', 'Isaiah': 'Isa', 'Hosea': 'Hos', 'Joel': 'Joe', 'Zechariah': 'Zec', 'Habakkuk': 'Hab', 'Malachi': 'Mal'}
def norm(s):
    s = unicodedata.normalize('NFD', s); s = ''.join(ch for ch in s if not unicodedata.combining(ch)).lower().replace('ς', 'σ')
    return [w for w in re.split(r'[^α-ω]+', s) if len(w) > 2]
def sim(a, b):
    A, B = norm(a), norm(b)
    if not A or not B: return 0
    # compare by 4-letter stems so endings don't matter
    sa = set(w[:4] for w in A); sb = set(w[:4] for w in B); return len(sa & sb) / max(1, min(len(sa), len(sb)))
quotes = []
for nt, ot, note in QUOTES:
    nb, nc, nv, _ = pref(nt); obk, oc, ov, _ = pref(ot)
    NW = ob(nb).get('%d:%d' % (nc, nv)); HW = ob(obk).get('%d:%d' % (oc, ov))
    if not NW or not HW: err.append('quote missing ' + nt + ' ' + ot); continue
    gk = ' '.join(w[0] for w in NW if (len(w) < 6 or w[5] != 't'))
    best = (0, None)
    code = LXC.get(obk)
    if code:
        for cc in ([oc - 1, oc] if obk == 'Psalms' else [oc]):
            for vx in range(max(1, ov - 2), ov + 3):
                r = '%s.%d:%d' % (code, cc, vx)
                if r in LXV:
                    s = sim(gk, LXV[r])
                    if s > best[0]: best = (s, r)
    lx = None
    if best[1] and best[0] >= 0.3:
        m = re.match(r'(\w+)\.(\d+):(\d+)', best[1]); lx = {'r': '%d:%d' % (int(m.group(2)), int(m.group(3))), 't': LXV[best[1]], 's': round(best[0], 2)}
    else: err.append('note: no LXX match %s %s %s' % (nt, ot, best))
    quotes.append({'n': nt, 'o': ot, 'g': [[w[0], w[1], w[2]] for w in NW if (len(w) < 6 or w[5] != 't')], 'h': [[w[0], w[1], w[2]] for w in HW], 'x': lx, 'm': note})
# ---- flows
flows = []
for ref, title, lines in FLOWS:
    b, c, a, z = pref(ref)
    txt = ' '.join(plain(K[b][str(c)][v - 1]) for v in range(a, z + 1))
    sq = lambda s: re.sub(r'[^a-z]', '', s.lower())
    if sq(txt) != sq(' '.join(t for _, t in lines)): err.append('flow mismatch ' + ref + '\n' + sq(txt) + '\n' + sq(' '.join(t for _, t in lines)))
    flows.append({'r': ref, 'h': title, 'l': lines})
# ---- keywords
kw = {}
for k, n in KEYWORDS.items():
    if k not in LEX: err.append('kw missing ' + k); continue
    kw[k] = n
# ---- first 100 words
cnt = {'gr': collections.Counter(), 'he': collections.Counter()}; refs = {'gr': collections.defaultdict(list), 'he': collections.defaultdict(list)}
tot = {'gr': 0, 'he': 0}
for i, b in enumerate(BOOKS):
    L = 'he' if i < 39 else 'gr'
    for key, W in ob(b).items():
        c, v = map(int, key.split(':'))
        kjvt = set(tags(b, c, v))
        for w in W:
            if len(w) > 5 and w[5] == 't': continue
            s = w[3]; cnt[L][s] += 1; tot[L] += 1
            if s in kjvt and len(refs[L][s]) < 400: refs[L][s].append((b, c, v))
first = {}
for L in ('gr', 'he'):
    out = []; cov = 0
    for s, n in cnt[L].most_common():
        if s not in LEX: continue
        if LEX[s][2].endswith('-P') or LEX[s][2].endswith('-L'): continue  # names and places are learned separately
        # prefer short verses as examples
        rs = sorted(refs[L][s], key=lambda r: len(plain(K[r[0]][str(r[1])][r[2] - 1])))[:4]
        if not rs: continue
        out.append([s, LEX[s][0], LEX[s][1], LEX[s][3], n, ['%s %d:%d' % r for r in rs], LEX[s][2]]); cov += n
        if len(out) == 100: break
    first[L] = {'w': out, 'cover': round(100 * cov / tot[L], 1), 'total': tot[L]}
# ---- names
names = {}
for s, e in LEX.items():
    if not (e[2].endswith('-P') or e[2].endswith('-L')): continue
    m = re.search(r'§\s*([^=§]{1,60}?)\s*=\s*"([^"]{1,80})"', e[4] or '')
    if m: names[s] = [e[3], m.group(2)]
for g, h in GNAMES.items():
    if g in LEX and h in names: names[g] = [LEX[g][3], names[h][1], h]
    elif g not in LEX: err.append('gname missing ' + g)
    else: err.append('gname no meaning for ' + h + ' ' + str(LEX.get(h, [''])[:4]))
for g, (mn, ref) in GNAME_OWN.items():
    if g in LEX and mn: names[g] = [LEX[g][3], mn] + ([ref] if ref else [])
def lx(k): e = LEX.get(k); return [k, e[0], e[1], e[3]] if e else None
letters = {}
for L, rows in (('he', HEB_LETTERS), ('gr', GRK_LETTERS)):
    out = []
    for ch, nm, snd, ex in rows:
        e = lx(ex) if ex else None
        if ex and not e: err.append('letter ex missing ' + ex)
        if e and not (e[1].replace('\u05bc', '')[:1] in ch or unicodedata.normalize('NFD', e[1])[0].upper() in ch or unicodedata.normalize('NFD', e[1])[0] in ch): err.append('letter example does not start with letter %s %s' % (ch, e[1]))
        out.append([ch, nm, snd, e])
    letters[L] = out
kwo = {k: [n] + lx(k)[1:] for k, n in kw.items()}
for r in REBUILD:
    b, c, v, _ = pref(r)
    if str(c) not in K[b] or len(K[b][str(c)]) < v: err.append('rebuild ref ' + r)
print('\n'.join(err))
json.dump({'v': 1, 'src': 'STEPBible.org (Tyndale House, CC BY 4.0); Septuagint: Swete (public domain), digital text via LXX-Swete-1930', 'idioms': idi, 'quotes': quotes, 'flows': flows, 'kw': kwo, 'first': first, 'letters': letters, 'rebuild': REBUILD}, open(O + 'study.json', 'w', encoding='utf8'), ensure_ascii=False, separators=(',', ':'))
json.dump(names, open(O + 'names.json', 'w', encoding='utf8'), ensure_ascii=False, separators=(',', ':'))
print('idioms', len(idi), 'quotes', len(quotes), 'lxx', sum(1 for q in quotes if q['x']), 'flows', len(flows), 'kw', len(kw), 'names', len(names))
print('cover', first['gr']['cover'], first['he']['cover'], [x[1:4] for x in first['gr']['w'][:6]], [x[2:4] for x in first['he']['w'][:6]])
