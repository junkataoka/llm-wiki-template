#!/usr/bin/env bash
# daily_digest.sh — Loop 2 (Distill), mechanical/autonomous half.
#
# The paper (Loop Engineering, §III) says a loop needs SCHEDULING or it is
# "a single run, not a loop." This script is the scheduled distiller: it runs
# each night, scans yesterday's activity across all local project repos plus
# ~/notes-md itself, and drops a deterministic session note that captures
# what happened without needing an LLM turn.
#
# The judgment-heavy version (per-session note with decisions / learnings)
# stays keyword/nudge-driven; this one is the always-on floor so no day
# goes fully unrecorded even if no Copilot session ran.
#
# Usage:
#   daily_digest.sh                     # digest for yesterday (Y-M-D)
#   daily_digest.sh --date 2026-07-15   # digest for a specific date
#   daily_digest.sh --today             # digest today's activity so far
#   daily_digest.sh --stdout            # print, do not write
#   daily_digest.sh --min-commits N     # skip digest if fewer than N commits (default 1)
#
# Env overrides:
#   VAULT              defaults to $HOME/notes-md
#   PROJECTS_ROOT      defaults to $HOME/projects
#   DIGEST_MIN_COMMITS defaults to 1 (skip empty days)
#
# Exit codes:
#   0 = digest written (or would-be with --stdout)
#   3 = nothing to digest (below --min-commits and no session activity)
#   other = error

set -uo pipefail

VAULT="${VAULT:-$HOME/notes-md}"
PROJECTS_ROOT="${PROJECTS_ROOT:-$HOME/projects}"
MIN_COMMITS="${DIGEST_MIN_COMMITS:-1}"
STDOUT=0
DATE_MODE="yesterday"
EXPLICIT_DATE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stdout)       STDOUT=1; shift ;;
    --today)        DATE_MODE="today"; shift ;;
    --date)         DATE_MODE="explicit"; EXPLICIT_DATE="$2"; shift 2 ;;
    --min-commits)  MIN_COMMITS="$2"; shift 2 ;;
    -h|--help)      sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done

[[ -d "$VAULT" ]] || { echo "error: wiki missing at $VAULT" >&2; exit 1; }

# ---- date arithmetic (BSD/GNU compatible) --------------------------------
case "$DATE_MODE" in
  today)     TARGET_DATE="$(date +%Y-%m-%d)"; SINCE_ARG="$(date +%Y-%m-%d) 00:00" ;;
  yesterday)
    if date -v -1d +%Y-%m-%d >/dev/null 2>&1; then
      TARGET_DATE="$(date -v -1d +%Y-%m-%d)"
    else
      TARGET_DATE="$(date -d 'yesterday' +%Y-%m-%d)"
    fi
    SINCE_ARG="${TARGET_DATE} 00:00"
    ;;
  explicit)
    TARGET_DATE="$EXPLICIT_DATE"
    [[ "$TARGET_DATE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "error: bad date" >&2; exit 2; }
    SINCE_ARG="${TARGET_DATE} 00:00"
    ;;
esac
# UNTIL is the day *after* TARGET_DATE at 00:00 (so we get the full day).
if date -v +1d -j -f '%Y-%m-%d' "$TARGET_DATE" +%Y-%m-%d >/dev/null 2>&1; then
  UNTIL_DATE="$(date -v +1d -j -f '%Y-%m-%d' "$TARGET_DATE" +%Y-%m-%d)"
else
  UNTIL_DATE="$(date -d "$TARGET_DATE + 1 day" +%Y-%m-%d)"
fi
UNTIL_ARG="${UNTIL_DATE} 00:00"

SLUG="daily-digest"
OUT="$VAULT/sessions/$TARGET_DATE-$SLUG.md"
NOW_ISO="$(date +%Y-%m-%dT%H:%M)"

# ---- collect ----------------------------------------------------------------
# Explicit empty-init: `declare -a FOO` leaves FOO unset in bash 3.2 (macOS
# default), which trips `set -u` when we later read ${#FOO[@]}.
PROJECT_LINES=()
WIKI_LINES=()
TOUCHED_WIKI=()
COPILOT_SESSIONS=()
TOTAL_COMMITS=0

if [[ -d "$PROJECTS_ROOT" ]]; then
  # Deterministic scan of each git repo under ~/projects/.
  for repo in "$PROJECTS_ROOT"/*/; do
    [[ -d "${repo}.git" ]] || continue
    # Same naming as refresh_project_page.sh: git remote name, else dir basename.
    url="$(git -C "$repo" remote get-url origin 2>/dev/null || true)"
    if [[ -n "$url" ]]; then name="$(basename "${url%.git}")"; else name="$(basename "$repo")"; fi
    count="$(git -C "$repo" log --author="${GIT_AUTHOR_FILTER:-}" \
             --since="$SINCE_ARG" --until="$UNTIL_ARG" --oneline 2>/dev/null | wc -l | tr -d ' ')"
    [[ "$count" -eq 0 ]] && continue
    TOTAL_COMMITS=$(( TOTAL_COMMITS + count ))
    subject_lines="$(git -C "$repo" log \
                     --since="$SINCE_ARG" --until="$UNTIL_ARG" \
                     --pretty=format:'  - %h %s' 2>/dev/null | head -10)"
    PROJECT_LINES+=( "### [[projects/${name}]]  (${count} commit$( [[ $count -eq 1 ]] || echo s ))" "" "$subject_lines" "" )
  done
fi

# The wiki itself is a project too.
if [[ -d "$VAULT/.git" ]]; then
  count="$(git -C "$VAULT" log --since="$SINCE_ARG" --until="$UNTIL_ARG" --oneline 2>/dev/null | wc -l | tr -d ' ')"
  if [[ "$count" -gt 0 ]]; then
    TOTAL_COMMITS=$(( TOTAL_COMMITS + count ))
    subject_lines="$(git -C "$VAULT" log \
                     --since="$SINCE_ARG" --until="$UNTIL_ARG" \
                     --pretty=format:'  - %h %s' 2>/dev/null | head -10)"
    WIKI_LINES+=( "### notes-md itself  (${count} commit$( [[ $count -eq 1 ]] || echo s ))" "" "$subject_lines" "" )
  fi
fi

# Sessions/concepts/projects touched on TARGET_DATE (regardless of commits).
while IFS= read -r f; do
  rel="${f#$VAULT/}"
  TOUCHED_WIKI+=( "- [[${rel%.md}]]" )
done < <(find "$VAULT"/{sessions,concepts,projects,worknotes,journal} \
           -maxdepth 2 -type f -name "*.md" \
           -newermt "$SINCE_ARG" ! -newermt "$UNTIL_ARG" 2>/dev/null | sort | head -20)

# Copilot session-state folders touched on TARGET_DATE (metadata only).
if [[ -d "$HOME/.copilot/session-state" ]]; then
  while IFS= read -r d; do
    sid="$(basename "$d")"
    tsfile="$d/checkpoints/index.md"
    [[ -f "$tsfile" ]] || continue
    first_title="$(grep -m1 -E '^- ' "$tsfile" 2>/dev/null | sed 's/^- //; s/ *(.*//' | head -c 80)"
    COPILOT_SESSIONS+=( "- \`$sid\` — ${first_title:-(no checkpoint title)}" )
  done < <(find "$HOME/.copilot/session-state" -maxdepth 1 -mindepth 1 -type d \
             -newermt "$SINCE_ARG" ! -newermt "$UNTIL_ARG" 2>/dev/null | sort | head -10)
fi

# ---- skip empty days ---------------------------------------------------------
if [[ "$TOTAL_COMMITS" -lt "$MIN_COMMITS" && ${#TOUCHED_WIKI[@]} -eq 0 && ${#COPILOT_SESSIONS[@]} -eq 0 ]]; then
  echo "nothing to digest for $TARGET_DATE (commits=$TOTAL_COMMITS, wiki-touched=0, copilot=0)" >&2
  exit 3
fi

# ---- render ----------------------------------------------------------------
DOM=$(( TOTAL_COMMITS > 1 ? TOTAL_COMMITS : 1 ))
render() {
  cat <<EOF
---
title: "Daily digest — $TARGET_DATE"
description: "Auto-generated distiller output. Mechanical Loop 2, scheduled."
author: ${WIKI_AUTHOR:-$(id -un)}
tags:
  - session
  - daily-digest
  - auto
created: "${NOW_ISO}"
updated: "${NOW_ISO}"
session_id: "digest-${TARGET_DATE}"
agent: "cron/launchd"
repo: notes-md
related: []
status: auto
---

## Context

Automated digest of activity on **${TARGET_DATE}**. Generated by
\`.scripts/daily_digest.sh\` via launchd. This is the always-on floor for
Loop 2 (Distill); the judgment-heavy per-session note stays agent-driven.

- Total commits across scanned repos: **${TOTAL_COMMITS}**
- Wiki files touched: **${#TOUCHED_WIKI[@]}**
- Copilot sessions active: **${#COPILOT_SESSIONS[@]}**

## Project activity

EOF
  if [[ ${#PROJECT_LINES[@]} -gt 0 ]]; then
    printf '%s\n' "${PROJECT_LINES[@]}"
  else
    echo "_No project commits on this day._"
    echo
  fi

  if [[ ${#WIKI_LINES[@]} -gt 0 ]]; then
    printf '%s\n' "${WIKI_LINES[@]}"
  fi

  cat <<'EOF'

## Wiki files touched

EOF
  if [[ ${#TOUCHED_WIKI[@]} -gt 0 ]]; then
    printf '%s\n' "${TOUCHED_WIKI[@]}"
  else
    echo "_None._"
  fi

  cat <<'EOF'

## Copilot sessions

EOF
  if [[ ${#COPILOT_SESSIONS[@]} -gt 0 ]]; then
    printf '%s\n' "${COPILOT_SESSIONS[@]}"
  else
    echo "_None ran / no checkpoint index._"
  fi

  cat <<EOF

## Next reader

Read a sample of the commits above and force yourself to explain one of them —
the "read a sample, always" discipline from Loop Engineering §XI.A. If a change
here surprises you, promote the pattern to a concept note.

## Links

- [[AGENTS]]
- [[projects/notes-md]]
EOF
}

if [[ $STDOUT -eq 1 ]]; then
  render
  exit 0
fi

mkdir -p "$(dirname "$OUT")"
# If a digest for this date already exists, overwrite (it's deterministic).
render > "$OUT"
echo "$OUT"
