import json, os, glob, gzip, base64, time, re
now = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()); ms = int(time.time() * 1000); today = now[:10]; plan = []
def load(c, k):
    p = '/tmp/spd/%s/%s.json' % (c, k)
    if not os.path.exists(p): return None
    d = json.load(open(p)); return d['data'] if isinstance(d.get('data'), dict) and not any(x in d for x in ('tldr', 'next', 'lines', 'k')) else d
m = json.load(open(glob.glob('/tmp/spd/**/main_*.json', recursive=True)[0])); m = m.get('data', m)
s = json.loads(gzip.decompress(base64.b64decode(m['gz'])))['summary']
def norm(x): return ' '.join(str(x or '').lower().split())
def pieces(names):
    out = set()
    for n in names:
        n = str(n or '').strip(); head = n.split(' (')[0]
        out.add(norm(n)); out.add(norm(head)); out.update(norm(x) for x in re.findall(r'\(([^()]*)\)', n)); out.update(norm(x) for x in head.split(' / '))
    out.discard(''); return out
K = dict((load('keynames', 'all') or {}).get('k') or {})
proj = {p['key']: p for p in s['projects']}
def put(k, names, shown, is_proj):
    old = K.get(k) or {}
    K[k] = {'n': sorted(set(old.get('n') or []) | set(str(x).strip() for x in names if x and str(x).strip())), 'd': str(shown or k)[:120], 'p': is_proj, 'seen': today}
for k, p in proj.items(): put(k, (p.get('codes') or []) + (p.get('use') or []), ((p.get('codes') or []) + (p.get('use') or []) + [k])[0], True)
for u in s.get('upcoming') or []:
    if u['key'] not in proj: put(u['key'], [u.get('name')] + list(u.get('names') or []), u.get('name'), False)
def text(t): return bool(t and (str(t.get('tldr') or '').strip() or t.get('next')))
cand = {}
for k in proj:
    if load('tldr', k) is not None: continue
    mine = set(norm(x) for x in K[k]['n'])
    hits = [o for o, e in K.items() if o not in proj and text(load('tldr', o)) and mine & (set(norm(x) for x in e['n']) if e.get('p') else pieces(e['n']))]
    if len(hits) == 1: cand[k] = hits[0]
for k, o in sorted(cand.items()):
    if list(cand.values()).count(o) != 1: continue
    t = load('tldr', o)
    doc = {'tldr': str(t.get('tldr') or ''), 'next': list(t.get('next') or []), 'updatedAt': ms, 'carried_from': o, 'carried_at': now, 'carried_name': K[o]['d']}
    json.dump(doc, open('/tmp/spd/out/carry_tldr_%s.json' % k, 'w'))
    json.dump({'key': k, 'src': 'carried from ' + o, 'before': {'tldr': '', 'next': [], 'updatedAt': None, 'by': None}, 'after': doc}, open('/tmp/spd/out/carry_hist_%s.json' % k, 'w'))
    a = load('slacktodo', o); auto = a is not None and load('slacktodo', k) is None
    if auto: json.dump(a, open('/tmp/spd/out/carry_auto_%s.json' % k, 'w'))
    plan.append([k, 'from ' + o, 'history id %s_%d' % (k, ms), 'slacktodo too' if auto else 'no slacktodo'])
json.dump({'k': K, 'at': now}, open('/tmp/spd/out/keynames.json', 'w'))
print(json.dumps(plan))
