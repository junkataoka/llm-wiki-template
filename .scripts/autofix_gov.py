#!/usr/bin/env python3
"""autofix_gov.py — governance for wiki_autofix.sh (action contracts, tiers, decision log).

Library (imported by the autofix heredoc) and CLI:
  autofix_gov.py decide <root> <run_id> <action> <target> [detail]   exit 0 = apply, 1 = don't
  autofix_gov.py commit <root> <run_id> <sha>                        record the run's [autofix] commit
  autofix_gov.py demote <root> [--dry-run]                           auto-demote by revert rate
  autofix_gov.py telemetry <root>                                    print report §8 (markdown)

Files: .scripts/autofix_policy.yml (contracts) · .inbox/MODE (act|suggest|off)
       .inbox/decisions.jsonl (append-only Why Trace) · .inbox/tier_overrides.json (auto-demotions)
"""
import json, os, re, subprocess, sys, time, collections

TIERS = ['T0', 'T1', 'T2', 'T3']


def _git(root, *args):
    try:
        return subprocess.run(['git', '-C', root, *args], capture_output=True, text=True, timeout=60).stdout
    except Exception:
        return ''


def _jsonl(path):
    out = []
    try:
        for line in open(path, encoding='utf-8'):
            line = line.strip()
            if line:
                try: out.append(json.loads(line))
                except ValueError: pass
    except OSError:
        pass
    return out


def load_policy(root):
    import yaml
    return yaml.safe_load(open(os.path.join(root, '.scripts/autofix_policy.yml'), encoding='utf-8'))


def read_mode(root):
    env = os.environ.get('AUTOFIX_MODE')
    if env: return env.strip()
    try: m = open(os.path.join(root, '.inbox/MODE')).read().strip().lower()
    except OSError: return 'act'
    return m if m in ('act', 'suggest', 'off') else 'suggest'   # unknown value → safe side


def read_overrides(root):
    try: return json.load(open(os.path.join(root, '.inbox/tier_overrides.json')))
    except Exception: return {}


HEADROOM = re.compile(r'<!-- headroom:[^>]*-->.*?<!-- /headroom:[^>]*-->', re.S)


class Gov:
    def __init__(self, root, run_id, dry=False, approve=()):
        self.root, self.run_id, self.dry = root, run_id, dry
        self.pol = load_policy(root)
        self.mode = read_mode(root)
        self.over = read_overrides(root)
        self.approve = set(a for a in approve if a)
        self.log_path = os.path.join(root, '.inbox/decisions.jsonl')
        prior = [d for d in _jsonl(self.log_path) if d.get('run_id') == run_id]
        self.seen = {(d.get('action'), d.get('target'), d.get('detail')) for d in prior}
        self.count = collections.Counter(d['action'] for d in prior if d.get('outcome') == 'applied')

    def contract(self, action):
        return (self.pol.get('actions') or {}).get(action, {})

    def tier(self, action):
        t = self.contract(action).get('tier', 'T1')
        o = self.over.get(action, {}).get('tier')
        if o in TIERS and TIERS.index(o) < TIERS.index(t): t = o      # overrides only ever lower
        if action in self.approve and t == 'T1': t = 'T2'             # one-run human approval
        return t

    def _denied(self, target):
        return next((d for d in self.pol.get('deny_paths', []) if target == d.rstrip('/') or target.startswith(d)), None)

    def decide(self, action, target, detail='', old=None, new=None, confidence=None):
        """Gate one action. Returns True when the caller should apply it.
        confidence: model self-report 0–1, checked against the contract's min_confidence."""
        c, t = self.contract(action), self.tier(action)
        floor = c.get('min_confidence')
        scope = c.get('scope', [''])
        if self.mode == 'off': outcome, why = 'skipped', 'MODE=off'
        elif not c: outcome, why = 'blocked', 'no contract in autofix_policy.yml'
        elif (d := self._denied(target)): outcome, why = 'blocked', f'deny_paths {d}'
        elif scope and not any(target.startswith(s) for s in scope): outcome, why = 'blocked', f'out of scope {scope}'
        elif (self.pol.get('protect_headroom_markers') and old is not None and new is not None
              and HEADROOM.findall(old) != HEADROOM.findall(new)): outcome, why = 'blocked', 'touches headroom block'
        elif t == 'T0': outcome, why = 'skipped', 'tier T0'
        elif self.count[action] >= c.get('max_per_run', 10): outcome, why = 'blocked', f'max_per_run {c.get("max_per_run")}'
        elif floor is not None and (confidence is None or confidence < floor):
            outcome, why = 'proposed', f'confidence {confidence} < {floor}'
        elif self.mode == 'suggest': outcome, why = 'proposed', 'MODE=suggest'
        elif t == 'T1': outcome, why = 'proposed', 'tier T1 — needs --approve ' + action
        else: outcome, why = 'applied', f'tier {t}'
        if self.dry and outcome == 'applied': outcome = 'would-apply'
        if outcome in ('applied', 'would-apply'): self.count[action] += 1
        key = (action, target, detail)
        if not self.dry and key not in self.seen:
            self.seen.add(key)
            os.makedirs(os.path.dirname(self.log_path), exist_ok=True)
            rec = dict(ts=time.strftime('%Y-%m-%dT%H:%M:%S'), run_id=self.run_id, action=action, target=target,
                       detail=detail, tier=t, mode=self.mode, outcome=outcome, why=why)
            if confidence is not None: rec['confidence'] = confidence
            open(self.log_path, 'a', encoding='utf-8').write(json.dumps(rec, ensure_ascii=False) + '\n')
        if outcome not in ('applied', 'would-apply'):
            print(f'[autofix] {outcome}: {action} {target} {detail} ({why})', file=sys.stderr)
        return outcome in ('applied', 'would-apply')


# ---------- trust telemetry (report §8) and auto-demotion ----------

def _reverted_shas(root, days):
    out = _git(root, 'log', f'--since={days} days ago', '--format=%B%x00')
    return set(re.findall(r'This reverts commit ([0-9a-f]{7,40})', out))


def stats(root, days):
    """Per action: applied count and reverted count, over `days`."""
    log = _jsonl(os.path.join(root, '.inbox/decisions.jsonl'))
    cutoff = time.strftime('%Y-%m-%dT%H:%M:%S', time.localtime(time.time() - days * 86400))
    reverted = _reverted_shas(root, days + 30)
    rev_runs = {d['run_id'] for d in log if d.get('type') == 'commit'
                and any(d['sha'].startswith(x) or x.startswith(d['sha']) for x in reverted)}
    st = collections.defaultdict(lambda: [0, 0])
    for d in log:
        if d.get('outcome') != 'applied' or d.get('ts', '') < cutoff: continue
        a = st[d['action']]; a[0] += 1
        gone = d['action'] == 'promote_concept' and not os.path.exists(os.path.join(root, d['target']))
        if d['run_id'] in rev_runs or gone: a[1] += 1
    return st, log


def demote(root, dry=False):
    pol = load_policy(root); dm = pol.get('demotion', {})
    st, _ = stats(root, dm.get('window_days', 90))
    over = read_overrides(root); changed = []
    cool = time.strftime('%Y-%m-%d', time.localtime(time.time() - dm.get('cooloff_days', 30) * 86400))
    for action in [a for a, o in over.items() if o.get('since', '') < cool]:
        changed.append(f'{action}: restored to policy tier after cool-off'); del over[action]
    for action, (n, r) in st.items():
        if action in over and over[action].get('since', '') >= cool and over[action].get('n') == n:
            continue                                          # already demoted for this evidence
        base = over.get(action, {}).get('tier') or (pol['actions'].get(action) or {}).get('tier', 'T1')
        if n >= dm.get('min_samples', 3) and r / n > dm.get('max_revert_rate', 0.2) and base != 'T0':
            new = TIERS[TIERS.index(base) - 1]
            over[action] = dict(tier=new, since=time.strftime('%Y-%m-%d'), reason=f'{r}/{n} reverted', n=n)
            changed.append(f'{action}: {base} → {new} ({r}/{n} reverted)')
    if changed and not dry:
        json.dump(over, open(os.path.join(root, '.inbox/tier_overrides.json'), 'w'), indent=1, sort_keys=True)
    for c in changed: print(f'[autofix] {"(dry) " if dry else ""}TIER {c}')
    return changed


def telemetry(root):
    pol = load_policy(root); days = pol.get('demotion', {}).get('window_days', 90)
    st, log = stats(root, days); over = read_overrides(root); mode = read_mode(root)
    L = ['## 8. Autofix trust\n']
    L.append(f'- mode `{mode}` (`.inbox/MODE`: act | suggest | off)' + (' — **autofix paused**' if mode != 'act' else ''))
    subj = _git(root, 'log', f'--since={days} days ago', '--format=%s')
    n_c = sum(1 for s in subj.splitlines() if s.startswith('[autofix]'))
    n_r = sum(1 for s in subj.splitlines() if s.startswith('Revert "[autofix]'))
    L.append(f'- last {days}d: {n_c} `[autofix]` commit(s), {n_r} reverted' + (f' ({n_r/n_c:.0%})' if n_c else ''))
    if st:
        L.append('- revert rate by action: ' + ', '.join(
            f'`{a}` {r}/{n}' for a, (n, r) in sorted(st.items())))
    for a, o in sorted(over.items()):
        L.append(f'- DEMOTED `{a}` → {o.get("tier")} since {o.get("since")} ({o.get("reason")}); '
                 f'restores automatically after cool-off')
    # auto-written concepts: survive? edited by a human afterwards?
    auto = []
    cdir = os.path.join(root, 'concepts')
    for f in sorted(os.listdir(cdir)) if os.path.isdir(cdir) else []:
        if f.endswith('.md') and re.search(r'^agent:\s*wiki_autofix', open(os.path.join(cdir, f), encoding='utf-8',
                                                                           errors='replace').read(2000), re.M):
            subs = _git(root, 'log', '--format=%s', '--', f'concepts/{f}').splitlines()
            auto.append(sum(1 for s in subs if not s.startswith('[autofix]')) > 0)
    if auto:
        L.append(f'- auto-written concepts: {len(auto)}, edited since by human/sync: {sum(auto)}')
    conf = [d['confidence'] for d in log if 'confidence' in d and d.get('ts', '') >= time.strftime(
        '%Y-%m-%dT', time.localtime(time.time() - days * 86400))]
    if conf:
        low = sum(1 for d in log if str(d.get('why', '')).startswith('confidence'))
        L.append(f'- curation confidence: {len(conf)} scored, mean {sum(conf)/len(conf):.2f}, '
                 f'{low} held back as low-confidence')
    runs = [d for d in log if d.get('run_id') and d.get('outcome') and not d['run_id'].startswith('curate-')]
    if runs:
        last = max(d['run_id'] for d in runs); cur = [d for d in runs if d['run_id'] == last]
        cnt = collections.Counter(d['outcome'] for d in cur)
        L.append(f'- last run `{last}`: ' + ', '.join(f'{n} {k}' for k, n in sorted(cnt.items())))
        for d in cur:
            if d['outcome'] == 'applied' and d.get('tier') == 'T2':
                L.append(f'  - applied `{d["action"]}` {d["target"]} {d.get("detail", "")}'.rstrip())
        props = [d for d in cur if d['outcome'] == 'proposed']
        if props:
            L.append(f'- held back {len(props)} (proposed only — no action needed; '
                     f'optional `.scripts/wiki_autofix.sh --approve <action>`):')
            L += [f'  - `{d["action"]}` {d["target"]} {d.get("detail", "")}'.rstrip() for d in props[:10]]
        for d in cur:
            if d['outcome'] == 'blocked':
                L.append(f'  - blocked `{d["action"]}` {d["target"]} — {d.get("why")}')
    else:
        L.append('- no decisions logged yet (`.inbox/decisions.jsonl`)')
    return '\n'.join(L)


def main(argv):
    if len(argv) < 3: print(__doc__); return 2
    cmd, root = argv[1], argv[2]
    if cmd == 'decide':
        run_id, action, target = argv[3], argv[4], argv[5]
        detail = argv[6] if len(argv) > 6 else ''
        g = Gov(root, run_id, dry=os.environ.get('AUTOFIX_DRY') == '1',
                approve=os.environ.get('AUTOFIX_APPROVE', '').split(','))
        return 0 if g.decide(action, target, detail) else 1
    if cmd == 'commit':
        rec = dict(ts=time.strftime('%Y-%m-%dT%H:%M:%S'), type='commit', run_id=argv[3], sha=argv[4])
        open(os.path.join(root, '.inbox/decisions.jsonl'), 'a').write(json.dumps(rec) + '\n'); return 0
    if cmd == 'demote':
        demote(root, dry='--dry-run' in argv); return 0
    if cmd == 'telemetry':
        print(telemetry(root)); return 0
    print(__doc__); return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
