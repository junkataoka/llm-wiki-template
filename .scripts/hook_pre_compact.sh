#!/usr/bin/env bash
# hook_pre_compact.sh — Copilot CLI preCompact hook.
#
# Agent-driven Loop 2 activator: right before Copilot compacts the session,
# inject a strong nudge to save a session note. The agent still holds full
# context at this point, so it's the last chance to distill.
#
# Contract: emit `{"additionalContext": "<string>"}` on stdout so the agent
# sees it in-context before the compaction summary is generated.

set -uo pipefail
# Wiki jobs that call `copilot -p` (wiki_curate.sh) set this to avoid hook recursion.
[ -n "${LLM_WIKI_HOOKS_OFF:-}" ] && exit 0

WIKI_ROOT="${LLM_WIKI_ROOT:-$HOME/notes-md}"
LOG="${LLM_WIKI_HOOK_LOG:-/tmp/copilot-hook-llm-wiki.log}"

# Silent no-op when wiki is missing.
if [ ! -d "$WIKI_ROOT" ]; then
  echo '{}'
  exit 0
fi

if [ "${LLM_WIKI_HOOK_DEBUG:-1}" = "1" ]; then
  printf '[%s] pre-compact: fired cwd=%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$PWD" >> "$LOG" 2>/dev/null || true
fi

CTX="**LLM Wiki — Distill (Loop 2) before compact**

You are about to lose full session detail to a compaction summary. If this session did substantive work (a real problem solved, a design decision made, a non-obvious bug fixed, a new pattern learned), distill it NOW:

1. Pick a kebab-case topic slug that captures the main thread of the session (e.g. \`flaky-auth-test-fix\`, \`loop-engineering-hooks\`).
2. Run: \`${WIKI_ROOT}/.scripts/save_session.sh <slug>\` — scaffolds the note.
3. **Immediately edit the created file** and fill in: Context, Decisions, Learnings, Errors + Fixes, Verified (checks you actually ran + result), Rejected Approaches, Open Questions from your still-hot memory. Leave sections empty only if genuinely nothing to say.
4. If you noticed the wiki schema (AGENTS.md) felt wrong at any point, note it under Schema Friction — that feeds Loop 4 (Reflect).
5. If the current cwd is a git repo, refresh the project page too: \`${WIKI_ROOT}/.scripts/refresh_project_page.sh\`

Skip only if the session was truly trivial (a single lookup, one-line edit, a chat with no work). When in doubt, save — the pruning loop will archive noise later."

printf '%s' "$CTX" | jq -Rsc '{additionalContext: .}'
