"""StarBridge location alias generator.

Reads an offline export of game data (StarMap records, LayerBackups.xml, global.ini) and links
the object-container / quantum-target codes that appear in Game.log to StarMap locations.
The game-data source is a local unpacked export directory. Keep raw unpacked files
and research output out of the repository.
For each major game version: unpack -> run the generator -> review the differences
against the existing supplement -> assign review tiers to approved new links.

Linking rules, all derived from the data (no hand-written place table):
  R1  the code itself, after stripping LOC_/OOC_/_LOC/_OC/ObjectContainer_/_objectContainer and
      the {GUID}, equals a StarMap record code;
  R2  an OOC_* container maps to the StarMap body it names (OOC_Stanton_2_Crusader -> Stanton2,
      OOC_Stanton1_L5 -> Stanton1_L5);
  R3  inside the container's subtree (LayerBackups ancestry chains) some token equals a StarMap
      record code, or is a quantum code the existing catalog already aliases -> that location
      (only when the subtree points to exactly one location below the container's body);
  R3b a token rs_ext_/rs_int_<body>-<point> in the subtree names a rest stop; it maps to the StarMap
      record RR_<BODY>_<POINT> when that record exists (checked against the data, not assumed);
  R5  word match: split the container code and StarMap codes into words (underscores, camel case,
      digit/letter boundaries); the StarMap record in the same star system sharing the most words
      (at least 2, all numbers must agree, unique best) wins;
  R4  otherwise the nearest ancestor that resolved (reported as "上级地点", lower confidence).
Research output includes names and evidence. The product supplement stores identifier links and review metadata.
"""
import argparse, glob, json, os, re, sys
from collections import Counter, defaultdict
import xml.etree.ElementTree as ET

GUID = re.compile(r'_?\{[0-9A-Fa-f-]{36}\}$')

def read_ini(path):
    d = {}
    with open(path, encoding='utf-8-sig', errors='replace') as f:
        for line in f:
            if '=' in line:
                k, v = line.rstrip('\n').split('=', 1)
                d[k.split(',')[0].strip().lower()] = v.strip()
    return d

def load_starmap(root):
    recs = {}
    for p in glob.glob(os.path.join(root, 'Data/Libs/foundry/records/starmap/**/*.xml'), recursive=True):
        try:
            with open(p, encoding='utf-8', errors='replace') as f:
                head = f.read(4000)
        except OSError:
            continue
        m = re.match(r'<StarMapObject\.([^\s>]+)\s', head)
        if not m:
            continue
        attr = dict(re.findall(r'(\w+)="([^"]*)"', head.split('>', 1)[0]))
        recs[m.group(1).lower()] = {'code': m.group(1), 'name': attr.get('name', ''), 'parent': attr.get('parent'),
                                    'ref': attr.get('__ref'), 'navIcon': attr.get('navIcon'), 'path': attr.get('__path')}
    byref = {r['ref']: r for r in recs.values() if r.get('ref')}
    return recs, byref

def norm(token):
    t = GUID.sub('', token.strip())
    for pre in ('ObjectContainer_', 'LOC_', 'OOC_'):
        if t.lower().startswith(pre.lower()):
            t = t[len(pre):]
    for suf in ('_objectContainer', '_LOC', '_OC', '_City'):
        if t.lower().endswith(suf.lower()):
            t = t[: -len(suf)]
    return t

def ooc_to_body(token):
    t = GUID.sub('', token)
    if not t.startswith('OOC_'):
        return []
    parts = t[4:].split('_')
    out = []
    # OOC_Stanton_2_Crusader -> Stanton2 ; OOC_Stanton_1d_Ita -> Stanton1d ; OOC_Stanton1_L5 -> Stanton1_L5
    if len(parts) >= 2 and re.match(r'^\d+[a-z]?$', parts[1]):
        out.append(parts[0] + parts[1])
    out.append('_'.join(parts))
    if len(parts) >= 1:
        out.append(parts[0])
    return out

STOP = {'the', 'ab', 'oc', 'loc', 'ooc', 'objectcontainer', 'object', 'container', 'final', 'set', 'all', 'int', 'ext',
        'stanton', 'pyro', 'nyx', 'star', 'city', 'base', 'bases', 'cluster', 'asteroid', 'station'}
# Abbreviations that object-container names use for words StarMap codes spell out.
ABBR = {'med': 'medium', 'sml': 'small', 'lrg': 'large', 'mine': 'mining', 'orbtl': 'orbital', 'plat': 'platform',
        'astrd': 'asteroid'}

def words(code):
    t = GUID.sub('', code)
    t = re.sub(r'([a-z])([A-Z])', r'\1 \2', t)
    t = re.sub(r'([A-Za-z])(\d)', r'\1 \2', t)
    t = re.sub(r'(\d)([A-Za-z])', r'\1 \2', t)
    out = []
    for w in re.split(r'[^A-Za-z0-9]+', t.lower()):
        if not w: continue
        m = re.match(r'^(region)([a-d]{1,2})$', w)
        if m: out += [m.group(1), m.group(2)]; continue
        out.append(ABBR.get(w, w))
    return out

def numbers(ws):
    return [str(int(w)) for w in ws if w.isdigit()]

TIERS = {"A", "B", "C"}
SUPPLEMENT_ABOUT = (
    "Game.log quantum-target and object-container codes linked to existing catalogue locations "
    "by scripts/Generate StarBridge Location Aliases.py. Codes only; display names come from the "
    "location catalogue. Supplements, never replaces, catalogue aliases."
)


def alias_key(code):
    return code.lower().removeprefix("loc_")


def read_json(path):
    with open(path, encoding="utf-8") as stream:
        return json.load(stream)


def print_supplement_diff(rows, existing):
    resolved = {alias_key(row["code"]): row for row in rows if row["canonicalCode"]}
    added = resolved.keys() - existing.keys()
    changed = {
        key for key in resolved.keys() & existing.keys()
        if resolved[key]["canonicalCode"] != existing[key]["canonicalCode"]
    }
    missing = existing.keys() - resolved.keys()
    for label, keys in (("新增", added), ("规范代码变化", changed), ("已找不到", missing)):
        print(f"{label} ({len(keys)})")
        for key in sorted(keys):
            if key in added:
                row = resolved[key]
                print(f'  {row["code"]} -> {row["canonicalCode"]}')
            elif key in changed:
                row = resolved[key]
                print(f'  {row["code"]}: {existing[key]["canonicalCode"]} -> {row["canonicalCode"]}')
            else:
                row = existing[key]
                print(f'  {row["code"]}: {row["canonicalCode"]}')


def emit_supplement(args, rows, catalog, parser):
    tiers = read_json(args.tiers)
    if not isinstance(tiers, dict):
        parser.error("--tiers must contain a JSON object mapping codes to A, B, or C")

    resolved = {alias_key(row["code"]): row for row in rows if row["canonicalCode"]}
    canonical_codes = {entry["canonicalCode"].lower() for entry in catalog["entries"]}
    occupied = {alias_key(code) for code in canonical_codes}
    occupied.update(
        alias_key(alias[field]) for alias in catalog["aliases"]
        for field in ("code", "normalizedCode") if alias.get(field)
    )
    aliases = []
    seen = set()
    for code, tier in tiers.items():
        if not isinstance(tier, str) or tier not in TIERS:
            parser.error(f"invalid tier for {code!r}: expected A, B, or C")
        key = alias_key(code)
        if key in seen:
            parser.error(f"duplicate tier assignment for {code!r}")
        seen.add(key)
        row = resolved.get(key)
        if row is None or row["canonicalCode"].lower() not in canonical_codes:
            parser.error(f"{code!r} does not resolve to a canonical location in the supplied catalog")
        if key in occupied:
            parser.error(f"{code!r} already exists in the supplied catalog")
        aliases.append({
            "code": row["code"], "canonicalCode": row["canonicalCode"], "tier": tier,
            "rule": row["rule"], "evidence": row["evidence"],
        })

    document = {
        "schemaVersion": 1, "revision": args.revision, "gameBuild": args.build,
        "crossCheckedWith": args.cross_checked_with, "about": SUPPLEMENT_ABOUT,
        "aliases": sorted(aliases, key=lambda alias: alias["code"].lower()),
    }
    with open(args.emit, "w", encoding="utf-8", newline="\n") as stream:
        json.dump(document, stream, ensure_ascii=False, indent=2)
        stream.write("\n")



def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--export', required=True)
    ap.add_argument('--catalog', required=True, help='existing StarBridge catalog (for known quantum aliases)')
    ap.add_argument('--codes', required=True, help='text file: one log code per line')
    ap.add_argument('--out', help='optional local research JSON output')
    ap.add_argument('--build', default='')
    ap.add_argument('--supplement', help='compare with an existing supplement without editing it')
    ap.add_argument('--emit', help='output path for a product supplement')
    ap.add_argument('--tiers', help='JSON mapping of approved codes to A, B, or C')
    ap.add_argument('--revision', default='', help='revision label for product output')
    ap.add_argument('--cross-checked-with', default='', help='cross-check build label for product output')
    a = ap.parse_args()
    if bool(a.emit) != bool(a.tiers):
        ap.error("--emit and --tiers must be used together")
    if not (a.out or a.supplement or a.emit):
        ap.error("specify --out, --supplement, or --emit")
    inputs = {os.path.normcase(os.path.realpath(path)) for path in (a.catalog, a.codes, a.supplement, a.tiers) if path}
    outputs = [os.path.normcase(os.path.realpath(path)) for path in (a.out, a.emit) if path]
    if inputs.intersection(outputs) or len(outputs) != len(set(outputs)):
        ap.error("output files must be distinct from one another and from the input files")

    recs, byref = load_starmap(a.export)
    en = read_ini(os.path.join(a.export, 'Data/Localization/english/global.ini'))
    zh = read_ini(os.path.join(a.export, 'Data/Localization/chinese_(simplified)/global.ini'))
    cat = read_json(a.catalog)
    known = {}
    for al in cat['aliases']:
        for k in ('code', 'normalizedCode'):
            if al.get(k):
                known[al[k].lower()] = al['canonicalCode']

    def name(code):
        r = recs.get(code.lower())
        key = (r['name'] if r else '').lstrip('@').lower()
        return zh.get(key) or '', en.get(key) or '', r

    def system_of(code):
        r = recs.get(code.lower()); seen = 0
        while r and seen < 12:
            m = re.match(r'^(Stanton|Pyro|Nyx)', r['code'], re.I)
            if r['code'].lower().endswith('star') and m:
                return m.group(1).lower()
            r = byref.get(r.get('parent')); seen += 1
        m = re.match(r'^(Stanton|Pyro|Nyx)', code, re.I)
        return m.group(1).lower() if m else None

    rec_words = {k: words(r['code']) for k, r in recs.items()}

    def word_match(token, system):
        tw = words(token)
        core = [w for w in tw if w not in STOP and not w.isdigit()]
        if not core:
            return None, 0
        tn = numbers(tw)
        best, score, tie, best_extra = None, 0, False, 99
        for k, rw in rec_words.items():
            if system and system_of(recs[k]['code']) not in (system, None):
                continue
            rn = numbers(rw)
            if tn and rn and tn != rn:
                continue
            rcore = set(w for w in rw if w not in STOP and not w.isdigit())
            ov = len(set(core) & rcore)
            if ov == 0:
                continue
            sc = ov * 10 + (10 if tn and rn and tn == rn else 0) - len(rcore - set(core))
            if sc > score: best, score, tie, best_extra = recs[k]['code'], sc, False, len(rcore - set(core))
            elif sc == score: tie = True
        if best and not tie and (score >= 20 or (score >= 10 and best_extra == 0)):
            r = recs[best.lower()]
            if best.lower().endswith('_clinic') and byref.get(r.get('parent')):
                best = byref[r['parent']]['code']  # a clinic record: report the station it belongs to
            return best, score // 10
        return None, score

    def body_of(code):
        """Walk StarMap parents up to the first planet/moon/lagrange-ish record."""
        r = recs.get(code.lower()); seen = 0
        while r and seen < 10:
            if re.match(r'^(Stanton|Pyro|Nyx)\d+[a-z]?(_L\d)?$', r['code'], re.I):
                return r['code']
            r = byref.get(r.get('parent')); seen += 1
        return None

    # LayerBackups ancestry chains
    tree = ET.parse(os.path.join(a.export, 'Data/Libs/CosmoTools/LayerRecovery/LayerBackups.xml'))
    parent_of = {}; subtree = defaultdict(set); raw_of = {}; parents_all = defaultdict(set)
    for sb in tree.iter('ShopBackup'):
        chain = [x for x in (sb.get('SuperName') or '').split(',') if x.strip()]
        chain.append(sb.get('ShopName') or '')
        toks = [GUID.sub('', x.strip()) for x in chain if x.strip()]
        for i, t in enumerate(toks):
            raw_of.setdefault(t.lower(), t)
            if i > 0:
                parent_of.setdefault(t.lower(), toks[i - 1].lower())
                parents_all[t.lower()].add(toks[i - 1].lower())
            for d in toks[i + 1:]:
                subtree[t.lower()].add(d)

    def direct(token):
        n = norm(token).lower()
        if n in recs: return recs[n]['code'], 'R1'
        if token.lower() in known: return known[token.lower()], 'R1'
        if n in known: return known[n], 'R1'
        for b in ooc_to_body(token):
            if b.lower() in recs: return recs[b.lower()]['code'], 'R2'
        return None, None

    def resolve(token, depth=0):
        t = GUID.sub('', token).lower()
        bodies = {p for p in parents_all.get(t, ()) if p.startswith('ooc_')}
        if depth == 0 and len(bodies) > 1:
            return None, 'generic', '通用代号：出现在多个天体下（' + '、'.join(sorted(raw_of.get(b, b) for b in bodies)[:5]) + '），本身不说明是哪一个'
        code, rule = direct(raw_of.get(t, token))
        if code and rule == 'R1':
            return code, 'R1', f'代号本身就是星图地点 {code}'
        if t in subtree:
            body = None
            p = parent_of.get(t)
            while p and not body:
                c2, r2 = direct(raw_of.get(p, p))
                body = c2 if c2 and p.startswith('ooc_') else None
                p = parent_of.get(p)
            hits = {}
            for d in subtree[t]:
                for cand in (d, norm(d)):
                    cl = cand.lower()
                    hit = recs[cl]['code'] if cl in recs else known.get(cl)
                    if not hit:
                        m = re.search(r'(rs_(?:ext|int)_[a-z0-9-]+(?:_[a-z0-9]+)?)$', cand, re.I)
                        if m and m.group(1).lower() in known: hit = known[m.group(1).lower()]
                        if m and not hit:
                            m2 = re.match(r'rs_(?:ext|int)_([a-z]+)-(l\d|leo)', m.group(1), re.I)
                            if m2 and f'rr_{m2.group(1)}_{m2.group(2)}'.lower() in recs:
                                hit = recs[f'rr_{m2.group(1)}_{m2.group(2)}'.lower()]['code']
                    if hit and not re.match(r'^(Stanton|Pyro|Nyx)\d*[a-z]?$', hit, re.I):
                        hits.setdefault(hit, d)
            if body:
                hits = {h: d for h, d in hits.items() if body_of(h) in (None, body) or h == body}
            if len(hits) == 1:
                h, d = next(iter(hits.items()))
                return h, 'R3', f'容器子树里的 {d} 指向 {h}' + (f'（同属 {body}）' if body else '')
            if code and rule == 'R2':
                return code, 'R2', f'对象容器 {raw_of.get(t, token)} 对应星图天体 {code}'
            if len(hits) > 1:
                return None, 'ambiguous', '子树指向多个地点：' + '、'.join(sorted(hits)[:6])
        system = None
        q = t
        while q:
            m = re.match(r'^ooc_(stanton|pyro|nyx)', q)
            if m: system = m.group(1); break
            q = parent_of.get(q)
        if system is None:
            m = re.search(r'(stanton|pyro|nyx)', t)
            system = m.group(1) if m else None
        q = parent_of.get(t)
        while q:
            cb, rb = direct(raw_of.get(q, q))
            if cb and q.startswith('ooc_'):
                cand = f'{cb}_{norm(raw_of.get(t, token))}'.lower()
                if cand in recs:
                    return recs[cand]['code'], 'R1b', f'所在天体 {cb} + 容器名 {norm(raw_of.get(t, token))} = 星图地点 {recs[cand]["code"]}'
                break
            q = parent_of.get(q)
        wm, sc = word_match(raw_of.get(t, token), system)
        if wm and not (code and rule == 'R2'):
            return wm, 'R5', f'名字词匹配 {raw_of.get(t, token)} ≈ {wm}（{sc} 个词相同，同属 {system or "?"} 星系）'
        if code:
            return code, rule, f'规则 {rule}'
        p = parent_of.get(t)
        if p and depth < 6:
            c3, r3, e3 = resolve(p, depth + 1)
            if c3:
                return c3, 'R4', f'只能定到上级 {raw_of.get(p, p)} → {c3}'
        return None, 'not-found', '导出数据里找不到这个代号' if t not in raw_of else '找到了代号，但连不到星图地点'

    with open(a.codes, encoding='utf-8-sig') as stream:
        codes = [line.strip() for line in stream if line.strip()]
    existing = {}
    if a.supplement:
        existing = {alias_key(row["code"]): row for row in read_json(a.supplement)["aliases"]}
        supplied = {alias_key(code) for code in codes}
        codes.extend(row["code"] for key, row in existing.items() if key not in supplied)
    rows = []
    for c in codes:
        base = re.sub(r'\s*\[\d+\]$', '', c)
        cands = [base]
        if base.lower().startswith('loc_'): cands.append(base[4:])
        res = None
        for cand in cands:
            if cand.lower() in raw_of or norm(cand).lower() in recs or cand.lower() in known:
                res = resolve(cand); break
        if res is None:
            res = resolve(base)
        code, rule, ev = res
        nz, ne, r = name(code) if code else ('', '', None)
        rows.append({'code': c, 'canonicalCode': code, 'rule': rule, 'nameZh': nz, 'nameEn': ne,
                     'inLayerBackups': any(x.lower() in raw_of for x in cands), 'evidence': ev,
                     'starmapPath': r['path'] if r else None})
    if a.emit:
        emit_supplement(a, rows, cat, ap)
    if a.out:
        with open(a.out, "w", encoding="utf-8", newline="\n") as stream:
            json.dump({'gameBuild': a.build, 'generator': 'Generate StarBridge Location Aliases.py',
                       'starmapRecords': len(recs), 'layerTokens': len(raw_of), 'rows': rows},
                      stream, ensure_ascii=False, indent=1)
    if a.supplement:
        print_supplement_diff(rows, existing)
    print('starmap records', len(recs), '| layer tokens', len(raw_of))
    print(Counter(r['rule'] for r in rows))

if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    main()
