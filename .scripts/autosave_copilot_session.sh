#!/usr/bin/env bash
# autosave_copilot_session.sh — Loop 2 (Distill) mechanical half for Copilot CLI.
#
# Called by hook_session_end.sh (backgrounded) OR manually with a session-state
# directory. Writes sessions/YYYY-MM-DD-copilot-<slug>.md from the checkpoint
# files that preCompact already wrote to disk.
#
# Gate: checkpoints/NNN-*.md exists (checkpoint mode: body = latest checkpoint)
#   OR events.jsonl has ≥MIN_PROMPTS (default 3) human prompts (transcript mode:
#   body = prompt list + plan.md + final reply). No LLM, no 10s-budget risk.
#
# Filename shape: sessions/YYYY-MM-DD-copilot-<slug>.md
#   slug = sanitized(workspace.yaml.name) OR first checkpoint title, ≤40 chars.
#   Collisions on same day get -<short-id> suffix.
#
# Idempotency:
#   - Notes are matched by session_id across sessions/ (a renamed session
#     changes the slug, so the filename alone is not enough).
#   - Any note for this session already embeds the content hash → skip.
#   - An uncurated note (autosave marker intact) exists → update it in place.
#   - Only curated notes exist → write `<today>-copilot-<slug>-cont.md` with
#     `continues: "[[sessions/<parent>]]"` (lint allows the shared session_id).
#   - No note for this session but the path is taken → write a -vN copy.
#     Never clobber curated notes.
#
# Body:
#   - ## Context: `name` field from workspace.yaml + session metadata (cwd, branch)
#   - ## Learnings: latest checkpoint body (already Loop-2-quality prose)
#   - ## Links: [[AGENTS]] + checkpoint index bullets
#
# Usage:
#   autosave_copilot_session.sh <session-state-dir>
#   autosave_copilot_session.sh --stdout <session-state-dir>   # dry-run
#
# Env overrides:
#   VAULT      defaults to $HOME/notes-md
#   AGENT      defaults to copilot-cli
#
# Exit codes:
#   0 = wrote file OR skipped (no-op idempotent case)
#   1 = usage error
#   2 = below gate (no checkpoints, <MIN_PROMPTS prompts) — silent no-op
#   3 = missing template

set -uo pipefail

VAULT="${VAULT:-$HOME/notes-md}"
AGENT="${AGENT:-copilot-cli}"
STDOUT=0

usage() {
  sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

# Parse args
if [[ $# -ge 1 && "$1" == "--stdout" ]]; then
  STDOUT=1; shift
fi
[[ $# -lt 1 ]] && usage 1
[[ "$1" == "-h" || "$1" == "--help" ]] && usage 0

STATE_DIR="$1"
[[ -d "$STATE_DIR" ]] || { echo "error: not a directory: $STATE_DIR" >&2; exit 1; }

TEMPLATE="$VAULT/templates/session.md"
[[ -f "$TEMPLATE" ]] || { echo "error: template missing: $TEMPLATE" >&2; exit 3; }

# Gate: ≥1 numbered checkpoint (checkpoint mode) OR ≥MIN_PROMPTS human prompts
# in events.jsonl (transcript mode — sessions that never hit compaction).
shopt -s nullglob
CHECKPOINT_FILES=( "$STATE_DIR/checkpoints/"[0-9]*.md )
shopt -u nullglob
EVENTS_FILE="$STATE_DIR/events.jsonl"
MIN_PROMPTS="${MIN_PROMPTS:-3}"
# Human prompts only: no source / source=user, not autopilot continuations.
JQ_HUMAN='fromjson? | select(.type=="user.message" and ((.data.source // "user")=="user") and ((.data.isAutopilotContinuation // false)|not))'
MODE="checkpoint"
LATEST_CHECKPOINT=""
if [[ ${#CHECKPOINT_FILES[@]} -eq 0 ]]; then
  PROMPT_COUNT=0
  if [[ -f "$EVENTS_FILE" ]]; then
    PROMPT_COUNT="$(jq -Rr "$JQ_HUMAN | 1" "$EVENTS_FILE" | wc -l | tr -d ' ')" || exit 1
  fi
  # No substantive work — silent no-op, not an error
  (( PROMPT_COUNT >= MIN_PROMPTS )) || exit 2
  MODE="transcript"
else
  # Latest checkpoint = highest numbered file (sort handles zero-padding correctly)
  LATEST_CHECKPOINT="$(printf '%s\n' "${CHECKPOINT_FILES[@]}" | sort -V | tail -n1)"
fi
INDEX_FILE="$STATE_DIR/checkpoints/index.md"
WORKSPACE_FILE="$STATE_DIR/workspace.yaml"

# Read workspace.yaml fields (defensive — file may be partial)
get_yaml() {
  local key="$1"
  [[ -f "$WORKSPACE_FILE" ]] || { echo ""; return; }
  awk -F': ' -v k="$key" '$1 == k { sub(/^[^:]*: /, ""); print; exit }' "$WORKSPACE_FILE"
}

SESSION_ID="$(get_yaml id)"
[[ -z "$SESSION_ID" ]] && SESSION_ID="$(basename "$STATE_DIR")"

SESSION_NAME="$(get_yaml name)"
CWD_FIELD="$(get_yaml cwd)"
REPO_FIELD="$(get_yaml repository)"
BRANCH_FIELD="$(get_yaml branch)"
USER_NAMED="$(get_yaml user_named)"
CREATED_AT="$(get_yaml created_at)"

# Fallback title: first checkpoint title from index.md
if [[ -z "$SESSION_NAME" ]]; then
  if [[ -f "$INDEX_FILE" ]]; then
    SESSION_NAME="$(awk -F'|' '/^\| *1 *\|/ { gsub(/^ +| +$/, "", $3); print $3; exit }' "$INDEX_FILE")"
  fi
fi
[[ -z "$SESSION_NAME" ]] && SESSION_NAME="Copilot session $SESSION_ID"

# Repo = basename of cwd OR from field
REPO="$REPO_FIELD"
[[ -z "$REPO" && -n "$CWD_FIELD" ]] && REPO="$(basename "$CWD_FIELD")"
[[ -z "$REPO" ]] && REPO="unknown"
# Strip owner/ if repository is org/name form
REPO="${REPO##*/}"

# Slug from session name: lowercase, non-alnum → dash, collapse, trim, truncate 40
slugify() {
  echo "$1" | tr '[:upper:]' '[:lower:]' \
    | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//' \
    | cut -c1-40 \
    | sed -E 's/-+$//'
}
SLUG="$(slugify "$SESSION_NAME")"
[[ -z "$SLUG" ]] && SLUG="copilot-$SESSION_ID"

DATE="$(date +%Y-%m-%d)"
TIME="$(date +%H:%M)"
# Prefer workspace.yaml created_at date if present (session may span days)
if [[ -n "$CREATED_AT" ]]; then
  D2="$(echo "$CREATED_AT" | sed -E 's/T.*//')"
  [[ -n "$D2" ]] && DATE="$D2"
fi

# Body source: latest checkpoint verbatim, or a digest of the transcript.
if [[ "$MODE" == "checkpoint" ]]; then
  LATEST_BODY="$(cat "$LATEST_CHECKPOINT")"
else
  PROMPTS="$(jq -Rr "$JQ_HUMAN"' | (.data.content // "") | gsub("\\s+"; " ") | .[0:240]' "$EVENTS_FILE" 2>/dev/null \
    | awk 'NF { printf "%d. %s\n", ++n, $0 }')"
  LAST_REPLY="$(jq -Rsr '[split("\n")[] | fromjson? | select(.type=="assistant.message") | (.data.content // "") | select(length > 0)] | last // "" | .[0:2500]' "$EVENTS_FILE" 2>/dev/null)"
  PLAN=""
  [[ -f "$STATE_DIR/plan.md" ]] && PLAN="$(head -c 3000 "$STATE_DIR/plan.md")"
  LATEST_BODY="$(
    printf '%s\n' "### Prompts (${PROMPT_COUNT})" "" "$PROMPTS" ""
    [[ -n "$PLAN" ]] && printf '%s\n' "### Plan" "" "$PLAN" ""
    printf '%s\n' "### Final assistant response" "" "$LAST_REPLY"
  )"
fi

# Content hash for idempotency (checksum of the derived body)
CONTENT_HASH="$(printf '%s' "$LATEST_BODY" | shasum -a 256 2>/dev/null | awk '{print substr($1,1,12)}')"
[[ -z "$CONTENT_HASH" ]] && CONTENT_HASH="nohash"

# Target path: sessions/YYYY-MM-DD-copilot-<slug>.md
BASE="$DATE-copilot-$SLUG"
OUT="$VAULT/sessions/$BASE.md"

# Notes already holding this session_id (the session may have been renamed since,
# so the slug-derived $OUT alone can miss them).
CONTINUES=""; SAME_SID=""
if [[ $STDOUT -eq 0 ]]; then
  SAME_SID="$(grep -l "^session_id: \"$SESSION_ID\"$" "$VAULT"/sessions/*.md 2>/dev/null)"
  if [[ -n "$SAME_SID" ]]; then
    if [[ -n "${WIKI_CATCHUP:-}" ]]; then
      echo "skip: session $SESSION_ID already has a note"
      exit 0
    fi
    if grep -l "^copilot_content_hash: \"$CONTENT_HASH\"$" $SAME_SID >/dev/null 2>&1; then
      echo "skip: session $SESSION_ID already saved (same content_hash=$CONTENT_HASH)"
      exit 0
    fi
    UNCURATED="$(grep -l "Curate or delete as needed" $SAME_SID 2>/dev/null | tail -1)"
    if [[ -n "$UNCURATED" ]]; then
      OUT="$UNCURATED"                       # still uncurated → update in place
      CONTINUES="$(sed -n 's/^continues: "\(.*\)"$/\1/p' "$OUT" | head -1)"
    else
      # Curated already: write a linked continuation note instead of a duplicate.
      PARENT_FILE="$(grep -L "^continues:" $SAME_SID 2>/dev/null | head -1)"
      [[ -z "$PARENT_FILE" ]] && PARENT_FILE="$(printf '%s\n' "$SAME_SID" | head -1)"
      PARENT="$(basename "$PARENT_FILE" .md)"
      CONTINUES="[[sessions/$PARENT]]"
      DATE="$(date +%Y-%m-%d)"
      BASE="$DATE-copilot-$SLUG-cont"
      OUT="$VAULT/sessions/$BASE.md"
      n=2
      while [[ -e "$OUT" ]]; do
        OUT="$VAULT/sessions/$BASE-v$n.md"; n=$((n + 1))
        [[ $n -gt 20 ]] && { echo "error: too many versions of $BASE" >&2; exit 1; }
      done
    fi
  fi
fi

# Idempotency: if file exists AND embeds this content_hash, skip.
if [[ -e "$OUT" && $STDOUT -eq 0 && -z "$SAME_SID" ]]; then
  if grep -q "^copilot_content_hash: \"$CONTENT_HASH\"$" "$OUT" 2>/dev/null; then
    echo "skip: $OUT (same content_hash=$CONTENT_HASH)"
    exit 0
  fi
  # Same session, still uncurated (autosave marker intact) → update in place.
  # Only fall back to a -vN copy when a human has curated the file.
  if grep -q "^session_id: \"$SESSION_ID\"$" "$OUT" 2>/dev/null \
     && grep -q "Curate or delete as needed" "$OUT" 2>/dev/null; then
    :
  else
  # Different content — pick next -vN suffix without clobbering
  n=2
  while [[ -e "$VAULT/sessions/$BASE-v$n.md" ]]; do
    n=$((n + 1))
    [[ $n -gt 20 ]] && { echo "error: too many versions of $BASE" >&2; exit 1; }
  done
  OUT="$VAULT/sessions/$BASE-v$n.md"
  fi
fi

# Render template
CREATED="${DATE}T${TIME}"
TITLE_ESCAPED="${SESSION_NAME//\"/\\\"}"

RENDERED="$(awk \
  -v title="$TITLE_ESCAPED" \
  -v date="$DATE" \
  -v time="$TIME" \
  -v created="$CREATED" \
  -v agent="$AGENT" \
  -v repo="$REPO" \
  -v session_id="$SESSION_ID" \
  '{
    gsub(/\{\{title\}\}/, title);
    gsub(/\{\{date\}\}/, date);
    gsub(/\{\{time\}\}/, time);
    gsub(/\{\{created\}\}/, created);
    gsub(/\{\{agent\}\}/, agent);
    gsub(/\{\{repo\}\}/, repo);
    gsub(/\{\{session_id\}\}/, session_id);
    print
  }' "$TEMPLATE")"

# Inject autosave-specific frontmatter fields BEFORE the closing --- of frontmatter
# and replace the body with our derived content.
# Split into frontmatter and body first.
FM_END_LINE="$(awk '/^---$/ && ++c==2 { print NR; exit }' <<< "$RENDERED")"
if [[ -z "$FM_END_LINE" ]]; then
  echo "error: template missing closing --- fence" >&2
  exit 3
fi

FM_HEAD="$(sed -n "1,$((FM_END_LINE-1))p" <<< "$RENDERED")"

# Append extra frontmatter keys (before closing ---)
EXTRA_FM=$(cat <<EOF
autosaved: true
copilot_content_hash: "$CONTENT_HASH"
user_named: ${USER_NAMED:-false}
cwd: "$CWD_FIELD"
branch: "$BRANCH_FIELD"
EOF
)
[[ -n "$CONTINUES" ]] && EXTRA_FM="$EXTRA_FM"$'\n'"continues: \"$CONTINUES\""

# Build checkpoint index bullets from index.md (fallback to filename listing)
CHECKPOINT_BULLETS=""
if [[ -f "$INDEX_FILE" ]]; then
  CHECKPOINT_BULLETS="$(awk -F'|' '
    /^\| *[0-9]+ *\|/ {
      num=$2; title=$3;
      gsub(/^ +| +$/, "", num);
      gsub(/^ +| +$/, "", title);
      printf "- checkpoint %s: %s\n", num, title
    }' "$INDEX_FILE")"
fi
[[ -z "$CHECKPOINT_BULLETS" ]] && CHECKPOINT_BULLETS="- (no checkpoint index)"

SAVE_REASON="on session close"
[[ -n "${WIKI_CATCHUP:-}" ]] && SAVE_REASON="during idle-session catch-up"
if [[ "$MODE" == "checkpoint" ]]; then
  CONTEXT_LINE="**Auto-saved $SAVE_REASON.** This note captures the last preCompact checkpoint verbatim."
  LEARN_LINE="Latest checkpoint follows verbatim. Curate or delete as needed."
else
  CONTEXT_LINE="**Auto-saved $SAVE_REASON.** No checkpoint existed; this is a transcript digest (human prompts + final reply)."
  LEARN_LINE="Transcript digest follows. Curate or delete as needed."
fi

# Compose full note. Use printf via %s to avoid arg-parser tripping on lines
# that begin with '-' (bash printf treats leading '-' after fmt as flags).
TMP_NOTE="$(mktemp "$VAULT/.autosave.XXXXXX")" || exit 1
trap 'rm -f "$TMP_NOTE"' EXIT
{
  printf '%s\n' "$FM_HEAD"
  printf '%s\n' "$EXTRA_FM"
  printf '%s\n' "---" ""
  printf '%s\n' "## Context" ""
  printf '%s\n' "$CONTEXT_LINE" ""
  printf '%s\n' "- Session name: \`$SESSION_NAME\`"
  printf '%s\n' "- Session ID: \`$SESSION_ID\`"
  printf '%s\n' "- Cwd: \`$CWD_FIELD\`"
  printf '%s\n' "- Branch: \`$BRANCH_FIELD\`"
  printf '%s\n' "- Checkpoints: ${#CHECKPOINT_FILES[@]}" ""
  printf '%s\n' "## Learnings" ""
  printf '%s\n' "$LEARN_LINE" ""
  printf '%s\n' "---" ""
  printf '%s\n' "$LATEST_BODY" ""
  printf '%s\n' "---" ""
  printf '%s\n' "## Checkpoint Index" ""
  printf '%s\n' "$CHECKPOINT_BULLETS" ""
  printf '%s\n' "## Links" ""
  printf '%s\n' "- [[AGENTS]]"
  [[ -n "$CONTINUES" ]] && printf '%s\n' "- Continues $CONTINUES"
  if [[ -n "$REPO" && "$REPO" != "unknown" ]]; then
    # Self-heal Loop 4: create the project page for git repos; never emit a
    # link to a page that doesn't exist (non-repo cwds like ~ or ~/Downloads).
    if [[ ! -f "$VAULT/projects/$REPO.md" && -n "$CWD_FIELD" && -d "$CWD_FIELD/.git" ]]; then
      "$VAULT/.scripts/refresh_project_page.sh" "$CWD_FIELD" >/dev/null 2>&1 || true
    fi
    if [[ -f "$VAULT/projects/$REPO.md" ]]; then
      printf '%s\n' "- [[projects/$REPO]]"
    fi
  fi
} > "$TMP_NOTE" || exit 1

if [[ $STDOUT -eq 1 ]]; then
  cat "$TMP_NOTE"
  exit 0
fi

mkdir -p "$(dirname "$OUT")" || exit 1
mv "$TMP_NOTE" "$OUT" || exit 1
echo "$OUT"
