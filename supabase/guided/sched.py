import json, re
D = json.load(open('kjv.json')); B = D['books']; K = D['kjv']
clean = lambda t: re.sub(r'\{[^{}]*\}', '', t)
def words(b, c, v1=None, v2=None):
    vs = K[b][str(c)]; vs = vs[(v1 or 1) - 1:(v2 or len(vs))]
    return sum(len(clean(v).split()) for v in vs)
OT = B[:39]; NT = B[39:]
def chapters(books): return [(b, c) for b in books for c in range(1, len(K[b]) + 1)]
def psalm_units():
    u = []
    for c in range(1, 151):
        if c == 119:
            for a, z in [(1, 40), (41, 88), (89, 136), (137, 176)]: u.append(('Psalms', 119, a, z))
        else: u.append(('Psalms', c, None, None))
    return u
def split(seq, days):
    """keep chapters whole and in order; balance words per day"""
    w = [words(b, c) for b, c in seq]; tot = sum(w); out = [[] for _ in range(days)]; acc = 0; d = 0
    for (x, wi) in zip(seq, w):
        # move to next day when this day is past its share (by midpoint of the chapter)
        while d < days - 1 and acc + wi / 2 > tot * (d + 1) / days: d += 1
        out[d].append(x); acc += wi
    return out
def ranges(lst):
    """[(b,c),...] -> ['Genesis 1-3', 'Exodus 1']"""
    res = []; i = 0
    while i < len(lst):
        b, c = lst[i]; j = i
        while j + 1 < len(lst) and lst[j + 1][0] == b and lst[j + 1][1] == lst[j][1] + 1: j += 1
        res.append(f'{b} {c}' if j == i else f'{b} {c}-{lst[j][1]}'); i = j + 1
    return res
def pref(u):
    b, c, a, z = u
    return f'{b} {c}' if a is None else f'{b} {c}:{a}-{z}'
def build(days, nt_times=1, ot=True, psalms_per_day=2, ot_books=None, nt_books=None):
    ps = psalm_units(); slots = days * psalms_per_day
    seqp = [ps[i % len(ps)] for i in range(slots)]
    otseq = chapters([b for b in (ot_books or OT) if b != 'Psalms']) if ot else []
    ntseq = chapters(nt_books or NT) * nt_times
    o = split(otseq, days) if otseq else [[] for _ in range(days)]
    n = split(ntseq, days)
    out = []
    for d in range(days):
        day = []
        if psalms_per_day >= 1: day.append(pref(seqp[d * psalms_per_day]))
        day += ranges(o[d]) + ranges(n[d])
        if psalms_per_day >= 2: day.append(pref(seqp[d * psalms_per_day + 1]))
        out.append(day)
    return out
def load(day):
    t = 0
    for r in day:
        m = re.match(r'^(.+?) (\d+)(?:-(\d+)|:(\d+)-(\d+))?$', r); b, c = m[1], int(m[2])
        if m[3]:
            t += sum(words(b, x) for x in range(c, int(m[3]) + 1))
        elif m[4]: t += words(b, c, int(m[4]), int(m[5]))
        else: t += words(b, c)
    return t
if __name__ == '__main__':
    p = build(125, nt_times=2)
    L = [load(d) for d in p]; ch = [sum((int(r.split('-')[-1]) - int(re.match(r'^.+? (\d+)', r)[1]) + 1) if re.match(r'^.+? \d+-\d+$', r) else 1 for r in d) for d in p]
    print('words/day min %d max %d avg %d' % (min(L), max(L), sum(L) / len(L)), 'minutes at 200wpm ~', round(sum(L) / len(L) / 200))
    print('chapters/day min %d max %d avg %.1f' % (min(ch), max(ch), sum(ch) / len(ch)))
    for i in [0, 1, 2, 60, 124]: print(i + 1, p[i])
