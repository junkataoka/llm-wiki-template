#!/bin/bash
# Scaffold a new session note in $VAULT/sessions/YYYY-MM-DD-<topic>.md from
# $VAULT/templates/session.md, filling in date/time/agent/repo placeholders.
#
# Usage:
#   save_session.sh <topic-slug> [--title "Human title"] [--repo <name>] [--agent <name>] [--stdout]
#
# Examples:
#   save_session.sh llm-wiki-bootstrap
#   save_session.sh flaky-test-fix --title "Diagnosing flaky auth test" --repo my-app
#   save_session.sh dry-run --stdout            # print, do not write
#
# Env overrides:
#   VAULT   defaults to $HOME/notes-md
#   AGENT   defaults to copilot-cli
#
# Exits 0 on success, non-zero on error. Path of created file is printed to stdout.

set -euo pipefail

VAULT="${VAULT:-$HOME/notes-md}"
AGENT_DEFAULT="${AGENT:-copilot-cli}"

usage() {
  sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

[[ $# -lt 1 ]] && usage 1
[[ "$1" == "-h" || "$1" == "--help" ]] && usage 0

TOPIC="$1"; shift
TITLE=""
REPO=""
AGENT="$AGENT_DEFAULT"
STDOUT=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --title) TITLE="$2"; shift 2 ;;
    --repo)  REPO="$2"; shift 2 ;;
    --agent) AGENT="$2"; shift 2 ;;
    --stdout) STDOUT=1; shift ;;
    *) echo "unknown flag: $1" >&2; usage 1 ;;
  esac
done

# Validate topic slug
if ! [[ "$TOPIC" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
  echo "error: topic must be kebab-case (lowercase, digits, dashes). got: $TOPIC" >&2
  exit 2
fi

TEMPLATE="$VAULT/templates/session.md"
[[ -f "$TEMPLATE" ]] || { echo "error: template missing: $TEMPLATE" >&2; exit 3; }

DATE="$(date +%Y-%m-%d)"
TIME="$(date +%H:%M)"
CREATED="$(date +%Y-%m-%dT%H:%M)"
SESSION_ID="$(date +%s)-$TOPIC"
[[ -z "$TITLE" ]] && TITLE="$(echo "$TOPIC" | sed 's/-/ /g' | awk '{for(i=1;i<=NF;i++) $i=toupper(substr($i,1,1)) substr($i,2)}1')"
[[ -z "$REPO" ]] && REPO="$(basename "$(pwd)")"

OUT="$VAULT/sessions/$DATE-$TOPIC.md"

if [[ -e "$OUT" && $STDOUT -eq 0 ]]; then
  echo "error: file exists (will not clobber): $OUT" >&2
  exit 4
fi

# Substitute placeholders. Use awk for safe multi-value replace with no sed quoting hell.
RENDERED="$(awk \
  -v title="$TITLE" \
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

if [[ $STDOUT -eq 1 ]]; then
  echo "$RENDERED"
  exit 0
fi

mkdir -p "$(dirname "$OUT")"
printf '%s\n' "$RENDERED" > "$OUT"
echo "$OUT"
