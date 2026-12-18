#!/usr/bin/env bash
# wiki_autocommit.sh — keep the vault's NOTE CONTENT in git (single source of truth).
#
# Trigger: launchd wiki-nightly 23:30 (right after daily_digest) + manual "sync the notes".
# Stop:    one commit + one push per run; exits 0 with no commit when nothing
#          is staged. Never retries a failed push (next run picks it up).
#
# Scope (allow-list — content only):
#   sessions/ projects/ concepts/ meetings/ worknotes/ papers/
#   attachments/ journal/ daily/ retro/ data/ .inbox/report.md .inbox/{decisions.jsonl,tier_overrides.json,MODE}
#
# Will NEVER stage: .scripts/, .githooks/, .github/, AGENTS.md, agents/,
# templates/ — code + schema changes
# need a human-authored commit . Respects .gitignore.
#
# Usage: wiki_autocommit.sh [--dry-run] [--no-push]

set -u
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"   # launchd has a minimal PATH
WIKI_ROOT="${LLM_WIKI_ROOT:-$HOME/notes-md}"
DRY=0; PUSH=1
for a in "$@"; do
    case "$a" in
        --dry-run) DRY=1 ;;
        --no-push) PUSH=0 ;;
        -h|--help) sed -n 2,17p "$0"; exit 0 ;;
        *) echo "unknown arg: $a" >&2; exit 2 ;;
    esac
done

cd "$WIKI_ROOT" || exit 1

# Bail if a human is mid-operation (rebase/merge) or has staged work of their own.
if [ -d .git/rebase-merge ] || [ -d .git/rebase-apply ] || [ -f .git/MERGE_HEAD ]; then
    echo "[autocommit] rebase/merge in progress — skipping"; exit 0
fi
if ! git diff --cached --quiet; then
    echo "[autocommit] index already has staged changes — skipping (human WIP)"; exit 0
fi

PATHS=(sessions projects concepts meetings worknotes papers attachments
       journal daily retro data .inbox/report.md
       .inbox/decisions.jsonl .inbox/tier_overrides.json .inbox/MODE)
EXISTING=()
for p in "${PATHS[@]}"; do [ -e "$p" ] && EXISTING+=("$p"); done

if [ "$DRY" -eq 1 ]; then
    git status --porcelain -- "${EXISTING[@]}"
    exit 0
fi

# Recover missed sessionEnd saves before staging. Keep syncing other notes
# on failure; the separate heartbeat surfaces retries at session start.
if [ -z "${LLM_WIKI_HOOKS_OFF:-}" ]; then
    "$WIKI_ROOT/.scripts/wiki_heartbeat.sh" run catchup 50 -- \
        python3 "$WIKI_ROOT/.scripts/catchup_sessions.py" "$WIKI_ROOT" || echo "[autocommit] catch-up failed" >&2
fi

# Refresh the vault's own project page here (post-commit skips the vault).
VAULT="$WIKI_ROOT" "$WIKI_ROOT/.scripts/refresh_project_page.sh" "$WIKI_ROOT" >/dev/null 2>&1 || true

git add -A -- "${EXISTING[@]}"
if git diff --cached --quiet; then
    echo "[autocommit] nothing to commit"; exit 0
fi

n=$(git diff --cached --name-only | wc -l | tr -d ' ')
summary=$(git diff --cached --name-only | cut -d/ -f1 | sort | uniq -c \
    | awk '{printf "%s%s %s", (NR>1?", ":""), $2, $1}')
# Content-only commits are bulk by nature; blast-radius nudge would file an
# [agent] queue item on every large sync. The allow-list is the guard here.
if ! WIKI_BLAST_ACK=1 git commit -q -m "chore(notes): autosync $n file(s)" -m "$summary" \
        -m "Automated by .scripts/wiki_autocommit.sh (content dirs only)."; then
    echo "[autocommit] commit failed (pre-commit gate?) — unstaging" >&2
    git reset -q
    exit 1
fi
echo "[autocommit] committed $n file(s): $summary"

[ "$PUSH" -eq 1 ] || exit 0
tok=$(gh auth token --user "${WIKI_GH_USER:-$(id -un)}" 2>/dev/null || true)
g() {
    if [ -n "$tok" ]; then
        GH_TOKEN="$tok" git -c credential.helper= \
            -c 'credential.https://github.com.helper=!gh auth git-credential' "$@"
    else
        git "$@"
    fi
}
# .githooks/post-commit refreshes projects/notes-md.md in the background;
# give it time to settle so an autostash doesn't race it.
sleep 5
g fetch -q || { echo "[autocommit] fetch failed — will retry next run" >&2; exit 0; }
if [ "$(git rev-list --count HEAD..@{u})" -gt 0 ]; then
    g pull -q --rebase --autostash || { echo "[autocommit] rebase failed — resolve manually" >&2; exit 1; }
fi
g push -q && echo "[autocommit] pushed" || echo "[autocommit] push failed — will retry next run" >&2
