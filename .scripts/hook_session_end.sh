#!/usr/bin/env bash
# hook_session_end.sh — Copilot CLI sessionEnd hook.
#
# Autonomous Loop 2 (Distill, mechanical half):
#   - If cwd is a git repo, silently refresh its project page. Idempotent, cheap.
#
# Cadence tracking:
#   - Touches ~/notes-md/.audit/.last-session so wiki_health.sh cadence check
#     knows when the wiki was last exercised.
#
# Contract: hook stdout is not injected anywhere (session ended). We ignore
# stdout and just do side-effect work. Errors are logged but never fatal.

set -uo pipefail
# Wiki jobs that call `copilot -p` (wiki_curate.sh) set this to avoid hook recursion.
[ -n "${LLM_WIKI_HOOKS_OFF:-}" ] && exit 0

WIKI_ROOT="${LLM_WIKI_ROOT:-$HOME/notes-md}"
LOG="${LLM_WIKI_HOOK_LOG:-/tmp/copilot-hook-llm-wiki.log}"

# Silent no-op when wiki is missing.
[[ -d "$WIKI_ROOT" ]] || exit 0

log() {
  if [ "${LLM_WIKI_HOOK_DEBUG:-1}" = "1" ]; then
    printf '[%s] session-end: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG" 2>/dev/null || true
  fi
}

log "fired cwd=$PWD"

# Copilot passes the hook payload as JSON on stdin (sessionId, cwd, …) and the
# repo root in COPILOT_PROJECT_DIR. The hook process's own $PWD is often
# ~/.copilot, so never trust it for the session's repo.
HOOK_INPUT=""
if [ ! -t 0 ]; then
  IFS= read -r -d '' -t 2 HOOK_INPUT || true
fi
IN_SID=""; IN_CWD=""
if [ -n "$HOOK_INPUT" ] && command -v jq >/dev/null 2>&1; then
  IN_SID="$(printf '%s' "$HOOK_INPUT" | jq -r '.sessionId // .session_id // empty' 2>/dev/null)"
  IN_CWD="$(printf '%s' "$HOOK_INPUT" | jq -r '.cwd // empty' 2>/dev/null)"
fi
SESSION_CWD="${IN_CWD:-${COPILOT_PROJECT_DIR:-$PWD}}"
log "payload sid=${IN_SID:-<none>} cwd=$SESSION_CWD"

# Update cadence sentinel regardless of git status
mkdir -p "$WIKI_ROOT/.audit" 2>/dev/null || true
date +%s > "$WIKI_ROOT/.audit/.last-session" 2>/dev/null || true

# If cwd is a git repo, refresh its project page in the background.
# Backgrounded so we don't slow session shutdown.
if [ -d "$SESSION_CWD/.git" ] || git -C "$SESSION_CWD" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  REPO_ROOT="$(git -C "$SESSION_CWD" rev-parse --show-toplevel 2>/dev/null || echo "$SESSION_CWD")"
  (
    "$WIKI_ROOT/.scripts/refresh_project_page.sh" "$REPO_ROOT" >/dev/null 2>>"$LOG" || true
    log "refreshed project page for $(basename "$REPO_ROOT")"
  ) &
  disown 2>/dev/null || true
else
  log "cwd not a git repo, skipping refresh"
fi

# Autonomous Loop 2 (Distill, mechanical half — session note).
# Copilot's preCompact hook already wrote checkpoint prose to
# ~/.copilot/session-state/$SID/checkpoints/NNN-*.md — free Loop-2-quality
# content. Auto-save it to sessions/YYYY-MM-DD-copilot-<slug>.md so the wiki
# gets a durable record without a keyword or a preCompact nudge.
#
# Gate: autosave no-ops below its gate (no checkpoints AND <3 human prompts).
# Detached (nohup, stdio closed) to stay within the 10s sessionEnd budget.
# Idempotent: skips when target file exists with same content_hash.
# Session id comes from the stdin payload (sessionId); COPILOT_AGENT_SESSION_ID
# is not set in hook processes. Most-recent-dir is a last-resort fallback.
SID="${IN_SID:-${COPILOT_AGENT_SESSION_ID:-}}"
STATE_DIR=""
if [ -n "$SID" ]; then
  STATE_DIR="$HOME/.copilot/session-state/$SID"
  [ -d "$STATE_DIR" ] || { log "session-state dir not found: $STATE_DIR"; STATE_DIR=""; }
fi
if [ -z "$STATE_DIR" ] && [ -d "$HOME/.copilot/session-state" ]; then
  # Last resort: most-recently-modified session-state dir.
  STATE_DIR="$(
    find "$HOME/.copilot/session-state" -mindepth 1 -maxdepth 1 -type d \
      -exec stat -f "%m %N" {} \; 2>/dev/null \
      | sort -rn | head -1 | cut -d' ' -f2-
  )"
  [ -n "$STATE_DIR" ] && log "autosave: fallback to most-recent state dir $(basename "$STATE_DIR") (no session id)"
fi
if [ -n "$STATE_DIR" ] && [ -d "$STATE_DIR" ]; then
  # Detached from the hook's stdio so the CLI doesn't wait on / kill it.
  nohup bash -c '
    OUT="$("$1/.scripts/autosave_copilot_session.sh" "$2" 2>>"$3")"; rc=$?
    ts="$(date "+%Y-%m-%d %H:%M:%S")"
    case "$rc:$OUT" in
      0:skip:*) msg="autosave: skipped (idempotent) ${OUT#skip: }" ;;
      0:*)      msg="autosave: wrote $OUT" ;;
      2:*)      msg="autosave: no-op (below gate) $(basename "$2")" ;;
      *)        msg="autosave: FAILED rc=$rc $(basename "$2")" ;;
    esac
    printf "[%s] session-end: %s\n" "$ts" "$msg" >> "$3"
  ' _ "$WIKI_ROOT" "$STATE_DIR" "$LOG" </dev/null >/dev/null 2>&1 &
  disown 2>/dev/null || true
else
  log "no candidate session-state dir found, skipping autosave"
fi

exit 0
