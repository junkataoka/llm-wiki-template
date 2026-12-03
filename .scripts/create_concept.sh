#!/bin/bash
# Scaffold a new concept note in $VAULT/concepts/<slug>.md from
# $VAULT/templates/concept.md, filling in placeholders.
#
# Concept notes are for reusable patterns that generalize across 3+ sessions.
# Prefer creating a session note first; promote to a concept only when the
# same pattern shows up repeatedly.
#
# Usage:
#   create_concept.sh <slug> [--title "Human Title"] [--description "one-liner"] [--stdout]
#
# Examples:
#   create_concept.sh loop-engineering --title "Karpathy loop engineering"
#   create_concept.sh dry-run --stdout
#
# Env overrides:
#   VAULT   defaults to $HOME/notes-md
#
# Exits 0 on success. Prints created path to stdout.

set -euo pipefail

VAULT="${VAULT:-$HOME/notes-md}"

usage() {
  sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

[[ $# -lt 1 ]] && usage 1
[[ "$1" == "-h" || "$1" == "--help" ]] && usage 0

SLUG="$1"; shift
TITLE=""
DESCRIPTION=""
STDOUT=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --title)       TITLE="$2"; shift 2 ;;
    --description) DESCRIPTION="$2"; shift 2 ;;
    --stdout)      STDOUT=1; shift ;;
    *) echo "unknown flag: $1" >&2; usage 1 ;;
  esac
done

if ! [[ "$SLUG" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
  echo "error: slug must be kebab-case (lowercase, digits, dashes). got: $SLUG" >&2
  exit 2
fi

TEMPLATE="$VAULT/templates/concept.md"
[[ -f "$TEMPLATE" ]] || { echo "error: template missing: $TEMPLATE" >&2; exit 3; }

DATE="$(date +%Y-%m-%d)"
TIME="$(date +%H:%M)"
[[ -z "$TITLE" ]] && TITLE="$(echo "$SLUG" | sed 's/-/ /g' | awk '{for(i=1;i<=NF;i++) $i=toupper(substr($i,1,1)) substr($i,2)}1')"
[[ -z "$DESCRIPTION" ]] && DESCRIPTION="Concept note for $TITLE"

OUT="$VAULT/concepts/$SLUG.md"

if [[ -e "$OUT" && $STDOUT -eq 0 ]]; then
  echo "error: file exists (will not clobber): $OUT" >&2
  exit 4
fi

RENDERED="$(awk \
  -v title="$TITLE" \
  -v description="$DESCRIPTION" \
  -v date="$DATE" \
  -v time="$TIME" \
  '{
    gsub(/\{\{title\}\}/, title);
    gsub(/\{\{description\}\}/, description);
    gsub(/\{\{date\}\}/, date);
    gsub(/\{\{time\}\}/, time);
    print
  }' "$TEMPLATE")"

if [[ $STDOUT -eq 1 ]]; then
  echo "$RENDERED"
  exit 0
fi

mkdir -p "$(dirname "$OUT")"
printf '%s\n' "$RENDERED" > "$OUT"
echo "$OUT"
