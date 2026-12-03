#!/usr/bin/env bash
# setup.sh — one-shot install of the LLM Wiki on a new machine (macOS).
#
# Usage: ~/notes-md/.scripts/setup.sh [--global-git-hooks]
#   --global-git-hooks  also set core.hooksPath globally, so every repo you
#                       commit in refreshes its projects/<repo>.md page.
# Idempotent: safe to re-run.

set -euo pipefail
S="$(cd "$(dirname "$0")" && pwd)"
WIKI="$(cd "$S/.." && pwd)"
AUTHOR="${WIKI_AUTHOR:-$(id -un)}"

[ "$WIKI" = "$HOME/notes-md" ] || echo "WARN: wiki is at $WIKI; git hooks expect ~/notes-md (export LLM_WIKI_ROOT=$WIKI for the rest)."

for c in git python3 jq gh copilot; do
  command -v "$c" >/dev/null || echo "WARN: '$c' not found — install it (brew install $c / GitHub Copilot CLI)."
done

# Personalise note templates.
for f in "$WIKI"/templates/*.md "$WIKI"/AGENTS.md "$WIKI"/README.md; do
  [ -f "$f" ] && sed -i '' "s/^author: your-name$/author: $AUTHOR/" "$f"
done
echo "author: $AUTHOR"

chmod +x "$S"/*.sh "$WIKI"/.githooks/* 2>/dev/null || true
mkdir -p "$WIKI/.audit" "$WIKI/.inbox"

LLM_WIKI_ROOT="$WIKI" "$S/install_global_hooks.sh"
(cd "$WIKI" && "$S/install_hooks.sh" >/dev/null && echo "git hooks: installed in wiki repo")
[ "${1:-}" = "--global-git-hooks" ] && "$S/install_hooks.sh" --global

if [ "$(uname)" = "Darwin" ]; then
  LLM_WIKI_ROOT="$WIKI" "$S/install_schedules.sh" --install
else
  echo "SKIP: schedules use launchd (macOS). On Linux, add cron entries for daily_digest.sh + wiki_autocommit.sh (nightly) and wiki_maintain.sh (weekly)."
fi

echo
echo "Done. Start a new Copilot CLI session — the sessionStart hook will inject wiki context."
echo "Check health any time: $S/install_schedules.sh --status"
