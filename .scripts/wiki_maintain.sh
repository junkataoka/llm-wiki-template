#!/usr/bin/env bash
# wiki_maintain.sh — the ONE maintenance loop (v2).
#
# Instead of appending findings that each need grading + closing, this script OVERWRITES
# .inbox/report.md with the vault's CURRENT state. Fix the thing, and it is
# gone on the next run — nothing to close, no verdict log.
#
# Trigger: launchd wiki-weekly Sun 03:00 (via wiki_heartbeat.sh) + manual
#          ("wiki maintain" / "wiki health" / "what needs attention?").
# Stop:    single pass, single file write, exit 0. Never edits notes.
#
# Sections:
#   1. Loop alarms      — wiki_heartbeat.sh check (failing / stale scheduled jobs)
#   2. Lint             — missing frontmatter, duplicate session_id, broken wikilinks
#   3. Concept candidates — tags in ≥3 sessions with no concepts/<tag>.md
#   4. Orphan concepts  — concepts/*.md with no inbound [[concepts/x]] link
#   5. Curation backlog — autosaved sessions still un-curated after 14 days
#                         (status: archived excluded; wiki_curate.sh drains it)
#   6. Agent reach      — hooks, MCP servers, plugins, tool approvals; diff vs
#                         last run (.audit/reach.json) — environment engineering
#   7. Raw intake       — new files per raw folder, last 7d vs prior 4-week avg
#   8. Autofix trust    — MODE, [autofix] revert rate, demotions, held-back
#                         proposals (informational) (autofix_gov.py telemetry; .inbox/decisions.jsonl)
#
# Usage: wiki_maintain.sh [--print]   (--print: also cat the report)

set -u
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
WIKI_ROOT="${LLM_WIKI_ROOT:-$HOME/notes-md}"
REPORT="$WIKI_ROOT/.inbox/report.md"
PRINT=0; [ "${1:-}" = "--print" ] && PRINT=1
cd "$WIKI_ROOT" || exit 1
mkdir -p .inbox .audit

now_iso=$(date +%Y-%m-%dT%H:%M)
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT

# 1. Loop alarms
alarms=$(.scripts/wiki_heartbeat.sh check --quiet 2>/dev/null || true)

# 2-5 in one python pass (frontmatter + link parsing is cleaner there)
python3 - "$WIKI_ROOT" > "$tmp" <<'PY'
import os, re, sys, time, collections
root = sys.argv[1]
SCAN = ('sessions','concepts','projects','worknotes','journal','agents','papers','meetings')
META = {'session','sessions','auto','daily-digest','digest','copilot-cli','claude-code',
        'codex','agent','autosave','daily','note','notes','wip','draft','misc','todo','meta'}
PLACEHOLDER = re.compile(r'(\.\.\.|<|>|YYYY|^foo|/foo|^x$|^https?:|:|/$)')

# name index — directory listing only, no file reads
index = set()
for d, ds, fs in os.walk(root):
    ds[:] = [x for x in ds if x not in ('.git','.audit','node_modules')]
    for f in fs:
        rel = os.path.relpath(os.path.join(d, f), root)
        if f.endswith('.md'):
            r = rel[:-3]; index.update((r, os.path.basename(r)))
            if f == 'README.md': index.add(os.path.dirname(r))
        else:
            index.update((rel, f))

files = [os.path.join(root, 'AGENTS.md')]
for top in SCAN:
    for d, ds, fs in os.walk(os.path.join(root, top)):
        files += [os.path.join(d, f) for f in fs if f.endswith('.md')]

tags = collections.Counter(); inbound = collections.Counter()
sids = collections.defaultdict(list); lint = []; uncurated = []
cutoff = time.time() - 14*86400
for p in files:
    try: text = open(p, encoding='utf-8', errors='replace').read()
    except OSError: continue
    rel = os.path.relpath(p, root); top = rel.split('/')[0]
    m = re.match(r'^---\n(.*?)\n---\n', text, re.S); head = m.group(1) if m else ''
    if top in ('sessions','concepts','projects') and not rel.endswith('README.md') and not head:
        lint.append(f'- `{rel}` — missing frontmatter')
    if top == 'sessions':
        mt = re.search(r'^tags:\s*\[(.*?)\]', head, re.M)
        if mt: ts = [x.strip().strip('"\'') for x in mt.group(1).split(',')]
        else:
            mb = re.search(r'^tags:\s*\n((?:\s*-.*\n?)+)', head, re.M)
            ts = re.findall(r'-\s*["\']?([^"\'\n]+?)["\']?\s*$', mb.group(1), re.M) if mb else []
        tags.update(set(ts))
        if ('Curate or delete as needed' in text and os.path.getmtime(p) < cutoff
                and not re.search(r'^status:\s*archived', head, re.M)):
            uncurated.append(rel)
        ms = re.search(r'^session_id:\s*"?([^"\n]+)"?', head, re.M)
        # Continuation notes (`continues:`) legitimately share their parent's session_id.
        if ms and ms.group(1).strip() and not re.search(r'^continues:', head, re.M):
            sids[ms.group(1).strip()].append(rel)
    me = rel[:-3]
    for c in re.findall(r'\[\[concepts/([^\]|#]+)', text):
        if 'concepts/' + c != me: inbound[c] += 1
    if top in ('meetings','papers'): continue   # raw sources: don't lint their links
    body = re.sub(r'```.*?```', '', text, flags=re.S)
    body = re.sub(r'`[^`\n]*`', '', body)
    for tgt in re.findall(r'\[\[([^\]]+)\]\]', body):
        t0 = tgt.split('|')[0].split('#')[0].strip().rstrip('\\')  # table-escaped [[x\|alias]]
        if not t0 or PLACEHOLDER.search(t0): continue
        t1 = t0[:-3] if t0.endswith('.md') else t0
        if t1 in index or t0 in index or os.path.basename(t1) in index: continue
        lint.append(f'- `{rel}` — broken link `[[{t0}]]`')
for sid, fl in sids.items():
    if len(fl) > 1: lint.append(f'- duplicate session_id `{sid[:8]}…` in ' + ', '.join(f'`{x}`' for x in fl))

concepts = {f[:-3] for f in os.listdir(os.path.join(root,'concepts')) if f.endswith('.md')} - {'README'}
projects = {f[:-3].lower() for f in os.listdir(os.path.join(root,'projects')) if f.endswith('.md')}
cands = [(n,t) for t,n in tags.most_common()
         if n >= 3 and t and t not in META and t not in concepts and t.lower() not in projects]
orphans = sorted(c for c in concepts if inbound[c] == 0)

print('## 2. Lint\n')
print('\n'.join(lint[:30]) or '- clean')
if len(lint) > 30: print(f'- … and {len(lint)-30} more')
print('\n## 3. Concept candidates\n')
print('\n'.join(f'- `{t}` — {n} sessions, no `concepts/{t}.md` → `.scripts/create_concept.sh {t}`' for n,t in cands[:10]) or '- none')
print('\n## 4. Orphan concepts\n')
print('\n'.join(f'- `concepts/{c}.md` — no inbound links; link from `concepts/README.md` or delete' for c in orphans) or '- none')
print('\n## 5. Curation backlog\n')
if uncurated:
    print(f'- {len(uncurated)} autosaved session(s) older than 14 days still un-curated. Curate (fill Decisions/Learnings, drop the marker) or delete. Oldest:')
    print('\n'.join(f'  - [[{f[:-3]}]]' for f in sorted(uncurated)[:5]))
else:
    print('- none')

# 6. Agent reach — what agents can touch, and what changed since last run.
import json, glob
home = os.path.expanduser('~/.copilot')
def jload(p):
    try: return json.load(open(p))
    except Exception: return {}
reach = {}
for f in sorted(glob.glob(os.path.join(home, 'hooks', '*.json'))):
    for ev, hs in (jload(f).get('hooks') or {}).items():
        for h in hs:
            reach[f'hook {ev}: ' + os.path.basename(str(h.get('bash', '?')).split()[0])] = os.path.basename(f)
st = jload(os.path.join(home, 'settings.json'))
for ev, hs in (st.get('hooks') or {}).items():
    for h in hs if isinstance(hs, list) else []:
        reach[f'hook {ev}: ' + os.path.basename(str(h.get('bash', h.get('command', '?'))).split()[0])] = 'settings.json'
for n, v in (jload(os.path.join(home, 'mcp-config.json')).get('mcpServers') or {}).items():
    reach[f'mcp {n}'] = v.get('type', 'stdio')
for n, on in (st.get('enabledPlugins') or {}).items():
    if on: reach[f'plugin {n}'] = 'enabled'
appr = collections.Counter()
for loc, v in (jload(os.path.join(home, 'permissions-config.json')).get('locations') or {}).items():
    appr[loc.replace(os.path.expanduser('~'), '~')] = len(v.get('tool_approvals', []) if isinstance(v, dict) else [])
for loc, n in appr.items(): reach[f'approvals {loc}'] = str(n)
snap = os.path.join(root, '.audit', 'reach.json')
prev = jload(snap) if os.path.exists(snap) else None
json.dump(reach, open(snap, 'w'), indent=1, sort_keys=True)
kinds = collections.Counter(k.split()[0] for k in reach if not k.startswith('approvals '))
print('\n## 6. Agent reach\n')
print('- ' + ', '.join(f'{n} {k}(s)' for k, n in sorted(kinds.items())) +
      f' — {sum(appr.values())} saved tool approvals across {len(appr)} folder(s)')
if prev is None:
    print('- baseline snapshot written (`.audit/reach.json`); changes show from next run')
else:
    added = sorted(k for k in reach if k not in prev)
    removed = sorted(k for k in prev if k not in reach)
    changed = sorted(k for k in reach if k in prev and prev[k] != reach[k])
    for k in added: print(f'- ADDED `{k}` ({reach[k]})')
    for k in removed: print(f'- REMOVED `{k}`')
    for k in changed: print(f'- CHANGED `{k}`: {prev[k]} → {reach[k]}')
    if not (added or removed or changed): print('- none — no change since last run')

# 7. Raw intake — the domain depth no generic model has.
print('\n## 7. Raw intake\n')
RAW = ('meetings', 'worknotes', 'papers', 'journal', 'daily', 'data')
now_t = time.time(); rows = []
for r in RAW:
    d = os.path.join(root, r)
    if not os.path.isdir(d): continue
    wk = prior = 0
    for dd, ds, fs in os.walk(d):
        ds[:] = [x for x in ds if not x.startswith('.')]
        for f in fs:
            if f.startswith('.'): continue
            try: st_ = os.stat(os.path.join(dd, f))
            except OSError: continue
            age = (now_t - getattr(st_, 'st_birthtime', st_.st_mtime)) / 86400
            if age <= 7: wk += 1
            elif age <= 35: prior += 1
    rows.append((r, wk, prior / 4))
print('\n'.join(f'- `{r}/`: {wk} new this week (prior 4-wk avg {avg:.1f}/wk)' for r, wk, avg in rows) or '- none')
if rows and sum(w for _, w, _ in rows) == 0:
    print('- no raw intake this week — capture meetings/worknotes (`fetch_meetings_workiq.sh`)')
PY
{ echo; python3 .scripts/autofix_gov.py telemetry "$WIKI_ROOT" 2>/dev/null || echo "## 8. Autofix trust

- telemetry unavailable (autofix_gov.py failed)"; } >> "$tmp"

n_alarm=$(printf '%s' "$alarms" | grep -c . || true)
sect() { awk -v h="$1" '$0 ~ "^## "h"\\." {f=1;next} /^## /{f=0} f && /^- /' "$tmp" | grep -vcE '^- (clean|none)' || true; }
n_lint=$(sect 2); n_cand=$(sect 3); n_orph=$(sect 4)
n_cur=$(awk '/^## 5\./{f=1;next} f && /^- [0-9]+ autosaved/{print $2}' "$tmp"); n_cur=${n_cur:-0}
n_reach=$(awk '/^## 6\./{f=1;next} /^## /{f=0} f && /^- (ADDED|REMOVED|CHANGED)/' "$tmp" | grep -c . || true)
n_dem=$(awk '/^## 8\./{f=1;next} /^## /{f=0} f && /^- DEMOTED/' "$tmp" | grep -c . || true)
paused=$(awk '/^## 8\./{f=1;next} f && /autofix paused/{print "y"; exit}' "$tmp")
summary=""
[ "$n_alarm" -gt 0 ] && summary="$summary, $n_alarm loop alarm(s)"
[ "$n_lint" -gt 0 ] && summary="$summary, $n_lint lint hit(s)"
[ "$n_cand" -gt 0 ] && summary="$summary, $n_cand concept candidate(s)"
[ "$n_orph" -gt 0 ] && summary="$summary, $n_orph orphan concept(s)"
[ "$n_cur" -gt 0 ] && summary="$summary, $n_cur uncurated autosave(s)"
[ "$n_reach" -gt 0 ] && summary="$summary, $n_reach agent-reach change(s)"
[ "$n_dem" -gt 0 ] && summary="$summary, $n_dem autofix action(s) demoted"
[ -n "$paused" ] && summary="$summary, autofix paused (.inbox/MODE)"
summary="${summary#, }"

{
cat <<EOF
---
title: "Wiki report"
description: "Current-state maintenance report. Overwritten by wiki_maintain.sh — fix items at the source; they disappear on the next run."
author: ${WIKI_AUTHOR:-$(id -un)}
tags:
  - meta
  - report
created: "$now_iso"
updated: "$now_iso"
---

> Generated $now_iso by \`.scripts/wiki_maintain.sh\`. Do not edit — fix the source and re-run.

Summary: ${summary:-all clear}

## 1. Loop alarms

EOF
if [ -n "$alarms" ]; then printf '%s\n' "$alarms" | sed 's/^/- /'; else echo "- none — all scheduled jobs healthy"; fi
echo
cat "$tmp"
} > "$REPORT"

echo "[maintain] report → $REPORT  (${summary:-all clear})"
[ "$PRINT" -eq 1 ] && awk 'NR==1&&/^---$/{fm=1;next} fm&&/^---$/{fm=0;next} !fm' "$REPORT"
exit 0
