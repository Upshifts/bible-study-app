import re, json, os, glob, collections
SRC = '/home/claude/stepbible/stepbible-data/Translators Amalgamated OT+NT/'
APP = json.load(open('/home/claude/work/guided/kjv.json'))['books']
ABBR = {}  # STEP abbreviations -> app book names
step = ['Gen','Exo','Lev','Num','Deu','Jos','Jdg','Rut','1Sa','2Sa','1Ki','2Ki','1Ch','2Ch','Ezr','Neh','Est','Job','Psa','Pro','Ecc','Sng','Isa','Jer','Lam','Ezk','Dan','Hos','Jol','Amo','Oba','Jon','Mic','Nam','Hab','Zep','Hag','Zec','Mal',
        'Mat','Mrk','Luk','Jhn','Act','Rom','1Co','2Co','Gal','Eph','Php','Col','1Th','2Th','1Ti','2Ti','Tit','Phm','Heb','Jas','1Pe','2Pe','1Jn','2Jn','3Jn','Jud','Rev']
for a, b in zip(step, APP): ABBR[a] = b
out = collections.defaultdict(lambda: collections.defaultdict(list))
LEMMA = {}
def strong(s):
    m = re.search(r'\{?([HG]\d+)[A-Z]?\}?', s); return m.group(1) if m else ''
def norm(sn):  # H0430 -> H430 (the app's numbering)
    return sn[0] + str(int(sn[1:])) if sn else ''
# Greek
FULLC = {}
def nk(c):
    m = re.match(r'^([HG])0*(\d+)([A-Za-z]?)', c or ''); return (m.group(1) + m.group(2) + m.group(3).upper()) if m else ''
for f in sorted(glob.glob(SRC + 'TAGNT*.txt')):
    for ln in open(f, encoding='utf8'):
        m = re.match(r'^([1-3]?[A-Za-z]{2,3})\.(\d+)\.(\d+)#(\d+)=(\S+)\t', ln)
        if not m: continue
        c = ln.rstrip('\n').split('\t')
        bk, ch, vs, typ = m.group(1), m.group(2), m.group(3), m.group(5)
        if bk not in ABBR: continue
        g = re.match(r'^(.*?)\s*\((.*?)\)\s*$', c[1]); greek, tr = (g.group(1), g.group(2)) if g else (c[1], '')
        ds, _, morph = c[3].partition('=')
        lem, _, gl = c[4].partition('=')
        eds = c[5]
        flag = '' if 'NA28' in eds or 'NA27' in eds else ('t' if 'TR' in eds or 'Byz' in eds else 'o')  # t: only in the Textus Receptus/Byzantine (KJV's text), o: other
        if flag == 'o': continue
        _k = nk((re.search(r'[GH]\d+[A-Za-z]?', ds) or re.search('', '')).group(0)); FULLC[_k] = FULLC.get(_k, 0) + 1
        sn = norm(strong(ds)); W = [greek, tr, c[2].strip(), sn, morph.strip()] + ([flag] if flag else []); out[ABBR[bk]][ch + ':' + vs].append(W)
        if sn and sn not in LEMMA: LEMMA[sn] = [lem.strip(), gl.strip()]
# Hebrew
for f in sorted(glob.glob(SRC + 'TAHOT*.txt')):
    for ln in open(f, encoding='utf8'):
        m = re.match(r'^([1-3]?[A-Za-z]{2,3})\.(\d+)\.(\d+)(?:\([^)]*\))?#(\d+)=(\S+)\t', ln)
        if not m: continue
        c = ln.rstrip('\n').split('\t')
        bk, ch, vs, typ = m.group(1), m.group(2), m.group(3), m.group(5)
        if bk not in ABBR or not re.search(r'[LQ]', typ.split('(')[0]): continue
        if typ.startswith('K'): continue  # written-only form (Ketiv): the read form (Qere) is kept
        heb = c[1].replace('/', ''); tr = c[2].replace('/', '').replace('.', ''); tl = c[3].replace('/', ' ').replace('  ', ' ').strip()
        mf = re.search(r'\{([HG]\d+[A-Za-z]?)\}', c[4])
        if mf: FULLC[nk(mf.group(1))] = FULLC.get(nk(mf.group(1)), 0) + 1
        main = re.search(r'\{([HG]\d+)[A-Za-z]?\}', c[4]); sn = norm(main.group(1)) if main else norm(strong(c[4]))
        lex = re.search(r'\{' + re.escape(main.group(1) if main else '') + r'[A-Za-z]?=([^=]*)=([^}»]*)', c[11]) if main and len(c) > 11 else None
        lem, gl = (lex.group(1), lex.group(2).strip(': ').strip()) if lex else ('', '')
        out[ABBR[bk]][ch + ':' + vs].append([heb, tr, tl, sn, c[5].strip()])
        if sn and sn not in LEMMA and lem: LEMMA[sn] = [lem, gl]
os.makedirs('/home/claude/out/orig', exist_ok=True)
tot = 0
for b, vv in out.items():
    i = APP.index(b)
    data = {'b': b, 'lang': 'he' if i < 39 else 'gr', 'v': vv}
    s = json.dumps(data, ensure_ascii=False, separators=(',', ':')); tot += len(s.encode())
    open('/home/claude/out/orig/%02d.json' % (i + 1), 'w', encoding='utf8').write(s)
# brief dictionary (STEPBible TBESG/TBESH, CC BY)
LEX = {}; LEXN = {}
def clean(t):
    t = re.sub(r'<ref=[^>]*>', '', t); t = re.sub(r'<BR\s*/?>', ' ', t, flags=re.I); t = re.sub(r'<[^>]+>', '', t); t = re.sub(r'__\s*', '', t)
    return re.sub(r'\s+', ' ', t).strip()
for f in glob.glob('/home/claude/stepbible/stepbible-data/Lexicons/TBES*.txt'):
    for ln in open(f, encoding='utf8'):
        c = ln.rstrip('\n').split('\t')
        if len(c) < 8 or not re.match(r'^[HG]\d{4}[A-Za-z]?$', c[0]): continue
        sn = norm(re.match(r'^([HG]\d+)', c[0]).group(1))
        n = FULLC.get(nk(c[1].split()[0] if c[1].strip() else c[0]), 0)
        if sn in LEX and n <= LEXN.get(sn, -1): continue
        d = clean(c[7]); d = d[:700] + ('…' if len(d) > 700 else '')
        LEX[sn] = [c[3].strip(), c[4].strip(), c[5].strip(), c[6].strip(), d]; LEXN[sn] = n
for sn, (lem, gl) in LEMMA.items():
    if sn not in LEX: LEX[sn] = [lem, '', '', gl, '']
json.dump({'v': 1, 'src': 'STEPBible.org (Tyndale House, Cambridge), CC BY 4.0', 'w': LEX}, open('/home/claude/out/orig/lex.json', 'w', encoding='utf8'), ensure_ascii=False, separators=(',', ':'))
print('lex', len(LEX), round(os.path.getsize('/home/claude/out/orig/lex.json') / 1e6, 1), 'MB')
print(len(out), 'books', round(tot / 1e6, 1), 'MB')
print(out['John']['3:16'][:6]); print(out['Genesis']['1:1'][:4])
# tidy the Hebrew: drop STEPBible's punctuation separator and the paseq mark
for n in range(1, 67):
    p = '/home/claude/out/orig/%02d.json' % n; j = json.load(open(p))
    for k, W in j['v'].items():
        for w in W: w[0] = w[0].replace('\\', '').replace('\u05c0', '').strip()
    open(p, 'w', encoding='utf8').write(json.dumps(j, ensure_ascii=False, separators=(',', ':')))
