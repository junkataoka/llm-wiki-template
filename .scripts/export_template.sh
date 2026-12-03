#!/usr/bin/env bash
# export_template.sh — copy the wiki MACHINERY (no notes) into a fresh,
# shareable git repo.
#
# Usage: export_template.sh <dest-dir>
# Copies AGENTS.md, README.md, .scripts, .githooks, .github, templates and
# empty content folders. Replaces the owner's name with "your-name"
# (setup.sh fills it in on the new machine). Fails if any personal
# reference survives.

set -euo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${1:?usage: export_template.sh <dest-dir>}"
OWNER="${WIKI_AUTHOR:-$(id -un)}"

[ -e "$DEST" ] && [ -n "$(ls -A "$DEST" 2>/dev/null)" ] && { echo "refusing: $DEST is not empty" >&2; exit 1; }
mkdir -p "$DEST"

for p in AGENTS.md README.md .gitignore .gitattributes .scripts .githooks .github templates; do
  [ -e "$SRC/$p" ] && cp -R "$SRC/$p" "$DEST/"
done
rm -rf "$DEST/.scripts/__pycache__" "$DEST/.github/workflows/agentics-maintenance.yml"
find "$DEST" -name .DS_Store -delete

for d in sessions concepts projects retro meetings worknotes papers people journal daily attachments data .inbox; do
  mkdir -p "$DEST/$d" && touch "$DEST/$d/.gitkeep"
done

# Owner name -> placeholder (frontmatter) / generic wording elsewhere.
grep -rlI "$OWNER" "$DEST" | while read -r f; do
  sed -i '' -e "s/^author: $OWNER$/author: your-name/" \
            -e "s#$OWNER/notes-md#<you>/notes-md#g" "$f"
done

cp "$SRC/.scripts/SETUP.template.md" "$DEST/SETUP.md" 2>/dev/null || true

left="$(grep -rnI -i --exclude=export_template.sh "$OWNER\|/Users/" "$DEST" || true)"
if [ -n "$left" ]; then
  echo "Personal references left — fix before sharing:" >&2
  echo "$left" | cut -c1-200 >&2
  exit 2
fi

(cd "$DEST" && git init -q && git add -A && git commit -q -m "LLM Wiki template (exported from notes-md)")
echo "exported to $DEST ($(cd "$DEST" && git ls-files | wc -l | tr -d ' ') files). Next: see SETUP.md"
