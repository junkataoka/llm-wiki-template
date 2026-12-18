#!/usr/bin/env bash
# wiki_curate.sh — Loop 2 (Distill, LLM half): curation that runs itself.
#
# Why: autosaves pile up uncurated ("move first" — freed time never gets
# spent on curation by itself). This job does the curation, and archives what
# nobody will ever curate, so the backlog cannot grow without bound.
#
# Per run:
#   1. Archive: autosaves (marker "Curate or delete as needed") whose
#      `created` is older than ARCHIVE_DAYS → `status: archived` (file kept,
#      reversible; excluded from the backlog and from curation).
#   2. Curate: newest-first, up to --limit remaining autosaves. `copilot -p`
#      (no tools, no custom instructions, hooks off) rewrites each into
#      Summary / Decisions / Learnings / Gotchas / Corrections. The original
#      autosave is kept collapsed under "Raw autosave". VERDICT trivial →
#      archived instead.
#   3. Refresh project pages of touched repos (Standing rules section).
#
# Governance: each archive/curate is gated by .scripts/autofix_gov.py against
# .scripts/autofix_policy.yml (archive_stale, curate_session, archive_trivial)
# and logged to .inbox/decisions.jsonl (run_id curate-<ts>). The LLM reports
# CONFIDENCE 0–1; below the action's min_confidence (or missing) the rewrite is
# only proposed and the note is left untouched. .inbox/MODE=suggest|off applies.
#
# Trigger: launchd wiki-weekly (before wiki_maintain) · manual.
# Stop:    one pass; ≤ --limit LLM calls.
#
# Usage: wiki_curate.sh [--limit N] [--archive-days D] [--dry-run] [--only <path>]
#   --dry-run  print what would happen (and the LLM output for --only), write nothing
#
# Env: LLM_WIKI_ROOT (default ~/notes-md), CURATE_MODEL (optional --model value),
#      COPILOT_BIN (LLM command; tests point it at a stub)

set -u
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"
WIKI_ROOT="${LLM_WIKI_ROOT:-$HOME/notes-md}"
LIMIT=15; ARCHIVE_DAYS=30; DRY=0; ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --limit) LIMIT="$2"; shift 2 ;;
    --archive-days) ARCHIVE_DAYS="$2"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    --only) ONLY="$2"; shift 2 ;;
    *) sed -n 2,26p "$0"; exit 2 ;;
  esac
done
command -v "${COPILOT_BIN:-copilot}" >/dev/null 2>&1 || { echo "[curate] copilot CLI not found" >&2; exit 1; }

python3 - "$WIKI_ROOT" "$LIMIT" "$ARCHIVE_DAYS" "$DRY" "$ONLY" "${CURATE_MODEL:-}" <<'PY'
import os, re, sys, glob, subprocess, datetime
sys.path.insert(0, os.path.join(sys.argv[1], '.scripts')); import autofix_gov
root, limit, archive_days, dry, only, model = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4] == '1', sys.argv[5], sys.argv[6]
MARK = 'Curate or delete as needed'
now = datetime.datetime.now()
now_s = now.strftime('%Y-%m-%dT%H:%M')
gov = autofix_gov.Gov(root, 'curate-' + now.strftime('%Y%m%dT%H%M%S'), dry=dry)
rel = lambda p: os.path.relpath(p, root)

def split(text):
    m = re.match(r'^---\n(.*?)\n---\n', text, re.S)
    return (m.group(1), text[m.end():]) if m else ('', text)

def fm_get(head, k):
    m = re.search(rf'^{k}:\s*"?([^"\n]*)"?\s*$', head, re.M)
    return m.group(1).strip() if m else ''

def fm_set(head, k, v):
    line = f'{k}: {v}'
    if re.search(rf'^{k}:', head, re.M):
        return re.sub(rf'^{k}:.*$', lambda _: line, head, count=1, flags=re.M)
    return head + '\n' + line

def created(head, path):
    c = fm_get(head, 'created')
    for fmt in ('%Y-%m-%dT%H:%M', '%Y-%m-%d'):
        try: return datetime.datetime.strptime(c[:16] if 'T' in c else c[:10], fmt)
        except ValueError: pass
    return datetime.datetime.fromtimestamp(os.path.getmtime(path))

files = [only] if only else sorted(glob.glob(os.path.join(root, 'sessions', '*.md')))
pending, archived = [], 0
for p in files:
    text = open(p, encoding='utf-8', errors='replace').read()
    head, body = split(text)
    if MARK not in text or fm_get(head, 'status') == 'archived':
        continue
    age = (now - created(head, p)).days
    if not only and age > archive_days:
        if not gov.decide('archive_stale', rel(p), f'{age}d old'): continue
        archived += 1
        if not dry:
            head = fm_set(fm_set(head, 'status', 'archived'), 'updated', f'"{now_s}"')
            open(p, 'w', encoding='utf-8').write(f'---\n{head}\n---\n{body}')
        continue
    pending.append((created(head, p), p))
print(f'[curate] archived {archived} autosave(s) older than {archive_days}d' + (' (dry-run)' if dry else ''))

PROMPT = """You curate one note in a personal engineering wiki. The note below is an
auto-saved record of an AI coding-agent session (checkpoint or transcript digest).
Rewrite it as a concise curated note. Output ONLY this exact format, no preamble:

DESCRIPTION: <one sentence, <=160 chars, what the session achieved>
VERDICT: <keep|trivial>   (trivial = greeting/smoke test/no durable knowledge)
CONFIDENCE: <0.0-1.0>   (how sure you are this curation is faithful to the note and
  the verdict is right; use <0.6 if the note is truncated, ambiguous or mostly noise)
## Summary
<2-4 sentences>
## Decisions
- <decision and why>   (or "- none")
## Learnings
- <reusable fact, command, or pattern>   (or "- none")
## Gotchas
- <pitfall to avoid next time>   (or "- none")
## Verified
- <check the note shows was actually run, and its observed result, e.g.
  "`pytest tests/x` -> 12 passed"; never infer or invent one>   (or "- none")
## Corrections
- <standing rule the USER stated or corrected the agent on, imperative, reusable
  in future sessions of this repo, e.g. "Put ADRs under docs/adr/, not docs/">
  (only real user corrections/preferences; otherwise "- none")

Rules: be specific (paths, commands, names). Never include secrets, tokens,
personal/sensitive data. Keep the whole output under 450 words.

=== NOTE ===
"""

def call_llm(note):
    cmd = [os.environ.get('COPILOT_BIN', 'copilot'), '-p', PROMPT + note[:14000], '-s', '--no-custom-instructions']
    if model: cmd += ['--model', model]
    env = dict(os.environ, LLM_WIKI_HOOKS_OFF='1')
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=240, cwd='/tmp', env=env, stdin=subprocess.DEVNULL)
    return r.stdout.strip()

def links_block(body):
    m = re.search(r'^## Links\s*\n(.*?)(?=^## |\Z)', body, re.S | re.M)
    return m.group(1).strip() if m else ''

pending.sort(reverse=True)
done = failed = triv = 0
repos = set()
for _, p in pending[:limit]:
    text = open(p, encoding='utf-8', errors='replace').read()
    head, body = split(text)
    try:
        out = call_llm(body)
    except Exception as e:
        out = ''; print(f'[curate] FAILED {os.path.basename(p)}: {e}')
    if dry and only:
        print(out)
    m_desc = re.search(r'^DESCRIPTION:\s*(.+)$', out, re.M)
    m_verd = re.search(r'^VERDICT:\s*(\w+)', out, re.M)
    i = out.find('## Summary')
    if not (m_desc and m_verd and i >= 0 and '## Decisions' in out):
        failed += 1; print(f'[curate] FAILED (unparseable) {os.path.basename(p)}'); continue
    m_conf = re.search(r'^CONFIDENCE:\s*([01](?:\.\d+)?)', out, re.M)
    conf = min(1.0, float(m_conf.group(1))) if m_conf else None
    action = 'archive_trivial' if m_verd.group(1).lower() == 'trivial' else 'curate_session'
    if not gov.decide(action, rel(p), f'verdict={m_verd.group(1)}', confidence=conf): continue
    if dry:
        print(f'[curate] would curate {os.path.basename(p)} verdict={m_verd.group(1)} confidence={conf}'); continue
    desc = m_desc.group(1).strip().replace('"', "'")[:200]
    head = fm_set(fm_set(head, 'description', f'"{desc}"'), 'updated', f'"{now_s}"')
    if m_verd.group(1).lower() == 'trivial':
        head = fm_set(head, 'status', 'archived'); triv += 1
        open(p, 'w', encoding='utf-8').write(f'---\n{head}\n---\n{body}')
        continue
    head = fm_set(fm_set(head, 'curated', '"llm"'), 'curate_confidence', f'{conf}')
    raw = body.replace(MARK, 'Superseded by the curated sections above')
    links = links_block(body) or '- [[AGENTS]]'
    new = (out[i:].strip() + '\n\n## Links\n\n' + links +
           '\n\n## Raw autosave\n\n<details><summary>Original autosave (collapsed)</summary>\n\n' +
           raw.strip() + '\n\n</details>\n')
    open(p, 'w', encoding='utf-8').write(f'---\n{head}\n---\n\n{new}')
    done += 1
    r = fm_get(head, 'repo')
    if r and r != 'unknown': repos.add(r.split('/')[-1])
print(f'[curate] curated {done}, archived-as-trivial {triv}, failed {failed}, remaining {max(0, len(pending)-limit)}')
open(os.path.join(root, '.audit', 'curate-repos.txt'), 'w').write('\n'.join(sorted(repos)))
PY
rc=$?
[ "$DRY" -eq 1 ] && exit $rc
# Refresh Standing rules on touched project pages (best-effort).
if [ -f "$WIKI_ROOT/.audit/curate-repos.txt" ]; then
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    for d in "$HOME/projects/$r" "$HOME/$r"; do
      [ -d "$d/.git" ] && { "$WIKI_ROOT/.scripts/refresh_project_page.sh" "$d" >/dev/null 2>&1 || true; break; }
    done
  done < "$WIKI_ROOT/.audit/curate-repos.txt"
fi
exit $rc
