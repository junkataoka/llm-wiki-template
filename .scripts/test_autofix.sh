#!/usr/bin/env bash
# test_autofix.sh — fixture test for wiki_autofix.sh governance (no LLM, no network).
#
# Builds a throwaway git wiki in a temp dir with known defects, runs the REAL
# scripts from this checkout against it, and asserts the policy is enforced:
#   T3/T2 actions applied · T1 proposed only · --approve applies T1 · deny/headroom
#   blocked · MODE=suggest/off change nothing · revert → auto-demotion · report §8.
#
# Trigger: CI (.github/workflows/autofix-test.yml) on changes to .scripts/ +
#          manual before committing machinery changes.
# Stop:    one pass over the scenarios; exit 1 on the first failed assertion.
# Usage:   .scripts/test_autofix.sh [--keep]   (--keep: leave the fixture dir)

set -u
SRC="$(cd "$(dirname "$0")/.." && pwd)"
FX=$(mktemp -d "${TMPDIR:-/tmp}/autofix-fixture.XXXXXX")
[ "${1:-}" = "--keep" ] || trap 'rm -rf "$FX"' EXIT
export LLM_WIKI_ROOT="$FX" LLM_WIKI_HOOKS_OFF=1 GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=f@x \
       GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=f@x
unset AUTOFIX_MODE
pass=0; fail=0
ok()   { pass=$((pass+1)); echo "  ok   $1"; }
bad()  { fail=$((fail+1)); echo "  FAIL $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
af()   { "$FX/.scripts/wiki_autofix.sh" --no-llm "$@" >"$FX.log" 2>&1; }
fm()   { printf -- '---\ntitle: "%s"\ndescription: "%s"\nauthor: t\ntags:\n  - %s\ncreated: "2026-01-01T00:00"\nupdated: "2026-01-01T00:00"\n%b---\n\n' "$1" "$1" "$2" "${3:-}"; }

# ---------- fixture ----------
mkdir -p "$FX"/{sessions,concepts,projects,papers/book,.inbox}
cp -R "$SRC/.scripts" "$FX/.scripts"; cp "$SRC/AGENTS.md" "$FX/AGENTS.md"
{ fm "Concepts" concept; printf '# Concepts\n\n## Index\n\n- [[concepts/alpha]] — alpha\n'; } > "$FX/concepts/README.md"
{ fm "Alpha" concept; printf '# Alpha\n\nSee [[sessions/2026-01-01-alpha-note]].\n'; } > "$FX/concepts/alpha.md"
{ fm "Orphan" concept; printf '# Orphan\n\nSee [[concepts/alpha]].\n'; } > "$FX/concepts/orphan.md"
{ fm "Alpha note" session; printf '# Alpha\n\n[[concepts/alpha]]\n'; } > "$FX/sessions/2026-01-01-alpha-note.md"
printf '# No frontmatter\n\n[[concepts/alpha]]\n' > "$FX/sessions/2026-01-02-nofm.md"
{ fm "Links" session; printf '[[sessions/2026-01-01-Alpha-Note]] and [[totally-missing-zzz]]\n'; } > "$FX/sessions/2026-01-03-links.md"
{ fm "Guarded" session; printf '<!-- headroom:x -->\n[[sessions/2026-01-01-ALPHA-NOTE]]\n<!-- /headroom:x -->\n'; } > "$FX/sessions/2026-01-04-guarded.md"
for d in 05 06; do
  { fm "Dup $d" session "session_id: \"dup-0000-1111\"\n"; printf 'Curate or delete as needed\n[[concepts/alpha]]\n'; } > "$FX/sessions/2026-01-$d-dup.md"
done
touch -t 202601050000 "$FX/sessions/2026-01-05-dup.md"
{ fm "Proj" project; printf '[[concepts/alpha]]\n'; } > "$FX/projects/fx.md"
(cd "$FX" && git init -q && git add -A && git commit -qm init)

# ---------- 1. MODE=off: no-op ----------
echo "1. MODE=off"
echo off > "$FX/.inbox/MODE"; af
check "no commit" '[ "$(git -C "$FX" rev-list --count HEAD)" = 1 ]'
check "no decisions logged" '[ ! -s "$FX/.inbox/decisions.jsonl" ]'

# ---------- 2. MODE=suggest: everything proposed, nothing written ----------
echo "2. MODE=suggest"
echo suggest > "$FX/.inbox/MODE"; af
check "no commit" '[ "$(git -C "$FX" rev-list --count HEAD)" = 1 ]'
check "frontmatter not added" '! head -1 "$FX/sessions/2026-01-02-nofm.md" | grep -q "^---"'
check "proposals logged" 'grep -q "\"outcome\": \"proposed\"" "$FX/.inbox/decisions.jsonl"'
check "no applied" '! grep -q "\"outcome\": \"applied\"" "$FX/.inbox/decisions.jsonl"'

# ---------- 3. MODE=act: tiers enforced ----------
echo "3. MODE=act"
# seed a fresh demotion so delete_duplicate_autosave (T2 in policy) runs as T1
printf '{"delete_duplicate_autosave": {"tier": "T1", "since": "%s", "reason": "seed"}}' "$(date +%Y-%m-%d)" \
  > "$FX/.inbox/tier_overrides.json"
echo act > "$FX/.inbox/MODE"; af
D="$FX/.inbox/decisions.jsonl"
check "T3 add_frontmatter applied" 'head -1 "$FX/sessions/2026-01-02-nofm.md" | grep -q "^---"'
check "T2 retarget_link applied" 'grep -q "\[\[sessions/2026-01-01-alpha-note\]\]" "$FX/sessions/2026-01-03-links.md"'
check "T2 unlink applied" '! grep -q "totally-missing-zzz\]\]" "$FX/sessions/2026-01-03-links.md"'
check "T3 orphan indexed" 'grep -q "\[\[concepts/orphan\]\]" "$FX/concepts/README.md"'
check "T1 duplicate NOT deleted" '[ -e "$FX/sessions/2026-01-05-dup.md" ] && [ -e "$FX/sessions/2026-01-06-dup.md" ]'
check "T1 duplicate proposed" 'grep "delete_duplicate_autosave" "$D" | grep -q "\"outcome\": \"proposed\""'
check "headroom edit blocked" 'grep -q "ALPHA-NOTE" "$FX/sessions/2026-01-04-guarded.md" && grep -q "headroom" "$D"'
check "one [autofix] commit" '[ "$(git -C "$FX" log --format=%s | grep -c "^\[autofix\]")" = 1 ]'
check "decision log kept out of commit" '! git -C "$FX" show --stat HEAD | grep -q decisions.jsonl'
check "commit recorded in log" 'grep -q "\"type\": \"commit\"" "$D"'
check "report §8 lists held-back" 'grep -q "^- held back" "$FX/.inbox/report.md"'
check "summary does not nag" '! grep "^Summary" "$FX/.inbox/report.md" | grep -qi "pending"'

# ---------- 4. --approve lifts T1 for one run ----------
echo "4. --approve"
af --approve delete_duplicate_autosave
check "older autosave deleted" '[ ! -e "$FX/sessions/2026-01-05-dup.md" ] && [ -e "$FX/sessions/2026-01-06-dup.md" ]'

# ---------- 5. deny_paths / scope (library-level) ----------
echo "5. deny + scope"
check "papers/ write denied" '! python3 "$FX/.scripts/autofix_gov.py" decide "$FX" t5 retarget_link papers/book/x.md 2>/dev/null'
check "AGENTS.md write denied" '! python3 "$FX/.scripts/autofix_gov.py" decide "$FX" t5 add_frontmatter AGENTS.md 2>/dev/null'
check "frontmatter out of scope" '! python3 "$FX/.scripts/autofix_gov.py" decide "$FX" t5 add_frontmatter worknotes/x.md 2>/dev/null'
check "unknown action blocked" '! python3 "$FX/.scripts/autofix_gov.py" decide "$FX" t5 rm_rf sessions/x.md 2>/dev/null'

# ---------- 6. revert → auto-demotion ----------
echo "6. demotion"
sha=$(git -C "$FX" log --format=%h --grep '^\[autofix\]' | tail -1)
run=$(grep "\"sha\": \"$sha\"" "$D" | python3 -c 'import json,sys; print(json.loads(sys.stdin.readline())["run_id"])')
for i in 1 2 3; do   # synthetic history: 3 more applied retargets in the reverted run
  printf '{"ts": "%s", "run_id": "%s", "action": "retarget_link", "target": "sessions/s%s.md", "outcome": "applied", "tier": "T2"}\n' \
    "$(date +%Y-%m-%dT%H:%M:%S)" "$run" "$i" >> "$D"
done
git -C "$FX" add -A && git -C "$FX" commit -qm wip
git -C "$FX" revert --no-edit "$sha" >/dev/null 2>&1 || git -C "$FX" revert --abort 2>/dev/null
check "revert landed" 'git -C "$FX" log --format=%s | grep -q "^Revert \"\[autofix\]"'
python3 "$FX/.scripts/autofix_gov.py" demote "$FX" > "$FX.log"
check "retarget_link demoted T2→T1" 'grep -q "\"retarget_link\"" "$FX/.inbox/tier_overrides.json" && grep -q "\"T1\"" "$FX/.inbox/tier_overrides.json"'
check "demoted action now proposed" 'AUTOFIX_DRY=0 python3 "$FX/.scripts/autofix_gov.py" decide "$FX" t6 retarget_link sessions/y.md x 2>/dev/null; grep "\"run_id\": \"t6\"" "$D" | grep -q proposed'
"$FX/.scripts/wiki_maintain.sh" >/dev/null
check "report shows DEMOTED" 'grep -q "^- DEMOTED .retarget_link" "$FX/.inbox/report.md"'
echo '{"unlink": {"tier": "T1", "since": "2000-01-01", "reason": "old"}}' > "$FX/.inbox/x.json"
python3 - "$FX/.inbox" <<'EOF'
import json, sys; p = sys.argv[1]
o = json.load(open(p + '/tier_overrides.json')); o.update(json.load(open(p + '/x.json')))
json.dump(o, open(p + '/tier_overrides.json', 'w'))
EOF
python3 "$FX/.scripts/autofix_gov.py" demote "$FX" > "$FX.log"
check "old demotion restored after cool-off" '! grep -q "\"unlink\"" "$FX/.inbox/tier_overrides.json"'
check "fresh demotion kept" 'grep -q "\"retarget_link\"" "$FX/.inbox/tier_overrides.json"'
check "same-second runs get distinct ids" '[ "$(grep -o "\"run_id\": \"[0-9T]*-[0-9]*\"" "$D" | sort -u | wc -l)" -ge 3 ]'
check "report keeps §1-§7" '[ "$(grep -cE "^## [1-7]\." "$FX/.inbox/report.md")" = 7 ]'

# ---------- 7. curation confidence gate (stub LLM) ----------
echo "7. curate confidence"
cat > "$FX/stub-llm" <<'EOF'
#!/usr/bin/env bash
case "$*" in *LOWCONF*) c=0.3 ;; *) c=0.9 ;; esac
printf 'DESCRIPTION: stub\nVERDICT: keep\nCONFIDENCE: %s\n## Summary\nS\n## Decisions\n- none\n## Learnings\n- none\n## Gotchas\n- none\n## Corrections\n- none\n' "$c"
EOF
chmod +x "$FX/stub-llm"
today=$(date +%Y-%m-%dT%H:%M)
for n in hi LOWCONF; do
  { fm "Auto $n" session; printf 'Curate or delete as needed\n%s body\n## Links\n\n- [[concepts/alpha]]\n' "$n"; } \
    | sed "s/2026-01-01T00:00/$today/" > "$FX/sessions/2026-01-07-auto-$n.md"
done
COPILOT_BIN="$FX/stub-llm" "$FX/.scripts/wiki_curate.sh" --limit 5 >"$FX.log" 2>&1
check "high-confidence note curated" 'grep -q "^curate_confidence: 0.9" "$FX/sessions/2026-01-07-auto-hi.md"'
check "low-confidence note untouched" 'grep -q "Curate or delete as needed" "$FX/sessions/2026-01-07-auto-LOWCONF.md"'
check "low confidence logged as proposed" 'grep "auto-LOWCONF" "$D" | grep -q "confidence 0.3 < 0.6"'
"$FX/.scripts/wiki_maintain.sh" >/dev/null
check "report shows curation confidence" 'grep -q "^- curation confidence: 2 scored" "$FX/.inbox/report.md"'

echo "autofix fixture: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || { echo "--- last log:"; cat "$FX.log"; rm -f "$FX.log"; exit 1; }
rm -f "$FX.log"

python3 "$SRC/.scripts/test_catchup.py"
