#!/usr/bin/env bash
# wiki_autofix.sh — fix what wiki_maintain.sh reports, unattended.
#
# Trigger: launchd wiki-weekly Sun 03:00 (curate → autofix → maintain) +
#          manual ("fix the wiki" / "autofix the wiki").
# Stop:    ≤3 passes (maintain → parse report → fix); stops early when a pass
#          fixes nothing. ≤2 LLM concept promotions per run. One git commit.
#
# Governance (Agentic Reliability Engineering — [[concepts/authority-tiers]]):
#   Every fix is an action with a contract in .scripts/autofix_policy.yml (tier,
#   scope, max_per_run, deny_paths, headroom protection) and is gated + logged by
#   .scripts/autofix_gov.py to .inbox/decisions.jsonl (one JSON line per decision:
#   action, target, tier, mode, outcome applied|proposed|blocked|skipped, why).
#   Hands-off by design: the only human signal is `git revert` of an [autofix]
#   commit. Each run first auto-demotes actions whose revert rate is too high
#   (.inbox/tier_overrides.json); demotions expire after demotion.cooloff_days.
#   T1 actions are only *proposed* (logged, no action needed); optional
#   --approve <action> applies them once. Optional .inbox/MODE: act | suggest | off.
#   Every applying run is one "[autofix]" commit.
#
# Actions (tier in policy):
#   rerun_job                  re-run each FAILED/STALE job once via wiki_heartbeat.sh
#   add_frontmatter            insert title/description/author/tags/created/updated
#   retarget_link / unlink     broken wikilink → unique close match (case, punctuation,
#                              fuzzy ≥0.85), otherwise plain text
#   delete_duplicate_autosave  duplicate session_id → drop autosave copies
#   promote_concept            `copilot -p` writes concepts/<tag>.md (≤2/run)
#   index_orphan_concept       link orphan concept from concepts/README.md Index
#   (curation backlog is left to wiki_curate.sh, which runs just before this)
#
# Usage: wiki_autofix.sh [--dry-run] [--no-llm] [--no-commit] [--approve a1,a2]

WIKI_ROOT="${LLM_WIKI_ROOT:-$HOME/notes-md}"
DRY=0; LLM=1; COMMIT=1; APPROVE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1; COMMIT=0 ;;
    --no-llm) LLM=0 ;;
    --no-commit) COMMIT=0 ;;
    --approve) APPROVE="${2:-}"; shift ;;
    --approve=*) APPROVE="${1#--approve=}" ;;
    -h|--help) sed -n 2,32p "$0"; exit 0 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
  shift
done
cd "$WIKI_ROOT" || exit 1
S="$WIKI_ROOT/.scripts"
changed=$(mktemp); cnt=$(mktemp); trap 'rm -f "$changed" "$cnt"' EXIT
GOV="$S/autofix_gov.py"
RUN_ID=$(date +%Y%m%dT%H%M%S)-$$   # pid suffix: two runs in one second must not share an id
export AUTOFIX_DRY="$DRY" AUTOFIX_APPROVE="$APPROVE"
MODE=$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import autofix_gov as g; print(g.read_mode(sys.argv[2]))' "$S" "$WIKI_ROOT")
echo "[autofix] run $RUN_ID mode=$MODE${APPROVE:+ approve=$APPROVE}"
if [ "$MODE" = "off" ]; then echo "[autofix] .inbox/MODE=off — nothing to do"; exit 0; fi

# 0. Auto-demotion: lower the tier of actions humans keep reverting.
if [ "$DRY" -eq 1 ]; then python3 "$GOV" demote "$WIKI_ROOT" --dry-run
else python3 "$GOV" demote "$WIKI_ROOT"; fi

# 1. Loop alarms — re-run each failed/stale job once.
rerun() {
  case "$1" in
    digest)   "$S/wiki_heartbeat.sh" run digest 50 -- "$S/daily_digest.sh" ;;
    autosync) "$S/wiki_heartbeat.sh" run autosync 50 -- "$S/wiki_autocommit.sh" ;;
    curate)   "$S/wiki_heartbeat.sh" run curate 200 -- "$S/wiki_curate.sh" --limit 15 ;;
    maintain) "$S/wiki_heartbeat.sh" run maintain 200 -- "$S/wiki_maintain.sh" ;;
    autofix)  ;;  # this script — re-running itself would recurse
    *) echo "[autofix] no re-run recipe for job '$1'"; return 0 ;;
  esac
}
"$S/wiki_heartbeat.sh" check --quiet 2>/dev/null | awk '{print $2}' | sort -u | while read -r job; do
  [ -n "$job" ] || continue
  python3 "$GOV" decide "$WIKI_ROOT" "$RUN_ID" rerun_job "job:$job" || continue
  if [ "$DRY" -eq 1 ]; then echo "[autofix] would re-run job $job"
  else echo "[autofix] re-running job $job"; rerun "$job" >/dev/null 2>&1 \
    && echo "[autofix]   $job ok" || echo "[autofix]   $job still failing — see /tmp/wiki-*.log"
  fi
done

# 2-4. Report-driven fixes.
for pass in 1 2 3; do
  "$S/wiki_maintain.sh" >/dev/null || break
  # heredoc outside $(...): macOS /bin/bash 3.2 mis-parses quotes in one inside it
  python3 - "$WIKI_ROOT" "$DRY" "$LLM" "${CURATE_MODEL:-}" "$changed" "$RUN_ID" "$APPROVE" "$S" > "$cnt" <<'PY'
import os, re, sys, time, difflib, subprocess, getpass
AUTHOR = os.environ.get('WIKI_AUTHOR') or getpass.getuser()
root, dry, llm, model, changed_log = sys.argv[1], sys.argv[2] == '1', sys.argv[3] == '1', sys.argv[4], sys.argv[5]
sys.path.insert(0, sys.argv[8]); import autofix_gov
gov = autofix_gov.Gov(root, sys.argv[6], dry=dry, approve=sys.argv[7].split(','))
report = open(os.path.join(root, '.inbox/report.md'), encoding='utf-8').read()
def section(n):
    m = re.search(rf'^## {n}\..*?\n(.*?)(?=^## |\Z)', report, re.S | re.M)
    return m.group(1) if m else ''
fixed = 0
def log(msg): print(f'[autofix] {"(dry) " if dry else ""}{msg}', file=sys.stderr)
def mark(rel): open(changed_log, 'a').write(rel + '\n')
def read(rel): return open(os.path.join(root, rel), encoding='utf-8', errors='replace').read()
def write(rel, text):
    if not dry:
        open(os.path.join(root, rel), 'w', encoding='utf-8').write(text); mark(rel)
def stamp(t): return time.strftime('%Y-%m-%dT%H:%M', time.localtime(t))
def fm(text):
    m = re.match(r'^---\n(.*?)\n---\n', text, re.S); return m.group(1) if m else ''

# name index for link repair
paths = []
for d, ds, fs in os.walk(root):
    ds[:] = [x for x in ds if x not in ('.git', '.audit', 'node_modules', '.inbox')]
    for f in fs:
        rel = os.path.relpath(os.path.join(d, f), root)
        paths.append(rel[:-3] if f.endswith('.md') else rel)
norm = lambda s: re.sub(r'[^a-z0-9]', '', s.lower())
by_lower, by_norm, by_base = {}, {}, {}
for p in paths:
    by_lower.setdefault(p.lower(), set()).add(p)
    b = os.path.basename(p)
    by_lower.setdefault(b.lower(), set()).add(p)
    by_norm.setdefault(norm(b), set()).add(p)
    by_base.setdefault(b, set()).add(p)
def resolve(t):
    t = t[:-3] if t.endswith('.md') else t
    for key, idx in ((t.lower(), by_lower), (os.path.basename(t).lower(), by_lower), (norm(os.path.basename(t)), by_norm)):
        hit = idx.get(key, set())
        if len(hit) == 1: return next(iter(hit))
    close = difflib.get_close_matches(os.path.basename(t), list(by_base), n=2, cutoff=0.85)
    if len(close) == 1 or (len(close) == 2 and difflib.SequenceMatcher(None, os.path.basename(t), close[0]).ratio()
                           - difflib.SequenceMatcher(None, os.path.basename(t), close[1]).ratio() > 0.05):
        hit = by_base[close[0]]
        if len(hit) == 1: return next(iter(hit))
    return None

TYPE = {'sessions': 'session', 'concepts': 'concept', 'projects': 'project'}
lint = section(2)

# missing frontmatter
for rel in re.findall(r'^- `([^`]+)` — missing frontmatter', lint, re.M):
    text = read(rel); t = os.path.getmtime(os.path.join(root, rel))
    h1 = re.search(r'^# (.+)$', text, re.M)
    title = (h1.group(1).strip() if h1 else os.path.basename(rel)[:-3].replace('-', ' ')).replace('"', "'")
    typ = TYPE.get(rel.split('/')[0], 'note')
    head = (f'---\ntitle: "{title}"\ndescription: "{title}"\nauthor: {AUTHOR}\ntags:\n  - {typ}\n'
            f'created: "{stamp(t)}"\nupdated: "{stamp(time.time())}"\n---\n\n')
    if not gov.decide('add_frontmatter', rel, '', text, head + text): continue
    write(rel, head + text); fixed += 1; log(f'frontmatter → {rel}')

# broken links
for rel, tgt in re.findall(r'^- `([^`]+)` — broken link `\[\[(.+?)\]\]`$', lint, re.M):
    text = read(rel); new = resolve(tgt)
    pat = re.compile(r'\[\[' + re.escape(tgt) + r'(\.md)?((?:#[^\]|]*)?)((?:\\?\|[^\]]*)?)\]\]')
    if new:
        text2 = pat.sub(lambda m: f'[[{new}{m.group(2)}{m.group(3)}]]', text); what = f'retarget [[{tgt}]] → [[{new}]]'
        action = 'retarget_link'
    else:
        def plain(m):
            alias = m.group(3).lstrip('\\').lstrip('|')
            return alias or os.path.basename(tgt)
        text2 = pat.sub(plain, text); what = f'unlink [[{tgt}]]'; action = 'unlink'
    if text2 != text and gov.decide(action, rel, what, text, text2):
        write(rel, text2); fixed += 1; log(f'{what} in {rel}')

# duplicate session_id — drop autosave copies
for files in re.findall(r'^- duplicate session_id `[^`]+` in (.+)$', lint, re.M):
    fl = re.findall(r'`([^`]+)`', files)
    auto = [f for f in fl if 'Curate or delete as needed' in read(f)]
    keep = [f for f in fl if f not in auto]
    if not keep and auto:
        auto.sort(key=lambda f: os.path.getmtime(os.path.join(root, f))); keep = [auto.pop()]
    for f in auto:
        if not gov.decide('delete_duplicate_autosave', f, f'kept {keep[0]}'): continue
        if not dry: os.remove(os.path.join(root, f)); mark(f)
        fixed += 1; log(f'delete duplicate autosave {f} (kept {keep[0]})')

# concept index helper
def index_add(slug):
    rel = 'concepts/README.md'; text = read(rel)
    if f'[[concepts/{slug}]]' in text: return False
    desc = re.search(r'^description:\s*"?(.*?)"?\s*$', fm(read(f'concepts/{slug}.md')), re.M)
    line = f'- [[concepts/{slug}]] — {desc.group(1) if desc else slug}\n'
    m = re.search(r'^## Index\s*\n(?:.*\n)*?(?=^## |\Z)', text, re.M)
    if m: text = text[:m.end()].rstrip('\n') + '\n' + line + '\n' + text[m.end():]
    else: text = text.rstrip('\n') + '\n\n## Index\n\n' + line
    write(rel, text); return True

# orphan concepts
for slug in re.findall(r'^- `concepts/([^`]+)\.md` — no inbound links', section(4), re.M):
    if f'[[concepts/{slug}]]' in read('concepts/README.md'): continue
    if not gov.decide('index_orphan_concept', 'concepts/README.md', slug): continue
    if index_add(slug): fixed += 1; log(f'index orphan concepts/{slug}')

# concept candidates (LLM, ≤2 per run)
PROMPT = """You are promoting a recurring topic in a personal engineering wiki into a reusable
concept note. Topic tag: "{tag}". Below are the session notes that carry this tag.
Distil the durable, reusable knowledge (patterns, commands, rules, pitfalls) — not a
chronology. Be specific (paths, commands, names). Never include secrets, tokens or
personal/sensitive data. Under 450 words. Output EXACTLY this shape and nothing else:

TITLE: <human title>
DESCRIPTION: <one line, ≤120 chars>
## What it is
<one paragraph>
## When to apply
- <bullets>
## How
<pattern, checklist or commands>
## Anti-patterns
- <bullets>

=== SESSIONS ===
"""
def tagged(tag):
    out = []
    for f in os.listdir(os.path.join(root, 'sessions')):
        if not f.endswith('.md'): continue
        head = fm(read('sessions/' + f))
        mt = re.search(r'^tags:\s*\[(.*?)\]', head, re.M)
        if mt: ts = [x.strip().strip('"\'') for x in mt.group(1).split(',')]
        else:
            mb = re.search(r'^tags:\s*\n((?:\s*-.*\n?)+)', head, re.M)
            ts = re.findall(r'-\s*["\']?([^"\'\n]+?)["\']?\s*$', mb.group(1), re.M) if mb else []
        if tag in ts: out.append('sessions/' + f[:-3])
    return sorted(out, reverse=True)
made = 0
for tag in re.findall(r'^- `([^`]+)` — \d+ sessions, no `concepts/', section(3), re.M):
    if made >= 2: break
    if not re.fullmatch(r'[a-z0-9][a-z0-9-]*', tag) or os.path.exists(os.path.join(root, f'concepts/{tag}.md')): continue
    src = tagged(tag)
    if not llm: log(f'would promote concept {tag} from {len(src)} sessions (--no-llm)'); continue
    if not gov.decide('promote_concept', f'concepts/{tag}.md', f'{len(src)} sessions'): continue
    if dry:
        log(f'would promote concept {tag} from {len(src)} sessions'); continue
    body = ''.join(f'\n--- {s} ---\n' + re.sub(r'^---\n.*?\n---\n', '', read(s + '.md'), flags=re.S)[:3000] for s in src[:6])
    cmd = ['copilot', '-p', PROMPT.format(tag=tag) + body, '-s', '--no-custom-instructions']
    if model: cmd += ['--model', model]
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=300, cwd='/tmp', stdin=subprocess.DEVNULL,
                             env=dict(os.environ, LLM_WIKI_HOOKS_OFF='1')).stdout
    except Exception as e:
        log(f'concept {tag} FAILED: {e}'); continue
    mt, md, i = re.search(r'^TITLE:\s*(.+)$', out, re.M), re.search(r'^DESCRIPTION:\s*(.+)$', out, re.M), out.find('## What it is')
    if not (mt and md and i >= 0 and '## How' in out):
        log(f'concept {tag} FAILED (unparseable)'); continue
    now = stamp(time.time()); q = lambda s: s.strip().replace('"', "'")
    note = (f'---\ntitle: "{q(mt.group(1))}"\ndescription: "{q(md.group(1))}"\nauthor: {AUTHOR}\n'
            f'tags:\n  - concept\n  - {tag}\ncreated: "{now}"\nupdated: "{now}"\nrelated: []\nstatus: active\nagent: wiki_autofix\n---\n\n'
            + out[i:].strip() + '\n\n## Evidence\n\n' + ''.join(f'- [[{s}]]\n' for s in src)
            + '\n## Related\n\n- [[concepts/README]]\n')
    write(f'concepts/{tag}.md', note); index_add(tag); made += 1; fixed += 1
    log(f'promoted concept {tag} from {len(src)} sessions')
print(fixed)
PY
  n=$(cat "$cnt")
  echo "[autofix] pass $pass: ${n:-0} fix(es)"
  [ "${n:-0}" -gt 0 ] && [ "$DRY" -eq 0 ] || break
done

"$S/wiki_maintain.sh"

if [ "$COMMIT" -eq 1 ] && [ -s "$changed" ]; then
  files=(); while read -r f; do files+=("$f"); done < <(sort -u "$changed")
  # .inbox/decisions.jsonl stays OUT of this commit so `git revert` is always clean;
  # wiki_autocommit.sh syncs it nightly.
  git add -A -- "${files[@]}"
  # pathspec commit: only autofix's files, never whatever else the human has staged
  if git commit -q -m "[autofix] ${#files[@]} file(s) — wiki_autofix.sh run $RUN_ID" -- "${files[@]}"; then
    sha=$(git rev-parse --short HEAD)
    python3 "$GOV" commit "$WIKI_ROOT" "$RUN_ID" "$sha"   # links decisions → commit for revert tracking
    echo "[autofix] committed $sha (revert to undo; decisions in .inbox/decisions.jsonl)"
  fi
fi
exit 0
